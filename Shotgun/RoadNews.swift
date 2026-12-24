import CoreLocation
import SwiftUI

/// Trouble on the road from local news, shown for a moment and then gone. Suara Surabaya offers its news sitemap to programs
/// (its robots.txt closes the feeds, so those are not used), Antara its RSS feed. Only headline, name and time are shown.
@Observable final class RoadNews {
    nonisolated struct Item: Identifiable, Equatable { var id: String; var title: String; var source: String; var date: Date; var link: URL? = nil }

    /// About roads, newest first.
    private(set) var items: [Item] = []
    /// What the dashboard shows right now.
    private(set) var alert: Item?
    private(set) var failed = false
    /// The list opened from the box. Kept here, because the box goes away while the list is read.
    var listOpen = false
    @ObservationIgnored private let settings: Settings
    @ObservationIgnored private let nav: NavModel
    @ObservationIgnored private var asked = Date.distantPast
    @ObservationIgnored private var near: (names: [String], at: CLLocation, trip: Place?)?
    @ObservationIgnored private var hide: Task<Void, Never>?
    @ObservationIgnored private var warnedJam: Place?
    @ObservationIgnored private var warnedClosed: Place?
    @ObservationIgnored private var sources = [("Suara Surabaya", "https://www.suarasurabaya.net/sitemap-news.xml"), ("Antara", "https://www.antaranews.com/rss/terkini.xml")]

    init(settings: Settings, nav: NavModel) {
        self.settings = settings; self.nav = nav
        #if DEBUG
        if let fake = ProcessInfo.processInfo.environment["NEWS_BASE"] { sources = [("Suara Surabaya", fake + "/sitemap-news.xml"), ("Antara", fake + "/rss.xml")] }
        #endif
    }

    /// Runs while the app is on screen. canShow: is there a map to make room next to?
    func watch(canShow: @escaping () -> Bool) async {
        while !Task.isCancelled {
            if settings.roadNews {
                if Date.now.timeIntervalSince(asked) > 300 { await load() }
                await findNames()
                if canShow(), !choosing, alert == nil, let next = nextWarning() { show(next) }
            }
            try? await Task.sleep(for: .seconds(items.isEmpty ? 5 : 15))
        }
    }

    /// The route choices need the room and the attention.
    private var choosing: Bool {
        switch nav.phase {
        case .loading, .preview, .failed: true
        default: false
        }
    }

    func load() async {
        asked = .now
        var found: [Item] = [], reached = false
        for (name, link) in sources {
            guard let (data, response) = try? await URLSession.shared.data(for: URLRequest(url: URL(string: link)!, timeoutInterval: 15)), (response as? HTTPURLResponse)?.statusCode == 200 else { continue }
            reached = true
            found += await Task.detached { NewsReader.read(data, source: name) }.value
        }
        failed = !reached
        // No signal: the last news stays.
        if reached { items = found.filter { Self.isAboutRoads($0.title) }.sorted { $0.date > $1.date } }
    }

    /// Trouble on the route itself comes first, then fresh news about a place on the way. Everything only once.
    private func nextWarning() -> Item? {
        if nav.isDriving, let trip = nav.phase.place {
            if nav.closedAhead, warnedClosed != trip { warnedClosed = trip; return Item(id: UUID().uuidString, title: "A road on your route is closed", source: "Live traffic", date: .now) }
            if nav.jamDelay >= 300, warnedJam != trip { warnedJam = trip; return Item(id: UUID().uuidString, title: "Traffic jam ahead, about \(Int(nav.jamDelay / 60)) min slower", source: "Live traffic", date: .now) }
        }
        guard let names = near?.names else { return nil }
        let next = items.first { Date.now.timeIntervalSince($0.date) < 3 * 3600 && !settings.seenNews.contains($0.id) && Self.names(names, in: $0.title) }
        if let next { settings.seenNews = Array((settings.seenNews + [next.id]).suffix(200)) }
        return next
    }

    private func show(_ item: Item) {
        alert = item
        // Read aloud on the road, so the eyes can stay there. Headlines are Indonesian, our own warnings English.
        if nav.isDriving { nav.announce(item.link == nil ? item.title : "\(item.source). \(item.title)", language: item.link == nil ? "en-US" : "id-ID") }
        hide?.cancel()
        hide = Task { try? await Task.sleep(for: .seconds(15)); if !Task.isCancelled { alert = nil } }
    }
    func close() { hide?.cancel(); alert = nil }

    /// Names of the places around the car, at the end of the trip and of the roads between.
    private func findNames() async {
        guard let here = nav.location else { return }
        let trip = nav.phase.place
        if let near, near.trip == trip, near.at.distance(from: here) < 3000 { return }
        var raw: [String] = []
        for spot in [here] + (nav.stops + [trip].compactMap { $0 }).map({ CLLocation(latitude: $0.latitude, longitude: $0.longitude) }) {
            // ponytail: CLGeocoder still works on iOS 27, its successor gives no district names.
            guard let mark = try? await CLGeocoder().reverseGeocodeLocation(spot, preferredLocale: Locale(identifier: "id_ID")).first else { continue }
            raw += [mark.subLocality, mark.locality, mark.subAdministrativeArea, mark.thoroughfare].compactMap { $0 }
        }
        raw += nav.roadNames
        if !raw.isEmpty { near = (Array(Set(raw.map(Self.core).filter { $0.count >= 4 })), here, trip) }
    }

    /// "Kota Surabaya" and "Jalan Raya Manukan" stand in headlines as "Surabaya" and "Manukan".
    nonisolated static func core(_ name: String) -> String {
        let plain: Set<String> = ["kota", "kabupaten", "kecamatan", "kelurahan", "kec", "kec.", "kab", "kab.", "jalan", "jl", "jl.", "raya", "tol", "city", "regency"]
        return name.lowercased().split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init).filter { !plain.contains($0) }.joined(separator: " ")
    }
    nonisolated static func names(_ names: [String], in title: String) -> Bool {
        let words = " " + title.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : " " }.joined().split(separator: " ").joined(separator: " ") + " "
        return names.contains { words.contains(" \($0) ") }
    }

    /// ponytail: a word list, good for Indonesian headlines. Checked against 122 real ones on 2026-12-24.
    nonisolated static func isAboutRoads(_ title: String) -> Bool {
        let t = title.lowercased()
        return t.contains(/\b(macet|kemacetan|lalu lintas|lalin|tersendat|padat merayap|contra ?flow|one way|pengalihan arus|rekayasa arus|ditutup|penutupan jalan|kecelakaan|tabrakan|tabrak|menabrak|terguling|karambol|banjir|genangan|genangi|tergenang|terendam|longsor|pohon tumbang|ambles)\b/)
            && !t.contains(/\b(sidang|vonis|korupsi|bantuan|donasi|normalisasi|sebut|minta|santunan|anggaran|pesawat|kapal|waspadai|menjamin|pasien)\b/)
    }
}

/// Reads a news sitemap and an RSS feed: the same things under other names.
nonisolated final class NewsReader: NSObject, XMLParserDelegate {
    private var out: [RoadNews.Item] = [], part: [String: String] = [:], text = ""
    private let source: String
    private init(source: String) { self.source = source }

    static func read(_ data: Data, source: String) -> [RoadNews.Item] {
        let reader = NewsReader(source: source), parser = XMLParser(data: data)
        parser.delegate = reader
        parser.parse()
        return reader.out
    }
    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        if name == "url" || name == "item" { part = [:] }
        text = ""
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
    func parser(_ parser: XMLParser, foundCDATA block: Data) { text += String(decoding: block, as: UTF8.self) }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == "url" || name == "item" { finish() } else { part[name] = text.trimmingCharacters(in: .whitespacesAndNewlines) }
        text = ""
    }
    private func finish() {
        guard let title = part["news:title"] ?? part["title"], !title.isEmpty, let address = part["loc"] ?? part["link"], let link = URL(string: address), link.scheme == "https",
              let when = part["news:publication_date"] ?? part["pubDate"], let date = Self.date(when) else { return }
        out.append(.init(id: address, title: String(title.prefix(200)), source: source, date: date, link: link))
    }
    static func date(_ text: String) -> Date? {
        if let date = try? Date(text, strategy: .iso8601) { return date }
        let mail = DateFormatter(); mail.locale = Locale(identifier: "en_US_POSIX"); mail.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        return mail.date(from: text)
    }
}

/// The extra box on the dashboard.
struct NewsBox: View {
    let item: RoadNews.Item
    let floating: Bool
    @Environment(RoadNews.self) private var news
    var body: some View {
        HStack(spacing: 12) {
            Button { news.listOpen = true } label: {
                HStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 22)).foregroundStyle(.black)
                        .frame(width: 44, height: 44).background(Color.yellow, in: .rect(cornerRadius: 11))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(item.source) · \(NewsPage.age(item.date))").font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
                        Text(item.title).font(.system(size: 16, weight: .semibold)).lineLimit(3).minimumScaleFactor(0.85).multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(.rect)
            }
            .buttonStyle(Press()).foregroundStyle(Color.primary).accessibilityIdentifier("news").accessibilityHint("Shows all road news")
            RoundButton("Close the news", "xmark") { news.close() }
        }
        .padding(10).panel(floating: floating)
    }
}

struct NewsPage: View {
    @Environment(RoadNews.self) private var news
    var body: some View {
        SheetPage(title: "Road news") {
            ScrollView {
                LazyVStack(spacing: 8) {
                    if news.items.isEmpty { Text(news.failed ? "No connection to the news." : "No road news right now.").foregroundStyle(.secondary).padding(.top, 40) }
                    ForEach(news.items) { item in
                        Button { if let link = item.link { UIApplication.shared.open(link) } } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title).font(.system(size: 17, weight: .semibold)).multilineTextAlignment(.leading)
                                Text("\(item.source) · \(Self.age(item.date))").font(.system(size: 14)).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).padding(14).field(16)
                        }
                        .buttonStyle(Press()).foregroundStyle(Color.primary).accessibilityIdentifier("newsRow")
                    }
                }
            }
        }
        .task { await news.load() }
    }
    static func age(_ date: Date) -> String {
        let minutes = max(0, Int(Date.now.timeIntervalSince(date) / 60))
        return minutes < 1 ? "now" : minutes < 60 ? "\(minutes) min ago" : minutes < 48 * 60 ? "\(minutes / 60) h ago" : "\(minutes / 1440) days ago"
    }
}
