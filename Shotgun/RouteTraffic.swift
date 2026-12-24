import CoreLocation

/// Finds out how the traffic flows on a route, so that the route line itself can take the colour. No UI, no network.
nonisolated enum RouteTraffic {
    /// A measured road. level nil: it flows freely. The points run the way the cars drive: TomTom and HERE send the two
    /// sides of a road as two lines in opposite order, so a jam on the other side is not taken for one on this side.
    struct Line { var level: Traffic.Level?; var points: [CLLocationCoordinate2D] }
    /// A slow part of the route, in metres from its start.
    struct Part: Equatable { var from: Double, to: Double, level: Traffic.Level }

    private struct Cell: Hashable { var x: Int, y: Int }
    private struct Piece { var a: CLLocationCoordinate2D, b: CLLocationCoordinate2D, bearing: Double, level: Traffic.Level? }

    /// Looks at the route every `gap` metres for the nearest road in the same direction.
    /// Where a flowing road and a reported jam both fit, the worse one counts.
    static func parts(points: [CLLocationCoordinate2D], cumulative: [Double], flow: [Line], jams: [Line]) -> [Part] {
        let gap = 15.0, size = 0.0005
        guard points.count > 1, let length = cumulative.last, length > 0, !(flow.isEmpty && jams.isEmpty) else { return [] }
        func cell(_ c: CLLocationCoordinate2D) -> Cell { Cell(x: Int((c.longitude / size).rounded(.down)), y: Int((c.latitude / size).rounded(.down))) }

        var spots: [(at: CLLocationCoordinate2D, bearing: Double)] = [], near = Set<Cell>(), i = 1
        for n in 0...Int(length / gap) {
            let d = Double(n) * gap
            while i < points.count - 1, cumulative[i] < d { i += 1 }
            let a = points[i - 1], b = points[i], t = min(1, (d - cumulative[i - 1]) / max(cumulative[i] - cumulative[i - 1], 1e-9))
            let spot = CLLocationCoordinate2D(latitude: a.latitude + t * (b.latitude - a.latitude), longitude: a.longitude + t * (b.longitude - a.longitude))
            spots.append((spot, RouteTracker.bearing(a, b)))
            let c = cell(spot)
            for x in -1...1 { for y in -1...1 { near.insert(Cell(x: c.x + x, y: c.y + y)) } }
        }
        // Only roads next to the route are kept, sorted into squares of about 55 m.
        func sorted(_ lines: [Line]) -> [Cell: [Piece]] {
            var out: [Cell: [Piece]] = [:]
            for line in lines {
                for (a, b) in zip(line.points, line.points.dropFirst()) {
                    let steps = max(1, Int(max(abs(b.latitude - a.latitude), abs(b.longitude - a.longitude)) / size * 2))
                    var last: Cell?, piece: Piece?
                    for s in 0...steps {
                        let t = Double(s) / Double(steps), here = cell(.init(latitude: a.latitude + t * (b.latitude - a.latitude), longitude: a.longitude + t * (b.longitude - a.longitude)))
                        guard here != last else { continue }
                        last = here
                        guard near.contains(here) else { continue }
                        if piece == nil { piece = Piece(a: a, b: b, bearing: RouteTracker.bearing(a, b), level: line.level) }
                        out[here, default: []].append(piece!)
                    }
                }
            }
            return out
        }
        let flowing = sorted(flow), jammed = sorted(jams)
        func nearest(_ spot: (at: CLLocationCoordinate2D, bearing: Double), in all: [Cell: [Piece]]) -> Piece? {
            let c = cell(spot.at)
            var best: Piece?, bestOff = 18.0
            for x in -1...1 { for y in -1...1 { for p in all[Cell(x: c.x + x, y: c.y + y)] ?? [] where abs(RouteTracker.turn(from: spot.bearing, to: p.bearing)) < 40 {
                let off = distance(spot.at, p.a, p.b)
                if off < bestOff { best = p; bestOff = off }
            } } }
            return best
        }
        // 0 flows freely, -1 is not known.
        var found = spots.map { spot -> Int in
            let a = nearest(spot, in: flowing).map { $0.level?.rawValue ?? 0 }, b = nearest(spot, in: jammed).map { $0.level?.rawValue ?? 0 }
            return max(a ?? -1, b ?? -1)
        }
        // In a bend or on a crossing no road fits for a moment. The same colour on both sides goes on through it.
        var n = 0
        while n < found.count {
            guard found[n] < 0 else { n += 1; continue }
            var end = n
            while end < found.count, found[end] < 0 { end += 1 }
            if n > 0, end < found.count, end - n <= 4, found[n - 1] == found[end] { for k in n..<end { found[k] = found[end] } }
            n = end
        }
        var out: [Part] = []
        for (n, value) in found.enumerated() {
            guard let level = Traffic.Level(rawValue: value) else { continue }
            let from = max(0, (Double(n) - 0.5) * gap), to = min(length, (Double(n) + 0.5) * gap)
            if let last = out.last, last.level == level, from - last.to < 0.01 { out[out.count - 1].to = to } else { out.append(Part(from: from, to: to, level: level)) }
        }
        return out
    }

    /// Metres from a place to a straight piece of road.
    private static func distance(_ p: CLLocationCoordinate2D, _ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let kx = 111_195 * cos(p.latitude * .pi / 180), ky = 111_195.0
        let ax = (a.longitude - p.longitude) * kx, ay = (a.latitude - p.latitude) * ky, dx = (b.longitude - a.longitude) * kx, dy = (b.latitude - a.latitude) * ky
        let t = min(1, max(0, -(ax * dx + ay * dy) / max(dx * dx + dy * dy, 1e-9)))
        return hypot(ax + t * dx, ay + t * dy)
    }
}
