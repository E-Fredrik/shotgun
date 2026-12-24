import MapKit
import SwiftUI

/// Live jams and closed roads from TomTom. Apple has no live traffic for Indonesia (checked 2026-12-24).
/// Needs the user's own free key. Without one, the traffic button opens Google Maps.
@Observable final class Traffic {
    nonisolated struct Jam: Identifiable, Equatable {
        var id: Int
        var road: [CLLocationCoordinate2D]
        /// Seconds lost here.
        var delay: Double
        var level: Level
        static func == (a: Self, b: Self) -> Bool { a.id == b.id && a.road.count == b.road.count && a.delay == b.delay }
    }
    nonisolated enum Level: Equatable { case slow, heavy, stopped, closed }

    private(set) var jams: [Jam] = []
    /// TomTom refused the key.
    private(set) var refused = false
    @ObservationIgnored private let settings: Settings
    @ObservationIgnored private let base: String

    init(settings: Settings) {
        self.settings = settings
        var base = "https://api.tomtom.com"
        #if DEBUG
        if let fake = ProcessInfo.processInfo.environment["TOMTOM_BASE"] { base = fake }
        #endif
        self.base = base
    }

    var isOn: Bool { settings.traffic && !settings.trafficKey.isEmpty }

    var needsKey: Bool { settings.trafficKey.isEmpty || refused }

    /// Looks at about 45 by 45 km around the car.
    func refresh(around here: CLLocationCoordinate2D?) async {
        guard isOn, let here else { if !isOn { jams = [] }; return }
        var url = URLComponents(string: base + "/traffic/services/5/incidentDetails")!
        url.queryItems = [
            .init(name: "key", value: settings.trafficKey),
            .init(name: "bbox", value: [here.longitude - 0.2, here.latitude - 0.2, here.longitude + 0.2, here.latitude + 0.2].map { String(format: "%.4f", $0) }.joined(separator: ",")),
            .init(name: "fields", value: "{incidents{type,geometry{type,coordinates},properties{iconCategory,magnitudeOfDelay,delay}}}"),
            .init(name: "language", value: "en-GB"), .init(name: "timeValidityFilter", value: "present"),
        ]
        // No signal: the last jams stay on the map until the next look.
        guard let (data, response) = try? await URLSession.shared.data(for: URLRequest(url: url.url!, timeoutInterval: 15)), let status = (response as? HTTPURLResponse)?.statusCode else { return }
        if status == 401 || status == 403 { refused = true; jams = []; return }
        guard status == 200, let found = try? Self.read(data) else { return }
        refused = false
        jams = found
    }

    private nonisolated struct Reply: Decodable {
        struct Incident: Decodable { var geometry: Shape; var properties: Facts }
        struct Facts: Decodable { var iconCategory: Int?; var magnitudeOfDelay: Int?; var delay: Double? }
        struct Shape: Decodable {
            /// Only lines are drawn. TomTom also sends single points, which say nothing about a road.
            var line: [[Double]]?
            enum Keys: String, CodingKey { case type, coordinates }
            init(from decoder: Decoder) throws {
                let box = try decoder.container(keyedBy: Keys.self)
                line = try box.decode(String.self, forKey: .type) == "LineString" ? box.decode([[Double]].self, forKey: .coordinates) : nil
            }
        }
        var incidents: [Incident]
    }

    nonisolated static func read(_ data: Data) throws -> [Jam] {
        try JSONDecoder().decode(Reply.self, from: data).incidents.enumerated().compactMap { index, item in
            guard let line = item.geometry.line, line.count > 1, line.allSatisfy({ $0.count >= 2 }) else { return nil }
            let level: Level
            switch (item.properties.iconCategory, item.properties.magnitudeOfDelay) {
            case (8, _): level = .closed
            case (_, 1): level = .slow
            case (_, 2): level = .heavy
            case (_, 3): level = .stopped
            default: return nil
            }
            return Jam(id: index, road: line.map { .init(latitude: $0[1], longitude: $0[0]) }, delay: item.properties.delay ?? 0, level: level)
        }
    }

    static func color(_ level: Level) -> Color {
        switch level {
        case .slow: .orange
        case .heavy: .red
        case .stopped: Color(red: 0.55, green: 0, blue: 0.05)
        case .closed: Color(white: 0.25)
        }
    }
}

/// Explains the traffic choices. Shown when there is no key yet.
struct TrafficPage: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Settings.self) private var settings
    @Environment(NavModel.self) private var nav
    @State private var key = ""
    var body: some View {
        SheetPage(title: "Live traffic") {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("See the traffic around you right now, without any setup:")
                    BigButton("Open traffic in Google Maps", .blue, wide: true) { UIApplication.shared.open(Launcher.googleTraffic(at: nav.location?.coordinate)); dismiss() }
                    Text("To see jams on this map: make a free TomTom account (no credit card), then paste your key here. It stays in this phone's Keychain.")
                    SoftButton("Make a TomTom account") { UIApplication.shared.open(URL(string: "https://developer.tomtom.com/user/register")!) }
                    HStack(spacing: 8) {
                        TextField("TomTom key", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.done)
                            .padding(.horizontal, 18).frame(height: 50).field(25)
                        BigButton("Save", .blue) {
                            settings.trafficKey = key.trimmingCharacters(in: .whitespacesAndNewlines); settings.traffic = true
                            Task { await nav.traffic.refresh(around: nav.location?.coordinate) }
                            dismiss()
                        }
                        .disabled(!valid).opacity(valid ? 1 : 0.4)
                    }
                    if nav.traffic.refused { Text("TomTom did not accept the last key.").foregroundStyle(.red) }
                }
                .font(.system(size: 18)).frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }
    private var valid: Bool { key.trimmingCharacters(in: .whitespacesAndNewlines).wholeMatch(of: /[\w-]{16,64}/) != nil }
}
