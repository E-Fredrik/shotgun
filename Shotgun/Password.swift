import CryptoKit
import SwiftUI

/// How hard a password is to guess. Pure, mirrors `docs/password.js`: change both.
nonisolated struct Strength: Equatable {
    static let least = 10, most = 128
    /// 0 empty, 1 weak, 2 fair, 3 good, 4 strong.
    var level: Int, label: String, hint: String

    private static let common = ["password", "passwort", "katasandi", "rahasia", "sayang", "bismillah", "indonesia", "surabaya", "jakarta", "qwerty", "qwertz", "asdfgh", "zxcvbn", "letmein", "welcome", "iloveyou", "monkey", "dragon", "football", "sunshine", "princess", "admin", "login", "master", "superman", "shotgun", "triprank", "abc123"]
    private static let looks: [String: String] = ["@": "a", "4": "a", "3": "e", "1": "i", "!": "i", "0": "o", "$": "s", "5": "s", "7": "t"]

    /// personal: the username and the email, which others know.
    static func of(_ password: String, personal: [String] = []) -> Strength {
        let chars = password.unicodeScalars.map(String.init), count = chars.count
        guard count > 0 else { return .init(level: 0, label: "", hint: "At least \(least) characters. A few unusual words work well.") }
        let lower = chars.map { $0.lowercased() }, soft = lower.map { looks[$0] ?? $0 }
        var easy = Array(repeating: false, count: count)
        // A known word is one guess, not eight letters.
        let own = personal.flatMap { [$0, String($0.prefix { $0 != "@" })] }.map { $0.lowercased() }
        for word in Set(common + own) where word.count >= 3 {
            let w = word.unicodeScalars.map(String.init)
            guard w.count <= count else { continue }
            for text in [lower, soft] { for i in 0...(count - w.count) where Array(text[i..<(i + w.count)]) == w { for k in 1..<w.count { easy[i + k] = true } } }
        }
        // So is a year.
        if count >= 4 { for i in 0...(count - 4) where lower[i..<(i + 4)].joined().wholeMatch(of: /(19|20)[0-9][0-9]/) != nil { for k in 1..<4 { easy[i + k] = true } } }
        // 1234, aaaa and dcba go on by themselves.
        func step(_ i: Int) -> Int { Int(lower[i].unicodeScalars.first!.value) - Int(lower[i - 1].unicodeScalars.first!.value) }
        if count > 2 { for i in 2..<count where abs(step(i)) <= 1 && step(i) == step(i - 1) { easy[i] = true } }
        // The same piece again and again is one piece.
        if count > 1, let n = (1...(count / 2)).first(where: { n in count % n == 0 && lower.indices.allSatisfy { lower[$0] == lower[$0 % n] } }) { for i in n..<count { easy[i] = true } }
        let pool = (password.contains(/[a-z]/) ? 26 : 0) + (password.contains(/[A-Z]/) ? 26 : 0) + (password.contains(/[0-9]/) ? 10 : 0) + (password.contains(/[^A-Za-z0-9]/) ? 33 : 0)
        let bits = Double(easy.count { !$0 }) * log2(Double(max(2, pool)))
        if count < least { return .init(level: 1, label: "Too short", hint: "\(least - count) more \(least - count == 1 ? "character" : "characters")") }
        if count > most { return .init(level: 1, label: "Too long", hint: "At most \(most) characters") }
        if bits < 40 { return .init(level: 1, label: "Weak", hint: "Easy to guess. Add a few unusual words") }
        if bits < 55 { return .init(level: 2, label: "Fair", hint: "Good enough. Longer is better") }
        return bits < 75 ? .init(level: 3, label: "Good", hint: "") : .init(level: 4, label: "Strong", hint: "")
    }
    var isAllowed: Bool { level >= 2 }

    /// Asks Have I Been Pwned with the first 5 of 40 letters of a fingerprint, so it never learns the password. No answer counts as no leak.
    static func leaked(_ password: String) async -> Bool {
        let hash = Insecure.SHA1.hash(data: Data(password.utf8)).map { String(format: "%02X", $0) }.joined()
        guard let (data, reply) = try? await URLSession.shared.data(for: URLRequest(url: URL(string: "https://api.pwnedpasswords.com/range/\(hash.prefix(5))")!, timeoutInterval: 6)), (reply as? HTTPURLResponse)?.statusCode == 200 else { return false }
        return String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).contains { row in
            let part = row.split(separator: ":")
            return part.count == 2 && part[0] == hash.dropFirst(5) && Int(part[1]) ?? 0 > 0
        }
    }
}

nonisolated enum Username {
    private static let reserved = ["admin", "administrator", "moderator", "support", "shotgun", "triprank", "official", "system", "root", "null", "undefined", "you"]
    static func tidy(_ text: String) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return t.hasPrefix("@") ? String(t.dropFirst()) : t
    }
    /// What is wrong with a username, or nil.
    static func trouble(_ name: String) -> String? {
        if name.count < 3 { return "At least 3 characters" }
        if name.count > 20 { return "At most 20 characters" }
        if name.wholeMatch(of: /[a-z].*/) == nil { return "Start with a letter" }
        if name.wholeMatch(of: /[a-z0-9_]+/) == nil { return "Only letters a to z, numbers and _" }
        return reserved.contains(name) ? "This name is reserved" : nil
    }
    /// A username that was typed, or the one in a link.
    static func inLink(_ text: String) -> String { tidy(text.firstMatch(of: /[?&#]friend=([A-Za-z0-9_]+)/).map { String($0.1) } ?? text) }
    static func isEmail(_ text: String) -> Bool { text.count <= 254 && text.wholeMatch(of: /[^\s@]+@[^\s@]+\.[^\s@]{2,}/) != nil }
}
