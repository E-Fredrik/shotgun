import Foundation

/// A list that loads its next page when the end of it comes on screen.
@Observable final class Lane<Item> {
    /// next: where the page after this one starts, nil at the end.
    typealias Page = (items: [Item], next: String?, total: Int?)
    private(set) var items: [Item] = []
    private(set) var trouble: Spotify.Problem?
    private(set) var total = 0
    /// Goes up with every answer and every fresh start. An answer from before does not count any more.
    private(set) var turn = 0
    private var at: String? = ""
    private var job: Task<Void, Never>?
    @ObservationIgnored private let ask: (String) async throws -> Page

    init(ask: @escaping (String) async throws -> Page) { self.ask = ask }

    var hasMore: Bool { at != nil }

    /// Goes on when the page that asked is gone, so a quick look at another tab does not start it over.
    func more() {
        guard job == nil, trouble == nil, let at else { return }
        let mine = turn
        job = Task {
            do {
                let page = try await ask(at)
                guard mine == turn else { return }
                items = at.isEmpty ? page.items : items + page.items
                total = page.total ?? items.count
                self.at = page.next
            } catch {
                guard mine == turn else { return }
                trouble = error as? Spotify.Problem ?? .offline
            }
            job = nil
            turn += 1
        }
    }
    func again() { trouble = nil; more() }
    /// From the start. The old songs stay until the new ones are there.
    func reload() { job?.cancel(); job = nil; turn += 1; at = ""; trouble = nil; more() }
    /// For a pull at the top. The wheel of iOS can turn forever when it is told to stop while the finger still pulls.
    func refresh() async {
        reload()
        await job?.value
        try? await Task.sleep(for: .milliseconds(600))
    }
    func clear() { job?.cancel(); job = nil; turn += 1; at = ""; trouble = nil; items = [] }
}

/// The driver's Spotify: lists, search, likes, and what happens on a tap.
@Observable final class Library {
    enum Screen { case playing, library, connect }
    enum Tab: String, CaseIterable {
        case playlists = "Playlists", liked = "Liked Songs", albums = "Albums", artists = "Artists", queue = "Queue"
        /// A login from before may still read the others.
        var needsNewLogin: Bool { [.liked, .albums, .artists].contains(self) }
    }
    struct Found { var songs: [Track], shelves: [(name: String, all: [Shelf])] }
    struct Opened { var shelf: Shelf, songs: Lane<Track> }

    var screen = Screen.playing
    var tab = Tab.playlists
    var text = ""
    private(set) var opened: Opened?
    private(set) var likes: [String: Bool] = [:]
    /// What went wrong with the last tap.
    private(set) var trouble: Spotify.Problem?
    private(set) var note: String?

    @ObservationIgnored let spotify: Spotify
    @ObservationIgnored private var unknown = Set<String>()
    @ObservationIgnored private var asking: Task<Void, Never>?
    @ObservationIgnored private var sending = Set<String>()
    @ObservationIgnored private var likedIsOld = false
    @ObservationIgnored private var taps = 0
    @ObservationIgnored private var notes = 0

    init(spotify: Spotify) {
        self.spotify = spotify
        spotify.accountChanged = { [weak self] in self?.forget() }
    }

    // MARK: Lists

    @ObservationIgnored private(set) lazy var playlists = Lane<Shelf> { [unowned self] in try await page("/me/playlists", at: $0, SpotifyJSON.shelf) }
    @ObservationIgnored private(set) lazy var albums = Lane<Shelf> { [unowned self] in try await page("/me/albums", at: $0) { (row: SpotifyJSON.SavedAlbum) in SpotifyJSON.shelf(row.album) } }
    @ObservationIgnored private(set) lazy var artists = Lane<Shelf> { [unowned self] in
        let all: SpotifyJSON.Following = try await get("/me/following", ["type": "artist", "limit": "50"].merging($0.isEmpty ? [:] : ["after": $0]) { $1 })
        return (all.artists.items.compactMap { $0?.value }.map(SpotifyJSON.shelf), all.artists.next == nil ? nil : all.artists.cursors?.after, nil)
    }
    @ObservationIgnored private(set) lazy var liked = Lane<Track> { [unowned self] in
        let page = try await page("/me/tracks", at: $0) { (row: SpotifyJSON.Saved) in SpotifyJSON.track(row.track, row: true) }
        for uri in page.items.compactMap(\.uri) where !sending.contains(uri) { likes[uri] = true }
        return page
    }
    @ObservationIgnored private(set) lazy var queue = Lane<Track> { [unowned self] _ in
        let all: SpotifyJSON.Queue = try await get("/me/player/queue")
        let songs = all.queue.compactMap { $0?.value }.map { SpotifyJSON.track($0, row: true) }
        know(songs)
        return (songs, nil, nil)
    }
    @ObservationIgnored private(set) lazy var search = Lane<Found> { [unowned self] _ in
        let all: SpotifyJSON.Found = try await get("/search", ["q": String(words.prefix(250)), "type": "track,playlist,album,artist", "limit": "10"])
        let songs = (all.tracks?.good ?? []).map { SpotifyJSON.track($0, row: true) }
        know(songs)
        let shelves = [("Playlists", all.playlists), ("Albums", all.albums), ("Artists", all.artists)].map { (name: $0, all: ($1?.good ?? []).map(SpotifyJSON.shelf)) }.filter { !$0.all.isEmpty }
        return (songs.isEmpty && shelves.isEmpty ? [] : [Found(songs: songs, shelves: shelves)], nil, nil)
    }
    var words: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    func open(_ shelf: Shelf) {
        opened = Opened(shelf: shelf, songs: Lane { [unowned self] in
            let page = shelf.isAlbum
                ? try await page("/albums/\(shelf.id)/tracks", at: $0) { SpotifyJSON.track($0, row: true, cover: shelf.art) }
                : try await page("/playlists/\(shelf.id)/items", at: $0, size: 100) { (row: SpotifyJSON.Entry) in SpotifyJSON.track(row.item, row: true) }
            know(page.items)
            return page
        })
    }
    func close() { opened = nil }

    /// The queue changes with every song, the liked songs with every heart.
    func enter() {
        if tab == .queue { queue.reload() }
        if tab == .liked, likedIsOld { likedIsOld = false; liked.reload() }
    }

    private func forget() {
        asking?.cancel(); asking = nil
        likes = [:]; unknown = []; opened = nil; text = ""; trouble = nil; note = nil; likedIsOld = false
        playlists.clear(); albums.clear(); artists.clear(); liked.clear(); queue.clear(); search.clear()
    }

    private func page<Row: Decodable, Item>(_ path: String, at: String, size: Int = 50, _ read: (Row) -> Item) async throws -> Lane<Item>.Page {
        let page: SpotifyJSON.Page<Row> = try await get(path, ["limit": "\(size)", "offset": at.isEmpty ? "0" : at])
        return (page.good.map(read), page.next == nil || page.items.isEmpty ? nil : String((Int(at) ?? 0) + page.items.count), page.total)
    }

    private func get<T: Decodable>(_ path: String, _ query: [String: String] = [:]) async throws -> T {
        do {
            let data = try await spotify.send("GET", path, query)
            guard let read = try? JSONDecoder().decode(T.self, from: data) else { throw Spotify.Problem.other("Spotify gave an answer Shotgun does not understand") }
            return read
        } catch Spotify.Problem.loggedOut {
            spotify.handle(Spotify.Problem.loggedOut)
            throw Spotify.Problem.loggedOut
        }
    }

    // MARK: Playing

    func play(_ shelf: Shelf, shuffled: Bool = false) { start(["context_uri": shelf.uri], shuffled: shuffled) }

    /// The song and what follows it. Spotify has no address for the liked songs, the queue or a search: those go as a list, 50 at most.
    func play(_ songs: [Track], from n: Int, in shelf: Shelf?) {
        guard let uri = songs[n].uri else { return }
        if let shelf { start(["context_uri": shelf.uri, "offset": ["uri": uri]]) } else if songs[n].isRemote { start(uris: songs[n...]) }
    }

    /// Only 50 fit, so they come from the pages loaded so far and from another place in the list.
    func shuffleLiked() {
        let size = liked.total, known = liked.items
        Task {
            var all = known
            if size > known.count, let more = try? await page("/me/tracks", at: String(Int.random(in: known.count...max(known.count, size - 50))), { (row: SpotifyJSON.Saved) in SpotifyJSON.track(row.track) }) { all += more.items }
            start(uris: all.shuffled()[...], shuffled: true)
        }
    }

    private func start(uris songs: ArraySlice<Track>, shuffled: Bool = false) {
        let uris = songs.filter(\.isRemote).compactMap(\.uri).prefix(50)
        if !uris.isEmpty { start(["uris": Array(uris)], shuffled: shuffled) }
    }

    private func start(_ body: [String: Any], shuffled: Bool = false) {
        taps += 1
        let mine = taps
        trouble = nil
        Task {
            let problem = await spotify.start(body, shuffled: shuffled)
            guard mine == taps else { return }
            if let problem { fail(problem) } else if tab == .queue { queue.reload() }
        }
    }

    func add(_ song: Track) {
        guard song.isRemote, let uri = song.uri else { return }
        Task {
            do {
                try await spotify.onPhone("POST", "/me/player/queue", ["uri": uri])
                say("Added to the queue")
                if tab == .queue { queue.reload() }
            } catch { spotify.handle(error); fail(error) }
        }
    }

    private func say(_ words: String) {
        notes += 1
        let mine = notes
        note = words
        Task { try? await Task.sleep(for: .seconds(2.5)); if mine == notes { note = nil } }
    }

    /// Spotify plays again, wherever that was started.
    func woke() { if trouble == .asleep { trouble = nil } }

    private func fail(_ error: Error) {
        let problem = error as? Spotify.Problem ?? .offline
        trouble = problem
        // A sleeping Spotify stays on screen, with the button that helps.
        if problem != .asleep { Task { try? await Task.sleep(for: .seconds(6)); if trouble == problem { trouble = nil } } }
    }

    // MARK: Likes

    /// Asks which of these songs are liked, a moment later, so that songs that show up together go together.
    func know(_ songs: [Track]) {
        guard spotify.isLoggedIn, !spotify.oldLogin else { return }
        unknown.formUnion(songs.filter { $0.canLike && likes[$0.uri!] == nil }.compactMap(\.uri))
        guard !unknown.isEmpty, asking == nil else { return }
        asking = Task {
            try? await Task.sleep(for: .milliseconds(100))
            while !Task.isCancelled, !unknown.isEmpty, !spotify.oldLogin {
                let some = Array(unknown.prefix(40))
                do {
                    let answers: [Bool] = try await get("/me/library/contains", ["uris": some.joined(separator: ",")])
                    guard !Task.isCancelled else { return }
                    // A heart tapped in the meantime knows better.
                    for (uri, on) in zip(some, answers) where likes[uri] == nil { likes[uri] = on }
                    unknown.subtract(some)
                } catch Spotify.Problem.offline { try? await Task.sleep(for: .seconds(10)) }
                catch Spotify.Problem.busy(let wait) { try? await Task.sleep(for: .seconds(wait)) }
                catch { unknown = [] }
            }
            if !Task.isCancelled { asking = nil }
        }
    }

    func toggleLike(_ song: Track) {
        guard song.canLike, let uri = song.uri else { return }
        var saved = likes[uri] ?? false
        likes[uri] = !saved
        // The request on its way looks at the heart again when it is done.
        guard sending.insert(uri).inserted else { return }
        Task {
            defer { sending.remove(uri) }
            while let want = likes[uri], want != saved {
                do {
                    _ = try await spotify.send(want ? "PUT" : "DELETE", "/me/library", ["uris": uri])
                    saved = want
                    likedIsOld = true
                } catch {
                    if likes[uri] != nil { likes[uri] = saved }
                    spotify.handle(error); fail(error)
                }
            }
        }
    }
}
