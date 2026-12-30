import AuthenticationServices
import CryptoKit
import UIKit

nonisolated struct Track: Equatable {
    var title: String
    var artist: String
    var art: URL?
    var duration: Double
    var uri: String? = nil
    /// Podcasts and the driver's own files cannot go to the liked songs.
    var canLike: Bool { uri?.hasPrefix("spotify:track:") == true }
    var isPodcast: Bool { uri?.hasPrefix("spotify:episode:") == true }
    /// Spotify plays the driver's own files only on the device that has them.
    var isRemote: Bool { uri?.hasPrefix("spotify:local:") == false }
}

/// A playlist, an album or an artist.
nonisolated struct Shelf: Identifiable, Equatable, Codable {
    var id: String
    var name: String
    var uri: String
    var art: URL?
    var by = ""
    var isArtist: Bool { uri.hasPrefix("spotify:artist:") }
    var isAlbum: Bool { uri.hasPrefix("spotify:album:") }
    var isLiked: Bool { uri.hasSuffix(":collection") }
    var kind: String { isLiked ? "Your songs" : isAlbum ? "Album" + (by.isEmpty ? "" : " · " + by) : isArtist ? "Artist" : "Playlist" }
    /// Daily Mixes and On Repeat, Discover Weekly, Release Radar. Spotify tells no app which these are, only the start of their ids differs.
    var isMadeForYou: Bool { id.hasPrefix("37i9dQZF1E") || id.hasPrefix("37i9dQZEVXc") || (id.hasPrefix("37i9dQZEVX") && name == "Release Radar") }
    /// The id in a link Spotify's Share gives, or in a spotify: address.
    static func playlistID(in text: String) -> String? { text.firstMatch(of: /playlist[\/:]([A-Za-z0-9]+)/).map { String($0.1) } }
}

/// What Spotify's JSON looks like. Only used to read replies.
nonisolated enum SpotifyJSON {
    struct Image: Decodable { var url: String }
    struct Named: Decodable { var name: String }
    /// One item Spotify sends broken, or empty, must not lose the whole list.
    struct Lossy<T: Decodable>: Decodable {
        var value: T?
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
    }
    struct Page<T: Decodable>: Decodable {
        var items: [Lossy<T>?]
        var next: String?
        var total: Int?
        var good: [T] { items.compactMap { $0?.value } }
    }
    struct Group: Decodable {
        var id: String, name: String, uri: String
        var images: [Image]?, artists: [Named]?, owner: Owner?
        struct Owner: Decodable { var display_name: String? }
    }
    struct Saved: Decodable { var track: Item }
    struct SavedAlbum: Decodable { var album: Group }
    struct Entry: Decodable { var item: Item }
    struct Following: Decodable {
        var artists: Artists
        struct Artists: Decodable { var items: [Lossy<Group>?]; var next: String?; var cursors: Cursors? }
        struct Cursors: Decodable { var after: String? }
    }
    struct Found: Decodable { var tracks: Page<Item>?, playlists: Page<Group>?, albums: Page<Group>?, artists: Page<Group>? }
    struct Queue: Decodable { var queue: [Lossy<Item>?] }
    struct Album: Decodable { var name: String?; var uri: String?; var images: [Image]?; var artists: [Named]? }
    struct Played: Decodable {
        var track: Item
        var context: Context?
        struct Context: Decodable { var uri: String }
    }
    /// What the songs were played from, newest first, each once. A song played on its own has none.
    static func contexts(_ plays: [Played]) -> [(uri: String, album: Album?)] {
        var seen = Set<String>()
        return Array(plays.compactMap { play -> (uri: String, album: Album?)? in
            guard let uri = play.context?.uri, seen.insert(String(uri.split(separator: ":").last ?? "")).inserted else { return nil }
            return (uri, play.track.album?.uri == uri ? play.track.album : nil)
        }.prefix(20))
    }
    struct Device: Decodable { var id: String?; var name: String; var type: String; var is_restricted: Bool? }
    struct Item: Decodable {
        var name: String
        var uri: String?
        var duration_ms: Double
        var artists: [Named]?
        var album: Album?
        var show: Show?
        var images: [Image]?
        struct Show: Decodable { var name: String; var images: [Image]? }
    }
    struct Player: Decodable { var is_playing: Bool; var progress_ms: Double?; var shuffle_state: Bool?; var item: Item?; var device: Device? }
    struct Devices: Decodable { var devices: [Device] }
    struct Token: Decodable { var access_token: String; var refresh_token: String?; var expires_in: Double; var scope: String? }
    struct Failure: Decodable {
        struct Detail: Decodable { var message: String?; var reason: String? }
        var error: Detail
    }

    /// The songs of an album come without its cover. Rows in a list need no large picture.
    static func track(_ i: Item, row: Bool = false, cover: URL? = nil) -> Track {
        let art = row ? i.album?.images.flatMap(small) ?? i.images.flatMap(small) : i.album?.images?.first ?? i.images?.first ?? i.show?.images?.first
        return Track(title: i.name, artist: i.artists?.map(\.name).joined(separator: ", ") ?? i.show?.name ?? "",
                     art: art.flatMap { URL(string: $0.url) } ?? cover, duration: i.duration_ms / 1000, uri: i.uri)
    }
    static func shelf(_ g: Group) -> Shelf {
        Shelf(id: g.id, name: g.name, uri: g.uri, art: g.images.flatMap(small).flatMap { URL(string: $0.url) }, by: g.artists?.map(\.name).joined(separator: ", ") ?? g.owner?.display_name ?? "")
    }
    static func shelf(album a: Album, uri: String) -> Shelf {
        Shelf(id: String(uri.split(separator: ":").last ?? ""), name: a.name ?? "Album", uri: uri, art: a.images.flatMap(small).flatMap { URL(string: $0.url) }, by: a.artists?.map(\.name).joined(separator: ", ") ?? "")
    }
    /// Spotify sends the largest first, mostly 640, 300 and 64 points wide.
    private static func small(_ all: [Image]) -> Image? { all.count > 1 ? all[all.count - 2] : all.first }
}

nonisolated enum PKCE {
    static func random() -> String {
        var bytes = [UInt8](repeating: 0, count: 48)
        precondition(SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess)
        return encode(Data(bytes))
    }
    static func challenge(_ verifier: String) -> String { encode(Data(SHA256.hash(data: Data(verifier.utf8)))) }
    private static func encode(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

@MainActor @Observable final class Spotify: NSObject, ASWebAuthenticationPresentationContextProviding {
    enum Problem: Error, Equatable {
        case asleep, premium, offline, loggedOut, busy(Double), oldLogin, secret, other(String)
        var text: String {
            switch self {
            case .asleep: "Spotify is not running yet"
            case .premium: "Spotify only allows this with Premium"
            case .offline: "No connection to Spotify"
            case .loggedOut: "Log in to Spotify again"
            case .busy: "Spotify asked us to slow down. Back soon"
            case .oldLogin: "Log in once more so Shotgun may read your library"
            case .secret: "Spotify does not let other apps show these songs. You can still play it."
            case .other(let s): s
            }
        }
    }

    static let redirect = "shotgun-login://callback"
    private static let libraryScopes = ["user-library-read", "user-library-modify", "user-follow-read"]
    private static let recentScope = "user-read-recently-played"

    private(set) var isLoggedIn: Bool
    private(set) var isLoggingIn = false
    private(set) var track: Track?
    private(set) var isPlaying = false
    private(set) var shuffle = false
    /// A login from before Shotgun asked for the library.
    private(set) var oldLogin = false
    /// The same for what was played last, which was asked for later. Everything else still works without it.
    private(set) var noRecent = false
    /// Trying to start the music app without leaving Shotgun.
    private(set) var isWaking = false
    private(set) var problem: Problem? { didSet { if problem != nil { problemAt = .now } } }
    @ObservationIgnored private var problemAt = Date.distantPast
    /// Name of the speaker or computer that is playing, when it is not a phone.
    private(set) var elsewhere: String?
    private var progress = 0.0
    private var progressAt = Date.now

    @ObservationIgnored let settings: Settings
    @ObservationIgnored private var access: (token: String, until: Date)?
    @ObservationIgnored private var renewing: Task<String, Error>?
    @ObservationIgnored private var session: ASWebAuthenticationSession?
    /// Goes up with each command, so a reply that was already on its way cannot undo the button press on screen.
    @ObservationIgnored private var command = 0
    /// Spotify asked for silence until then.
    @ObservationIgnored private var quiet = Date.distantPast
    /// The keys of iOS, where there are some.
    @ObservationIgnored var keys: SystemMedia?
    /// Another login, or none: what was read belongs to someone else.
    @ObservationIgnored var accountChanged: () -> Void = {}

    @ObservationIgnored private let accounts: String
    @ObservationIgnored private let api: String
    @ObservationIgnored private let site: String

    init(settings: Settings) {
        self.settings = settings
        var accounts = "https://accounts.spotify.com", api = "https://api.spotify.com/v1", site = "https://open.spotify.com"
        #if DEBUG
        // The end-to-end tests point this at e2e/fake_spotify.py.
        if let base = ProcessInfo.processInfo.environment["SPOTIFY_BASE"] { accounts = base; api = base + "/v1"; site = base }
        #endif
        self.accounts = accounts; self.api = api; self.site = site
        isLoggedIn = Keychain.get("spotifyRefresh") != nil
    }

    func position(at now: Date) -> Double {
        min(track?.duration ?? 0, max(0, progress + (isPlaying ? now.timeIntervalSince(progressAt) : 0)))
    }

    // MARK: Login

    func logIn() async {
        let id = settings.spotifyClientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, !isLoggingIn else { return }
        isLoggingIn = true
        defer { isLoggingIn = false }
        let verifier = PKCE.random(), state = PKCE.random()
        var url = URLComponents(string: accounts + "/authorize")!
        url.queryItems = ["client_id": id, "response_type": "code", "redirect_uri": Self.redirect, "state": state,
                          "code_challenge_method": "S256", "code_challenge": PKCE.challenge(verifier),
                          "scope": "user-read-playback-state user-modify-playback-state user-read-currently-playing playlist-read-private playlist-read-collaborative " + (Self.libraryScopes + [Self.recentScope]).joined(separator: " ")]
            .map { URLQueryItem(name: $0.key, value: $0.value) }
        do {
            let back = try await browser(url.url!)
            let reply = Dictionary((URLComponents(url: back, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") }) { $1 }
            guard reply["state"] == state else { throw Problem.other("The login answer did not match. Try again") }
            guard let code = reply["code"] else { throw Problem.other("Spotify did not allow the login") }
            oldLogin = false; noRecent = false
            try await token(["grant_type": "authorization_code", "code": code, "redirect_uri": Self.redirect, "client_id": id, "code_verifier": verifier])
            isLoggedIn = true
            problem = nil
            accountChanged()
            _ = await refresh()
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            return
        } catch {
            problem = error as? Problem ?? .offline
        }
    }

    func logOut() {
        Keychain.set("", "spotifyRefresh")
        access = nil; isLoggedIn = false; track = nil; isPlaying = false; elsewhere = nil; problem = nil; oldLogin = false; noRecent = false
        command += 1
        accountChanged()
    }

    private func browser(_ url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { done in
            let s = ASWebAuthenticationSession(url: url, callbackURLScheme: "shotgun-login") { back, error in
                if let back { done.resume(returning: back) } else { done.resume(throwing: error ?? Problem.offline) }
            }
            s.presentationContextProvider = self
            session = s
            s.start()
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
    }

    @discardableResult
    private func token(_ form: [String: String]) async throws -> String {
        var request = URLRequest(url: URL(string: accounts + "/api/token")!, timeoutInterval: 12)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let safe = CharacterSet.alphanumerics.union(.init(charactersIn: "-._~"))
        request.httpBody = Data(form.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: safe) ?? "")" }.joined(separator: "&").utf8)
        let (data, response) = try await load(request)
        if (400..<500).contains(response.statusCode), response.statusCode != 429 { throw Problem.loggedOut }
        guard response.statusCode == 200, let t = try? JSONDecoder().decode(SpotifyJSON.Token.self, from: data) else { throw Problem.offline }
        // Logged out while this was on its way: do not log in again behind the user's back.
        if let sent = form["refresh_token"], Keychain.get("spotifyRefresh") != sent { throw Problem.loggedOut }
        if let refresh = t.refresh_token { Keychain.set(refresh, "spotifyRefresh") }
        if let scope = t.scope {
            let granted = Set(scope.split(separator: " ").map(String.init))
            oldLogin = !Set(Self.libraryScopes).isSubset(of: granted)
            noRecent = !granted.contains(Self.recentScope)
        }
        access = (t.access_token, Date.now.addingTimeInterval(t.expires_in - 60))
        return t.access_token
    }

    /// Several requests can need a new token at once. They share one renewal.
    private func validToken() async throws -> String {
        if let access, access.until > .now { return access.token }
        if let renewing { return try await renewing.value }
        guard let refresh = Keychain.get("spotifyRefresh") else { throw Problem.loggedOut }
        let id = settings.spotifyClientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let job = Task { try await token(["grant_type": "refresh_token", "refresh_token": refresh, "client_id": id]) }
        renewing = job
        defer { renewing = nil }
        return try await job.value
    }

    // MARK: Requests

    private func load(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard let (data, response) = try? await URLSession.shared.data(for: request), let http = response as? HTTPURLResponse else { throw Problem.offline }
        return (data, http)
    }

    func send(_ method: String, _ path: String, _ query: [String: String] = [:], body: [String: Any]? = nil) async throws -> Data {
        if quiet > .now { throw Problem.busy(quiet.timeIntervalSinceNow) }
        for attempt in 0...1 {
            var url = URLComponents(string: api + path)!
            if !query.isEmpty {
                url.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
                // Servers read a plus sign as a space.
                url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            }
            var request = URLRequest(url: url.url!, timeoutInterval: 12)
            request.httpMethod = method
            request.setValue("Bearer " + (try await validToken()), forHTTPHeaderField: "Authorization")
            if method != "GET" {
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONSerialization.data(withJSONObject: body ?? [:])
            }
            let (data, response) = try await load(request)
            let why = try? JSONDecoder().decode(SpotifyJSON.Failure.self, from: data).error
            switch response.statusCode {
            case 200..<300: return data
            case 401 where attempt == 0: access = nil
            case 401: throw Problem.loggedOut
            case 403 where why?.reason == "PREMIUM_REQUIRED": throw Problem.premium
            case 403 where path == "/me/player/recently-played": noRecent = true; throw Problem.oldLogin
            case 403 where ["/me/tracks", "/me/albums", "/me/library", "/me/following"].contains { path.hasPrefix($0) }: oldLogin = true; throw Problem.oldLogin
            case 403 where path.hasPrefix("/playlists/"), 404 where path.hasPrefix("/playlists/"): throw Problem.secret
            case 404 where method != "GET": throw Problem.asleep
            case 429:
                let wait = max(1, Double(response.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 30)
                quiet = .now.addingTimeInterval(wait)
                throw Problem.busy(wait)
            default: throw Problem.other(why?.message ?? "Spotify error \(response.statusCode)")
            }
        }
        throw Problem.loggedOut
    }

    /// Name and cover of a public playlist, also of those Spotify makes, which the Web API hides. Needs no login.
    func card(playlist id: String) async -> Shelf? {
        var url = URLComponents(string: site + "/oembed")!
        url.queryItems = [URLQueryItem(name: "url", value: "https://open.spotify.com/playlist/" + id)]
        struct Card: Decodable { var title: String; var thumbnail_url: String? }
        guard let (data, response) = try? await load(URLRequest(url: url.url!, timeoutInterval: 12)), response.statusCode == 200,
              let card = try? JSONDecoder().decode(Card.self, from: data) else { return nil }
        return Shelf(id: id, name: card.title, uri: "spotify:playlist:" + id, art: card.thumbnail_url.flatMap { URL(string: $0) }, by: id.hasPrefix("37i9") ? "Spotify" : "")
    }

    func handle(_ error: Error) {
        guard !Task.isCancelled else { return }
        let p = error as? Problem ?? .offline
        if p == .loggedOut {
            // Already logged out on purpose: nothing to report.
            guard isLoggedIn else { return }
            logOut()
        }
        problem = p
    }

    // MARK: State

    /// Seconds to wait before the next look.
    func refresh() async -> Double {
        guard isLoggedIn else { return 5 }
        let mine = command
        do {
            let data = try await send("GET", "/me/player")
            guard mine == command, !Task.isCancelled else { return 1 }
            guard !data.isEmpty, let p = try? JSONDecoder().decode(SpotifyJSON.Player.self, from: data) else {
                // 204: nothing is playing anywhere. Keep the last song on screen, the play button wakes it.
                isPlaying = false; elsewhere = nil
                problem = track == nil || problem == .asleep ? .asleep : nil
                return 6
            }
            // Leave time to read it. The next look would wipe it at once.
            if problem != .premium || Date.now.timeIntervalSince(problemAt) > 6 { problem = nil }
            track = p.item.map { SpotifyJSON.track($0) }
            isPlaying = p.is_playing
            shuffle = p.shuffle_state ?? false
            elsewhere = p.device.flatMap { $0.type.lowercased() == "smartphone" ? nil : $0.name }
            progress = (p.progress_ms ?? 0) / 1000
            progressAt = .now
            let left = (track?.duration ?? 0) - progress
            return isPlaying ? max(1, min(5, left + 0.7)) : 6
        } catch {
            guard !Task.isCancelled else { return 1 }
            handle(error)
            if case .busy(let wait) = error as? Problem { return wait }
            return 8
        }
    }

    // MARK: Buttons

    func playPause() async {
        let start = !isPlaying
        progress = position(at: .now); progressAt = .now
        isPlaying = start
        await run { start ? try await self.onPhone("PUT", "/me/player/play", waking: true) : try await self.quietly("PUT", "/me/player/pause") }
    }
    func next() async { await run { try await self.quietly("POST", "/me/player/next") } }
    func previous() async {
        // Like a car stereo: first press goes to the start of the song.
        if position(at: .now) > 4 { await seek(to: 0) } else { await run { try await self.quietly("POST", "/me/player/previous") } }
    }
    /// Returns what went wrong.
    @discardableResult func seek(to time: Double) async -> Problem? {
        progress = time; progressAt = .now
        return await run { _ = try await self.send("PUT", "/me/player/seek", ["position_ms": String(Int(time * 1000))]) }
    }
    func toggleShuffle() async {
        shuffle.toggle()
        let on = shuffle
        await run { _ = try await self.send("PUT", "/me/player/shuffle", ["state": on ? "true" : "false"]) }
    }
    /// Starts something from the library. Returns what went wrong.
    func start(_ body: [String: Any], shuffled: Bool = false) async -> Problem? {
        await run {
            if shuffled {
                try await self.onPhone("PUT", "/me/player/shuffle", ["state": "true"], waking: true)
                self.shuffle = true
            }
            try await self.onPhone("PUT", "/me/player/play", body: body, waking: true)
        }
    }
    func moveHere() async {
        await run {
            guard let phone = try await self.phone() else { throw Problem.asleep }
            _ = try await self.send("PUT", "/me/player", body: ["device_ids": [phone], "play": true])
        }
    }

    private func quietly(_ method: String, _ path: String) async throws { _ = try await send(method, path) }

    /// Spotify can be open but idle: then it needs the name of the phone.
    func onPhone(_ method: String, _ path: String, _ query: [String: String] = [:], body: [String: Any]? = nil, waking: Bool = false) async throws {
        do { _ = try await send(method, path, query, body: body) }
        catch Problem.asleep {
            var phone = try await phone()
            if phone == nil, waking { phone = await wake() }
            guard let phone else { throw Problem.asleep }
            _ = try await send(method, path, query.merging(["device_id": phone]) { $1 }, body: body)
        }
    }

    /// The play key of iOS starts the music app used last. When that was Spotify, its phone shows up after a moment.
    private func wake() async -> String? {
        // Another app plays: the key would do nothing, and pausing would stop that app.
        guard let keys, !keys.isPlaying(), !isWaking else { return nil }
        isWaking = true
        defer { isWaking = false }
        keys.send(.play)
        for _ in 0..<5 {
            try? await Task.sleep(for: .milliseconds(800))
            if let found = try? await phone() { return found }
        }
        keys.send(.pause)
        return nil
    }

    private func phone() async throws -> String? {
        let all = try JSONDecoder().decode(SpotifyJSON.Devices.self, from: await send("GET", "/me/player/devices")).devices
        return all.first { $0.type.lowercased() == "smartphone" && $0.is_restricted != true }?.id
    }

    @discardableResult private func run(_ action: () async throws -> Void) async -> Problem? {
        command += 1
        let mine = command
        do {
            try await action()
            problem = nil
            // Spotify needs a moment before it reports the new state.
            try await Task.sleep(for: .milliseconds(600))
            if mine == command { _ = await refresh() }
            return nil
        } catch {
            if mine == command, error as? Problem == .asleep { isPlaying = false }
            handle(error)
            return error as? Problem ?? .offline
        }
    }
}
