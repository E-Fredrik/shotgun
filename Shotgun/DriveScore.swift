import Foundation

/// A score for every drive and a season every month. Pure, mirrors the top half of `docs/triprank.js`: change both.
nonisolated enum DriveScore {
    /// 100 is calm. Short drives are not punished harder than one of 5 km.
    static func of(metres: Double, brakes: Int, bolts: Int, fast: Double) -> Int {
        let jerks = Double(brakes * 6 + bolts * 4) * 10 / max(5, metres / 1000), speeding = metres > 0 ? fast / metres * 80 : 0
        return max(0, Int((100 - min(60, jerks) - min(40, speeding)).rounded()))
    }

    struct Tier: Equatable { var name: String; var least: Int }
    static let tiers = [Tier(name: "Bronze", least: 0), Tier(name: "Silver", least: 1000), Tier(name: "Gold", least: 3000), Tier(name: "Platinum", least: 6000), Tier(name: "Diamond", least: 12_000)]
    static func tier(_ points: Int) -> (now: Tier, next: Tier?) {
        let at = tiers.lastIndex { points >= $0.least } ?? 0
        return (tiers[at], at + 1 < tiers.count ? tiers[at + 1] : nil)
    }
    static func month(_ date: Date, _ calendar: Calendar = .current) -> String { String(format: "%04d-%02d", calendar.component(.year, from: date), calendar.component(.month, from: date)) }
    static func daysLeft(_ now: Date, _ calendar: Calendar = .current) -> Int { (calendar.range(of: .day, in: .month, for: now)?.count ?? 30) - calendar.component(.day, from: now) }

    static let letters = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
    static func newCode() -> String { String((0..<8).map { _ in letters.randomElement()! }) }
    /// What a person types or pastes, also a whole link.
    static func readCode(_ text: String) -> String? {
        let from = text.firstMatch(of: /[?&#]friend=([A-Za-z0-9-]+)/).map { String($0.1) } ?? text
        let code = from.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return code.count == 8 && code.allSatisfy(letters.contains) ? code : nil
    }
}

/// One driver this month. This is all that friends see: nothing about places.
nonisolated struct Season: Codable, Equatable {
    enum Order: String, CaseIterable, Identifiable { case points = "Points", metres = "Distance", trips = "Trips", score = "Score"; var id: Self { self } }
    var month: String, metres = 0, trips = 0, score = 0, points = 0

    static func of(_ all: [Trip], at now: Date, _ calendar: Calendar = .current) -> Season {
        let month = DriveScore.month(now, calendar), mine = all.filter { DriveScore.month($0.start, calendar) == month && $0.metres >= 300 }, metres = mine.reduce(0) { $0 + $1.metres }
        return Season(month: month, metres: Int(metres.rounded()), trips: mine.count, score: metres > 0 ? Int((mine.reduce(0) { $0 + Double($1.score) * $1.metres } / metres).rounded()) : 0, points: mine.reduce(0) { $0 + $1.points })
    }
    func value(_ by: Order) -> Int { switch by { case .points: points; case .metres: metres; case .trips: trips; case .score: score } }
    func text(_ by: Order) -> String { switch by { case .points: "\(points) pts"; case .metres: Format.distance(Double(metres)); case .trips: trips == 1 ? "1 trip" : "\(trips) trips"; case .score: "\(score)" } }
}

nonisolated struct Racer: Identifiable, Equatable {
    var id: String, name: String, car: String, season: Season
    /// Somebody whose season is an old one starts at zero.
    static func board(_ all: [Racer], by: Season.Order, month: String) -> [Racer] {
        all.map { r in var r = r; if r.season.month != month { r.season = Season(month: month) }; return r }
            .sorted { ($0.season.value(by), $0.season.points, $1.name) > ($1.season.value(by), $1.season.points, $0.name) }
    }
}
