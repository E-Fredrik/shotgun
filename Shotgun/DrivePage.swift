import MapKit
import SwiftUI

/// What the search page is open for.
struct SearchGoal: Identifiable {
    enum Use { case go, stop, home, work }
    var use = Use.go
    var kind: PlaceSearch.Kind?
    var id: String { "\(use)\(kind?.name ?? "")" }
    var title: String {
        switch use {
        case .go: "Search Maps"
        case .stop: "Add a stop"
        case .home: "Set Home"
        case .work: "Set Work"
        }
    }
}

/// The map with what to do. On the dashboard they are cards next to the player, in Maps the map fills the screen
/// and the cards float on the side away from the dock.
struct DrivePage: View {
    let wide: Bool
    let full: Bool
    let area: EdgeInsets
    /// The cards move by this against burning in. The big map does not.
    let nudge: CGSize
    @Binding var page: Page
    @Binding var following: Bool
    @Binding var search: SearchGoal?
    /// Turns to the app pages. On the cards only: the map takes swipes itself.
    let pager: Pager
    let across: CGFloat
    let leaving: Leaving
    @Environment(Settings.self) private var settings
    @State private var zoom = 0
    @Environment(NavModel.self) private var nav
    @State private var planHeight: CGFloat = 0
    @State private var tripHeight: CGFloat = 0
    @Environment(RoadNews.self) private var news
    @Environment(Tips.self) private var tips
    @Environment(Player.self) private var player
    /// News or a hint takes the bottom of the map.
    private var boxed: Bool { news.alert != nil || (tips.now != nil && !choosing) }
    @State private var newsHeight: CGFloat = 0
    /// How much of the map the news takes now. Only the edge of the map moves, the map itself keeps its size.
    @State private var cut: CGFloat = 0
    @State private var justLeft = false

    private var choosing: Bool {
        switch nav.phase {
        case .loading, .preview, .failed: true
        default: false
        }
    }
    /// Choosing a route needs the whole column.
    private var planOnly: Bool { wide && choosing }
    /// What the cards cover. The car and the route stay in the rest.
    private var covered: EdgeInsets {
        let trip = (nav.isDriving ? tripHeight + 14 : 0) + (boxed ? newsHeight + 10 : 0)
        if !full { return .init(top: 0, leading: 0, bottom: trip, trailing: 0) }
        if wide { return .init(top: area.top, leading: area.leading + Dashboard.panel + 10, bottom: area.bottom, trailing: area.trailing) }
        return .init(top: area.top + planHeight + 10, leading: 0, bottom: area.bottom + trip, trailing: 0)
    }

    var body: some View {
        Dashboard(wide: wide, full: full, planOnly: planOnly, area: area.moved(by: nudge), cut: cut) {
            // Only one of the two maps runs. Guidance lives in NavModel and goes on either way.
            ZStack {
                if settings.googleMap { GoogleLayer(covered: covered, small: !full, zoom: zoom, following: $following) }
                else {
                    AppleMap(following: $following, covered: covered, zoom: zoom, open: full ? nil : { page = .drive })
                        // HERE asks for its name on every map with its data.
                        .overlay(alignment: .bottom) {
                            if nav.traffic.isOn, nav.traffic.usesHere, !nav.traffic.roads.isEmpty {
                                Text("© \(String(Calendar.current.component(.year, from: .now))) HERE").font(.system(size: 10)).foregroundStyle(.secondary).padding(.bottom, covered.bottom + 4).padding(.leading, covered.leading).allowsHitTesting(false)
                            }
                        }
                }
            }
                .transaction { $0.animation = nil }
                .overlay(alignment: .top) { if !full { MapSwitch(upright: false).padding(.top, 10) } }
                .overlay(alignment: .topLeading) { if !full { VStack(alignment: .leading, spacing: 8) { SpeedBadge().allowsHitTesting(false); if !choosing { WeatherBadge() } }.padding(10) } }
                .overlay(alignment: .topTrailing) {
                    if !full {
                        VStack(spacing: 10) {
                            MapButton(symbol: "arrow.up.left.and.arrow.down.right", size: 44) { page = .drive }.accessibilityLabel("Open Maps")
                            TrafficButton(size: 44)
                            DashcamButton(size: 44)
                            if !following { MapButton(symbol: "location.fill", color: .blue, size: 44) { following = true }.accessibilityLabel("Centre the map on me") }
                        }
                        .padding(10)
                    }
                }
                .clipShape(CutCard(radius: full ? 0 : 22, cut: full ? 0 : cut))
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { if !full { leaving.map = $0 } }
            PlanCard(wide: wide, full: full, search: $search, page: $page).onGeometryChange(for: CGFloat.self, of: \.size.height) { planHeight = $0 }
                .modifier(Swipes(pager: pager, width: across, on: !full))
            ZStack { if !full, !planOnly { NowPlayingCard { page = .music }.allowsHitTesting(!justLeft) } }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { if !full { leaving.player = $0 } }
                // With music a swipe here changes the song.
                .modifier(Swipes(pager: pager, width: across, on: !full && !player.canSkip))
            VStack {
                if nav.isDriving, let g = nav.guidance {
                    TripBar(guidance: g, full: full, openMaps: { page = .drive }, addStop: { search = SearchGoal(use: .stop) })
                        .id(full).onGeometryChange(for: CGFloat.self, of: \.size.height) { tripHeight = $0 }
                }
            }
            VStack(spacing: 12) { if full { MapTools(following: $following, zoom: $zoom) } }
            VStack {
                if let item = news.alert {
                    NewsBox(item: item, floating: full).id(item.id).onGeometryChange(for: CGFloat.self, of: \.size.height) { newsHeight = $0; move(to: $0 + 10) }
                        .transition(.opacity.combined(with: .scale(0.92, anchor: .bottom)))
                } else if boxed, let tip = tips.now {
                    TipBox(tip: tip, floating: full).id(tip.id).onGeometryChange(for: CGFloat.self, of: \.size.height) { newsHeight = $0; move(to: $0 + 10) }
                        .transition(.opacity.combined(with: .scale(0.92, anchor: .bottom)))
                }
            }
            .animation(.smooth(duration: 0.35), value: news.alert).animation(.smooth(duration: 0.35), value: tips.now)
        }
        // The player gives its place to the choice of the route and gets it back. The map card keeps its size meanwhile.
        .animation(.smooth(duration: 0.4), value: planOnly)
        // It comes back right under the finger that pressed Go. A double tap must not open Music.
        .onChange(of: planOnly) { justLeft = !planOnly }
        .task(id: justLeft) { if justLeft { try? await Task.sleep(for: .milliseconds(700)); justLeft = false } }
        .onChange(of: covered, initial: true) { if full { leaving.covered = covered } }
        .onChange(of: boxed) { if !boxed { move(to: 0) } }
    }
}

extension DrivePage {
    private func move(to size: CGFloat) { withAnimation(.smooth(duration: 0.35)) { cut = size } }
}

/// The map card with a piece cut off at the bottom.
struct CutCard: Shape {
    var radius: CGFloat, cut: CGFloat
    var animatableData: CGFloat { get { cut } set { cut = newValue } }
    func path(in r: CGRect) -> Path { Path(roundedRect: CGRect(x: r.minX, y: r.minY, width: r.width, height: max(0, r.height - cut)), cornerRadius: radius, style: .continuous) }
}

/// Places map, plan, player, arrival bar and map buttons. One layout for everything, so the map is never made again.
struct Dashboard: Layout {
    static let panel: CGFloat = 330
    var wide: Bool, full: Bool, planOnly: Bool
    var area: EdgeInsets
    var cut: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }
    func placeSubviews(in all: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let gap: CGFloat = 10
        let r = CGRect(x: all.minX + area.leading, y: all.minY + area.top, width: max(0, all.width - area.leading - area.trailing), height: max(0, all.height - area.top - area.bottom))
        let map = subviews[0], plan = subviews[1], player = subviews[2], trip = subviews[3], tools = subviews[4], news = subviews[5]
        func put(_ s: LayoutSubview, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) { s.place(at: CGPoint(x: x, y: y), proposal: .init(width: max(0, w), height: max(0, h))) }
        func high(_ s: LayoutSubview, _ w: CGFloat) -> CGFloat { s.sizeThatFits(.init(width: w, height: nil)).height }
        if full {
            let w = wide ? min(Self.panel, r.width) : r.width, tripHigh = high(trip, w), size = tools.sizeThatFits(.unspecified)
            put(map, all.minX, all.minY, all.width, all.height)
            put(plan, r.minX, r.minY, w, high(plan, w))
            put(player, r.minX, r.minY, w, 132)
            put(trip, r.minX, r.maxY - tripHigh, w, tripHigh)
            let newsHigh = high(news, w)
            put(news, r.minX, r.maxY - tripHigh - newsHigh - (tripHigh > 0 ? gap : 0), w, newsHigh)
            // Speed in the top corner, buttons in the bottom one: a street name under the car reaches neither.
            if wide { put(tools, r.maxX - size.width - 2, r.minY, size.width, r.height - 4) }
            else { put(tools, r.maxX - size.width - 2, r.maxY - size.height - tripHigh - cut - 26, size.width, size.height) }
            return
        }
        let card: CGRect
        if wide {
            let left = (r.width - gap) * 0.395, half = (r.height - gap) / 2
            put(plan, r.minX, r.minY, left, planOnly ? r.height : half)
            put(player, r.minX, r.minY + half + gap, left, half)
            card = CGRect(x: r.minX + left + gap, y: r.minY, width: r.width - left - gap, height: r.height)
        } else {
            let planHigh = high(plan, r.width), playerHigh: CGFloat = 132
            put(plan, r.minX, r.minY, r.width, planHigh)
            put(player, r.minX, r.maxY - playerHigh, r.width, playerHigh)
            card = CGRect(x: r.minX, y: r.minY + planHigh + gap, width: r.width, height: max(0, r.height - planHigh - playerHigh - 2 * gap))
        }
        put(map, card.minX, card.minY, card.width, card.height)
        let tripHigh = high(trip, card.width - 20)
        put(trip, card.minX + 10, card.maxY - cut - tripHigh - 10, card.width - 20, tripHigh)
        let newsHigh = high(news, card.width)
        put(news, card.minX, card.maxY - newsHigh, card.width, newsHigh)
        put(tools, card.maxX, card.minY, 0, 0)
    }
}

/// How fast the car goes. Two lines instead of a number when the phone does not know.
struct SpeedBadge: View {
    @Environment(Settings.self) private var settings
    @Environment(NavModel.self) private var nav
    var body: some View {
        TimelineView(.periodic(from: .now, by: 2)) { now in
            let known = nav.trouble(at: now.date) == nil ? nav.speed : nil, speed = known.map(String.init) ?? "--"
            let fast = settings.speedLimit > 0 && (known ?? 0) > settings.speedLimit
            VStack(spacing: 0) {
                Text(speed).font(.system(size: 24, weight: .bold)).monospacedDigit()
                Text("km/h").font(.system(size: 12, weight: .semibold))
            }
            .frame(width: 58, height: 58)
            .background { if fast { Circle().fill(Color(red: 0.88, green: 0.12, blue: 0.12)) } else { Color.clear.glass(29, strong: true) } }
            .sensoryFeedback(.warning, trigger: fast) { _, now in now }
            .accessibilityElement(children: .ignore).accessibilityLabel("Speed \(speed)\(fast ? ", too fast" : "")").accessibilityIdentifier("speed")
        }
    }
}

/// The round buttons at the edge of the big map.
struct MapTools: View {
    @Binding var following: Bool
    @Binding var zoom: Int
    @Environment(Settings.self) private var settings
    @Environment(GoogleDrive.self) private var google
    @Environment(NavModel.self) private var nav
    var body: some View {
        // Beside the speed: below it the buttons need all the height.
        SpeedBadge().overlay(alignment: .leading) { DashcamButton(size: 50).offset(x: -58) }
        Spacer(minLength: 0)
        // Side by side: one above the other, they need more height than a phone on its side has.
        TrafficButton(size: 50).overlay(alignment: .trailing) {
            if !following || (settings.googleMap && google.isUsable) { MapButton(symbol: "location.fill", color: .blue) { if settings.googleMap, google.isUsable { google.follow() }; following = true }.accessibilityLabel("Centre the map on me").offset(x: -62) }
        }
        MapSwitch(upright: true)
        VStack(spacing: 0) {
            half("plus") { zoom += 1 }.accessibilityLabel("Zoom in")
            Rectangle().fill(.white.opacity(0.18)).frame(width: 30, height: 1)
            half("minus") { zoom -= 1 }.accessibilityLabel("Zoom out")
        }
        .glass(25, strong: true)
    }
    private func half(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 20, weight: .semibold)).frame(width: 50, height: 48).contentShape(.rect) }.buttonStyle(Press())
    }
}

/// Apple's map or Google's with live traffic, one tap apart. On the dashboard and in Maps, and remembered.
struct MapSwitch: View {
    let upright: Bool
    @Environment(Settings.self) private var settings
    @Environment(NavModel.self) private var nav
    var body: some View {
        let layout = upright ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        layout {
            side("Apple Maps", "com.apple.Maps", google: false).accessibilityValue(nav.traffic.isOn && !nav.traffic.roads.isEmpty ? "Colours on the map" : "")
            side("Google Maps with traffic", "com.google.Maps", google: true)
        }
        .padding(3).glass(25, strong: true)
    }
    private func side(_ name: String, _ bundle: String, google: Bool) -> some View {
        let on = settings.googleMap == google
        return Button { settings.googleMap = google } label: {
            AppIcon(symbol: "map.fill", color: google ? .green : .blue, size: 28, bundle: bundle).opacity(on ? 1 : 0.55)
                .frame(width: 44, height: 44).background(.white.opacity(on ? 0.3 : 0), in: .circle).contentShape(.circle)
        }
        .buttonStyle(Press()).accessibilityLabel("Show \(name)").accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Turns the colours of the traffic on and off, on both maps. Blue when they are on.
struct TrafficButton: View {
    let size: CGFloat
    @Environment(Settings.self) private var settings
    @Environment(NavModel.self) private var nav
    @Environment(\.openSheet) private var openSheet
    var body: some View {
        // Google's map has its own traffic. Ours needs a key.
        let possible = settings.googleMap || !nav.traffic.needsKey, on = settings.traffic && possible
        Button { if possible { nav.toggleTraffic() } else { openSheet(.traffic) } } label: {
            Capsule().strokeBorder(.white, lineWidth: 2).frame(width: size * 0.25, height: size * 0.5)
                .overlay { VStack(spacing: size * 0.045) { ForEach(0..<3, id: \.self) { _ in Circle().fill(.white).frame(width: size * 0.08) } } }
                .frame(width: size, height: size).background { if on { Circle().fill(.blue) } else { Color.clear.glass(size / 2, strong: true) } }.contentShape(.circle)
        }
        .buttonStyle(Press()).accessibilityLabel("Traffic").accessibilityValue(on ? "On" : "Off").accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct MapButton: View {
    let symbol: String
    var color = Color.primary
    var size: CGFloat = 50
    let action: () -> Void
    var body: some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: size * 0.38, weight: .semibold)).foregroundStyle(color).frame(width: size, height: size).glass(size / 2, strong: true) }
            .buttonStyle(Press())
    }
}

struct PlanCard: View {
    let wide: Bool
    let full: Bool
    @Binding var search: SearchGoal?
    @Binding var page: Page
    @Environment(Settings.self) private var settings
    @Environment(NavModel.self) private var nav
    @Environment(Agenda.self) private var agenda
    @Environment(Tips.self) private var tips

    var body: some View {
        content.padding(14).frame(maxWidth: .infinity, maxHeight: wide && !full ? .infinity : nil).panel(floating: full)
    }

    @ViewBuilder private var content: some View {
        switch nav.phase {
        case .idle:
            VStack(spacing: 16) {
                if nav.permission == .denied || nav.permission == .restricted {
                    BigButton("Turn on location", .blue, wide: true) { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) }
                }
                TimelineView(.everyMinute) { now in
                    let due = agenda.next.flatMap { $0.isDue(at: now.date) ? $0 : nil }
                    HStack(spacing: 8) {
                        Button { search = SearchGoal() } label: {
                            if due == nil, tips.habit == nil {
                                Label("Search Maps", systemImage: "magnifyingglass").font(.system(size: 19, weight: .medium))
                                    .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading).padding(.horizontal, 16).field(25)
                            } else { Image(systemName: "magnifyingglass").font(.system(size: 19, weight: .medium)).frame(width: 50, height: 50).field(25) }
                        }
                        .buttonStyle(Press()).accessibilityLabel("Search Maps")
                        if let due { LeaveButton(appointment: due, now: now.date) } else if let habit = tips.habit { HabitButton(habit: habit) }
                    }
                }
                HStack(spacing: 0) {
                    spot("Home", "house.fill", settings.home, .home)
                    spot("Work", "briefcase.fill", settings.work, .work)
                    ForEach(PlaceSearch.nearby.prefix(2)) { kind in Chip(kind.name, kind.symbol, kind.color) { search = SearchGoal(kind: kind) } }
                }
                // In Maps there is room for the places of before.
                if full, !(settings.recents.isEmpty && settings.favorites.isEmpty) {
                    let rows = Set(settings.recents.map(\.id) + settings.favorites.map(\.id)).count
                    ScrollView(showsIndicators: false) { KeptPlaces(small: true) { nav.choose($0) } }
                        .frame(height: min(CGFloat(rows) * 48 + (settings.favorites.isEmpty || settings.recents.allSatisfy(settings.isFavorite) ? 28 : 56), wide ? 176 : 230)).padding(.top, -8)
                }
            }
        case .driving:
            if let g = nav.guidance {
                Button { page = .drive } label: { TimelineView(.periodic(from: .now, by: 2)) { TurnCard(guidance: g, rerouting: nav.rerouting, trouble: nav.trouble(at: $0.date), near: nav.isTurnNear(at: $0.date)) }.contentShape(.rect) }.buttonStyle(Press()).accessibilityIdentifier("turn")
            }
        case .loading(let place):
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) { PlaceTitle(title: place.name, detail: "Finding the way", lines: 1); ProgressView().frame(width: 40); RoundButton("Close", "xmark") { nav.end() } }
                StopList()
            }
        case .preview(let place): RouteChoice(place: place, addStop: { search = SearchGoal(use: .stop) })
        case .arrived(let place):
            HStack(spacing: 8) { PlaceTitle(title: place.name, detail: nav.walking ? "Your car is here." : "You have arrived. Your parking spot is saved.", lines: 3); BigButton("Done", .blue) { nav.end() } }
        case .failed(let place, let reason):
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    PlaceTitle(title: place.name, detail: reason, lines: 4)
                    RoundButton("Close", "xmark") { nav.end() }
                }
                StopList()
                BigButton("Try again", .blue, wide: true) { nav.retry() }
            }
        }
    }

    private func spot(_ name: String, _ symbol: String, _ place: Place?, _ use: SearchGoal.Use) -> some View {
        Chip(name, symbol, .blue) { if let place { nav.choose(place) } else { search = SearchGoal(use: use) } }
            .accessibilityLabel(place == nil ? "Set \(name)" : "Go to \(name)")
    }
}

/// Arrival, time and distance. In Maps, a tap shows what can be done on the way.
struct TripBar: View {
    let guidance: Guidance
    let full: Bool
    let openMaps: () -> Void
    let addStop: () -> Void
    @Environment(Settings.self) private var settings
    @Environment(NavModel.self) private var nav
    @State private var open = false

    var body: some View {
        VStack(spacing: 8) {
            if open {
                StopList()
                HStack(spacing: 10) {
                    RoundButton(settings.muted ? "Turn voice on" : "Turn voice off", settings.muted ? "speaker.slash.fill" : "speaker.wave.2.fill") { nav.toggleMute() }
                    ShareLink(item: "On my way to \(nav.phase.place?.name ?? "you"). I should arrive around \(arrival).") { RoundButton.face("square.and.arrow.up") }
                        .buttonStyle(Press()).accessibilityLabel("Share arrival time")
                    SoftButton("Add stop", action: addStop)
                    BigButton("End", .red) { nav.end() }.accessibilityLabel("End trip")
                }
            }
            Button { if full { withAnimation(.spring(duration: 0.3, bounce: 0)) { open.toggle() } } else { openMaps() } } label: {
                Group { if full { stacked } else { line } }
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                    .padding(.trailing, full ? 30 : 0).padding(.leading, 6).frame(maxWidth: .infinity, minHeight: full ? 58 : 48)
                    .overlay(alignment: .trailing) { if full { Image(systemName: "chevron.up").font(.system(size: 14, weight: .bold)).foregroundStyle(.primary.opacity(0.68)).rotationEffect(.degrees(open ? 180 : 0)).padding(.trailing, 6) } }
                    .contentShape(.rect)
            }
            .buttonStyle(Press()).accessibilityLabel(full ? "Trip options" : "Arrival")
            .accessibilityValue("\(arrival) arrival, \(Format.duration(guidance.remainingTime)), \(Format.distance(guidance.remainingDistance))")
        }
        .padding(.horizontal, 10).padding(.top, open ? 12 : 0)
        .modifier(TripGround(full: full))
    }

    private var line: some View {
        HStack(spacing: 18) {
            Text("\(arrival) arrival"); Text(Format.duration(guidance.remainingTime)); Text(Format.distance(guidance.remainingDistance))
        }
        .font(.system(size: 19, weight: .semibold))
    }
    /// The number over its unit, like on the car screen.
    private var stacked: some View {
        let minutes = max(1, Int((guidance.remainingTime / 60).rounded())), far = Format.distance(guidance.remainingDistance).split(separator: " ")
        return HStack(spacing: 0) {
            fact(arrival, "arrival")
            Spacer(minLength: 8)
            if minutes < 60 { fact("\(minutes)", "min") } else { fact("\(minutes / 60):" + String(format: "%02d", minutes % 60), "h") }
            if nav.jamDelay >= 60 { Spacer(minLength: 8); fact("+\(Int(nav.jamDelay / 60))", "min jams").foregroundStyle(.red) }
            Spacer(minLength: 8)
            fact(String(far.first ?? ""), String(far.last ?? ""))
        }
        .padding(.horizontal, 6)
    }
    private func fact(_ value: String, _ unit: String) -> some View {
        VStack(spacing: 0) { Text(value).font(.system(size: 23, weight: .semibold)); Text(unit).font(.system(size: 14, weight: .medium)).opacity(0.68) }
    }
    private var arrival: String { Date.now.addingTimeInterval(guidance.remainingTime).formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)) }
}

private struct TripGround: ViewModifier {
    let full: Bool
    func body(content: Content) -> some View {
        if full { content.panel(floating: true) } else { content.glass(24, strong: true) }
    }
}

struct AppleMap: View {
    @Binding var following: Bool
    let covered: EdgeInsets
    /// Goes up to zoom in and down to zoom out.
    let zoom: Int
    /// On the dashboard a tap opens Maps.
    let open: (() -> Void)?
    @Environment(Settings.self) private var settings
    @Environment(NavModel.self) private var nav
    @Environment(LiveFriends.self) private var live
    @Environment(\.isDay) private var isDay
    /// Not the one that follows by itself: that zooms out to three kilometres.
    @State private var camera = MapCameraPosition.automatic
    @State private var tapped: MapFeature?
    @State private var seen: MapCamera?
    @State private var moves = 0
    /// The map stood at the driver once, close enough to read.
    @State private var placed = false
    /// How much closer or farther than normal the driver wants the map while driving.
    @State private var scale = 1.0
    /// The traffic is drawn by `TrafficLines`.
    @State private var painted = true

    var body: some View {
        touchable
            .onChange(of: nav.location, initial: true) { if placed || nav.location == nil || nav.isDriving { track() } else { aim() } }
            .onChange(of: painted) { if painted { aim() } }
            .onChange(of: nav.phase) { aim() }
            .onChange(of: nav.chosen) { aim() }
            .onChange(of: covered) { aim() }
            .onChange(of: nav.stops) { aim() }
            .onChange(of: live.wanted) {
                guard let place = live.wanted else { return }
                live.wanted = nil; following = false; camera = .camera(MapCamera(centerCoordinate: place.coordinate, distance: 3000))
            }
            .onChange(of: following) { if following { if !nav.isDriving { scale = 1 }; aim() } }
    }

    private var drawn: some View {
        Map(position: $camera, interactionModes: [.pan, .zoom, .rotate], selection: $tapped) {
            if case .preview = nav.phase {
                ForEach(nav.journeys.filter { $0.id != nav.journey?.id }) { self.road($0, .blue.opacity(0.35), 8) }
            }
            // Under the route: that has the colours of its own traffic.
            if nav.traffic.isOn, !painted {
                ForEach(nav.traffic.roads.prefix(200)) { road in
                    MapPolyline(road.line).stroke(road.flow.color, style: .init(lineWidth: 4, lineCap: .round, lineJoin: .round))
                }
                ForEach(nav.traffic.jams) { jam in
                    MapPolyline(coordinates: jam.road).stroke(Traffic.color(jam.level), style: .init(lineWidth: 5, lineCap: .round, lineJoin: .round, dash: jam.level == .closed ? [2, 9] : []))
                }
            }
            // The road still to come.
            // On the way `CarPilot` draws it: this map takes a line away before it shows the new one, and the road would blink.
            let road = !nav.isDriving ? nav.ahead : painted ? [] : nav.near + nav.ahead
            ForEach(road) { MapPolyline(coordinates: $0.points).stroke(Self.edge, style: .init(lineWidth: 12, lineCap: .round, lineJoin: .round)).mapOverlayLevel(level: .aboveLabels) }
            ForEach(road) { part in
                // A closed part is a dashed line.
                MapPolyline(coordinates: part.points).stroke(part.level.map { Traffic.routeColor($0) } ?? Self.blue, style: .init(lineWidth: part.level == .closed ? 6 : 8.5, lineCap: .round, lineJoin: .round, dash: part.level == .closed ? [2, 11] : [])).mapOverlayLevel(level: .aboveLabels)
            }
            mates
            ForEach(nav.stops) { Marker($0.name, systemImage: "mappin", coordinate: $0.coordinate).tint(.blue) }
            if let place = nav.phase.place { Marker(place.name, systemImage: "flag.checkered", coordinate: place.coordinate).tint(.red) }
            if nav.isDriving, painted {
                // `CarPilot` draws the car.
            } else if nav.isDriving, let here = nav.snapped ?? nav.location?.coordinate {
                Annotation("", coordinate: here) {
                    Image(systemName: "location.north.fill").font(.system(size: 22, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 40, height: 40).background(.blue, in: .circle).overlay(Circle().stroke(.white, lineWidth: 3.5)).shadow(color: .black.opacity(0.35), radius: 4, y: 1)
                        .overlay(alignment: .top) {
                            if let road = nav.guidance?.road, !road.isEmpty {
                                Text(road).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white).lineLimit(1).fixedSize()
                                    .padding(.horizontal, 12).padding(.vertical, 5).background(.blue, in: .rect(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(.white.opacity(0.85), lineWidth: 1.5))
                                    .offset(y: 50)
                            }
                        }
                        .accessibilityElement().accessibilityLabel("Your car").accessibilityIdentifier("car")
                }
            } else { UserAnnotation().tint(.blue) }
        }
        .mapStyle(.standard(elevation: .realistic, emphasis: nav.isDriving ? .muted : .automatic, showsTraffic: settings.traffic))
        .environment(\.colorScheme, isDay ? .light : .dark)
        .mapControlVisibility(.hidden)
        .safeAreaPadding(covered)
    }

    /// Friends who share where they are. They move on with every position of this phone, about once a second.
    @MapContentBuilder private var mates: some MapContent {
        let now = Date.now, heading = nav.isDriving && following ? nav.course : seen?.heading ?? 0
        ForEach(live.mates.filter { $0.car?.isOnMap(LiveFriends.now) == true }) { mate in
            if let car = mate.car, let pose = mate.pose(at: now) {
                if car.isLive(LiveFriends.now), mate.trail.count > 1 {
                    // It fades out at its end: the whole way thin, the newest half bright.
                    MapPolyline(coordinates: mate.trail).stroke(car.tint.color.opacity(0.3), style: .init(lineWidth: 12, lineCap: .round, lineJoin: .round))
                    MapPolyline(coordinates: Array(mate.trail.suffix(max(2, mate.trail.count / 2)))).stroke(car.tint.color.opacity(0.9), style: .init(lineWidth: 4.5, lineCap: .round, lineJoin: .round))
                }
                Annotation("", coordinate: pose.at) { MateMark(mate: mate, car: car, turned: pose.course - heading) }
            }
        }
    }

    private var touchable: some View {
        drawn
        .background { TrafficLines(roads: nav.traffic.isOn ? nav.traffic.roads : [], jams: nav.traffic.isOn ? nav.traffic.jams : [], works: $painted).allowsHitTesting(false).accessibilityHidden(true) }
        .overlay { if painted { CarPilot(following: $following, scale: $scale, covered: covered) { nav.traffic.look(at: $0) }.allowsHitTesting(false) } }
        .onChange(of: tapped) {
            // Any place on Apple's map can be tapped to go there.
            guard let place = tapped, let name = place.title else { return }
            tapped = nil
            guard open == nil else { return }
            if case .idle = nav.phase { nav.choose(Place(name: name, detail: "", latitude: place.coordinate.latitude, longitude: place.coordinate.longitude)) }
        }
        .simultaneousGesture(TapGesture().onEnded { open?() })
        .onMapCameraChange(frequency: .onEnd) { seen = $0.camera; moves += 1; nav.traffic.look(at: $0.region) }
        .onChange(of: zoom) { old, new in magnify(new > old ? 0.55 : 1 / 0.55) }
        .onChange(of: nav.isDriving) { scale = 1 }
        // On the way, a map that was moved goes back to the car by itself.
        .task(id: following ? -1 : moves) {
            guard !following, nav.isDriving else { return }
            try? await Task.sleep(for: .seconds(15))
            if !Task.isCancelled { following = true }
        }
        .onChange(of: camera.positionedByUser) { if !painted, camera.positionedByUser { following = false } }
    }

    static let edge = Color(red: 0.02, green: 0.27, blue: 0.66), blue = Color(red: 0.12, green: 0.53, blue: 1)

    private func road(_ journey: NavModel.Journey, _ color: Color, _ width: CGFloat) -> some MapContent {
        ForEach(Array(journey.legs.enumerated()), id: \.offset) { _, leg in
            MapPolyline(leg.polyline).stroke(color, style: .init(lineWidth: width, lineCap: .round, lineJoin: .round)).mapOverlayLevel(level: .aboveRoads)
        }
    }

    private func magnify(_ factor: Double) {
        if following, nav.isDriving { scale = min(12, max(0.25, scale * factor)); return track() }
        guard let seen else { return }
        following = false
        withAnimation(.smooth(duration: 0.35)) {
            camera = .camera(MapCamera(centerCoordinate: seen.centerCoordinate, distance: min(20_000_000, max(200, seen.distance * factor)), heading: seen.heading, pitch: seen.pitch))
        }
    }

    private func aim() {
        switch nav.phase {
        case .driving: track()
        case .preview:
            let all = nav.journeys.flatMap(\.legs).reduce(MKMapRect.null) { $0.union($1.polyline.boundingMapRect) }
            withAnimation(.smooth(duration: 0.8)) { camera = .rect(all.insetBy(dx: -all.width * 0.12 - 400, dy: -all.height * 0.12 - 400)) }
        default:
            // After a trip the map is tilted and turned. Lay it flat with north up first.
            // `CarPilot` does that. It only needs a map that does not follow by itself.
            if painted, let here = nav.location?.coordinate {
                if !placed { placed = true; camera = .camera(MapCamera(centerCoordinate: here, distance: CarView.idle, heading: 0, pitch: 0)) }
            } else if let seen, seen.pitch > 1 || seen.heading > 1, let here = nav.location?.coordinate {
                camera = .camera(MapCamera(centerCoordinate: here, distance: CarView.idle, heading: 0, pitch: 0))
                Task { try? await Task.sleep(for: .milliseconds(500)); if following, !nav.isDriving { camera = .userLocation(fallback: .automatic) } }
            } else if !painted { withAnimation(.smooth) { camera = .userLocation(fallback: .automatic) } }
        }
    }

    private func track() {
        guard !painted, following, nav.isDriving, let here = nav.snapped ?? nav.location?.coordinate else { return }
        // Look ahead of the car, further when fast.
        let speed = max(0, nav.location?.speed ?? 0), range = min(1100, 340 + speed * 20) * scale
        let r = Double.pi / 180, ahead = range * 0.09 / 111_195
        let centre = CLLocationCoordinate2D(latitude: here.latitude + ahead * cos(nav.course * r),
                                            longitude: here.longitude + ahead * sin(nav.course * r) / cos(here.latitude * r))
        withAnimation(.linear(duration: 1)) {
            camera = .camera(MapCamera(centerCoordinate: centre, distance: range, heading: nav.course, pitch: 50))
        }
    }
}

struct TurnCard: View {
    let guidance: Guidance
    let rerouting: Bool
    let trouble: String?
    /// The turn comes now: its arrow gets the room.
    let near: Bool
    var body: some View {
        Group { if near { close } else { far } }
        // Pale: this turn is the last one known, not live.
        .opacity(trouble == nil ? 1 : 0.55)
        .accessibilityElement(children: .combine).accessibilityIdentifier("turn")
    }

    private var close: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 16) {
                Image(systemName: guidance.symbol).font(.system(size: 76, weight: .bold)).frame(minWidth: 96).frame(height: 88)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.system(size: 40, weight: .heavy)).monospacedDigit().contentTransition(.numericText()).lineLimit(1).minimumScaleFactor(0.6)
                    if let then = guidance.then { HStack(spacing: 6) { Text("then"); Image(systemName: then.symbol) }.font(.system(size: 17, weight: .bold)).opacity(0.8) }
                }
                Spacer(minLength: 0)
            }
            Text(guidance.instruction).font(.system(size: 19, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.8)
        }
    }

    private var far: some View {
        HStack(spacing: 14) {
            Image(systemName: rerouting ? "arrow.triangle.2.circlepath" : guidance.symbol).font(.system(size: 54, weight: .semibold)).frame(width: 70)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.system(size: 36, weight: .bold)).monospacedDigit().contentTransition(.numericText()).lineLimit(1).minimumScaleFactor(0.6)
                Text(guidance.instruction).font(.system(size: 19, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.8)
                if let then = guidance.then, !rerouting {
                    HStack(spacing: 6) {
                        Text("then")
                        Image(systemName: then.symbol)
                        Text(then.instruction).lineLimit(1)
                    }
                    .font(.system(size: 15, weight: .semibold)).opacity(0.8).padding(.top, 4)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var title: String {
        if let trouble { return trouble }
        return rerouting ? "New route" : Format.distance(guidance.distance)
    }
}

/// The next turn in one line, for every page that is not the map.
struct TurnStrip: View {
    let guidance: Guidance
    let trouble: String?
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: guidance.symbol).font(.system(size: 24, weight: .bold))
            Text(trouble ?? Format.distance(guidance.distance)).font(.system(size: 23, weight: .bold)).monospacedDigit().fixedSize()
            Text(guidance.instruction).font(.system(size: 18, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.primary).padding(.horizontal, 20).frame(height: 54).opacity(trouble == nil ? 1 : 0.55).card()
        .accessibilityElement(children: .combine).accessibilityIdentifier("turnStrip")
    }
}

/// The places on the way, each with a button to drop it.
struct StopList: View {
    @Environment(NavModel.self) private var nav
    var body: some View {
        if !nav.stops.isEmpty {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(nav.stops) { stop in
                        HStack(spacing: 10) {
                            Circle().stroke(.blue, lineWidth: 3).frame(width: 9, height: 9)
                            Text(stop.name).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                            Spacer(minLength: 0)
                            Button { nav.remove(stop: stop) } label: { Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundStyle(.primary.opacity(0.68)).frame(width: 44, height: 44).contentShape(.rect) }
                                .buttonStyle(Press()).accessibilityLabel("Remove \(stop.name)")
                        }
                        .padding(.leading, 8)
                    }
                }
            }
            .frame(height: min(88, CGFloat(nav.stops.count) * 44)).scrollBounceBehavior(.basedOnSize)
        }
    }
}

struct RouteChoice: View {
    let place: Place
    let addStop: () -> Void
    @Environment(Settings.self) private var settings
    @Environment(NavModel.self) private var nav
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                PlaceTitle(title: place.name, detail: place.detail, lines: 1)
                Menu {
                    Button(settings.isFavorite(place) ? "Remove from Favourites" : "Add to Favourites", systemImage: settings.isFavorite(place) ? "star.slash" : "star") { settings.toggleFavorite(place) }
                    Button("Save as Home", systemImage: "house") { settings.home = place }
                    Button("Save as Work", systemImage: "briefcase") { settings.work = place }
                    Button("Open the Google Maps app", systemImage: "arrow.up.forward.app") { UIApplication.shared.open(Launcher.googleMaps(to: place, by: nav.stops)) }
                } label: { RoundButton.face(settings.isFavorite(place) ? "star.fill" : "star") }
                .buttonStyle(Press()).accessibilityLabel("Save this place")
                RoundButton("Close", "xmark") { nav.end() }
            }
            StopList()
            HStack(spacing: 8) {
                ForEach(Array(nav.journeys.prefix(2).enumerated()), id: \.element.id) { index, option in
                    Button { nav.pick(index) } label: {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(Format.duration(option.time)).font(.system(size: 18, weight: .semibold))
                            Text(Format.distance(option.distance) + (option.hasTolls ? " · toll" : "")).font(.system(size: 14)).foregroundStyle(.primary.opacity(0.68))
                        }
                        .lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 50, alignment: .leading).field(16)
                        .overlay { if index == nav.chosen { RoundedRectangle(cornerRadius: 16).strokeBorder(.blue, lineWidth: 2.5) } }
                    }
                    .buttonStyle(Press()).accessibilityAddTraits(index == nav.chosen ? .isSelected : [])
                }
                BigButton("Go", Color(red: 0.16, green: 0.72, blue: 0.33)) { nav.go() }
            }
            HStack(spacing: 8) {
                SoftButton("Add stop", action: addStop)
                SoftButton("Go with Google") { settings.googleMap = true; nav.go() }
            }
        }
    }
}

struct PlaceTitle: View {
    let title: String
    let detail: String
    let lines: Int
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 20, weight: .bold)).lineLimit(1)
            if !detail.isEmpty { Text(detail).font(.system(size: 15)).foregroundStyle(.primary.opacity(0.68)).lineLimit(lines).minimumScaleFactor(0.85) }
        }
        .padding(.leading, 4).frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct BigButton: View {
    let title: String, color: Color, wide: Bool, action: () -> Void
    init(_ title: String, _ color: Color, wide: Bool = false, action: @escaping () -> Void) { self.title = title; self.color = color; self.wide = wide; self.action = action }
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 19, weight: .bold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal, 18).frame(maxWidth: wide ? .infinity : nil, minHeight: 50).frame(minWidth: 78).background(color, in: .capsule)
        }
        .buttonStyle(Press())
    }
}

struct SoftButton: View {
    let title: String, action: () -> Void
    init(_ title: String, action: @escaping () -> Void) { self.title = title; self.action = action }
    var body: some View {
        Button(action: action) { Text(title).font(.system(size: 17, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8).padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 50).field(25) }.buttonStyle(Press())
    }
}

struct RoundButton: View {
    let label: String, symbol: String, action: () -> Void
    init(_ label: String, _ symbol: String, action: @escaping () -> Void) { self.label = label; self.symbol = symbol; self.action = action }
    var body: some View { Button(action: action) { Self.face(symbol) }.buttonStyle(Press()).accessibilityLabel(label) }
    static func face(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 17, weight: .bold)).foregroundStyle(.primary).frame(width: 46, height: 46).field(23)
    }
}

struct Chip: View {
    let name: String, symbol: String, color: Color, action: () -> Void
    init(_ name: String, _ symbol: String, _ color: Color, action: @escaping () -> Void) { self.name = name; self.symbol = symbol; self.color = color; self.action = action }
    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 19, weight: .semibold)).foregroundStyle(.white).frame(width: 46, height: 46).background(color.gradient, in: .circle)
                Text(name).font(.system(size: 13, weight: .medium)).lineLimit(1)
            }
            .foregroundStyle(.primary).frame(maxWidth: .infinity).contentShape(.rect)
        }
        .buttonStyle(Press()).accessibilityLabel(name)
    }
}
