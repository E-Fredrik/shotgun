import CoreLocation
import Testing
@testable import Shotgun

// The same cases as web-tests/live.test.mjs.
private func at(_ north: Double) -> CLLocationCoordinate2D { .init(latitude: -7.28 + north / 111_195, longitude: 112.63) }
private let start = Date(timeIntervalSince1970: 1_800_000_000)
private func fix(_ place: CLLocationCoordinate2D, _ speed: Double, _ second: Int, accuracy: Double = 5) -> CLLocation {
    CLLocation(coordinate: place, altitude: 0, horizontalAccuracy: accuracy, verticalAccuracy: 5, course: 0, speed: speed, timestamp: start.addingTimeInterval(Double(second)))
}
private func drive(_ speeds: [Double], home: CLLocationCoordinate2D? = nil, goal: LiveCar.Goal? = nil) -> [(n: Int, d: [String: Any])] {
    var b = Beacon(), out: [(n: Int, d: [String: Any])] = [], north = 0.0
    for (n, v) in speeds.enumerated() { north += v; if let d = b.next(fix(at(north), v, n), course: 361, home: home, shape: .van, tint: .red, goal: goal) { out.append((n, d)) } }
    return out
}
private func flat(_ v: Double, _ n: Int) -> [Double] { Array(repeating: v, count: n) }

@Test func `a car is sent from the first drive on, without its speed`() {
    #expect(drive(flat(0, 600)).isEmpty); #expect(drive(flat(1.4, 600)).isEmpty)
    let d = drive(flat(0, 50) + flat(12, 100))
    #expect(d[0].n == 50); #expect((9...11).contains(d.count)); #expect(d[0].d["drives"] as? Int == 1); #expect(d[0].d["shape"] as? String == "van"); #expect(d[0].d["course"] as? Int == 1)
    #expect(Set(d[0].d.keys) == ["at", "drives", "shape", "colour", "lat", "lon", "course"])
}
@Test func `a red light is quiet, parking is told once`() {
    let d = drive(flat(12, 60) + flat(0, 2000)), last = d.last!
    #expect(d.count { $0.n > 60 && $0.d["drives"] as? Int == 1 } == 4); #expect(d.count { $0.d["drives"] as? Int == 0 } == 1)
    #expect(last.d["at"] as? Int == 1_800_000_059); #expect(last.n < 365)
}
@Test func `near home no place is sent`() {
    let d = drive(flat(10, 60) + flat(0, 400), home: at(600)), last = d.last!.d, since = last["at"] as! Int
    #expect(d[0].d["lat"] != nil); #expect(last["lat"] == nil && last["lon"] == nil && last["course"] == nil)
    #expect(LiveCar.status(LiveCar(last), since + 120) == "Parked 2 min ago"); #expect(!LiveCar(last)!.isOnMap(since))
}
@Test func `the destination goes along only when asked`() {
    let goal = LiveCar.Goal(name: String(repeating: "x", count: 99), at: at(50_000)), d = drive(flat(12, 30) + flat(0, 320), goal: goal)
    #expect((d[0].d["goal"] as? String)?.count == 60); #expect(d.last!.d["goal"] == nil); #expect(drive(flat(12, 9))[0].d["goal"] == nil)
    var b = Beacon(); _ = b.next(fix(at(0), 3, 0), course: 0, home: nil, shape: .van, tint: .red, goal: nil)
    #expect(b.next(fix(at(0), 3, 5), course: 0, home: nil, shape: .van, tint: .red, goal: goal) == nil); #expect(b.next(fix(at(0), 3, 11), course: 0, home: nil, shape: .van, tint: .red, goal: goal)?["goal"] != nil)
    var c = Beacon(); #expect(c.next(fix(at(0), 20, 0, accuracy: 500), course: 0, home: nil, shape: .van, tint: .red, goal: nil) == nil)
}
@Test func `records of friends: age, nonsense, the map`() {
    let car = LiveCar(["at": 1000, "drives": 1, "shape": "tank", "colour": "?", "lat": -728_000, "lon": 11_263_000, "course": 90])!
    #expect(car.shape == .hatch && car.tint == .blue); #expect(car.pose?.at.latitude == -7.28)
    #expect(LiveCar.status(car, 1010) == "Driving now"); #expect(LiveCar.status(car, 1600) == "Last seen 10 min ago"); #expect(LiveCar.status(car, 990) == "Driving now"); #expect(LiveCar.status(nil, 5) == "Not sharing")
    var parked = car; parked.drives = false; #expect(LiveCar.status(parked, 8200) == "Parked 2 h ago"); #expect(LiveCar.status(parked, 201_000) == "Parked 2 d ago")
    #expect(car.isOnMap(1100) && !car.isOnMap(51_000) && !car.isLive(1200)); #expect(LiveCar(nil) == nil && LiveCar([:]) == nil && LiveCar(["at": "x"]) == nil); #expect(LiveCar(["at": 1, "lat": 99_000_000, "lon": 1])!.pose == nil)
    #expect([LiveCar.pause([car], now: 1010, reads: 0), LiveCar.pause([parked], now: 1010, reads: 0), LiveCar.pause([car], now: 1010, reads: 9000), LiveCar.pause([car], now: 1010, reads: 13_000)] == [10, 60, 60, 300])
}
@Test func `who falls behind or stops is told once`() {
    var p = Pack(); let goal = at(50_000)
    func c(_ north: Double, drives: Bool = true, to: CLLocationCoordinate2D? = nil) -> [(id: String, name: String, car: LiveCar?)] {
        var car = LiveCar(["at": 5000, "drives": drives ? 1 : 0])!; car.pose = .init(at: at(north), course: 0); car.goal = drives ? .init(name: "", at: to ?? goal) : nil; return [("b", "budi_s", car)]
    }
    func hint(_ me: Double, _ cars: [(id: String, name: String, car: LiveCar?)]) -> String? { p.hint(at: at(me), goal: goal, cars: cars, now: 5000) }
    #expect(hint(9000, c(0)) == nil); #expect(hint(9000, c(8500)) == nil); #expect(hint(12_000, c(8800)) == "budi s is 3 kilometres behind"); #expect(hint(13_000, c(9000)) == nil)
    _ = hint(13_000, c(12_900)); #expect(hint(16_000, c(13_000)) == "budi s is 3 kilometres behind"); #expect(hint(16_000, c(13_000, drives: false)) == "budi s has stopped"); #expect(hint(16_000, c(13_000, drives: false)) == nil)
    #expect(hint(16_000, c(49_900, drives: false)) == nil)
    p = Pack(); #expect(hint(16_000, c(13_000, drives: false)) == nil); #expect(hint(0, c(0, to: at(0))) == nil); #expect(p.hint(at: at(1), goal: nil, cars: c(0), now: 5000) == nil)
}
@Test func `cars glide the short way round`() {
    let a = LiveCar.Pose(at: at(0), course: 350), b = LiveCar.Pose(at: at(100), course: 10)
    #expect(abs(LiveCar.between(a, b, 0.5).course) < 0.001); #expect(LiveCar.between(a, b, 9).at.latitude == b.at.latitude); #expect(LiveCar.between(nil, b, 0.1).course == 10); #expect(LiveCar.between(.init(at: at(-9000), course: 0), b, 0).at.latitude == b.at.latitude)
}
