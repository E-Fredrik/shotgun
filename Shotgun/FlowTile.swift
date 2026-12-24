import CoreLocation

/// Reads the vector tiles of both TomTom maps: how freely every road flows. The old map calls it traffic_level, Orbis relative_speed. The format is Mapbox Vector Tile, a small part of protobuf.
nonisolated enum FlowTile {
    struct Road { var level: Double; var closed: Bool; var line: [CLLocationCoordinate2D] }

    private struct Reader {
        let bytes: [UInt8]
        var at: Int
        let end: Int
        init(_ bytes: [UInt8], _ range: Range<Int>) { self.bytes = bytes; at = range.lowerBound; end = range.upperBound }
        mutating func number() -> UInt64? {
            var value: UInt64 = 0, shift: UInt64 = 0
            while at < end, shift < 64 { let b = bytes[at]; at += 1; value |= UInt64(b & 0x7F) << shift; if b < 0x80 { return value }; shift += 7 }
            return nil
        }
        /// The next field: its number, and a plain number or a range of bytes.
        mutating func field() -> (Int, UInt64, Range<Int>)? {
            guard at < end, let tag = number() else { return nil }
            switch tag & 7 {
            case 0: guard let n = number() else { return nil }; return (Int(tag >> 3), n, 0..<0)
            case 1: guard end - at >= 8 else { return nil }; at += 8; return (Int(tag >> 3), 0, at - 8..<at)
            case 2: guard let n = number(), n <= UInt64(end - at) else { return nil }; at += Int(n); return (Int(tag >> 3), 0, at - Int(n)..<at)
            case 5: guard end - at >= 4 else { return nil }; at += 4; return (Int(tag >> 3), 0, at - 4..<at)
            default: return nil
            }
        }
        mutating func numbers() -> [UInt64] { var out: [UInt64] = []; while let n = number() { out.append(n) }; return out }
    }

    static func read(_ data: Data, z: Int, x: Int, y: Int) -> [Road] {
        let bytes = [UInt8](data)
        var tile = Reader(bytes, 0..<bytes.count), out: [Road] = []
        while let (field, _, layer) = tile.field() {
            guard field == 3 else { continue }
            var keys: [String] = [], values: [Double] = [], features: [Range<Int>] = [], extent = 4096.0, r = Reader(bytes, layer)
            while let (f, n, part) = r.field() {
                switch f {
                case 2: features.append(part)
                case 3: keys.append(String(decoding: bytes[part], as: UTF8.self))
                case 4: values.append(value(bytes, part))
                case 5: extent = Double(max(1, n))
                default: break
                }
            }
            for feature in features {
                var tags: [UInt64] = [], shape: [UInt64] = [], r = Reader(bytes, feature)
                while let (f, _, part) = r.field() {
                    var p = Reader(bytes, part)
                    if f == 2 { tags = p.numbers() } else if f == 4 { shape = p.numbers() }
                }
                var level: Double?, closed = false
                for i in stride(from: 0, to: tags.count - 1, by: 2) {
                    guard let k = Int(exactly: tags[i]), let v = Int(exactly: tags[i + 1]), keys.indices.contains(k), values.indices.contains(v) else { continue }
                    if keys[k] == "traffic_level" || keys[k] == "relative_speed" { level = values[v] } else if keys[k] == "road_closure" { closed = values[v] != 0 }
                }
                guard level != nil || closed else { continue }
                for line in lines(shape) where line.count > 1 {
                    out.append(Road(level: level ?? 0, closed: closed, line: line.map { place($0.0 / extent, $0.1 / extent, z, x, y) }))
                }
            }
        }
        return out
    }

    /// metres: measured while reading, away from the main thread.
    struct Line { var flow: Traffic.Flow; var line: [CLLocationCoordinate2D]; var metres = 0.0 }

    static func metres(_ lines: [Line]) -> Double { lines.reduce(0) { $0 + $1.metres } }

    /// Glues pieces of the same colour that follow each other. Fewer, longer lines keep the map quick.
    static func joined(_ roads: [Road]) -> [Line] {
        struct Spot: Hashable { var a: Int, b: Int; init(_ c: CLLocationCoordinate2D) { a = Int((c.latitude * 1e6).rounded()); b = Int((c.longitude * 1e6).rounded()) } }
        var out: [Line] = []
        for flow in Traffic.Flow.allCases {
            let all = roads.filter { !$0.closed && Traffic.Flow(level: $0.level) == flow }.map(\.line)
            var used = Set<Int>(), index: [Spot: [Int]] = [:]
            for (i, line) in all.enumerated() { index[Spot(line[0]), default: []].append(i) }
            let ends = Set(all.map { Spot($0[$0.count - 1]) })
            // Lines that nothing leads into come first, so that no chain is entered in the middle.
            for i in all.indices.sorted(by: { !ends.contains(Spot(all[$0][0])) && ends.contains(Spot(all[$1][0])) }) where used.insert(i).inserted {
                var line = all[i]
                while let next = index[Spot(line[line.count - 1])]?.first(where: { !used.contains($0) }) { used.insert(next); line += all[next].dropFirst() }
                out.append(Line(flow: flow, line: line, metres: zip(line, line.dropFirst()).reduce(0) { $0 + RouteTracker.metres($1.0, $1.1) }))
            }
        }
        return out
    }

    private static func value(_ bytes: [UInt8], _ range: Range<Int>) -> Double {
        var r = Reader(bytes, range)
        guard let (f, n, part) = r.field() else { return 0 }
        func raw(_ count: Int) -> UInt64 { (0..<count).reduce(0) { $0 | UInt64(bytes[part.lowerBound + $1]) << UInt64(8 * $1) } }
        switch f {
        case 2 where part.count == 4: return Double(Float(bitPattern: UInt32(raw(4))))
        case 3 where part.count == 8: return Double(bitPattern: raw(8))
        case 4, 5, 7: return Double(n)
        default: return 0
        }
    }

    private static func lines(_ shape: [UInt64]) -> [[(Double, Double)]] {
        var out: [[(Double, Double)]] = [], x = 0, y = 0, i = 0
        func step(_ n: UInt64) -> Int { Int(truncatingIfNeeded: n >> 1) ^ -Int(truncatingIfNeeded: n & 1) }
        while i < shape.count {
            let command = shape[i] & 7, count = Int(truncatingIfNeeded: shape[i] >> 3); i += 1
            guard command == 1 || command == 2, count > 0, count <= (shape.count - i) / 2 else { break }
            for _ in 0..<count {
                x &+= step(shape[i]); y &+= step(shape[i + 1]); i += 2
                if command == 1 { out.append([(Double(x), Double(y))]) } else if !out.isEmpty { out[out.count - 1].append((Double(x), Double(y))) }
            }
        }
        return out
    }

    private static func place(_ px: Double, _ py: Double, _ z: Int, _ x: Int, _ y: Int) -> CLLocationCoordinate2D {
        let n = Double(1 << z)
        return .init(latitude: atan(sinh(.pi * (1 - 2 * (Double(y) + py) / n))) * 180 / .pi, longitude: (Double(x) + px) / n * 360 - 180)
    }

    /// The tile a place is on, with the exact spot as a fraction.
    static func position(_ c: CLLocationCoordinate2D, _ z: Int) -> (x: Double, y: Double) {
        let n = Double(1 << z), r = c.latitude * .pi / 180
        return ((c.longitude + 180) / 360 * n, (1 - asinh(tan(r)) / .pi) / 2 * n)
    }
}
