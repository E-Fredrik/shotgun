import MapKit
import GoogleNavigation
import CoreLocation
import Foundation
import Testing
@testable import Shotgun

@Test(arguments: [
    ("https://www.google.com/maps/place/Bakso+Jalil/@-7.285,112.6316,12z/data=!4m6!3m5!1s0x2dd7f961afed27ad:0xb64fa185662749ee!8m2!3d-7.2649135!4d112.742631!16s%2Fg%2F11cn7td0nk?entry=ttu", "Bakso Jalil", -7.2649135, 112.742631),
    ("https://www.google.co.id/maps/place/Caf%C3%A9+%26+Co/data=!3m1!3d-7.1!4d112.1!8m2!3d-7.25!4d112.75", "Café & Co", -7.25, 112.75),
]) func `a place page of Google gives the exact spot`(_ link: String, _ name: String, _ latitude: Double, _ longitude: Double) throws {
    let place = try #require(GooglePlace.read(URL(string: link)))
    #expect(place.name == name && place.latitude == latitude && place.longitude == longitude)
}

@Test(arguments: [
    "https://www.google.com/maps/search/warung/@-7.285,112.6316,14z", "https://www.google.com/maps/place/Nowhere/@-7.2,112.6,12z",
    "https://google.com.evil.example/maps/place/X/data=!3d-7.1!4d112.1", "http://www.google.com/maps/place/X/data=!3d-7.1!4d112.1", "https://www.google.com/maps/place/X/data=!3d-97.1!4d112.1",
]) func `anything else gives no place`(_ link: String) { #expect(GooglePlace.read(URL(string: link)) == nil) }

@Test func `a search with odd letters is still a link`() {
    #expect(GooglePlace.search("Warung \"Bu Tik\" & co/é", near: .init(latitude: -7.285, longitude: 112.6316)).absoluteString.hasSuffix("%22Bu%20Tik%22%20%26%20co%2F%C3%A9/@-7.2850,112.6316,14z"))
}

/// Made by e2e/fake_spotify.py: 80 roads from flowing to standing, and a closed one.
private let sample = Data(base64Encoded: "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")!

@Test func `a traffic tile becomes coloured roads in the right place`() throws {
    let here = CLLocationCoordinate2D(latitude: -7.285, longitude: 112.6316), spot = FlowTile.position(here, 12), x = Int(spot.x), y = Int(spot.y)
    let roads = FlowTile.read(sample, z: 12, x: x, y: y)
    #expect(roads.count == 81)
    #expect(roads.prefix(4).map { Traffic.Flow(level: $0.level) } == [.free, .slow, .heavy, .stopped])
    #expect(roads.last?.closed == true)
    for c in roads.flatMap(\.line) { let p = FlowTile.position(c, 12); #expect(p.x >= Double(x) && p.x <= Double(x + 1) && p.y >= Double(y) && p.y <= Double(y + 1)) }
    let first = FlowTile.position(roads[0].line[0], 12)
    #expect(abs(first.x - Double(x) - 40.0 / 4096) < 1e-6 && abs(first.y - Double(y) - 100.0 / 4096) < 1e-6)
}

@Test func `pieces of one road become one line`() {
    func at(_ n: Int) -> CLLocationCoordinate2D { .init(latitude: -7.28 + Double(n) * 1e-4, longitude: 112.63) }
    let road = [3, 1, 0, 2].map { FlowTile.Road(level: 1, closed: false, line: [at($0), at($0 + 1)]) } + [FlowTile.Road(level: 0.1, closed: false, line: [at(4), at(5)])]
    let lines = FlowTile.joined(road)
    #expect(lines.map(\.flow) == [.free, .stopped])
    #expect(lines[0].line.count == 5 && lines[0].line[0].latitude == at(0).latitude && lines[0].line[4].latitude == at(4).latitude)
}

@Test func `close up the map asks for the detailed squares, far out for few`() {
    func ask(_ span: Double) -> (z: Int, spots: [(x: Int, y: Int)]) { Traffic.tiles(for: .init(center: .init(latitude: -7.285, longitude: 112.6316), span: .init(latitudeDelta: span / 2, longitudeDelta: span))) }
    #expect(ask(0.04).z == 14 && ask(0.12).z == 13 && ask(0.3).z == 12)
    for span in [0.005, 0.04, 0.12, 0.3, 0.8, 5, 120] { #expect((1...12).contains(ask(span).spots.count), "\(span)") }
    let middle = FlowTile.position(.init(latitude: -7.285, longitude: 112.6316), 14)
    #expect(ask(0.04).spots[0] == (Int(middle.x), Int(middle.y)), "the square under the car comes first")
}

@Test func `broken tiles do no harm`() {
    for cut in stride(from: 0, to: sample.count, by: 37) { _ = FlowTile.read(sample.prefix(cut), z: 12, x: 0, y: 0) }
    var odd = [UInt8](sample); for i in stride(from: 3, to: odd.count, by: 11) { odd[i] = 255 }
    _ = FlowTile.read(Data(odd), z: 12, x: 0, y: 0)
}

@Test @MainActor func `leaving the own car saves the parking spot, another speaker does not`() {
    let settings = Settings(), before = settings.carName; defer { settings.carName = before }
    let car = CarSound(settings: settings); var parked = 0; car.parked = { parked += 1 }
    settings.carName = "My Brio"
    car.changed(to: "Headphones"); car.changed(to: nil); #expect(parked == 0)
    car.changed(to: "My Brio"); car.changed(to: "My Brio"); #expect(parked == 0)
    car.changed(to: nil); car.changed(to: nil); #expect(parked == 1)
}

@Test @MainActor func `the car is learned while driving, things on the ears and refused ones are not`() {
    let settings = Settings(), before = (settings.carName, settings.notCar); defer { (settings.carName, settings.notCar) = before }
    settings.carName = nil; settings.notCar = nil
    let car = CarSound(settings: settings); var parked = 0; car.parked = { parked += 1 }
    #expect(!car.moving(at: 20)); car.changed(to: "Life's AirPods Pro"); #expect(!car.moving(at: 20)); #expect(settings.carName == nil)
    car.changed(to: "My Brio"); #expect(!car.moving(at: 3)); #expect(settings.carName == nil, "walking")
    #expect(car.moving(at: 12)); #expect(settings.carName == "My Brio"); #expect(car.moving(at: 0), "also at a red light")
    car.changed(to: nil); #expect(parked == 1); #expect(!car.moving(at: 0))
    settings.notCar = "My Brio"; settings.carName = nil; car.changed(to: "My Brio"); #expect(!car.moving(at: 20)); #expect(settings.carName == nil, "forgotten stays forgotten")
}

@Test func hereRoadsGetTheRightColours() throws {
    func road(_ lat: Double, _ now: String, length: Int = 1000) -> String { #"{"location":{"length":\#(length),"shape":{"links":[{"points":[{"lat":\#(lat),"lng":112.6},{"lat":\#(lat),"lng":112.7}]},{"points":[{"lat":1,"lng":1}]}]}},"currentFlow":{\#(now)}}"# }
    let all = [road(1, #""speed":10,"freeFlow":10,"jamFactor":0,"confidence":0.9"#), road(2, #""speed":6,"freeFlow":10,"jamFactor":4,"confidence":0.9"#),
               road(3, #""speed":4,"freeFlow":10,"jamFactor":7,"confidence":0.9"#), road(4, #""speed":1,"freeFlow":10,"jamFactor":9,"confidence":0.9"#),
               road(5, #""speed":0,"freeFlow":10,"jamFactor":10,"traversability":"closed""#), road(6, #""jamFactor":10"#),
               road(7, #""speed":10,"freeFlow":10,"jamFactor":0,"confidence":0.7"#), road(8, #""speed":10,"freeFlow":10,"traversability":"reversibleNotRoutable""#),
               #"{"location":{},"currentFlow":{}}"#]
    let found = try Traffic.readHere(Data((#"{"results":["# + all.joined(separator: ",") + "]}").utf8))
    #expect(found.lines.map(\.flow) == [.free, .slow, .heavy, .stopped])
    #expect(found.closed.map { $0[0].latitude } == [5, 6])
    #expect(found.live == 6 && found.all == 7, "usual speeds are not live")
    #expect(found.slow.map { Int($0.delay) } == [150, 900])
    #expect(throws: (any Error).self) { try Traffic.readHere(Data("<html>".utf8)) }
}

@Test func googleTripsStartAgainEachMonth() {
    let december = Date(timeIntervalSince1970: 1_797_000_000), later = december.addingTimeInterval(40 * 86400)
    var trips = MonthCount()
    #expect(trips.count(in: december) == 0)
    trips.add(3, at: december); trips.add(1, at: december)
    #expect(trips.count(in: december) == 4)
    #expect(trips.count(in: later) == 0)
    trips.add(1, at: later)
    #expect(trips.count(in: later) == 1)
}

@Test func googleTurnsHaveArrows() {
    #expect(GoogleDrive.symbol(.turnLeft) == "arrow.turn.up.left")
    #expect(GoogleDrive.symbol(.turnUTurnClockwise) == "arrow.uturn.right")
    #expect(GoogleDrive.symbol(.destination) == "flag.checkered")
    #expect(GoogleDrive.symbol(.unknown) == "arrow.up")
}

@Test func newsIsReadFromBothKinds() {
    let map = #"<?xml version="1.0"?><urlset xmlns="a" xmlns:news="b"><url><loc>https://a.id/1</loc><news:news><news:publication_date>2026-12-24T15:57:05+07:00</news:publication_date><news:title>Banjir &amp; Macet</news:title></news:news></url><url><loc>javascript:x</loc><news:news><news:publication_date>2026-12-24T15:57:05+07:00</news:publication_date><news:title>Bad link</news:title></news:news></url></urlset>"#
    let feed = "<rss><channel><title>Antara</title><item><title><![CDATA[Truk terguling]]></title><link>https://b.id/2</link><pubDate>Thu, 24 Dec 2026 16:02:11 +0700</pubDate></item><item><title>No date</title><link>https://b.id/3</link></item></channel></rss>"
    let a = NewsReader.read(Data(map.utf8), source: "A"), b = NewsReader.read(Data(feed.utf8), source: "B")
    #expect(a.map(\.title) == ["Banjir & Macet"])
    #expect(b.map(\.title) == ["Truk terguling"])
    #expect(b[0].date.timeIntervalSince(a[0].date) == 306)
    #expect(NewsReader.read(Data("<html><p>oops".utf8), source: "A").isEmpty)
}

@Test(arguments: [
    ("Banjir Masih Genangi Trosobo Sidoarjo, Kemacetan Terjadi hingga Flyover", true),
    ("Kecelakaan Beruntun Tiga Truk di Duduksampeyan Gresik, Lalu Lintas Sempat Macet", true),
    ("Bus Harapan Jaya Tabrak Gerbang Tol Warugunung", true),
    ("Banjir Sidoarjo Sulit Surut, Subandi Minta Intervensi BBWS dan Provinsi", false),
    ("Dindik Jatim Minta Sekolah Bebaskan Murid dari PR Berat Selama Libur Nataru", false),
    ("Pemprov Jatim gelar pasar murah jaga stabilitas harga jelang Nataru", false),
]) func onlyRoadTroubleCounts(title: String, road: Bool) { #expect(RoadNews.isAboutRoads(title) == road) }

@Test func newsNeedsAPlaceOnTheWay() {
    let names = ["Kota Surabaya", "Jalan Raya Manukan", "Kec. Lakarsantri"].map(RoadNews.core)
    #expect(names == ["surabaya", "manukan", "lakarsantri"])
    #expect(RoadNews.names(names, in: "Motor Terbakar di Jalan Raya Manukan, Lalin Tersendat"))
    #expect(!RoadNews.names(names, in: "Banjir di Sidoarjo"))
    #expect(!RoadNews.names(names, in: "Manukanan macet"))
}

@MainActor @Test func aSilentServiceDoesNotHangTheTrip() async throws {
    let silent: Int? = try await NavModel.answer(within: 0.05) { _ in }
    #expect(silent == nil)
    let twice: Int? = try await NavModel.answer(within: 0.05) { done in done(.success(7)); done(.success(8)) }
    #expect(twice == 7)
    await #expect(throws: URLError.self) { let _: Int? = try await NavModel.answer(within: 1) { done in done(.failure(URLError(.timedOut))) } }
}

@Test func trafficLoadsTheScreenThenTheWay() {
    let car = CLLocationCoordinate2D(latitude: -7.2829, longitude: 112.6505)
    let screen = MKCoordinateRegion(center: car, span: .init(latitudeDelta: 0.02, longitudeDelta: 0.03))
    let road = (0..<16).map { RouteTracker.step(car, Double($0) * 400, 90) }, goal = CLLocationCoordinate2D(latitude: -7.2632, longitude: 112.7405)
    let parked = Traffic.plan(screen: screen, car: car, road: [], goal: nil), trip = Traffic.plan(screen: screen, car: car, road: road, goal: goal)
    #expect(Array(trip.wants.map(\.tile).prefix(trip.visible.count)) == trip.visible, "the screen comes first")
    #expect(Set(trip.wants.map(\.tile)).count == trip.wants.count, "nothing twice")
    #expect(trip.wants.count > trip.visible.count && trip.wants.count <= 28)
    #expect(trip.wants.last?.every == 300, "the end of the trip comes last")
    let far = MKCoordinateRegion(center: .init(latitude: -6.2, longitude: 106.8), span: .init(latitudeDelta: 0.02, longitudeDelta: 0.03))
    #expect(Traffic.plan(screen: far, car: car, road: [], goal: nil).wants.count > parked.visible.count, "looking elsewhere keeps the car's own squares")
    #expect(Traffic.plan(screen: nil, car: nil, road: [], goal: nil).wants.isEmpty)
}

@Test func onlyRoadsWorthDrawing() {
    func road(_ n: Int, _ flow: Traffic.Flow, _ metres: Double) -> Traffic.Road { .init(id: "\(n)", flow: flow, line: MKPolyline(), metres: metres) }
    let few = [road(1, .free, 5)], many = (0..<2000).map { road($0, .free, Double($0)) } + (2000..<2100).map { road($0, .heavy, 1) }
    #expect(Traffic.worthDrawing(few).count == 1)
    let drawn = Traffic.worthDrawing(many)
    #expect(drawn.count == Traffic.budget)
    #expect(drawn.filter { $0.flow == .heavy }.count == 100, "every jam stays")
    #expect(drawn.contains { $0.metres == 1999 } && !drawn.contains { $0.flow == .free && $0.metres < 1200 })
}

@Test func googlesPageSaysWhereItLooks() throws {
    let m = try #require(GooglePlace.middle(URL(string: "https://www.google.com/maps/@-7.2829,112.6505,15z/data=!5m1!1e1?entry=ttu")))
    #expect(m.zoom == 15 && m.spot.latitude == -7.2829)
    // Measured in a browser: dragging that page by 200 points moved its middle to 112.6590831.
    #expect(abs(m.points(to: .init(latitude: -7.2829, longitude: 112.6590831)).width - 200) < 1)
    #expect(m.points(to: .init(latitude: -7.30, longitude: 112.6505)).height > 0, "south is down")
    for bad in ["https://evil.com/maps/@-7.2,112.6,15z", "https://www.google.com/maps/", "https://www.google.com/maps/@-97.2,112.6,15z", "https://www.google.com/maps/dir/a/b"] { #expect(GooglePlace.middle(URL(string: bad)) == nil) }
}

@Test func swipesTurnOnePage() {
    func end(_ from: Int, _ dx: CGFloat, _ flick: CGFloat) -> Int { Pager.target(from: from, moved: dx, flick: flick, width: 800, last: 2) }
    #expect(end(0, -300, -400) == 1 && end(0, 300, 400) == -1, "both ways from the dashboard")
    #expect(end(1, 300, 400) == 0 && end(2, -300, -400) == 2)
    #expect(end(1, -30, -300) == 2, "a short quick flick is enough")
    #expect(end(1, -200, 90) == 1, "flicked back")
    #expect(end(1, -60, -70) == 1, "too little")
    #expect(Pager.place(from: 2, moved: 0.4, last: 2) == 2.1 && Pager.place(from: 1, moved: -0.5, last: 2) == 0.5)
}

@Test func unchangedRoadsKeepTheirLine() {
    let a = CLLocationCoordinate2D(latitude: -7.28, longitude: 112.65), b = CLLocationCoordinate2D(latitude: -7.27, longitude: 112.66), tile = Traffic.Tile(z: 14, x: 1, y: 1)
    let one = FlowTile.Line(flow: .free, line: [a, b]), other = FlowTile.Line(flow: .free, line: [b, a])
    let first = Traffic.roads([one, other, one], in: tile, old: [])
    #expect(Set(first.map(\.id)).count == 3, "twins get their own names")
    let second = Traffic.roads([one, FlowTile.Line(flow: .heavy, line: [b, a])], in: tile, old: first)
    #expect(second[0].line === first[0].line && second[1].line !== first[1].line)
}
