import AVFoundation
import MapKit
import UIKit

// Written out: a class with a delegate protocol like these does not get the project's MainActor by default. Off the main thread the
// screen can miss a change for good.
@MainActor @Observable final class NavModel: NSObject, CLLocationManagerDelegate, AVSpeechSynthesizerDelegate {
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
    /// What Google says while its navigation runs. It then replaces our own.
    var google: Guidance?
    private var own: Guidance?
    var guidance: Guidance? { google ?? own }
    /// Places to pass on the way, in order.
    private(set) var stops: [Place] = []
    private(set) var journeys: [Journey] = []
    private(set) var chosen = 0
    /// Back to the parked car, on foot.
    private(set) var walking = false
    private(set) var rerouting = false
    /// Seconds lost in jams on the road ahead.
    private(set) var jamDelay = 0.0
    private(set) var closedAhead = false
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
    /// Where the maps draw the car.
    @ObservationIgnored let glide = Glide()
    @ObservationIgnored private var roads = 0
    /// Up to here the road is drawn from the car on, in every frame (`near`). `ahead` starts here.
    @ObservationIgnored private var joint = 0.0
    @ObservationIgnored private var announcer = Announcer()
    @ObservationIgnored private var recorder: TripRecorder
    @ObservationIgnored private var keptTrip: Trip?
    @ObservationIgnored private var keptAt = Date.distantPast
    @ObservationIgnored private var offRouteFixes = 0.0
    @ObservationIgnored private var lastReroute = Date.distantPast
    @ObservationIgnored private var lastJamCount = Date.distantPast
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var colouring: Task<Void, Never>?

    init(settings: Settings) {
        self.settings = settings
        traffic = Traffic(settings: settings)
        recorder = TripRecorder(resuming: settings.trips.first)
        keptTrip = settings.trips.first
        super.init()
        traffic.changed = { [weak self] in self?.colour(after: 0.3) }
        voice.delegate = self
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.activityType = .automotiveNavigation
        manager.pausesLocationUpdatesAutomatically = false
    }

    // MARK: Trip

    func choose(_ place: Place) {
        settings.remember(place)
        walking = false
        start(to: place, by: [])
    }

    func findCar() {
        guard let car = settings.car else { return }
        walking = true
        start(to: car, by: [])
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

    func pick(_ option: Int) { chosen = option; outline() }

    func go() {
        guard case .preview(let place) = phase else { return }
        phase = .driving(place)
        // Keep guiding while WhatsApp or a call is in front. Only during a trip.
        stayAwake()
        startTracking()
    }

    /// Told the speed, says whether the phone is connected to the car.
    @ObservationIgnored var inCar: (Double) -> Bool = { _ in false }
    /// Told every position.
    @ObservationIgnored var moved: (CLLocation) -> Void = { _ in }
    /// iOS lets the app go on behind others during a trip, and as long as the car is connected: only then it sees the car's
    /// Bluetooth go away and can save the parking spot.
    private func stayAwake() {
        let on = inCar(location?.speed ?? 0) || isDriving
        if manager.allowsBackgroundLocationUpdates != on { manager.allowsBackgroundLocationUpdates = on }
    }

    func end() {
        stopGuidance()
        phase = .idle
        stayAwake()
    }

    func retry() { if let place = phase.place { start(to: place, by: stops) } }

    private func stopGuidance() {
        work?.cancel(); work = nil
        colouring?.cancel()
        voice.stopSpeaking(at: .immediate)
        tracker = nil; own = nil; google = nil; snapped = nil; ahead = []; journeys = []; stops = []; chosen = 0; offRouteFixes = 0; rerouting = false
    }

    // MARK: Route

    private func plan(to place: Place) async {
        guard let here = await firstFix() else {
            if !Task.isCancelled {
                phase = .failed(place, permission == .denied || permission == .restricted ? "Location is off, so there is no starting point." : "Your position is not known yet. Try again outside.")
            }
            return
        }
        // Next to the car there is no way to show.
        if walking, stops.isEmpty, RouteTracker.metres(here.coordinate, place.coordinate) < 25 { phase = .arrived(place); return }
        do {
            let found = try await journeys(from: here.coordinate, by: stops, to: place)
            try Task.checkCancellation()
            journeys = found
            chosen = 0
            outline()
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
        request.transportType = walking ? .walking : .automobile
        request.requestsAlternateRoutes = alternates
        // Apple then counts how busy the roads usually are at this hour.
        request.departureDate = .now
        request.tollPreference = avoidTolls ? .avoid : .any
        // Now and then Apple never answers. Asking again helps then, waiting does not.
        var found: [MKRoute] = []
        for _ in 0..<3 where found.isEmpty {
            try Task.checkCancellation()
            let ask = MKDirections(request: request)
            guard let answer = try await Self.answer(within: 10, to: { done in ask.calculate { reply, error in done(reply.map { .success($0.routes) } ?? .failure(error ?? MKError(.unknown))) } }) else { ask.cancel(); continue }
            found = answer
            break
        }
        guard !found.isEmpty else { throw MKError(.directionsNotFound) }
        return found.sorted { $0.expectedTravelTime < $1.expectedTravelTime }
    }

    /// The answer to a question, or nil when it takes too long.
    @MainActor static func answer<T>(within seconds: Double, to ask: (@escaping @MainActor (Result<T, any Error>) -> Void) -> Void) async throws -> T? {
        try await withCheckedThrowingContinuation { (waiting: CheckedContinuation<T?, any Error>) in
            var open: CheckedContinuation<T?, any Error>? = waiting
            ask { result in open?.resume(with: result.map { $0 }); open = nil }
            Task { try? await Task.sleep(for: .seconds(seconds)); open?.resume(returning: nil); open = nil }
        }
    }

    private static func explain(_ error: Error) -> String {
        switch (error as? MKError)?.code {
        case .directionsNotFound: "No road route to this place."
        case .loadingThrottled: "Too many route requests. Wait a minute and try again."
        default: "No route found to this place. If this keeps happening, check your internet connection."
        }
    }

    private static func tracker(for journey: Journey, stops: [Place]) -> RouteTracker? {
        RouteTracker(legs: journey.legs.map { RouteTracker.pieces(mapKit: $0.steps.map { ($0.instructions, $0.polyline.coordinates) }) }, stops: stops.map(\.name))
    }

    /// The line of the chosen route.
    private func outline() {
        tracker = journey.flatMap { Self.tracker(for: $0, stops: stops) }
        roads += 1
        joint = 0
        ahead = tracker?.ahead ?? []
        colour(after: 0)
    }

    /// Finds the slow parts of the route, away from the main thread. The colours come in many small pieces, so it waits a moment for more.
    private func colour(after pause: Double) {
        guard tracker != nil else { return }
        colouring?.cancel()
        colouring = Task { @MainActor in
            if pause > 0 { try? await Task.sleep(for: .seconds(pause)) }
            guard !Task.isCancelled, let route = tracker else { return }
            let points = route.points, cumulative = route.cumulative, known = walking ? (flow: [], jams: []) : traffic.measured
            let slow = await Task.detached { RouteTraffic.parts(points: points, cumulative: cumulative, flow: known.flow, jams: known.jams) }.value
            guard !Task.isCancelled, let now = tracker, slow != now.slow else { return }
            tracker?.slow = slow
            ahead = tracker?.stretches(from: joint) ?? []
        }
    }

    private func startTracking() {
        guard tracker != nil else {
            if let place = phase.place { stopGuidance(); phase = .failed(place, "This route has no turns to follow. Try again.") }
            return
        }
        lastJamCount = .distantPast
        announcer = Announcer()
        offRouteFixes = 0
        if let location { follow(location); glideOn(location) }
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
        if onRoute { drawAhead(tracker, speed: here.speed) }
        if onRoute { course = tracker.heading(at: p.along) }

        let step = tracker.steps[p.step]
        let then = tracker.closeFollower(of: p.step).map {
            Guidance.Turn(symbol: tracker.symbol(for: $0, driveOnLeft: settings.driverOnRight), instruction: tracker.steps[$0].instruction)
        }
        if Date.now.timeIntervalSince(lastJamCount) > 10 {
            lastJamCount = .now
            let onTheWay = walking ? [] : traffic.jams.filter { tracker.isAhead($0.road[$0.road.count / 2]) }
            jamDelay = onTheWay.reduce(0) { $0 + $1.delay } + traffic.slow.filter { !walking && tracker.isAhead($0.road) }.reduce(0) { $0 + $1.delay }
            closedAhead = onTheWay.contains { $0.level == .closed }
        }
        own = Guidance(symbol: tracker.symbol(for: p.step, driveOnLeft: settings.driverOnRight), instruction: step.instruction,
                            distance: p.toStep, remainingDistance: p.remaining,
                            remainingTime: (journey?.time ?? 0) * p.remaining / max(tracker.length, 1), then: then, road: p.offRoute < 40 ? tracker.road : "")

        // A parked car often stands away from the path.
        if (p.remaining < 30 && onRoute) || (walking && stops.isEmpty && RouteTracker.metres(here.coordinate, place.coordinate) < 25) {
            say("You have arrived at \(place.name)")
            if !walking { settings.car = Place(name: "My car", detail: "", latitude: here.coordinate.latitude, longitude: here.coordinate.longitude) }
            arrive()
            return
        }
        // Off the road counts fully, driving the route backwards counts half: a U-turn looks like that for a moment.
        if here.horizontalAccuracy > 50 || (p.offRoute <= 50 && !p.wrongWay) { offRouteFixes = 0 }
        else { offRouteFixes += p.offRoute > 50 ? 1 : 0.5 }
        if offRouteFixes >= 3 { reroute(from: here, to: place); return }
        if onRoute, let text = announcer.phrase(step: p.step, instruction: step.instruction, distance: p.toStep, speed: max(0, here.speed), then: then?.instruction) { say(text) }
    }

    /// `ahead` starts beyond every place the car can be drawn at before the next position (`Glide` goes on for 1.5 s).
    private func drawAhead(_ tracker: RouteTracker, speed: Double) {
        let least = tracker.along + max(0, speed) * 1.5 + 8
        guard joint < least || joint > least + 30 else { return }
        joint = least + 12; ahead = tracker.stretches(from: joint)
    }
    /// The first piece of the road, from where the car is drawn now. No road sticks out behind it.
    var near: [RouteTracker.Stretch] {
        guard isDriving, let tracker else { return [] }
        return tracker.stretches(from: glide.driven ?? tracker.along, to: joint)
    }

    private func glideOn(_ here: CLLocation) {
        let road = isDriving && snapped != nil ? tracker.map { Glide.Road(id: roads, route: $0) } : nil
        glide.fix(snapped ?? here.coordinate, on: road, along: tracker?.along ?? 0, speed: here.speed >= 0 ? here.speed : nil, course: course, now: CACurrentMediaTime())
    }

    private func reroute(from here: CLLocation, to place: Place) {
        // Google may take another road. Its own route is what counts then.
        guard google == nil, !rerouting, Date.now.timeIntervalSince(lastReroute) > 10 else { return }
        rerouting = true
        lastReroute = .now
        work = Task {
            let found = try? await journeys(from: here.coordinate, by: stops, to: place)
            guard !Task.isCancelled, isDriving else { return }
            rerouting = false
            // No signal: keep the old route on screen. The next fixes try again.
            guard let found else { return }
            journeys = found; chosen = 0
            outline()
            startTracking()
        }
    }

    private func arrive() {
        guard case .driving(let place) = phase else { return }
        keepTrip(); recorder.close()
        tracker = nil; own = nil; google = nil; snapped = nil; ahead = []; journeys = []; stops = []
        phase = .arrived(place)
        stayAwake()
    }

    /// Google noticed that a stop or the end was reached.
    func passStop() { if !stops.isEmpty { stops.removeFirst(); tracker?.skipStop() } }
    func arrivedWithGoogle() {
        if let here = location?.coordinate { settings.car = Place(name: "My car", detail: "", latitude: here.latitude, longitude: here.longitude) }
        arrive()
    }

    func toggleTraffic() {
        settings.traffic.toggle()
        Task { await traffic.refresh(around: location?.coordinate) }
    }

    // MARK: Trip log

    private func log(_ here: CLLocation) {
        guard !walking else { return }
        recorder.add(here, to: isDriving ? phase.place : nil, limit: settings.speedLimit > 0 ? settings.speedLimit : 100)
        if Date.now.timeIntervalSince(keptAt) > 15 { keepTrip() }
    }
    func keepTrip() {
        keptAt = .now
        // Without new metres nothing is written, else a trip the driver deleted would come back.
        guard let trip = recorder.trip, trip != keptTrip else { return }
        keptTrip = trip; settings.keep(trip)
    }

    /// The drive going on now, or nil after a stop.
    var runningTrip: Trip? { recorder.trip.flatMap { Date.now.timeIntervalSince($0.end) < 120 ? $0 : nil } }

    /// Places on the road still to come with the seconds until the car is there, up to three hours ahead. The first one is the car.
    func rainSpots() -> [RouteRain.Spot] {
        guard let tracker, let guidance, let here = location?.coordinate, guidance.remainingDistance > 3000 else { return [] }
        let far = min(guidance.remainingDistance, guidance.remainingDistance * 10_800 / max(guidance.remainingTime, 1)), gap = max(4000, far / 11)
        return [.init(place: here, after: 0)] + stride(from: gap, through: far, by: gap).map { .init(place: tracker.point(at: tracker.along + $0), after: guidance.remainingTime * $0 / guidance.remainingDistance) }
    }

    /// Close enough that nothing else on the screen matters.
    func isTurnNear(at now: Date) -> Bool {
        guard isDriving, !walking, !rerouting, let guidance else { return false }
        return guidance.distance <= 100 && trouble(at: now) == nil
    }

    // MARK: Voice

    func toggleMute() {
        settings.muted.toggle()
        if settings.muted { voice.stopSpeaking(at: .immediate) }
    }

    /// "Turn left onto Jalan Raya Lontar" gives "Jalan Raya Lontar".
    var roadNames: [String] { (journey?.legs ?? []).flatMap(\.steps).compactMap { $0.instructions.components(separatedBy: " onto ").dropFirst().last } }

    func announce(_ text: String, language: String) { say(text, language: language) }

    private func say(_ text: String, language: String = "en-US") {
        // One voice at a time: Google speaks its own turns.
        guard !settings.muted, !calls.isActive, google == nil else { return }
        // Music gets quieter while the voice speaks, then comes back.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        let line = AVSpeechUtterance(string: text)
        line.voice = AVSpeechSynthesisVoice(language: language)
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
            stayAwake()
            if latest.course >= 0, latest.speed > 1 { course = latest.course }
            log(latest)
            follow(latest)
            glideOn(latest)
            moved(latest)
            // Nobody looks at the map then.
            if !isDriving, UIApplication.shared.applicationState == .background { return }
            traffic.move(car: latest.coordinate, road: { self.tracker?.spots(next: self.traffic.routeOnly ? 18000 : 6000, every: self.traffic.routeOnly ? 800 : 400) ?? [] }, goal: isDriving ? phase.place?.coordinate : nil)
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
