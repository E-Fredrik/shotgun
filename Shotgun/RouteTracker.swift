import CoreLocation

nonisolated struct Place: Codable, Hashable, Identifiable {
    var name: String
    var detail: String
    var latitude: Double
    var longitude: Double
    var id: String { "\(name)|\(latitude)|\(longitude)" }
    var coordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
}

/// What the driver needs to know right now.
nonisolated struct Guidance: Equatable {
    var symbol: String
    var instruction: String
    var distance: Double
    var remainingDistance: Double
    var remainingTime: Double
    /// The turn right after this one, when they are close together and the lane matters now.
    var then: Turn?
    /// The road the car is on now. Empty when not known.
    var road = ""
    struct Turn: Equatable { var symbol: String; var instruction: String }
}

/// Follows a position along a route line and says what comes next. No UI, no network.
nonisolated struct RouteTracker {
    struct Step { var instruction: String; var start: Double; var stop: String? = nil }
    /// One instruction and the road that follows it. stop: the name of a place to pass, reached here.
    struct Piece { var instruction: String; var points: [CLLocationCoordinate2D]; var stop: String? = nil }
    struct Progress: Equatable {
        var along: Double
        var offRoute: Double
        /// Driving the route backwards.
        var wrongWay: Bool
        var step: Int
        var toStep: Double
        var remaining: Double
        var snapped: CLLocationCoordinate2D
        static func == (a: Self, b: Self) -> Bool { a.along == b.along && a.step == b.step && a.offRoute == b.offRoute }
    }

    let points: [CLLocationCoordinate2D]
    let cumulative: [Double]
    let steps: [Step]
    /// Stops still ahead.
    private(set) var stops: [Step]
    private(set) var along = 0.0
    private var step = 0
    private var last: CLLocationCoordinate2D?
    private var mark: CLLocationCoordinate2D?
    private var travel: Double?
    var length: Double { cumulative.last ?? 0 }

    /// MapKit's step names the turn at the end of its own road ("Turn left" with 159 m: drive 159 m, then turn). Here an instruction
    /// stands before the road that follows it, so each one moves on by one step. Without that every card shows the turn after the real one.
    static func pieces(mapKit steps: [(instruction: String, points: [CLLocationCoordinate2D])]) -> [Piece] {
        guard let end = steps.last(where: { !$0.points.isEmpty })?.points.last else { return [] }
        return zip([""] + steps.map(\.instruction), steps.map(\.points) + [[end]]).map { Piece(instruction: $0, points: $1) }
    }

    init?(steps: [(instruction: String, points: [CLLocationCoordinate2D])]) {
        self.init(pieces: steps.map { Piece(instruction: $0.instruction, points: $0.points) })
    }

    /// Joins the parts of a trip with stops into one route.
    init?(legs: [[Piece]], stops: [String]) {
        self.init(pieces: legs.enumerated().flatMap { index, leg -> [Piece] in
            guard index < stops.count, let end = leg.last?.points.last else { return leg }
            // Each part ends with "The destination is on your left". On the way that is the name of the stop.
            var pieces = leg
            pieces[pieces.count - 1].instruction = ""
            return pieces + [Piece(instruction: "Arrive at \(stops[index])", points: [end], stop: stops[index])]
        })
    }

    init?(pieces raw: [Piece]) {
        var points: [CLLocationCoordinate2D] = [], cumulative: [Double] = [], steps: [Step] = []
        for leg in raw {
            var start: Double?
            for p in leg.points {
                if let last = points.last {
                    let d = Self.metres(last, p)
                    if d < 0.01 { start = start ?? cumulative.last; continue }
                    cumulative.append(cumulative.last! + d)
                } else { cumulative.append(0) }
                points.append(p)
                start = start ?? cumulative.last
            }
            if !leg.instruction.isEmpty { steps.append(Step(instruction: leg.instruction, start: start ?? cumulative.last ?? 0, stop: leg.stop)) }
        }
        guard points.count > 1, let end = cumulative.last else { return nil }
        if (steps.last?.start ?? 0) < end - 1 { steps.append(Step(instruction: "Arrive at your destination", start: end)) }
        self.points = points; self.cumulative = cumulative; self.steps = steps; self.stops = steps.filter { $0.stop != nil }
    }

    mutating func update(_ here: CLLocationCoordinate2D) -> Progress {
        // Direction of travel, from points far enough apart that GPS error does not decide it.
        if let from = mark {
            if Self.metres(from, here) > 20 { travel = Self.bearing(from, here); mark = here }
        } else { mark = here }
        // Progress can only grow by about as much as the car moved. Otherwise the far side of a divided road,
        // a few metres away but after a U-turn, looks just as close as the right side.
        let reach = last.map { Self.metres($0, here) * 1.5 + 25 } ?? length
        last = here
        var hit = nearest(here, from: along - 40, to: along + reach)
        if hit.offset > 40 {
            let anywhere = nearest(here, from: 0, to: length)
            if anywhere.offset < 25 { hit = anywhere }
        } else if hit.against {
            // Driving back along the road just came from: probably past a U-turn that was missed here.
            let back = nearest(here, from: along, to: along + 600)
            if !back.against, back.offset < 25 { hit = back }
        }
        along = hit.along
        // A turn stays on screen until it is behind the car. Waiting at the line must not flip between two turns.
        while step < steps.count - 1, along > steps[step].start + 8 { step += 1 }
        while step > 0, along < steps[step - 1].start - 40 { step -= 1 }
        return Progress(along: along, offRoute: hit.offset, wrongWay: hit.against, step: step, toStep: max(0, steps[step].start - along),
                        remaining: max(0, length - along), snapped: hit.point)
    }

    /// The name of a stop that is now behind the car. Each one is told once.
    mutating func reachedStop() -> String? {
        guard let next = stops.first, along > next.start - 25 else { return nil }
        stops.removeFirst()
        return next.stop
    }
    mutating func skipStop() { if !stops.isEmpty { stops.removeFirst() } }

    /// MapKit names roads only inside its instructions: "Turn right onto Jalan Raya Darmo" is where the car then drives.
    var road: String {
        for step in steps[..<step].reversed() {
            if let name = step.instruction.firstMatch(of: /\b(?:onto|on) (?!your |the )(.+)$/)?.1 { return String(name) }
        }
        return ""
    }

    /// Whether the route still passes this point.
    func isAhead(_ spot: CLLocationCoordinate2D) -> Bool {
        let hit = nearest(spot, from: along, to: length)
        return hit.offset < 25 && hit.along > along
    }

    /// The same for a slow road that has a direction: the other side of the road does not count.
    func isAhead(_ road: [CLLocationCoordinate2D]) -> Bool {
        guard road.count > 1 else { return false }
        let m = (road.count - 1) / 2, a = nearest(road[m], from: along, to: length), b = nearest(road[m + 1], from: along, to: length)
        return a.offset < 25 && b.offset < 25 && b.along > a.along
    }

    private struct Hit { var along: Double; var offset: Double; var point: CLLocationCoordinate2D; var against: Bool }

    private func nearest(_ here: CLLocationCoordinate2D, from: Double, to: Double) -> Hit {
        var best = Hit(along: along, offset: .infinity, point: here, against: false), bestCost = Double.infinity
        let kx = 111_195 * cos(here.latitude * .pi / 180), ky = 111_195.0
        for i in 1..<points.count where cumulative[i] >= from && cumulative[i - 1] <= to {
            let a = points[i - 1], b = points[i], size = max(cumulative[i] - cumulative[i - 1], 1e-9)
            let ax = (a.longitude - here.longitude) * kx, ay = (a.latitude - here.latitude) * ky
            let dx = (b.longitude - a.longitude) * kx, dy = (b.latitude - a.latitude) * ky
            // Stay inside the allowed stretch, also in the middle of a long straight piece.
            let low = max(0, (from - cumulative[i - 1]) / size), high = min(1, (to - cumulative[i - 1]) / size)
            let t = min(high, max(low, -(ax * dx + ay * dy) / max(dx * dx + dy * dy, 1e-9)))
            let offset = hypot(ax + t * dx, ay + t * dy), spot = cumulative[i - 1] + t * size
            let against = travel.map { abs(Self.turn(from: Self.bearing(a, b), to: $0)) > 120 } ?? false
            let cost = offset + (against ? 30 : 0) + 0.05 * abs(spot - along)
            if cost < bestCost {
                bestCost = cost
                best = Hit(along: spot, offset: offset, point: .init(latitude: a.latitude + t * (b.latitude - a.latitude), longitude: a.longitude + t * (b.longitude - a.longitude)), against: against)
            }
        }
        return best
    }

    /// The step after this one, if it comes within 250 m of it.
    func closeFollower(of step: Int) -> Int? {
        let next = step + 1
        return next < steps.count && steps[next].start - steps[step].start < 250 ? next : nil
    }

    /// A piece of the route that is still to come, and how slow it is there. The number is the end of the piece in millimetres:
    /// it stays the same while the car drives, so the map only draws the first piece again.
    struct Stretch: Identifiable { var id: Int; var points: [CLLocationCoordinate2D]; var level: Traffic.Level? = nil }
    /// The slow parts of this route, in order.
    var slow: [RouteTraffic.Part] = []

    /// The route from the car on, in pieces of up to 40 points, cut where the traffic changes. No piece lies over another one,
    /// because the map does not keep their order when it draws one again.
    var ahead: [Stretch] { stretches(from: along) }
    /// The same for a part of the route.
    func stretches(from: Double, to: Double = .infinity) -> [Stretch] {
        let stop = min(to, length)
        guard from < stop, var next = cumulative.firstIndex(where: { $0 > from }) else { return [] }
        var out: [Stretch] = [], here = from, line = [point(at: from)], part = slow.firstIndex { $0.to > from } ?? slow.count
        while next < points.count, here < stop {
            while part < slow.count, slow[part].to <= here { part += 1 }
            let inside = part < slow.count && slow[part].from <= here
            let change = part < slow.count ? (inside ? slow[part].to : slow[part].from) : .infinity
            let corner = cumulative[next], end = min(corner, change, stop)
            if end == corner { line.append(points[next]) } else { line.append(point(at: end)) }
            if end == change || end == stop || (next % 40 == 0 && end == corner) || next == points.count - 1 && end == corner {
                out.append(Stretch(id: Int((end * 1000).rounded()), points: line, level: inside ? slow[part].level : nil))
                line = [line[line.count - 1]]
            }
            here = end
            if end == corner { next += 1 }
        }
        return out
    }

    func point(at distance: Double) -> CLLocationCoordinate2D {
        let d = min(max(0, distance), length)
        let i = max(1, cumulative.firstIndex { $0 >= d } ?? 1)
        let t = (d - cumulative[i - 1]) / max(cumulative[i] - cumulative[i - 1], 1e-9)
        let a = points[i - 1], b = points[i]
        return .init(latitude: a.latitude + t * (b.latitude - a.latitude), longitude: a.longitude + t * (b.longitude - a.longitude))
    }

    /// Compass direction of the road at this distance.
    func heading(at distance: Double) -> Double {
        let d = min(max(0, distance), max(0, length - 20))
        return Self.bearing(point(at: d), point(at: d + 20))
    }

    /// Read from the shape of the road, because MapKit only gives the turn as text.
    func symbol(for step: Int, driveOnLeft: Bool) -> String {
        let s = steps[step]
        if s.stop != nil { return "mappin.and.ellipse" }
        if s.start >= length - 1 { return "flag.checkered" }
        let text = s.instruction.lowercased()
        // The road shape cannot tell a U-turn from a turn when the two sides are far apart. The text can.
        if ["u-turn", "u turn", "putar balik"].contains(where: text.contains) { return driveOnLeft ? "arrow.uturn.right" : "arrow.uturn.left" }
        if text.contains("roundabout") || text.contains("bundaran") { return driveOnLeft ? "arrow.clockwise" : "arrow.counterclockwise" }
        let before = Self.bearing(point(at: s.start - 25), point(at: s.start - 2))
        let after = Self.bearing(point(at: s.start + 2), point(at: s.start + 25))
        let bend = s.start < 3 ? 0 : Self.turn(from: before, to: after)
        // The text decides left or right, the road shape how sharp. An arrow must never contradict the words next to it.
        guard text.contains("left") != text.contains("right") else { return Self.symbol(turn: bend) }
        let side: Double = text.contains("right") ? 1 : -1
        if bend * side >= 18 { return Self.symbol(turn: bend) }
        let gentle = ["keep", "slight", "bear", "exit", "merge", "ramp"].contains(where: text.contains)
        return Self.symbol(turn: side * (gentle ? 30 : 90))
    }

    /// Degrees from one direction to another: negative is left, positive is right.
    static func turn(from a: Double, to b: Double) -> Double { (b - a + 540).truncatingRemainder(dividingBy: 360) - 180 }

    static func symbol(turn: Double) -> String {
        let right = turn > 0
        switch abs(turn) {
        case ..<18: return "arrow.up"
        case ..<50: return right ? "arrow.up.right" : "arrow.up.left"
        case ..<150: return right ? "arrow.turn.up.right" : "arrow.turn.up.left"
        default: return right ? "arrow.uturn.right" : "arrow.uturn.left"
        }
    }

    static func metres(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let r = Double.pi / 180
        let h = pow(sin((b.latitude - a.latitude) * r / 2), 2) + cos(a.latitude * r) * cos(b.latitude * r) * pow(sin((b.longitude - a.longitude) * r / 2), 2)
        return 2 * 6_371_000 * asin(min(1, sqrt(h)))
    }

    /// The spot this far away in a compass direction. Good for a few kilometres.
    static func step(_ from: CLLocationCoordinate2D, _ metres: Double, _ direction: Double) -> CLLocationCoordinate2D {
        let r = Double.pi / 180
        return .init(latitude: from.latitude + metres * cos(direction * r) / 111_195, longitude: from.longitude + metres * sin(direction * r) / (111_195 * max(0.01, cos(from.latitude * r))))
    }
    /// Spots on the road still to come, for loading things before the car gets there.
    func spots(next metres: Double, every gap: Double) -> [CLLocationCoordinate2D] {
        stride(from: along, through: min(length, along + metres), by: gap).map { point(at: $0) }
    }

    static func bearing(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let r = Double.pi / 180, dl = (b.longitude - a.longitude) * r
        let y = sin(dl) * cos(b.latitude * r)
        let x = cos(a.latitude * r) * sin(b.latitude * r) - sin(a.latitude * r) * cos(b.latitude * r) * cos(dl)
        return (atan2(y, x) / r + 360).truncatingRemainder(dividingBy: 360)
    }
}

/// Decides when to speak: once far out, once to get ready, once at the turn.
nonisolated struct Announcer {
    private var step = -1
    private var stage = 0

    mutating func phrase(step: Int, instruction: String, distance: Double, speed: Double, then: String? = nil) -> String? {
        if step != self.step { self.step = step; stage = 0 }
        let now = max(35, speed * 4), ready = max(250, speed * 18)
        let wanted = distance <= now ? 3 : distance <= ready ? 2 : 1
        guard wanted > stage else { return nil }
        stage = wanted
        let text = wanted == 3 ? instruction : "In \(Format.spokenDistance(distance)), \(instruction)"
        return wanted > 1 && then != nil ? "\(text), then \(then!)" : text
    }
}

nonisolated enum Format {
    static func distance(_ m: Double) -> String {
        if m >= 10_000 { return "\(Int((m / 1000).rounded())) km" }
        if m >= 950 { return String(format: "%.1f km", m / 1000) }
        return "\(rounded(m)) m"
    }
    static func spokenDistance(_ m: Double) -> String {
        guard m >= 950 else { return "\(rounded(m)) metres" }
        let km = (m / 100).rounded() / 10
        return km == 1 ? "1 kilometre" : km == km.rounded() ? "\(Int(km)) kilometres" : "\(km) kilometres"
    }
    static func duration(_ s: Double) -> String {
        let min = max(1, Int((s / 60).rounded()))
        return min < 60 ? "\(min) min" : min % 60 == 0 ? "\(min / 60) h" : "\(min / 60) h \(min % 60) min"
    }
    static func clock(_ s: Double) -> String { String(format: "%d:%02d", Int(max(0, s)) / 60, Int(max(0, s)) % 60) }
    private static func rounded(_ m: Double) -> Int {
        let unit: Double = m < 100 ? 10 : 50
        return Int((max(0, m) / unit).rounded() * unit)
    }
}
