#if DEBUG
import CoreLocation
import Foundation

/// `-rankdemo` opens TripRank with made-up drives and friends, for pictures. Nothing goes to a server. `-rankpart trips` picks the tab.
@MainActor enum RankDemo {
    static let isOn = ProcessInfo.processInfo.arguments.contains("-rankdemo")
    static let me = Friends.Me(uid: "me", email: "demo@example.com", verified: true, name: "life", car: "Honda Mobilio")
    static let requests = [Friends.Request(id: "r", name: "dewi_s")]
    static var others: [Racer] {
        let month = DriveScore.month(.now)
        return [("b", "budi", "Toyota Avanza", 412_000, 31, 94, 3870), ("s", "sari_w", "Honda Brio", 268_000, 24, 97, 2600), ("a", "andre", "", 95_000, 9, 81, 770)].map { Racer(id: $0.0, name: $0.1, car: $0.2, season: Season(month: month, metres: $0.3, trips: $0.4, score: $0.5, points: $0.6)) }
    }
    static var mates: [LiveFriends.Mate] {
        let now = LiveFriends.now
        return [.init(id: "b", name: "budi", car: LiveCar(["at": now, "drives": 1, "shape": "van", "colour": "red", "lat": -728_200, "lon": 11_264_500, "course": 40, "goal": "Pakuwon Mall", "goalLat": -728_900, "goalLon": 11_267_500])),
                .init(id: "s", name: "sari_w", car: LiveCar(["at": now - 3900, "drives": 0, "shape": "hatch", "colour": "yellow", "lat": -727_500, "lon": 11_262_000, "course": 90])), .init(id: "a", name: "andre")]
    }
    static var trips: [Trip] {
        (0..<16).map { n in
            let start = Date.now.addingTimeInterval(-Double(n) * 93_000 - 3600), metres = 4200 + Double((n * 7919) % 23) * 900
            var t = Trip(start: start, end: start.addingTimeInterval(metres / 8.4)); t.metres = metres; t.to = ["Universitas Ciputra", "", "Timedoor Academy", "Pakuwon Mall", "Home"][n % 5]; t.top = 58 + n % 30; t.brakes = n % 4; t.bolts = n % 3; t.fast = Double(n % 5) * 300
            t.path = (0...40).map { i in let x = Double(i) / 40; return [-7.285 + x * 0.03 * cos(Double(n)) + sin(x * 9 + Double(n)) * 0.004, 112.6316 + x * 0.04 * sin(Double(n) + 1) + cos(x * 7) * 0.003] }
            return t
        }
    }
}
#endif
