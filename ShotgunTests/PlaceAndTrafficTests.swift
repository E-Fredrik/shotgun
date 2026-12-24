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
