import CoreLocation
import MapKit
import XCTest

/// Real taps through the real app. Maps, search and routes are live; Spotify is e2e/fake_spotify.py.
@MainActor class Flow: XCTestCase {
    let app = XCUIApplication()
    let start = CLLocationCoordinate2D(latitude: -7.2850, longitude: 112.6316)
    var base: String { "http://127.0.0.1:" + (ProcessInfo.processInfo.environment["SPOTIFY_PORT"] ?? "9099") }

    override func setUp() async throws {
        continueAfterFailure = false
        addUIInterruptionMonitor(withDescription: "location") { alert in
            for name in ["Allow While Using App", "Allow Once"] where alert.buttons[name].exists { alert.buttons[name].tap(); return true }
            return false
        }
    }

    func launch(landscape: Bool = true, reset: Bool = true, extra: [String] = [], news: Bool = false) {
        XCUIDevice.shared.orientation = landscape ? .landscapeRight : .portrait
        XCUIDevice.shared.location = XCUILocation(location: fix(start))
        app.launchArguments = (reset ? ["-reset"] : []) + extra
        app.launchEnvironment["SPOTIFY_BASE"] = base
        app.launchEnvironment["TOMTOM_BASE"] = base
        app.launchEnvironment["WEATHER_BASE"] = base
        app.launchEnvironment["LYRICS_BASE"] = base
        app.launchEnvironment["NEWS_BASE"] = base + (news ? "/news" : app.launchEnvironment["NEWS_LATE"] != nil ? "/late" : "/quiet")
        app.launch()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow While Using App"]
        if allow.waitForExistence(timeout: 3) { allow.tap() }
    }

    func fix(_ c: CLLocationCoordinate2D, course: Double = -1, speed: Double = -1) -> CLLocation {
        CLLocation(coordinate: c, altitude: 10, horizontalAccuracy: 5, verticalAccuracy: 5, course: course, speed: speed, timestamp: .now)
    }

    func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name; a.lifetime = .keepAlways; add(a)
    }

    func see(_ e: XCUIElement, _ seconds: Double = 12, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(e.waitForExistence(timeout: seconds), "Not on screen: \(e)", file: file, line: line)
    }

    func until(_ seconds: Double = 12, _ what: String, file: StaticString = #filePath, line: UInt = #line, _ ok: () async throws -> Bool) async throws {
        let end = Date.now.addingTimeInterval(seconds)
        while Date.now < end { if try await ok() { return }; try await Task.sleep(for: .milliseconds(200)) }
        XCTFail("Never happened: \(what)", file: file, line: line)
    }

    /// The button with this name that a finger can reach now. The map page stays alive behind the others with its own player.
    func hit(_ name: String) -> XCUIElement {
        let all = app.buttons.matching(NSPredicate(format: "label == %@", name))
        for _ in 0..<40 {
            if let found = all.allElementsBoundByIndex.first(where: { $0.isHittable }) { return found }
            Thread.sleep(forTimeInterval: 0.25)
        }
        print("NOT REACHABLE:", name, "| on screen:", app.buttons.allElementsBoundByIndex.map { "\($0.label)\($0.isHittable ? "" : " (covered)")" })
        return all.firstMatch
    }

    /// The last button of the dock shows the dashboard, and there all apps.
    func allApps() {
        if app.buttons["Dashboard"].exists { hit("Dashboard").tap(); Thread.sleep(forTimeInterval: 0.6) }
        // The pages slide for a moment, a tap in it gets lost.
        hit("All apps").tap(); Thread.sleep(forTimeInterval: 0.6)
    }

    /// In Maps the map reaches every edge of the screen.
    func mapFillsScreen(_ line: UInt = #line) { see(app.maps.firstMatch, line: line); XCTAssertEqual(app.maps.firstMatch.frame, app.frame, "the map fills the screen", line: line) }

    /// Round buttons need air between them.
    func airy(_ line: UInt = #line) {
        let x = ["Set Home", "Set Work", "Food", "Fuel"].map { hit($0).frame }
        for (a, b) in zip(x, x.dropFirst()) { XCTAssertGreaterThanOrEqual(b.midX - a.midX - 44, 12, "cramped", line: line) }
    }

    func openMaps() { if app.buttons["Open Maps"].exists { app.buttons["Open Maps"].tap() }; see(app.buttons["Zoom in"]) }
    /// The player on the dashboard.
    var player: XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Open music'")).firstMatch }

    /// Opens the arrival bar, where the buttons for the trip are.
    func options() { openMaps(); if !app.buttons["End trip"].exists { hit("Trip options").tap() }; see(app.buttons["End trip"]) }

    /// The driver must always see the car, whole, inside the map and clear of the arrival bar.
    func carVisible(_ line: UInt = #line) {
        let car = app.descendants(matching: .any)["car"].firstMatch
        see(car, line: line)
        let c = car.frame, bar = app.buttons[app.buttons["Trip options"].exists ? "Trip options" : "Arrival"].frame, turn = app.descendants(matching: .any)["turn"].firstMatch.frame, screen = app.frame
        XCTAssertTrue(screen.contains(c), "car \(c) off the screen", line: line)
        XCTAssertFalse(c.intersects(bar), "car \(c) under the bar \(bar)", line: line)
        let speed = app.descendants(matching: .any)["speed"].firstMatch
        if speed.exists, c.intersects(speed.frame) { shot("car-under-speed"); XCTFail("car \(c) and its street name under the speed \(speed.frame)", line: line) }
        XCTAssertFalse(c.intersects(turn), "car \(c) under the turn \(turn)", line: line)
        for name in ["Previous song", "Next song"] where app.buttons[name].exists { XCTAssertFalse(c.intersects(app.buttons[name].frame), "car under the player", line: line) }
    }

    func text(_ part: String) -> XCUIElement { app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", part)).firstMatch }

    func search(_ words: String) {
        app.buttons["Search Maps"].tap()
        let field = app.textFields.firstMatch
        see(field); field.tap(); field.typeText(words)
    }

    @discardableResult func fake(_ path: String) async throws -> Data { try await URLSession.shared.data(from: URL(string: base + "/test/" + path)!).0 }

    func logIn() async throws {
        app.buttons["Music"].tap()
        let field = app.textFields["Client ID"]
        see(field); field.tap(); field.typeText("test-client\n")
        app.buttons["Log in"].tap()
        let go = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Continue"]
        see(go); go.tap()
        // The login sheet belongs to Safari. Listing the buttons while it closes fails the test.
        see(app.buttons["Shuffle"], 20); try await Task.sleep(for: .seconds(1.5))
        see(hit("Pause"), 20)
    }

    func dial(_ c: CLLocationCoordinate2D, _ d: CLLocationCoordinate2D) -> Double {
        let r = Double.pi / 180, dl = (d.longitude - c.longitude) * r
        return (atan2(sin(dl) * cos(d.latitude * r), cos(c.latitude * r) * sin(d.latitude * r) - sin(c.latitude * r) * cos(d.latitude * r) * cos(dl)) / r + 360).truncatingRemainder(dividingBy: 360)
    }

    /// Points every 25 m or so along Apple's route.
    func route(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D, every gap: Double = 25) async throws -> [CLLocationCoordinate2D] {
        let r = MKDirections.Request()
        r.source = MKMapItem(placemark: MKPlacemark(coordinate: a)); r.destination = MKMapItem(placemark: MKPlacemark(coordinate: b)); r.transportType = .automobile
        let line = try await MKDirections(request: r).calculate().routes[0].polyline
        var p = [CLLocationCoordinate2D](repeating: .init(), count: line.pointCount)
        line.getCoordinates(&p, range: NSRange(location: 0, length: p.count))
        var out = [p[0]]
        for q in p.dropFirst() {
            let from = out.last!, d = CLLocation(latitude: from.latitude, longitude: from.longitude).distance(from: CLLocation(latitude: q.latitude, longitude: q.longitude))
            let n = max(1, Int(d / gap))
            for k in 1...n { let t = Double(k) / Double(n); out.append(.init(latitude: from.latitude + t * (q.latitude - from.latitude), longitude: from.longitude + t * (q.longitude - from.longitude))) }
        }
        return out
    }
}

final class DriveTests: Flow {
    func testDriveToAPlaceWithEveryTurnOnScreen() async throws {
        launch()
        airy(); try await Task.sleep(for: .seconds(2)); shot("drive-dash")
        app.buttons["Open Maps"].tap(); mapFillsScreen(); airy(); try await Task.sleep(for: .seconds(2)); shot("drive-idle")
        XCTAssertFalse(app.buttons["Open Maps"].exists)
        app.buttons["Dashboard"].tap(); see(app.buttons["Open Maps"]); app.buttons["Maps"].tap(); mapFillsScreen(); app.buttons["Dashboard"].tap()
        search("Bakso Jalil")
        let place = app.buttons["place"].firstMatch
        see(place); XCTAssertTrue(place.label.contains("Bakso Jalil"), place.label); shot("drive-search"); place.tap()
        // It stays on the dashboard: the choice takes the whole left column, and with Go the player comes back.
        see(app.buttons["Go"], 25); XCTAssertTrue(app.buttons["Open Maps"].isHittable, "still the dashboard"); try await until(3, "the choice has the player's place") { !(player.exists && player.isHittable) }
        try await Task.sleep(for: .seconds(2)); shot("drive-preview-dash")
        app.buttons["Close"].firstMatch.tap(); try await until(4, "the player is back after Close") { player.exists && player.isHittable }
        search("Bakso Jalil"); see(place); place.tap(); see(app.buttons["Go"], 25); app.buttons["Go"].doubleTap()
        let turn = app.descendants(matching: .any)["turn"].firstMatch
        see(turn); try await until(4, "the player is back") { player.exists && player.isHittable }; XCTAssertTrue(app.buttons["Open Maps"].isHittable, "still the dashboard")
        try await Task.sleep(for: .seconds(2)); carVisible(); shot("drive-first-turn-dash")
        openMaps(); try await Task.sleep(for: .seconds(2)); carVisible(); mapFillsScreen(); shot("drive-first-turn")
        app.buttons["Music"].tap()
        see(app.descendants(matching: .any)["turnStrip"].firstMatch); shot("drive-strip-on-music")
        app.descendants(matching: .any)["turnStrip"].firstMatch.tap()
        see(turn)
        app.buttons["Dashboard"].tap(); see(app.buttons["Arrival"]); try await Task.sleep(for: .seconds(2)); carVisible(); shot("drive-dash-driving"); app.buttons["Open Maps"].tap()
        options(); shot("drive-options"); carVisible()
        app.buttons["End trip"].tap()
        see(app.buttons["Search Maps"])
        XCTAssertFalse(turn.exists)
    }

    /// Close to a turn its arrow is large on every page, a tap hides it until the next one. The drive ends up in the trip log.
    func testBigTurnAndTripLog() async throws {
        launch(extra: ["-fakemedia"]); let goal = CLLocationCoordinate2D(latitude: -7.2752, longitude: 112.6420), big = app.buttons["bigTurn"], turn = app.descendants(matching: .any)["turn"].firstMatch
        search("\(goal.latitude), \(goal.longitude)"); see(app.buttons["place"].firstMatch); app.buttons["place"].firstMatch.tap(); see(app.buttons["Go"], 25); let road = try await route(start, goal); app.buttons["Go"].tap(); see(turn)
        app.buttons["Music"].tap(); XCTAssertFalse(big.exists, "still far away")
        var i = 0
        func drive(_ most: Int, until done: () -> Bool) async throws { for _ in 0..<most where i < road.count - 1 && !done() { XCUIDevice.shared.location = XCUILocation(location: fix(road[i], course: dial(road[i], road[i + 1]), speed: 12)); i += 1; try await Task.sleep(for: .milliseconds(500)) } }
        try await drive(30) { big.exists }; see(big, 2); XCTAssertTrue(big.label.contains("Turn right"), big.label); try await Task.sleep(for: .milliseconds(600)); shot("drive-big-music")
        XCTAssertTrue(hit("Next song").isHittable, "the keys stay free"); hit("Phone").tap(); see(big, 2); shot("drive-big-phone")
        hit("Dashboard").tap(); see(turn); try await Task.sleep(for: .seconds(1)); XCTAssertFalse(big.exists); carVisible(); shot("drive-big-dash"); openMaps(); try await Task.sleep(for: .seconds(1)); carVisible(); shot("drive-big-maps")
        XCUIDevice.shared.orientation = .portrait; try await Task.sleep(for: .seconds(2)); XCUIDevice.shared.location = XCUILocation(location: fix(road[i], course: dial(road[i], road[i + 1]), speed: 12)); try await Task.sleep(for: .seconds(1)); carVisible(); shot("drive-big-maps-portrait"); hit("Music").tap(); see(big, 3); shot("drive-big-portrait")
        XCUIDevice.shared.orientation = .landscapeRight; try await Task.sleep(for: .seconds(2)); XCUIDevice.shared.location = XCUILocation(location: fix(road[i], course: dial(road[i], road[i + 1]), speed: 12)); see(big, 3)
        big.tap(); try await until(3, "hidden") { !big.exists }; try await drive(1) { false }; try await Task.sleep(for: .seconds(1)); XCTAssertFalse(big.exists, "hidden for this turn")
        try await drive(45) { big.exists }; see(big, 2); shot("drive-big-next")
        hit("Dashboard").tap(); try await Task.sleep(for: .seconds(1)); options(); app.buttons["End trip"].tap(); allApps(); let logs = app.buttons["Trip log"]; if !logs.exists || !logs.isHittable { app.swipeLeft() }; hit("Trip log").tap()
        let row = app.descendants(matching: .any)["trip"].firstMatch, sum = app.descendants(matching: .any)["tripSum"].firstMatch; see(sum); shot("drive-trips"); let before = sum.label; XCTAssertTrue(before.contains("Rp") && !before.contains("Rp 0"), before)
        for _ in 0..<8 { app.steppers.firstMatch.buttons["Decrement"].tap() }; try await until(3, "the cost follows the car") { sum.label != before }
        for _ in 0..<4 where !(row.exists && row.isHittable) { app.swipeUp() }; see(row); XCTAssertTrue(row.label.contains("m"), row.label); shot("drive-trips-list")
        row.swipeLeft(); app.buttons["Delete"].firstMatch.tap(); try await until(4, "deleted") { !row.exists }; app.buttons["Done"].tap(); try await Task.sleep(for: .seconds(1))
        hit("Trip log").tap(); see(sum); XCTAssertTrue(sum.label.contains("Rp 0"), "a deleted trip stays away: \(sum.label)")
    }

    /// The real calendar of the simulator: off until asked, then a button on the dashboard and a warning from iOS.
    func testTimeToLeave() async throws {
        let home = XCUIApplication(bundleIdentifier: "com.apple.springboard"), leave = app.buttons["leave"]
        app.resetAuthorizationStatus(for: .calendar)
        func ask() async throws {
            allApps(); if !app.buttons["Settings"].exists || !app.buttons["Settings"].isHittable { app.swipeLeft() }; hit("Settings").tap(); let toggle = app.switches["Tell me when to leave"]
            for _ in 0..<5 where !(toggle.exists && toggle.isHittable) { app.swipeUp() }; see(toggle); XCTAssertEqual(toggle.value as? String, "0"); toggle.switches.firstMatch.tap()
        }
        launch(extra: ["-fakeevent", "40"]); try await Task.sleep(for: .seconds(2)); XCTAssertFalse(leave.exists, "off at first"); try await ask()
        let allow = home.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Full Access'")).firstMatch; see(allow); allow.tap()
        if home.buttons["Allow"].waitForExistence(timeout: 5) { home.buttons["Allow"].tap() }
        try await until(5, "on") { app.switches["Tell me when to leave"].value as? String == "1" }; shot("place-leave-settings"); app.buttons["Done"].tap(); hit("Dashboard").tap()
        see(leave, 25); XCTAssertTrue(leave.label.contains("Leave ") && leave.label.contains("dentist"), leave.label); try await Task.sleep(for: .seconds(1)); airy(); shot("place-leave"); XCTAssertTrue(hit("Search Maps").isHittable)
        let minutes = Double((leave.value as! String).split(separator: " ")[0])!
        leave.tap(); see(app.buttons["Go"], 25); XCTAssertTrue(text("Shotgun test dentist").exists); app.buttons["Close"].firstMatch.tap()
        // Known by its address only, and already late.
        launch(reset: false, extra: ["-fakeevent", "12", "-fakeaddress"]); see(leave, 30); XCTAssertTrue(leave.label.contains("Leave now"), leave.label); shot("place-leave-now")
        // Ten minutes before leaving iOS says so, with Shotgun in the background.
        launch(reset: false, extra: ["-fakeevent", "\(minutes + 15.75)"]); see(leave, 25); XCUIDevice.shared.press(.home)
        let note = home.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'with the usual traffic'")).firstMatch; XCTAssertTrue(note.waitForExistence(timeout: 85), "a notification"); shot("place-leave-note")
    }

    func testCalendarRefused() async throws {
        app.resetAuthorizationStatus(for: .calendar); let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        launch(); allApps(); if !app.buttons["Settings"].exists || !app.buttons["Settings"].isHittable { app.swipeLeft() }; hit("Settings").tap(); let toggle = app.switches["Tell me when to leave"]
        for _ in 0..<5 where !(toggle.exists && toggle.isHittable) { app.swipeUp() }; toggle.switches.firstMatch.tap()
        let no = home.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Don'")).firstMatch; see(no); no.tap(); see(app.buttons["Allow the calendar in iOS Settings"]); XCTAssertEqual(toggle.value as? String, "0"); shot("place-leave-refused")
    }

    /// Whether the road bends sharply to the right (or left) 15 to 50 m after this point. Nil without a clear corner.
    func corner(_ road: [CLLocationCoordinate2D], after i: Int) -> Bool? {
        func gap(_ a: Int, _ b: Int) -> Double { CLLocation(latitude: road[a].latitude, longitude: road[a].longitude).distance(from: .init(latitude: road[b].latitude, longitude: road[b].longitude)) }
        var far = 0.0
        for k in (i + 1)..<max(i + 2, road.count - 1) where k < road.count - 1 {
            far += gap(k - 1, k); if far > 50 { return nil }
            let bend = (dial(road[k], road[k + 1]) - dial(road[k - 1], road[k]) + 540).truncatingRemainder(dividingBy: 360) - 180
            if abs(bend) > 60, abs(bend) < 130 { return far >= 15 ? bend > 0 : nil }
        }
        return nil
    }

    /// Drives the route the app is showing, takes a wrong road, gets a new route and arrives.
    func testFollowRouteRerouteAndArrive() async throws {
        launch()
        let goal = CLLocationCoordinate2D(latitude: -7.2752, longitude: 112.6420)
        search("\(goal.latitude), \(goal.longitude)")
        let place = app.buttons["place"].firstMatch
        see(place); place.tap()
        see(app.buttons["Go"], 25)
        app.buttons["Go"].tap()
        let turn = app.descendants(matching: .any)["turn"].firstMatch
        see(turn)
        let road = try await route(start, goal)
        var seen = Set<String>()
        let half = road.count / 2; var sides: [String] = []
        for i in 0..<half {
            XCUIDevice.shared.location = XCUILocation(location: fix(road[i], course: dial(road[i], road[i + 1]), speed: 12))
            try await Task.sleep(for: .milliseconds(350))
            if i % 4 == 0 { seen.insert(turn.label) }
            // The words must name the corner in front of the car, not the one after it. A bend without a junction has no words.
            if let right = corner(road, after: i), let near = turn.label.firstMatch(of: /^(\d+) m\b/), Int(near.1)! <= 60, let side = turn.label.lowercased().firstMatch(of: /left|right/)?.0 { sides.append((side == "right") == right ? "" : "\(turn.label) at a corner to the \(right ? "right" : "left")") }
        }
        XCTAssertGreaterThan(sides.count, 1, "corners on the way"); XCTAssertEqual(sides.filter { !$0.isEmpty }, [])
        let speed = app.descendants(matching: .any)["speed"].firstMatch; XCTAssertEqual(speed.label, "Speed 43")
        carVisible(); shot("drive-moving")
        XCTAssertGreaterThan(seen.count, 2, "The turn card should change while driving: \(seen)")
        // Wrong road: 300 m to the side.
        let off = CLLocationCoordinate2D(latitude: road[half].latitude - 0.0027, longitude: road[half].longitude - 0.0027)
        let before = turn.label
        for k in 0..<6 {
            XCUIDevice.shared.location = XCUILocation(location: fix(.init(latitude: off.latitude + Double(k) * 0.00002, longitude: off.longitude), course: 0, speed: 8))
            try await Task.sleep(for: .milliseconds(700))
        }
        try await until(20, "a new route after leaving the road") { turn.exists && turn.label != before && !turn.label.contains("New route") }
        shot("drive-rerouted")
        let again = try await route(off, goal)
        for i in again.indices.dropLast() {
            if !turn.exists { break }
            XCUIDevice.shared.location = XCUILocation(location: fix(again[i], course: dial(again[i], again[i + 1]), speed: 14))
            try await Task.sleep(for: .milliseconds(250))
        }
        XCUIDevice.shared.location = XCUILocation(location: fix(again.last!, speed: 0))
        see(text("You have arrived"), 15); shot("drive-arrived")
        app.buttons["Done"].tap()
        see(app.buttons["Search Maps"])
    }

    /// The Google button starts the drive in Shotgun: turns, Google's map, the car and the road ahead on it.
    func testDriveWithGoogleStaysInShotgun() async throws {
        launch(); XCTAssertTrue(app.buttons["Show Apple Maps"].isSelected)
        search("Bakso Jalil"); see(app.buttons["place"].firstMatch); app.buttons["place"].firstMatch.tap()
        see(app.buttons["Go with Google"], 25); shot("stop-with-google-choice"); app.buttons["Go with Google"].doubleTap()
        let turn = app.descendants(matching: .any)["turn"].firstMatch, car = app.descendants(matching: .any)["googleCar"].firstMatch
        see(turn); XCTAssertEqual(app.state, .runningForeground); see(car, 25); see(app.descendants(matching: .any)["googleRoute"].firstMatch); see(app.webViews.firstMatch)
        openMaps(); shot("stop-with-google-first"); try await Task.sleep(for: .seconds(14)); shot("stop-with-google"); XCTAssertTrue(app.buttons["Trip options"].isHittable)
        hit("Zoom out").tap(); try await Task.sleep(for: .seconds(8)); shot("stop-with-google-far")
        app.buttons["Dashboard"].tap(); try await Task.sleep(for: .seconds(8)); see(turn); shot("stop-with-google-dash"); app.buttons["Open Maps"].tap()
        XCUIDevice.shared.orientation = .portrait; try await Task.sleep(for: .seconds(9)); shot("stop-with-google-upright"); XCUIDevice.shared.orientation = .landscapeRight
        options(); app.buttons["End trip"].tap(); see(app.buttons["Search Maps"]); XCTAssertFalse(turn.exists)
    }

    /// The whole way with Google's map: the turns change, the car stays in the picture, and it arrives.
    func testGoogleDriveArrives() async throws {
        launch(); let goal = CLLocationCoordinate2D(latitude: -7.2752, longitude: 112.6420)
        search("\(goal.latitude), \(goal.longitude)"); see(app.buttons["place"].firstMatch); app.buttons["place"].firstMatch.tap()
        see(app.buttons["Go with Google"], 25); let road = try await route(start, goal); app.buttons["Go with Google"].tap()
        let turn = app.descendants(matching: .any)["turn"].firstMatch, car = app.descendants(matching: .any)["googleCar"].firstMatch
        see(turn); see(car, 25); try await Task.sleep(for: .seconds(8)); var seen = Set<String>()
        for i in road.indices.dropLast() {
            if !turn.exists { break }
            XCUIDevice.shared.location = XCUILocation(location: fix(road[i], course: dial(road[i], road[i + 1]), speed: 14)); try await Task.sleep(for: .milliseconds(450))
            if i % 6 == 0, turn.exists { seen.insert(turn.label) }
            if i == road.count / 2 { shot("stop-google-halfway"); XCTAssertTrue(app.frame.contains(CGPoint(x: car.frame.midX, y: car.frame.midY)), "\(car.frame)") }
        }
        XCUIDevice.shared.location = XCUILocation(location: fix(road.last!, speed: 0)); see(text("You have arrived"), 15); shot("stop-google-arrived")
        XCTAssertGreaterThan(seen.count, 2); app.buttons["Done"].tap(); see(app.buttons["Search Maps"])
    }
}

final class StopTests: Flow {
    func testAddReachAndRemoveStops() async throws {
        launch()
        search("Bakso Jalil"); see(app.buttons["place"].firstMatch); app.buttons["place"].firstMatch.tap()
        see(app.buttons["Go"], 25)
        app.buttons["Add stop"].tap()
        let field = app.textFields.firstMatch; see(field); field.tap(); field.typeText("Pakuwon Mall")
        see(app.buttons["place"].firstMatch); app.buttons["place"].firstMatch.tap()
        let drop = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Remove '"))
        see(drop.firstMatch); see(app.buttons["Go"], 25); shot("stop-preview")
        app.buttons["Go"].tap(); see(app.descendants(matching: .any)["turn"].firstMatch); shot("stop-driving")
        options(); app.buttons["Add stop"].tap(); hit("Fuel").tap()
        see(app.buttons["place"].firstMatch, 20); app.buttons["place"].firstMatch.tap()
        try await until(15, "two stops") { drop.count == 2 }
        try await Task.sleep(for: .seconds(3)); shot("stop-two")
        drop.firstMatch.tap(); try await until(10, "one stop left") { drop.count == 1 }
        // Park next to the mall: the stop counts as reached and the trip goes on.
        XCUIDevice.shared.location = XCUILocation(location: fix(.init(latitude: -7.2892, longitude: 112.6757), speed: 0))
        try await until(30, "the stop is reached") { drop.count == 0 }
        XCTAssertTrue(app.buttons["Trip options"].exists); shot("stop-reached")
    }

    /// Google's live map takes the place of ours, under our own cards.
    func testLiveTrafficInTheMap() async throws {
        launch(); hit("Show Google Maps with traffic").tap(); see(app.webViews.firstMatch, 15); try await Task.sleep(for: .seconds(9)); shot("stop-live-dash-area")
        hit("Show Apple Maps").tap(); try await until(6, "Apple's map on the dashboard") { !self.app.webViews.firstMatch.exists }; hit("Show Google Maps with traffic").tap()
        app.buttons["Open Maps"].tap()
        see(app.webViews.firstMatch, 15); XCTAssertTrue(app.buttons["Search Maps"].isHittable); XCTAssertTrue(app.buttons["Dashboard"].isHittable)
        try await Task.sleep(for: .seconds(9)); shot("stop-live-area")
        search("Bakso Jalil"); see(app.buttons["place"].firstMatch); app.buttons["place"].firstMatch.tap(); see(app.buttons["Go"], 25)
        try await until(25, "Google's route") { self.app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS 'min'")).count > 0 || self.app.webViews.links.count > 0 }
        try await Task.sleep(for: .seconds(6)); shot("stop-live-route"); app.buttons["Go"].tap(); see(app.descendants(matching: .any)["turn"].firstMatch); try await Task.sleep(for: .seconds(3)); shot("stop-live-driving")
        app.buttons["Dashboard"].tap(); try await Task.sleep(for: .seconds(2)); shot("stop-live-dash"); app.buttons["Maps"].tap()
        XCUIDevice.shared.orientation = .portrait; try await Task.sleep(for: .seconds(4)); shot("stop-live-portrait"); XCUIDevice.shared.orientation = .landscapeRight
        launch(reset: false); see(app.webViews.firstMatch, 15); app.buttons["Open Maps"].tap()
        search("Bakso Jalil"); see(app.buttons["place"].firstMatch); app.buttons["place"].firstMatch.tap(); see(app.buttons["Go"], 25); app.buttons["Go"].tap()
        hit("Show Apple Maps").tap(); try await until(6, "Apple's map") { !self.app.webViews.firstMatch.exists }; try await Task.sleep(for: .seconds(2)); carVisible()
    }

    func testTomTomColoursWithAKey() async throws {
        launch()
        func ownMap() { allApps(); hit("Settings").tap(); let row = app.buttons["Traffic colours on Apple's map"]; see(app.buttons["Done"]); for _ in 0..<4 where !(row.exists && row.isHittable) { app.swipeUp() }; see(row); row.tap(); see(app.buttons["Make a TomTom account"]) }
        ownMap(); XCTAssertFalse(app.buttons["Save TomTom key"].isEnabled)
        let key = app.textFields["TomTom key"]; key.tap(); key.typeText("wrong-key-0123456789\n"); app.buttons["Save TomTom key"].tap()
        try await Task.sleep(for: .seconds(2)); app.buttons["Traffic colours on Apple's map"].tap(); see(text("did not accept"))
        let again = app.textFields["TomTom key"]; again.tap(); again.typeText("good-key-0123456789\n"); app.buttons["Save TomTom key"].tap(); see(app.buttons["Done"]); app.buttons["Done"].tap()
        hit("Maps").tap(); try await until(12, "the colours come without moving the map") { self.app.buttons["Show Apple Maps"].value as? String == "Colours on the map" }; shot("stop-traffic-on")
        ownMap(); let on = app.switches.firstMatch; XCTAssertEqual(on.value as? String, "1"); on.switches.firstMatch.tap(); try await until(4, "off") { on.value as? String == "0" }
    }

    /// The car moves all the time, not only when a position comes. One a second, like on a phone.
    func testCarGlidesBetweenPositions() async throws {
        launch(); search("-7.2752, 112.6420"); see(app.buttons["place"].firstMatch); app.buttons["place"].firstMatch.tap()
        see(app.buttons["Go"], 25); let fine = try await route(start, .init(latitude: -7.2752, longitude: 112.6420), every: 2); app.buttons["Go"].tap()
        // Exactly 12 m from one to the next.
        var road = [fine[0]], way = 0.0; for (a, b) in zip(fine, fine.dropFirst()) { way += CLLocation(latitude: a.latitude, longitude: a.longitude).distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude)); if way >= 12 { road.append(b); way -= 12 } }
        let car = app.descendants(matching: .any)["car"].firstMatch; see(car); var n = 0
        func drive(_ seconds: Int, _ look: () -> Void = {}) async throws {
            for _ in 0..<seconds { let next = Date.now.addingTimeInterval(1); XCUIDevice.shared.location = XCUILocation(location: fix(road[n], course: dial(road[n], road[n + 1]), speed: 12)); n += 1; while Date.now < next { look(); try await Task.sleep(for: .milliseconds(20)) } }
        }
        try await drive(8); carVisible(); shot("stop-glide-dash"); let place = car.frame; try await drive(2); XCTAssertLessThan(hypot(car.frame.midX - place.midX, car.frame.midY - place.midY), 12, "the map moves with the car")
        openMaps(); try await drive(6); carVisible(); shot("stop-glide-maps")
        // A finger moves the map: now it stands still and the car drives over it.
        app.coordinate(withNormalizedOffset: .init(dx: 0.6, dy: 0.5)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: .init(dx: 0.55, dy: 0.6))); see(app.buttons["Centre the map on me"], 4); shot("stop-glide-dragged")
        var spots: [CGPoint] = []; try await drive(6) { let f = car.frame; spots.append(CGPoint(x: f.midX, y: f.midY)) }
        let steps = zip(spots, spots.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }, moved = steps.filter { $0 > 0.05 }
        print("GLIDE", spots.count, "looks,", moved.count, "moves, largest", steps.max() ?? 0, "way", steps.reduce(0, +))
        XCTAssertGreaterThan(moved.count, steps.count * 6 / 10, "it moves between the positions: \(steps)")
        // After 15 seconds it goes back by itself.
        if app.buttons["Centre the map on me"].exists { app.buttons["Centre the map on me"].tap() }; try await drive(4); carVisible(); shot("stop-glide-back")
        for _ in 0..<2 { hit("Zoom in").tap(); try await drive(2) }; carVisible(); shot("stop-glide-closer")
        app.maps.firstMatch.pinch(withScale: 0.4, velocity: -2); try await drive(3); XCTAssertFalse(app.buttons["Centre the map on me"].exists, "a pinch zooms and stays with the car"); carVisible(); shot("stop-glide-pinched"); options(); app.buttons["End trip"].tap(); try await Task.sleep(for: .seconds(3)); shot("stop-glide-ended"); see(app.buttons["Search Maps"])
        hit("Dashboard").tap(); try await Task.sleep(for: .seconds(2)); shot("stop-glide-idle"); hit("Maps").tap(); see(app.buttons["Zoom in"]); hit("Zoom out").tap(); try await Task.sleep(for: .seconds(1)); shot("stop-glide-idle-out"); hit("Centre the map on me").tap(); try await drive(3); shot("stop-glide-idle-back"); app.coordinate(withNormalizedOffset: .init(dx: 0.6, dy: 0.5)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.7))); see(app.buttons["Centre the map on me"], 4)
    }

    /// One button for the colours, on the dashboard and in Maps, on both maps.
    func testTrafficButton() async throws {
        for landscape in [true, false] {
            launch(landscape: landscape); func on() -> String? { hit("Traffic").value as? String }; func way(_ s: String) -> String { "stop-traffic-button-\(landscape ? "wide" : "upright")-\(s)" }
            XCTAssertEqual(on(), "Off", "nothing to show without a key"); hit("Traffic").tap(); let key = app.textFields["TomTom key"]; see(key); key.tap(); key.typeText("good-key-0123456789\n"); app.buttons["Save TomTom key"].tap()
            let apple = app.buttons["Show Apple Maps"]; try await until(15, "colours") { apple.value as? String == "Colours on the map" }; XCTAssertEqual(on(), "On"); shot(way("dash"))
            func apart() { let names = ["Traffic", "Open Maps", "Centre the map on me", "Zoom in", "Zoom out", "Show Apple Maps", "Show Google Maps with traffic", "Search Maps"].map { app.buttons[$0] }.filter { $0.exists && $0.isHittable }
                for (i, a) in names.enumerated() { XCTAssertTrue(app.frame.contains(a.frame), a.label); for b in names.dropFirst(i + 1) { XCTAssertFalse(a.frame.insetBy(dx: 1, dy: 1).intersects(b.frame), "\(a.label) and \(b.label)") } } }
            apart(); hit("Traffic").tap(); try await until(5, "colours gone") { apple.value as? String != "Colours on the map" }; XCTAssertEqual(on(), "Off"); XCTAssertTrue(app.buttons["Open Maps"].exists, "it does not open Maps")
            openMaps(); XCTAssertEqual(on(), "Off"); hit("Zoom in").tap(); see(app.buttons["Centre the map on me"]); try await Task.sleep(for: .seconds(1)); apart(); shot(way("maps-off")); hit("Traffic").tap(); try await until(15, "colours again") { apple.value as? String == "Colours on the map" }; shot(way("maps-on"))
            hit("Centre the map on me").tap(); XCUIDevice.shared.location = XCUILocation(location: fix(.init(latitude: -7.285, longitude: 112.6368))); hit("Show Google Maps with traffic").tap()
            // Google's own green lines, on the big road next to this spot.
            func green() -> Int { let shot = XCUIScreen.main.screenshot().image.cgImage!, n = 300; var px = [UInt8](repeating: 0, count: n * n * 4); let c = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!; c.interpolationQuality = .none; c.draw(shot, in: CGRect(x: 0, y: 0, width: n, height: n))
                return stride(from: 0, to: px.count, by: 4).count { px[$0] < 60 && px[$0 + 1] > 170 && (110..<180).contains(px[$0 + 2]) } }
            try await until(30, "Google's traffic") { green() > 60 }; XCTAssertEqual(on(), "On"); shot(way("google-on")); hit("Traffic").tap(); XCTAssertEqual(on(), "Off"); try await until(30, "no traffic on Google's map") { green() < 8 }; shot(way("google-off")); hit("Traffic").tap(); try await until(30, "Google's traffic again") { green() > 60 }; hit("Traffic").tap(); hit("Traffic").tap(); hit("Show Apple Maps").tap()
        }
    }

    /// The second TomTom key takes over while the first is refused, and each shows its own use.
    func testSecondTomTomKeyTakesOver() async throws {
        _ = try await fake("ok"); launch()
        func page() { allApps(); hit("Settings").tap(); let row = app.buttons["Traffic colours on Apple's map"]; see(app.buttons["Done"]); for _ in 0..<4 where !(row.exists && row.isHittable) { app.swipeUp() }; see(row); row.tap(); see(app.buttons["Make a TomTom account"]) }
        func use(_ n: Int) -> XCUIElement { app.descendants(matching: .any)["tomtom\(n)"].firstMatch }
        func pieces(_ n: Int) -> Int { Int(use(n).label.components(separatedBy: " of ")[0].components(separatedBy: ": ").last!.filter(\.isNumber)) ?? -1 }
        func enter(_ name: String, _ key: String, saves: Bool = true) { let field = app.textFields[name], save = app.buttons["Save " + name]; for _ in 0..<4 where !field.isHittable { app.swipeUp() }; field.tap(); field.typeText(key + "\n"); XCTAssertEqual(save.isEnabled, saves, key); if saves { save.tap() } }
        page(); XCTAssertFalse(use(1).exists); XCTAssertFalse(use(2).exists); enter("TomTom key", "good-one-0123456789"); app.buttons["Traffic colours on Apple's map"].tap()
        enter("Second TomTom key", "good-one-0123456789", saves: false); enter("Second TomTom key", "-two"); see(app.buttons["Done"]); app.buttons["Done"].tap()
        hit("Maps").tap(); try await until(15, "colours") { self.app.buttons["Show Apple Maps"].value as? String == "Colours on the map" }; try await Task.sleep(for: .seconds(3))
        page(); see(use(1)); shot("stop-two-keys"); XCTAssertTrue(use(1).label.contains("In use now"), use(1).label); XCTAssertTrue(use(2).label.contains("Waiting"), use(2).label)
        XCTAssertGreaterThan(pieces(1), 0); XCTAssertEqual(pieces(2), 0)
        // The first one runs out: the same run of the app goes on with the second.
        _ = try await fake("firstout"); app.buttons["Close"].firstMatch.tap(); see(app.buttons["Done"]); app.buttons["Done"].tap()
        hit("Maps").tap(); XCUIDevice.shared.location = XCUILocation(location: fix(.init(latitude: -7.33, longitude: 112.73))); try await Task.sleep(for: .seconds(8))
        XCTAssertEqual(app.buttons["Show Apple Maps"].value as? String, "Colours on the map"); shot("stop-second-key-map")
        page(); see(use(1)); shot("stop-first-key-out"); app.scrollViews.firstMatch.swipeUp(); try await Task.sleep(for: .seconds(1)); XCTAssertTrue(app.textFields["Second TomTom key"].isHittable); shot("stop-second-key-row"); XCTAssertTrue(use(1).label.contains("not answering"), use(1).label); XCTAssertTrue(use(2).label.contains("In use now"), use(2).label); XCTAssertGreaterThan(pieces(2), 0)
        let before = pieces(2); launch(reset: false); page(); see(use(2)); XCTAssertGreaterThanOrEqual(pieces(2), before, "kept after a restart"); _ = try await fake("ok")
    }

    /// The map makes room for the news and comes back.
    func testRoadNewsBoxComesAndGoes() async throws {
        launch(news: true); let box = app.buttons["news"], player = app.maps.firstMatch
        see(player); let whole = player.frame
        see(box, 40); let label = box.label, place = box.frame
        XCTAssertTrue(label.contains("Pohon Tumbang"), label); XCTAssertTrue(label.contains("min ago"), label)
        XCTAssertGreaterThan(place.minY, whole.midY, "at the bottom of the map"); shot("stop-news-dash")
        app.buttons["Open Maps"].tap(); see(app.buttons["Zoom in"], 5); app.buttons["Dashboard"].tap(); try await until(5, "back") { !self.app.buttons["Zoom in"].exists }
        try await until(20, "the news goes by itself") { !box.exists }; try await Task.sleep(for: .seconds(1)); shot("stop-news-gone")
        try await Task.sleep(for: .seconds(18)); XCTAssertFalse(box.exists, "every news only once")
        allApps(); hit("Road news").tap(); try await until(8, "two about roads here and one elsewhere") { self.app.buttons.matching(identifier: "newsRow").count == 3 }; shot("stop-news-page")
    }

    func testRoadNewsIsClosedAndRemembered() async throws {
        let box = app.buttons["news"]
        launch(landscape: false, news: true); see(box, 40); try await Task.sleep(for: .seconds(1)); shot("stop-news-portrait"); box.tap(); see(text("Road news")); try await Task.sleep(for: .seconds(17)); XCTAssertTrue(app.buttons["newsRow"].firstMatch.exists, "the list stays open when the box goes"); hit("Close").tap()
        launch(news: true); see(box, 40); app.buttons["Close the news"].tap(); try await until(4, "closed") { !box.exists }
        launch(reset: false, news: true); try await Task.sleep(for: .seconds(25)); XCTAssertFalse(box.exists, "remembered after a restart")
        launch(news: true); see(box, 40); app.buttons["Open Maps"].tap(); see(box); try await Task.sleep(for: .seconds(1)); shot("stop-news-full")
    }

    /// Now and the coming hour, in both directions, over nothing else. Without a connection there is no badge, and it comes by itself later.
    func testWeatherOnTheDashboard() async throws {
        let badge = app.descendants(matching: .any)["weather"].firstMatch, speed = app.descendants(matching: .any)["speed"].firstMatch
        func fits(_ line: UInt = #line) {
            let f = badge.frame.union(app.links["Weather data by Open-Meteo.com"].frame)
            XCTAssertTrue(app.maps.firstMatch.frame.contains(f), "inside the map card", line: line); XCTAssertFalse(f.intersects(speed.frame), "speed stays free", line: line)
            for name in ["Show Apple Maps", "Show Google Maps with traffic", "Open Maps"] { XCTAssertFalse(f.intersects(app.buttons[name].frame), name, line: line) }
        }
        try await fake("down"); launch(); see(speed); try await Task.sleep(for: .seconds(6)); XCTAssertFalse(badge.exists, "nothing invented"); shot("stop-weather-offline")
        try await fake("storm"); see(badge, 30)
        XCTAssertEqual(badge.label, "Weather now: Partly cloudy, 30 degrees. Next hour: Thunderstorm, 29 degrees, 100 percent chance of rain"); fits(); shot("stop-weather-storm")
        app.buttons["Open Maps"].tap(); try await until(5, "only on the dashboard") { !badge.exists }; app.buttons["Dashboard"].tap(); see(badge)
        hit("Show Google Maps with traffic").tap(); try await Task.sleep(for: .seconds(8)); see(badge); shot("stop-weather-google"); hit("Show Apple Maps").tap()
        search("Bakso Jalil"); see(app.buttons["place"].firstMatch); app.buttons["place"].firstMatch.tap(); see(app.buttons["Go"], 40); try await Task.sleep(for: .seconds(1)); shot("stop-weather-choice"); XCTAssertFalse(badge.exists, "the routes start under it"); app.buttons["Go"].tap()
        see(app.descendants(matching: .any)["turn"].firstMatch); see(badge, 3); try await Task.sleep(for: .seconds(2)); fits(); carVisible(); shot("stop-weather-driving")
        try await fake("reset"); launch(landscape: false); see(badge); XCTAssertEqual(badge.label, "Weather now: Partly cloudy, 30 degrees. Next hour: Clear, 29 degrees, 0 percent chance of rain"); fits(); shot("stop-weather-portrait")
    }

    /// News that comes while a route is being chosen waits, and on the road it leaves the car, the turn and the arrival in sight.
    func testRoadNewsWhileDriving() async throws {
        app.launchEnvironment["NEWS_LATE"] = "1"; launch(); let box = app.buttons["news"], turn = app.descendants(matching: .any)["turn"].firstMatch
        app.buttons["Open Maps"].tap(); search("Bakso Jalil"); see(app.buttons["place"].firstMatch); app.buttons["place"].firstMatch.tap(); see(app.buttons["Go"], 40)
        // Opening the list asks for the news again.
        try await fake("latenews"); allApps(); hit("Road news").tap(); see(app.buttons["newsRow"].firstMatch); hit("Close").tap(); hit("Maps").tap(); see(app.buttons["Go"])
        try await Task.sleep(for: .seconds(17)); XCTAssertFalse(box.exists, "not over the route choices"); app.buttons["Go"].tap(); see(turn)
        see(box, 20); let place = box.frame; shot("stop-news-driving-full"); XCTAssertFalse(place.intersects(turn.frame), "the turn stays free"); carVisible()
        app.buttons["Dashboard"].tap(); try await Task.sleep(for: .seconds(1)); shot("stop-news-driving-dash"); if box.exists { carVisible() }
        try await until(20, "gone") { !box.exists }; try await Task.sleep(for: .seconds(1)); carVisible()
    }

    /// Google's map keeps the car in the free middle, also while it drives, until a finger moves the map.
    func testGoogleMapFollowsTheCar() async throws {
        launch(); hit("Show Google Maps with traffic").tap(); app.buttons["Open Maps"].tap()
        let car = app.descendants(matching: .any)["googleCar"].firstMatch, centre = app.buttons["Centre the map on me"], card = app.buttons["Search Maps"]
        func inTheMiddle(_ what: String) { let f = car.frame, free = CGPoint(x: (330 + 62 + app.frame.maxX - 80) / 2, y: app.frame.midY); XCTAssertLessThan(abs(f.midX - free.x), 70, what); XCTAssertLessThan(abs(f.midY - free.y), 45, what) }
        see(car, 25); try await Task.sleep(for: .seconds(9)); shot("stop-google-car"); inTheMiddle("at the start"); XCTAssertFalse(centre.exists); XCTAssertTrue(card.isHittable)
        for n in 1...20 { XCUIDevice.shared.location = XCUILocation(location: fix(.init(latitude: start.latitude, longitude: start.longitude + Double(n) * 0.00015), course: 90, speed: 14)); try await Task.sleep(for: .milliseconds(900)) }
        try await Task.sleep(for: .seconds(2)); shot("stop-google-car-moved"); inTheMiddle("after 330 m")
        let page = app.webViews.firstMatch; page.coordinate(withNormalizedOffset: .init(dx: 0.6, dy: 0.5)).press(forDuration: 0.1, thenDragTo: page.coordinate(withNormalizedOffset: .init(dx: 0.45, dy: 0.45)))
        see(centre, 8); shot("stop-google-dragged"); centre.tap(); try await until(6, "following again") { !centre.exists }; try await Task.sleep(for: .seconds(10)); shot("stop-google-back"); inTheMiddle("after the button")
        hit("Zoom in").tap(); try await Task.sleep(for: .seconds(9)); shot("stop-google-closer"); inTheMiddle("closer")
    }

    /// Google's map, the route and the car stay together under the finger, at once, and the buttons zoom without a new page.
    func testGoogleMapMovesWithTheFinger() async throws {
        launch(); hit("Show Google Maps with traffic").tap(); openMaps(); let car = app.descendants(matching: .any)["googleCar"].firstMatch, page = app.webViews.firstMatch; see(car, 25); see(page, 25); try await Task.sleep(for: .seconds(9))
        search("Bakso Jalil"); see(app.buttons["place"].firstMatch); app.buttons["place"].firstMatch.tap(); see(app.buttons["Go"], 25); try await Task.sleep(for: .seconds(3)); app.buttons["Go"].tap()
        see(app.descendants(matching: .any)["turn"].firstMatch); see(app.descendants(matching: .any)["googleRoute"].firstMatch, 3); shot("stop-finger-go"); try await Task.sleep(for: .seconds(2)); shot("stop-finger-start")
        let from = app.coordinate(withNormalizedOffset: .init(dx: 0.62, dy: 0.6)), before = car.frame
        // Slowly and with a rest at the end, so nothing glides on.
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(.init(dx: -90, dy: 40)), withVelocity: .slow, thenHoldForDuration: 0.4)
        let after = car.frame; shot("stop-finger-dragged"); XCTAssertEqual(after.midX - before.midX, -90, accuracy: 14); XCTAssertEqual(after.midY - before.midY, 40, accuracy: 14)
        try await Task.sleep(for: .seconds(2)); XCTAssertEqual(car.frame.midX, after.midX, accuracy: 3, "nothing moves afterwards, when Google's page has caught up"); see(app.buttons["Centre the map on me"])
        for n in 0..<3 { app.buttons["Zoom out"].tap(); try await Task.sleep(for: .milliseconds(500)); shot("stop-finger-out-\(n)") }; try await Task.sleep(for: .seconds(2)); shot("stop-finger-far")
        app.pinch(withScale: 3, velocity: 4); try await Task.sleep(for: .seconds(2)); shot("stop-finger-pinched")
        for _ in 0..<4 { app.swipeLeft(velocity: .fast) }; shot("stop-finger-flicked"); try await Task.sleep(for: .seconds(4)); shot("stop-finger-flicked-later")
        app.buttons["Centre the map on me"].tap(); try await Task.sleep(for: .seconds(4)); shot("stop-finger-back"); let f = car.frame; XCTAssertTrue(app.frame.contains(f) && f.minX > 340, "\(f)")
    }

    /// The colours must be seen, not only loaded: on the map, over the blue route, and after coming back from Google's map.
    func testTrafficIsReallyDrawn() async throws {
        func colours(_ what: String) {
            let shot = XCUIScreen.main.screenshot().image.cgImage!, w = 200, h = 200
            var px = [UInt8](repeating: 0, count: w * h * 4)
            let c = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.interpolationQuality = .none; c.draw(shot, in: CGRect(x: 0, y: 0, width: w, height: h))
            var red = 0, green = 0
            for i in stride(from: 0, to: px.count, by: 4) { let (r, g, b) = (Int(px[i]), Int(px[i + 1]), Int(px[i + 2])); if r > 190, g < 110, b < 100 { red += 1 }; if g > 170, r < 90, b < 160 { green += 1 } }
            XCTAssertGreaterThan(red, 60, "red roads: \(what)"); XCTAssertGreaterThan(green, 60, "green roads: \(what)")
        }
        launch(); allApps(); hit("Settings").tap(); let row = app.buttons["Traffic colours on Apple's map"]; for _ in 0..<5 where !(row.exists && row.isHittable) { app.swipeUp() }; row.tap()
        let key = app.textFields["TomTom key"]; see(key); key.tap(); key.typeText("good-key-0123456789\n"); app.buttons["Save TomTom key"].tap(); see(app.buttons["Done"]); app.buttons["Done"].tap()
        hit("Maps").tap(); try await until(15, "loaded") { self.app.buttons["Show Apple Maps"].value as? String == "Colours on the map" }; try await Task.sleep(for: .seconds(4)); shot("stop-drawn-maps"); colours("in Maps")
        hit("Show Google Maps with traffic").tap(); try await Task.sleep(for: .seconds(4)); hit("Show Apple Maps").tap(); try await Task.sleep(for: .seconds(6)); shot("stop-drawn-again"); colours("back from Google")
        app.buttons["Dashboard"].tap(); try await Task.sleep(for: .seconds(4)); shot("stop-drawn-dash"); colours("on the dashboard"); app.buttons["Open Maps"].tap()
        search("Bakso Jalil"); see(app.buttons["place"].firstMatch); app.buttons["place"].firstMatch.tap(); see(app.buttons["Go"], 40); app.buttons["Go"].tap(); see(app.descendants(matching: .any)["turn"].firstMatch); try await Task.sleep(for: .seconds(8)); shot("stop-drawn-driving"); colours("while driving"); carVisible()
    }

    /// The blue line itself turns yellow, red and dark red where its road is slow. With "bands" in the key the roads of the fake server flow
    /// differently every 290 m, in both directions, so a route always meets several colours.
    func testRouteLineTakesTheColourOfTheTraffic() async throws {
        func onScreen() -> (blue: Int, slow: Int) {
            let shot = XCUIScreen.main.screenshot().image.cgImage!, w = shot.width / 3, h = shot.height / 3
            var px = [UInt8](repeating: 0, count: w * h * 4)
            let c = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.interpolationQuality = .none; c.draw(shot, in: CGRect(x: 0, y: 0, width: w, height: h))
            // Only slow colours next to the dark blue edge of the route, not the thin lines of other roads.
            func at(_ x: Int, _ y: Int) -> (Int, Int, Int) { let i = (y * w + x) * 4; return (Int(px[i]), Int(px[i + 1]), Int(px[i + 2])) }
            func edge(_ p: (Int, Int, Int)) -> Bool { p.0 < 50 && p.1 < 110 && p.2 > 110 && p.2 < 200 }
            var blue = 0, slow = 0
            for y in 10..<h - 10 { for x in 10..<w - 10 {
                let p = at(x, y), isBlue = p.0 < 80 && p.1 > 110 && p.1 < 165 && p.2 > 230, isSlow = (p.0 > 220 && p.1 > 170 && p.2 < 90) || (p.0 > 210 && p.1 < 100 && p.2 < 90) || (p.0 > 130 && p.0 < 180 && p.1 < 45 && p.2 < 45)
                guard isBlue || isSlow, [(6, 0), (-6, 0), (0, 6), (0, -6), (4, 4), (-4, -4), (4, -4), (-4, 4)].contains(where: { edge(at(x + $0.0, y + $0.1)) }) else { continue }
                if isBlue { blue += 1 } else { slow += 1 }
            } }
            return (blue, slow)
        }
        launch()
        search("Bakso Jalil"); see(app.buttons["place"].firstMatch); app.buttons["place"].firstMatch.tap(); see(app.buttons["Go"], 40); try await Task.sleep(for: .seconds(3)); shot("stop-route-blue")
        let before = onScreen(); XCTAssertGreaterThan(before.blue, 60, "\(before)"); XCTAssertLessThan(before.slow, before.blue / 20 + 12, "no key, no colours: \(before)"); app.buttons["Close"].firstMatch.tap()
        allApps(); hit("Settings").tap(); let row = app.buttons["Traffic colours on Apple's map"]; for _ in 0..<5 where !(row.exists && row.isHittable) { app.swipeUp() }; row.tap()
        let key = app.textFields["TomTom key"]; see(key); key.tap(); key.typeText("good-bands-0123456789\n"); app.buttons["Save TomTom key"].tap(); see(app.buttons["Done"]); app.buttons["Done"].tap(); hit("Dashboard").tap(); try await Task.sleep(for: .seconds(1))
        search("Bakso Jalil"); see(app.buttons["place"].firstMatch); app.buttons["place"].firstMatch.tap(); see(app.buttons["Go"], 40)
        try await Task.sleep(for: .seconds(8)); shot("stop-route-colours-preview"); let choosing = onScreen(); XCTAssertGreaterThan(choosing.slow, before.slow + 100, "\(choosing)")
        app.buttons["Go"].tap(); see(app.descendants(matching: .any)["turn"].firstMatch); try await Task.sleep(for: .seconds(6)); shot("stop-route-colours-dash"); carVisible()
        openMaps(); try await Task.sleep(for: .seconds(3)); for _ in 0..<3 { app.buttons["Zoom out"].tap(); try await Task.sleep(for: .milliseconds(700)) }; try await Task.sleep(for: .seconds(6)); shot("stop-route-colours-maps"); let driving = onScreen(); XCTAssertGreaterThan(driving.slow, before.slow + 100, "\(driving)")
        // The same on Google's map: the line itself has the colour, no thin traffic line in its middle.
        hit("Show Google Maps with traffic").tap(); see(app.descendants(matching: .any)["googleRoute"].firstMatch, 25); try await Task.sleep(for: .seconds(14)); shot("stop-route-colours-google"); let google = onScreen(); XCTAssertGreaterThan(google.slow, before.slow + 100, "\(google)")
        app.buttons["Dashboard"].tap(); try await Task.sleep(for: .seconds(3)); shot("stop-route-colours-google-dash"); let small = onScreen(); XCTAssertGreaterThan(small.slow, before.slow + 60, "\(small)")
    }

    /// Upright on the dashboard, where Google's cards used to lie over the car.
    func testGoogleMapUprightShowsOnlyTheMap() async throws {
        launch(landscape: false); hit("Show Google Maps with traffic").tap()
        let car = app.descendants(matching: .any)["googleCar"].firstMatch
        func clean(_ what: String) { XCTAssertTrue(car.exists, what); for word in ["Heavy", "traffic in this area", "Sign in", "Restaurants", "Switch now", "Ask Maps", "Search Google Maps"] { XCTAssertFalse(app.webViews.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", word)).firstMatch.exists, "\(word): \(what)") } }
        /// Looks at the free part of the map again and again: it must never be black, not even for a moment.
        func neverBlack(_ seconds: Double, _ what: String) async throws {
            let end = Date.now.addingTimeInterval(seconds)
            while Date.now < end {
                let image = XCUIScreen.main.screenshot().image.cgImage!, part = image.cropping(to: CGRect(x: image.width / 4, y: image.height * 38 / 100, width: image.width / 3, height: image.height / 5))!
                var px = [UInt8](repeating: 0, count: 400); let c = CGContext(data: &px, width: 10, height: 10, bitsPerComponent: 8, bytesPerRow: 40, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                c.draw(part, in: CGRect(x: 0, y: 0, width: 10, height: 10))
                let dark = stride(from: 0, to: 400, by: 4).filter { (i: Int) -> Bool in let sum: Int = Int(px[i]) + Int(px[i + 1]) + Int(px[i + 2]); return sum < 150 }.count
                if dark > 50 { shot("stop-upright-black"); return XCTFail("black map: \(what)") }
                try await Task.sleep(for: .milliseconds(250))
            }
        }
        see(car, 25); try await Task.sleep(for: .seconds(10)); shot("stop-upright-dash"); clean("dashboard")
        app.buttons["Open Maps"].tap(); try await neverBlack(6, "opening Maps"); shot("stop-upright-maps"); clean("Maps")
        hit("Zoom in").tap(); try await neverBlack(12, "zooming in"); shot("stop-upright-closer"); clean("closer")
        app.buttons["Dashboard"].tap(); XCUIDevice.shared.orientation = .landscapeRight; try await Task.sleep(for: .seconds(6)); shot("stop-upright-turned"); clean("turned")
        launch(reset: false, extra: []); see(car, 25); try await Task.sleep(for: .seconds(9)); shot("stop-upright-again"); clean("opened again")
    }

    func testMapsMusicAndPhoneCanLeaveTheSidebar() async throws {
        launch(extra: ["-allapps"]); allApps(); hit("Edit sidebar").tap(); see(app.buttons["Done"])
        for name in ["Maps", "Music", "Phone"] { hit(name).tap() }
        shot("car-sidebar-choose"); app.buttons["Done"].tap(); see(app.buttons["Phone"]); try await Task.sleep(for: .seconds(1)); shot("car-sidebar-empty")
        hit("Phone").tap(); see(app.buttons["Keypad"]); app.buttons["Dashboard"].tap(); see(app.buttons["Open Maps"])
        launch(reset: false, extra: ["-allapps"]); see(app.buttons["Open Maps"]); XCTAssertFalse(app.buttons["Music"].isHittable, "still gone after a restart")
        XCUIDevice.shared.orientation = .portrait; try await Task.sleep(for: .seconds(2)); shot("car-sidebar-empty-upright"); hit("All apps").tap(); try await Task.sleep(for: .seconds(1)); app.swipeLeft(); hit("Edit sidebar").tap(); see(app.buttons["Done"]); hit("Maps").tap(); app.buttons["Done"].tap(); app.buttons["Dashboard"].tap(); hit("Maps").tap(); mapFillsScreen()
    }

    func testRoadCamerasHideWhileMoving() async throws {
        launch(); allApps(); hit("Road cameras").tap(); see(app.webViews.staticTexts["SITS CCTV"].firstMatch, 45); try await Task.sleep(for: .seconds(4)); shot("stop-cameras")
        for n in 0..<6 { XCUIDevice.shared.location = XCUILocation(location: fix(.init(latitude: start.latitude + Double(n) * 0.0002, longitude: start.longitude), course: 0, speed: 12)); try await Task.sleep(for: .milliseconds(700)) }
        see(text("hidden while you drive"), 5); XCTAssertFalse(app.webViews.firstMatch.exists); shot("stop-cameras-moving")
        for _ in 0..<4 { XCUIDevice.shared.location = XCUILocation(location: fix(start, course: 0, speed: 0)); try await Task.sleep(for: .milliseconds(700)) }
        see(app.webViews.staticTexts["SITS CCTV"].firstMatch, 45); app.buttons["Toll roads"].tap(); try await Task.sleep(for: .seconds(8)); shot("stop-cameras-tolls"); hit("Close").tap()
    }

    func testHereColoursWithAKey() async throws {
        launch(); allApps(); hit("Settings").tap(); see(app.buttons["Done"])
        let row = app.buttons["Traffic colours on Apple's map"], save = app.buttons["Save HERE key"], key = app.textFields["HERE key"]
        func reveal(_ e: XCUIElement) { for _ in 0..<5 where !(e.exists && e.isHittable) { app.swipeUp() }; see(e) }
        reveal(row); row.tap(); reveal(key); key.tap(); key.typeText("wrong-key-0123456789\n"); reveal(save); save.tap(); see(app.buttons["Done"]); app.buttons["Done"].tap()
        hit("Maps").tap(); try await Task.sleep(for: .seconds(4))
        allApps(); hit("Settings").tap(); reveal(row); row.tap(); reveal(text("HERE did not accept")); reveal(key)
        key.tap(); key.typeText("good-key-0123456789\n"); reveal(save); save.tap(); see(app.buttons["Done"]); app.buttons["Done"].tap()
        hit("Maps").tap(); try await until(12, "HERE's colours") { self.app.buttons["Show Apple Maps"].value as? String == "Colours on the map" }; shot("stop-here-on")
        XCTAssertTrue(text("HERE").exists, "HERE's name on the map")
        allApps(); hit("Settings").tap(); reveal(row); row.tap(); see(text("5 of 6 roads have live data")); shot("stop-here-page")
    }

    /// A key Google refuses must never leave an empty map.
    func testRefusedGoogleKeyFallsBackToTheWebsite() async throws {
        launch(); allApps(); hit("Settings").tap(); see(app.buttons["Done"])
        let row = app.buttons["Google navigation"], key = app.textFields["Google key"], save = app.buttons["Save"]
        func reveal(_ e: XCUIElement) { for _ in 0..<5 where !(e.exists && e.isHittable) { app.swipeUp() }; see(e) }
        reveal(row); row.tap(); shot("stop-google-page"); reveal(key); key.tap(); key.typeText("hello\n"); XCTAssertFalse(save.isEnabled)
        key.tap(); key.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 5) + "AIza" + String(repeating: "x", count: 35) + "\n"); reveal(save); save.tap()
        see(app.buttons["Done"]); app.buttons["Done"].tap(); hit("Maps").tap(); try await Task.sleep(for: .seconds(5)); shot("stop-google-refused")
        try await until(30, "the website takes over") { self.app.webViews.firstMatch.exists }
        try await Task.sleep(for: .seconds(6)); shot("stop-google-fallback")
        search("Bakso Jalil"); see(app.buttons["place"].firstMatch); app.buttons["place"].firstMatch.tap(); see(app.buttons["Go"], 25); app.buttons["Go"].tap()
        see(app.descendants(matching: .any)["turn"].firstMatch); shot("stop-google-fallback-driving")
    }

    func testBatteryUnderTheClockInLandscapeOnly() async throws {
        launch()
        let battery = app.descendants(matching: .any)["battery"].firstMatch
        see(battery); XCTAssertTrue(battery.label.contains("Battery"), battery.label)
        // The widest it can get still stays inside the dock.
        launch(extra: ["-fakebattery", "100"]); see(battery); XCTAssertEqual(battery.label, "Battery 100 percent, charging")
        try await Task.sleep(for: .seconds(2)); shot("battery-full")
        // The other faces of the battery, as on the Mac.
        for (percent, power, words) in [("4", "unplugged", ""), ("45", "saver", ", low power"), ("64", "charging", ", charging"), ("100", "full", ", full")] {
            launch(extra: ["-fakebattery", percent, "-fakepower", power]); see(battery)
            XCTAssertEqual(battery.label, "Battery \(percent) percent\(words)"); try await Task.sleep(for: .seconds(2)); shot("battery-\(power)")
        }
        let dock = app.buttons["Phone"].firstMatch.frame
        XCTAssertLessThanOrEqual(battery.frame.width, 66, "\(battery.frame)"); XCTAssertEqual(battery.frame.midX, dock.midX, accuracy: 3)
        XCUIDevice.shared.orientation = .portrait
        try await until(6, "the battery is in the status bar instead") { !battery.exists }
    }
}

final class MapTests: Flow {
    func testZoomDragAndKeptPlaces() async throws {
        launch(); try await Task.sleep(for: .seconds(3))
        // Dragging the map on the dashboard moves the map and stays on the dashboard.
        let map = app.maps.firstMatch, centre = app.buttons["Centre the map on me"]
        XCTAssertFalse(centre.exists)
        map.coordinate(withNormalizedOffset: .init(dx: 0.7, dy: 0.6)).press(forDuration: 0.05, thenDragTo: map.coordinate(withNormalizedOffset: .init(dx: 0.3, dy: 0.5)))
        see(centre); XCTAssertTrue(app.buttons["Open Maps"].exists, "still the dashboard"); shot("map-dragged")
        centre.tap(); try await until(6, "back on the car") { !centre.exists }
        map.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.75)).tap(); try await until(6, "a tap opens Maps") { !self.app.buttons["Open Maps"].exists }; mapFillsScreen()
        shot("map-before-zoom"); for _ in 0..<3 { app.buttons["Zoom in"].tap(); try await Task.sleep(for: .milliseconds(600)) }; shot("map-zoomed-in")
        for _ in 0..<7 { app.buttons["Zoom out"].tap(); try await Task.sleep(for: .milliseconds(600)) }; shot("map-zoomed-out"); see(centre); centre.tap()
        try await until(6, "centred") { !centre.exists }; try await Task.sleep(for: .seconds(1)); map.pinch(withScale: 3, velocity: 3); try await Task.sleep(for: .seconds(1)); shot("map-pinched"); XCTAssertFalse(centre.exists, "a pinch zooms and keeps following")
        search("Bakso Jalil"); see(app.buttons["place"].firstMatch)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Add Bakso Jalil'")).firstMatch.tap(); see(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Remove Bakso Jalil'")).firstMatch); shot("map-star")
        app.buttons["Close search"].tap()
        search("Pakuwon Mall"); see(app.buttons["place"].firstMatch); app.buttons["place"].firstMatch.tap(); see(app.buttons["Go"], 25); app.buttons["Go"].tap()
        see(app.descendants(matching: .any)["turn"].firstMatch); try await Task.sleep(for: .seconds(2)); app.buttons["Zoom out"].tap(); app.buttons["Zoom out"].tap(); try await Task.sleep(for: .seconds(2)); XCTAssertFalse(centre.exists, "still follows the car"); carVisible(); shot("map-drive-zoomed")
        options(); app.buttons["End trip"].tap(); see(app.staticTexts["Favourites"]); see(app.staticTexts["Recents"]); try await Task.sleep(for: .seconds(1)); shot("map-kept")
        launch(reset: false); app.buttons["Search Maps"].tap(); see(app.staticTexts["Favourites"]); shot("map-kept-search")
        app.buttons["place"].firstMatch.tap(); see(app.buttons["Go"], 25); app.buttons["Save this place"].tap(); see(app.buttons["Remove from Favourites"])
    }
}

final class PlaceTests: Flow {
    /// Live: finds a place on Google's page and drives there on our own map.
    func testAPlaceFromGoogleMaps() async throws {
        launch(); search("Bakso Jalil Taman Apsari")
        let google = app.buttons["Search Google Maps"].firstMatch
        try await until(15, "the Google row") { google.exists }; app.swipeUp(); google.tap()
        let use = app.buttons["Use this place"]; see(use)
        do { let end = Date.now.addingTimeInterval(40); while !use.isEnabled, Date.now < end { try await Task.sleep(for: .milliseconds(400)) } }; if !use.isEnabled { shot("place-google-stuck") }; XCTAssertTrue(use.isEnabled, "Google opened the place"); try await Task.sleep(for: .seconds(2)); shot("place-google"); use.tap()
        see(app.buttons["Go"], 25); XCTAssertTrue(app.staticTexts["Bakso Jalil"].exists); try await Task.sleep(for: .seconds(2)); shot("place-google-route")
    }

    func testHomeIsSavedOnceAndUsedAfterRestart() async throws {
        launch(landscape: false)
        airy(); shot("place-portrait-dash"); app.buttons["Open Maps"].tap(); mapFillsScreen(); try await Task.sleep(for: .seconds(2)); shot("place-portrait-idle")
        app.buttons["Set Home"].tap()
        let field = app.textFields.firstMatch
        see(field); field.tap(); field.typeText("Pakuwon Mall")
        let place = app.buttons["place"].firstMatch
        see(place); place.tap()
        see(app.buttons["Go to Home"])
        launch(landscape: false, reset: false)
        app.buttons["Go to Home"].tap()
        see(app.buttons["Go"], 25); shot("place-portrait-preview")
        app.buttons["Go"].tap()
        see(app.descendants(matching: .any)["turn"].firstMatch); try await Task.sleep(for: .seconds(2)); carVisible(); shot("place-portrait-driving")
        XCUIDevice.shared.orientation = .landscapeLeft
        openMaps(); try await Task.sleep(for: .seconds(3)); carVisible(); mapFillsScreen(); shot("place-rotated-driving")
        XCTAssertTrue(app.descendants(matching: .any)["turn"].firstMatch.exists)
    }

    func testOddSearches() async throws {
        launch()
        search("zzxqkjhgfdwq")
        try await until(15, "an answer for nonsense") { text("No place found").exists || app.buttons["place"].firstMatch.exists }
        shot("place-nonsense")
        let field = app.textFields.firstMatch
        field.typeText(String(repeating: "🚗 & <b>?#", count: 12))
        try await until(15, "an answer for symbols") { text("No place found").exists || app.buttons["place"].firstMatch.exists || text("Search did not work").exists }
        shot("place-symbols")
        app.buttons["Close search"].tap()
        see(app.buttons["Search Maps"])
        // Across the sea: no road there.
        search("Sydney Opera House")
        see(app.buttons["place"].firstMatch); app.buttons["place"].firstMatch.tap()
        see(app.buttons["Try again"], 25); shot("place-no-road")
        app.buttons["Close"].tap()
        see(app.buttons["Search Maps"])
    }

    func testCancelAndDoubleTaps() async throws {
        launch()
        search("Tunjungan Plaza")
        let place = app.buttons["place"].firstMatch
        see(place); place.doubleTap()
        see(app.buttons["Go"], 25); app.buttons["Go"].doubleTap()
        options(); app.buttons["End trip"].doubleTap()
        try await Task.sleep(for: .seconds(1)); shot("place-after-double-end")
        if app.buttons["Close search"].exists { app.buttons["Close search"].tap() }
        for _ in 0..<3 { for p in ["Music", "Phone", "Dashboard", "All apps", "Dashboard", "Maps"] { app.buttons[p].tap() } }
        see(app.buttons["Search Maps"])
    }
}

final class CarTests: Flow {
    func testDockSideCallsAndApps() async throws {
        launch()
        let dock = app.buttons["All apps"]
        XCTAssertGreaterThan(dock.frame.midX, app.frame.midX, "Right-hand drive puts the dock on the right")
        app.buttons["Phone"].tap(); see(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Add a person'")).firstMatch); shot("car-calls")
        allApps(); see(app.buttons["Settings"]); shot("car-apps")
        app.buttons["Settings"].tap()
        see(app.buttons["Done"]); shot("car-settings")
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Driver sits'")).firstMatch.tap()
        see(app.buttons["Left"].firstMatch); app.buttons["Left"].firstMatch.tap()
        app.buttons["Done"].tap()
        try await until(12, "the dock on the left") { hit("Dashboard").frame.midX < app.frame.midX }
        app.buttons["Maps"].tap(); mapFillsScreen(); XCTAssertGreaterThan(hit("Search Maps").frame.minX, hit("Dashboard").frame.maxX, "panel beside the dock"); try await Task.sleep(for: .seconds(2)); shot("car-dock-left")
    }

    func swipe(_ dx: CGFloat) {
        // On the cards: the map on the dashboard takes swipes itself.
        let from = app.coordinate(withNormalizedOffset: .init(dx: dx > 0 ? 0.08 : 0.32, dy: 0.3))
        from.press(forDuration: 0.02, thenDragTo: from.withOffset(.init(dx: dx, dy: 4)))
    }

    func testSwipeToTheAppsAndFillTheSidebar() async throws {
        launch(extra: ["-allapps"])
        see(app.descendants(matching: .any)["speed"].firstMatch)
        for dx in [260.0, -260.0] { swipe(dx); see(app.buttons["Apple Music"]); app.buttons["Dashboard"].tap(); see(app.buttons["Open Maps"]) }
        swipe(-260); see(app.buttons["Save parking"]); try await Task.sleep(for: .seconds(1)); shot("car-apps-1")
        swipe(-260); see(app.buttons["Podcasts"]); try await Task.sleep(for: .seconds(1)); shot("car-apps-2")
        swipe(260); see(app.buttons["Edit sidebar"]); hit("Edit sidebar").tap()
        see(app.buttons["Done"])
        for name in ["Spotify", "Save parking", "Road news"] { let row = app.collectionViews.buttons[name]; for _ in 0..<8 where !(row.exists && row.isHittable) { let list = app.collectionViews.firstMatch.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.7)); list.press(forDuration: 0.05, thenDragTo: list.withOffset(.init(dx: 0, dy: -120)), withVelocity: .slow, thenHoldForDuration: 0.2) }; row.tap() }
        shot("car-sidebar-edit"); app.buttons["Done"].tap()
        swipe(260); see(app.buttons["Open Maps"]); try await Task.sleep(for: .seconds(1)); shot("car-sidebar")
        hit("Phone").swipeUp(); hit("Save parking").tap(); shot("car-sidebar-scrolled")
        app.buttons["All apps"].tap(); see(app.buttons["Find my car"])
        XCUIDevice.shared.orientation = .portrait; app.buttons["Dashboard"].tap(); try await Task.sleep(for: .seconds(2)); shot("car-sidebar-portrait")
        app.buttons["All apps"].tap(); try await Task.sleep(for: .seconds(1)); shot("car-apps-portrait")
        launch(reset: false, extra: ["-allapps"]); see(app.buttons["Spotify"])
        app.buttons["Open Maps"].tap(); mapFillsScreen()
    }

    /// Siri's "Drive home", the warning above a speed, and the page about the car.
    func testDriveHomeAtOnceAndSpeedWarning() async throws {
        launch(extra: ["-drivehome"])
        let field = app.textFields["Set Home"]; see(field); field.tap(); field.typeText("Pakuwon Mall"); see(app.buttons["place"].firstMatch); app.buttons["place"].firstMatch.tap(); see(app.buttons["Go to Home"])
        allApps(); app.buttons["Settings"].tap(); see(app.buttons["Bluetooth, parking and Siri"]); app.buttons["Bluetooth, parking and Siri"].tap(); see(app.buttons["Open Shortcuts"]); shot("car-automation")
        app.navigationBars.buttons.firstMatch.tap(); app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Warn me above'")).firstMatch.tap(); see(app.buttons["40 km/h"]); app.buttons["40 km/h"].tap(); app.buttons["Done"].tap()
        launch(reset: false, extra: ["-drivehome"])
        see(app.descendants(matching: .any)["turn"].firstMatch, 30)
        for i in 0..<4 { XCUIDevice.shared.location = XCUILocation(location: fix(.init(latitude: start.latitude + Double(i) * 1e-4, longitude: start.longitude), course: 0, speed: 14)); try await Task.sleep(for: .milliseconds(700)) }
        try await until(8, "the badge warns at 50") { self.app.descendants(matching: .any)["speed"].firstMatch.label == "Speed 50, too fast" }; shot("car-too-fast")
    }

    func testKeypadHandsFreeAndCallStrip() async throws {
        launch()
        app.buttons["Phone"].tap()
        app.buttons["Keypad"].tap()
        XCTAssertFalse(app.buttons["Call"].isEnabled, "Nothing typed yet")
        for d in ["1", "1", "9"] { app.buttons[d].tap() }
        app.buttons["Delete"].tap(); app.buttons["2"].tap()
        see(app.staticTexts["112"]); XCTAssertTrue(app.buttons["Call"].isEnabled); shot("car-keypad")
        app.buttons["Close"].tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Hands-free'")).firstMatch.tap()
        see(text("Announce Calls")); shot("car-handsfree"); app.buttons["Close"].tap()
        app.terminate()
        app.launchArguments = ["-reset", "-oncall"]; app.launch()
        see(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'On a call'")).firstMatch); shot("car-on-a-call")
    }

    func testNearbyFuelAndParkedCar() async throws {
        launch()
        app.buttons["Search Maps"].tap()
        hit("Fuel").tap()
        see(app.buttons["place"].firstMatch, 20); shot("car-fuel")
        app.buttons["Close search"].tap()
        allApps(); app.buttons["Save parking"].tap()
        see(app.buttons["Find my car"]); shot("car-parked")
        // Next to it, then from some streets away: on foot, on Shotgun's own map.
        hit("Find my car").tap(); see(text("Your car is here"), 15); app.buttons["Done"].tap()
        XCUIDevice.shared.location = XCUILocation(location: fix(.init(latitude: -7.2790, longitude: 112.6375))); try await Task.sleep(for: .seconds(2))
        allApps(); hit("Find my car").tap(); see(app.buttons["Go"], 25); XCTAssertEqual(app.state, .runningForeground); XCTAssertTrue(app.staticTexts["My car"].exists); try await until(4, "on the dashboard") { self.app.buttons["Open Maps"].isHittable }; try await Task.sleep(for: .seconds(2)); shot("car-find")
        app.buttons["Go"].tap(); see(app.descendants(matching: .any)["turn"].firstMatch); try await Task.sleep(for: .seconds(2)); shot("car-find-walking"); carVisible()
        XCUIDevice.shared.location = XCUILocation(location: fix(start, speed: 0)); see(text("Your car is here"), 20)
    }

    /// The car's Bluetooth goes away while another app is in front. Nobody told Shotgun before which car it is.
    func testParkingIsSavedWhenTheCarDisconnects() async throws {
        launch(extra: ["-fakecar", "22"]); let left = Date.now.addingTimeInterval(22)
        for n in 0..<8 { XCUIDevice.shared.location = XCUILocation(location: fix(.init(latitude: start.latitude + Double(n) * 0.0001, longitude: start.longitude), course: 0, speed: 12)); try await Task.sleep(for: .milliseconds(600)) }
        XCUIDevice.shared.press(.home); try await Task.sleep(for: .seconds(2)); XCTAssertNotEqual(app.state, .runningForeground)
        // The place where it stops, seen only from the background.
        let spot = CLLocationCoordinate2D(latitude: -7.2800, longitude: 112.6400)
        while Date.now < left.addingTimeInterval(4) { XCUIDevice.shared.location = XCUILocation(location: fix(spot, speed: 0)); try await Task.sleep(for: .seconds(1)) }
        // Walking away: that is not where the car is.
        for n in 1...4 { XCUIDevice.shared.location = XCUILocation(location: fix(.init(latitude: spot.latitude + Double(n) * 0.001, longitude: spot.longitude), course: 0, speed: 1)); try await Task.sleep(for: .seconds(1)) }
        app.activate(); allApps(); shot("car-auto-parked"); see(hit("Find my car")); XCUIDevice.shared.location = XCUILocation(location: fix(spot, speed: 0)); try await Task.sleep(for: .seconds(2)); hit("Find my car").tap(); see(text("Your car is here"), 20)
    }

    func testAddAndRemoveACaller() async throws {
        launch(landscape: false)
        app.buttons["Phone"].tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Add a person'")).firstMatch.tap()
        let kate = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Kate Bell'")).firstMatch
        see(kate, 15); kate.tap()
        let number = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '555'")).firstMatch
        see(number); number.tap()
        see(app.buttons["Call Kate Bell"]); shot("car-caller")
        app.buttons["Remove people"].tap()
        app.buttons["Remove Kate Bell"].tap()
        XCTAssertFalse(app.buttons["Call Kate Bell"].waitForExistence(timeout: 2))
    }

    func testGoogleMapsGetsTheDestination() async throws {
        launch()
        search("Universitas Ciputra")
        see(app.buttons["place"].firstMatch); app.buttons["place"].firstMatch.tap()
        see(app.buttons["Save this place"], 25); app.buttons["Save this place"].tap(); see(app.buttons["Open the Google Maps app"]); app.buttons["Open the Google Maps app"].tap()
        // No Google Maps app in the simulator, so Google's website opens instead.
        XCTAssertTrue(XCUIApplication(bundleIdentifier: "com.apple.mobilesafari").wait(for: .runningForeground, timeout: 15))
        try await Task.sleep(for: .seconds(6)); shot("car-google-maps")
        app.activate()
        see(app.buttons["Go"])
    }

    func testLocationTurnedOff() async throws {
        app.resetAuthorizationStatus(for: .location)
        XCUIDevice.shared.orientation = .landscapeRight
        app.launchArguments = ["-reset"]; app.launchEnvironment["SPOTIFY_BASE"] = base
        app.launch()
        let no = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons.matching(NSPredicate(format: "label BEGINSWITH 'Don'")).firstMatch
        see(no); no.tap()
        see(app.buttons["Turn on location"]); shot("car-no-location")
        search("Pakuwon Mall")
        see(app.buttons["place"].firstMatch); app.buttons["place"].firstMatch.tap()
        see(text("Location is off"), 15); shot("car-no-location-route")
        app.resetAuthorizationStatus(for: .location)
    }
}

/// Nothing may burn into the screen. In "-quickrest" a second counts as a minute.
final class RestTests: Flow {
    func testTheScreenRestsAndWakes() async throws {
        launch(extra: ["-quickrest", "-fakecell", "3+"]); let network = app.descendants(matching: .any)["network"].firstMatch
        see(network); XCTAssertEqual(network.label, "5G, connection medium, second SIM ready")
        var places = Set<String>(); for _ in 0..<8 { let f = app.buttons["Search Maps"].frame; places.insert("\(f.minX) \(f.minY)"); try await Task.sleep(for: .milliseconds(700)) }
        XCTAssertGreaterThan(places.count, 2, "the cards move a little: \(places)")
        /// How bright the brightest spot of the strip's last button is, 0 to 255. It is nearly white.
        func glow() -> Int {
            let image = XCUIScreen.main.screenshot().image, all = app.frame
            let upright = UIGraphicsImageRenderer(size: all.size).image { _ in image.draw(in: CGRect(origin: .zero, size: all.size)) }.cgImage!, k = CGFloat(upright.width) / all.width
            let f = app.buttons["Dashboard"].frame, part = upright.cropping(to: CGRect(x: f.minX * k, y: f.minY * k, width: f.width * k, height: f.height * k))!
            var px = [UInt8](repeating: 0, count: 40 * 40 * 4); let c = CGContext(data: &px, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 160, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.draw(part, in: CGRect(x: 0, y: 0, width: 40, height: 40))
            return stride(from: 0, to: px.count, by: 4).map { min(Int(px[$0]), Int(px[$0 + 1]), Int(px[$0 + 2])) }.max()!
        }
        app.buttons["Phone"].tap(); see(app.buttons["Keypad"]); try await Task.sleep(for: .milliseconds(500)); let bright = glow(); XCTAssertGreaterThan(bright, 150)
        try await until(12, "the strip gets darker") { glow() < bright * 3 / 4 }; try await Task.sleep(for: .seconds(10)); let dark = glow(); shot("car-rest-all"); XCTAssertLessThan(dark, bright / 2, "then everything")
        // One touch wakes it, and it is a normal touch: the button does its work.
        app.buttons["Keypad"].tap(); see(app.buttons["Call"]); app.buttons["Close"].tap(); try await Task.sleep(for: .milliseconds(700)); shot("car-rest-awake"); XCTAssertGreaterThan(glow(), bright - 25)
        launch(extra: ["-fakecell", "2"]); see(network); XCTAssertEqual(network.label, "5G, connection medium"); shot("car-bars-one-sim")
    }
}

/// The big pages shrink into their cards. Tapping fast through it must leave nothing behind.
final class LeavingTests: Flow {
    func testBackToTheDashboard() async throws {
        launch(); try await Task.sleep(for: .seconds(3))
        for page in ["Maps", "Music", "Phone"] {
            app.buttons[page].tap(); try await Task.sleep(for: .seconds(1.5)); app.buttons["Dashboard"].tap()
            try await until(3, "the dashboard can be used after \(page)") { hit("Search Maps").isHittable && app.buttons["Open Maps"].isHittable }
            try await Task.sleep(for: .seconds(1.5))
        }
        shot("drive-left-all")
        for _ in 0..<4 { for page in ["Maps", "Dashboard", "Music", "Dashboard"] { app.buttons[page].tap() } }
        app.buttons["Maps"].tap(); mapFillsScreen(); app.buttons["Dashboard"].tap(); XCUIDevice.shared.orientation = .portrait
        try await Task.sleep(for: .seconds(2)); shot("drive-left-portrait"); app.buttons["Maps"].tap(); try await Task.sleep(for: .seconds(1)); app.buttons["Dashboard"].tap(); try await Task.sleep(for: .seconds(1.5)); shot("drive-left-portrait-again")
        XCTAssertTrue(hit("Search Maps").isHittable)
    }
}

final class MusicTests: Flow {
    override func setUp() async throws { try await super.setUp(); try await fake("reset") }

    func calls() async throws -> [String] {
        let all = try JSONSerialization.jsonObject(with: try await fake("log")) as? [[Any]] ?? []
        return all.compactMap { $0[1] as? String }
    }

    func testLogInAndControlTheMusic() async throws {
        launch()
        app.buttons["Music"].tap(); shot("music-connect")
        XCTAssertFalse(app.buttons["Log in"].isEnabled, "No Client ID yet")
        try await logIn()
        try await Task.sleep(for: .seconds(1)); shot("music-playing")
        hit("Pause").tap()
        XCTAssertTrue(hit("Play").isHittable)
        try await until(12, "pause reached Spotify") { try await calls().contains("/me/player/pause") }
        hit("Play").tap(); XCTAssertTrue(hit("Pause").isHittable)
        hit("Next song").tap()
        see(text("A Very Long Song Title")); shot("music-long-title")
        app.buttons["Shuffle"].tap()
        try await until(12, "shuffle on") { app.buttons["Shuffle"].value as? String == "On" }
        app.buttons["Library"].tap(); see(app.buttons["Play Macet"]); try await Task.sleep(for: .seconds(1)); shot("music-playlists")
        app.buttons["Play Macet"].tap(); see(app.buttons["Shuffle"])
        try await until(12, "playlist reached Spotify") { try await calls().filter { $0 == "/me/player/play" }.count >= 2 }
        app.buttons["Dashboard"].tap(); try await Task.sleep(for: .seconds(1)); shot("music-card-on-dash")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Open music'")).firstMatch.tap(); see(app.buttons["Shuffle"]); app.buttons["Dashboard"].tap()
        XCUIDevice.shared.orientation = .portrait; try await Task.sleep(for: .seconds(2)); shot("music-card-portrait")
        app.buttons["Music"].tap(); try await Task.sleep(for: .seconds(1)); shot("music-portrait")
        launch(reset: false)
        see(hit("Pause"), 15)
    }

    /// The words take the place of the cover, follow the song, and say so when there are none.
    func testLyrics() async throws {
        launch(); app.buttons["Music"].tap(); try await logIn(); let key = app.buttons["Lyrics"], now = app.buttons["lyrics-now"], note = app.staticTexts["lyrics-note"]
        see(key); XCTAssertEqual(key.value as? String, "Off"); key.tap(); see(now); XCTAssertEqual(key.value as? String, "On")
        for name in ["Shuffle", "Library", "Lyrics", "Pause", "Next song"] { XCTAssertTrue(hit(name).isHittable, name) }
        let first = now.label; try await Task.sleep(for: .seconds(1)); shot("music-lyrics")
        try await until(12, "the next line") { now.exists && now.label != first }
        try await Task.sleep(for: .seconds(1)); XCTAssertEqual(now.frame.midY, app.frame.midY, accuracy: 60, "the line being sung is in the middle")
        // A finger may read ahead, then the words come back.
        now.swipeUp(); try await Task.sleep(for: .seconds(1)); XCTAssertGreaterThan(abs(now.frame.midY - app.frame.midY), 60); try await until(9, "back to the song") { abs(now.frame.midY - self.app.frame.midY) < 60 }
        hit("Pause").tap(); try await Task.sleep(for: .seconds(2)); let held = now.label; try await Task.sleep(for: .seconds(6)); XCTAssertEqual(now.label, held, "paused words stand still"); hit("Play").tap()
        // A tap on another line plays from there.
        let later = app.buttons.matching(identifier: "lyrics-line").allElementsBoundByIndex.first { $0.isHittable && $0.frame.minY > now.frame.maxY }!, wanted = later.label; later.tap()
        try await until(4, "the song is at that line") { now.label == wanted }; try await until(4, "Spotify jumped") { try await calls().contains("/me/player/seek") }; try await Task.sleep(for: .seconds(2)); XCTAssertEqual(now.label, wanted, "and stays there")
        try await fake("premium"); app.buttons.matching(identifier: "lyrics-line").allElementsBoundByIndex.first { $0.isHittable }!.tap(); see(app.staticTexts["lyrics-trouble"]); try await fake("ok")
        hit("Dashboard").tap(); try await Task.sleep(for: .seconds(1)); app.buttons["Music"].tap(); see(now)
        XCUIDevice.shared.orientation = .portrait; try await Task.sleep(for: .seconds(2)); shot("music-lyrics-portrait"); XCTAssertTrue(now.isHittable); XCTAssertTrue(hit("Library").isHittable)
        XCUIDevice.shared.orientation = .landscapeRight; try await Task.sleep(for: .seconds(2))
        hit("Next song").tap(); see(note); XCTAssertEqual(note.label, "No lyrics found for this song"); shot("music-lyrics-none")
        hit("Next song").tap(); see(app.staticTexts["lyrics-plain"]); shot("music-lyrics-plain")
        try await fake("lyricsdown"); hit("Next song").tap(); try await until(12, "offline note") { note.exists && note.label.hasPrefix("No connection") }; shot("music-lyrics-offline")
        try await fake("ok"); see(now, 15)
        key.doubleTap(); try await Task.sleep(for: .seconds(1)); XCTAssertEqual(key.value as? String, "On"); key.tap(); try await until(4, "the cover again") { !now.exists }
    }

    /// A swipe on the player changes the song and stays on the dashboard. The card above it still turns to the apps.
    func testSwipeChangesTheSong() async throws {
        launch(); try await logIn(); hit("Dashboard").tap(); try await Task.sleep(for: .seconds(1)); let card = player, first = card.label
        func sent(_ what: String) async throws -> Int { try await calls().filter { $0 == "/me/player/" + what }.count }
        // A fixed spot on the glass: the song itself moves away.
        let middle = card.frame, from = app.coordinate(withNormalizedOffset: .zero).withOffset(.init(dx: middle.midX, dy: middle.midY))
        func swipe(_ dx: CGFloat) { from.press(forDuration: 0.02, thenDragTo: from.withOffset(.init(dx: dx, dy: 3))) }
        let nexts = try await sent("next"), all = try await calls().count; for dx in [18.0, -18, 25] { swipe(dx); try await Task.sleep(for: .seconds(1)); if app.buttons["Shuffle"].exists { hit("Dashboard").tap(); try await Task.sleep(for: .seconds(1)) } }; let same = try await calls().count; XCTAssertEqual(same, all, "a small move is no swipe")
        if app.buttons["Shuffle"].exists { hit("Dashboard").tap(); try await Task.sleep(for: .seconds(1)) }
        swipe(-120); try await until(8, "another song") { card.label != first }; try await Task.sleep(for: .seconds(1)); let one = try await sent("next"); XCTAssertEqual(one, nexts + 1); shot("music-swiped"); app.buttons["Open Maps"].tap(); see(app.buttons["Zoom in"], 5); hit("Dashboard").tap(); try await Task.sleep(for: .seconds(1.5))
        let place = card.frame
        // Like a car stereo: late in the song it goes to its start first.
        try await Task.sleep(for: .seconds(4)); swipe(120); try await Task.sleep(for: .seconds(2)); let none = try await sent("previous"), seeks = try await sent("seek"); XCTAssertEqual([none, seeks], [0, 1])
        swipe(120); try await until(8, "the first song again") { card.label == first }; let back = try await sent("previous"); XCTAssertEqual(back, 1); try await Task.sleep(for: .seconds(1)); XCTAssertEqual(card.frame.midX, place.midX, accuracy: 1)
        swipe(-120); swipe(-120); try await Task.sleep(for: .seconds(3)); let three = try await sent("next"); XCTAssertEqual(three, nexts + 3, "two quick ones"); XCTAssertEqual(card.frame.midX, place.midX, accuracy: 1)
        hit("Next song").press(forDuration: 1); try await Task.sleep(for: .seconds(1)); hit("Pause").tap(); try await Task.sleep(for: .seconds(1)); card.tap(); see(app.buttons["Shuffle"]); hit("Dashboard").tap(); try await Task.sleep(for: .seconds(1))
        let up = app.buttons["Search Maps"].coordinate(withNormalizedOffset: .init(dx: 0.7, dy: 0.5)); up.press(forDuration: 0.02, thenDragTo: up.withOffset(.init(dx: -200, dy: 3))); see(app.buttons["Settings"], 6)
    }

    /// On a real phone the keys go to iOS and reach every app, with no login anywhere.
    func testKeysForEveryAppWithoutALogin() async throws {
        launch(extra: ["-fakemedia"]); try await Task.sleep(for: .seconds(3))
        XCTAssertTrue(hit("Pause").isHittable); shot("music-any-dash")
        hit("Pause").tap(); XCTAssertTrue(hit("Play").isHittable)
        app.buttons["Music"].tap(); see(app.staticTexts["Not Playing"].firstMatch); hit("Play").tap(); XCTAssertTrue(hit("Pause").isHittable); hit("Next song").tap(); shot("music-any")
        app.buttons["Show song names and covers"].tap(); see(app.buttons["Allow Apple Music"]); shot("music-any-connect"); app.buttons["Now Playing"].tap()
        XCUIDevice.shared.orientation = .portrait; try await Task.sleep(for: .seconds(2)); shot("music-any-portrait"); XCTAssertTrue(hit("Pause").isHittable)
        let asked = try await calls(); XCTAssertTrue(asked.isEmpty, "Spotify is not needed: \(asked)")
    }

    // MARK: The library

    /// Every command Spotify got: method, path, query, body.
    func log(_ path: String) async throws -> [(method: String, query: [String: String], body: [String: Any])] {
        let all = try JSONSerialization.jsonObject(with: try await fake("log")) as? [[Any]] ?? []
        return all.filter { $0[1] as? String == path }.map { ($0[0] as! String, $0[2] as? [String: String] ?? [:], $0[3] as? [String: Any] ?? [:]) }
    }
    func library(landscape: Bool = true, extra: [String] = [], recent: Bool = false) async throws {
        launch(landscape: landscape, extra: extra); try await logIn()
        app.buttons["Library"].tap()
        if !recent { app.buttons["Playlists"].tap(); see(app.buttons["Play Macet"]) }
    }
    var list: XCUIElement { app.collectionViews.firstMatch }
    /// A song in a list, not the one on the player.
    func song(_ title: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "identifier == 'song' AND label BEGINSWITH %@", title + ",")).firstMatch }
    func drag(_ e: XCUIElement, _ dx: CGFloat, _ dy: CGFloat = 0) {
        let from = e.coordinate(withNormalizedOffset: .init(dx: 0.2, dy: 0.5))
        from.press(forDuration: 0.03, thenDragTo: from.withOffset(.init(dx: dx, dy: dy)), withVelocity: .default, thenHoldForDuration: 0.05)
    }
    /// The heart in the same row.
    func heart(_ row: XCUIElement, _ name: String) -> XCUIElement? {
        app.buttons.matching(NSPredicate(format: "label == %@", name)).allElementsBoundByIndex.first { abs($0.frame.midY - row.frame.midY) < 8 && $0.isHittable }
    }
    func turn(_ to: UIDeviceOrientation) async throws { XCUIDevice.shared.orientation = to; try await Task.sleep(for: .seconds(2)) }
    /// Big enough for a finger, on the screen, and nothing on top of each other.
    func tidy(_ names: [String], _ line: UInt = #line) {
        let boxes = names.map { ($0, hit($0).frame) }
        for (name, box) in boxes {
            XCTAssertGreaterThanOrEqual(min(box.width, box.height), 43.5, "\(name) \(box)", line: line)
            for (other, its) in boxes where other != name { XCTAssertFalse(box.insetBy(dx: 1, dy: 1).intersects(its), "\(name) \(box) on \(other) \(its)", line: line) }
        }
    }

    func testHeartsReachSpotify() async throws {
        launch(); try await logIn()
        XCTAssertTrue(hit("Like").isHittable); tidy(["Like", "Library", "Shuffle", "Next song"]); shot("heart-playing")
        hit("Like").tap(); XCTAssertTrue(hit("Remove from Liked Songs").isSelected)
        try await until(8, "the like reached Spotify") { try await log("/me/library").contains { $0.method == "PUT" && $0.query["uris"]?.hasPrefix("spotify:track:s") == true } }
        hit("Dashboard").tap(); try await Task.sleep(for: .seconds(1)); shot("heart-dash")
        // Right after the big page closed, XCTest calls the keys of this card covered although taps arrive. So: a finger on the spot.
        func finger(_ name: String) { let f = app.buttons[name].firstMatch.frame; app.coordinate(withNormalizedOffset: .zero).withOffset(.init(dx: f.midX, dy: f.midY)).tap() }
        see(app.buttons["Remove from Liked Songs"]); XCTAssertFalse(app.buttons["Remove from Liked Songs"].frame.intersects(app.buttons["Next song"].firstMatch.frame))
        // Twice in a row ends where it began.
        finger("Remove from Liked Songs"); see(app.buttons["Like"], 3); finger("Like"); try await Task.sleep(for: .seconds(2)); XCTAssertTrue(hit("Remove from Liked Songs").isHittable)
        let last = try await log("/me/library").last?.method; XCTAssertEqual(last, "PUT")
        try await turn(.portrait); shot("heart-dash-portrait"); XCTAssertTrue(hit("Remove from Liked Songs").isHittable)
        hit("Music").tap(); see(app.buttons["Library"]); try await Task.sleep(for: .seconds(1)); tidy(["Remove from Liked Songs", "Library", "Shuffle", "Next song"]); shot("heart-playing-portrait")
        app.buttons["Library"].tap(); app.buttons["Playlists"].tap(); app.buttons["Macet"].tap(); see(song("Song p1"))
        try await Task.sleep(for: .seconds(1)); try XCTUnwrap(heart(song("Song p1"), "Like")).tap()
        try await until(8, "the heart of the row reached Spotify") { try await log("/me/library").contains { $0.method == "PUT" && $0.query["uris"] == "spotify:track:p1" } }
        XCTAssertNotNil(heart(song("Song p1"), "Remove from Liked Songs")); XCTAssertNotNil(heart(song("Song p2"), "Like"))
        try await fake("down"); try XCTUnwrap(heart(song("Song p2"), "Like")).tap(); see(text("No connection"), 15); shot("heart-offline"); XCTAssertNotNil(heart(song("Song p2"), "Like"), "a like that failed must not stay")
    }

    func testRecentlyPlayedAndMadeForYou() async throws {
        try await library(recent: true); see(app.buttons["Play Daily Mix 1"]); shot("library-recent")
        for name in ["Macet", "Album", "Play Followed Artist 1", "Liked Songs"] { XCTAssertTrue(app.buttons[name].firstMatch.exists, name) }
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == 'Play Macet'")).count, 1, "once")
        app.buttons["Daily Mix 1"].tap(); see(app.buttons["Play"]); app.buttons["Play"].tap()
        try await until(8, "Spotify's mix plays") { try await log("/me/player/play").last?.body["context_uri"] as? String == "spotify:playlist:37i9dQZF1E35TEST" }
        app.buttons["Back"].tap(); app.buttons["Made for You"].tap(); see(app.buttons["Play Daily Mix 1"]); XCTAssertFalse(app.buttons["Play Macet"].exists, "only Spotify's mixes"); shot("library-made")
        // Spotify's Copy link may put an address on the clipboard, not words.
        UIPasteboard.general.url = URL(string: "https://open.spotify.com/playlist/37i9dQZEVXcTEST?si=abc")
        app.buttons["Paste"].firstMatch.tap(); see(app.buttons["Play Discover Weekly"]); shot("library-made-pasted")
        UIPasteboard.general.string = "https://open.spotify.com/track/123"
        app.buttons["Paste"].firstMatch.tap(); see(text("That is no playlist link"), 4)
        UIPasteboard.general.string = "spotify:playlist:gone"
        app.buttons["Paste"].firstMatch.tap(); see(text("Spotify shows no playlist there"), 6)
        app.buttons["Discover Weekly"].press(forDuration: 1.2); app.buttons["Remove"].tap(); XCTAssertTrue(app.buttons["Play Discover Weekly"].waitForNonExistence(timeout: 5))
        app.buttons["Daily Mix 1"].press(forDuration: 1.2); app.buttons["Remove"].tap()
        XCTAssertTrue(app.buttons["Play Daily Mix 1"].waitForNonExistence(timeout: 5)); try await Task.sleep(for: .seconds(1))
        app.buttons["Recently Played"].tap(); see(app.buttons["Play Macet"]); app.buttons["Made for You"].tap(); try await Task.sleep(for: .seconds(2))
        XCTAssertFalse(app.buttons["Play Daily Mix 1"].exists, "a removed mix stays away, although it was just played")
        try await turn(.portrait); shot("library-made-portrait"); app.buttons["Recently Played"].tap(); see(app.buttons["Play Daily Mix 1"]); shot("library-recent-portrait")
    }

    func testLikedSongsQueueAndTabs() async throws {
        try await library(); shot("library-playlists"); tidy(["Now Playing", "Playlists", "Liked Songs", "Albums", "Artists", "Queue"])
        app.buttons["Liked Songs"].tap(); see(song("Liked Song 0")); try await Task.sleep(for: .seconds(1)); shot("library-liked")
        XCTAssertNotNil(heart(song("Liked Song 0"), "Remove from Liked Songs"))
        // Up and down is no swipe, and neither is a short nudge.
        drag(song("Liked Song 1"), 28); try await Task.sleep(for: .seconds(1)); let before = song("Liked Song 1").frame.minY; drag(song("Liked Song 1"), 12, -60); try await Task.sleep(for: .seconds(1)); XCTAssertTrue(!song("Liked Song 1").exists || song("Liked Song 1").frame.minY < before - 20, "a finger on a song scrolls the list")
        var queued = try await log("/me/player/queue"); XCTAssertTrue(queued.isEmpty, "a nudge")
        let played = try await log("/me/player/play").count
        list.swipeDown(); list.swipeDown(); try await Task.sleep(for: .seconds(1)); see(song("Liked Song 1")); drag(song("Liked Song 1"), 480); see(text("Added to the queue"), 4); shot("library-queued")
        queued = try await log("/me/player/queue"); XCTAssertEqual(queued.map { $0.query["uri"] }, ["spotify:track:l1"])
        let still = try await log("/me/player/play").count; XCTAssertEqual(still, played, "a swipe is no tap")
        song("Liked Song 1").tap()
        try await until(8, "the songs from there on") { let uris = try await log("/me/player/play").last?.body["uris"] as? [String]; return uris?.first == "spotify:track:l1" && uris!.count >= 49 }
        XCTAssertTrue(app.buttons["Liked Songs"].exists, "stays on the page")
        for _ in 0..<30 where !song("Liked Song 52").exists { list.swipeUp(velocity: .fast) }
        XCTAssertTrue(song("Liked Song 52").exists, "the second page"); shot("library-liked-more")
        app.buttons["Queue"].tap(); see(song("Song q0")); try await Task.sleep(for: .seconds(1)); shot("library-queue")
        song("Song q0").tap(); try await until(8, "the queue from there on") { (try await log("/me/player/play").last?.body["uris"] as? [String])?.first == "spotify:track:q0" }
        app.buttons["Albums"].tap(); see(app.buttons["Play Saved Album 0"]); app.buttons["Artists"].tap(); see(app.buttons["Play Followed Artist 1"]); shot("library-artists")
        // The last tab is still there after a look at the player.
        app.buttons["Now Playing"].tap(); app.buttons["Library"].tap(); see(app.buttons["Play Followed Artist 1"])
        app.buttons["Play Followed Artist 1"].tap(); see(app.buttons["Shuffle"]); try await until(8, "the artist") { let body = try await log("/me/player/play").last?.body; return body?["context_uri"] as? String == "spotify:artist:a1" && body?["offset"] == nil }
        app.buttons["Library"].tap(); app.buttons["Liked Songs"].tap(); see(app.buttons["Shuffle play"]); app.buttons["Shuffle play"].tap()
        try await until(8, "shuffled") { let on = try await log("/me/player/shuffle").last?.query["state"], n = (try await log("/me/player/play").last?.body["uris"] as? [String])?.count; return on == "true" && n == 50 }
    }

    func testPlaylistsAndAlbums() async throws {
        try await library(landscape: false); shot("library-portrait"); tidy(["Now Playing", "Playlists", "Liked Songs"])
        // A second one while the first still loads.
        app.buttons["Gym"].tap(); app.buttons["Back"].tap(); app.buttons["Macet"].tap(); see(song("Song p2")); try await Task.sleep(for: .seconds(1)); shot("library-songs-portrait"); tidy(["Back", "Play", "Shuffle play"])
        song("Song p2").tap()
        try await until(8, "the third song, and the playlist after it") { let body = try await log("/me/player/play").last?.body; return body?["context_uri"] as? String == "spotify:playlist:1" && (body?["offset"] as? [String: String])?["uri"] == "spotify:track:p2" }
        XCTAssertTrue(app.buttons["Back"].exists, "stays on the page")
        try await turn(.landscapeRight); shot("library-songs")
        for _ in 0..<20 where !song("My own file").exists { list.swipeUp(velocity: .fast) }
        try await Task.sleep(for: .seconds(1)); let mine = song("My own file"); shot("library-own-file"); XCTAssertNil(heart(mine, "Like")); drag(mine, 480); try await Task.sleep(for: .seconds(1)); let queued = try await log("/me/player/queue"); XCTAssertTrue(queued.isEmpty)
        app.buttons["Back"].tap(); app.buttons["Galau Malam Minggu"].tap(); see(text("does not let other apps show these songs")); shot("library-secret"); XCTAssertFalse(app.buttons["Try again"].exists)
        app.buttons["Play"].tap(); try await until(8, "it can still be played") { try await log("/me/player/play").last?.body["context_uri"] as? String == "spotify:playlist:2" }
        app.buttons["Back"].tap(); app.buttons["Albums"].tap(); app.buttons["Saved Album 1"].tap(); see(song("Song x3")); app.buttons["Shuffle play"].tap()
        try await until(8, "the album, shuffled") { let on = try await log("/me/player/shuffle").last?.query["state"], what = try await log("/me/player/play").last?.body["context_uri"] as? String; return on == "true" && what == "spotify:album:a1" }
        app.buttons["Back"].tap(); app.buttons["Playlists"].tap(); try await fake("down"); app.buttons["Gym"].tap(); see(app.buttons["Try again"], 15); shot("library-offline")
        try await fake("ok"); app.buttons["Try again"].tap(); see(song("Song p0"))
    }

    func testSearchInSpotify() async throws {
        try await library(); let field = app.textFields["Search Spotify"]; field.tap(); field.typeText("a+b & #1"); see(song("Song f0")); shot("library-search-typing")
        list.swipeUp(); try await Task.sleep(for: .seconds(1)); shot("library-search")
        for _ in 0..<8 where !app.buttons["Play Found Artist"].isHittable { list.swipeUp() }
        for name in ["Found Playlist", "Found Album"] { XCTAssertTrue(app.buttons[name].exists, name) }; shot("library-search-end")
        app.buttons["Found Album"].tap(); see(song("Song x0")); app.buttons["Back"].tap(); see(app.buttons["Found Album"])
        app.buttons["Clear"].tap(); see(app.buttons["Play Macet"])
        field.tap(); field.typeText("nothing"); see(app.staticTexts["Nothing found"]); shot("library-nothing")
        app.buttons["Clear"].tap(); field.typeText("nothing"); see(app.staticTexts["Nothing found"]); app.buttons["Clear"].tap(); field.typeText("x")
        try await turn(.portrait); see(song("Song f1")); shot("library-search-portrait"); drag(song("Song f1"), 300); see(text("Added to the queue"), 4)
        let queued = try await log("/me/player/queue"); XCTAssertEqual(queued.map { $0.query["uri"] }, ["spotify:track:f1"])
        song("Song f1").tap(); try await until(8, "the result and what follows it") { (try await log("/me/player/play").last?.body["uris"] as? [String])?.first == "spotify:track:f1" }
    }

    /// The login of somebody who used Shotgun before it had a library.
    func testOldLoginAsksOnceMore() async throws {
        try await fake("oldlogin"); try await library(landscape: false)
        app.buttons["Liked Songs"].tap(); see(text("Log in once more")); shot("library-old-login-portrait"); try await turn(.landscapeRight); shot("library-old-login")
        app.buttons["Playlists"].tap(); app.buttons["Macet"].tap(); see(song("Song p0")); app.buttons["Back"].tap()
        app.buttons["Queue"].tap(); see(song("Song q0"))
        app.buttons["Now Playing"].tap(); hit("Like").tap(); see(text("Log in once more"))
        try await fake("ok"); app.buttons["Log in"].tap()
        let go = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Continue"]; see(go); go.tap()
        see(song("Liked Song 0"), 20); XCTAssertFalse(text("Log in once more").exists)
    }

    func testSpotifyButtonOpensTheLibraryHere() async throws {
        launch(extra: ["-allapps"]); allApps(); hit("Spotify").tap(); see(text("Connect Spotify")); XCTAssertEqual(app.state, .runningForeground)
        hit("Dashboard").tap(); try await Task.sleep(for: .seconds(1)); try await logIn()
        allApps(); hit("Spotify").tap(); see(app.buttons["Play Macet"]); XCTAssertEqual(app.state, .runningForeground); shot("library-from-app-button")
        hit("Dashboard").tap(); try await Task.sleep(for: .seconds(1)); app.buttons["Music"].tap(); see(app.buttons["Shuffle"])
        // Logging out while a list is open.
        app.buttons["Library"].tap(); app.buttons["Liked Songs"].tap(); try await fake("expired"); see(text("Connect Spotify"), 25); shot("library-logged-out")
    }

    /// The keys of iOS are pretended here, so this shows the order of things, not that a real iPhone wakes Spotify.
    func testASleepingSpotifyIsWokenOnce() async throws {
        launch(); try await logIn(); launch(reset: false, extra: ["-fakemedia"]); app.buttons["Music"].tap(); see(app.buttons["Library"], 20); try await Task.sleep(for: .seconds(2)); try await fake("asleep")
        hit("Pause").tap(); XCTAssertTrue(hit("Play").isHittable); app.buttons["Library"].tap()
        app.buttons["Macet"].tap(); see(song("Song p0")); XCTAssertFalse(app.buttons["Open Spotify"].exists)
        song("Song p0").tap(); see(text("Waking up Spotify"), 4); shot("library-waking"); see(app.buttons["Open Spotify"], 10); try await Task.sleep(for: .seconds(1)); shot("library-asleep")
        try await turn(.portrait); shot("library-asleep-portrait"); tidy(["Back", "Play", "Open Spotify"])
        song("Song p1").tap(); see(text("Waking up Spotify"), 4); try await fake("idle")
        try await until(12, "played on the phone that woke up") { try await log("/me/player/play").contains { $0.query["device_id"] == "phone" && ($0.body["offset"] as? [String: String])?["uri"] == "spotify:track:p1" } }
        XCTAssertTrue(app.buttons["Open Spotify"].waitForNonExistence(timeout: 5))
        // Without the keys the button shows as soon as Spotify sleeps.
        launch(reset: false); app.buttons["Music"].tap(); see(app.buttons["Library"], 20); app.buttons["Library"].tap(); see(app.buttons["Play Macet"]); try await fake("asleep")
        app.buttons["Queue"].tap(); see(app.staticTexts["Nothing in the queue"]); app.buttons["Playlists"].tap(); app.buttons["Play Macet"].tap(); see(app.buttons["Open Spotify"], 10); shot("asleep-playing")
        app.buttons["Library"].tap(); see(app.buttons["Open Spotify"])
    }

    func testSpotifyAsleepIdleOrOnAnotherDevice() async throws {
        launch(); try await logIn()
        try await fake("asleep")
        hit("Pause").tap()
        see(hit("Open Spotify"), 15); shot("music-asleep")
        try await Task.sleep(for: .seconds(8))
        XCTAssertTrue(hit("Open Spotify").isHittable, "The hint must stay until Spotify wakes up")
        try await fake("reset-keep")
        try await fake("computer")
        let move = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Move to this phone'")).firstMatch
        see(move, 15); shot("music-on-computer"); move.tap()
        try await until(12, "no longer on the computer") { !move.exists }
        try await fake("idle")
        see(hit("Play"), 12); hit("Play").tap()
        XCTAssertTrue(hit("Pause").isHittable)
    }

    func testBusyPremiumOfflineAndExpired() async throws {
        launch(); try await logIn()
        try await fake("premium")
        hit("Next song").tap(); see(text("Premium"), 6); shot("music-premium")
        try await fake("busy"); see(text("slow down"), 15)
        try await fake("down"); see(text("No connection to Spotify"), 25); shot("music-offline")
        try await fake("ok"); see(app.staticTexts["Night Drive to Suramadu"].firstMatch, 25)
        try await fake("expired"); see(app.buttons["Log in"], 25)
        see(text("Log in to Spotify again"), 3); shot("music-expired")
    }
}
