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

/// Like MapKit answers: an empty step first, and each step names the turn at the end of its own road.
@Test func `each turn of MapKit is shown before that turn, not after it`() {
    let north = [at(0, 0), at(0, 60)], east = [at(0, 60), at(160, 60)], up = [at(160, 60), at(160, 260)], west = [at(160, 260), at(0, 260)]
    var r = RouteTracker(pieces: RouteTracker.pieces(mapKit: [("", [at(0, 0)]), ("Turn right onto Jalan A", north), ("Turn left onto Jalan B", east), ("Turn left onto Jalan C", up), ("The destination is on your left", west)]))!
    var p = r.update(at(0, 10))
    #expect(r.steps[p.step].instruction == "Turn right onto Jalan A" && abs(p.toStep - 50) < 2)
    #expect(r.steps.indices.map { r.symbol(for: $0, driveOnLeft: true) } == ["arrow.turn.up.right", "arrow.turn.up.left", "arrow.turn.up.left", "flag.checkered"])
    p = r.update(at(40, 60))
    #expect(r.steps[p.step].instruction == "Turn left onto Jalan B" && abs(p.toStep - 120) < 2 && r.road == "Jalan A")
    for n in stride(from: 80.0, through: 160, by: 20) { _ = r.update(at(n, 60)) }
    for n in stride(from: 80.0, through: 260, by: 20) { _ = r.update(at(160, n)) }
    p = r.update(at(100, 260))
    #expect(r.steps[p.step].instruction == "The destination is on your left" && abs(p.toStep - 100) < 2)
}

@Test func `MapKit steps with a stop end at the stop, and empty answers are refused`() {
    let one = RouteTracker.pieces(mapKit: [("", [at(0, 0)]), ("Turn right", [at(0, 0), at(0, 300)]), ("Arrive at the destination", [at(0, 300), at(200, 300)])])
    let two = RouteTracker.pieces(mapKit: [("", [at(200, 300)]), ("Turn left", [at(200, 300), at(400, 300)]), ("The destination is on your right", [at(400, 300), at(400, 500)])])
    let r = RouteTracker(legs: [one, two], stops: ["Bakso Jalil"])!
    #expect(r.steps.map(\.instruction) == ["Turn right", "Arrive at Bakso Jalil", "Turn left", "The destination is on your right"])
    #expect(zip(r.steps.map(\.start), [300, 500, 700, 900]).allSatisfy { abs($0 - $1) < 2 })
    #expect(RouteTracker(pieces: RouteTracker.pieces(mapKit: [])) == nil)
    #expect(RouteTracker(pieces: RouteTracker.pieces(mapKit: [("", [])])) == nil)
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
    let near = RouteTracker(steps: [("", [at(0, 0), at(0, 15)]), ("Turn right", [at(0, 15), at(300, 15)])])!
    #expect(near.symbol(for: 0, driveOnLeft: true) == "arrow.turn.up.right", "a turn just after the start is still a turn")
    #expect(divided().symbol(for: 0, driveOnLeft: true) == "arrow.uturn.right")
    #expect(divided().symbol(for: 0, driveOnLeft: false) == "arrow.uturn.left")
    // Words and arrow must agree even where the road shape says nothing.
    func only(_ text: String) -> String { RouteTracker(steps: [(text, [at(0, 0), at(0, 300)])])!.symbol(for: 0, driveOnLeft: true) }
    #expect(only("Turn right onto Jalan A") == "arrow.turn.up.right")
    #expect(only("Keep left") == "arrow.up.left")
    #expect(only("Proceed to Jalan A") == "arrow.up")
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

@Test func `a second turn close behind is announced together`() {
    let r = RouteTracker(steps: [("", [at(0, 0), at(0, 500)]), ("Turn right", [at(0, 500), at(100, 500)]), ("Turn left", [at(100, 500), at(100, 900)])])!
    #expect(r.closeFollower(of: 0) == 1)
    #expect(r.closeFollower(of: 1) == nil, "400 m to the finish is not close")
    var a = Announcer()
    #expect(a.phrase(step: 0, instruction: "Turn right", distance: 200, speed: 10, then: "Turn left") == "In 200 metres, Turn right, then Turn left")
}

/// 1 km up a divided road, U-turn, 900 m back down the other side, 10 m away.
private func divided() -> RouteTracker {
    RouteTracker(steps: [("", [at(0, 0), at(0, 1000)]), ("Make a U-turn", [at(0, 1000), at(10, 1000), at(10, 100)])])!
}

@Test func `GPS error never skips a U-turn or ends the trip early`() {
    for seed in 1...200 {
        var s = seed * 7919
        func error(_ most: Double) -> Double { s = (s * 16807) % 2_147_483_647; return (Double(s) / 2_147_483_647 - 0.5) * 2 * most }
        var r = divided(), drift = 0.0
        for n in stride(from: 0.0, through: 940, by: 12) {
            drift = max(-12, min(12, drift + error(4)))
            let p = r.update(at(drift + error(4), n + error(6)))
            #expect(p.step == 0 && p.remaining > 800, "seed \(seed) at \(n) m")
        }
    }
}

@Test func `after the U-turn it follows the way back`() {
    var r = divided()
    for n in stride(from: 0.0, through: 1000, by: 12) { _ = r.update(at(0, n)) }
    var p = r.update(at(10, 1000))
    for n in stride(from: 990.0, through: 110, by: -12) { p = r.update(at(10, n)) }
    #expect(p.step == 1 && p.remaining < 30)
}

@Test func `waiting just before a turn keeps showing that turn`() {
    var r = lShape(), a = Announcer(), said = 0
    for n in stride(from: 0.0, through: 492, by: 12) { let p = r.update(at(0, n)); if a.phrase(step: p.step, instruction: "x", distance: p.toStep, speed: 8) != nil { said += 1 } }
    for k in 0..<40 {
        let p = r.update(at(0, k % 2 == 0 ? 492 : 498))
        #expect(p.step == 0)
        if a.phrase(step: p.step, instruction: "x", distance: p.toStep, speed: 0) != nil { said += 1 }
    }
    #expect(said <= 3)
}

@Test func `driving the route backwards is noticed`() {
    var r = lShape(), p = r.update(at(0, 400))
    for n in stride(from: 390.0, to: 250, by: -12) { p = r.update(at(0, n)) }
    #expect(p.wrongWay)
}

@Test func `a stop on the way is named, reached once and passed`() {
    var r = RouteTracker(legs: [[.init(instruction: "", points: [at(0, 0), at(0, 460)]), .init(instruction: "The destination is on your left", points: [at(0, 460), at(0, 500)])],
                                [.init(instruction: "", points: [at(0, 500), at(0, 1000)])]], stops: ["Bakso Jalil"])!
    #expect(r.steps.map(\.instruction) == ["Arrive at Bakso Jalil", "Arrive at your destination"])
    var reached: [String] = []
    for n in stride(from: 0.0, through: 1000, by: 12) { _ = r.update(at(0, n)); if let s = r.reachedStop() { reached.append(s); #expect(n > 460 && n < 500) } }
    #expect(reached == ["Bakso Jalil"])
}

@Test func `a jam counts only on the road still ahead`() {
    var r = lShape(); _ = r.update(at(0, 300))
    #expect(r.isAhead(at(100, 500)))
    #expect(!r.isAhead(at(0, 100)), "already passed")
    #expect(!r.isAhead(at(100, 300)), "another road")
}

@Test func `jams are read from TomTom's answer`() throws {
    let json = #"{"incidents":[{"type":"Feature","properties":{"iconCategory":6,"magnitudeOfDelay":3,"delay":240},"geometry":{"type":"LineString","coordinates":[[112.74,-7.26],[112.75,-7.27]]}},{"type":"Feature","properties":{"iconCategory":8,"magnitudeOfDelay":4,"delay":null},"geometry":{"type":"LineString","coordinates":[[112.7,-7.2],[112.71,-7.2]]}},{"type":"Feature","properties":{"iconCategory":9,"magnitudeOfDelay":0},"geometry":{"type":"Point","coordinates":[112.7,-7.2]}}]}"#
    let jams = try Traffic.read(Data(json.utf8))
    #expect(jams.map(\.level) == [.stopped, .closed])
    #expect(jams[0].delay == 240 && jams[0].road[1].latitude == -7.27)
}

@Test func `the road under the car comes from the last turn`() {
    var r = RouteTracker(steps: [("", [at(0, 0), at(0, 500)]), ("Turn right onto Jalan Raya Darmo", [at(0, 500), at(300, 500)]), ("The destination is on your left", [at(300, 500), at(300, 700)])])!
    _ = r.update(at(0, 100)); #expect(r.road == "")
    for e in stride(from: 0.0, through: 200, by: 12) { _ = r.update(at(e, 500)) }
    #expect(r.road == "Jalan Raya Darmo")
}

@Test func `the road behind the car is gone from the line`() {
    let line = (0...100).map { at(0, Double($0) * 10) }
    var r = RouteTracker(steps: [("", line)])!
    #expect(r.ahead.map(\.points.count) == [41, 41, 21], "nothing driven yet")
    for n in stride(from: 0.0, through: 500, by: 15) { _ = r.update(at(2, n)) }
    let left = r.ahead
    #expect(left.map { ($0.id + 500) / 1000 } == [800, 1000], "the first piece is behind the car")
    #expect(RouteTracker.metres(left[0].points[0], at(0, 495)) < 3)
    #expect(RouteTracker.metres(left[1].points.last!, at(0, 1000)) < 1)
    _ = r.update(at(0, 1000))
    #expect(r.ahead.flatMap(\.points).count <= 2)
}

@Test func `the route takes the colour of its own side of the road`() {
    let line = (0...100).map { at(0, Double($0) * 10) }
    var r = RouteTracker(steps: [("", line)])!
    func parts(_ flow: [RouteTraffic.Line], _ jams: [RouteTraffic.Line] = []) -> [RouteTraffic.Part] { RouteTraffic.parts(points: r.points, cumulative: r.cumulative, flow: flow, jams: jams) }
    #expect(parts([]).isEmpty)
    // Mine: free, then heavy from 300 to 600 m. The other side stands still, and so does a road that crosses and one 40 m away.
    let mine: [RouteTraffic.Line] = [.init(level: nil, points: [at(-4, 0), at(-4, 300)]), .init(level: .heavy, points: [at(-4, 300), at(-4, 600)]), .init(level: nil, points: [at(-4, 600), at(-4, 1000)])]
    let others: [RouteTraffic.Line] = [.init(level: .stopped, points: [at(4, 1000), at(4, 0)]), .init(level: .stopped, points: [at(-300, 100), at(300, 100)]), .init(level: .stopped, points: [at(40, 0), at(40, 1000)])]
    let found = parts(mine + others)
    #expect(found.count == 1 && found[0].level == .heavy)
    #expect(abs(found[0].from - 300) < 16 && abs(found[0].to - 600) < 16)
    // A reported jam makes it worse, never better.
    #expect(parts(mine, [.init(level: .stopped, points: [at(0, 400), at(0, 500)]), .init(level: .slow, points: [at(0, 500), at(0, 580)])]).map(\.level) == [.heavy, .stopped, .heavy])
    #expect(parts(mine, [.init(level: .closed, points: [at(0, 700), at(0, 800)])]).map(\.level) == [.heavy, .closed])

    r.slow = found
    let blue = r.ahead.filter { $0.level == nil }, red = r.ahead.filter { $0.level == .heavy }
    #expect(!blue.isEmpty && !red.isEmpty && Set(r.ahead.map(\.id)).count == r.ahead.count)
    // Together they are the whole route, each piece starts where the one before ended.
    #expect(zip(r.ahead, r.ahead.dropFirst()).allSatisfy { RouteTracker.metres($0.points.last!, $1.points[0]) < 0.01 })
    #expect(r.ahead.allSatisfy { $0.points.count > 1 })
    func long(_ s: [RouteTracker.Stretch]) -> Double { s.reduce(0) { $0 + zip($1.points, $1.points.dropFirst()).reduce(0) { $0 + RouteTracker.metres($1.0, $1.1) } } }
    #expect(abs(long(r.ahead) - 1000) < 1 && abs(long(red) - (found[0].to - found[0].from)) < 1)
    // In the middle of the jam the line starts red, behind it nothing red is left.
    for n in stride(from: 0.0, through: 450, by: 15) { _ = r.update(at(0, n)) }
    #expect(r.ahead.first?.level == .heavy)
    for n in stride(from: 450.0, through: 700, by: 15) { _ = r.update(at(0, n)) }
    #expect(r.ahead.allSatisfy { $0.level == nil })
}

@Test func `a gap in the data does not cut a jam into pieces, a long one does`() {
    let r = RouteTracker(steps: [("", [at(0, 0), at(0, 1000)])])!
    func parts(_ gap: Double) -> [RouteTraffic.Part] { RouteTraffic.parts(points: r.points, cumulative: r.cumulative, flow: [.init(level: .slow, points: [at(0, 0), at(0, 300)]), .init(level: .slow, points: [at(0, 300 + gap), at(0, 1000)])], jams: []) }
    #expect(parts(50).count == 1); #expect(parts(200).count == 2)
}

@Test func `colouring a long trip through a full city is quick`() {
    let r = RouteTracker(steps: [("", (0...2000).map { at(Double($0) * 5, Double($0) * 20) })])!
    let city = (0..<9000).map { n in let x = Double(n % 90) * 110, y = Double(n / 90) * 400; return RouteTraffic.Line(level: .slow, points: (0...8).map { at(x, y + Double($0) * 40) }) }
    let start = ContinuousClock.now
    _ = RouteTraffic.parts(points: r.points, cumulative: r.cumulative, flow: city, jams: [])
    let took = ContinuousClock.now - start
    print("COLOURING TOOK", took); #expect(took < .seconds(2))
}
