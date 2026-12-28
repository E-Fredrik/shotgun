import Foundation
import Testing
@testable import Shotgun

@Test func `PKCE matches the example in RFC 7636`() {
    #expect(PKCE.challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    #expect(PKCE.random() != PKCE.random())
    #expect((43...128).contains(PKCE.random().count))
}

@Test func `songs and podcasts both show a title, a name and a picture`() throws {
    let song = #"{"name":"Song","duration_ms":200000,"artists":[{"name":"A"},{"name":"B"}],"album":{"images":[{"url":"https://i.scdn.co/a"}]}}"#
    let episode = #"{"name":"Ep","duration_ms":60000,"images":[{"url":"https://i.scdn.co/b"}],"show":{"name":"Show"}}"#
    let s = SpotifyJSON.track(try JSONDecoder().decode(SpotifyJSON.Item.self, from: Data(song.utf8)))
    let e = SpotifyJSON.track(try JSONDecoder().decode(SpotifyJSON.Item.self, from: Data(episode.utf8)))
    #expect(s == Track(title: "Song", artist: "A, B", art: URL(string: "https://i.scdn.co/a"), duration: 200))
    #expect(e == Track(title: "Ep", artist: "Show", art: URL(string: "https://i.scdn.co/b"), duration: 60))
}

@Test func `an empty playlist slot or missing cover does not break the list`() throws {
    let json = #"{"items":[null,{"id":"1","name":"Drive","uri":"spotify:playlist:1","images":null}]}"#
    #expect(try JSONDecoder().decode(SpotifyJSON.Page<SpotifyJSON.Group>.self, from: Data(json.utf8)).good.map(SpotifyJSON.shelf) == [Shelf(id: "1", name: "Drive", uri: "spotify:playlist:1", art: nil)])
}

@Test func `one broken song does not lose the others, and the driver's own file has no heart`() throws {
    let json = #"""
    {"total":4,"next":null,"items":[{"item":null},{"item":{"name":"No length"}},
     {"item":{"name":"A","uri":"spotify:track:1","duration_ms":1000,"artists":[{"name":"X"}],"album":{"images":[{"url":"https://a/640"},{"url":"https://a/300"},{"url":"https://a/64"}]}}},
     {"item":{"name":"Mine","uri":"spotify:local:x","duration_ms":1000,"artists":[]}}]}
    """#
    let songs = try JSONDecoder().decode(SpotifyJSON.Page<SpotifyJSON.Entry>.self, from: Data(json.utf8)).good.map { SpotifyJSON.track($0.item, row: true) }
    #expect(songs.map(\.title) == ["A", "Mine"])
    #expect(songs.map(\.canLike) == [true, false])
    #expect(songs.map(\.isRemote) == [true, false])
    #expect(songs[0].art?.absoluteString == "https://a/300")
}

@Test func `a song of an album gets the cover of the album`() throws {
    let song = try JSONDecoder().decode(SpotifyJSON.Item.self, from: Data(#"{"name":"A","uri":"spotify:track:1","duration_ms":1000}"#.utf8))
    #expect(SpotifyJSON.track(song, row: true, cover: URL(string: "https://a/c")).art?.absoluteString == "https://a/c")
}

@MainActor private func settled(_ ok: () -> Bool) async { for _ in 0..<200 where !ok() { try? await Task.sleep(for: .milliseconds(10)) } }

@MainActor @Test func `a list goes on where the last page ended, stops at an error and goes on after it`() async {
    var fail = true, asked: [String] = []
    let lane = Lane<Int> { at in
        asked.append(at)
        if at == "2", fail { throw Spotify.Problem.offline }
        return at.isEmpty ? ([1, 2], "2", 3) : ([3], nil, 3)
    }
    lane.more(); lane.more(); await settled { lane.items.count == 2 }
    lane.more(); await settled { lane.trouble != nil }
    #expect(lane.trouble == .offline)
    #expect(lane.items == [1, 2])
    lane.more()
    fail = false
    lane.again(); await settled { !lane.hasMore }
    #expect(lane.items == [1, 2, 3])
    #expect(asked == ["", "2", "2"])
}

@MainActor @Test func `a slow old answer never replaces a newer one`() async {
    var n = 0
    let lane = Lane<Int> { _ in
        n += 1
        let mine = n
        // Not stopped by a cancelled task, like an answer that is already there.
        await withCheckedContinuation { done in DispatchQueue.main.asyncAfter(deadline: .now() + (mine == 1 ? 0.3 : 0.05)) { done.resume() } }
        return ([mine], nil, nil)
    }
    lane.more(); await settled { n == 1 }
    lane.reload(); await settled { lane.items == [2] }
    try? await Task.sleep(for: .milliseconds(400))
    #expect(lane.items == [2])
}

@Test func `phone numbers become dialable links`() {
    #expect(Caller(name: "Ibu", number: "+62 812-3456 789").url?.absoluteString == "tel:+628123456789")
    #expect(Caller(name: "", number: "*888#").url?.absoluteString == "tel:*888%23")
}

@Test func recentContextsOnceEachAndLinks() throws {
    let play = { (uri: String?) in #"{"track":{"name":"A","duration_ms":1,"album":{"uri":"spotify:album:b","name":"B"}},"context":"# + (uri.map { #"{"uri":"\#($0)"}"# } ?? "null") + "}" }
    let json = #"{"items":["# + [play("spotify:playlist:1"), play(nil), play("spotify:album:b"), play("spotify:user:me:playlist:1")].joined(separator: ",") + "]}"
    let all = SpotifyJSON.contexts(try JSONDecoder().decode(SpotifyJSON.Page<SpotifyJSON.Played>.self, from: Data(json.utf8)).good)
    #expect(all.map(\.uri) == ["spotify:playlist:1", "spotify:album:b"])
    #expect(all[1].album?.name == "B")
    #expect(Shelf.playlistID(in: "https://open.spotify.com/intl-id/playlist/37i9dQZEVXcX?si=1") == "37i9dQZEVXcX")
    #expect(Shelf.playlistID(in: "spotify:playlist:abc") == "abc")
    #expect(Shelf.playlistID(in: "https://open.spotify.com/track/abc") == nil)
    let mix = { (id: String, name: String) in Shelf(id: id, name: name, uri: "spotify:playlist:" + id).isMadeForYou }
    #expect(mix("37i9dQZF1E35x", "Daily Mix 1") && mix("37i9dQZEVXcx", "Discover Weekly") && mix("37i9dQZEVXbx", "Release Radar"))
    #expect(!mix("37i9dQZEVXbx", "Top 50") && !mix("37i9dQZF1DXx", "Today’s Top Hits") && !mix("1", "Macet"))
}
