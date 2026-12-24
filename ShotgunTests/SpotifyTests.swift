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
    #expect(try JSONDecoder().decode(SpotifyJSON.Lists.self, from: Data(json.utf8)).items.compactMap { $0 }.count == 1)
}

@Test func `phone numbers become dialable links`() {
    #expect(Caller(name: "Ibu", number: "+62 812-3456 789").url?.absoluteString == "tel:+628123456789")
    #expect(Caller(name: "", number: "*888#").url?.absoluteString == "tel:*888%23")
}
