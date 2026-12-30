import SwiftUI

/// The words of a song, from LRCLIB: free, no key, no login.
nonisolated struct Lyrics: Equatable {
    struct Line: Equatable { var at: Double; var text: String }
    /// With times, so the line being sung is known. Empty when only the plain words are there.
    var lines: [Line] = []
    var plain = ""

    struct Reply: Decodable { var duration: Double?; var instrumental: Bool?; var plainLyrics: String?; var syncedLyrics: String? }

    init?(_ reply: Reply) {
        lines = Self.parse(reply.syncedLyrics ?? "")
        plain = (reply.plainLyrics ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if lines.isEmpty, plain.isEmpty { return nil }
    }

    /// "[01:02.50]Some words". A line that is sung twice can have two times in front.
    static func parse(_ text: String) -> [Line] {
        text.split(whereSeparator: \.isNewline).flatMap { row -> [Line] in
            var rest = row[...], times: [Double] = []
            while let hit = rest.prefixMatch(of: /\s*\[(\d+):(\d+(?:\.\d+)?)\]/) {
                if let min = Double(hit.1), let sec = Double(hit.2) { times.append(min * 60 + sec) }
                rest = rest[hit.range.upperBound...]
            }
            let words = rest.trimmingCharacters(in: .whitespaces)
            return times.map { Line(at: $0, text: words) }
        }
        .sorted { $0.at < $1.at }
    }

    /// The line being sung. Nil before the first one.
    func line(at time: Double) -> Int? { lines.lastIndex { $0.at <= time } }

    /// Of several recordings the one as long as this song: the words of a remix come at other times.
    static func best(of all: [Reply], for duration: Double) -> Lyrics? {
        func off(_ r: Reply) -> Double { abs((r.duration ?? 0) - duration) }
        let near = all.filter { duration <= 0 || off($0) <= 3 }.sorted { off($0) < off($1) }
        if let timed = near.lazy.compactMap(Lyrics.init).first(where: { !$0.lines.isEmpty }) { return timed }
        // Without times any recording has the right words.
        guard var words = (near + all).lazy.compactMap(Lyrics.init).first(where: { !$0.plain.isEmpty }) else { return nil }
        words.lines = []
        return words
    }

    enum Answer: Equatable { case found(Lyrics), instrumental, none, offline }

    static func ask(for track: Track) async -> Answer {
        var base = "https://lrclib.net"
        #if DEBUG
        if let fake = ProcessInfo.processInfo.environment["LYRICS_BASE"] { base = fake }
        #endif
        /// Nil: no answer. Empty data: the service does not know the song.
        func get(_ path: String, _ query: [String: String]) async -> Data? {
            var link = URLComponents(string: base + path)!
            link.queryItems = query.map { URLQueryItem(name: $0, value: $1) }
            // A plus sign means a space there.
            link.percentEncodedQuery = link.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            guard let (data, response) = try? await URLSession.shared.data(for: URLRequest(url: link.url!, timeoutInterval: 15)) else { return nil }
            switch (response as? HTTPURLResponse)?.statusCode { case 200: return data; case 404, 400: return Data(); default: return nil }
        }
        var exact = ["track_name": track.title, "artist_name": track.artist]
        if track.duration > 0 { exact["duration"] = String(Int(track.duration.rounded())) }
        guard let first = await get("/api/get", exact) else { return .offline }
        let hit = try? JSONDecoder().decode(Reply.self, from: first)
        if hit?.instrumental == true { return .instrumental }
        if let words = hit.flatMap(Lyrics.init), !words.lines.isEmpty { return .found(words) }
        // Spotify writes "Words (feat. Zara Larsson)" and all artists, others only "Words" and the first one.
        let title = track.title.replacing(/\s*[(\[].*$|\s+-\s.*$/, with: ""), artist = track.artist.components(separatedBy: ", ")[0]
        let more = await get("/api/search", ["track_name": title.isEmpty ? track.title : title, "artist_name": artist])
        let all = more.flatMap { try? JSONDecoder().decode([Reply].self, from: $0) } ?? []
        if let words = best(of: [hit].compactMap { $0 } + all, for: track.duration) { return .found(words) }
        return more == nil ? .offline : .none
    }
}

/// The words in place of the cover. The line being sung is bright and stays in the middle.
struct LyricsView: View {
    let track: Track
    @Environment(Player.self) private var player
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var answer: Lyrics.Answer?
    @State private var line: Int?
    /// A finger moved the words. They come back to the song a moment later.
    @State private var movedAt = Date.distantPast
    @State private var following = true
    /// Why a tap on a line did not jump there.
    @State private var trouble: String?
    private struct Song: Equatable { var title: String, artist: String, seconds: Int }

    var body: some View {
        Group {
            switch answer {
            case .found(let words): text(words)
            case .instrumental: note("No words, only music")
            case .some(.none): note("No lyrics found for this song")
            case .offline: note("No connection. Lyrics come when it is back.")
            case nil: ProgressView().controlSize(.large).tint(.white).accessibilityLabel("Loading lyrics")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: Song(title: track.title, artist: track.artist, seconds: Int(track.duration))) {
            answer = nil; line = nil; movedAt = .distantPast
            while !Task.isCancelled {
                let new = await Lyrics.ask(for: track)
                guard !Task.isCancelled else { return }
                answer = new
                guard new == .offline else { break }
                try? await Task.sleep(for: .seconds(8))
            }
            guard case .found(let words) = answer, !words.lines.isEmpty else { return }
            while !Task.isCancelled {
                let now = words.line(at: player.position(at: .now) + 0.2), free = Date.now.timeIntervalSince(movedAt) > 4
                if now != line { line = now }
                if free != following { following = free }
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 22, weight: .semibold)).foregroundStyle(.primary.opacity(0.76)).multilineTextAlignment(.center).accessibilityIdentifier("lyrics-note")
    }

    private func text(_ words: Lyrics) -> some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if words.lines.isEmpty { Text(words.plain).font(.system(size: 22, weight: .semibold)).lineSpacing(6).accessibilityIdentifier("lyrics-plain") }
                    ForEach(words.lines.indices, id: \.self) { i in
                        Button { jump(to: words.lines[i], at: i) } label: {
                            Text(words.lines[i].text.isEmpty ? "♪" : words.lines[i].text).font(.system(size: 26, weight: .bold)).multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                        }
                        .buttonStyle(Press()).opacity(i == line ? 1 : 0.38).id(i).accessibilityHint("Plays from here")
                            .accessibilityIdentifier(i == line ? "lyrics-now" : "lyrics-line")
                    }
                    Text("Lyrics from LRCLIB").font(.system(size: 13, weight: .medium)).opacity(0.6)
                }
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 60)
            }
            .scrollIndicators(.hidden)
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.16), .init(color: .black, location: 0.84), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
            .onScrollPhaseChange { _, phase in if phase == .interacting || phase == .decelerating { movedAt = .now; following = false } }
            .animation(calm ? nil : .easeOut(duration: 0.25), value: line)
            .onChange(of: line, initial: true) { centre(scroll) }
            .onChange(of: following) { centre(scroll) }
            .overlay(alignment: .bottom) { if let trouble { Text(trouble).font(.system(size: 17, weight: .semibold)).padding(.horizontal, 16).padding(.vertical, 10).glass(20, strong: true).accessibilityIdentifier("lyrics-trouble") } }
            .task(id: trouble) { if trouble != nil { try? await Task.sleep(for: .seconds(4)); if !Task.isCancelled { trouble = nil } } }
        }
    }
    private func jump(to words: Lyrics.Line, at i: Int) {
        line = i; movedAt = .distantPast; following = true
        Task { trouble = await player.seek(to: words.at) }
    }
    private func centre(_ scroll: ScrollViewProxy) {
        guard following else { return }
        withAnimation(calm ? nil : .easeInOut(duration: 0.4)) { scroll.scrollTo(line ?? 0, anchor: .center) }
    }
}
