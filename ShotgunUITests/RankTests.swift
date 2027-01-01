import XCTest

/// Opens every tab of TripRank with made-up data, upright and lying, and keeps pictures of them.
final class RankTests: Flow {
    private func open(_ part: String, landscape: Bool) { launch(landscape: landscape, extra: ["-rankdemo", "-rankpart", part]); see(app.tabBars.firstMatch, 20) }

    func testEveryTabUpright() {
        for (part, title, sees) in [("summary", "Summary", "This Season"), ("ranking", "Ranking", "budi"), ("friends", "Friends", "Share My Car"), ("trips", "Trips", "Pakuwon Mall"), ("cameras", "Speed Cameras", "Warn Me")] {
            open(part, landscape: false); see(app.navigationBars[title]); see(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", sees)).firstMatch); shot("rank-\(part)")
        }
    }
    func testEveryTabLying() { for part in ["summary", "ranking", "friends", "trips"] { open(part, landscape: true); sleep(1); shot("rank-\(part)-wide") } }
    func testATrip() {
        open("trips", landscape: false); let trip = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Universitas Ciputra'")).firstMatch; see(trip); trip.tap(); see(app.staticTexts["Drive Details"]); sleep(3); shot("rank-trip")
    }
    func testWithoutAnAccount() { launch(landscape: false, extra: ["-rankonly", "-rankpart", "ranking"]); see(app.buttons["Create an account"].firstMatch, 20); shot("rank-door") }
}
