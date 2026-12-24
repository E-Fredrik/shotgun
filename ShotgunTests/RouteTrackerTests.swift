import CoreLocation
import Testing
@testable import Shotgun

/// Surabaya, on a flat grid of metres so the expected numbers are easy to check by hand.
private func at(_ east: Double, _ north: Double) -> CLLocationCoordinate2D {
    .init(latitude: -7.28 + north / 111_195, longitude: 112.63 + east / (111_195 * cos(-7.28 * .pi / 180)))
}

/// 500 m north, right turn, 300 m east, left turn, 200 m north.
private func lShape() -> RouteTracker {
    RouteTracker(steps: [("", [at(0, 0), at(0, 500)]), ("Turn right", [at(0, 500), at(300, 500)]), ("Turn left", [at(300, 500), at(300, 700)])])!
}

@Test func `next turn and distance follow the car`() {
    var r = lShape()
    var p = r.update(at(4, 100))
    #expect(r.steps[p.step].instruction == "Turn right")
    #expect(abs(p.toStep - 400) < 2)
    #expect(abs(p.remaining - 900) < 2)
    #expect(abs(p.offRoute - 4) < 1)
    p = r.update(at(100, 500))
    #expect(r.steps[p.step].instruction == "Turn left")
    #expect(abs(p.toStep - 200) < 2)
    p = r.update(at(300, 690))
    #expect(r.steps[p.step].instruction == "Arrive at your destination")
    #expect(p.remaining < 12)
}

@Test func `leaving the road shows as off route`() {
    var r = lShape()
    _ = r.update(at(0, 300))
    #expect(r.update(at(-120, 300)).offRoute > 100)
}

@Test func `a road used twice does not make progress jump`() {
    // Out 400 m and straight back on the same road.
    var r = RouteTracker(steps: [("", [at(0, 0), at(0, 2000)]), ("Make a U-turn", [at(0, 2000), at(2, 0)])])!
    #expect(abs(r.update(at(0, 100)).along - 100) < 2)
    for n in stride(from: 200.0, through: 2000, by: 100) { _ = r.update(at(0, n)) }
    #expect(r.update(at(1.5, 1500)).along > 2400)
}

@Test func `arrows match the shape of the road`() {
    let r = lShape()
    #expect(r.symbol(for: 0, driveOnLeft: true) == "arrow.turn.up.right")
    #expect(r.symbol(for: 1, driveOnLeft: true) == "arrow.turn.up.left")
    #expect(r.symbol(for: 2, driveOnLeft: true) == "flag.checkered")
}

@Test(arguments: [(0.0, "arrow.up"), (30, "arrow.up.right"), (-30, "arrow.up.left"), (90, "arrow.turn.up.right"), (-100, "arrow.turn.up.left"), (178, "arrow.uturn.right"), (-178, "arrow.uturn.left")])
func `turn angle to arrow`(angle: Double, symbol: String) { #expect(RouteTracker.symbol(turn: angle) == symbol) }

@Test func `empty and one-point routes are refused`() {
    #expect(RouteTracker(steps: []) == nil)
    #expect(RouteTracker(steps: [("Go", [at(0, 0)])]) == nil)
    #expect(RouteTracker(steps: [("Go", [at(0, 0), at(0, 0)])]) == nil)
}

@Test func `each turn is spoken at most three times`() {
    var a = Announcer(), said: [String] = []
    for d in stride(from: 1200.0, through: 0, by: -10) {
        if let s = a.phrase(step: 0, instruction: "Turn right", distance: d, speed: 13) { said.append(s) }
    }
    #expect(said == ["In 1.2 kilometres, Turn right", "In 250 metres, Turn right", "Turn right"])
    #expect(a.phrase(step: 1, instruction: "Turn left", distance: 20, speed: 5) == "Turn left")
}

@Test func `numbers read well at a glance`() {
    #expect(Format.distance(0) == "0 m")
    #expect(Format.distance(43) == "40 m")
    #expect(Format.distance(960) == "1.0 km")
    #expect(Format.distance(23_400) == "23 km")
    #expect(Format.spokenDistance(1000) == "1 kilometre")
    #expect(Format.duration(20) == "1 min")
    #expect(Format.duration(3600) == "1 h")
    #expect(Format.duration(5400) == "1 h 30 min")
    #expect(Format.clock(245) == "4:05")
}
