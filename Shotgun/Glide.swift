import CoreLocation

/// Where to draw the car between two positions. They come about once a second and are a few metres wrong, so the car drives on by
/// itself, along the road when there is a route, and small errors are worked off without a hop. Times in seconds.
/// `Glide` in docs/nav.js mirrors it: change both.
final class Glide {
    /// The road the car drives on. The number tells one route from another.
    struct Road { var id: Int; var route: RouteTracker }
    private struct Aim { var spot: CLLocationCoordinate2D; var road: Road?; var along: Double; var course: Double; var speed: Double; var when: Double; var reach: Double }

    private(set) var spot: CLLocationCoordinate2D?
    private(set) var course = 0.0
    private(set) var resting = true
    /// How far along its road the car is drawn, nil beside it.
    var driven: Double? { aim?.road == nil ? nil : along }
    private var aim: Aim?, last = 0.0, along = 0.0, off = (0.0, 0.0), roadID: Int?

    /// A new position. speed: nil when the phone does not tell.
    func fix(_ here: CLLocationCoordinate2D, on road: Road? = nil, along: Double = 0, speed told: Double? = nil, course: Double, now: Double) {
        let old = aim, gap = old.map { now - $0.when } ?? 0
        var speed = told ?? 0
        // Measured from two positions that are both a little wrong, so half of the speed before counts too.
        if told == nil, let old, gap > 0, gap < 5 {
            let way = road != nil && old.road?.id == road?.id ? max(0, along - old.along) : RouteTracker.metres(old.spot, here)
            speed = (way / gap + old.speed) / (old.speed > 0 ? 2 : 1)
        }
        // Drives on for longer than the usual pause, then waits: in a tunnel nobody knows. A guessed speed holds less long.
        aim = Aim(spot: here, road: road, along: along, course: course, speed: min(speed, 70), when: now, reach: told != nil ? 1.5 : min(1.5, gap * 1.3))
        if resting { last = now }
        resting = false
    }

    /// The next picture.
    func frame(_ now: Double) {
        guard let aim else { return }
        let dt = max(0, now - last), age = max(0, now - aim.when), ahead = aim.speed * min(age, aim.reach), step = age < aim.reach ? aim.speed * dt : 0
        let near = 1 - exp(-dt / 0.6), first = spot == nil || dt > 1
        last = now
        var goal: CLLocationCoordinate2D, toward = aim.course
        if let road = aim.road {
            let want = min(road.route.length, aim.along + ahead)
            goal = road.route.point(at: want)
            let fresh = roadID != road.id, far = !first && RouteTracker.metres(spot!, goal) > 300
            if first || far || fresh || abs(want - along) > 300 { along = want } else {
                let next = along + step + (want - along) * near
                // A car does not drive backwards because of a wrong guess: it slows down, or waits, almost.
                along = want < along && want > along - 30 ? max(next, along + (step > 0 ? step * 0.2 : -2 * dt)) : next
            }
            let p = road.route.point(at: along)
            // From beside the road, or from another road, it moves over.
            if first || far { off = (0, 0) } else if fresh { off = (spot!.latitude - p.latitude, spot!.longitude - p.longitude) }
            off = (off.0 * (1 - near), off.1 * (1 - near))
            spot = .init(latitude: p.latitude + off.0, longitude: p.longitude + off.1)
            toward = road.route.heading(at: along)
        } else {
            goal = RouteTracker.step(aim.spot, ahead, aim.course)
            if first || RouteTracker.metres(spot!, goal) > 300 { spot = goal } else {
                let p = RouteTracker.step(spot!, step, aim.course)
                spot = .init(latitude: p.latitude + (goal.latitude - p.latitude) * near, longitude: p.longitude + (goal.longitude - p.longitude) * near)
            }
        }
        roadID = aim.road?.id
        let turn = RouteTracker.turn(from: course, to: toward)
        course = (course + turn * (first ? 1 : 1 - exp(-dt / 0.25)) + 360).truncatingRemainder(dividingBy: 360)
        resting = age >= aim.reach && RouteTracker.metres(spot!, goal) < 0.2 && abs(turn) < 0.5
    }
}
