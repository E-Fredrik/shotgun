import CoreLocation
import Foundation

/// A friend's car. Everything up to `Pack` is pure and mirrors `docs/live.js`: change both.
nonisolated struct LiveCar {
    enum Shape: String, CaseIterable, Identifiable {
        case hatch, sedan, suv, van, pickup, sport
        var id: Self { self }
        var name: String { switch self { case .hatch: "Hatchback"; case .sedan: "Sedan"; case .suv: "SUV"; case .van: "MPV"; case .pickup: "Pickup"; case .sport: "Sports car" } }
    }
    enum Tint: String, CaseIterable, Identifiable { case blue, red, green, yellow, orange, purple, white, black; var id: Self { self } }
    struct Goal { var name: String, at: CLLocationCoordinate2D }
    struct Pose { var at: CLLocationCoordinate2D, course: Double }

    /// Seconds since 1970 of the last place, or since when it is parked.
    var when: Int, drives: Bool, shape = Shape.hatch, tint = Tint.blue, pose: Pose?, goal: Goal?

    /// Nil when the record makes no sense.
    init?(_ d: [String: Any]?) {
        guard let d, let when = d["at"] as? Int else { return nil }
        self.when = when; drives = d["drives"] as? Int == 1
        shape = (d["shape"] as? String).flatMap(Shape.init) ?? .hatch; tint = (d["colour"] as? String).flatMap(Tint.init) ?? .blue
        pose = Self.spot(d["lat"], d["lon"]).map { Pose(at: $0, course: Double(d["course"] as? Int ?? 0)) }
        goal = Self.spot(d["goalLat"], d["goalLon"]).map { Goal(name: String((d["goal"] as? String ?? "A place").prefix(60)), at: $0) }
    }
    private static func spot(_ lat: Any?, _ lon: Any?) -> CLLocationCoordinate2D? {
        guard let lat = lat as? Int, let lon = lon as? Int, abs(lat) <= 9_000_000, abs(lon) <= 18_000_000 else { return nil }
        return .init(latitude: Double(lat) / 1e5, longitude: Double(lon) / 1e5)
    }

    /// A phone without signal must not look like a car that drives.
    func isLive(_ now: Int) -> Bool { drives && now - when < 180 }
    /// Old positions leave the map.
    func isOnMap(_ now: Int) -> Bool { pose != nil && now - when < 43_200 }
    static func status(_ car: LiveCar?, _ now: Int) -> String {
        guard let car else { return "Not sharing" }
        if car.isLive(now) { return car.pose == nil ? "Driving near home" : "Driving now" }
        let s = Double(now - car.when), ago = s < 3600 ? "\(max(1, Int((s / 60).rounded()))) min" : s < 86_400 ? "\(Int((s / 3600).rounded())) h" : "\(Int((s / 86_400).rounded())) d"
        return "\(car.drives ? "Last seen" : "Parked") \(ago) ago"
    }
    /// Seconds until the next look. The free plan gives 50,000 reads a day to all of us, and each look costs two for each friend.
    static func pause(_ cars: [LiveCar], now: Int, reads: Int) -> Double { reads > 12_000 ? 300 : reads > 8000 || !cars.contains { $0.isLive(now) } ? 60 : 10 }
    /// Between two looks a car glides from where it was to where it is. t from 0 to 1.
    static func between(_ a: Pose?, _ b: Pose, _ t: Double) -> Pose {
        guard let a, RouteTracker.metres(a.at, b.at) <= 1000 else { return b }
        let k = min(1, max(0, t)), turn = RouteTracker.turn(from: a.course, to: b.course)
        return Pose(at: .init(latitude: a.at.latitude + (b.at.latitude - a.at.latitude) * k, longitude: a.at.longitude + (b.at.longitude - a.at.longitude) * k), course: (a.course + turn * k + 360).truncatingRemainder(dividingBy: 360))
    }
}

/// Decides when a position goes out. Nothing before the first drive, then every 10 seconds on the move, once a minute at a red light,
/// and one last time when parked.
nonisolated struct Beacon {
    /// 300 m around Home no place is sent.
    static let home = 300.0
    /// Seconds without moving until a car counts as parked. A red light and a short jam are shorter.
    static let parked = 300.0
    private var moved: Date?, sent: (at: CLLocationCoordinate2D, when: Date)?, goal = ""

    /// Returns the record to send, or nil. The speed is not in it.
    mutating func next(_ here: CLLocation, course: Double, home: CLLocationCoordinate2D?, shape: LiveCar.Shape, tint: LiveCar.Tint, goal: LiveCar.Goal?) -> [String: Any]? {
        guard (0...100).contains(here.horizontalAccuracy) else { return nil }
        let now = here.timestamp, at = here.coordinate
        if here.speed >= 2.5 { moved = now }
        guard let moved else { return nil }
        let drives = now.timeIntervalSince(moved) < Self.parked, since = sent.map { now.timeIntervalSince($0.when) } ?? .infinity
        let going = drives ? goal : nil, key = going.map { "\($0.name) \($0.at.latitude) \($0.at.longitude)" } ?? ""
        guard !drives || since >= 60 || (since >= 10 && (key != self.goal || RouteTracker.metres(sent!.at, at) > 30)) else { return nil }
        sent = (at, now); self.goal = key
        var d: [String: Any] = ["at": Int((drives ? now : moved).timeIntervalSince1970.rounded()), "drives": drives ? 1 : 0, "shape": shape.rawValue, "colour": tint.rawValue]
        if !drives { self.moved = nil }
        if home.map({ RouteTracker.metres($0, at) >= Self.home }) ?? true {
            d["lat"] = Self.whole(at.latitude); d["lon"] = Self.whole(at.longitude); d["course"] = ((Int(course.rounded()) % 360) + 360) % 360
        }
        if let going { d["goal"] = going.name.isEmpty ? "A place" : String(going.name.prefix(60)); d["goalLat"] = Self.whole(going.at.latitude); d["goalLon"] = Self.whole(going.at.longitude) }
        return d
    }
    private static func whole(_ degrees: Double) -> Int { Int((degrees * 1e5).rounded()) }
}

/// Says when somebody with the same destination falls back or stops. Each thing once.
nonisolated struct Pack {
    private var near = Set<String>(), told = Set<String>(), stood = Set<String>()

    mutating func hint(at: CLLocationCoordinate2D, goal: CLLocationCoordinate2D?, cars: [(id: String, name: String, car: LiveCar?)], now: Int) -> String? {
        guard let goal else { self = Pack(); return nil }
        for (id, name, car) in cars {
            guard let car, let pose = car.pose, now - car.when <= 3600 else { continue }
            let left = RouteTracker.metres(pose.at, goal), behind = left - RouteTracker.metres(at, goal), who = name.replacingOccurrences(of: "_", with: " ")
            // A parked car no longer says where it was going.
            guard car.drives ? car.goal.map({ RouteTracker.metres($0.at, goal) <= 200 }) ?? false : near.contains(id), left >= 300 else { continue }
            if behind < 1500 { if car.drives { near.insert(id) }; told.remove(id) }
            if car.drives { stood.remove(id) } else if stood.insert(id).inserted { return "\(who) has stopped" }
            // Who starts somewhere else was never near, and did not fall behind.
            if behind > 2000, near.contains(id), told.insert(id).inserted { return "\(who) is \(Int((behind / 1000).rounded())) kilometres behind" }
        }
        return nil
    }
}
