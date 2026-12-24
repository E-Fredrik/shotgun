import SwiftUI

struct Artwork: View {
    let url: URL?
    var body: some View {
        AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: {
            Color.white.opacity(0.1).overlay(Image(systemName: "music.note").font(.system(size: 26, weight: .semibold)).opacity(0.5))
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
            key(spotify.isPlaying ? "Pause" : "Play", spotify.isPlaying ? "pause.fill" : "play.fill", 1.15) { await spotify.playPause() }
            key("Next song", "forward.fill", 0.8) { await spotify.next() }
        }
    }
    private func key(_ label: String, _ symbol: String, _ scale: CGFloat, action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: {
            Image(systemName: symbol).font(.system(size: size * scale, weight: .bold)).foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: max(56, size * 1.8)).contentShape(.rect)
        }
        .buttonStyle(Press())
        .accessibilityLabel(label)
    }
}

/// The small player beside the map.
struct NowPlayingCard: View {
    let open: () -> Void
    @Environment(Spotify.self) private var spotify
    var body: some View {
        Panel {
            VStack(spacing: 4) {
                Button(action: open) {
                    HStack(spacing: 12) {
                        Artwork(url: spotify.track?.art).frame(width: 64)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(spotify.track?.title ?? "Spotify").font(.system(size: 19, weight: .bold)).lineLimit(2).minimumScaleFactor(0.85)
                            Text(line).font(.system(size: 15, weight: .medium)).foregroundStyle(.white.opacity(0.75)).lineLimit(2).minimumScaleFactor(0.85)
                        }
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(.white).contentShape(.rect)
                }
                .buttonStyle(Press())
                .accessibilityLabel("Open music. \(spotify.track?.title ?? "") \(line)")
                Spacer(minLength: 0)
                if spotify.isLoggedIn {
                    if spotify.problem == .asleep { WakeSpotify() } else { Transport(size: 30) }
                }
                Spacer(minLength: 0)
            }
            .padding(12)
        }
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
            Text("Open Spotify").font(.system(size: 19, weight: .bold)).foregroundStyle(Color.ground)
                .frame(maxWidth: .infinity, minHeight: 56).background(.white, in: .rect(cornerRadius: 12))
        }
        .buttonStyle(Press())
        .accessibilityHint("Press play there, then come back here")
    }
}

struct MusicPage: View {
    let wide: Bool
    @Environment(Spotify.self) private var spotify
    @Environment(NavModel.self) private var nav

    var body: some View {
        if spotify.isLoggedIn {
            VStack(spacing: 8) {
                Panel { player.padding(14) }
                lists.frame(height: wide ? (nav.guidance == nil ? 128 : 96) : 250)
            }
            .task(id: spotify.problem == nil) { if spotify.playlists.isEmpty { await spotify.loadPlaylists() } }
        } else { Panel { ConnectSpotify().padding(18) } }
    }

    private var player: some View {
        let layout = wide ? AnyLayout(HStackLayout(spacing: 20)) : AnyLayout(VStackLayout(spacing: 12))
        return layout {
            Artwork(url: spotify.track?.art).frame(maxWidth: wide ? 210 : .infinity, maxHeight: .infinity)
            VStack(spacing: 6) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(spotify.track?.title ?? "Nothing playing").font(.system(size: 26, weight: .bold)).lineLimit(1)
                        Text(spotify.track?.artist ?? "Pick a playlist below").font(.system(size: 18, weight: .medium)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Button { Task { await spotify.toggleShuffle() } } label: {
                        Image(systemName: "shuffle").font(.system(size: 20, weight: .bold)).foregroundStyle(spotify.shuffle ? Color.ground : .white)
                            .frame(width: 54, height: 54).background(spotify.shuffle ? .white : .white.opacity(0.1), in: .circle)
                    }
                    .buttonStyle(Press())
                    .accessibilityLabel("Shuffle").accessibilityValue(spotify.shuffle ? "On" : "Off")
                }
                if let p = spotify.problem {
                    if p == .asleep { WakeSpotify() }
                    else { Text(p.text).font(.system(size: 17, weight: .semibold)).frame(maxWidth: .infinity, alignment: .leading) }
                } else if let e = spotify.elsewhere {
                    Button { Task { await spotify.moveHere() } } label: {
                        Text("Playing on \(e). Move to this phone").font(.system(size: 17, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity, minHeight: 48).background(.white.opacity(0.14), in: .rect(cornerRadius: 12))
                    }
                    .buttonStyle(Press())
                } else if let track = spotify.track { bar(track) }
                if spotify.problem != .asleep { Transport(size: 36) }
            }
        }
    }

    private func bar(_ track: Track) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { now in
            let at = spotify.position(at: now.date)
            HStack(spacing: 10) {
                Text(Format.clock(at))
                Capsule().fill(.white.opacity(0.18)).frame(height: 6).overlay(alignment: .leading) {
                    GeometryReader { g in Capsule().fill(.white).frame(width: g.size.width * min(1, at / max(track.duration, 1))) }
                }
                Text(Format.clock(track.duration))
            }
            .font(.system(size: 14, weight: .semibold)).monospacedDigit().foregroundStyle(.white.opacity(0.85))
        }
        .accessibilityHidden(true)
    }

    private var lists: some View {
        ScrollView(wide ? .horizontal : .vertical, showsIndicators: false) {
            let grid = wide ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 8))
            grid {
                ForEach(spotify.playlists) { list in
                    Button { Task { await spotify.play(list) } } label: {
                        HStack(spacing: 12) {
                            Artwork(url: list.art).frame(width: wide ? 72 : 56)
                            Text(list.name).font(.system(size: 19, weight: .semibold)).lineLimit(wide ? 3 : 1).multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(.white).padding(12)
                        .frame(width: wide ? 210 : nil).frame(maxHeight: .infinity)
                        .background(Color.panel, in: .rect(cornerRadius: 16))
                    }
                    .buttonStyle(Press())
                    .accessibilityLabel("Play \(list.name)")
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
                        .padding(.horizontal, 14).frame(height: 56).background(.white.opacity(0.1), in: .rect(cornerRadius: 12))
                    BigButton(spotify.isLoggingIn ? "Wait" : "Log in", .white, dark: true) { Task { await spotify.logIn() } }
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
            Text(title).font(.system(size: 17, weight: .semibold)).foregroundStyle(.white).padding(.horizontal, 16).frame(minHeight: 48)
                .background(.white.opacity(0.14), in: .rect(cornerRadius: 12))
        }
        .buttonStyle(Press())
    }
}
