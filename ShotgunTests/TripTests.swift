import CoreLocation
import Testing
@testable import Shotgun

private let noon = Date(timeIntervalSince1970: 1_800_000_000)
private func fix(_ north: Double, _ seconds: Double, speed: Double = 12, error: Double = 5) -> CLLocation {
    CLLocation(coordinate: .init(latitude: -7.28 + north / 111_195, longitude: 112.63), altitude: 0, horizontalAccuracy: error, verticalAccuracy: 5, course: 0, speed: speed, timestamp: noon.addingTimeInterval(seconds))
}

@Test func `a drive counts its metres, a red light and a crawl included`() {
    var r = TripRecorder()
    for s in 0...100 { r.add(fix(Double(s) * 12, Double(s)), to: s > 50 ? Place(name: "Home", detail: "", latitude: -7.27, longitude: 112.63) : nil) }
    #expect(abs(r.trip!.metres - 1200) < 12 && r.trip!.seconds == 100 && r.trip!.to == "Home")
    // Five minutes at the light, 60 m of crawling, then on.
    for s in 101...400 { r.add(fix(1200 + Double(s - 100) * 0.2, Double(s), speed: 0.2)) }
    r.add(fix(1272, 401))
    #expect(abs(r.trip!.metres - 1272) < 12 && r.trip!.seconds == 401)
}

@Test func `walking, a lying phone and GPS jumps are no drive`() {
    var r = TripRecorder()
    for s in 0...300 { r.add(fix(Double(s) * 1.4, Double(s), speed: 1.4)); r.add(fix(Double.random(in: -30...30), Double(s) + 0.5, speed: -1)) }
    #expect(r.trip == nil)
    r.add(fix(0, 400)); r.add(fix(12, 401)); r.add(fix(90_000, 402)); r.add(fix(24, 403, error: 400)); r.add(fix(90_012, 403))
    #expect(r.trip!.metres < 30)
}

@Test func `a long stop or an arrival begins a new trip, a restart goes on`() {
    var r = TripRecorder()
    r.add(fix(0, 0)); r.add(fix(120, 10))
    let first = r.trip!
    r.add(fix(140, 700)); #expect(r.trip!.id != first.id && r.trip!.metres == 0)
    var again = TripRecorder(resuming: first)
    again.add(fix(500, 60)); again.add(fix(620, 70)); #expect(again.trip!.id == first.id && abs(again.trip!.metres - 240) < 3)
    again.close(); again.add(fix(700, 80, speed: 3)); #expect(again.trip == nil); again.add(fix(720, 82)); #expect(again.trip!.id != first.id)
}

@Test func `fuel in rupiah`() {
    let trip = Trip(start: noon, end: noon.addingTimeInterval(1440), metres: 24_000)
    #expect(trip.rupiah(kmPerLitre: 12, price: 10_000) == 20_000)
    #expect(Format.rupiah(20_049) == "Rp 20.000" && Format.rupiah(1_234_567) == "Rp 1.234.600" && Format.rupiah(-5) == "Rp 0")
    #expect(trip.rupiah(kmPerLitre: 0, price: 10_000).isFinite)
}

@Test func `when to leave`() {
    let a = Appointment(id: "x", title: "Dentist", place: Place(name: "Dentist", detail: "", latitude: 0, longitude: 0), start: noon, travel: 1500)
    #expect(a.leave == noon.addingTimeInterval(-1800))
    #expect(!a.isDue(at: noon.addingTimeInterval(-5 * 3600)) && a.isDue(at: noon.addingTimeInterval(-3600)) && a.isDue(at: noon.addingTimeInterval(-60)) && !a.isDue(at: noon))
    #expect(!a.isLate(at: noon.addingTimeInterval(-1900)) && a.isLate(at: noon.addingTimeInterval(-1830)))
    #expect(["Tunjungan Plaza, Surabaya", "Jl. Raya Darmo 1"].allSatisfy(Appointment.isAddress))
    #expect(!["https://zoom.us/j/1", "Zoom", "Online", " ", "Microsoft Teams Meeting", "Google Meet"].contains(where: Appointment.isAddress))
}

@Test func `three mornings make a habit, a weekend does not follow it`() {
    var week = Calendar(identifier: .gregorian); week.timeZone = TimeZone(identifier: "Asia/Jakarta")!
    func day(_ d: Int, _ h: Int, _ m: Int) -> Date { week.date(from: DateComponents(year: 2027, month: 3, day: d, hour: h, minute: m))! }
    let home = Place(name: "", detail: "", latitude: -7.30, longitude: 112.70), campus = Place(name: "", detail: "", latitude: -7.285, longitude: 112.632), mall = Place(name: "Mall", detail: "", latitude: -7.262, longitude: 112.738)
    func trip(_ d: Int, _ h: Int, _ m: Int, to goal: Place) -> Trip { Trip(start: day(d, h, m), end: day(d, h, m + 25), metres: 9000, to: goal.name, from: home, goal: goal) }
    // 1 March 2027 is a Monday.
    let trips = [trip(1, 7, 25, to: campus), trip(2, 7, 35, to: campus), trip(3, 7, 30, to: campus), trip(3, 7, 50, to: mall), trip(6, 10, 0, to: mall)]
    let named = Place(name: "Campus", detail: "", latitude: -7.2852, longitude: 112.6322)
    let hit = Habit.guess(trips, at: day(4, 7, 20), from: home.coordinate, known: [named], calendar: week)
    #expect(hit?.place.name == "Campus" && hit?.clock == "07.30")
    #expect(Habit.guess(trips, at: day(4, 7, 20), from: home.coordinate, known: [], calendar: week)?.place.name == "")
    #expect(Habit.guess(trips, at: day(4, 9, 0), from: home.coordinate, known: [], calendar: week) == nil, "another hour")
    #expect(Habit.guess(trips, at: day(6, 7, 30), from: home.coordinate, known: [], calendar: week) == nil, "Saturday")
    #expect(Habit.guess(trips, at: day(4, 7, 30), from: mall.coordinate, known: [], calendar: week) == nil, "from somewhere else")
    #expect(Habit.guess(Array(trips.prefix(2)), at: day(4, 7, 30), from: home.coordinate, known: [], calendar: week) == nil, "twice is chance")
    #expect(Habit.guess(trips, at: day(4, 7, 30).addingTimeInterval(60 * 86400), from: home.coordinate, known: [], calendar: week) == nil, "long ago")
}

@Test func `breaks after two hours, then every hour`() { #expect([0, 7199, 7200, 10_799, 10_800, 14_400].map(Tips.breaksDue) == [0, 0, 1, 1, 2, 3]) }

@Test func `rain where the car will be, not where it is`() {
    let now = Date(timeIntervalSince1970: 1_800_000_000 - 600), hour = 1_800_000_000.0
    func spots(_ after: [Double]) -> [RouteRain.Spot] { after.map { .init(place: .init(latitude: -7.3, longitude: 112.7), after: $0) } }
    func reply(_ all: [[(Double, Int, Int)]]) -> Data {
        let rows = all.map { p in "{\"hourly\":{\"time\":[\(hour),\(hour + 3600)],\"precipitation\":[\(p[0].0),\(p[1].0)],\"weather_code\":[\(p[0].1),\(p[1].1)],\"precipitation_probability\":[\(p[0].2),\(p[1].2)]}}" }
        return Data("[\(rows.joined(separator: ","))]".utf8)
    }
    let dry = (0.0, 2, 10), light = (1.0, 61, 70), storm = (8.0, 95, 80), unsure = (8.0, 95, 30)
    // The first hour ends in ten minutes, the third spot is reached after that.
    let hit = RouteRain.read(reply([[dry, dry], [dry, storm], [dry, storm]]), spots: spots([0, 300, 1200]), at: now)
    #expect(hit == RouteRain(spot: 2, heavy: true, after: 1200, chance: 80) && hit?.words(near: "Waru") == "Heavy rain near Waru in about 20 min")
    #expect(RouteRain.read(reply([[storm, storm], [storm, storm]]), spots: spots([0, 1200]), at: now) == nil, "it rains here already")
    #expect(RouteRain.read(reply([[light, light], [light, storm]]), spots: spots([0, 1200]), at: now)?.heavy == true)
    #expect(RouteRain.read(reply([[dry, dry], [dry, unsure]]), spots: spots([0, 1200]), at: now) == nil)
    #expect(RouteRain.read(Data("{}".utf8), spots: spots([0, 1]), at: now) == nil && RouteRain.read(reply([[dry, dry]]), spots: spots([0, 1]), at: now) == nil)
}

@Test func `hard braking is found, a pothole and a phone in the hand are not`() {
    func run(_ kmh: (Double) -> Double, _ force: (Double) -> Double) -> [JoltFinder.Event] {
        var f = JoltFinder(), out: [JoltFinder.Event] = []
        for n in 0..<1000 { let t = Double(n) / 25; if let e = f.add(x: 0.02, y: force(t), z: n % 2 == 0 ? 0.15 : -0.15, at: t, kmh: kmh(t)) { out.append(e) } }
        return out
    }
    #expect(run({ _ in 60 }, { $0 > 10 && $0 < 12 ? -0.6 : 0.05 }) == [.braking])
    #expect(run({ _ in 60 }, { $0 > 10 && $0 < 10.09 ? 2.5 : 0 }).isEmpty, "pothole")
    #expect(run({ _ in 60 }, { $0 > 10 && $0 < 14 ? -0.25 : 0 }).isEmpty, "a normal stop")
    #expect(run({ _ in 0 }, { $0 > 10 && $0 < 12 ? 0.9 : 0 }).isEmpty, "in the hand")
    #expect(run({ $0 < 10.2 ? 50 : 0 }, { $0 > 10 && $0 < 10.1 ? 6 : 0 }) == [.knock, .crash])
    #expect(run({ _ in 50 }, { $0 > 10 && $0 < 10.1 ? 6 : 0 }) == [.knock], "the phone fell, the car goes on")
}

@Test func `dashcam files: names, the moment and the loop`() {
    let at = Date(timeIntervalSince1970: 1_800_000_000), folder = URL(filePath: "/tmp")
    let clip = Clip(folder.appending(path: Clip.stamp(at) + " Hard braking 62 kmh.mov"))
    #expect(clip?.start == at && clip?.why == "Hard braking 62 kmh" && Clip(folder.appending(path: "holiday.mov")) == nil && Clip(folder.appending(path: Clip.stamp(at) + ".mov"))?.why == "")
    let moment = Clip.Moment(at: at, why: "x")
    #expect(Clip.holds(moment, start: at.addingTimeInterval(-60), end: at) && Clip.holds(moment, start: at.addingTimeInterval(10), end: at.addingTimeInterval(70)))
    #expect(!Clip.holds(moment, start: at.addingTimeInterval(-200), end: at.addingTimeInterval(-140)) && !Clip.holds(moment, start: at.addingTimeInterval(40), end: at.addingTimeInterval(100)))
    let all = (0..<5).compactMap { Clip(folder.appending(path: Clip.stamp(at.addingTimeInterval(Double($0) * 60)) + ".mov")) }
    #expect(Clip.surplus(all, keep: 3).map(\.start) == [at.addingTimeInterval(60), at] && Clip.surplus(all, keep: 9).isEmpty)
}

@Test func `the score of a drive follows how it was driven`() {
    func drive(_ speeds: [Double], limit: Int = 100) -> Trip {
        var r = TripRecorder(), north = 0.0
        for (n, v) in speeds.enumerated() { north += v; r.add(fix(north, Double(n), speed: v), limit: limit) }
        return r.trip!
    }
    let calm = drive(Array(repeating: 12, count: 500)), wild = drive(Array(repeating: 14, count: 100) + [9, 4, 3, 7, 11] + Array(repeating: 14, count: 100))
    #expect(calm.score == 100 && calm.points == 60 && calm.top == 43 && calm.brakes == 0 && (50...62).contains(calm.path.count))
    #expect(wild.brakes == 1 && wild.bolts == 0 && wild.score < 95)
    #expect(drive(Array(repeating: 30, count: 300), limit: 80).score == 60)
    #expect(drive(Array(repeating: 25, count: 5000)).path.count <= 300)
}

@Test func `trips saved by older versions are kept`() throws {
    let old = Data(#"[{"start":700000000,"end":700000600,"metres":5000,"to":"Home"},{"start":1,"end":2,"metres":3,"to":""}]"#.utf8), trips = try JSONDecoder().decode([Trip].self, from: old)
    #expect(trips.count == 2 && trips[0].to == "Home" && trips[0].metres == 5000 && trips[0].score == 100 && trips[0].path.isEmpty)
    #expect(try JSONDecoder().decode([Trip].self, from: JSONEncoder().encode(trips)) == trips)
}

@Test func `season, board and tiers`() {
    var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Jakarta")!
    let now = c.date(from: DateComponents(year: 2027, month: 2, day: 10))!
    let trips = [3, -10, 4].enumerated().map { n, d in Trip(start: c.date(from: DateComponents(year: 2027, month: 2, day: d))!, end: now, metres: n == 2 ? 100 : 10_000) }
    #expect(Season.of(trips, at: now, c) == Season(month: "2027-02", metres: 10_000, trips: 1, score: 100, points: 100) && DriveScore.daysLeft(now, c) == 18)
    func racer(_ n: String, _ m: String, _ p: Int) -> Racer { Racer(id: n, name: n, car: "", season: Season(month: m, metres: 1, trips: 1, score: 90, points: p)) }
    #expect(Racer.board([racer("Old", "2027-01", 999), racer("B", "2027-02", 5), racer("A", "2027-02", 7), racer("C", "2027-02", 5)], by: .points, month: "2027-02").map(\.name) == ["A", "B", "C", "Old"])
    #expect(DriveScore.tier(0).now.name == "Bronze" && DriveScore.tier(1000).now.name == "Silver" && DriveScore.tier(99_999).next == nil)
    #expect(Season.total([Season(month: "2027-02", metres: 1000, trips: 1, score: 100, points: 10), Season(month: "2027-02", metres: 3000, trips: 1, score: 60, points: 18), Season(month: "2027-01", metres: 9, trips: 1, score: 1, points: 1)], month: "2027-02") == Season(month: "2027-02", metres: 4000, trips: 2, score: 70, points: 28))
}

@Test func `a speed camera counts only in front of the car`() {
    let here = CLLocationCoordinate2D(latitude: -7.28, longitude: 112.63), all = SpeedCamera.read(Data(#"{"elements":[{"type":"node","id":1,"lat":-7.278,"lon":112.63,"tags":{"maxspeed":"60"}},{"type":"node","id":2,"lat":-7.282,"lon":112.63}]}"#.utf8))!
    #expect(SpeedCamera.ahead(all, from: here, course: 0, speed: 20)?.camera.limit == 60 && SpeedCamera.ahead(all, from: here, course: 180, speed: 20)?.camera.id == 2)
    #expect(SpeedCamera.ahead(all, from: here, course: 90, speed: 20) == nil && SpeedCamera.ahead(all, from: here, course: 0, speed: 1) == nil && SpeedCamera.read(Data("busy".utf8)) == nil)
}

@Test func `the strength bar sees through easy passwords`() {
    func level(_ p: String, _ own: String...) -> Int { Strength.of(p, personal: own).level }
    #expect(level("") == 0 && Strength.of("abc").label == "Too short" && Strength.of("kucing123").hint == "1 more character")
    for easy in ["password123", "P@ssw0rd123", "1234567890", "aaaaaaaaaaaa", "abcdefghijkl", "abcabcabcabc", "qwerty123456", "indonesia2026"] { #expect(level(easy) == 1, "\(easy)") }
    #expect(level("miaputri_2026!", "miaputri") == 1 && level("mia.putri99", "mia.putri@x.id") == 1)
    #expect(Strength.of("sunflower7x").isAllowed && level("kucing hitam makan ikan") == 4 && level("gT7#qLx2!vRm") == 4 && Strength.of("日本語のパスワード長い").isAllowed)
    #expect(level(String(repeating: "Kq8$", count: 40)) == 1)
}

@Test func `usernames`() {
    #expect(["life", "a_b", "x99", "abcdefghijklmnopqrst"].allSatisfy { Username.trouble($0) == nil })
    #expect(["", "ab", "9lives", "_x_", "has space", "émile", "admin", "you", String(repeating: "a", count: 21), "<b>"].allSatisfy { Username.trouble($0) != nil })
    #expect(Username.tidy(" @LiFe ") == "life" && Username.inLink("https://x.y/?friend=Life_1&z") == "life_1" && Username.inLink("Life") == "life")
    #expect(Username.isEmail("a.b+c@uc.ac.id") && ["", "a", "a@b", "a b@c.de", "@c.de"].allSatisfy { !Username.isEmail($0) })
}
