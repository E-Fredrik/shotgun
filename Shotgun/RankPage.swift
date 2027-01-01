import Charts
import MapKit
import SwiftUI

/// TripRank: a summary, the season with friends, their cars, the last trips and speed cameras. Built from Apple's own parts, like Fitness
/// and Game Center: tab bar, large titles, grouped lists, rings and charts.
struct RankPage: View {
    enum Part: String { case summary, ranking, friends, trips, cameras }
    @Environment(\.dismiss) private var dismiss
    @State private var part = Part(rawValue: UserDefaults.standard.string(forKey: "rankpart") ?? "") ?? .summary

    var body: some View {
        TabView(selection: $part) {
            Tab("Summary", systemImage: "gauge.with.dots.needle.67percent", value: .summary) { RankScreen("Summary") { Summary { part = $0 } } }
            Tab("Ranking", systemImage: "trophy.fill", value: .ranking) { RankScreen("Ranking", account: true) { Ranking() } }
            Tab("Friends", systemImage: "person.2.fill", value: .friends) { RankScreen("Friends", account: true) { LiveList { part = .ranking } } }
            Tab("Trips", systemImage: "road.lanes", value: .trips) { RankScreen("Trips") { LastTrips() } }
            Tab("Cameras", systemImage: "camera.fill", value: .cameras) { RankScreen("Speed Cameras") { RadarList() } }
        }
        .tabBarMinimizeBehavior(.onScrollDown).environment(\.closeRank) { dismiss() }
    }
}

/// One tab: its title, the way out and the account.
private struct RankScreen<Content: View>: View {
    let title: String, account: Bool, content: Content
    @Environment(Friends.self) private var friends
    @Environment(\.dismiss) private var dismiss
    init(_ title: String, account: Bool = false, @ViewBuilder content: () -> Content) { self.title = title; self.account = account; self.content = content() }
    var body: some View {
        NavigationStack {
            content.navigationTitle(title).toolbar {
                if account, friends.joined { ToolbarItem(placement: .topBarTrailing) { NavigationLink { AccountPage() } label: { Label("Account", systemImage: "person.crop.circle") } } }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) { Button("Close", systemImage: "xmark", role: .close) { dismiss() }.tint(.primary) }
            }
        }
    }
}

// MARK: Parts

private extension View {
    /// The rounded box of a grouped list, for things that are no list.
    func tile() -> some View { padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 26, style: .continuous)) }
}
private func scoreColor(_ score: Int) -> Color { score >= 85 ? .green : score >= 60 ? .yellow : .red }

/// A value as Fitness shows it: a small name, a large coloured number.
private struct Metric: View {
    let name: String, value: String, color: Color
    init(_ name: String, _ value: String, _ color: Color) { self.name = name; self.value = value; self.color = color }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name).font(.subheadline)
            Text(value).font(.system(.title2, design: .rounded, weight: .semibold)).foregroundStyle(color).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6).contentTransition(.numericText())
        }
        .frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }
}

/// A ring that fills, like the ones in Fitness.
private struct Ring<Middle: View>: View {
    let part: Double, color: Color, width: CGFloat, middle: Middle
    init(_ part: Double, _ color: Color, width: CGFloat, @ViewBuilder middle: () -> Middle) { self.part = part; self.color = color; self.width = width; self.middle = middle() }
    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.22), lineWidth: width)
            Circle().trim(from: 0, to: min(1, max(0, part))).stroke(color.gradient, style: .init(lineWidth: width, lineCap: .round)).rotationEffect(.degrees(-90)).animation(.smooth, value: part)
            middle
        }
        .padding(width / 2)
    }
}

/// The first letter of somebody, always in the same colour.
struct Avatar: View {
    let name: String
    var size: CGFloat = 40
    private static let colors: [Color] = [.blue, .purple, .pink, .orange, .teal, .indigo, .green, .red]
    var body: some View {
        Text(name.prefix(1).uppercased()).font(.system(size: size * 0.45, weight: .semibold, design: .rounded)).foregroundStyle(.white)
            .frame(width: size, height: size).background(Self.colors[name.unicodeScalars.reduce(0) { $0 + Int($1.value) } % Self.colors.count].gradient, in: .circle).accessibilityHidden(true)
    }
}

/// The way a trip went, as a little picture.
private struct RoutePicture: View {
    let path: [[Double]]
    var body: some View {
        Canvas { g, size in
            guard path.count > 1 else { return }
            let squeeze = cos(path[0][0] * .pi / 180), points = path.map { CGPoint(x: $0[1] * squeeze, y: -$0[0]) }
            let box = points.reduce(CGRect(origin: points[0], size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }, room = size.width - 18, scale = room / max(box.width, box.height, 1e-9)
            let line = Path { p in p.addLines(points.map { CGPoint(x: size.width / 2 + ($0.x - box.midX) * scale, y: size.height / 2 + ($0.y - box.midY) * scale) }) }
            g.stroke(line, with: .color(.green), style: .init(lineWidth: 3, lineCap: .round, lineJoin: .round))
        }
        .overlay { if path.count < 2 { Image(systemName: "car.fill").foregroundStyle(.green) } }
        .frame(width: 48, height: 48).background(Color(.tertiarySystemGroupedBackground), in: .rect(cornerRadius: 12, style: .continuous)).accessibilityHidden(true)
    }
}

private extension DriveScore.Tier {
    var color: Color { switch name { case "Silver": Color(white: 0.75); case "Gold": .yellow; case "Platinum": .cyan; case "Diamond": .blue; default: .brown } }
}

// MARK: Summary

private struct Summary: View {
    let open: (RankPage.Part) -> Void
    @Environment(NavModel.self) private var nav
    @Environment(Friends.self) private var friends
    @Environment(Settings.self) private var settings

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 16, alignment: .top)], spacing: 16) {
                TimelineView(.periodic(from: .now, by: 1)) { _ in now(nav.runningTrip, nav.speed ?? 0) }
                season
                month
                if let trip = settings.trips.first { last(trip) }
            }
            .padding(.horizontal, 16).padding(.bottom, 16)
        }
        .background(Color(.systemGroupedBackground))
    }

    private func now(_ trip: Trip?, _ speed: Int) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(trip == nil ? "Not Driving" : "Recording", systemImage: trip == nil ? "car.fill" : "record.circle").font(.headline).foregroundStyle(trip == nil ? Color.secondary : .red).symbolEffect(.pulse, isActive: trip != nil)
            HStack(spacing: 20) {
                Ring(Double(trip?.score ?? 0) / 100, trip.map { scoreColor($0.score) } ?? .gray, width: 14) {
                    VStack(spacing: -4) { Text("\(speed)").font(.system(size: 42, weight: .semibold, design: .rounded)).monospacedDigit().contentTransition(.numericText()); Text("km/h").font(.footnote).foregroundStyle(.secondary) }
                }
                .frame(width: 136, height: 136).accessibilityElement(children: .combine)
                VStack(spacing: 8) {
                    Metric("Score", trip.map { "\($0.score)" } ?? "--", trip.map { scoreColor($0.score) } ?? .secondary)
                    Metric("Distance", trip.map { Format.distance($0.metres) } ?? "--", trip == nil ? .secondary : .cyan)
                    Metric("Time", trip.map { Format.clock($0.seconds) } ?? "--", trip == nil ? .secondary : .yellow)
                }
            }
            Text(trip.map { "Hard braking \($0.brakes), hard acceleration \($0.bolts)" } ?? "A drive records by itself above 15 km/h.").font(.footnote).foregroundStyle(.secondary)
        }
        .tile()
    }

    private var season: some View {
        let s = friends.sum?.month == friends.season.month ? friends.sum! : friends.season, tier = DriveScore.tier(s.points), days = DriveScore.daysLeft(.now)
        return Button { open(.ranking) } label: {
            VStack(alignment: .leading, spacing: 12) {
                heading("This Season")
                HStack(spacing: 14) {
                    Image(systemName: "trophy.fill").font(.system(size: 30)).foregroundStyle(tier.now.color.gradient).frame(width: 60, height: 60).background(tier.now.color.opacity(0.18), in: .circle)
                    VStack(alignment: .leading, spacing: 0) { Text(tier.now.name).font(.title2.bold()); Text("\(s.points) points").foregroundStyle(.secondary).monospacedDigit() }
                }
                if let next = tier.next { ProgressView(value: Double(s.points - tier.now.least), total: Double(next.least - tier.now.least)).tint(tier.now.color) }
                Text([tier.next.map { "\($0.least - s.points) points to \($0.name)" }, days == 0 ? "ends today" : "\(days) \(days == 1 ? "day" : "days") left"].compactMap { $0 }.joined(separator: ", ")).font(.footnote).foregroundStyle(.secondary)
            }
            .tile()
        }
        .buttonStyle(.plain)
    }

    private struct Day: Identifiable { var id: Int, km: Double }
    private var month: some View {
        let calendar = Calendar.current, all = settings.trips.filter { calendar.isDate($0.start, equalTo: .now, toGranularity: .month) }
        let days = Dictionary(grouping: all) { calendar.component(.day, from: $0.start) }.map { Day(id: $0.key, km: $0.value.reduce(0) { $0 + $1.metres } / 1000) }, length = calendar.range(of: .day, in: .month, for: .now)?.count ?? 30
        return VStack(alignment: .leading, spacing: 8) {
            Text("Distance").font(.headline)
            Text(Format.distance(all.reduce(0) { $0 + $1.metres })).font(.system(.title, design: .rounded, weight: .semibold)).foregroundStyle(.cyan)
            Chart(days) { BarMark(x: .value("Day", $0.id), y: .value("Kilometres", $0.km), width: .fixed(6)).foregroundStyle(.cyan.gradient).cornerRadius(3) }
                .chartXScale(domain: 0...(length + 1)).chartXAxis { AxisMarks(values: [1, 8, 15, 22, 29]) }.chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) }.frame(height: 120)
            Text(Date.now.formatted(.dateTime.month(.wide).year())).font(.footnote).foregroundStyle(.secondary)
        }
        .tile().accessibilityElement(children: .combine)
    }

    private func last(_ trip: Trip) -> some View {
        NavigationLink { TripPage(trip: trip) } label: { VStack(alignment: .leading, spacing: 12) { heading("Last Drive"); TripRow(trip: trip) }.tile() }.buttonStyle(.plain)
    }
    private func heading(_ text: String) -> some View { HStack { Text(text).font(.headline); Spacer(); Image(systemName: "chevron.forward").font(.footnote.bold()).foregroundStyle(.tertiary) } }
}

// MARK: Ranking

private struct Ranking: View {
    @Environment(Friends.self) private var friends
    @State private var by = Season.Order.points

    var body: some View {
        List {
            if let note = friends.note { Text(note) }
            if friends.joined, let me = friends.me {
                let season = friends.sum?.month == friends.season.month ? friends.sum! : friends.season
                let all = Racer.board(friends.others + [Racer(id: me.uid, name: me.name, car: me.car, season: season)], by: by, month: season.month)
                Section {
                    Picker("Rank by", selection: $by) { ForEach(Season.Order.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                    if all.count > 1 { podium(all, me.uid) }
                }
                .listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(.init(top: 4, leading: 0, bottom: 4, trailing: 0))
                Section {
                    ForEach(Array(all.enumerated()), id: \.element.id) { n, r in row(n + 1, r, mine: r.id == me.uid) }
                } header: { Text(Date.now.formatted(.dateTime.month(.wide))) } footer: {
                    Text(all.count > 1 ? "Ten points for each kilometre at a score of 100. Hard braking, hard acceleration and driving above your limit lower the score." : "Add a friend under Friends to compete.")
                }
            } else { Door() }
        }
        .contentMargins(.top, 8, for: .scrollContent)
        .task { await friends.refresh() }.refreshable { await friends.refresh() }
        .overlay { if friends.busy, friends.others.isEmpty { ProgressView() } }
    }

    private func podium(_ all: [Racer], _ me: String) -> some View {
        HStack(alignment: .bottom, spacing: 12) {
            ForEach([1, 0, 2].filter { $0 < all.count }, id: \.self) { n in
                let r = all[n], color = [Color.yellow, Color(white: 0.75), .brown][n]
                VStack(spacing: 4) {
                    Avatar(name: r.name, size: n == 0 ? 76 : 58).overlay { Circle().stroke(color, lineWidth: 3).padding(-4) }
                        .overlay(alignment: .bottom) { Text("\(n + 1)").font(.system(.footnote, design: .rounded, weight: .bold)).foregroundStyle(.black).frame(width: 24, height: 24).background(color, in: .circle).offset(y: 12) }.padding(.bottom, 14)
                    Text(r.id == me ? "You" : r.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(r.season.text(by)).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.vertical, 12).accessibilityHidden(true)
    }
    private func row(_ place: Int, _ r: Racer, mine: Bool) -> some View {
        HStack(spacing: 12) {
            Text("\(place)").font(.system(.headline, design: .rounded)).foregroundStyle(.secondary).monospacedDigit().frame(minWidth: 22)
            Avatar(name: r.name)
            VStack(alignment: .leading) { Text(r.name).fontWeight(mine ? .semibold : .regular); if mine || !r.car.isEmpty { Text([mine ? "You" : nil, r.car.isEmpty ? nil : r.car].compactMap { $0 }.joined(separator: ", ")).font(.subheadline).foregroundStyle(.secondary) } }.lineLimit(1)
            Spacer(minLength: 8)
            Text(r.season.text(by)).foregroundStyle(mine ? Color.accentColor : .secondary).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
        .swipeActions { if !mine { Button("Remove", systemImage: "person.badge.minus", role: .destructive) { Task { await friends.remove(r) } } } }
    }
}

/// Who wants to be a friend, and how to find one. Stands on the Friends tab.
struct FriendRequests: View {
    @Environment(Friends.self) private var friends
    var body: some View {
        if let note = friends.note { Text(note) }
        if !friends.requests.isEmpty {
            Section("Requests") {
                ForEach(friends.requests) { r in
                    HStack(spacing: 12) {
                        Avatar(name: r.name); Text(r.name).lineLimit(1); Spacer(minLength: 8)
                        Button("Decline", systemImage: "xmark") { Task { await friends.decline(r) } }.buttonStyle(.bordered).buttonBorderShape(.circle).labelStyle(.iconOnly).accessibilityLabel("Decline \(r.name)")
                        Button("Accept") { Task { await friends.accept(r) } }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                    }
                }
            }
        }
    }
}
struct AddFriend: View {
    @Environment(Friends.self) private var friends
    @State private var name = ""
    var body: some View {
        if let me = friends.me {
            Section {
                HStack {
                    TextField("Username", text: $name).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.send).onSubmit(add)
                    Button("Add", action: add).buttonStyle(.borderless).fontWeight(.semibold).disabled(Username.inLink(name).isEmpty || friends.busy)
                }
                ShareLink(item: "Drive against me on Shotgun. I am \(me.name): https://e-fredrik.github.io/shotgun/?friend=\(me.name)") { Label("Share My Link", systemImage: "square.and.arrow.up") }
            } header: { Text("Add a Friend") }
            if !me.verified {
                Section { Button("Confirmed, or Send Again") { Task { await friends.checkEmail() } } } header: { Text("Confirm Your Email") } footer: { Text("A link was sent to \(me.email). Look in the spam folder too.") }
            }
        }
    }
    private func add() { let text = name; guard !Username.inLink(text).isEmpty else { return }; name = ""; Task { await friends.invite(text) } }
}

// MARK: Trips

private struct TripRow: View {
    let trip: Trip
    var body: some View {
        HStack(spacing: 12) {
            RoutePicture(path: trip.path)
            VStack(alignment: .leading, spacing: 1) {
                Text(trip.to.isEmpty ? "Drive" : trip.to).font(.body.weight(.medium))
                Text(Format.distance(trip.metres)).font(.system(.title3, design: .rounded, weight: .semibold)).foregroundStyle(.cyan)
                Text("\(Format.duration(trip.seconds)), \(trip.start.formatted(.dateTime.day().month().hour().minute()))").font(.footnote).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 4)
            Ring(Double(trip.score) / 100, scoreColor(trip.score), width: 4) { Text("\(trip.score)").font(.system(.footnote, design: .rounded, weight: .bold)).monospacedDigit() }.frame(width: 42, height: 42).accessibilityLabel("Score \(trip.score)")
        }
        .accessibilityElement(children: .combine)
    }
}

private struct LastTrips: View {
    @Environment(Settings.self) private var settings
    var body: some View {
        let months = Dictionary(grouping: settings.trips.prefix(200)) { Calendar.current.dateInterval(of: .month, for: $0.start)?.start ?? $0.start }.sorted { $0.key > $1.key }
        List {
            ForEach(months, id: \.key) { month, trips in
                Section { ForEach(trips) { trip in NavigationLink { TripPage(trip: trip) } label: { TripRow(trip: trip) } } } header: {
                    HStack { Text(month.formatted(.dateTime.month(.wide).year())); Spacer(); Text(Format.distance(trips.reduce(0) { $0 + $1.metres })) }
                }
            }
        }
        .overlay { if settings.trips.isEmpty { ContentUnavailableView("No Trips Yet", systemImage: "road.lanes", description: Text("Your drives show up here by themselves. They stay on this iPhone.")) } }
    }
}

private struct TripPage: View {
    let trip: Trip
    var body: some View {
        let way = trip.path.map { CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) }
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 16, alignment: .top)], spacing: 16) {
                if let first = way.first, let end = way.last, way.count > 1 {
                    Map(interactionModes: [.pan, .zoom]) {
                        MapPolyline(coordinates: way).stroke(.green, style: .init(lineWidth: 5, lineCap: .round, lineJoin: .round))
                        Marker("Start", systemImage: "car.fill", coordinate: first).tint(.green); Marker(trip.to.isEmpty ? "End" : trip.to, systemImage: "flag.checkered", coordinate: end).tint(.red)
                    }
                    .frame(height: 260).clipShape(.rect(cornerRadius: 26, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 14) {
                    Text("Drive Details").font(.headline)
                    HStack { Metric("Distance", Format.distance(trip.metres), .cyan); Metric("Time", Format.clock(trip.seconds), .yellow) }
                    Divider()
                    HStack { Metric("Average Speed", "\(trip.average) km/h", .mint); Metric("Top Speed", "\(trip.top) km/h", .orange) }
                    Divider()
                    HStack { Metric("Score", "\(trip.score)", scoreColor(trip.score)); Metric("Points", "\(trip.points)", .purple) }
                }
                .tile()
                VStack(spacing: 12) {
                    LabeledContent("Hard braking", value: "\(trip.brakes)"); Divider()
                    LabeledContent("Hard acceleration", value: "\(trip.bolts)"); Divider()
                    LabeledContent("Above your limit", value: Format.distance(trip.fast))
                }
                .tile()
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(trip.to.isEmpty ? "Drive" : trip.to).navigationSubtitle(trip.start.formatted(date: .abbreviated, time: .shortened)).navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: Speed cameras

private struct RadarList: View {
    @Environment(Settings.self) private var settings
    @Environment(NavModel.self) private var nav
    @Environment(Radar.self) private var radar
    var body: some View {
        @Bindable var settings = settings
        List {
            Section { Toggle("Warn Me", isOn: $settings.radar) } footer: { Text("From OpenStreetMap, where volunteers enter them. Many cameras are missing, so always keep to the limit.") }
            Section("Within About 30 km") {
                if radar.cameras.isEmpty { Text(!settings.radar ? "Turned off" : radar.failed ? "No connection to OpenStreetMap" : "OpenStreetMap knows no speed camera here").foregroundStyle(.secondary) }
                else if let here = nav.location?.coordinate {
                    ForEach(radar.cameras.sorted { RouteTracker.metres(here, $0.coordinate) < RouteTracker.metres(here, $1.coordinate) }.prefix(30)) { c in
                        LabeledContent { Text(Format.distance(RouteTracker.metres(here, c.coordinate))).monospacedDigit() } label: { Label { Text(c.limit.map { "Limit \($0) km/h" } ?? "Speed camera") } icon: { Image(systemName: "camera.fill").foregroundStyle(.red) } }
                    }
                }
            }
        }
    }
}
