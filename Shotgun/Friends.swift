import Foundation

/// The account, the friends and their seasons, on Firebase through its web addresses. What is allowed stands in
/// `firebase/firestore.rules`. Nothing is sent before there is an account. Passwords are never kept.
@MainActor @Observable final class Friends {
    /// name is empty until a username was taken.
    struct Me: Codable, Equatable { var uid: String, email: String, verified = false, name = "", car = "" }
    struct Request: Identifiable, Equatable { var id: String, name: String }
    /// code: what Firebase calls it.
    enum Problem: Error { case offline, refused(Int, code: String) }

    private(set) var me: Me? { didSet { UserDefaults.standard.set(try? JSONEncoder().encode(me), forKey: "rankMe") } }
    private(set) var others: [Racer] = []
    private(set) var requests: [Request] = []
    private(set) var note: String?
    private(set) var busy = false
    /// What all my phones and browsers counted this month.
    private(set) var sum: Season?
    @ObservationIgnored private let device: String
    @ObservationIgnored private var token: (id: String, until: Date)?
    @ObservationIgnored private var sent: Season?
    @ObservationIgnored private let settings: Settings

    /// They name the project and are no secrets.
    nonisolated static let project = "shotgun-drive-4ce049", key = "AIzaSyAYph6bY_niB7EzHObl_NubVBnYpW8eIME"
    private let root = "projects/\(Friends.project)/databases/(default)/documents"

    init(settings: Settings) {
        self.settings = settings
        let kept = UserDefaults.standard.string(forKey: "rankDevice"), device = kept ?? UUID().uuidString.replacingOccurrences(of: "-", with: "")
        self.device = device
        if kept == nil { UserDefaults.standard.set(device, forKey: "rankDevice") }
        me = UserDefaults.standard.data(forKey: "rankMe").flatMap { try? JSONDecoder().decode(Me.self, from: $0) }
    }

    // MARK: Account

    /// Logged in and with a username.
    var joined: Bool { me?.name.isEmpty == false }

    /// Works before there is an account. Nil: not known.
    func isFree(_ name: String) async -> Bool? {
        do { return Self.plain(try await ask("https://firestore.googleapis.com/v1/\(root)/usernames/\(name)?key=\(Self.key)"))["uid"] as? String == me?.uid && me != nil }
        catch Problem.refused(404, _) { return true } catch { return nil }
    }
    /// All of these return what went wrong, or nil.
    func register(name: String, car: String, email: String, password: String) async -> String? {
        await tried {
            guard await isFree(name) != false else { throw Problem.refused(409, code: "NAME_TAKEN") }
            if await Strength.leaked(password) { throw Problem.refused(400, code: "LEAKED") }
            keep(try await identity("signUp", ["email": email, "password": password, "returnSecureToken": true]), email: email)
            try? await sendCheck()
            try await claim(name, car)
        }
    }
    func rename(name: String, car: String) async -> String? { await tried { try await claim(name, car) } }
    func logIn(email: String, password: String) async -> String? {
        await tried {
            let reply = try await identity("signInWithPassword", ["email": email, "password": password, "returnSecureToken": true])
            forget(); keep(reply, email: email)
            try await look()
            if let p = try await maybe("/players/\(try mine())").map(Self.plain) { me?.name = p["name"] as? String ?? ""; me?.car = p["car"] as? String ?? "" }
        }
    }
    /// Says nothing about whether the email has an account.
    func forgot(email: String) async -> String? {
        await tried { do { _ = try await identity("sendOobCode", ["requestType": "PASSWORD_RESET", "email": email]) } catch Problem.refused(_, "EMAIL_NOT_FOUND") {} }
    }
    /// Firebase logs all other phones and browsers out.
    func changePassword(old: String, new: String) async -> String? {
        await tried {
            if await Strength.leaked(new) { throw Problem.refused(400, code: "LEAKED") }
            keep(try await identity("update", ["idToken": try await prove(old), "password": new, "returnSecureToken": true]))
        }
    }
    /// The email only changes when the link in the new mailbox is opened.
    func changeEmail(password: String, to email: String) async -> String? {
        await tried { _ = try await identity("sendOobCode", ["requestType": "VERIFY_AND_CHANGE_EMAIL", "idToken": try await prove(password), "newEmail": email]) }
    }
    /// Looks whether the link was opened, and sends another one when not.
    func checkEmail() async { await run { try await look(); if me?.verified == false { try await sendCheck(); note = "Sent again. Open the link, then come back" } } }
    /// The car leaves the server first: nobody can take it off later. Without a connection this does not wait long.
    func logOut() async {
        if settings.shareCar || settings.dropCar {
            settings.shareCar = false; settings.dropCar = false
            let gone = Task { try? await dropCar() }
            await withTaskGroup { $0.addTask { _ = await gone.value }; $0.addTask { try? await Task.sleep(for: .seconds(4)) }; await $0.next(); $0.cancelAll(); gone.cancel() }
        }
        forget()
    }
    /// Everything on the server, then the account itself.
    func deleteAccount(password: String) async -> String? {
        await tried {
            _ = try await prove(password)
            let uid = try mine(), friends = try await list("friends"), asked = try await list("requests"), devices = try await list("devices")
            settings.shareCar = false; settings.dropCar = false
            do { try await dropCar() } catch Problem.refused(403, _) {}
            var writes = friends.flatMap { [gone("players/\(uid)/friends/\($0.id)"), gone("players/\($0.id)/friends/\(uid)")] } + asked.map { gone("players/\(uid)/requests/\($0.id)") } + devices.map { gone("players/\(uid)/devices/\($0.id)") }
            if let name = me?.name, !name.isEmpty { writes += [gone("usernames/\(name)"), gone("players/\(uid)")] }
            if !writes.isEmpty { try await commit(writes) }
            _ = try await identity("delete", ["idToken": token?.id ?? ""])
            forget()
        }
    }

    /// Takes a username, the first one or another one. Both sides change in one step, or nothing does.
    private func claim(_ name: String, _ car: String) async throws {
        let uid = try mine(), old = me?.name ?? ""
        var writes: [[String: Any]] = [["update": doc("players/\(uid)", player(name, car, sum?.month == season.month ? sum! : season))]]
        if name != old { writes.insert(["update": doc("usernames/\(name)", ["uid": uid]), "currentDocument": ["exists": false]], at: 0); if !old.isEmpty { writes.append(gone("usernames/\(old)")) } }
        do { try await commit(writes) } catch Problem.refused(409, _) { throw Problem.refused(409, code: "NAME_TAKEN") }
        me?.name = name; me?.car = car
    }
    /// Anybody can hold an unlocked phone, so what matters asks for the password again.
    private func prove(_ password: String) async throws -> String {
        keep(try await identity("signInWithPassword", ["email": me?.email ?? "", "password": password, "returnSecureToken": true]))
        return token?.id ?? ""
    }
    private func look() async throws {
        guard let user = (try await identity("lookup", ["idToken": try await signedIn()])["users"] as? [[String: Any]])?.first else { return }
        me?.verified = user["emailVerified"] as? Bool ?? false
        if let email = user["email"] as? String { me?.email = email }
    }
    private func sendCheck() async throws { _ = try await identity("sendOobCode", ["requestType": "VERIFY_EMAIL", "idToken": try await signedIn()]) }
    private func keep(_ reply: [String: Any], email: String? = nil) {
        guard let uid = reply["localId"] as? String, let id = reply["idToken"] as? String, let refresh = reply["refreshToken"] as? String else { return }
        Keychain.set(refresh, "rankRefresh"); token = (id, .now.addingTimeInterval(3300))
        if me?.uid != uid { me = Me(uid: uid, email: reply["email"] as? String ?? email ?? "") }
    }
    private func forget() { me = nil; others = []; requests = []; sent = nil; sum = nil; token = nil; Keychain.set("", "rankRefresh") }

    /// In words. Never says whether it was the email or the password.
    static func explain(_ error: any Error) -> String {
        guard case Problem.refused(let status, let code) = error else { return "No connection. Try again" }
        return switch code {
        case "NAME_TAKEN": "This username is taken"
        case "LEAKED": "This password is in a known data leak. Pick another one"
        case "EMAIL_EXISTS": "This email has an account already. Log in, or reset the password"
        case "INVALID_EMAIL", "INVALID_NEW_EMAIL": "This is not an email address"
        case "INVALID_LOGIN_CREDENTIALS", "INVALID_PASSWORD", "EMAIL_NOT_FOUND": "Email or password is wrong"
        case "USER_DISABLED": "This account is turned off"
        case "TOO_MANY_ATTEMPTS_TRY_LATER": "Too many tries. Wait a few minutes"
        case "QUOTA_EXCEEDED": "Too many mails today. Try again tomorrow"
        case "PASSWORD_DOES_NOT_MEET_REQUIREMENTS", "WEAK_PASSWORD": "This password is too short or too long"
        case "LOGGED_OUT": "You were logged out. Log in again"
        default: status == 429 ? "Too many requests today. Try again tomorrow" : "The server did not accept that"
        }
    }
    /// One after the other: a tap while the list still loads must not get lost.
    private func tried(_ work: () async throws -> Void) async -> String? {
        while busy { try? await Task.sleep(for: .milliseconds(100)); if Task.isCancelled { return nil } }
        busy = true; note = nil
        defer { busy = false }
        do { try await work(); return nil } catch { return Self.explain(error) }
    }

    // MARK: Friends

    func invite(_ text: String) async {
        let name = Username.inLink(text)
        guard let me, !name.isEmpty else { return }
        await run {
            guard Username.trouble(name) == nil, let owner = try await maybe("/usernames/\(name)"), let uid = Self.plain(owner)["uid"] as? String else { note = "Nobody is called \(name.prefix(20))"; return }
            if uid == me.uid { note = "That is you"; return }
            if others.contains(where: { $0.id == uid }) { note = "You are friends already"; return }
            // Asked by them before: a yes is enough.
            if requests.contains(where: { $0.id == uid }) { try await sayYes(uid); try await fetch(); return }
            try await commit([["update": doc("players/\(uid)/requests/\(me.uid)", ["name": me.name])]])
            note = "Asked \(name). You see each other after a yes"
        }
    }
    func accept(_ r: Request) async { await run { try await sayYes(r.id); try await fetch() } }
    func decline(_ r: Request) async { await run { try await commit([gone("players/\(try mine())/requests/\(r.id)")]); requests.removeAll { $0.id == r.id } } }
    func remove(_ r: Racer) async { await run { let uid = try mine(); try await commit([gone("players/\(uid)/friends/\(r.id)"), gone("players/\(r.id)/friends/\(uid)")]); others.removeAll { $0.id == r.id } } }

    // MARK: By itself

    var season: Season { Season.of(settings.trips, at: .now) }
    /// Runs while the app is on screen. New points go out every few minutes.
    func watch() async {
#if DEBUG
        if RankDemo.isOn { me = RankDemo.me; others = RankDemo.others; requests = RankDemo.requests; return }
#endif
        while !Task.isCancelled {
            if joined, !busy, season != sent { try? await publish() }
            try? await Task.sleep(for: .seconds(300))
        }
    }
    func refresh() async {
#if DEBUG
        if RankDemo.isOn { return }
#endif
        if joined { await run { if season != sent || sum == nil { try await publish() }; if me?.verified == false { try? await look() }; try await fetch() } }
    }

    private func run(_ work: () async throws -> Void) async {
        note = await tried(work) ?? note
    }
    private func fetch() async throws {
        let friends = try await list("friends")
        requests = try await list("requests").map { Request(id: $0.id, name: String(($0.data["name"] as? String ?? "?").prefix(24))) }
        var found: [Racer] = []
        for f in friends {
            // Somebody who left is still in the list, but can not be read any more.
            guard let p = try await maybe("/players/\(f.id)").map(Self.plain) else { continue }
            found.append(Racer(id: f.id, name: String((p["name"] as? String ?? "?").prefix(24)), car: String((p["car"] as? String ?? "").prefix(30)), season: Self.season(p)))
        }
        others = found
    }
    // MARK: Where the car is

    /// One record, always the last place, never the way there.
    func sendCar(_ car: [String: Any]) async throws { try await commit([["update": doc("players/\(try mine())/live/now", car)]]) }
    func dropCar() async throws { try await commit([gone("players/\(try mine())/live/now")]) }
    /// Nil: shares nothing, or is no friend any more.
    func readCar(_ uid: String) async throws -> [String: Any]? { try await maybe("/players/\(uid)/live/now").map(Self.plain) }
    /// The list for the map, without a sign that it loads.
    func reload() async throws { try await fetch() }

    private func sayYes(_ uid: String) async throws {
        let mine = try mine()
        try await commit([["update": doc("players/\(mine)/friends/\(uid)", [:])], ["update": doc("players/\(uid)/friends/\(mine)", [:])], gone("players/\(mine)/requests/\(uid)")])
    }
    /// Sends what this iPhone counted and adds up all devices.
    private func publish() async throws {
        let now = season, uid = try mine()
        try await commit([["update": doc("players/\(uid)/devices/\(device)", counts(now))]])
        let all = Season.total(try await list("devices").map { Self.season($0.data) }, month: now.month)
        guard let me, !me.name.isEmpty else { return }
        try await commit([["update": doc("players/\(uid)", player(me.name, me.car, all))]])
        sum = all; sent = now
    }
    nonisolated private static func season(_ p: [String: Any]) -> Season {
        func n(_ key: String) -> Int { p[key] as? Int ?? 0 }
        return Season(month: p["month"] as? String ?? "", metres: n("metres"), trips: n("trips"), score: n("score"), points: n("points"))
    }
    private func mine() throws -> String { guard let me else { throw Problem.refused(401, code: "LOGGED_OUT") }; return me.uid }

    // MARK: Requests

    private func counts(_ s: Season) -> [String: Any] { ["month": s.month, "metres": s.metres, "trips": min(2000, s.trips), "score": s.score, "points": s.points] }
    private func player(_ name: String, _ car: String, _ s: Season) -> [String: Any] { counts(s).merging(["name": name, "car": car]) { $1 } }
    private func doc(_ path: String, _ data: [String: Any]) -> [String: Any] {
        ["name": "\(root)/\(path)", "fields": data.mapValues { v -> [String: String] in if let n = v as? Int { ["integerValue": String(n)] } else { ["stringValue": v as? String ?? ""] } }]
    }
    private func gone(_ path: String) -> [String: Any] { ["delete": "\(root)/\(path)"] }
    nonisolated static func plain(_ doc: [String: Any]) -> [String: Any] {
        ((doc["fields"] as? [String: [String: Any]]) ?? [:]).compactMapValues { v in (v["integerValue"] as? String).flatMap(Int.init) ?? v["stringValue"] }
    }

    private func ask(_ url: String, _ method: String = "GET", body: Data? = nil, type: String = "application/json", bearer: String? = nil) async throws -> [String: Any] {
        guard let link = URL(string: url) else { throw Problem.refused(400, code: "") }
        var r = URLRequest(url: link, timeoutInterval: 15)
        r.httpMethod = method; r.httpBody = body
        if body != nil { r.setValue(type, forHTTPHeaderField: "Content-Type") }
        if let bearer { r.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization") }
        guard let (data, response) = try? await URLSession.shared.data(for: r), let code = (response as? HTTPURLResponse)?.statusCode else { throw Problem.offline }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        // "WEAK_PASSWORD : Password should be ..." starts with its name.
        guard code < 300 else { throw Problem.refused(code, code: String((((json["error"] as? [String: Any])?["message"] as? String) ?? "").prefix { $0.isUppercase || $0 == "_" })) }
        return json
    }
    private func identity(_ action: String, _ body: [String: Any]) async throws -> [String: Any] {
        try await ask("https://identitytoolkit.googleapis.com/v1/accounts:\(action)?key=\(Self.key)", "POST", body: JSONSerialization.data(withJSONObject: body))
    }
    /// A fresh key for the next requests. The long one stays in the Keychain.
    private func signedIn() async throws -> String {
        if let token, token.until > .now { return token.id }
        guard me != nil, let old = Keychain.get("rankRefresh"), !old.isEmpty else { forget(); throw Problem.refused(401, code: "LOGGED_OUT") }
        var form = URLComponents(); form.queryItems = [.init(name: "grant_type", value: "refresh_token"), .init(name: "refresh_token", value: old)]
        do {
            let reply = try await ask("https://securetoken.googleapis.com/v1/token?key=\(Self.key)", "POST", body: Data((form.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B").utf8), type: "application/x-www-form-urlencoded")
            guard let id = reply["id_token"] as? String, let refresh = reply["refresh_token"] as? String else { throw Problem.offline }
            Keychain.set(refresh, "rankRefresh"); token = (id, .now.addingTimeInterval(3300))
            return id
        } catch Problem.refused(400, _) {
            // The password was changed on another phone, or the account is gone.
            forget(); throw Problem.refused(401, code: "LOGGED_OUT")
        }
    }
    private func docs(_ path: String, _ method: String = "GET", body: Any? = nil) async throws -> [String: Any] {
        let id = try await signedIn()
        return try await ask("https://firestore.googleapis.com/v1/\(root)\(path)", method, body: body.map { try JSONSerialization.data(withJSONObject: $0) }, bearer: id)
    }
    private func commit(_ writes: [[String: Any]]) async throws { _ = try await docs(":commit", "POST", body: ["writes": writes]) }
    private func maybe(_ path: String) async throws -> [String: Any]? { do { return try await docs(path) } catch Problem.refused(let code, _) where code == 403 || code == 404 { return nil } }
    private func list(_ box: String) async throws -> [(id: String, data: [String: Any])] {
        let reply = try await docs("/players/\(try mine())/\(box)?pageSize=100")
        return ((reply["documents"] as? [[String: Any]]) ?? []).compactMap { d in (d["name"] as? String).map { (String($0.split(separator: "/").last ?? ""), Self.plain(d)) } }
    }
}
