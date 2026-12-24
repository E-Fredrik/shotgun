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
    static func traffic(at here: CLLocationCoordinate2D?) -> URL {
        URL(string: "https://www.google.com/maps/" + (here.map { String(format: "@%.4f,%.4f,14z/", $0.latitude, $0.longitude) } ?? "") + "data=!5m1!1e1")!
    }
}

struct WebPage: UIViewRepresentable {
    let start: URL
    var moved: (URL?) -> Void = { _ in }

    func makeCoordinator() -> Guide { Guide() }
    func makeUIView(context: Context) -> WKWebView {
        let setup = WKWebViewConfiguration()
        // Only the big version puts the exact spot into its address, and it does not keep asking to open the Google app.
        setup.defaultWebpagePreferences.preferredContentMode = .desktop
        let web = WKWebView(frame: .zero, configuration: setup)
        web.navigationDelegate = context.coordinator
        web.allowsBackForwardNavigationGestures = true
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.isOpaque = false; web.backgroundColor = .black
        context.coordinator.watch = web.observe(\.url) { web, _ in MainActor.assumeIsolated { moved(web.url) } }
        web.load(URLRequest(url: start))
        return web
    }
    func updateUIView(_ web: WKWebView, context: Context) {}

    final class Guide: NSObject, WKNavigationDelegate {
        var watch: NSKeyValueObservation?
        /// Stays on Google's pages. Links into the Google Maps app or to other sites do nothing.
        func webView(_ web: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = action.request.url else { return .cancel }
            if action.targetFrame?.isMainFrame == false { return .allow }
            return GooglePlace.isGoogle(url) || url.absoluteString == "about:blank" ? .allow : .cancel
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

/// Google's live traffic around the car, in Google's colours.
struct GoogleTraffic: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(NavModel.self) private var nav
    @Environment(Settings.self) private var settings
    @State private var ownMap = false
    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                RoundButton("Close traffic", "xmark") { dismiss() }
                HStack(spacing: 12) { ForEach(Array(Traffic.Flow.allCases.enumerated()), id: \.offset) { _, flow in
                    HStack(spacing: 5) { Capsule().fill(flow.color).frame(width: 18, height: 6); Text(flow.name) }
                } }
                .font(.system(size: 14, weight: .medium)).lineLimit(1).minimumScaleFactor(0.6).frame(maxWidth: .infinity)
                Button { ownMap = true } label: { RoundButton.face("key.fill") }.buttonStyle(Press()).accessibilityLabel("Traffic on Shotgun's map")
            }
            .padding(.horizontal, 12).padding(.top, 8)
            WebPage(start: GooglePlace.traffic(at: nav.location?.coordinate)).ignoresSafeArea(edges: .bottom)
        }
        .background(.black)
        .fullScreenCover(isPresented: $ownMap) { TrafficPage() }
        .onChange(of: settings.trafficKey) { if !settings.trafficKey.isEmpty { dismiss() } }
    }
}
