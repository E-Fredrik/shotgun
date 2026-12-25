import CoreLocation
import SwiftUI
import WebKit

/// Google's own website inside the app. No key needed: the driver searches there, and the address of the page tells
/// which place is open and exactly where it is.
nonisolated enum GooglePlace {
    /// ".../maps/place/Bakso+Jalil/@-7.28,112.63,12z/data=...!3d-7.2649135!4d112.742631..." The pair after 3d and 4d is the
    /// place, the one after @ only the middle of the map.
    static func read(_ url: URL?) -> Place? {
        guard let url, isGoogle(url), url.path().hasPrefix("/maps/place/"),
              let spot = url.absoluteString.matches(of: /!3d(-?\d{1,2}\.\d+)!4d(-?\d{1,3}\.\d+)/).last,
              let latitude = Double(spot.1), let longitude = Double(spot.2), abs(latitude) <= 90, abs(longitude) <= 180 else { return nil }
        let raw = url.path(percentEncoded: true).split(separator: "/").dropFirst(2).first.map(String.init) ?? ""
        let name = raw.replacingOccurrences(of: "+", with: " ").removingPercentEncoding?.trimmingCharacters(in: .whitespaces) ?? ""
        return Place(name: name.isEmpty || name.hasPrefix("data=") ? "Place from Google Maps" : String(name.prefix(120)), detail: "Google Maps", latitude: latitude, longitude: longitude)
    }
    static func isGoogle(_ url: URL) -> Bool {
        guard url.scheme == "https", let host = url.host()?.lowercased() else { return false }
        return host.wholeMatch(of: /([a-z0-9-]+\.)*google\.(com|co\.[a-z]{2}|[a-z]{2})/) != nil
    }
    static func search(_ words: String, near here: CLLocationCoordinate2D?) -> URL {
        let text = words.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        let spot = here.map { String(format: "/@%.4f,%.4f,14z", $0.latitude, $0.longitude) } ?? ""
        return URL(string: "https://www.google.com/maps/search/\(text)\(spot)")!
    }
    /// Google's embedded map with the way there, the traffic on it and the time it takes now.
    static func route(from here: CLLocationCoordinate2D, to places: [Place], walking: Bool = false, traffic: Bool = true) -> URL {
        func spot(_ c: CLLocationCoordinate2D) -> String { String(format: "%.6f,%.6f", c.latitude, c.longitude) }
        let there = places.map { spot($0.coordinate) }.joined(separator: "+to:")
        return URL(string: "https://maps.google.com/maps?saddr=\(spot(here))&daddr=\(there)&dirflg=\(walking ? "w" : "d")\(traffic ? "&layer=t" : "")&output=embed")!
    }
    static func map(at here: CLLocationCoordinate2D?, zoom: Int = 15, traffic: Bool = true) -> URL {
        URL(string: "https://www.google.com/maps/" + (here.map { String(format: "@%.6f,%.6f,%dz/", $0.latitude, $0.longitude, zoom) } ?? "") + (traffic ? "data=!5m1!1e1" : ""))!
    }
    /// The spot in the middle of Google's page, which its address always names: /@-7.2829,112.6505,15z
    struct Middle: Equatable {
        var spot: CLLocationCoordinate2D, zoom: Double
        static func == (a: Self, b: Self) -> Bool { a.spot.latitude == b.spot.latitude && a.spot.longitude == b.spot.longitude && a.zoom == b.zoom }
        /// How far right and down a place lies from the middle, in points of the page.
        func points(to place: CLLocationCoordinate2D) -> CGSize {
            func world(_ c: CLLocationCoordinate2D) -> CGPoint {
                let size = 256 * pow(2, zoom), s = min(0.9999, max(-0.9999, sin(c.latitude * .pi / 180)))
                return .init(x: (c.longitude + 180) / 360 * size, y: (0.5 - log((1 + s) / (1 - s)) / (4 * .pi)) * size)
            }
            let a = world(spot), b = world(place)
            return .init(width: b.x - a.x, height: b.y - a.y)
        }
    }
    static func middle(_ url: URL?) -> Middle? {
        guard let url, isGoogle(url), let m = url.absoluteString.firstMatch(of: /\/@(-?\d{1,2}(?:\.\d+)?),(-?\d{1,3}(?:\.\d+)?),(\d{1,2}(?:\.\d+)?)z/),
              let latitude = Double(m.1), let longitude = Double(m.2), let zoom = Double(m.3), abs(latitude) <= 85, abs(longitude) <= 180, zoom <= 22 else { return nil }
        return .init(spot: .init(latitude: latitude, longitude: longitude), zoom: zoom)
    }
}

struct WebPage: UIViewRepresentable {
    let start: URL
    /// Google only shows this kind inside a frame of another page.
    var embedded = false
    /// Other sites this page may show, besides Google's.
    var hosts: [String] = []
    /// Only the map itself. Google's search box, tips and offers would lie over the car, the caption names Google.
    var mapOnly = false
    private static let home = URL(string: "https://e-fredrik.github.io/shotgun/")!
    var moved: (URL?) -> Void = { _ in }
    var loaded: () -> Void = {}
    var failed: () -> Void = {}

    func makeCoordinator() -> Guide { Guide(hosts: hosts) }
    func makeUIView(context: Context) -> WKWebView { Self.make(start, embedded: embedded, mapOnly: mapOnly, guide: context.coordinator, moved: moved, loaded: loaded, failed: failed) }
    static func make(_ start: URL, embedded: Bool = false, mapOnly: Bool = false, guide: Guide, moved: @escaping (URL?) -> Void = { _ in }, loaded: @escaping () -> Void, failed: @escaping () -> Void = {}) -> WKWebView {
        let setup = WKWebViewConfiguration()
        // Only the big version puts the exact spot into its address, and it does not keep asking to open the Google app.
        setup.defaultWebpagePreferences.preferredContentMode = .desktop
        if mapOnly {
            setup.userContentController.addUserScript(WKUserScript(source: """
            if (location.hostname === "www.google.com" && location.pathname.startsWith("/maps")) {
              const s = document.createElement("style");
              s.textContent = "body * { visibility: hidden !important } canvas { visibility: visible !important }";
              document.documentElement.append(s);
              // Google remembers its traffic layer here and turns it on again, whatever the address says.
              if (!location.href.includes("!1e1")) localStorage.removeItem("tup");
            }
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            setup.userContentController.addUserScript(WKUserScript(source: GoogleBoard.script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        let web = WKWebView(frame: .zero, configuration: setup)
        web.navigationDelegate = guide
        web.allowsBackForwardNavigationGestures = true
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.isOpaque = false; web.backgroundColor = .clear
        guide.loaded = loaded; guide.failed = failed; guide.waitsForPicture = mapOnly
        guide.watch = web.observe(\.url) { web, _ in MainActor.assumeIsolated { moved(web.url) } }
        if embedded {
            let address = start.absoluteString.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
            web.loadHTMLString("<meta name=viewport content='width=device-width,initial-scale=1'><body style='margin:0;overflow:hidden'><iframe src=\"\(address)\" style='border:0;width:100vw;height:100vh' allow='geolocation'></iframe>", baseURL: home)
        } else { web.load(URLRequest(url: start)) }
        return web
    }
    func updateUIView(_ web: WKWebView, context: Context) {}

    final class Guide: NSObject, WKNavigationDelegate {
        let hosts: [String]
        init(hosts: [String]) { self.hosts = hosts }
        var watch: NSKeyValueObservation?
        var loaded: () -> Void = {}
        var failed: () -> Void = {}
        var waitsForPicture = false
        func webView(_ web: WKWebView, didFinish navigation: WKNavigation!) {
            guard waitsForPicture else { return loaded() }
            // Finished is not drawn: Google's map stays black for some seconds after that.
            Task { [weak self, weak web] in
                for _ in 0..<60 {
                    try? await Task.sleep(for: .milliseconds(400))
                    guard let self, let web else { return }
                    let setup = WKSnapshotConfiguration()
                    setup.snapshotWidth = 60
                    if let picture = try? await web.takeSnapshot(configuration: setup), Self.isDrawn(picture) { return loaded() }
                }
            }
        }
        /// A map is mostly light or coloured. Black or empty means that it is still coming.
        nonisolated static func isDrawn(_ picture: UIImage) -> Bool {
            guard let image = picture.cgImage else { return false }
            var px = [UInt8](repeating: 0, count: 24 * 24 * 4)
            guard let c = CGContext(data: &px, width: 24, height: 24, bitsPerComponent: 8, bytesPerRow: 96, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            c.draw(image, in: CGRect(x: 0, y: 0, width: 24, height: 24))
            var light = 0, colours = Set<Int>()
            for i in stride(from: 0, to: px.count, by: 4) where px[i + 3] > 200 {
                if Int(px[i]) + Int(px[i + 1]) + Int(px[i + 2]) > 240 { light += 1 }
                colours.insert(Int(px[i]) / 6 << 16 | Int(px[i + 1]) / 6 << 8 | Int(px[i + 2]) / 6)
            }
            return light > 400 && colours.count > 3
        }
        func webView(_ web: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { failed() }
        /// Stays on Google's pages. Links into the Google Maps app or to other sites do nothing.
        func webView(_ web: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = action.request.url else { return .cancel }
            if action.targetFrame?.isMainFrame == false { return .allow }
            return GooglePlace.isGoogle(url) || (url.scheme == "https" && hosts.contains(url.host() ?? "")) || url == WebPage.home || url.absoluteString == "about:blank" ? .allow : .cancel
        }
    }
}

/// Finds a place with Google and hands it to Shotgun's own map.
struct GoogleFinder: View {
    let words: String
    let chosen: (Place) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(NavModel.self) private var nav
    @State private var place: Place?
    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                RoundButton("Close Google Maps", "xmark") { dismiss() }
                PlaceTitle(title: place?.name ?? "Tap a place", detail: place == nil ? "Then drive there with Shotgun" : "Found on Google Maps", lines: 1)
                BigButton("Use this place", .blue) { if let place { dismiss(); chosen(place) } }.disabled(place == nil).opacity(place == nil ? 0.4 : 1)
            }
            .padding(.horizontal, 12).padding(.top, 8)
            WebPage(start: GooglePlace.search(words, near: nav.location?.coordinate)) { place = GooglePlace.read($0) }
                .ignoresSafeArea(edges: .bottom)
        }
        .background(.black)
    }
}

/// Google's own live map in the place of Shotgun's, under the same cards and buttons. Needs no key.
/// While a route is chosen it is Google's route with the traffic on it, else all roads around the car.
struct LiveMap: View {
    let covered: EdgeInsets
    let small: Bool
    let zoom: Int
    @Binding var following: Bool
    @Environment(NavModel.self) private var nav
    @Environment(Settings.self) private var settings
    @State private var shown: Source?
    /// Loads behind the one on screen, so the map never goes empty while driving.
    @State private var next: Source?
    @State private var loadedAt = Date.distantPast
    /// The last page with only the map. It waits under Google's route, so the map is there at once when the drive starts.
    @State private var kept: Source?
    @State private var camera = GoogleCamera()
    @State private var loads = 0

    private struct Source: Hashable {
        var from: Place, to: [Place], zoom: Int, walking: Bool, traffic: Bool
        /// Two loads of the same spot are two pages.
        var number = 0
        var url: URL { to.isEmpty ? GooglePlace.map(at: from.coordinate, zoom: zoom, traffic: traffic) : GooglePlace.route(from: from.coordinate, to: to, walking: walking, traffic: traffic) }
    }
    private var wanted: Source? {
        guard let here = nav.snapped ?? nav.location?.coordinate else { return nil }
        // Google's page with a route always shows the whole trip. On the road the car in the middle matters more.
        let to = nav.isDriving ? [] : nav.stops + [nav.phase.place].compactMap(\.self)
        // On the road the middle lies a little ahead, so the car can drive on this page for longer.
        let spot = nav.isDriving && (nav.location?.speed ?? 0) > 3 ? RouteTracker.step(here, 350, nav.course) : here
        return Source(from: Place(name: "", detail: "", latitude: spot.latitude, longitude: spot.longitude), to: to, zoom: min(18, max(5, Int(camera.zoom.rounded()))), walking: nav.walking, traffic: settings.traffic)
    }

    var body: some View {
        ZStack {
            Color(red: 0.95, green: 0.95, blue: 0.94)
            if shown == nil { ProgressView().tint(.black) }
            ForEach([next, shown, kept].compactMap(\.self).reduce(into: [Source]()) { if !$0.contains($1) { $0.append($1) } }, id: \.self) { source in
                // The first page is slow. The road and the car are there at once, the map comes under them.
                let on = source == shown || (shown == nil && source.to.isEmpty)
                Group {
                    if source.to.isEmpty {
                        GoogleBoardView(start: .init(spot: source.from.coordinate, zoom: Double(source.zoom)), url: source.url, camera: camera, covered: covered, small: small, drawn: source == shown || source == kept, active: on, zoom: zoom, following: $following, loaded: { ready(source) }, lost: { look(lost: true) })
                    } else { WebPage(start: source.url, embedded: true, loaded: { ready(source) }) }
                }
                .opacity(on ? 1 : 0.01).allowsHitTesting(on).accessibilityHidden(!on)
            }
        }
        .environment(\.colorScheme, .light).clipped()
        .overlay(alignment: .bottom) {
            // The page is larger than the screen, its own line with these words lies outside.
            if shown?.to.isEmpty == true { Text("Google Maps, map data ©\(String(Calendar.current.component(.year, from: .now))) Google").font(.system(size: 10)).foregroundStyle(.black.opacity(0.6)).padding(.bottom, covered.bottom + 4).padding(.leading, covered.leading).padding(.trailing, small ? 0 : covered.trailing + 62).lineLimit(1).minimumScaleFactor(0.7).allowsHitTesting(false) }
        }
        .onAppear { look() }.onChange(of: nav.location) { look() }.onChange(of: nav.phase) { look() }.onChange(of: nav.stops) { look() }.onChange(of: settings.traffic) { look() }
        .accessibilityElement(children: .contain).accessibilityIdentifier("liveMap")
    }

    /// Loads again for another trip, when the page is lost, or for fresh colours after three minutes on the way.
    private func look(lost: Bool = false) {
        guard let wanted else { return }
        if let last = next ?? shown, last.to == wanted.to, last.traffic == wanted.traffic {
            let moved = RouteTracker.metres(last.from.coordinate, wanted.from.coordinate), age = Date.now.timeIntervalSince(loadedAt)
            let old = moved > 100 && age > 180 && following, away = !wanted.to.isEmpty && moved > 1500 && age > 30
            guard old || away || (lost && age > 4) else { return }
        }
        if wanted.to.isEmpty, shown?.to.isEmpty == false, let kept, kept.traffic == wanted.traffic { shown = kept; next = nil; return }
        loads += 1
        next = wanted; next?.number = loads; loadedAt = .now
    }
    private func ready(_ source: Source) {
        Task {
            // The page of the route says loaded before it is drawn.
            if shown != nil, !source.to.isEmpty { try? await Task.sleep(for: .seconds(1.5)) }
            guard next == source else { return }
            shown = source; next = nil
            if source.to.isEmpty { kept = source }
        }
    }
}
