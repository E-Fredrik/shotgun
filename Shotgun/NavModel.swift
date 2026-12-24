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

    /// One way to get there: a road for each part between two stops.
    struct Journey: Identifiable {
        var id: Int
        var legs: [MKRoute]
        var time: Double { legs.reduce(0) { $0 + $1.expectedTravelTime } }
        var distance: Double { legs.reduce(0) { $0 + $1.distance } }
        var name: String { legs.count == 1 ? legs[0].name : "" }
        var hasTolls: Bool { legs.contains(where: \.hasTolls) }
    }

    private(set) var phase = Phase.idle
    private(set) var guidance: Guidance?
    /// Places to pass on the way, in order.
    private(set) var stops: [Place] = []
    private(set) var journeys: [Journey] = []
    private(set) var chosen = 0
    private(set) var rerouting = false
    /// Seconds lost in jams on the road ahead.
    private(set) var jamDelay = 0.0
    private(set) var location: CLLocation?
    private(set) var snapped: CLLocationCoordinate2D?
    private(set) var course = 0.0
    /// The road still to come. What lies behind the car is gone.
    private(set) var ahead: [RouteTracker.Stretch] = []
    private(set) var permission = CLAuthorizationStatus.notDetermined

    var isDriving: Bool { if case .driving = phase { true } else { false } }
    var journey: Journey? { journeys.indices.contains(chosen) ? journeys[chosen] : nil }
    /// Why the turn on screen is not live, or nil when it is. Old positions must not look like guidance.
    func trouble(at now: Date) -> String? {
        if permission == .denied || permission == .restricted { return "Location is off" }
        guard let location else { return "No GPS" }
        // Standing still, the last position stays true for a while. Moving, it is wrong within seconds.
        let good: TimeInterval = (0..<1).contains(location.speed) ? 60 : 10
        if now.timeIntervalSince(location.timestamp) > good { return "No GPS" }
        return nil
    }
    /// Kilometres per hour, nil when the phone does not know.
    var speed: Int? { location.flatMap { $0.speed >= 0 ? Int(($0.speed * 3.6).rounded()) : nil } }

    @ObservationIgnored let settings: Settings
    @ObservationIgnored let calls = Calls()
    @ObservationIgnored let traffic: Traffic
    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private let voice = AVSpeechSynthesizer()
    @ObservationIgnored private var tracker: RouteTracker?
    @ObservationIgnored private var drawnAt = 0.0
    @ObservationIgnored private var announcer = Announcer()
    @ObservationIgnored private var offRouteFixes = 0.0
    @ObservationIgnored private var lastReroute = Date.distantPast
    @ObservationIgnored private var lastJamCount = Date.distantPast
    @ObservationIgnored private var work: Task<Void, Never>?

    init(settings: Settings) {
        self.settings = settings
        traffic = Traffic(settings: settings)
        super.init()
        voice.delegate = self
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.activityType = .automotiveNavigation
        manager.pausesLocationUpdatesAutomatically = false
    }

    // MARK: Trip

    func choose(_ place: Place) {
        settings.remember(place)
        start(to: place, by: [])
    }

    func add(stop: Place) {
        guard let place = phase.place else { return }
        settings.remember(stop)
        // On the road, a new stop comes first.
        if isDriving { stops.insert(stop, at: 0); changeRoute(to: place) } else { start(to: place, by: stops + [stop]) }
    }

    func remove(stop: Place) {
        guard let place = phase.place else { return }
        let left = stops.filter { $0 != stop }
        if isDriving { stops = left; changeRoute(to: place) } else { start(to: place, by: left) }
    }

    private func start(to place: Place, by stops: [Place]) {
        stopGuidance()
        self.stops = stops
        phase = .loading(place)
        work = Task { await plan(to: place) }
    }

    /// The driver changed the stops, so do not wait for the pause between two new routes.
    private func changeRoute(to place: Place) {
        work?.cancel(); rerouting = false; lastReroute = .distantPast
        if let location { reroute(from: location, to: place) }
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

    func retry() { if let place = phase.place { start(to: place, by: stops) } }

    private func stopGuidance() {
        work?.cancel(); work = nil
        if manager.allowsBackgroundLocationUpdates { manager.allowsBackgroundLocationUpdates = false }
        voice.stopSpeaking(at: .immediate)
        tracker = nil; guidance = nil; snapped = nil; ahead = []; journeys = []; stops = []; chosen = 0; offRouteFixes = 0; rerouting = false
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
            let found = try await journeys(from: here.coordinate, by: stops, to: place)
            try Task.checkCancellation()
            journeys = found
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

    /// Without stops: up to three ways. With stops: one way, part by part.
    @MainActor private func journeys(from here: CLLocationCoordinate2D, by stops: [Place], to place: Place) async throws -> [Journey] {
        if stops.isEmpty {
            return try await roads(from: here, to: place.coordinate, alternates: true).enumerated().map { Journey(id: $0.offset, legs: [$0.element]) }
        }
        let points = [here] + stops.map(\.coordinate) + [place.coordinate]
        var legs: [MKRoute] = []
        for (from, to) in zip(points, points.dropFirst()) {
            try Task.checkCancellation()
            legs.append(try await roads(from: from, to: to, alternates: false)[0])
        }
        return [Journey(id: 0, legs: legs)]
    }

    @MainActor private func roads(from: CLLocationCoordinate2D, to: CLLocationCoordinate2D, alternates: Bool) async throws -> [MKRoute] {
        let avoidTolls = settings.avoidTolls
        let request = MKDirections.Request()
        request.source = MKMapItem(location: CLLocation(latitude: from.latitude, longitude: from.longitude), address: nil)
        request.destination = MKMapItem(location: CLLocation(latitude: to.latitude, longitude: to.longitude), address: nil)
        request.transportType = .automobile
        request.requestsAlternateRoutes = alternates
        // Apple then counts how busy the roads usually are at this hour.
        request.departureDate = .now
        request.tollPreference = avoidTolls ? .avoid : .any
        let found = try await MKDirections(request: request).calculate().routes
        guard !found.isEmpty else { throw MKError(.directionsNotFound) }
        return found.sorted { $0.expectedTravelTime < $1.expectedTravelTime }
    }

    private static func explain(_ error: Error) -> String {
        switch (error as? MKError)?.code {
        case .directionsNotFound: "No road route to this place."
        case .loadingThrottled: "Too many route requests. Wait a minute and try again."
        default: "No route found to this place. If this keeps happening, check your internet connection."
        }
    }

    private static func tracker(for journey: Journey, stops: [Place]) -> RouteTracker? {
        RouteTracker(legs: journey.legs.map { $0.steps.map { .init(instruction: $0.instructions, points: $0.polyline.coordinates) } }, stops: stops.map(\.name))
    }

    private func startTracking() {
        guard let journey, let made = Self.tracker(for: journey, stops: stops) else {
            if let place = phase.place { stopGuidance(); phase = .failed(place, "This route has no turns to follow. Try again.") }
            return
        }
        tracker = made
        ahead = made.ahead
        drawnAt = 0
        lastJamCount = .distantPast
        announcer = Announcer()
        offRouteFixes = 0
        if let location { follow(location) }
    }

    private func follow(_ here: CLLocation) {
        guard case .driving(let place) = phase, var tracker else { return }
        let p = tracker.update(here.coordinate)
        // A stop also counts as reached when parked next to it, away from the road.
        if let next = stops.first {
            let parked = p.offRoute > 40 && RouteTracker.metres(here.coordinate, next.coordinate) < 120
            if parked { tracker.skipStop() }
            if parked || tracker.reachedStop() != nil {
                stops.removeFirst()
                say("You have reached \(next.name). The route goes on.")
            }
        }
        self.tracker = tracker
        let onRoute = p.offRoute < 40
        snapped = onRoute ? p.snapped : nil
        if onRoute, abs(p.along - drawnAt) > 2 { ahead = tracker.ahead; drawnAt = p.along }
        if onRoute { course = tracker.heading(at: p.along) }

        let step = tracker.steps[p.step]
        let then = tracker.closeFollower(of: p.step).map {
            Guidance.Turn(symbol: tracker.symbol(for: $0, driveOnLeft: settings.driverOnRight), instruction: tracker.steps[$0].instruction)
        }
        if Date.now.timeIntervalSince(lastJamCount) > 10 {
            lastJamCount = .now
            jamDelay = traffic.jams.filter { tracker.isAhead($0.road[$0.road.count / 2]) }.reduce(0) { $0 + $1.delay }
        }
        guidance = Guidance(symbol: tracker.symbol(for: p.step, driveOnLeft: settings.driverOnRight), instruction: step.instruction,
                            distance: p.toStep, remainingDistance: p.remaining,
                            remainingTime: (journey?.time ?? 0) * p.remaining / max(tracker.length, 1), then: then, road: p.offRoute < 40 ? tracker.road : "")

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
            let found = try? await journeys(from: here.coordinate, by: stops, to: place)
            guard !Task.isCancelled, isDriving else { return }
            rerouting = false
            // No signal: keep the old route on screen. The next fixes try again.
            guard let found else { return }
            journeys = found; chosen = 0
            startTracking()
        }
    }

    private func arrive() {
        guard case .driving(let place) = phase else { return }
        manager.allowsBackgroundLocationUpdates = false
        tracker = nil; guidance = nil; snapped = nil; ahead = []; journeys = []; stops = []
        phase = .arrived(place)
    }

    func toggleTraffic() {
        settings.traffic.toggle()
        Task { await traffic.refresh(around: location?.coordinate) }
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
