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

    func launch(landscape: Bool = true, reset: Bool = true, extra: [String] = []) {
        XCUIDevice.shared.orientation = landscape ? .landscapeRight : .portrait
        XCUIDevice.shared.location = XCUILocation(location: fix(start))
        app.launchArguments = (reset ? ["-reset"] : []) + extra
        app.launchEnvironment["SPOTIFY_BASE"] = base
        app.launchEnvironment["TOMTOM_BASE"] = base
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
    func allApps() { if app.buttons["Dashboard"].exists { hit("Dashboard").tap() }; hit("All apps").tap() }

    /// In Maps the map reaches every edge of the screen.
    func mapFillsScreen(_ line: UInt = #line) { see(app.maps.firstMatch, line: line); XCTAssertEqual(app.maps.firstMatch.frame, app.frame, "the map fills the screen", line: line) }

    /// Round buttons need air between them.
    func airy(_ line: UInt = #line) {
        let x = ["Set Home", "Set Work", "Food", "Fuel"].map { hit($0).frame }
        for (a, b) in zip(x, x.dropFirst()) { XCTAssertGreaterThanOrEqual(b.midX - a.midX - 44, 12, "cramped", line: line) }
    }

    /// Opens the arrival bar, where the buttons for the trip are.
    func options() { if !app.buttons["End trip"].exists { hit("Trip options").tap() }; see(app.buttons["End trip"]) }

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
        see(hit("Pause"), 20)
    }

    func dial(_ c: CLLocationCoordinate2D, _ d: CLLocationCoordinate2D) -> Double {
        let r = Double.pi / 180, dl = (d.longitude - c.longitude) * r
        return (atan2(sin(dl) * cos(d.latitude * r), cos(c.latitude * r) * sin(d.latitude * r) - sin(c.latitude * r) * cos(d.latitude * r) * cos(dl)) / r + 360).truncatingRemainder(dividingBy: 360)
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
        see(app.buttons["Go"], 25); shot("drive-preview")
        app.buttons["Go"].tap()
        let turn = app.descendants(matching: .any)["turn"].firstMatch
        see(turn); try await Task.sleep(for: .seconds(2)); carVisible(); mapFillsScreen(); shot("drive-first-turn")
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
        let half = road.count / 2
        for i in 0..<half {
            XCUIDevice.shared.location = XCUILocation(location: fix(road[i], course: dial(road[i], road[i + 1]), speed: 12))
            try await Task.sleep(for: .milliseconds(350))
            if i % 4 == 0 { seen.insert(turn.label) }
        }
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

    /// Points every 25 m or so along Apple's route.
    private func route(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) async throws -> [CLLocationCoordinate2D] {
        let r = MKDirections.Request()
        r.source = MKMapItem(placemark: MKPlacemark(coordinate: a)); r.destination = MKMapItem(placemark: MKPlacemark(coordinate: b)); r.transportType = .automobile
        let line = try await MKDirections(request: r).calculate().routes[0].polyline
        var p = [CLLocationCoordinate2D](repeating: .init(), count: line.pointCount)
        line.getCoordinates(&p, range: NSRange(location: 0, length: p.count))
        var out = [p[0]]
        for q in p.dropFirst() {
            let from = out.last!, d = CLLocation(latitude: from.latitude, longitude: from.longitude).distance(from: CLLocation(latitude: q.latitude, longitude: q.longitude))
            let n = max(1, Int(d / 25))
            for k in 1...n { let t = Double(k) / Double(n); out.append(.init(latitude: from.latitude + t * (q.latitude - from.latitude), longitude: from.longitude + t * (q.longitude - from.longitude))) }
        }
        return out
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

    func testTrafficWithAndWithoutAKey() async throws {
        launch(); app.buttons["Open Maps"].tap()
        hit("Show traffic").tap(); see(app.webViews.firstMatch, 15); try await Task.sleep(for: .seconds(6)); shot("stop-traffic-google")
        app.buttons["Traffic on Shotgun's map"].tap(); see(app.buttons["Make a TomTom account"]); shot("stop-traffic-setup")
        XCTAssertFalse(app.buttons["Save"].isEnabled)
        let key = app.textFields["TomTom key"]; key.tap(); key.typeText("wrong-key-0123456789\n"); app.buttons["Save"].tap()
        try await Task.sleep(for: .seconds(2))
        app.buttons.matching(NSPredicate(format: "label ENDSWITH 'traffic'")).firstMatch.tap(); see(app.buttons["Traffic on Shotgun's map"]); app.buttons["Traffic on Shotgun's map"].tap(); see(text("did not accept"))
        let again = app.textFields["TomTom key"]; again.tap(); again.typeText("good-key-0123456789\n"); app.buttons["Save"].tap()
        see(app.buttons["Hide traffic"]); try await Task.sleep(for: .seconds(3)); shot("stop-traffic-on")
        hit("Hide traffic").tap(); see(app.buttons["Show traffic"]); hit("Show traffic").tap(); see(app.buttons["Hide traffic"])
    }

    func testBatteryUnderTheClockInLandscapeOnly() async throws {
        launch()
        let battery = app.descendants(matching: .any)["battery"].firstMatch
        see(battery); XCTAssertTrue(battery.label.contains("Battery"), battery.label)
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
        try await until(40, "Google opened the place") { use.isEnabled }; try await Task.sleep(for: .seconds(2)); shot("place-google"); use.tap()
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
        try await Task.sleep(for: .seconds(3)); carVisible(); mapFillsScreen(); shot("place-rotated-driving")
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
        swipe(260); see(app.buttons["Edit sidebar"]); app.buttons["Edit sidebar"].tap()
        see(app.buttons["Done"])
        for name in ["Spotify", "Save parking", "Waze"] { hit(name).tap() }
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
        see(app.buttons["Google Maps"], 25); app.buttons["Google Maps"].tap()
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
        app.buttons["Playlists"].tap(); see(app.buttons["Play Macet"]); try await Task.sleep(for: .seconds(1)); shot("music-playlists")
        app.buttons["Play Macet"].tap(); see(app.buttons["Shuffle"])
        try await until(12, "playlist reached Spotify") { try await calls().filter { $0 == "/me/player/play" }.count >= 2 }
        app.buttons["Dashboard"].tap(); try await Task.sleep(for: .seconds(1)); shot("music-card-on-dash")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Open music'")).firstMatch.tap(); see(app.buttons["Shuffle"]); app.buttons["Dashboard"].tap()
        XCUIDevice.shared.orientation = .portrait; try await Task.sleep(for: .seconds(2)); shot("music-card-portrait")
        app.buttons["Music"].tap(); try await Task.sleep(for: .seconds(1)); shot("music-portrait")
        launch(reset: false)
        see(hit("Pause"), 15)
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
