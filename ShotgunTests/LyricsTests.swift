import Testing
@testable import Shotgun

@Test func `lyrics with times are read, sorted and followed`() {
    let all = Lyrics.parse("[ar:Someone]\n[00:12.50]Second\r\n[00:05]First\n[01:02.123][00:20.00] Again \n[00:15.00]\nno time")
    #expect(all == [.init(at: 5, text: "First"), .init(at: 12.5, text: "Second"), .init(at: 15, text: ""), .init(at: 20, text: "Again"), .init(at: 62.123, text: "Again")])
    let words = Lyrics(.init(syncedLyrics: "[00:05.00]a\n[00:10.00]b"))!
    #expect([0, 5, 9.9, 10, 500].map { words.line(at: $0) } == [nil, 0, 0, 1, 1])
    #expect(Lyrics.parse("").isEmpty && Lyrics(.init()) == nil && Lyrics(.init(plainLyrics: " \n ")) == nil)
}

@Test func `the recording as long as the song wins, a remix only lends its words`() {
    let remix = Lyrics.Reply(duration: 263, plainLyrics: "words", syncedLyrics: "[00:01.00]remix"), right = Lyrics.Reply(duration: 201, syncedLyrics: "[00:01.00]right")
    #expect(Lyrics.best(of: [remix, right], for: 200)?.lines.first?.text == "right")
    let borrowed = Lyrics.best(of: [remix], for: 200)
    #expect(borrowed?.lines.isEmpty == true && borrowed?.plain == "words")
    #expect(Lyrics.best(of: [], for: 200) == nil)
}
