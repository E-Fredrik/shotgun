import MapKit
import SwiftUI

/// Live jams and closed roads from TomTom. Apple has no live traffic for Indonesia (checked 2026-12-24).
/// Needs the user's own free key. Without one, the traffic button opens Google Maps.
@Observable final class Traffic {
    nonisolated struct Jam: Identifiable, Equatable {
        var id: Int
        var road: [CLLocationCoordinate2D]
        /// Seconds lost here.
        var delay: Double
        var level: Level
        static func == (a: Self, b: Self) -> Bool { a.id == b.id && a.road.count == b.road.count && a.delay == b.delay }
    }
    /// The first three have the numbers of `Flow`.
    nonisolated enum Level: Int { case slow = 1, heavy, stopped, closed }

    /// The colours of Google Maps: how freely a road flows compared to when it is empty.
    nonisolated enum Flow: Int, CaseIterable {
        case free, slow, heavy, stopped
        init(level: Double) { self = level >= 0.8 ? .free : level >= 0.5 ? .slow : level >= 0.25 ? .heavy : .stopped }
        var name: String { ["Flowing", "Slow", "Jam", "Standing"][rawValue] }
        var color: Color { [Color(red: 0.10, green: 0.80, blue: 0.48), Color(red: 1, green: 0.78, blue: 0.20), Color(red: 0.95, green: 0.27, blue: 0.22), Color(red: 0.62, green: 0.09, blue: 0.09)][rawValue] }
    }
    struct Road: Identifiable { var id: String; var flow: Flow; var line: MKPolyline; var metres = 0.0 }

    private(set) var roads: [Road] = []
    private(set) var jams: [Jam] = []
    /// TomTom keys that got no answer, by their number, and since when.
    private(set) var stopped: [Int: (refused: Bool, at: Date)] = [:]
    func tomtomKey(_ n: Int) -> String { n == 0 ? settings.trafficKey : settings.trafficKey2 }
    private var tomtomKeys: [Int] { [0, 1].filter { !tomtomKey($0).isEmpty } }
    /// The TomTom key in use: the first one, and the second while the first is stopped. The first gets another try after ten minutes.
    var tomtom: Int? { tomtomKeys.first { stopped[$0].map { Date.now.timeIntervalSince($0.at) > 600 } ?? true } ?? tomtomKeys.first }
    /// TomTom refused every key.
    var refused: Bool { !tomtomKeys.isEmpty && tomtomKeys.allSatisfy { stopped[$0]?.refused == true } }
    func tomtomKeyChanged(_ n: Int) { stopped[n] = nil; better = [:] }
    private func stop(_ n: Int, refused: Bool) {
        stopped[n] = (refused || stopped[n]?.refused == true, .now)
        // The other key may not know both maps.
        better = [:]
    }
    @ObservationIgnored private let settings: Settings
    @ObservationIgnored private let base: String
    @ObservationIgnored private let hereBase: String
    @ObservationIgnored private var region: MKCoordinateRegion?

    init(settings: Settings) {
        self.settings = settings
        var base = "https://api.tomtom.com"
        #if DEBUG
        if let fake = ProcessInfo.processInfo.environment["TOMTOM_BASE"] { base = fake }
        #endif
        self.base = base
        hereBase = base == "https://api.tomtom.com" ? "https://data.traffic.hereapi.com" : base
    }

    var isOn: Bool { settings.traffic && !(tomtomKeys.isEmpty && settings.hereKey.isEmpty) }
    /// HERE gives 5,000 questions a month for free (its price list, 2026-12-24). Stop before that. TomTom goes on if it has a key.
    nonisolated static let hereLimit = 4800
    var hereAsked: Int { settings.hereAsks.count(in: .now) }
    var usesHere: Bool { !settings.hereKey.isEmpty && !hereRefused && hereAsked < Self.hereLimit }
    /// How many road pieces HERE measured now, and how many it knows here at all.
    private(set) var hereLive: (now: Int, all: Int)?
    /// Slow roads from HERE. Not drawn, the colours show them already, only counted for the delay on the route.
    private(set) var slow: [Jam] = []

    var needsKey: Bool { !usesHere && (tomtomKeys.isEmpty || refused) }
    private(set) var hereRefused = false
    @ObservationIgnored private var hereLoaded: (region: MKCoordinateRegion, at: Date)?
    @ObservationIgnored private var hereLoading = false

    /// Looks at about 45 by 45 km around the car.
    func refresh(around here: CLLocationCoordinate2D?) async {
        guard isOn, let here else { if !isOn { jams = []; clear(); slow = [] }; return }
        if region == nil { region = MKCoordinateRegion(center: here, latitudinalMeters: 6000, longitudinalMeters: 6000) }
        car = here
        stream()
        guard !usesHere, let first = tomtom else { return }
        slow = []
        if await !askJams(around: here, key: first), let second = tomtom, second != first { _ = await askJams(around: here, key: second) }
    }
    /// False when TomTom refused this key.
    private func askJams(around here: CLLocationCoordinate2D, key n: Int) async -> Bool {
        let asked = tomtomKey(n)
        var url = URLComponents(string: base + "/traffic/services/5/incidentDetails")!
        url.queryItems = [
            .init(name: "key", value: asked),
            .init(name: "bbox", value: [here.longitude - 0.2, here.latitude - 0.2, here.longitude + 0.2, here.latitude + 0.2].map { String(format: "%.4f", $0) }.joined(separator: ",")),
            .init(name: "fields", value: "{incidents{type,geometry{type,coordinates},properties{iconCategory,magnitudeOfDelay,delay}}}"),
            .init(name: "language", value: "en-GB"), .init(name: "timeValidityFilter", value: "present"),
        ]
        // No signal: the last jams stay on the map until the next look.
        guard let (data, response) = try? await URLSession.shared.data(for: URLRequest(url: url.url!, timeoutInterval: 15)), let status = (response as? HTTPURLResponse)?.statusCode, asked == tomtomKey(n) else { return true }
        if status == 401 || status == 403 || status == 429 {
            stop(n, refused: status != 429)
            if refused { jams = []; clear() }
            return false
        }
        guard status == 200, let found = try? Self.read(data) else { return true }
        // The key was changed for a good one: now the colours can load too.
        let wasStopped = stopped[n] != nil
        stopped[n] = nil
        if wasStopped { stream() }
        jams = found
        changed()
        return true
    }

    nonisolated struct Tile: Hashable { var z: Int, x: Int, y: Int }
    /// A square worth having, and how old it may get. The first one matters most.
    nonisolated struct Want: Equatable { var tile: Tile; var every: TimeInterval }
    @ObservationIgnored private var tiles: [Tile: (roads: [Road], at: Date)] = [:]
    @ObservationIgnored private var shown: [Tile] = []
    @ObservationIgnored private var loading: Set<Tile> = []
    /// Which of TomTom's two maps knows more roads in a square. Asked once, then only the better one is loaded.
    @ObservationIgnored private var better: [Tile: Source] = [:]
    private enum Source: CaseIterable {
        case old, orbis
        func path(_ t: Tile) -> String {
            self == .old ? "/traffic/map/4/tile/flow/relative/\(t.z)/\(t.x)/\(t.y).pbf" : "/maps/orbis/traffic/flow/vector/tile/\(t.z)/\(t.x)/\(t.y)"
        }
    }
    private func lines(_ tile: Tile, from source: Source) async -> [FlowTile.Line]? {
        guard let n = tomtom else { return nil }
        let asked = tomtomKey(n)
        var url = URLComponents(string: base + source.path(tile))!
        url.queryItems = [.init(name: "key", value: asked)] + (source == .orbis ? [.init(name: "apiVersion", value: "2")] : [])
        guard let (data, response) = try? await URLSession.shared.data(for: URLRequest(url: url.url!, timeoutInterval: 15)), let status = (response as? HTTPURLResponse)?.statusCode, asked == tomtomKey(n) else { return nil }
        if n == 0 { settings.tomtomAsks.add(1, at: .now) } else { settings.tomtomAsks2.add(1, at: .now) }
        // Too many questions, or the free ones of this month are gone. Orbis may also refuse a key that was never made for it.
        if status == 429 || (status == 403 && (source == .old || better[tile] == .orbis)) { stop(n, refused: false) }
        guard status == 200 else { return nil }
        return await Task.detached { FlowTile.joined(FlowTile.read(data, z: tile.z, x: tile.x, y: tile.y)) }.value
    }
    private func lines(_ tile: Tile) async -> [FlowTile.Line]? {
        let first = tomtom
        if let found = await fullest(tile) { if let first, first == tomtom { stopped[first] = nil }; return found }
        // This key just stopped: the same square again with the other one.
        guard tomtom != first else { return nil }
        return await fullest(tile)
    }
    private func fullest(_ tile: Tile) async -> [FlowTile.Line]? {
        if let known = better[tile] { return await lines(tile, from: known) }
        async let first = lines(tile, from: .old), second = lines(tile, from: .orbis)
        let (old, orbis) = await (first, second)
        guard let old, let orbis else { return old ?? orbis }
        let best = FlowTile.metres(orbis) > FlowTile.metres(old) ? Source.orbis : .old
        better[tile] = best
        return best == .orbis ? orbis : old
    }

    /// The tiles under the part of the map on screen, the middle ones first. Close up they hold many more roads, so the
    /// zoom of the tiles follows the zoom of the map.
    nonisolated static func tiles(for region: MKCoordinateRegion) -> (z: Int, spots: [(x: Int, y: Int)]) {
        let half = (region.span.latitudeDelta / 2, region.span.longitudeDelta / 2), c = region.center, size = max(region.span.latitudeDelta, region.span.longitudeDelta)
        let z = size < 0.07 ? 14 : size < 0.16 ? 13 : size < 0.4 ? 12 : size < 1 ? 11 : 10
        let a = FlowTile.position(.init(latitude: min(85, c.latitude + half.0), longitude: max(-180, c.longitude - half.1)), z), b = FlowTile.position(.init(latitude: max(-85, c.latitude - half.0), longitude: min(179.999, c.longitude + half.1)), z)
        let m = FlowTile.position(c, z)
        var spots: [(x: Int, y: Int)] = []
        for x in Int(a.x)...max(Int(a.x), min(Int(b.x), Int(a.x) + 8)) { for y in Int(a.y)...max(Int(a.y), min(Int(b.y), Int(a.y) + 8)) { spots.append((x, y)) } }
        func far(_ s: (x: Int, y: Int)) -> Double { hypot(Double(s.x) + 0.5 - m.x, Double(s.y) + 0.5 - m.y) }
        return (z, Array(spots.sorted { far($0) < far($1) }.prefix(12)))
    }

    // Loaded like the world of a game: only what is on screen, around the car and on the road ahead, a few squares at a time.
    // Squares nobody can see are not drawn, old ones far away are forgotten.
    @ObservationIgnored private var car: CLLocationCoordinate2D?
    @ObservationIgnored private var road: [CLLocationCoordinate2D] = []
    @ObservationIgnored private var goal: CLLocationCoordinate2D?
    @ObservationIgnored private var wants: [Want] = []
    @ObservationIgnored private var plannedAt: (car: Tile?, goal: CLLocationCoordinate2D?, time: Date) = (nil, nil, .distantPast)
    /// No map with our colours is on screen. Nothing is loaded then.
    @ObservationIgnored var asleep = false { didSet { if oldValue, !asleep { stream() } } }
    /// Google's map is on screen. It has its own colours, only the route line needs ours.
    @ObservationIgnored var routeOnly = false { didSet { if routeOnly != oldValue { stream() } } }
    /// Squares loading at the same time, and lines on the map.
    nonisolated static let atOnce = 4, budget = 900
    /// True while a page moves under the finger. The map waits then.
    @ObservationIgnored var isMoving: () -> Bool = { false }
    @ObservationIgnored private var target: [Road] = []
    @ObservationIgnored private var drawing: Task<Void, Never>?

    /// What to load, the most important first: the screen, the car, the road ahead, the end of the trip.
    nonisolated static func plan(screen: MKCoordinateRegion?, car: CLLocationCoordinate2D?, road: [CLLocationCoordinate2D], goal: CLLocationCoordinate2D?) -> (visible: [Tile], wants: [Want]) {
        var wants: [Want] = [], visible: [Tile] = [], z = 14
        func add(_ tile: Tile, _ every: TimeInterval) { if tile.x >= 0, tile.y >= 0, tile.x < 1 << tile.z, tile.y < 1 << tile.z, !wants.contains(where: { $0.tile == tile }) { wants.append(.init(tile: tile, every: every)) } }
        if let screen {
            let (zoom, spots) = tiles(for: screen)
            visible = spots.map { Tile(z: zoom, x: $0.x, y: $0.y) }
            z = min(14, max(13, zoom))
            for tile in visible { add(tile, 110) }
        }
        func square(_ c: CLLocationCoordinate2D) -> Tile { let p = FlowTile.position(c, z); return Tile(z: z, x: Int(p.x), y: Int(p.y)) }
        if let car {
            let here = square(car)
            add(here, 110)
            // The road shows the way. Without one, all sides are equally likely.
            if road.isEmpty { for dx in -1...1 { for dy in -1...1 { add(Tile(z: z, x: here.x + dx, y: here.y + dy), 240) } } }
        }
        for (n, spot) in road.enumerated() { add(square(spot), n < 8 ? 110 : 240) }
        if let goal { add(square(goal), 300) }
        return (visible, Array(wants.prefix(28)))
    }

    /// The car moved. Plans again only in a new square, on another trip, or after a while.
    func move(car: CLLocationCoordinate2D, road: () -> [CLLocationCoordinate2D], goal: CLLocationCoordinate2D?) {
        self.car = car
        guard isOn, !usesHere else { return }
        let p = FlowTile.position(car, 14), here = Tile(z: 14, x: Int(p.x), y: Int(p.y))
        let same = plannedAt.car == here && plannedAt.goal?.latitude == goal?.latitude && plannedAt.goal?.longitude == goal?.longitude
        guard !same || Date.now.timeIntervalSince(plannedAt.time) > 30 else { return }
        plannedAt = (here, goal, .now)
        self.road = road(); self.goal = goal
        stream()
    }

    /// The map came to rest on another part.
    func look(at region: MKCoordinateRegion) {
        self.region = region
        guard isOn else { return }
        if usesHere { if !asleep { lookWithHere(at: region) }; return }
        stream()
    }

    private func clear() { drawing?.cancel(); drawing = nil; target = []; roads = []; changed() }

    /// Told when there may be new colours for the route.
    @ObservationIgnored var changed: () -> Void = {}
    /// Everything known, also where the map does not show it now. Old squares say nothing about the road any more.
    var measured: (flow: [RouteTraffic.Line], jams: [RouteTraffic.Line]) {
        guard isOn else { return ([], []) }
        let all = usesHere ? roads : tiles.values.filter { Date.now.timeIntervalSince($0.at) < 600 }.flatMap(\.roads)
        return (all.map { .init(level: Level(rawValue: $0.flow.rawValue), points: $0.line.coordinates) }, jams.map { .init(level: $0.level, points: $0.road) })
    }


    func stream() {
        guard isOn, !asleep else { return }
        // Without a trip there is no line to colour.
        if routeOnly, goal == nil { return }
        if usesHere { if let around = routeOnly ? car.map({ MKCoordinateRegion(center: $0, latitudinalMeters: 12000, longitudinalMeters: 12000) }) : region { lookWithHere(at: around) }; return }
        guard !refused, tomtom != nil else { return }
        let (visible, wants) = Self.plan(screen: routeOnly ? nil : region, car: car, road: road, goal: goal)
        shown = visible; self.wants = wants
        show()
        load()
    }
    private func load() {
        guard !asleep, !refused else { return }
        for want in wants where !loading.contains(want.tile) && Date.now.timeIntervalSince(tiles[want.tile]?.at ?? .distantPast) > want.every {
            guard loading.count < Self.atOnce else { return }
            let tile = want.tile
            loading.insert(tile)
            Task {
                let found = await lines(tile)
                loading.remove(tile)
                if let found {
                    tiles[tile] = (Self.roads(found, in: tile, old: tiles[tile]?.roads ?? []), .now)
                    if tiles.count > 48 { for old in tiles.sorted(by: { $0.value.at < $1.value.at }).map(\.key).filter({ t in !wants.contains { $0.tile == t } }).prefix(16) { tiles[old] = nil } }
                    if shown.contains(tile) { show() }
                    changed()
                    load()
                } else {
                    // Not again at once, or a dead line would be asked without end.
                    tiles[tile] = (tiles[tile]?.roads ?? [], .now.addingTimeInterval(-want.every + 20))
                }
            }
        }
    }
    private func show() {
        let ready = Self.worthDrawing(shown.flatMap { tiles[$0]?.roads ?? [] })
        // While new squares are on their way the old picture stays, instead of an empty map.
        if ready.isEmpty, shown.contains(where: { tiles[$0] == nil }) { return }
        target = ready
        guard drawing == nil else { return }
        // Several squares often arrive together: one new picture for all of them, and none while a page moves.
        drawing = Task {
            repeat { try? await Task.sleep(for: .milliseconds(350)) } while isMoving() && !Task.isCancelled
            drawing = nil
            guard !Task.isCancelled else { return }
            if target.count != roads.count || zip(target, roads).contains(where: { $0.line !== $1.line }) { roads = target }
        }
    }
    /// A road that did not change keeps its line, so an unchanged square means no new picture.
    nonisolated static func roads(_ lines: [FlowTile.Line], in tile: Tile, old: [Road]) -> [Road] {
        let before = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var used = Set<String>()
        return lines.map { l in
            let a = l.line[0], b = l.line[l.line.count - 1]
            var id = "\(tile.z)/\(tile.x)/\(tile.y)/\(l.flow.rawValue)/\(l.line.count)/\(Int(a.latitude * 1e6))/\(Int(a.longitude * 1e6))/\(Int(b.latitude * 1e6))/\(Int(b.longitude * 1e6))"
            while !used.insert(id).inserted { id += "+" }
            return before[id] ?? Road(id: id, flow: l.flow, line: MKPolyline(coordinates: l.line, count: l.line.count), metres: l.metres)
        }
    }
    /// Every line costs time on every frame. Jams always count, of the free roads the longest.
    nonisolated static func worthDrawing(_ all: [Road]) -> [Road] {
        if all.count <= budget { return all }
        return Array(all.sorted { ($0.flow.rawValue > 0 ? 1 : 0, $0.metres) > ($1.flow.rawValue > 0 ? 1 : 0, $1.metres) }.prefix(budget)).sorted { $0.flow.rawValue < $1.flow.rawValue }
    }

    /// HERE gives all roads in a box with one question. A little more than the screen, so small moves need no new one.
    private func lookWithHere(at region: MKCoordinateRegion) {
        if let old = hereLoaded, Date.now.timeIntervalSince(old.at) < 110,
           abs(old.region.center.latitude - region.center.latitude) + region.span.latitudeDelta / 2 <= old.region.span.latitudeDelta / 2,
           abs(old.region.center.longitude - region.center.longitude) + region.span.longitudeDelta / 2 <= old.region.span.longitudeDelta / 2 { return }
        guard !hereLoading else { return }
        hereLoading = true
        settings.hereAsks.add(1, at: .now)
        var wide = region
        wide.span = .init(latitudeDelta: min(0.5, region.span.latitudeDelta * 1.5), longitudeDelta: min(0.5, region.span.longitudeDelta * 1.5))
        Task {
            defer { hereLoading = false }
            let c = wide.center, h = wide.span.latitudeDelta / 2, w = wide.span.longitudeDelta / 2
            var url = URLComponents(string: hereBase + "/v7/flow")!
            url.queryItems = [.init(name: "locationReferencing", value: "shape"), .init(name: "in", value: "bbox:" + [c.longitude - w, c.latitude - h, c.longitude + w, c.latitude + h].map { String(format: "%.4f", $0) }.joined(separator: ",")), .init(name: "apiKey", value: settings.hereKey)]
            guard let (data, response) = try? await URLSession.shared.data(for: URLRequest(url: url.url!, timeoutInterval: 15)), let status = (response as? HTTPURLResponse)?.statusCode else { return }
            if status == 401 || status == 403 { hereRefused = true; clear(); jams = []; slow = []; hereLive = nil; look(at: region); return }
            guard status == 200, let found = await Task.detached(operation: { try? Self.readHere(data) }).value, !settings.hereKey.isEmpty else { return }
            hereLoaded = (wide, .now)
            jams = found.closed.enumerated().map { Jam(id: $0.offset, road: $0.element, delay: 0, level: .closed) }
            slow = found.slow; hereLive = (found.live, found.all)
            roads = found.lines.enumerated().map { Road(id: "here/\($0.offset)", flow: $0.element.flow, line: MKPolyline(coordinates: $0.element.line, count: $0.element.line.count)) }
            changed()
        }
    }
    func hereKeyChanged() { hereRefused = false; hereLoaded = nil; clear(); jams = []; slow = []; hereLive = nil; if let region { look(at: region) } }

    private nonisolated struct HereReply: Decodable {
        struct Point: Decodable { var lat: Double, lng: Double }
        struct Link: Decodable { var points: [Point] }
        struct Shape: Decodable { var links: [Link] }
        struct Location: Decodable { var shape: Shape?; var length: Double? }
        struct Now: Decodable { var speed: Double?; var freeFlow: Double?; var jamFactor: Double?; var confidence: Double?; var traversability: String? }
        struct Result: Decodable { var location: Location; var currentFlow: Now }
        var results: [Result]
    }
    nonisolated struct HereRoads { var lines: [FlowTile.Line] = []; var closed: [[CLLocationCoordinate2D]] = []; var slow: [Jam] = []; var live = 0; var all = 0 }

    /// From HERE's guide: speeds in metres per second, jamFactor 10 is a closed road, confidence up to 0.7 is only the
    /// usual speed or the speed limit. Such roads get no colour: a guess must not look like live traffic.
    nonisolated static func readHere(_ data: Data) throws -> HereRoads {
        var out = HereRoads(), roads: [FlowTile.Road] = []
        for result in try JSONDecoder().decode(HereReply.self, from: data).results {
            let now = result.currentFlow
            let links = (result.location.shape?.links ?? []).map { $0.points.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lng) } }.filter { $0.count > 1 }
            guard !links.isEmpty, now.traversability != "reversibleNotRoutable" else { continue }
            out.all += 1
            if now.traversability == "closed" || (now.jamFactor ?? 0) >= 10 { out.live += 1; out.closed += links; continue }
            guard (now.confidence ?? 1) > 0.7, let free = now.freeFlow, free > 0, let speed = now.speed else { continue }
            out.live += 1
            // The same scale as TomTom: how fast it goes, compared to an empty road.
            let level = speed / free
            roads += links.map { .init(level: level, closed: false, line: $0) }
            let delay = (result.location.length ?? 0) * (1 / max(speed, 0.5) - 1 / free)
            if level < 0.5, delay >= 20 { out.slow.append(Jam(id: out.slow.count, road: Array(links.joined()), delay: delay, level: .heavy)) }
        }
        out.lines = FlowTile.joined(roads)
        return out
    }

    private nonisolated struct Reply: Decodable {
        struct Incident: Decodable { var geometry: Shape; var properties: Facts }
        struct Facts: Decodable { var iconCategory: Int?; var magnitudeOfDelay: Int?; var delay: Double? }
        struct Shape: Decodable {
            /// Only lines are drawn. TomTom also sends single points, which say nothing about a road.
            var line: [[Double]]?
            enum Keys: String, CodingKey { case type, coordinates }
            init(from decoder: Decoder) throws {
                let box = try decoder.container(keyedBy: Keys.self)
                line = try box.decode(String.self, forKey: .type) == "LineString" ? box.decode([[Double]].self, forKey: .coordinates) : nil
            }
        }
        var incidents: [Incident]
    }

    nonisolated static func read(_ data: Data) throws -> [Jam] {
        try JSONDecoder().decode(Reply.self, from: data).incidents.enumerated().compactMap { index, item in
            guard let line = item.geometry.line, line.count > 1, line.allSatisfy({ $0.count >= 2 }) else { return nil }
            let level: Level
            switch (item.properties.iconCategory, item.properties.magnitudeOfDelay) {
            case (8, _): level = .closed
            case (_, 1): level = .slow
            case (_, 2): level = .heavy
            case (_, 3): level = .stopped
            default: return nil
            }
            return Jam(id: index, road: line.map { .init(latitude: $0[1], longitude: $0[0]) }, delay: item.properties.delay ?? 0, level: level)
        }
    }

    /// The route line where it is slow: the same yellow, red and dark red as the roads.
    static func routeColor(_ level: Level) -> Color { Flow(rawValue: level.rawValue)?.color ?? .white }

    static func color(_ level: Level) -> Color {
        switch level {
        case .slow: .orange
        case .heavy: .red
        case .stopped: Color(red: 0.55, green: 0, blue: 0.05)
        case .closed: Color(white: 0.25)
        }
    }
}

/// Explains the traffic choices. Shown when there is no key yet.
struct TrafficPage: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Settings.self) private var settings
    @Environment(NavModel.self) private var nav
    @State private var key = ""
    @State private var key2 = ""
    @State private var here = ""
    var body: some View {
        SheetPage(title: "Live traffic") {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !nav.traffic.needsKey {
                        Toggle("Traffic colours on Apple's map", isOn: Binding { settings.traffic } set: { if $0 != settings.traffic { nav.toggleTraffic() } })
                    }
                    if !settings.hereKey.isEmpty, !nav.traffic.hereRefused {
                        Text(nav.traffic.usesHere ? "HERE: \(nav.traffic.hereAsked) of \(Traffic.hereLimit) free looks used this month." : "HERE's free looks for this month are used up. It goes on next month.").foregroundStyle(.green)
                        if let live = nav.traffic.hereLive { Text("On the map now: \(live.now) of \(live.all) roads have live data. The others get no colour.").accessibilityIdentifier("hereLive") }
                    }
                    entry("TomTom key", $key, "Make a TomTom account", "https://developer.tomtom.com/user/register", other: settings.trafficKey2) { settings.trafficKey = $0; nav.traffic.tomtomKeyChanged(0) }
                    usage(0)
                    entry("Second TomTom key", $key2, other: settings.trafficKey) { settings.trafficKey2 = $0; nav.traffic.tomtomKeyChanged(1) }
                    usage(1)
                    entry("HERE key", $here, "Make a HERE account", "https://platform.here.com/sign-up") { settings.hereKey = $0; nav.traffic.hereKeyChanged() }
                    if nav.traffic.hereRefused { Text("HERE did not accept the last key.").foregroundStyle(.red) }
                    Text("These colours come from TomTom or HERE. TomTom needs no payment card. Shotgun takes the fuller one of its two maps for every area. HERE asks for a credit card when you sign up. With both, HERE is used. A second TomTom key takes over when the first one stops working. The keys stay in this phone's Keychain.")
                }
                .font(.system(size: 18)).frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }
    /// How much of a TomTom key is used, and whether it is the one at work.
    @ViewBuilder private func usage(_ n: Int) -> some View {
        if !nav.traffic.tomtomKey(n).isEmpty {
            let used = (n == 0 ? settings.tomtomAsks : settings.tomtomAsks2).count(in: .now), stopped = nav.traffic.stopped[n], works = nav.traffic.tomtom == n && !nav.traffic.usesHere
            VStack(alignment: .leading, spacing: 6) {
                Text("Key \(n + 1): \(used.formatted()) of 200,000 free map pieces used this month." + (stopped == nil ? works ? " In use now." : " Waiting." : ""))
                ProgressView(value: min(1, Double(used) / 200_000)).accessibilityHidden(true)
                if let stopped { Text(stopped.refused ? "TomTom did not accept this key. It is wrong, or its free amount is used up." : "TomTom is not answering this key. Perhaps its free amount is used up.") }
            }
            .foregroundStyle(stopped == nil ? works ? .green : .secondary : Color.orange).tint(stopped == nil ? .green : .orange)
            .accessibilityElement(children: .combine).accessibilityIdentifier("tomtom\(n + 1)")
        }
    }
    @ViewBuilder private func entry(_ name: String, _ text: Binding<String>, _ account: String = "", _ link: String = "", other: String = "", save: @escaping (String) -> Void) -> some View {
        let clean = text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines), valid = clean.wholeMatch(of: /[\w-]{16,64}/) != nil && clean != other
        if !account.isEmpty { SoftButton(account) { UIApplication.shared.open(URL(string: link)!) } }
        HStack(spacing: 8) {
            TextField(name, text: text).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.done).padding(.horizontal, 18).frame(height: 50).field(25)
            BigButton("Save", .blue) { save(clean); settings.traffic = true; Task { await nav.traffic.refresh(around: nav.location?.coordinate) }; dismiss() }
                .disabled(!valid).opacity(valid ? 1 : 0.4).accessibilityLabel("Save \(name)")
        }
    }
}
