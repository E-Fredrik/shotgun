import CoreMotion
import SwiftUI

/// Finds hard braking and crashes in what the phone feels. No sensors, no UI. Forces in g, without gravity.
nonisolated struct JoltFinder {
    enum Event: Equatable { case braking, knock, crash }
    /// The middle value over 0.4 s: a pothole is over sooner, braking is not. A mean would follow one hard pothole.
    static let window = 0.4, hard = 0.45
    /// One knock like this breaks things. Potholes stay below 3.
    static let knock = 4.0
    private var recent: [(t: Double, x: Double, y: Double, z: Double)] = []
    private var speeds: [(t: Double, kmh: Double)] = []
    private var quietUntil = -Double.infinity
    private var hit: Double?

    /// kmh: from GPS, nil when it is not known.
    mutating func add(x: Double, y: Double, z: Double, at t: Double, kmh: Double?) -> Event? {
        if let kmh, speeds.last?.kmh != kmh || t - (speeds.last?.t ?? 0) > 0.5 { speeds.append((t, kmh)) }
        speeds.removeAll { t - $0.t > 6 }
        recent.append((t, x, y, z))
        recent.removeAll { t - $0.t > Self.window }
        let fastest = speeds.map(\.kmh).max() ?? 0
        if let at = hit {
            // A phone that fell in a moving car is no crash: the car goes on.
            if t - at > 3, t - at < 15, let kmh, kmh <= 5 { hit = nil; quietUntil = t + 60; return .crash }
            if t - at >= 15 { hit = nil }
        } else if (x * x + y * y + z * z).squareRoot() >= Self.knock, fastest >= 25 { hit = t; return .knock }
        // Not before the window is full, and not for a phone in the hand of somebody who stands.
        guard t >= quietUntil, let first = recent.first, t - first.t > Self.window * 0.8, fastest >= 15 else { return nil }
        func middle(_ all: [Double]) -> Double { all.sorted()[all.count / 2] }
        let mx = middle(recent.map(\.x)), my = middle(recent.map(\.y)), mz = middle(recent.map(\.z))
        guard (mx * mx + my * my + mz * mz).squareRoot() >= Self.hard else { return nil }
        quietUntil = t + 20
        return .braking
    }
}

/// Listens to the motion sensors while the car moves.
@MainActor @Observable final class Jolts {
    /// Asks the driver whether help is needed.
    var asking = false
    @ObservationIgnored private let sensors = CMMotionManager()
    @ObservationIgnored private var finder = JoltFinder()
    @ObservationIgnored private let settings: Settings
    @ObservationIgnored private let nav: NavModel
    @ObservationIgnored private let cam: Dashcam

    init(settings: Settings, nav: NavModel, cam: Dashcam) { self.settings = settings; self.nav = nav; self.cam = cam }

    /// Runs while the app is on screen.
    func watch() async {
        defer { sensors.stopDeviceMotionUpdates() }
        var movedAt = Date.distantPast
        while !Task.isCancelled {
            if (nav.speed ?? 0) >= 15 { movedAt = .now }
            let on = (cam.recording || settings.crashCheck) && Date.now.timeIntervalSince(movedAt) < 60 && !nav.walking
            if on, !sensors.isDeviceMotionActive, sensors.isDeviceMotionAvailable {
                finder = JoltFinder()
                sensors.deviceMotionUpdateInterval = 1.0 / 25
                sensors.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
                    guard let motion else { return }
                    let a = motion.userAcceleration, t = motion.timestamp
                    MainActor.assumeIsolated { self?.felt(a.x, a.y, a.z, t) }
                }
            } else if !on, sensors.isDeviceMotionActive { sensors.stopDeviceMotionUpdates() }
            try? await Task.sleep(for: .seconds(2))
        }
    }

    private func felt(_ x: Double, _ y: Double, _ z: Double, _ t: Double) {
        switch finder.add(x: x, y: y, z: z, at: t, kmh: nav.speed.map(Double.init)) {
        case .braking: cam.keep("Hard braking")
        case .knock: cam.secure("Knock")
        case .crash:
            cam.secure("Crash")
            if settings.crashCheck, !asking { asking = true; nav.announce("That was a hard knock. Do you need help?", language: "en-US") }
        case nil: break
        }
    }
}

/// After a crash. It never calls by itself.
struct HelpPage: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(NavModel.self) private var nav
    var body: some View {
        let spot = nav.location?.coordinate
        VStack(spacing: 16) {
            Text("Do you need help?").font(.system(size: 34, weight: .bold))
            Text("Shotgun felt a hard knock and the car stopped.").font(.system(size: 19, weight: .medium)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            BigButton("Call 112", .red, wide: true) { UIApplication.shared.open(URL(string: "tel:112")!) }
            if let spot {
                ShareLink(item: String(format: "I had an accident. I am here: https://maps.google.com/?q=%.5f,%.5f", locale: Locale(identifier: "en_US_POSIX"), spot.latitude, spot.longitude)) {
                    Text("Send where I am").font(.system(size: 19, weight: .bold)).foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 50).background(.blue, in: .capsule)
                }
                .buttonStyle(Press())
            }
            SoftButton("I am fine") { dismiss() }
        }
        .padding(24).frame(maxWidth: 520).frame(maxWidth: .infinity, maxHeight: .infinity).presentationBackground(.regularMaterial)
    }
}
