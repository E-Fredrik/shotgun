import AVFoundation
import MapKit
import UIKit

@Observable final class NavModel: NSObject, CLLocationManagerDelegate, AVSpeechSynthesizerDelegate {
    enum Phase: Equatable {
        case idle
        case loading(Place)
        case preview(Place)
        case driving(Place)
        case arrived(Place)
        case failed(Place, String)

        var place: Place? {
            switch self {
            case .idle: nil
            case .loading(let p), .preview(let p), .driving(let p), .arrived(let p), .failed(let p, _): p
            }
        }
    }

    struct Option: Identifiable, Equatable {
        var id: Int
        var time: Double
        var distance: Double
        var name: String
    }

    private(set) var phase = Phase.idle
    private(set) var guidance: Guidance?
    private(set) var options: [Option] = []
    private(set) var chosen = 0
    private(set) var rerouting = false
    private(set) var location: CLLocation?
    private(set) var snapped: CLLocationCoordinate2D?
    private(set) var course = 0.0
    private(set) var permission = CLAuthorizationStatus.notDetermined
    private(set) var routes: [MKRoute] = []

    var isDriving: Bool { if case .driving = phase { true } else { false } }
    var route: MKRoute? { routes.indices.contains(chosen) ? routes[chosen] : nil }
    /// Why the turn on screen is not live, or nil when it is. Old positions must not look like guidance.
    func trouble(at now: Date) -> String? {
        if permission == .denied || permission == .restricted { return "Location is off" }
        guard let location else { return "No GPS signal" }
        // Standing still, the last position stays true for a while. Moving, it is wrong within seconds.
        let good: TimeInterval = (0..<1).contains(location.speed) ? 60 : 10
        if now.timeIntervalSince(location.timestamp) > good { return "No GPS signal" }
        return nil
    }
    /// Kilometres per hour, nil when the phone does not know.
    var speed: Int? { location.flatMap { $0.speed >= 0 ? Int(($0.speed * 3.6).rounded()) : nil } }

    @ObservationIgnored let settings: Settings
    @ObservationIgnored let calls = Calls()
    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private let voice = AVSpeechSynthesizer()
    @ObservationIgnored private var tracker: RouteTracker?
    @ObservationIgnored private var announcer = Announcer()
    @ObservationIgnored private var offRouteFixes = 0.0
    @ObservationIgnored private var lastReroute = Date.distantPast
    @ObservationIgnored private var work: Task<Void, Never>?

    init(settings: Settings) {
        self.settings = settings
        super.init()
        voice.delegate = self
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.activityType = .automotiveNavigation
        manager.pausesLocationUpdatesAutomatically = false
    }

    // MARK: Trip

    func choose(_ place: Place) {
        stopGuidance()
        settings.remember(place)
        phase = .loading(place)
        work = Task { await plan(to: place) }
    }

    func pick(_ option: Int) { chosen = option }

    func go() {
        guard case .preview(let place) = phase else { return }
        phase = .driving(place)
        // Keep guiding while WhatsApp or a call is in front. Only during a trip.
        manager.allowsBackgroundLocationUpdates = true
        startTracking()
    }

    func end() {
        stopGuidance()
        phase = .idle
    }

    func retry() { if let place = phase.place { choose(place) } }

    private func stopGuidance() {
        work?.cancel(); work = nil
        if manager.allowsBackgroundLocationUpdates { manager.allowsBackgroundLocationUpdates = false }
        voice.stopSpeaking(at: .immediate)
        tracker = nil; guidance = nil; snapped = nil; routes = []; options = []; chosen = 0; offRouteFixes = 0; rerouting = false
    }

    // MARK: Route

    private func plan(to place: Place) async {
        guard let here = await firstFix() else {
            if !Task.isCancelled {
                phase = .failed(place, permission == .denied || permission == .restricted ? "Location is off, so there is no starting point." : "Your position is not known yet. Try again outside.")
            }
            return
        }
        do {
            let found = try await directions(from: here, to: place, alternates: true)
            try Task.checkCancellation()
            routes = found
            options = found.enumerated().map { Option(id: $0.offset, time: $0.element.expectedTravelTime, distance: $0.element.distance, name: $0.element.name) }
            chosen = 0
            phase = .preview(place)
        } catch {
            guard !Task.isCancelled else { return }
            phase = .failed(place, Self.explain(error))
        }
    }

    private func firstFix() async -> CLLocation? {
        for _ in 0..<40 {
            if let location { return location }
            if permission == .denied || permission == .restricted || Task.isCancelled { return nil }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return location
    }

    @MainActor private func directions(from: CLLocation, to place: Place, alternates: Bool) async throws -> [MKRoute] {
        let avoidTolls = settings.avoidTolls
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: from.coordinate))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: place.coordinate))
        request.transportType = .automobile
        request.requestsAlternateRoutes = alternates
        request.tollPreference = avoidTolls ? .avoid : .any
        let found = try await MKDirections(request: request).calculate().routes
        guard !found.isEmpty else { throw MKError(.directionsNotFound) }
        return found
    }

    private static func explain(_ error: Error) -> String {
        switch (error as? MKError)?.code {
        case .directionsNotFound: "No road route to this place."
        case .loadingThrottled: "Too many route requests. Wait a minute and try again."
        default: "No route found to this place. If this keeps happening, check your internet connection."
        }
    }

    private func startTracking() {
        guard let route, let made = RouteTracker(steps: route.steps.map { ($0.instructions, $0.polyline.coordinates) }) else {
            if let place = phase.place { stopGuidance(); phase = .failed(place, "This route has no turns to follow. Try again.") }
            return
        }
        tracker = made
        announcer = Announcer()
        offRouteFixes = 0
        if let location { follow(location) }
    }

    private func follow(_ here: CLLocation) {
        guard case .driving(let place) = phase, var tracker, let route else { return }
        let p = tracker.update(here.coordinate)
        self.tracker = tracker
        let onRoute = p.offRoute < 40
        snapped = onRoute ? p.snapped : nil
        if onRoute { course = tracker.heading(at: p.along) }

        let step = tracker.steps[p.step]
        let then = tracker.closeFollower(of: p.step).map {
            Guidance.Turn(symbol: tracker.symbol(for: $0, driveOnLeft: settings.driverOnRight), instruction: tracker.steps[$0].instruction)
        }
        guidance = Guidance(symbol: tracker.symbol(for: p.step, driveOnLeft: settings.driverOnRight), instruction: step.instruction,
                            distance: p.toStep, remainingDistance: p.remaining,
                            remainingTime: route.expectedTravelTime * p.remaining / max(tracker.length, 1), then: then)

        if p.remaining < 30, onRoute {
            say("You have arrived at \(place.name)")
            settings.car = Place(name: "My car", detail: "", latitude: here.coordinate.latitude, longitude: here.coordinate.longitude)
            arrive()
            return
        }
        // Off the road counts fully, driving the route backwards counts half: a U-turn looks like that for a moment.
        if here.horizontalAccuracy > 50 || (p.offRoute <= 50 && !p.wrongWay) { offRouteFixes = 0 }
        else { offRouteFixes += p.offRoute > 50 ? 1 : 0.5 }
        if offRouteFixes >= 3 { reroute(from: here, to: place); return }
        if onRoute, let text = announcer.phrase(step: p.step, instruction: step.instruction, distance: p.toStep, speed: max(0, here.speed), then: then?.instruction) { say(text) }
    }

    private func reroute(from here: CLLocation, to place: Place) {
        guard !rerouting, Date.now.timeIntervalSince(lastReroute) > 10 else { return }
        rerouting = true
        lastReroute = .now
        work = Task {
            let found = try? await directions(from: here, to: place, alternates: false)
            guard !Task.isCancelled, isDriving else { return }
            rerouting = false
            // No signal: keep the old route on screen. The next fixes try again.
            guard let found else { return }
            routes = found; chosen = 0
            startTracking()
        }
    }

    private func arrive() {
        guard case .driving(let place) = phase else { return }
        manager.allowsBackgroundLocationUpdates = false
        tracker = nil; guidance = nil; snapped = nil; routes = []; options = []
        phase = .arrived(place)
    }

    // MARK: Voice

    func toggleMute() {
        settings.muted.toggle()
        if settings.muted { voice.stopSpeaking(at: .immediate) }
    }

    private func say(_ text: String) {
        guard !settings.muted, !calls.isActive else { return }
        // Music gets quieter while the voice speaks, then comes back.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        let line = AVSpeechUtterance(string: text)
        line.voice = AVSpeechSynthesisVoice(language: "en-US")
        voice.speak(line)
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { Task { @MainActor in releaseAudio() } }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) { Task { @MainActor in releaseAudio() } }
    private func releaseAudio() {
        if !voice.isSpeaking { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    }

    // MARK: Location

    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        MainActor.assumeIsolated {
            permission = manager.authorizationStatus
            switch permission {
            case .notDetermined: manager.requestWhenInUseAuthorization()
            case .authorizedAlways, .authorizedWhenInUse: manager.startUpdatingLocation()
            default: location = nil
            }
        }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations all: [CLLocation]) {
        MainActor.assumeIsolated {
            guard let latest = all.last, latest.horizontalAccuracy >= 0, latest.timestamp.timeIntervalSinceNow > -15 else { return }
            location = latest
            if latest.course >= 0, latest.speed > 1 { course = latest.course }
            follow(latest)
        }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {}
}

extension MKPolyline {
    var coordinates: [CLLocationCoordinate2D] {
        var out = [CLLocationCoordinate2D](repeating: .init(), count: pointCount)
        getCoordinates(&out, range: NSRange(location: 0, length: pointCount))
        return out
    }
}
