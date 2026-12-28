import SwiftUI

/// The driver's whole Spotify, so nobody has to leave Shotgun for a song.
struct LibraryPage: View {
    @Environment(Library.self) private var library
    @Environment(Spotify.self) private var spotify
    @Environment(Player.self) private var player
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                // It stays under an opened list, so the way back ends at the same place.
                front.opacity(library.opened == nil ? 1 : 0).allowsHitTesting(library.opened == nil).accessibilityHidden(library.opened != nil)
                if let opened = library.opened {
                    VStack(spacing: 8) {
                        HStack(spacing: 14) {
                            RoundButton("Back", "chevron.left") { library.close() }
                            VStack(alignment: .leading, spacing: 0) {
                                Text(opened.shelf.name).font(.system(size: 21, weight: .bold))
                                if !opened.shelf.by.isEmpty { Text(opened.shelf.by).font(.system(size: 15)).foregroundStyle(.primary.opacity(0.68)) }
                            }
                            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        SongList(lane: opened.songs, shelf: opened.shelf, empty: "No songs in here") { PlayKeys(play: { library.play(opened.shelf) }, shuffle: { library.play(opened.shelf, shuffled: true) }) }
                    }
                }
            }
            .overlay(alignment: .bottom) { word }
            if library.trouble == .asleep || (!player.controlsAll && spotify.problem == .asleep) { WakeSpotify() }
        }
        .onChange(of: library.opened == nil) { typing = false }
        .onChange(of: library.tab, initial: true) { library.enter() }
        .onChange(of: player.track?.uri) { if library.tab == .queue { library.enter() } }
        .onChange(of: spotify.isPlaying) { if spotify.isPlaying { library.woke() } }
    }

    private var front: some View {
        @Bindable var library = library
        return VStack(spacing: 8) {
            HStack(spacing: 10) {
                RoundButton("Now Playing", "chevron.left") { library.screen = .playing }
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.primary.opacity(0.6))
                    TextField("Search Spotify", text: $library.text, prompt: Text("Search Spotify").foregroundStyle(Color.white.opacity(0.7))).focused($typing).submitLabel(.search).autocorrectionDisabled().frame(maxHeight: .infinity)
                    if !library.text.isEmpty {
                        Button("Clear", systemImage: "xmark.circle.fill") { library.text = "" }.labelStyle(.iconOnly).foregroundStyle(.primary.opacity(0.6)).frame(width: 44, height: 44).contentShape(.rect).buttonStyle(Press())
                    }
                }
                .font(.system(size: 19, weight: .medium)).padding(.leading, 16).padding(.trailing, 4).frame(height: 46).field(23)
            }
            if library.words.isEmpty { tabs; list.id(library.tab) } else { results }
        }
        .task(id: library.words) {
            guard !library.words.isEmpty else { asked = ""; return library.search.clear() }
            // Coming back to an answer needs no new question.
            guard library.words != asked else { return }
            try? await Task.sleep(for: .milliseconds(350))
            if !Task.isCancelled { asked = library.words; library.search.reload() }
        }
    }
    @State private var asked = ""

    private var tabs: some View {
        ScrollViewReader { bar in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Library.Tab.allCases, id: \.self) { tab in
                        let on = library.tab == tab
                        Button { library.tab = tab } label: {
                            Text(tab.rawValue).font(.system(size: 16, weight: .semibold)).foregroundStyle(on ? Color.black : .primary)
                                .padding(.horizontal, 15).frame(height: 44).background(on ? AnyShapeStyle(.white) : AnyShapeStyle(Color.lift), in: .capsule)
                        }
                        .buttonStyle(Press()).accessibilityAddTraits(on ? .isSelected : []).id(tab)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .onChange(of: library.tab, initial: true) { withAnimation { bar.scrollTo(library.tab) } }
        }
    }

    @ViewBuilder private var list: some View {
        if library.tab.needsNewLogin && spotify.oldLogin || library.tab == .recent && spotify.noRecent {
            VStack(spacing: 14) {
                Text(Spotify.Problem.oldLogin.text).font(.system(size: 18, weight: .medium)).multilineTextAlignment(.center)
                BigButton(spotify.isLoggingIn ? "Wait" : "Log in", .blue) { Task { await spotify.logIn() } }.disabled(spotify.isLoggingIn)
            }
            .padding(.horizontal, 20).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            switch library.tab {
            case .recent: ShelfGrid(lane: library.recent, empty: "Nothing played yet", kinds: true)
            case .made: ShelfGrid(lane: library.made, empty: "Play a mix in Spotify, or in Spotify tap Share, Copy link, then Paste here", pasting: true)
            case .playlists: ShelfGrid(lane: library.playlists, empty: "No playlists yet")
            case .albums: ShelfGrid(lane: library.albums, empty: "No saved albums yet")
            case .artists: ShelfGrid(lane: library.artists, empty: "You follow no artists yet")
            case .liked: SongList(lane: library.liked, empty: "No liked songs yet") { PlayKeys(play: { library.play(library.liked.items, from: 0, in: nil) }, shuffle: library.shuffleLiked) }
            case .queue: SongList(lane: library.queue, empty: "Nothing in the queue") { EmptyView() }
            }
        }
    }

    private var results: some View {
        List {
            if let found = library.search.items.first {
                if !found.songs.isEmpty { heading("Songs"); SongRows(songs: found.songs) }
                ForEach(found.shelves, id: \.name) { group in
                    heading(group.name)
                    ForEach(group.all) { shelf in ShelfTile(shelf: shelf).modifier(ListRow()) }
                }
            }
            LaneEnd(lane: library.search, empty: "Nothing found", loads: false).modifier(ListRow())
        }
        .modifier(ListLook())
    }
    private func heading(_ text: String) -> some View {
        Text(text).font(.system(size: 19, weight: .bold)).padding(.top, 8).frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader).modifier(ListRow())
    }

    /// What just happened, over the list for a moment.
    @ViewBuilder private var word: some View {
        let text = spotify.isWaking ? "Waking up Spotify" : library.note ?? library.trouble.flatMap { $0 == .asleep ? nil : $0.text }
        ZStack {
            if let text {
                Text(text).font(.system(size: 17, weight: .semibold)).multilineTextAlignment(.center).padding(.horizontal, 20).padding(.vertical, 12).glass(23, strong: true)
                    .padding(.bottom, 8).transition(.opacity.combined(with: .offset(y: 12)))
                    .onAppear { UIAccessibility.post(notification: .announcement, argument: text) }
            }
        }
        .allowsHitTesting(false).animation(.spring(duration: 0.3), value: text)
    }
}

/// The heart of a song. Nothing is there for a podcast, the driver's own file, or a song of another app.
struct Heart: View {
    let song: Track?
    @Environment(Library.self) private var library
    @Environment(Spotify.self) private var spotify
    @Environment(\.openPage) private var openPage
    var body: some View {
        if let song, song.canLike, let uri = song.uri {
            let on = library.likes[uri] ?? false
            Button {
                // The page with the login explains why it does not work yet.
                if spotify.oldLogin { library.close(); library.text = ""; library.tab = .liked; library.screen = .library; openPage(.music) } else { library.toggleLike(song) }
            } label: {
                Image(systemName: on ? "heart.fill" : "heart").font(.system(size: 21, weight: .semibold)).foregroundStyle(on ? AnyShapeStyle(.green) : AnyShapeStyle(.primary.opacity(0.76)))
                    .contentTransition(.symbolEffect(.replace)).frame(width: 48, height: 48).contentShape(.rect)
            }
            .buttonStyle(Press()).accessibilityLabel(on ? "Remove from Liked Songs" : "Like").accessibilityAddTraits(on ? .isSelected : [])
            .task(id: uri) { library.know([song]) }
        }
    }
}

private struct ListRow: ViewModifier {
    func body(content: Content) -> some View { content.listRowBackground(Color.clear).listRowInsets(.init(top: 3, leading: 0, bottom: 3, trailing: 0)).listRowSeparator(.hidden) }
}
private struct ListLook: ViewModifier {
    func body(content: Content) -> some View {
        content.listStyle(.plain).scrollContentBackground(.hidden).scrollIndicators(.hidden).environment(\.defaultMinListRowHeight, 10)
            .scrollDismissesKeyboard(.immediately)
    }
}

private struct SongList<Top: View>: View {
    let lane: Lane<Track>
    var shelf: Shelf?
    let empty: String
    @ViewBuilder let top: Top
    var body: some View {
        List {
            // A list whose songs are secret can still be played.
            if !lane.items.isEmpty || (shelf != nil && lane.trouble != nil) { top.modifier(ListRow()) }
            SongRows(songs: lane.items, shelf: shelf)
            LaneEnd(lane: lane, empty: empty).modifier(ListRow())
        }
        .modifier(ListLook()).refreshable { await lane.refresh() }
    }
}

private struct PlayKeys: View {
    let play: () -> Void, shuffle: () -> Void
    var body: some View {
        HStack(spacing: 10) { key("Play", "play.fill", play); key("Shuffle play", "shuffle", shuffle) }
    }
    private func key(_ name: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(name, systemImage: symbol).font(.system(size: 17, weight: .semibold)).lineLimit(1).foregroundStyle(.primary).frame(maxWidth: .infinity, minHeight: 48).field(24)
        }
        .buttonStyle(Press())
    }
}

/// Songs in a list. A swipe to the right puts one in the queue.
private struct SongRows: View {
    let songs: [Track]
    var shelf: Shelf?
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    var body: some View {
        // The same song can stand in a list twice.
        ForEach(Array(songs.enumerated()), id: \.offset) { n, song in
            HStack(spacing: 0) {
                Button { library.play(songs, from: n, in: shelf) } label: {
                    HStack(spacing: 12) {
                        Artwork(url: song.art).frame(width: 50, height: 50)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(song.title).font(.system(size: 18, weight: .semibold)).foregroundStyle(song.uri != nil && song.uri == player.track?.uri ? .green : .primary)
                            Text(song.artist).font(.system(size: 15)).foregroundStyle(.primary.opacity(0.68))
                        }
                        .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .foregroundStyle(.primary).frame(minHeight: 56).contentShape(.rect)
                }
                .buttonStyle(Press()).accessibilityIdentifier("song").accessibilityLabel("\(song.title), \(song.artist)")
                .accessibilityActions { if song.isRemote { Button("Add to queue") { library.add(song) } } }
                Heart(song: song)
            }
            .modifier(ListRow())
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                if song.isRemote { Button("Add to queue", systemImage: "text.append") { library.add(song) }.tint(.green) }
            }
        }
    }
}

private struct ShelfGrid: View {
    let lane: Lane<Shelf>
    let empty: String
    var kinds = false, pasting = false
    @Environment(Library.self) private var library
    var body: some View {
        ScrollView(showsIndicators: false) {
            if pasting {
                PasteButton(payloadType: String.self) { links in Task { @MainActor in library.addMade(links.joined(separator: " ")) } }
                    .buttonBorderShape(.capsule).controlSize(.large).padding(.bottom, 10).accessibilityIdentifier("paste")
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 10)], spacing: 10) {
                ForEach(Array(lane.items.enumerated()), id: \.offset) { _, shelf in
                    ShelfTile(shelf: shelf, kinds: kinds).contextMenu { if pasting { Button("Remove", systemImage: "trash", role: .destructive) { library.removeMade(shelf) } } }
                }
            }
            LaneEnd(lane: lane, empty: empty)
        }
        .refreshable { await lane.refresh() }
    }
}

/// A playlist or an album opens, an artist only plays: Spotify tells no songs of an artist.
private struct ShelfTile: View {
    let shelf: Shelf
    var kinds = false
    @Environment(Library.self) private var library
    var body: some View {
        HStack(spacing: 0) {
            Button { if shelf.isLiked { library.tab = .liked } else if shelf.isArtist { play() } else { library.open(shelf) } } label: {
                HStack(spacing: 14) {
                    if shelf.isLiked { Image(systemName: "heart.fill").font(.system(size: 24)).frame(width: 60, height: 60).background(.indigo, in: .rect(cornerRadius: 8)) }
                    else { Artwork(url: shelf.art).frame(width: 60, height: 60) }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(shelf.name).font(.system(size: 17, weight: .semibold)).lineLimit(kinds || shelf.isAlbum ? 1 : 2).multilineTextAlignment(.leading)
                        if kinds || shelf.isAlbum { Text(kinds ? shelf.kind : shelf.by).font(.system(size: 15)).foregroundStyle(.primary.opacity(0.68)).lineLimit(1) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .foregroundStyle(.primary).padding(10).contentShape(.rect)
            }
            .buttonStyle(Press()).accessibilityLabel(shelf.isArtist ? "Play \(shelf.name)" : shelf.name)
            if !shelf.isArtist, !shelf.isLiked {
                Button(action: play) {
                    Image(systemName: "play.fill").font(.system(size: 18, weight: .bold)).foregroundStyle(.primary).frame(width: 46, height: 46).field(23).padding(.trailing, 12).padding(.leading, 2).contentShape(.rect)
                }
                .buttonStyle(Press()).accessibilityLabel("Play \(shelf.name)")
            }
        }
        .field(16)
    }
    private func play() { library.play(shelf); library.screen = .playing }
}

/// The end of a list: loads the next page when it comes on screen, or tells why there is none.
private struct LaneEnd<Item>: View {
    let lane: Lane<Item>
    let empty: String
    /// A search waits for the end of the word instead.
    var loads = true
    var body: some View {
        Group {
            if let trouble = lane.trouble {
                VStack(spacing: 12) {
                    Text(trouble.text).font(.system(size: 18, weight: .medium)).multilineTextAlignment(.center)
                    if trouble != .secret { SoftButton("Try again") { lane.again() }.frame(width: 160) }
                }
                .padding(.vertical, 18)
            } else if lane.hasMore {
                ProgressView().padding(20).id(lane.turn).task(id: [ObjectIdentifier(lane).hashValue, lane.turn]) { if loads { lane.more() } }
            } else if lane.items.isEmpty {
                Text(empty).font(.system(size: 18)).foregroundStyle(.primary.opacity(0.68)).padding(24)
            }
        }
        .frame(maxWidth: .infinity)
    }
}
