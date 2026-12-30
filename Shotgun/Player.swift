import AVFoundation
import MediaPlayer
import UIKit

/// The play, pause and skip keys of iOS itself. They reach whatever app plays: Spotify, Apple Music, YouTube Music, a podcast.
/// Apple has no public way to do this, so it uses MediaRemote, the part of iOS behind the lock screen player. Such an app cannot
/// go to the App Store. iOS lets an app send the keys but not read the song (tested on iOS 27.3, 2026-12-24).
struct SystemMedia {
    enum Key: Int32 { case play = 0, pause = 1, next = 4, previous = 5 }
    let send: (Key) -> Void
    let isPlaying: () -> Bool

    static func make() -> SystemMedia? {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-fakemedia") {
            var on = true
            return SystemMedia(send: { if $0 == .play { on = true } else if $0 == .pause { on = false } }, isPlaying: { on })
        }
        #endif
        #if targetEnvironment(simulator)
        return nil
        #else
        typealias Send = @convention(c) (Int32, CFDictionary?) -> Bool
        guard let library = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW),
              let symbol = dlsym(library, "MRMediaRemoteSendCommand") else { return nil }
        let send = unsafeBitCast(symbol, to: Send.self)
        return SystemMedia(send: { _ = send($0.rawValue, nil) }, isPlaying: { AVAudioSession.sharedInstance().isOtherAudioPlaying })
        #endif
    }
}

/// What the player on screen shows and does. The keys go to iOS, the song comes from the app that tells it: Apple Music or Spotify.
@Observable final class Player {
    let spotify: Spotify
    @ObservationIgnored private let system = SystemMedia.make()
    private var systemPlaying = false
    private var changedAt = Date.distantPast
    @ObservationIgnored private var pressedAt = Date.distantPast
    private(set) var apple: (track: Track, cover: UIImage?, playing: Bool)?
    private var applePosition = (at: 0.0, since: Date.now)
    private(set) var readsAppleMusic = MPMediaLibrary.authorizationStatus() == .authorized

    init(spotify: Spotify) { self.spotify = spotify; spotify.keys = system }

    /// The keys work for every app.
    var controlsAll: Bool { system != nil && spotify.elsewhere == nil }
    /// There is something to skip: iOS takes the keys, or Spotify is there.
    var canSkip: Bool { controlsAll || (spotify.isLoggedIn && trouble != .asleep) }
    var isPlaying: Bool { controlsAll ? systemPlaying : spotify.isPlaying }
    private var showsApple: Bool { controlsAll && apple != nil && (apple!.playing || !spotify.isPlaying) }

    /// Only a song of Spotify has a uri.
    var track: Track? {
        if showsApple { return apple?.track }
        guard controlsAll else { return spotify.track }
        // Music plays, but Spotify says it is not its own: another app. Give Spotify a moment to report first.
        if systemPlaying, !spotify.isPlaying, Date.now.timeIntervalSince(changedAt) > 4 { return nil }
        return spotify.isLoggedIn ? spotify.track : nil
    }
    /// The music app last opened from here. iOS does not tell which app plays, so without a song this is the best answer.
    var opened: Launcher?
    private var guess: Launcher? { track == nil && isPlaying && controlsAll ? opened : nil }
    var cover: UIImage? { showsApple ? apple?.cover : guess.flatMap { RealIcons.shared.images[$0.bundle] } }
    var title: String { track?.title ?? guess?.name ?? (isPlaying ? "Playing" : "Not Playing") }
    var subtitle: String {
        if !controlsAll, !spotify.isLoggedIn { return "Tap to connect" }
        if let trouble { return trouble.text }
        if let there = spotify.elsewhere { return "On \(there)" }
        return track?.artist ?? (guess != nil ? "iOS hides the song name" : isPlaying ? "Music on this iPhone" : "Press play to go on")
    }
    /// With the keys of iOS, a sleeping Spotify or a free account is no trouble.
    var trouble: Spotify.Problem? { controlsAll ? (spotify.problem == .loggedOut ? .loggedOut : nil) : spotify.problem }

    func position(at now: Date) -> Double {
        guard showsApple, let apple else { return spotify.position(at: now) }
        return min(apple.track.duration, applePosition.at + (apple.playing ? now.timeIntervalSince(applePosition.since) : 0))
    }

    func playPause() async {
        guard controlsAll else { return await spotify.playPause() }
        let on = !systemPlaying
        press(on ? .play : .pause)
        systemPlaying = on; changedAt = .now
        await settle()
    }
    func next() async { if controlsAll { press(.next); await settle() } else { await spotify.next() } }
    func previous() async { if controlsAll { press(.previous); await settle() } else { await spotify.previous() } }
    /// Jumps inside the song. Returns what went wrong.
    func seek(to time: Double) async -> String? {
        guard showsApple else { return await spotify.seek(to: time)?.text }
        MPMusicPlayerController.systemMusicPlayer.currentPlaybackTime = time
        applePosition = (time, .now)
        return nil
    }
    private func press(_ key: SystemMedia.Key) { pressedAt = .now; system?.send(key) }
    private func settle() async {
        try? await Task.sleep(for: .milliseconds(800))
        readApple()
        if spotify.isLoggedIn { _ = await spotify.refresh() }
    }

    /// Runs while the app is on screen.
    func watch() async {
        while !Task.isCancelled {
            // Right after a key iOS still reports the old state.
            if let system, Date.now.timeIntervalSince(pressedAt) > 1.5, system.isPlaying() != systemPlaying {
                systemPlaying.toggle(); changedAt = .now
                if spotify.isLoggedIn { _ = await spotify.refresh() }
            }
            readApple()
            try? await Task.sleep(for: .seconds(1))
        }
    }

    func allowAppleMusic() async { readsAppleMusic = await MPMediaLibrary.requestAuthorization() == .authorized; readApple() }

    private func readApple() {
        guard system != nil, readsAppleMusic else { return }
        let music = MPMusicPlayerController.systemMusicPlayer
        guard let item = music.nowPlayingItem, let title = item.title else { if apple != nil { apple = nil }; return }
        let track = Track(title: title, artist: item.artist ?? "", art: nil, duration: item.playbackDuration), playing = music.playbackState == .playing
        applePosition = (music.currentPlaybackTime.isFinite ? music.currentPlaybackTime : 0, .now)
        if apple?.track != track || apple?.playing != playing {
            apple = (track, apple?.track == track ? apple?.cover : item.artwork?.image(at: .init(width: 600, height: 600)), playing)
        }
    }
}
