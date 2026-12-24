import MapKit
import SwiftUI

struct DrivePage: View {
    let wide: Bool
    @Binding var searching: Bool
    let openMusic: () -> Void
    @Environment(Settings.self) private var settings
    @Environment(NavModel.self) private var nav
    @State private var following = true

    var body: some View {
        let layout = wide ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 8))
        layout {
            if wide, !settings.driverOnRight { side }
            mapPane
            if !wide || settings.driverOnRight { side }
        }
    }

    private var side: some View {
        let layout = wide ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            NowPlayingCard(open: openMusic)
            VStack(spacing: 8) {
                if case .driving = nav.phase, let g = nav.guidance { TripCard(guidance: g) } else {
                    Shortcut(name: "Home", symbol: "house.fill", place: settings.home) { settings.home = $0 }
                    Shortcut(name: "Work", symbol: "briefcase.fill", place: settings.work) { settings.work = $0 }
                }
            }
            .frame(width: wide ? nil : 132)
        }
        .frame(width: wide ? 232 : nil, height: wide ? nil : 176)
    }

    private var mapPane: some View {
        ZStack {
            // Light map by day because it is easier to read in the sun.
            // ponytail: fixed 6:00 to 18:00, right near the equator. Use real sunset times for places far from it.
            TimelineView(.everyMinute) { now in
                let night = !(6..<18).contains(Calendar.current.component(.hour, from: now.date))
                AppleMap(following: $following).environment(\.colorScheme, night ? .dark : .light)
            }
            VStack(spacing: 8) {
                top
                Spacer(minLength: 0)
                HStack(alignment: .bottom) {
                    if let speed = nav.speed { SpeedBadge(speed: speed) }
                    Spacer()
                    mapButtons
                }
                bottom
            }
            .padding(10)
        }
        .clipShape(.rect(cornerRadius: 20))
        .onChange(of: nav.phase) { following = true }
    }

    @ViewBuilder private var top: some View {
        switch nav.phase {
        case .idle, .arrived:
            Button { searching = true } label: {
                Label("Where to?", systemImage: "magnifyingglass")
                    .font(.system(size: 22, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                    .padding(.horizontal, 18)
                    .background(Color.panel, in: .rect(cornerRadius: 14))
            }
            .buttonStyle(Press())
        case .driving:
            if let g = nav.guidance {
                TimelineView(.periodic(from: .now, by: 2)) { TurnCard(guidance: g, rerouting: nav.rerouting, trouble: nav.trouble(at: $0.date)) }
            }
        case .loading, .preview, .failed: EmptyView()
        }
    }

    @ViewBuilder private var bottom: some View {
        switch nav.phase {
        case .idle, .driving: EmptyView()
        case .loading(let place): Sheet(title: place.name, detail: "Finding the way") { ProgressView().controlSize(.large).frame(width: 60) }
        case .preview(let place): PreviewCard(place: place)
        case .arrived(let place):
            Sheet(title: place.name, detail: "You have arrived") { BigButton("Done", .white, dark: true) { nav.end() } }
        case .failed(let place, let reason):
            Sheet(title: place.name, detail: reason) {
                BigButton("Try again", .white, dark: true) { nav.retry() }
                RoundButton("Close", "xmark") { nav.end() }
            }
        }
    }

    private var mapButtons: some View {
        HStack(spacing: 8) {
            if nav.isDriving {
                RoundButton(settings.muted ? "Turn voice on" : "Turn voice off", settings.muted ? "speaker.slash.fill" : "speaker.wave.2.fill") { nav.toggleMute() }
            }
            if nav.permission == .denied || nav.permission == .restricted {
                Button { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) } label: {
                    Text("Turn on location").font(.system(size: 18, weight: .semibold)).padding(.horizontal, 16).frame(height: 56)
                        .background(Color.panel, in: .capsule)
                }
                .buttonStyle(Press())
            } else if !following {
                RoundButton("Centre the map on me", "location.fill") { following = true }
            }
        }
    }
}

struct AppleMap: View {
    @Binding var following: Bool
    @Environment(NavModel.self) private var nav
    @State private var camera = MapCameraPosition.userLocation(fallback: .automatic)

    var body: some View {
        Map(position: $camera, interactionModes: [.pan, .zoom, .rotate]) {
            if case .preview = nav.phase {
                ForEach(Array(nav.routes.enumerated()), id: \.offset) { index, route in
                    if index != nav.chosen { MapPolyline(route.polyline).stroke(.gray, style: .init(lineWidth: 7, lineCap: .round, lineJoin: .round)) }
                }
            }
            if let route = nav.route {
                MapPolyline(route.polyline).stroke(.white, style: .init(lineWidth: 13, lineCap: .round, lineJoin: .round))
                MapPolyline(route.polyline).stroke(Color.trip, style: .init(lineWidth: 9, lineCap: .round, lineJoin: .round))
            }
            if let place = nav.phase.place { Marker(place.name, systemImage: "flag.checkered", coordinate: place.coordinate).tint(Color.trip) }
            if nav.isDriving, let here = nav.snapped ?? nav.location?.coordinate {
                Annotation("", coordinate: here) {
                    Image(systemName: "location.north.fill").font(.system(size: 26, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 46, height: 46).background(Color.trip, in: .circle).overlay(Circle().stroke(.white, lineWidth: 4))
                }
            } else { UserAnnotation() }
        }
        .mapStyle(.standard(showsTraffic: true))
        .mapControlVisibility(.hidden)
        .onChange(of: camera.positionedByUser) { if camera.positionedByUser { following = false } }
        .onChange(of: nav.location) { track() }
        .onChange(of: nav.phase) { aim() }
        .onChange(of: nav.chosen) { aim() }
        .onChange(of: following) { if following { aim() } }
    }

    private func aim() {
        switch nav.phase {
        case .driving: track()
        case .preview:
            let all = nav.routes.reduce(MKMapRect.null) { $0.union($1.polyline.boundingMapRect) }
            // Extra room below, where the preview card sits.
            let r = all.insetBy(dx: -all.width * 0.2 - 500, dy: -all.height * 0.15 - 500)
            withAnimation { camera = .rect(MKMapRect(x: r.minX, y: r.minY, width: r.width, height: r.height * 1.6)) }
        default: withAnimation { camera = .userLocation(fallback: .automatic) }
        }
    }

    private func track() {
        guard following, nav.isDriving, let here = nav.snapped ?? nav.location?.coordinate else { return }
        // Look ahead of the car, further when fast.
        let speed = max(0, nav.location?.speed ?? 0), range = min(1400, 450 + speed * 28)
        let r = Double.pi / 180, ahead = range * 0.16 / 111_195
        let centre = CLLocationCoordinate2D(latitude: here.latitude + ahead * cos(nav.course * r),
                                            longitude: here.longitude + ahead * sin(nav.course * r) / cos(here.latitude * r))
        withAnimation(.linear(duration: 1)) {
            camera = .camera(MapCamera(centerCoordinate: centre, distance: range, heading: nav.course, pitch: 45))
        }
    }
}

struct TurnCard: View {
    let guidance: Guidance
    let rerouting: Bool
    let trouble: String?
    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: rerouting ? "arrow.triangle.2.circlepath" : guidance.symbol).font(.system(size: 46, weight: .bold)).frame(width: 60)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.system(size: 34, weight: .bold)).monospacedDigit()
                Text(guidance.instruction).font(.system(size: 20, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.8)
                if let then = guidance.then, !rerouting {
                    HStack(spacing: 6) {
                        Text("then")
                        Image(systemName: then.symbol)
                        Text(then.instruction).lineLimit(1)
                    }
                    .font(.system(size: 16, weight: .semibold)).padding(.top, 3)
                }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14).padding(.vertical, 10)
        // Grey: this turn is the last one known, not live.
        .background(trouble == nil ? Color.trip : Color.stale, in: .rect(cornerRadius: 14))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("turn")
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
            Image(systemName: guidance.symbol).font(.system(size: 26, weight: .bold))
            Text(trouble ?? Format.distance(guidance.distance)).font(.system(size: 24, weight: .bold)).monospacedDigit().fixedSize()
            Text(guidance.instruction).font(.system(size: 20, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 18).frame(height: 56)
        .background(trouble == nil ? Color.trip : Color.stale, in: .rect(cornerRadius: 16))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("turnStrip")
    }
}

struct TripCard: View {
    let guidance: Guidance
    @Environment(NavModel.self) private var nav
    var body: some View {
        Panel {
            VStack(spacing: 6) {
                VStack(spacing: 0) {
                    Text(Date.now.addingTimeInterval(guidance.remainingTime), format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
                        .font(.system(size: 32, weight: .bold)).monospacedDigit()
                    Text("\(Format.duration(guidance.remainingTime)) · \(Format.distance(guidance.remainingDistance))")
                        .font(.system(size: 16, weight: .medium)).foregroundStyle(.white.opacity(0.75)).lineLimit(1).minimumScaleFactor(0.7)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Arrive in \(Format.duration(guidance.remainingTime)), \(Format.distance(guidance.remainingDistance)) left")
                HStack(spacing: 8) {
                    ShareLink(item: message) {
                        Image(systemName: "square.and.arrow.up").font(.system(size: 20, weight: .bold)).foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 52).background(.white.opacity(0.14), in: .rect(cornerRadius: 12))
                    }
                    .accessibilityLabel("Share arrival time")
                    Button { nav.end() } label: {
                        Text("End").font(.system(size: 20, weight: .bold)).frame(maxWidth: .infinity, minHeight: 52)
                            .background(.white.opacity(0.14), in: .rect(cornerRadius: 12))
                    }
                    .accessibilityLabel("End trip")
                }
                .buttonStyle(Press())
            }
            .padding(10)
        }
    }

    private var message: String {
        let time = Date.now.addingTimeInterval(guidance.remainingTime).formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
        return "On my way to \(nav.phase.place?.name ?? "you"). I should arrive around \(time)."
    }
}

struct PreviewCard: View {
    let place: Place
    @Environment(Settings.self) private var settings
    @Environment(NavModel.self) private var nav
    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text(place.name).font(.system(size: 20, weight: .bold)).lineLimit(1)
                Spacer(minLength: 4)
                Menu {
                    Button("Save as Home", systemImage: "house") { settings.home = place }
                    Button("Save as Work", systemImage: "briefcase") { settings.work = place }
                } label: { RoundButton.face("ellipsis") }
                .accessibilityLabel("More for this place")
                RoundButton("Close", "xmark") { nav.end() }
            }
            HStack(spacing: 8) {
                ForEach(nav.options.prefix(2)) { option in
                    Button { nav.pick(option.id) } label: {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(Format.duration(option.time)).font(.system(size: 20, weight: .bold))
                            Text(Format.distance(option.distance)).font(.system(size: 15, weight: .medium)).opacity(0.75)
                        }
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
                        .background(.white.opacity(option.id == nav.chosen ? 0.24 : 0.07), in: .rect(cornerRadius: 12))
                    }
                    .buttonStyle(Press())
                    .accessibilityAddTraits(option.id == nav.chosen ? .isSelected : [])
                }
                Button { UIApplication.shared.open(Launcher.googleMaps(to: place)) } label: {
                    Text("Google\nMaps").font(.system(size: 16, weight: .bold)).foregroundStyle(Color.ground).fixedSize()
                        .padding(.horizontal, 12).frame(minHeight: 58).background(.white, in: .rect(cornerRadius: 12))
                }
                .buttonStyle(Press())
                .accessibilityLabel("Google Maps")
                BigButton("Go", .trip) { nav.go() }
            }
        }
        .padding(10)
        .background(Color.panel, in: .rect(cornerRadius: 16))
    }
}

struct Sheet<Actions: View>: View {
    let title: String
    let detail: String
    @ViewBuilder var actions: Actions
    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 20, weight: .bold)).lineLimit(1)
                Text(detail).font(.system(size: 16, weight: .medium)).foregroundStyle(.white.opacity(0.75)).lineLimit(3).minimumScaleFactor(0.8)
            }
            Spacer(minLength: 0)
            actions
        }
        .padding(14)
        .background(Color.panel, in: .rect(cornerRadius: 16))
    }
}

struct BigButton: View {
    let title: String, color: Color, dark: Bool, action: () -> Void
    init(_ title: String, _ color: Color, dark: Bool = false, action: @escaping () -> Void) { self.title = title; self.color = color; self.dark = dark; self.action = action }
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 20, weight: .bold)).foregroundStyle(dark ? Color.ground : .white).fixedSize()
                .padding(.horizontal, 20).frame(minWidth: 84, minHeight: 58).background(color, in: .rect(cornerRadius: 12))
        }
        .buttonStyle(Press())
    }
}

struct RoundButton: View {
    let label: String, symbol: String, action: () -> Void
    init(_ label: String, _ symbol: String, action: @escaping () -> Void) { self.label = label; self.symbol = symbol; self.action = action }
    var body: some View { Button(action: action) { Self.face(symbol) }.buttonStyle(Press()).accessibilityLabel(label) }
    static func face(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 20, weight: .bold)).foregroundStyle(.white).frame(width: 54, height: 54)
            .background(Color.panel, in: .circle).overlay(Circle().stroke(.white.opacity(0.18)))
    }
}

struct SpeedBadge: View {
    let speed: Int
    var body: some View {
        VStack(spacing: -4) {
            Text("\(speed)").font(.system(size: 28, weight: .bold)).monospacedDigit()
            Text("km/h").font(.system(size: 12, weight: .semibold)).opacity(0.75)
        }
        .frame(width: 64, height: 58).background(Color.panel, in: .rect(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }
}

struct Shortcut: View {
    let name: String
    let symbol: String
    let place: Place?
    let set: (Place) -> Void
    @Environment(NavModel.self) private var nav
    @State private var choosing = false

    var body: some View {
        Button { if let place { nav.choose(place) } else { choosing = true } } label: {
            Panel {
                HStack(spacing: 10) {
                    Image(systemName: symbol).font(.system(size: 20, weight: .semibold)).frame(width: 26)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(name).font(.system(size: 20, weight: .semibold)).lineLimit(1).fixedSize()
                        if place == nil { Text("Set").font(.system(size: 15, weight: .medium)).opacity(0.7) }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
            }
        }
        .buttonStyle(Press())
        .accessibilityLabel(place == nil ? "Set \(name)" : "Go to \(name)")
        .fullScreenCover(isPresented: $choosing) { SearchPage(title: "Set \(name)", chosen: set) }
    }
}
