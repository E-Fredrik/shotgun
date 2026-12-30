import CoreLocation

/// Rain where the car will be, at the time it gets there. No UI, no network.
nonisolated struct RouteRain: Equatable {
    struct Spot { var place: CLLocationCoordinate2D; var after: Double }
    /// Which spot of the route.
    var spot: Int
    var heavy: Bool
    var after: Double
    var chance: Int

    private struct Answer: Decodable {
        struct Hours: Decodable { var time: [Double]; var precipitation: [Double?]; var weather_code: [Int?]; var precipitation_probability: [Int?] }
        var hourly: Hours
    }

    static func link(_ base: String, _ spots: [Spot]) -> URL {
        // Two decimals, about a kilometre: enough for the weather.
        func list(_ of: (CLLocationCoordinate2D) -> Double) -> String { spots.map { String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), of($0.place)) }.joined(separator: ",") }
        return URL(string: base + "/v1/forecast?latitude=\(list(\.latitude))&longitude=\(list(\.longitude))&hourly=precipitation,weather_code,precipitation_probability&forecast_hours=6&timeformat=unixtime")!
    }

    /// The first place where it rains harder than here now. Values belong to the hour before their time.
    static func read(_ data: Data, spots: [Spot], at now: Date) -> RouteRain? {
        guard let all = try? JSONDecoder().decode([Answer].self, from: data), all.count == spots.count else { return nil }
        func look(_ n: Int) -> (level: Int, chance: Int) {
            let h = all[n].hourly, then = now.timeIntervalSince1970 + spots[n].after
            guard let i = h.time.firstIndex(where: { $0 > then }), i < h.precipitation.count, i < h.weather_code.count, i < h.precipitation_probability.count else { return (0, 0) }
            let mm = h.precipitation[i] ?? 0, code = h.weather_code[i] ?? 0, chance = h.precipitation_probability[i] ?? 0
            guard chance >= 50 else { return (0, chance) }
            if [65, 67, 82].contains(code) || code >= 95 || mm >= 5 { return (2, chance) }
            return ([61, 63, 66, 80, 81].contains(code) && mm >= 0.5 ? 1 : 0, chance)
        }
        let here = look(0).level
        for n in spots.indices.dropFirst() {
            let there = look(n)
            if there.level > here { return RouteRain(spot: n, heavy: there.level == 2, after: spots[n].after, chance: there.chance) }
        }
        return nil
    }

    func words(near name: String?) -> String {
        let minutes = max(5, Int((after / 300).rounded()) * 5)
        return "\(heavy ? "Heavy rain" : "Rain")\(name.map { " near \($0)" } ?? " on your route") in about \(minutes < 60 ? "\(minutes) min" : Format.duration(Double(minutes) * 60))"
    }
}
