import CoreLocation
import Testing
@testable import Shotgun

private let noon = Date(timeIntervalSince1970: 1_800_000_000)
private func fix(_ north: Double, _ seconds: Double, speed: Double = 12, error: Double = 5) -> CLLocation {
    CLLocation(coordinate: .init(latitude: -7.28 + north / 111_195, longitude: 112.63), altitude: 0, horizontalAccuracy: error, verticalAccuracy: 5, course: 0, speed: speed, timestamp: noon.addingTimeInterval(seconds))
}

@Test func `a drive counts its metres, a red light and a crawl included`() {
    var r = TripRecorder()
    for s in 0...100 { r.add(fix(Double(s) * 12, Double(s)), to: s > 50 ? "Home" : nil) }
    #expect(abs(r.trip!.metres - 1200) < 12 && r.trip!.seconds == 100 && r.trip!.to == "Home")
    // Five minutes at the light, 60 m of crawling, then on.
    for s in 101...400 { r.add(fix(1200 + Double(s - 100) * 0.2, Double(s), speed: 0.2)) }
    r.add(fix(1272, 401))
    #expect(abs(r.trip!.metres - 1272) < 12 && r.trip!.seconds == 401)
}

@Test func `walking, a lying phone and GPS jumps are no drive`() {
    var r = TripRecorder()
    for s in 0...300 { r.add(fix(Double(s) * 1.4, Double(s), speed: 1.4)); r.add(fix(Double.random(in: -30...30), Double(s) + 0.5, speed: -1)) }
    #expect(r.trip == nil)
    r.add(fix(0, 400)); r.add(fix(12, 401)); r.add(fix(90_000, 402)); r.add(fix(24, 403, error: 400)); r.add(fix(90_012, 403))
    #expect(r.trip!.metres < 30)
}

@Test func `a long stop or an arrival begins a new trip, a restart goes on`() {
    var r = TripRecorder()
    r.add(fix(0, 0)); r.add(fix(120, 10))
    let first = r.trip!
    r.add(fix(140, 700)); #expect(r.trip!.id != first.id && r.trip!.metres == 0)
    var again = TripRecorder(resuming: first)
    again.add(fix(500, 60)); again.add(fix(620, 70)); #expect(again.trip!.id == first.id && abs(again.trip!.metres - 240) < 3)
    again.close(); again.add(fix(700, 80, speed: 3)); #expect(again.trip == nil); again.add(fix(720, 82)); #expect(again.trip!.id != first.id)
}

@Test func `fuel in rupiah`() {
    let trip = Trip(start: noon, end: noon.addingTimeInterval(1440), metres: 24_000)
    #expect(trip.rupiah(kmPerLitre: 12, price: 10_000) == 20_000)
    #expect(Format.rupiah(20_049) == "Rp 20.000" && Format.rupiah(1_234_567) == "Rp 1.234.600" && Format.rupiah(-5) == "Rp 0")
    #expect(trip.rupiah(kmPerLitre: 0, price: 10_000).isFinite)
}

@Test func `when to leave`() {
    let a = Appointment(id: "x", title: "Dentist", place: Place(name: "Dentist", detail: "", latitude: 0, longitude: 0), start: noon, travel: 1500)
    #expect(a.leave == noon.addingTimeInterval(-1800))
    #expect(!a.isDue(at: noon.addingTimeInterval(-5 * 3600)) && a.isDue(at: noon.addingTimeInterval(-3600)) && a.isDue(at: noon.addingTimeInterval(-60)) && !a.isDue(at: noon))
    #expect(!a.isLate(at: noon.addingTimeInterval(-1900)) && a.isLate(at: noon.addingTimeInterval(-1830)))
    #expect(["Tunjungan Plaza, Surabaya", "Jl. Raya Darmo 1"].allSatisfy(Appointment.isAddress))
    #expect(!["https://zoom.us/j/1", "Zoom", "Online", " ", "Microsoft Teams Meeting", "Google Meet"].contains(where: Appointment.isAddress))
}
