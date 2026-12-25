import GoogleMaps
import GoogleNavigation
import SwiftUI

/// Google's own navigation, with the driver's own key: its map, its live traffic, its route and its turns. Shotgun's cards
/// show what it says. Without a key, or when Google refuses, the website version (`LiveMap`) takes over.
@MainActor @Observable final class GoogleDrive: NSObject {
    /// Google gives 1,000 destinations a month for free. Stop before that, so it can never cost anything.
    nonisolated static let limit = 950
    private(set) var trouble: String?
    @ObservationIgnored private let settings: Settings
    @ObservationIgnored private let nav: NavModel
    /// The key Google was started with. It takes one per app start.
    @ObservationIgnored private static var startedWith: String?
    @ObservationIgnored private(set) lazy var map: GMSMapView = makeMap()
    @ObservationIgnored private var asked: [Place] = []
    @ObservationIgnored private var waiting = false
    /// The trip Google found no route for. The website shows it, and it is not asked for again: every question counts.
    private var failedTrip: [Place]?
    /// Google said this key exists.
    @ObservationIgnored private var keyWorks = false

    init(settings: Settings, nav: NavModel) { self.settings = settings; self.nav = nav }

    var used: Int { settings.googleTrips.count(in: .now) }
    var isUsable: Bool { !settings.googleKey.isEmpty && !nav.walking && trouble == nil && used < Self.limit && (failedTrip == nil || failedTrip != trip) }
    private var trip: [Place] {
        switch nav.phase {
        case .preview(let place), .driving(let place): nav.stops + [place]
        default: []
        }
    }
    var needsRestart: Bool { Self.startedWith != nil && Self.startedWith != settings.googleKey }

    private func makeMap() -> GMSMapView {
        if Self.startedWith == nil { Self.startedWith = settings.googleKey; GMSServices.provideAPIKey(settings.googleKey) }
        let options = GMSMapViewOptions()
        let here = nav.location?.coordinate ?? .init(latitude: -7.2575, longitude: 112.7521)
        options.camera = GMSCameraPosition(target: here, zoom: 15)
        let map = GMSMapView(options: options)
        map.isTrafficEnabled = true
        map.isMyLocationEnabled = true
        map.settings.compassButton = false
        return map
    }

    /// Called when the map appears and whenever the trip changes.
    func sync() {
        guard isUsable else { return leave() }
        guard keyWorks else { return checkKey() }
        guard GMSNavigationServices.areTermsAndConditionsAccepted() else { return askTerms() }
        if !map.isNavigationEnabled {
            map.isNavigationEnabled = true
            // Shotgun has its own cards for the turn and the arrival.
            map.settings.isNavigationHeaderEnabled = false
            map.settings.isNavigationFooterEnabled = false
            map.settings.isRecenterButtonEnabled = false
            map.navigator?.add(self)
            map.navigator?.sendsBackgroundNotifications = false
            map.navigator?.stopGuidanceAtArrival = true
        }
        guard let navigator = map.navigator else { return }
        navigator.avoidsTolls = settings.avoidTolls
        navigator.voiceGuidance = settings.muted || nav.calls.isActive ? .silent : .alertsAndGuidance
        if case .loading = nav.phase { return }
        let wanted = trip
        guard !wanted.isEmpty else { asked = []; failedTrip = nil; navigator.clearDestinations(); nav.google = nil; map.cameraMode = .following; return }
        if wanted == asked { return drive() }
        guard used + wanted.count <= Self.limit else { trouble = "This month's free Google trips are used up."; return leave() }
        asked = wanted
        settings.googleTrips.add(wanted.count, at: .now)
        let points = wanted.compactMap { GMSNavigationWaypoint(location: $0.coordinate, title: $0.name) }
        navigator.setDestinations(points) { [weak self] status in
            MainActor.assumeIsolated {
                guard let self, self.asked == wanted else { return }
                if status == .OK { self.drive() } else { self.failed(status) }
            }
        }
    }

    private func drive() {
        map.navigator?.isGuidanceActive = nav.isDriving
        map.cameraMode = nav.isDriving ? .following : .overview
        if nav.isDriving { map.followingPerspective = .tilted }
    }

    private func failed(_ status: GMSRouteStatus) {
        asked = []
        switch status {
        case .apiKeyNotAuthorized: trouble = "Google did not accept the key. Check that Navigation SDK for iOS is on, billing is set up and the key allows this app."
        case .quotaExceeded: trouble = "Google's daily limit for this key is reached."
        default: failedTrip = trip
        }
        leave()
    }

    /// Back to Shotgun's own guidance.
    func leave() {
        nav.google = nil
        guard Self.startedWith != nil, map.isNavigationEnabled else { return }
        map.navigator?.isGuidanceActive = false
        map.navigator?.voiceGuidance = .silent
    }

    func keyChanged() { trouble = nil; keyWorks = false; asked = []; failedTrip = nil }

    private func askTerms() {
        let options = GMSNavigationTermsAndConditionsOptions(companyName: "Shotgun")
        GMSNavigationServices.showTermsAndConditionsDialogIfNeeded(with: options) { [weak self] accepted in
            MainActor.assumeIsolated { if accepted { self?.sync() } else { self?.trouble = "Google's terms were not accepted." } }
        }
    }

    /// Google's map gives no error for a wrong key, it stays grey and says it is ready. Another Google service names the key's
    /// fault. Such a refused question costs nothing.
    private func checkKey() {
        guard !waiting else { return }
        waiting = true
        Task {
            defer { waiting = false }
            while !Task.isCancelled, isUsable, map.window != nil {
                var ask = URLRequest(url: URL(string: "https://places.googleapis.com/v1/places/none?fields=id")!, timeoutInterval: 10)
                ask.setValue(settings.googleKey, forHTTPHeaderField: "X-Goog-Api-Key")
                if let (data, _) = try? await URLSession.shared.data(for: ask) {
                    if String(decoding: data, as: UTF8.self).contains("API_KEY_INVALID") { trouble = "Google does not know this key. Copy it again from Google Cloud."; return leave() }
                    keyWorks = true
                    return sync()
                }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    func zoom(_ step: Int) { map.animate(toZoom: map.camera.zoom + Float(step)) }
    func show(traffic: Bool) { map.isTrafficEnabled = traffic }
    func follow() { map.cameraMode = .following }
}

extension GoogleDrive: GMSNavigatorListener {
    func navigator(_ navigator: GMSNavigator, didUpdate info: GMSNavigationNavInfo) {
        guard nav.isDriving, navigator.isGuidanceActive, let step = info.currentStep else { return }
        let next = info.remainingSteps.first
        nav.google = Guidance(symbol: Self.symbol(step.maneuver), instruction: step.fullInstructionText, distance: info.distanceToCurrentStepMeters,
                              remainingDistance: info.distanceToFinalDestinationMeters, remainingTime: info.timeToFinalDestinationSeconds,
                              then: next.flatMap { $0.distanceFromPrevStepMeters < 250 ? .init(symbol: Self.symbol($0.maneuver), instruction: $0.fullInstructionText) : nil })
    }
    func navigator(_ navigator: GMSNavigator, didArriveAt waypoint: GMSNavigationWaypoint) {
        guard nav.isDriving else { return }
        if asked.count > 1 {
            // The stop is behind us. The route to the rest is already paid for, so do not ask again.
            asked.removeFirst()
            nav.passStop()
            navigator.continueToNextDestination { [weak self] _, _ in MainActor.assumeIsolated { self?.drive() } }
        } else { nav.arrivedWithGoogle() }
    }

    nonisolated static func symbol(_ m: GMSNavigationManeuver) -> String {
        switch m {
        case .turnUTurnClockwise, .onRampUTurnClockwise, .offRampUTurnClockwise: "arrow.uturn.right"
        case .turnUTurnCounterClockwise, .onRampUTurnCounterClockwise, .offRampUTurnCounterClockwise: "arrow.uturn.left"
        case .turnLeft, .turnSharpLeft, .onRampLeft, .onRampSharpLeft, .offRampLeft, .offRampSharpLeft: "arrow.turn.up.left"
        case .turnRight, .turnSharpRight, .onRampRight, .onRampSharpRight, .offRampRight, .offRampSharpRight: "arrow.turn.up.right"
        case .turnSlightLeft, .turnKeepLeft, .forkLeft, .mergeLeft, .onRampSlightLeft, .onRampKeepLeft, .offRampSlightLeft, .offRampKeepLeft: "arrow.up.left"
        case .turnSlightRight, .turnKeepRight, .forkRight, .mergeRight, .onRampSlightRight, .onRampKeepRight, .offRampSlightRight, .offRampKeepRight: "arrow.up.right"
        case .destination, .destinationLeft, .destinationRight: "flag.checkered"
        case .ferryBoat, .ferryTrain: "ferry.fill"
        case .roundaboutClockwise, .roundaboutExitClockwise, .roundaboutLeftClockwise, .roundaboutRightClockwise, .roundaboutSharpLeftClockwise, .roundaboutSharpRightClockwise,
             .roundaboutSlightLeftClockwise, .roundaboutSlightRightClockwise, .roundaboutStraightClockwise, .roundaboutUTurnClockwise: "arrow.clockwise"
        case .roundaboutCounterClockwise, .roundaboutExitCounterClockwise, .roundaboutLeftCounterClockwise, .roundaboutRightCounterClockwise, .roundaboutSharpLeftCounterClockwise,
             .roundaboutSharpRightCounterClockwise, .roundaboutSlightLeftCounterClockwise, .roundaboutSlightRightCounterClockwise, .roundaboutStraightCounterClockwise, .roundaboutUTurnCounterClockwise: "arrow.counterclockwise"
        default: "arrow.up"
        }
    }
}

/// How often a paid service was used this month, to stop before it costs money.
nonisolated struct MonthCount: Codable, Equatable {
    private var month = ""
    private var number = 0
    private static func name(_ date: Date) -> String {
        // Google's months follow Pacific time. For HERE the hours do not matter, its limit has room.
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let c = calendar.dateComponents([.year, .month], from: date)
        return "\(c.year!)-\(c.month!)"
    }
    func count(in date: Date) -> Int { month == Self.name(date) ? number : 0 }
    mutating func add(_ n: Int, at date: Date) { number = count(in: date) + n; month = Self.name(date) }
}

struct GoogleMapView: UIViewRepresentable {
    let drive: GoogleDrive
    let covered: EdgeInsets
    let night: Bool
    func makeUIView(context: Context) -> GMSMapView { drive.map }
    func updateUIView(_ map: GMSMapView, context: Context) {
        map.padding = UIEdgeInsets(top: covered.top, left: covered.leading, bottom: covered.bottom, right: covered.trailing)
        map.overrideUserInterfaceStyle = night ? .dark : .light
        map.lightingMode = night ? .lowLight : .normal
    }
}

/// Google's map in the place of Apple's: the real one with a key, else the website.
struct GoogleLayer: View {
    let covered: EdgeInsets
    let small: Bool
    let zoom: Int
    @Binding var following: Bool
    @Environment(GoogleDrive.self) private var drive
    @Environment(NavModel.self) private var nav
    @Environment(Settings.self) private var settings
    @Environment(\.isDay) private var isDay
    var body: some View {
        if drive.isUsable {
            GoogleMapView(drive: drive, covered: covered, night: !isDay).accessibilityIdentifier("googleMap")
                .onAppear { drive.sync() }.onDisappear { drive.leave() }
                .onChange(of: nav.phase) { drive.sync() }.onChange(of: nav.stops) { drive.sync() }
                .onChange(of: settings.muted) { drive.sync() }.onChange(of: nav.calls.isActive) { drive.sync() }
                .onChange(of: settings.traffic, initial: true) { drive.show(traffic: settings.traffic) }
                .onChange(of: zoom) { old, new in drive.zoom(new > old ? 1 : -1) }
                .onChange(of: following) { if following { drive.follow() } }
        } else { LiveMap(covered: covered, small: small, zoom: zoom, following: $following) }
    }
}

/// Where the key goes, and what to do to get one.
struct GooglePage: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Settings.self) private var settings
    @Environment(GoogleDrive.self) private var drive
    @State private var key = ""
    var body: some View {
        SheetPage(title: "Google navigation") {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !settings.googleKey.isEmpty {
                        Text(drive.trouble ?? "Ready. \(drive.used) of \(GoogleDrive.limit) trips used this month.").foregroundStyle(drive.trouble == nil ? Color.green : .orange)
                        if drive.needsRestart { Text("Close Shotgun and open it again to use the new key.").foregroundStyle(.orange) }
                        SoftButton("Remove the key") { settings.googleKey = ""; drive.keyChanged() }
                    }
                    Text("With your own Google key, the Google side of the map becomes Google's real navigation: fast, live traffic everywhere, its own route and turns. Without a key, Google's website is shown.")
                    Text("1. Open Google Cloud and make a project. Google asks for a payment card.\n2. Turn on \"Navigation SDK for iOS\" and \"Maps SDK for iOS\".\n3. Make an API key. Limit it to the iOS app com.elifele.shotgun.\n4. Paste it here. It stays in this phone's Keychain.")
                    Text("Google gives 1,000 destinations a month for free. Shotgun stops at \(GoogleDrive.limit) and goes back to the website. It only counts trips made here.").foregroundStyle(.secondary)
                    SoftButton("Open Google Cloud") { UIApplication.shared.open(URL(string: "https://console.cloud.google.com/google/maps-apis/start")!) }
                    HStack(spacing: 8) {
                        TextField("Google key", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.done)
                            .padding(.horizontal, 18).frame(height: 50).field(25)
                        BigButton("Save", .blue) { settings.googleKey = clean; settings.googleMap = true; drive.keyChanged(); dismiss() }.disabled(!valid).opacity(valid ? 1 : 0.4)
                    }
                }
                .font(.system(size: 18)).frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }
    private var clean: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var valid: Bool { clean.wholeMatch(of: /AIza[\w-]{30,45}/) != nil }
}
