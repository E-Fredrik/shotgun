import CoreLocation
import Testing
@testable import Shotgun

private func at(_ east: Double, _ north: Double) -> CLLocationCoordinate2D {
    .init(latitude: -7.28 + north / 111_195, longitude: 112.63 + east / (111_195 * cos(-7.28 * .pi / 180)))
}
/// 5 km north, then 200 m east.
private let road = Glide.Road(id: 1, route: RouteTracker(steps: [("", [at(0, 0), at(0, 5000)]), ("Turn right", [at(0, 5000), at(200, 5000)])])!)

/// Drives with 60 pictures a second. Gives the steps of the car in metres, forward positive.
@MainActor private func drive(_ fixes: [(time: Double, along: Double, speed: Double?)], for seconds: Double, on road: Glide.Road?) -> (steps: [Double], end: Double, glide: Glide) {
    let g = Glide()
    var steps: [Double] = [], next = 0, before: Double?
    for f in 0...Int(seconds * 60) {
        let t = Double(f) / 60
        while next < fixes.count, fixes[next].time <= t { let x = fixes[next]; g.fix(at(0, x.along), on: road, along: x.along, speed: x.speed, course: 0, now: 100 + t); next += 1 }
        g.frame(100 + t)
        let d = (g.spot!.latitude + 7.28) * 111_195
        if let before { steps.append(d - before) }
        before = d
    }
    return (steps, before!, g)
}

/// 14 m/s, every position up to 4 m wrong and up to 0.25 s late.
@Test(arguments: [true, false], [14.0, nil]) @MainActor func `the car glides over wrong and late positions`(onRoad: Bool, speed: Double?) {
    let fixes = [0.0, 3, -4, 2, 4, -3, 1, -2, 3, 0, -4, 4].enumerated().map { i, e in let t = Double(i) + Double(i % 3) * 0.12; return (time: t, along: 14 * t + e, speed: speed) }
    let steps = drive(fixes, for: 11.5, on: onRoad ? road : nil).steps.dropFirst(120)
    #expect(steps.min()! > (onRoad && speed != nil ? 0 : -0.06), "never still or backwards")
    #expect(steps.max()! < 14 / 60 * 2.5, "no hop")
}
@Test @MainActor func `the car stops where it stands, and waits in a tunnel`() {
    let stop = drive([(0, 0, 14), (1, 14, 14), (2, 26, 6), (3, 28, 0), (4, 28, 0)], for: 9, on: road)
    #expect(abs(stop.end - 28) < 0.5); #expect(stop.glide.resting); #expect(stop.steps.min()! > -0.05)
    let lost = drive([(0, 0, 14), (1, 14, 14), (2, 28, 14)], for: 10, on: road)
    #expect(lost.end > 28 && lost.end < 50); #expect(lost.glide.resting)
}
@Test @MainActor func `another route starts where the car is drawn, a far position is taken at once`() {
    let g = Glide()
    func run(_ from: Double, _ to: Double) { for t in stride(from: from, to: to, by: 1 / 60) { g.frame(t) } }
    g.fix(at(20, 0), speed: 0, course: 90, now: 0); run(0, 1)
    g.fix(at(0, 0), on: road, along: 0, speed: 0, course: 0, now: 1); g.frame(1.016)
    #expect(RouteTracker.metres(g.spot!, at(20, 0)) < 2); run(1.03, 6); #expect(RouteTracker.metres(g.spot!, at(0, 0)) < 0.5)
    g.fix(at(0, 4000), on: road, along: 4000, speed: 0, course: 0, now: 6); g.frame(6.016); #expect(RouteTracker.metres(g.spot!, at(0, 4000)) < 1)
    // Round the corner on the road, not across it, and the arrow turns with it.
    for n in 0..<9 { g.fix(at(0, 0), on: road, along: 4950 + Double(n) * 14, speed: 14, course: 0, now: 7 + Double(n)); for f in 0..<60 { g.frame(7 + Double(n) + Double(f) / 60)
        if n > 0 { let e = (g.spot!.longitude - 112.63) * 111_195 * cos(-7.28 * .pi / 180), north = (g.spot!.latitude + 7.28) * 111_195; #expect(e < 0.5 || abs(north - 5000) < 0.5, "\(e) \(north)") } } }
    #expect(abs(g.course - 90) < 2)
}
