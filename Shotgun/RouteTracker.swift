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
}

/// Follows a position along a route line and says what comes next. No UI, no network.
nonisolated struct RouteTracker {
    struct Step { var instruction: String; var start: Double }
    struct Progress: Equatable {
        var along: Double
        var offRoute: Double
        var step: Int
        var toStep: Double
        var remaining: Double
        var snapped: CLLocationCoordinate2D
        static func == (a: Self, b: Self) -> Bool { a.along == b.along && a.step == b.step && a.offRoute == b.offRoute }
    }

    let points: [CLLocationCoordinate2D]
    let cumulative: [Double]
    let steps: [Step]
    private var along = 0.0
    var length: Double { cumulative.last ?? 0 }

    init?(steps raw: [(instruction: String, points: [CLLocationCoordinate2D])]) {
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
            if !leg.instruction.isEmpty { steps.append(Step(instruction: leg.instruction, start: start ?? cumulative.last ?? 0)) }
        }
        guard points.count > 1, let end = cumulative.last else { return nil }
        if (steps.last?.start ?? 0) < end - 1 { steps.append(Step(instruction: "Arrive at your destination", start: end)) }
        self.points = points; self.cumulative = cumulative; self.steps = steps
    }

    /// Looks near the last position first, so a road the route uses twice does not make it jump ahead.
    mutating func update(_ here: CLLocationCoordinate2D) -> Progress {
        var hit = nearest(here, from: along - 60, to: along + 600)
        if hit.offset > 40 {
            let anywhere = nearest(here, from: 0, to: length)
            if anywhere.offset < 25 { hit = anywhere }
        }
        along = hit.along
        let step = steps.firstIndex { $0.start > along + 5 } ?? steps.count - 1
        return Progress(along: along, offRoute: hit.offset, step: step, toStep: max(0, steps[step].start - along),
                        remaining: max(0, length - along), snapped: hit.point)
    }

    private func nearest(_ here: CLLocationCoordinate2D, from: Double, to: Double) -> (along: Double, offset: Double, point: CLLocationCoordinate2D) {
        var best = (along: along, offset: Double.infinity, point: here)
        let kx = 111_195 * cos(here.latitude * .pi / 180), ky = 111_195.0
        for i in 1..<points.count where cumulative[i] >= from && cumulative[i - 1] <= to {
            let a = points[i - 1], b = points[i]
            let ax = (a.longitude - here.longitude) * kx, ay = (a.latitude - here.latitude) * ky
            let dx = (b.longitude - a.longitude) * kx, dy = (b.latitude - a.latitude) * ky
            let t = min(1, max(0, -(ax * dx + ay * dy) / max(dx * dx + dy * dy, 1e-9)))
            let offset = hypot(ax + t * dx, ay + t * dy)
            if offset < best.offset {
                best = (cumulative[i - 1] + t * (cumulative[i] - cumulative[i - 1]), offset,
                        .init(latitude: a.latitude + t * (b.latitude - a.latitude), longitude: a.longitude + t * (b.longitude - a.longitude)))
            }
        }
        return best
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
        if s.start >= length - 1 { return "flag.checkered" }
        let text = s.instruction.lowercased()
        if text.contains("roundabout") || text.contains("bundaran") { return driveOnLeft ? "arrow.clockwise" : "arrow.counterclockwise" }
        let before = Self.bearing(point(at: s.start - 25), point(at: s.start - 2))
        let after = Self.bearing(point(at: s.start + 2), point(at: s.start + 25))
        return s.start < 25 ? "arrow.up" : Self.symbol(turn: (after - before + 540).truncatingRemainder(dividingBy: 360) - 180)
    }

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

    mutating func phrase(step: Int, instruction: String, distance: Double, speed: Double) -> String? {
        if step != self.step { self.step = step; stage = 0 }
        let now = max(35, speed * 4), ready = max(250, speed * 18)
        let wanted = distance <= now ? 3 : distance <= ready ? 2 : 1
        guard wanted > stage else { return nil }
        stage = wanted
        return wanted == 3 ? instruction : "In \(Format.spokenDistance(distance)), \(instruction)"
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
