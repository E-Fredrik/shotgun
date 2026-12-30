import CoreLocation
import SwiftUI

/// Speed cameras from OpenStreetMap. Volunteers enter them, so many are missing.
nonisolated struct SpeedCamera: Identifiable, Equatable {
    var id: Int, latitude: Double, longitude: Double, limit: Int?
    var coordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }

    private struct Answer: Decodable { struct Node: Decodable { var id: Int; var lat: Double; var lon: Double; var tags: [String: String]? }; var elements: [Node] }
    static func read(_ data: Data) -> [SpeedCamera]? {
        (try? JSONDecoder().decode(Answer.self, from: data))?.elements.map { .init(id: $0.id, latitude: $0.lat, longitude: $0.lon, limit: $0.tags?["maxspeed"].flatMap { Int($0.prefix { $0.isNumber }) }) }
    }
    /// The next one in front of the car: 15 seconds away, at least 300 m, and not beside or behind it.
    static func ahead(_ all: [SpeedCamera], from here: CLLocationCoordinate2D, course: Double, speed: Double) -> (camera: SpeedCamera, metres: Double)? {
        guard speed > 5, course >= 0 else { return nil }
        return all.map { ($0, RouteTracker.metres(here, $0.coordinate)) }
            .filter { $0.1 < max(300, speed * 15) && $0.1 > 20 && abs(RouteTracker.turn(from: course, to: RouteTracker.bearing(here, $0.0.coordinate))) < 30 }
            .min { $0.1 < $1.1 }
    }
}

@MainActor @Observable final class Radar {
    private(set) var cameras: [SpeedCamera] = []
    private(set) var failed = false
    @ObservationIgnored private let settings: Settings
    @ObservationIgnored private let nav: NavModel
    @ObservationIgnored private let tips: Tips
    @ObservationIgnored private var got: CLLocation?
    @ObservationIgnored private var tried = Date.distantPast
    @ObservationIgnored private var said: [Int: Date] = [:]

    init(settings: Settings, nav: NavModel, tips: Tips) { self.settings = settings; self.nav = nav; self.tips = tips }

    /// Runs while the app is on screen.
    func watch() async {
        while !Task.isCancelled {
            if settings.radar, let here = nav.location {
                await load(around: here)
                if !nav.walking, let (camera, metres) = SpeedCamera.ahead(cameras, from: here.coordinate, course: here.course, speed: here.speed), said[camera.id].map({ Date.now.timeIntervalSince($0) > 600 }) ?? true {
                    said[camera.id] = .now
                    tips.show(.init(symbol: "camera.fill", title: "Speed camera ahead", detail: Format.distance(metres) + (camera.limit.map { ", limit \($0)" } ?? "")))
                }
            }
            try? await Task.sleep(for: .seconds(2))
        }
    }
    /// About 30 km each way, asked again after 15 km. The service is run by volunteers, so not more often.
    func load(around here: CLLocation) async {
        guard got.map({ $0.distance(from: here) > 15_000 }) ?? true, Date.now.timeIntervalSince(tried) > 60 else { return }
        tried = .now
        let a = here.coordinate, box = String(format: "%.1f,%.1f,%.1f,%.1f", locale: Locale(identifier: "en_US_POSIX"), a.latitude - 0.3, a.longitude - 0.3, a.latitude + 0.3, a.longitude + 0.3)
        var form = URLComponents(); form.queryItems = [.init(name: "data", value: "[out:json][timeout:20];node[\"highway\"=\"speed_camera\"](\(box));out;")]
        var ask = URLRequest(url: URL(string: "https://overpass-api.de/api/interpreter")!, timeoutInterval: 25)
        ask.httpMethod = "POST"; ask.httpBody = Data((form.percentEncodedQuery ?? "").utf8); ask.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        guard let (data, response) = try? await URLSession.shared.data(for: ask), (response as? HTTPURLResponse)?.statusCode == 200, let all = SpeedCamera.read(data) else { failed = true; return }
        failed = false; cameras = all; got = here
    }
}
