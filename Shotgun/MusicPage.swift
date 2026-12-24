import SwiftUI

struct Artwork: View {
    let url: URL?
    var body: some View {
        AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: {
            LinearGradient(colors: [.pink, .red], startPoint: .top, endPoint: .bottom).overlay(Image(systemName: "music.note").font(.system(size: 24, weight: .semibold)).foregroundStyle(.white))
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(.rect(cornerRadius: 10))
        .accessibilityHidden(true)
    }
}

struct Transport: View {
    var size: CGFloat
    @Environment(Spotify.self) private var spotify
    var body: some View {
        HStack(spacing: 0) {
            key("Previous song", "backward.fill", 0.8) { await spotify.previous() }
            key(spotify.isPlaying ? "Pause" : "Play", spotify.isPlaying ? "pause.fill" : "play.fill", 1.2) { await spotify.playPause() }
            key("Next song", "forward.fill", 0.8) { await spotify.next() }
        }
    }
    private func key(_ label: String, _ symbol: String, _ scale: CGFloat, action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: {
            Image(systemName: symbol).font(.system(size: size * scale, weight: .bold)).contentTransition(.symbolEffect(.replace))
                .frame(maxWidth: .infinity, minHeight: max(50, size * 1.8)).contentShape(.rect)
        }
        .buttonStyle(Press()).accessibilityLabel(label)
    }
}

/// The player on the dashboard: cover, song, progress, keys.
struct NowPlayingCard: View {
    let open: () -> Void
    @Environment(Spotify.self) private var spotify
    var body: some View {
        GeometryReader { box in
            let tall = box.size.height > 146
            VStack(spacing: 4) {
                Button(action: open) {
                    let layout = tall ? AnyLayout(VStackLayout(spacing: 3)) : AnyLayout(HStackLayout(spacing: 12))
                    layout {
                        Artwork(url: spotify.track?.art).frame(height: tall ? min(96, max(40, box.size.height - 124)) : 48)
                        VStack(alignment: tall ? .center : .leading, spacing: 0) {
                            Text(spotify.track?.title ?? "Spotify").font(.system(size: 18, weight: .semibold))
                            Text(line).font(.system(size: 15)).foregroundStyle(.primary.opacity(0.68))
                        }
                        .lineLimit(1).frame(maxWidth: .infinity, alignment: tall ? .center : .leading)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(Press()).accessibilityLabel("Open music. \(spotify.track?.title ?? "") \(line)")
                if spotify.isLoggedIn {
                    if spotify.problem == .asleep { WakeSpotify() } else {
                        TimelineView(.periodic(from: .now, by: 1)) { now in
                            ProgressView(value: spotify.track == nil ? 0 : min(1, spotify.position(at: now.date) / max(1, spotify.track!.duration))).tint(.primary.opacity(0.7))
                        }
                        .accessibilityHidden(true)
                        Transport(size: 25)
                    }
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 8).frame(width: box.size.width, height: box.size.height)
        }
        .card()
    }
    private var line: String {
        if !spotify.isLoggedIn { return "Tap to connect" }
        if let p = spotify.problem { return p.text }
        if let e = spotify.elsewhere { return "On \(e)" }
        return spotify.track?.artist ?? "Nothing playing"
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
    var body: some View {
        Color.black.overlay {
            AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { LinearGradient(colors: [.pink, .purple], startPoint: .topLeading, endPoint: .bottomTrailing) }
                .scaleEffect(1.4).blur(radius: 50, opaque: true).saturation(1.4).opacity(0.5)
        }
        .clipped()
    }
}

/// Now Playing on the whole screen. The playlists are one tap away.
struct MusicPage: View {
    let wide: Bool
    @Environment(Spotify.self) private var spotify
    @State private var browsing = false

    var body: some View {
        if spotify.isLoggedIn {
            Group { if browsing { playlists } else { player } }
                .padding(6).frame(maxWidth: .infinity, maxHeight: .infinity)
                .task(id: spotify.problem == nil) { if spotify.playlists.isEmpty { await spotify.loadPlaylists() } }
        } else { ConnectSpotify().padding(6).frame(maxHeight: .infinity) }
    }

    private var player: some View {
        let layout = wide ? AnyLayout(HStackLayout(spacing: 34)) : AnyLayout(VStackLayout(spacing: 30))
        return layout {
            Artwork(url: spotify.track?.art).frame(maxWidth: wide ? 260 : 360, maxHeight: wide ? 260 : 360).shadow(color: .black.opacity(0.4), radius: 17, y: 10)
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(spotify.track?.title ?? "Nothing playing").font(.system(size: 28, weight: .bold))
                    Text(spotify.track?.artist ?? "Pick one of your playlists").font(.system(size: 19, weight: .medium)).foregroundStyle(.primary.opacity(0.76))
                }
                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                Spacer(minLength: 6)
                if let p = spotify.problem {
                    if p == .asleep { WakeSpotify() }
                    else { Text(p.text).font(.system(size: 17, weight: .semibold)).frame(maxWidth: .infinity, alignment: .leading) }
                } else if let e = spotify.elsewhere {
                    Button { Task { await spotify.moveHere() } } label: {
                        Text("Playing on \(e). Move to this phone").font(.system(size: 17, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity, minHeight: 48).field(24)
                    }
                    .buttonStyle(Press())
                } else if let track = spotify.track { bar(track) }
                Spacer(minLength: 6)
                if spotify.problem != .asleep { Transport(size: 40) }
                Spacer(minLength: 6)
                HStack {
                    Button { Task { await spotify.toggleShuffle() } } label: {
                        Image(systemName: "shuffle").font(.system(size: 19, weight: .bold)).foregroundStyle(spotify.shuffle ? Color.black : .primary)
                            .frame(width: 48, height: 48).background(spotify.shuffle ? AnyShapeStyle(.white) : AnyShapeStyle(Color.lift), in: .circle)
                    }
                    .buttonStyle(Press()).accessibilityLabel("Shuffle").accessibilityValue(spotify.shuffle ? "On" : "Off")
                    Spacer()
                    RoundButton("Playlists", "list.bullet") { browsing = true }
                }
            }
            .frame(maxHeight: 280)
        }
        .padding(.horizontal, wide ? 0 : 16)
    }

    private func bar(_ track: Track) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { now in
            let at = spotify.position(at: now.date)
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

    private var playlists: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                RoundButton("Now Playing", "chevron.left") { browsing = false }
                Text("Playlists").font(.system(size: 22, weight: .bold))
            }
            ScrollView(showsIndicators: false) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 12)], spacing: 12) {
                    ForEach(spotify.playlists) { list in
                        Button { browsing = false; Task { await spotify.play(list) } } label: {
                            HStack(spacing: 14) {
                                Artwork(url: list.art).frame(width: 60, height: 60)
                                Text(list.name).font(.system(size: 17, weight: .semibold)).lineLimit(2).multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                            }
                            .foregroundStyle(.primary).padding(10).field(16)
                        }
                        .buttonStyle(Press()).accessibilityLabel("Play \(list.name)")
                    }
                }
            }
        }
    }
}

struct ConnectSpotify: View {
    @Environment(Settings.self) private var settings
    @Environment(Spotify.self) private var spotify
    @State private var copied = false

    var body: some View {
        @Bindable var settings = settings
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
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
