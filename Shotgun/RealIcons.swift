import UIKit

/// The real icons of other apps. iOS gives no app the icons of others, but Apple's App Store service has them all, also for
/// Maps, Music and Phone. They are loaded once, kept on this phone and never part of this project's files.
@Observable final class RealIcons {
    static let shared = RealIcons()
    private(set) var images: [String: UIImage] = [:]
    @ObservationIgnored private var loading = false
    private static let folder = URL.applicationSupportDirectory.appending(path: "icons", directoryHint: .isDirectory)
    static let apple = ["com.apple.Maps", "com.apple.Music", "com.apple.mobilephone"]

    private struct Answer: Decodable { struct App: Decodable { var bundleId: String; var trackId: Int; var artworkUrl512: URL }; var results: [App] }

    init() {
        for file in (try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)) ?? [] {
            if let image = UIImage(contentsOfFile: file.path) { images[file.deletingPathExtension().lastPathComponent] = image }
        }
    }

    /// Without internet the drawn icons stay until the next try.
    func load(_ wanted: [String]) async {
        let missing = Set(wanted).subtracting(images.keys)
        guard !missing.isEmpty, !loading else { return }
        loading = true
        defer { loading = false }
        var link = URLComponents(string: "https://itunes.apple.com/lookup")!
        link.queryItems = [.init(name: "bundleId", value: missing.sorted().joined(separator: ",")), .init(name: "country", value: "us")]
        guard let (data, _) = try? await URLSession.shared.data(from: link.url!), let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return }
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        for app in answer.results where missing.contains(app.bundleId) {
            var found = await Self.picture(await Self.finished(app.trackId))
            if found == nil { found = await Self.picture(app.artworkUrl512) }
            guard let found else { continue }
            images[app.bundleId] = found.image
            try? found.data.write(to: Self.folder.appending(path: app.bundleId + ".png"))
        }
    }

    /// The App Store page has the icon the way iOS draws it, with its shape and light. The lookup only has the flat square.
    private static func finished(_ id: Int) async -> URL? {
        guard let (data, _) = try? await URLSession.shared.data(from: URL(string: "https://apps.apple.com/us/app/id\(id)")!),
              let hit = String(decoding: data, as: UTF8.self).firstMatch(of: /(https:\/\/[a-z0-9-]+\.mzstatic\.com\/image\/thumb\/[^"' ,)]+?\/400x400Icon\.ApSiOS01-\d+)\.(?:jpg|webp|png)/) else { return nil }
        return URL(string: hit.1 + ".png")
    }
    private static func picture(_ url: URL?) async -> (data: Data, image: UIImage)? {
        guard let url, url.scheme == "https", url.host()?.hasSuffix(".mzstatic.com") == true,
              let (data, _) = try? await URLSession.shared.data(from: url), let image = UIImage(data: data) else { return nil }
        return (data, image)
    }
}
