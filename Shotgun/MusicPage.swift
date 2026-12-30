import SwiftUI

/// A square cover. The picture fills it and never sticks out, also when it is a wide or tall photo.
struct Artwork: View {
    let url: URL?
    var image: UIImage? = nil
    var body: some View {
        Color.clear.aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
                else {
                    AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: {
                        GeometryReader { box in
                            LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.10)], startPoint: .top, endPoint: .bottom)
                                .overlay(Image(systemName: "music.note").font(.system(size: box.size.width * 0.42, weight: .medium)).foregroundStyle(.white.opacity(0.6)))
                        }
                    }
                }
            }
            .clipShape(.rect(cornerRadius: 10))
            .accessibilityHidden(true)
    }
}

struct Transport: View {
    var size: CGFloat
    @Environment(Player.self) private var player
    var body: some View {
        HStack(spacing: 0) {
            key("Previous song", "backward.fill", 0.8) { await player.previous() }
            key(player.isPlaying ? "Pause" : "Play", player.isPlaying ? "pause.fill" : "play.fill", 1.2) { await player.playPause() }
            key("Next song", "forward.fill", 0.8) { await player.next() }
        }
    }
    private func key(_ label: String, _ symbol: String, _ scale: CGFloat, action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: {
            Image(systemName: symbol).font(.system(size: size * scale, weight: .bold)).contentTransition(.symbolEffect(.replace))
                .frame(maxWidth: .infinity, minHeight: max(50, size * 1.8)).contentShape(.rect)
        }
        .buttonStyle(Press(lit: true)).accessibilityLabel(label)
    }
}

/// The song follows the finger, leaves on that side, and the other one comes in from the opposite side.
private struct SongSwipe: ViewModifier {
    let width: CGFloat
    @Binding var dx: CGFloat
    @Environment(Player.self) private var player
    @Environment(\.accessibilityReduceMotion) private var calm
    @GestureState private var touching = false
    /// Only the last swipe may move the song.
    @State private var turn = 0
    @State private var held = false
    @State private var skips = 0
    func body(content: Content) -> some View {
        content
            .highPriorityGesture(DragGesture(minimumDistance: 12, coordinateSpace: .global)
                .updating($touching) { _, touching, _ in touching = true }
                .onChanged { move in
                    let d = move.translation
                    guard held || abs(d.width) > abs(d.height) else { return }
                    if !held { held = true; turn += 1 }
                    dx = d.width
                }
                .onEnded { move in
                    guard held else { return }
                    held = false
                    // To the left is the next page, and the next song.
                    let step = Pager.target(from: 1, moved: move.translation.width, flick: move.predictedEndTranslation.width, width: width, last: 2) - 1
                    // A shaky tap on a bad road is short and fast, too.
                    if step == 0 || abs(move.translation.width) < 30 { back() } else { skip(step) }
                }, including: player.canSkip ? .all : .subviews)
            // A call or an alert can end the touch without telling the gesture.
            .onChange(of: touching) { if !touching, held { held = false; back() } }
            .sensoryFeedback(.impact(weight: .light), trigger: skips)
    }
    private func back() { withAnimation(.spring(duration: 0.35, bounce: 0.15)) { dx = 0 } }
    private func skip(_ step: Int) {
        turn += 1; skips += 1
        // Like a car stereo, back goes to the start of the song first. The same name comes back then.
        let mine = turn, before = step < 0 && player.position(at: .now) > 4 ? nil : player.track
        Task { if step > 0 { await player.next() } else { await player.previous() } }
        withAnimation(.easeOut(duration: 0.16)) { dx = CGFloat(-step) * width }
        Task {
            // The name of the new song comes a moment later. Without a name there is nothing to wait for.
            for n in 0..<24 where n < 4 || (before != nil && player.track == before) { try? await Task.sleep(for: .milliseconds(50)) }
            guard mine == turn else { return }
            dx = calm ? 0 : CGFloat(step) * width
            withAnimation(.spring(duration: 0.4, bounce: 0.15)) { dx = 0 }
        }
    }
}

/// The player on the dashboard: cover, song, progress, keys. A swipe goes to the next or the previous song.
struct NowPlayingCard: View {
    let open: () -> Void
    @State private var dx: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var calm
    @Environment(Player.self) private var player
    var body: some View {
        GeometryReader { box in
            let tall = box.size.height > 146
            VStack(spacing: 4) {
                Button(action: open) {
                    let layout = tall ? AnyLayout(VStackLayout(spacing: 3)) : AnyLayout(HStackLayout(spacing: 12))
                    layout {
                        Artwork(url: player.track?.art, image: player.cover).frame(height: tall ? min(96, max(40, box.size.height - 124)) : 48)
                        VStack(alignment: tall ? .center : .leading, spacing: 0) {
                            Text(player.title).font(.system(size: 18, weight: .semibold))
                            Text(player.subtitle).font(.system(size: 15)).foregroundStyle(.primary.opacity(0.68))
                        }
                        .lineLimit(1).frame(maxWidth: .infinity, alignment: tall ? .center : .leading)
                        // Beside the cover the song shares its line with the heart.
                        .padding(.trailing, !tall && player.track?.canLike == true ? 34 : 0)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(Press()).accessibilityLabel("Open music. \(player.title) \(player.subtitle)")
                .offset(x: calm ? 0 : dx).opacity(1 - min(1, abs(dx) / max(1, box.size.width) * 1.1))
                if player.controlsAll || player.spotify.isLoggedIn {
                    if player.trouble == .asleep { WakeSpotify() } else {
                        TimelineView(.periodic(from: .now, by: 1)) { now in
                            ProgressView(value: player.track == nil ? 0 : min(1, player.position(at: now.date) / max(1, player.track!.duration))).tint(.primary.opacity(0.7))
                        }
                        .opacity(player.track == nil ? 0 : 1)
                        .accessibilityHidden(true)
                        Transport(size: 25)
                    }
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 8).frame(width: box.size.width, height: box.size.height)
            .clipShape(.rect(cornerRadius: 22)).contentShape(.rect)
            .overlay(alignment: .topTrailing) { Heart(song: player.track).padding(2) }
            .modifier(SongSwipe(width: box.size.width, dx: $dx))
        }
        .card()
    }
}

struct WakeSpotify: View {
    var body: some View {
        Button { UIApplication.shared.open(URL(string: "spotify:")!) { if !$0 { UIApplication.shared.open(URL(string: "https://open.spotify.com")!) } } } label: {
            Text("Open Spotify").font(.system(size: 19, weight: .bold)).foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 50).background(.green, in: .capsule)
        }
        .buttonStyle(Press())
        .accessibilityHint("Press play there, then come back here")
    }
}

/// The cover, blurred and dimmed, behind the whole music screen.
struct CoverGround: View {
    let url: URL?
    let image: UIImage?
    var body: some View {
        Color.black.overlay {
            Group {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
                else { AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { LinearGradient(colors: [Color(white: 0.45), Color(white: 0.2)], startPoint: .top, endPoint: .bottom) } }
            }
                .scaleEffect(1.4).blur(radius: 50, opaque: true).saturation(1.4).opacity(0.5)
        }
        .clipped()
    }
}

/// Now Playing on the whole screen. The library is one tap away.
struct MusicPage: View {
    let wide: Bool
    @Environment(Spotify.self) private var spotify
    @Environment(Player.self) private var player
    @Environment(Library.self) private var library

    var body: some View {
        if library.screen == .connect || (!spotify.isLoggedIn && (library.screen == .library || !player.controlsAll)) {
            VStack(alignment: .leading, spacing: 10) {
                if player.controlsAll { RoundButton("Now Playing", "chevron.left") { library.screen = .playing } }
                ConnectSpotify()
            }
            .padding(6).frame(maxHeight: .infinity).onChange(of: spotify.isLoggedIn) { if library.screen == .connect { library.screen = .playing } }
        } else {
            Group { if library.screen == .library { LibraryPage() } else { nowPlaying } }
                .padding(6).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var nowPlaying: some View {
        let layout = wide ? AnyLayout(HStackLayout(spacing: 34)) : AnyLayout(VStackLayout(spacing: 30))
        let song = library.showsLyrics ? sung : nil
        return layout {
            if let song { LyricsView(track: song) }
            else { Artwork(url: player.track?.art, image: player.cover).frame(maxWidth: wide ? 260 : 360, maxHeight: wide ? 260 : 360).shadow(color: .black.opacity(0.4), radius: 17, y: 10) }
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(player.title).font(.system(size: 28, weight: .bold))
                        Text(player.track?.artist ?? player.subtitle).font(.system(size: 19, weight: .medium)).foregroundStyle(.primary.opacity(0.76))
                    }
                    .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    Heart(song: player.track)
                }
                Spacer(minLength: 6)
                // The keys of iOS hide what Spotify says, but a playlist that did not start must say why.
                if let p = player.trouble ?? library.trouble {
                    if p == .asleep { WakeSpotify() }
                    else { Text(p.text).font(.system(size: 17, weight: .semibold)).frame(maxWidth: .infinity, alignment: .leading) }
                } else if let e = spotify.elsewhere {
                    Button { Task { await spotify.moveHere() } } label: {
                        Text("Playing on \(e). Move to this phone").font(.system(size: 17, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity, minHeight: 48).field(24)
                    }
                    .buttonStyle(Press())
                } else if let track = player.track { bar(track) }
                Spacer(minLength: 6)
                if player.trouble != .asleep { Transport(size: 40) }
                Spacer(minLength: 6)
                HStack {
                    if spotify.isLoggedIn {
                        toggle("Shuffle", "shuffle", on: spotify.shuffle) { Task { await spotify.toggleShuffle() } }
                        Spacer()
                        lyricsKey
                        Spacer()
                        RoundButton("Library", "music.note.list") { library.screen = .library }
                    } else {
                        lyricsKey
                        SoftButton("Show song names and covers") { library.screen = .connect }
                    }
                }
            }
            .frame(maxWidth: wide && song != nil ? 290 : .infinity)
            .frame(maxHeight: 280)
        }
        .padding(.horizontal, wide ? 0 : 16)
        .onChange(of: spotify.isPlaying) { if spotify.isPlaying { library.woke() } }
    }

    /// A podcast has no lyrics, and without a name there is nothing to look for.
    private var sung: Track? { player.track.flatMap { $0.isPodcast ? nil : $0 } }
    @ViewBuilder private var lyricsKey: some View {
        if sung != nil { toggle("Lyrics", "quote.bubble.fill", on: library.showsLyrics) { library.showsLyrics.toggle() } }
    }
    private func toggle(_ label: String, _ symbol: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 19, weight: .bold)).foregroundStyle(on ? Color.black : .primary)
                .frame(width: 48, height: 48).background(on ? AnyShapeStyle(.white) : AnyShapeStyle(Color.lift), in: .circle)
        }
        .buttonStyle(Press()).accessibilityLabel(label).accessibilityValue(on ? "On" : "Off")
    }

    private func bar(_ track: Track) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { now in
            let at = player.position(at: now.date)
            HStack(spacing: 12) {
                Text(Format.clock(at))
                Capsule().fill(Color.lift).frame(height: 7).overlay(alignment: .leading) {
                    GeometryReader { g in Capsule().fill(.primary).frame(width: g.size.width * min(1, at / max(track.duration, 1))) }
                }
                Text(Format.clock(track.duration))
            }
            .font(.system(size: 14, weight: .semibold)).monospacedDigit().foregroundStyle(.primary.opacity(0.76))
        }
        .accessibilityHidden(true)
    }
}

struct ConnectSpotify: View {
    @Environment(Settings.self) private var settings
    @Environment(Spotify.self) private var spotify
    @Environment(Player.self) private var player
    @State private var copied = false

    var body: some View {
        @Bindable var settings = settings
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if player.controlsAll {
                    Text("The keys work with every app. iOS keeps the name of the song to itself, so it has to come from the music app.").font(.system(size: 17)).foregroundStyle(.primary.opacity(0.76))
                    if !player.readsAppleMusic { BigButton("Allow Apple Music", .init(red: 0.93, green: 0.18, blue: 0.30), wide: true) { Task { await player.allowAppleMusic() } } }
                }
                Text("Connect Spotify").font(.system(size: 26, weight: .bold))
                step(1, "Open the Spotify developer page and create an app. Tick Web API.")
                HStack(spacing: 8) {
                    small("Open the page") { UIApplication.shared.open(URL(string: "https://developer.spotify.com/dashboard")!) }
                    small(copied ? "Copied" : "Copy redirect URI") { UIPasteboard.general.string = Spotify.redirect; copied = true }
                }
                step(2, "Use \(Spotify.redirect) as the redirect URI.")
                step(3, "Paste the app's Client ID here, then log in.")
                HStack(spacing: 8) {
                    TextField("Client ID", text: $settings.spotifyClientID).font(.system(size: 18, weight: .medium, design: .monospaced))
                        .textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.done)
                        .padding(.horizontal, 18).frame(height: 50).field(25)
                    BigButton(spotify.isLoggingIn ? "Wait" : "Log in", .blue) { Task { await spotify.logIn() } }
                        .disabled(settings.spotifyClientID.trimmingCharacters(in: .whitespaces).isEmpty || spotify.isLoggingIn)
                        .opacity(settings.spotifyClientID.trimmingCharacters(in: .whitespaces).isEmpty ? 0.4 : 1)
                }
                if let p = spotify.problem { Text(p.text).font(.system(size: 17, weight: .semibold)) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(n)").font(.system(size: 18, weight: .bold)).opacity(0.6)
            Text(text).font(.system(size: 18, weight: .medium))
        }
    }
    private func small(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 17, weight: .semibold)).padding(.horizontal, 18).frame(minHeight: 48).field(24)
        }
        .buttonStyle(Press())
    }
}
