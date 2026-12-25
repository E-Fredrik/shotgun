import AppIntents
import AVFoundation
import SwiftUI

/// What Siri or the Shortcuts app asked for. Dash picks it up.
@Observable final class Wish {
    enum Goal { case home, work }
    static let shared = Wish()
    var goal: Goal?
    init() {
        #if DEBUG
        // Siri cannot be asked in a test.
        if ProcessInfo.processInfo.arguments.contains("-drivehome") { goal = .home }
        #endif
    }
}

struct DriveHome: AppIntent {
    static let title: LocalizedStringResource = "Drive home"
    static let description = IntentDescription("Opens Shotgun and starts the way home.")
    static let openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult { Wish.shared.goal = .home; return .result() }
}
struct DriveToWork: AppIntent {
    static let title: LocalizedStringResource = "Drive to work"
    static let description = IntentDescription("Opens Shotgun and starts the way to work.")
    static let openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult { Wish.shared.goal = .work; return .result() }
}
struct ShotgunShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: DriveHome(), phrases: ["Drive home with \(.applicationName)", "\(.applicationName) home"], shortTitle: "Drive home", systemImageName: "house.fill")
        AppShortcut(intent: DriveToWork(), phrases: ["Drive to work with \(.applicationName)", "\(.applicationName) work"], shortTitle: "Drive to work", systemImageName: "briefcase.fill")
    }
}

/// Knows whether the sound goes to the car. When that ends, the car was just parked.
@Observable final class CarSound {
    private(set) var connected: String?
    @ObservationIgnored var parked: () -> Void = {}
    @ObservationIgnored private let settings: Settings

    init(settings: Settings) {
        self.settings = settings
        #if DEBUG
        // The simulator has no Bluetooth. "-fakecar 20" is a car that goes away after 20 seconds.
        let words = ProcessInfo.processInfo.arguments
        if let at = words.firstIndex(of: "-fakecar"), words.count > at + 1, let time = Double(words[at + 1]) {
            connected = "My Brio"
            Task { try? await Task.sleep(for: .seconds(time)); changed(to: nil) }
            return
        }
        #endif
        look()
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
    }
    private func look() {
        let ports: Set<AVAudioSession.Port> = [.bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .carAudio]
        changed(to: AVAudioSession.sharedInstance().currentRoute.outputs.first { ports.contains($0.portType) }?.portName)
    }
    func changed(to name: String?) {
        let before = connected
        connected = name
        if let before, before == settings.carName, name != before { parked() }
    }
    /// True while the phone is connected to the car. What is connected at more than 30 km/h is the car, unless it is worn on the
    /// ears or the driver said before that it is not.
    func moving(at speed: Double) -> Bool {
        guard let connected else { return false }
        if settings.carName == nil, speed > 8.3, connected != settings.notCar, connected.range(of: "pods|buds|beats|headphone|headset|watch", options: [.regularExpression, .caseInsensitive]) == nil { settings.carName = connected }
        return connected == settings.carName
    }
}

struct CarPage: View {
    @Environment(Settings.self) private var settings
    @Environment(CarSound.self) private var car
    var body: some View {
        List {
            Section {
                step(1, "Open Shortcuts, tap Automation, then the plus.")
                step(2, "Choose Bluetooth and pick your car. Turn on Run Immediately.")
                step(3, "Choose Open App and pick Shotgun. To start the way home at once, pick Drive home instead.")
                Button("Open Shortcuts") { UIApplication.shared.open(URL(string: "shortcuts://create-automation")!) }
            } header: { Text("Open by itself in the car") } footer: { Text("Only iOS can open an app by itself, so this is set up once in Apple's Shortcuts app. The iPhone has to be unlocked.") }
            Section {
                if let name = settings.carName { LabeledContent("Your car", value: name); Button("Forget this car", role: .destructive) { settings.notCar = name; settings.carName = nil } }
                else if let now = car.connected { Button("\(now) is my car") { settings.notCar = nil; settings.carName = now } }
                else { Text("Shotgun learns it on the next drive with the car's Bluetooth.").foregroundStyle(.secondary) }
            } header: { Text("Remember where I parked") } footer: { Text("When the car's Bluetooth goes away, the spot is saved under Find my car. Shotgun has to be opened once during the drive. After that it also works with the screen off or another app in front. With the steps above it opens by itself.") }
            Section("Siri") { Text("\"Drive home with Shotgun\""); Text("\"Drive to work with Shotgun\"") }
        }
        .navigationTitle("In the car").navigationBarTitleDisplayMode(.inline)
    }
    private func step(_ n: Int, _ text: String) -> some View { Label { Text(text) } icon: { Image(systemName: "\(n).circle.fill") } }
}
