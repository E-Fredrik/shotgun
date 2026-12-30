import Foundation

/// Friends and their seasons, on Firebase through its web addresses. What is allowed stands in `firebase/firestore.rules`.
/// Nothing is sent before the driver joins.
@MainActor @Observable final class Friends {
    struct Me: Codable, Equatable { var uid: String, name: String, car: String, code: String }
    struct Request: Identifiable, Equatable { var id: String, name: String }
    enum Problem: Error { case offline, refused(Int) }

    private(set) var me: Me? { didSet { UserDefaults.standard.set(try? JSONEncoder().encode(me), forKey: "rankMe") } }
    private(set) var others: [Racer] = []
    private(set) var requests: [Request] = []
    private(set) var note: String?
    private(set) var busy = false
    @ObservationIgnored private var token: (id: String, until: Date)?
    @ObservationIgnored private var sent: Season?
    @ObservationIgnored private let settings: Settings

    /// They name the project and are no secrets.
    nonisolated static let project = "shotgun-drive-4ce049", key = "AIzaSyAYph6bY_niB7EzHObl_NubVBnYpW8eIME"
    private let root = "projects/\(Friends.project)/databases/(default)/documents"

    init(settings: Settings) {
        self.settings = settings
        me = UserDefaults.standard.data(forKey: "rankMe").flatMap { try? JSONDecoder().decode(Me.self, from: $0) }
    }

    // MARK: Buttons

    func join(name: String, car: String) async {
        await run {
            let uid = try await signIn(), season = season
            for turn in 0... {
                let code = DriveScore.newCode()
                do {
                    try await commit([["update": doc("codes/\(code)", ["uid": uid]), "currentDocument": ["exists": false]], ["update": doc("players/\(uid)", player(name, car, code, season))]])
                    me = Me(uid: uid, name: name, car: car, code: code); sent = season
                    break
                } catch Problem.refused(409) where turn < 2 { continue }
            }
            try await fetch()
        }
    }
    func rename(name: String, car: String) async { guard var new = me else { return }; new.name = name; new.car = car; await run { try await publish(new); me = new } }

    func invite(_ text: String) async {
        guard let me else { return }
        guard let code = DriveScore.readCode(text) else { note = "A code has 8 letters and numbers"; return }
        await run {
            guard let owner = try await maybe("/codes/\(code)"), let uid = Self.plain(owner)["uid"] as? String else { note = "Nobody has this code"; return }
            if uid == me.uid { note = "That is your own code"; return }
            if others.contains(where: { $0.id == uid }) { note = "You are friends already"; return }
            // Asked by them before: a yes is enough.
            if requests.contains(where: { $0.id == uid }) { try await sayYes(uid); try await fetch(); return }
            try await commit([["update": doc("players/\(uid)/requests/\(me.uid)", ["name": me.name])]])
            note = "Asked. You see each other when they accept"
        }
    }
    func accept(_ r: Request) async { await run { try await sayYes(r.id); try await fetch() } }
    func decline(_ r: Request) async { await run { try await commit([gone("players/\(try mine())/requests/\(r.id)")]); requests.removeAll { $0.id == r.id } } }
    func remove(_ r: Racer) async { await run { let uid = try mine(); try await commit([gone("players/\(uid)/friends/\(r.id)"), gone("players/\(r.id)/friends/\(uid)")]); others.removeAll { $0.id == r.id } } }

    /// Takes everything off the server.
    func leave() async {
        guard let me else { return }
        await run {
            let friends = try await list("friends"), asked = try await list("requests")
            try await commit([gone("codes/\(me.code)"), gone("players/\(me.uid)")] + friends.flatMap { [gone("players/\(me.uid)/friends/\($0.id)"), gone("players/\($0.id)/friends/\(me.uid)")] } + asked.map { gone("players/\(me.uid)/requests/\($0.id)") })
            self.me = nil; others = []; requests = []; sent = nil; token = nil; Keychain.set("", "rankRefresh")
        }
    }

    // MARK: By itself

    var season: Season { Season.of(settings.trips, at: .now) }
    /// Runs while the app is on screen. New points go out every few minutes.
    func watch() async {
        while !Task.isCancelled {
            if let me, season != sent { let now = season; if (try? await publish(me)) != nil { sent = now } }
            try? await Task.sleep(for: .seconds(300))
        }
    }
    func refresh() async { if let me { await run { try await publish(me); try await fetch() } } }

    private func run(_ work: () async throws -> Void) async {
        // One after the other: a tap while the list still loads must not get lost.
        while busy { try? await Task.sleep(for: .milliseconds(100)); if Task.isCancelled { return } }
        busy = true; note = nil
        defer { busy = false }
        do { try await work() }
        catch Problem.refused(let code) { note = code == 429 ? "Too many requests. Try again later" : "The server did not accept that (\(code))" }
        catch { note = "No connection to your friends" }
    }
    private func fetch() async throws {
        let friends = try await list("friends")
        requests = try await list("requests").map { Request(id: $0.id, name: String(($0.data["name"] as? String ?? "?").prefix(24))) }
        var found: [Racer] = []
        for f in friends {
            // Somebody who left is still in the list, but can not be read any more.
            guard let p = try await maybe("/players/\(f.id)").map(Self.plain) else { continue }
            func n(_ key: String) -> Int { p[key] as? Int ?? 0 }
            found.append(Racer(id: f.id, name: String((p["name"] as? String ?? "?").prefix(24)), car: String((p["car"] as? String ?? "").prefix(30)), season: Season(month: p["month"] as? String ?? "", metres: n("metres"), trips: n("trips"), score: n("score"), points: n("points"))))
        }
        others = found
    }
    private func sayYes(_ uid: String) async throws {
        let mine = try mine()
        try await commit([["update": doc("players/\(mine)/friends/\(uid)", [:])], ["update": doc("players/\(uid)/friends/\(mine)", [:])], gone("players/\(mine)/requests/\(uid)")])
    }
    private func publish(_ me: Me) async throws { try await commit([["update": doc("players/\(me.uid)", player(me.name, me.car, me.code, season))]]) }
    private func mine() throws -> String { guard let me else { throw Problem.refused(401) }; return me.uid }

    // MARK: Requests

    private func player(_ name: String, _ car: String, _ code: String, _ s: Season) -> [String: Any] {
        ["name": name, "car": car, "code": code, "month": s.month, "metres": s.metres, "trips": min(2000, s.trips), "score": s.score, "points": s.points]
    }
    private func doc(_ path: String, _ data: [String: Any]) -> [String: Any] {
        ["name": "\(root)/\(path)", "fields": data.mapValues { v -> [String: String] in if let n = v as? Int { ["integerValue": String(n)] } else { ["stringValue": v as? String ?? ""] } }]
    }
    private func gone(_ path: String) -> [String: Any] { ["delete": "\(root)/\(path)"] }
    nonisolated static func plain(_ doc: [String: Any]) -> [String: Any] {
        ((doc["fields"] as? [String: [String: Any]]) ?? [:]).compactMapValues { v in (v["integerValue"] as? String).flatMap(Int.init) ?? v["stringValue"] }
    }

    private func ask(_ url: String, _ method: String = "GET", body: Data? = nil, type: String = "application/json", bearer: String? = nil) async throws -> [String: Any] {
        guard let link = URL(string: url) else { throw Problem.refused(400) }
        var r = URLRequest(url: link, timeoutInterval: 15)
        r.httpMethod = method; r.httpBody = body
        if body != nil { r.setValue(type, forHTTPHeaderField: "Content-Type") }
        if let bearer { r.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization") }
        guard let (data, response) = try? await URLSession.shared.data(for: r), let code = (response as? HTTPURLResponse)?.statusCode else { throw Problem.offline }
        guard code < 300 else { throw Problem.refused(code) }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }
    /// The first time it makes a login without a name or an address. The key to it stays in the Keychain.
    @discardableResult private func signIn() async throws -> String {
        if let token, token.until > .now, let me { return me.uid }
        let reply: [String: Any], uid: String?, id: String?, refresh: String?
        if let old = Keychain.get("rankRefresh"), !old.isEmpty {
            var form = URLComponents(); form.queryItems = [.init(name: "grant_type", value: "refresh_token"), .init(name: "refresh_token", value: old)]
            reply = try await ask("https://securetoken.googleapis.com/v1/token?key=\(Self.key)", "POST", body: Data((form.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B").utf8), type: "application/x-www-form-urlencoded")
            uid = reply["user_id"] as? String; id = reply["id_token"] as? String; refresh = reply["refresh_token"] as? String
        } else {
            reply = try await ask("https://identitytoolkit.googleapis.com/v1/accounts:signUp?key=\(Self.key)", "POST", body: Data(#"{"returnSecureToken":true}"#.utf8))
            uid = reply["localId"] as? String; id = reply["idToken"] as? String; refresh = reply["refreshToken"] as? String
        }
        guard let uid, let id, let refresh else { throw Problem.refused(401) }
        Keychain.set(refresh, "rankRefresh"); token = (id, .now.addingTimeInterval(3300))
        return uid
    }
    private func docs(_ path: String, _ method: String = "GET", body: Any? = nil) async throws -> [String: Any] {
        try await signIn()
        return try await ask("https://firestore.googleapis.com/v1/\(root)\(path)", method, body: body.map { try JSONSerialization.data(withJSONObject: $0) }, bearer: token?.id)
    }
    private func commit(_ writes: [[String: Any]]) async throws { _ = try await docs(":commit", "POST", body: ["writes": writes]) }
    private func maybe(_ path: String) async throws -> [String: Any]? { do { return try await docs(path) } catch Problem.refused(let code) where code == 403 || code == 404 { return nil } }
    private func list(_ box: String) async throws -> [(id: String, data: [String: Any])] {
        let reply = try await docs("/players/\(try mine())/\(box)?pageSize=100")
        return ((reply["documents"] as? [[String: Any]]) ?? []).compactMap { d in (d["name"] as? String).map { (String($0.split(separator: "/").last ?? ""), Self.plain(d)) } }
    }
}
