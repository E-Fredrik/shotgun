import MapKit
import SwiftUI

/// TripRank: the drive now, the season with friends, the last trips and speed cameras.
struct RankPage: View {
    enum Part: String, CaseIterable, Identifiable { case drive = "Drive", ranks = "Ranks", trips = "Trips", radar = "Radar"; var id: Self { self } }
    @Environment(\.dismiss) private var dismiss
    @State private var part = Part.drive
    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                Picker("Part", selection: $part) { ForEach(Part.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).padding(.horizontal, 16)
                switch part { case .drive: DriveNow(); case .ranks: Ranks(); case .trips: LastTrips(); case .radar: RadarList() }
            }
            .navigationTitle("TripRank").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

private struct Fact: View {
    let name: String, value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 22, weight: .bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(12).field(16).accessibilityElement(children: .combine)
    }
}

private struct Facts: View {
    let trip: Trip?
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
            Fact(name: "Score", value: trip.map { "\($0.score)" } ?? "--")
            Fact(name: "Distance", value: Format.distance(trip?.metres ?? 0))
            Fact(name: "Time", value: Format.clock(trip?.seconds ?? 0))
            Fact(name: "Average", value: "\(trip?.average ?? 0) km/h")
            Fact(name: "Top speed", value: "\(trip?.top ?? 0) km/h")
            Fact(name: "Points", value: "\(trip?.points ?? 0)")
        }
    }
}

private struct DriveNow: View {
    @Environment(NavModel.self) private var nav
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let trip = nav.runningTrip, speed = nav.speed ?? 0
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 24) { dial(speed, trip != nil).frame(width: 230); facts(trip).frame(minWidth: 380) }
                ScrollView { VStack(spacing: 20) { dial(speed, trip != nil).frame(width: 240); facts(trip) } }
            }
            .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
    private func dial(_ speed: Int, _ on: Bool) -> some View {
        ZStack {
            Circle().trim(from: 0, to: 0.75).stroke(Color.lift, style: .init(lineWidth: 14, lineCap: .round)).rotationEffect(.degrees(135))
            Circle().trim(from: 0, to: 0.75 * min(1, Double(speed) / 160)).stroke(.blue, style: .init(lineWidth: 14, lineCap: .round)).rotationEffect(.degrees(135)).animation(.easeOut(duration: 0.5), value: speed)
            VStack(spacing: 0) { Text("\(speed)").font(.system(size: 72, weight: .bold)).monospacedDigit(); Text("km/h").font(.system(size: 18, weight: .semibold)).foregroundStyle(.secondary) }
        }
        .padding(8).aspectRatio(1, contentMode: .fit).overlay(alignment: .bottom) { Label(on ? "Recording" : "Waiting", systemImage: on ? "record.circle" : "pause.circle").font(.system(size: 15, weight: .bold)).foregroundStyle(on ? .red : .secondary) }
        .accessibilityElement(children: .combine)
    }
    private func facts(_ trip: Trip?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Facts(trip: trip)
            Text(trip == nil ? "A drive records by itself above 15 km/h, for free and without a limit." : "Hard braking \(trip!.brakes), hard acceleration \(trip!.bolts)").font(.system(size: 15, weight: .medium)).foregroundStyle(.secondary)
        }
    }
}

private struct Ranks: View {
    @Environment(Friends.self) private var friends
    @State private var by = Season.Order.points
    @State private var code = ""
    @State private var name = ""
    @State private var car = ""
    @State private var leaving = false
    var body: some View {
        let season = friends.season, tier = DriveScore.tier(season.points)
        List {
            Section {
                HStack(spacing: 14) {
                    Image(systemName: "trophy.fill").font(.system(size: 34)).foregroundStyle(.yellow)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(tier.now.name), \(season.points) points").font(.system(size: 22, weight: .bold))
                        if let next = tier.next { ProgressView(value: Double(season.points - tier.now.least), total: Double(next.least - tier.now.least)); Text("\(next.least - season.points) points to \(next.name)").font(.system(size: 14)).foregroundStyle(.secondary) }
                    }
                }
            } footer: { Text("Ten points for each kilometre at a score of 100. Hard braking, hard acceleration and driving above your limit lower the score. Days left in this season: \(DriveScore.daysLeft(.now)).") }
            if let note = friends.note { Text(note).font(.system(size: 17, weight: .semibold)) }
            if let me = friends.me { board(me, season); people(me) } else { join }
        }
        .task { await friends.refresh() }.refreshable { await friends.refresh() }
        .overlay { if friends.busy { ProgressView().controlSize(.large) } }
        .confirmationDialog("Leave the ranking?", isPresented: $leaving, titleVisibility: .visible) { Button("Leave and delete my data", role: .destructive) { Task { await friends.leave() } } } message: { Text("Your friends no longer see you. Your trips stay on this iPhone.") }
    }

    private var join: some View {
        Section {
            TextField("Your name", text: $name).textInputAutocapitalization(.words)
            TextField("Your car, if you like", text: $car)
            Button("Join") { let n = clean(name, 24), c = clean(car, 30); Task { await friends.join(name: n, car: c) } }.disabled(clean(name, 24).isEmpty || friends.busy)
        } header: { Text("Drive with friends") } footer: { Text("Free, without an account. Only friends you accept see your name, car, and this month's kilometres, trips, score and points. Never where you drive. It is kept on Google's Firebase, and Leave deletes it.") }
    }
    @ViewBuilder private func board(_ me: Friends.Me, _ season: Season) -> some View {
        let all = Racer.board(friends.others + [Racer(id: me.uid, name: me.name, car: me.car, season: season)], by: by, month: season.month)
        Section {
            Picker("Rank by", selection: $by) { ForEach(Season.Order.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
            ForEach(Array(all.enumerated()), id: \.element.id) { n, r in
                HStack(spacing: 14) {
                    Text("\(n + 1)").font(.system(size: 20, weight: .heavy)).monospacedDigit().foregroundStyle(n == 0 ? .yellow : n == 1 ? .gray : n == 2 ? .orange : .secondary).frame(width: 30)
                    VStack(alignment: .leading, spacing: 1) { Text(r.id == me.uid ? "\(r.name) (you)" : r.name).font(.system(size: 18, weight: .semibold)); if !r.car.isEmpty { Text(r.car).font(.system(size: 14)).foregroundStyle(.secondary) } }.lineLimit(1)
                    Spacer(minLength: 0)
                    Text(r.season.text(by)).font(.system(size: 18, weight: .bold)).monospacedDigit()
                }
                .frame(minHeight: 44).listRowBackground(r.id == me.uid ? Color.blue.opacity(0.25) : nil).accessibilityElement(children: .combine)
                .swipeActions { if r.id != me.uid { Button("Remove", role: .destructive) { Task { await friends.remove(r) } } } }
            }
        } header: { Text("This month") } footer: { if friends.others.isEmpty { Text("Add a friend below to compete.") } }
    }
    @ViewBuilder private func people(_ me: Friends.Me) -> some View {
        if !friends.requests.isEmpty {
            Section("Wants to be your friend") {
                ForEach(friends.requests) { r in
                    HStack { Text(r.name).font(.system(size: 18, weight: .semibold)); Spacer(); Button("Accept") { Task { await friends.accept(r) } }.buttonStyle(.borderedProminent); Button("No") { Task { await friends.decline(r) } }.buttonStyle(.bordered) }
                }
            }
        }
        Section("Add a friend") {
            HStack {
                TextField("Their code", text: $code).textInputAutocapitalization(.characters).autocorrectionDisabled().font(.system(size: 19, weight: .semibold, design: .monospaced))
                Button("Add") { let text = code; Task { await friends.invite(text); code = "" } }.buttonStyle(.borderedProminent).disabled(DriveScore.readCode(code) == nil || friends.busy)
            }
            HStack {
                VStack(alignment: .leading) { Text("Your code").font(.system(size: 14)).foregroundStyle(.secondary); Text(me.code.prefix(4) + "-" + me.code.suffix(4)).font(.system(size: 24, weight: .bold, design: .monospaced)).textSelection(.enabled) }
                Spacer()
                ShareLink(item: "Drive against me on Shotgun: https://e-fredrik.github.io/shotgun/?friend=\(me.code)") { Label("Send", systemImage: "square.and.arrow.up") }.buttonStyle(.bordered)
            }
        }
        Section { Button("Leave the ranking", role: .destructive) { leaving = true } }
    }
    private func clean(_ text: String, _ most: Int) -> String { String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(most)) }
}

private struct LastTrips: View {
    @Environment(Settings.self) private var settings
    var body: some View {
        List {
            if settings.trips.isEmpty { Text("Your drives show up here by themselves.").foregroundStyle(.secondary) }
            ForEach(settings.trips.prefix(50)) { trip in
                NavigationLink { TripPage(trip: trip) } label: {
                    HStack(spacing: 14) {
                        Text("\(trip.score)").font(.system(size: 20, weight: .heavy)).monospacedDigit().foregroundStyle(trip.score >= 85 ? .green : trip.score >= 60 ? .yellow : .red).frame(width: 44)
                        VStack(alignment: .leading, spacing: 2) { Text(trip.to.isEmpty ? "Drive" : trip.to).font(.system(size: 18, weight: .semibold)); Text(trip.start.formatted(date: .abbreviated, time: .shortened)).font(.system(size: 14)).foregroundStyle(.secondary) }.lineLimit(1)
                        Spacer(minLength: 0)
                        Text("\(Format.distance(trip.metres)) · \(Format.duration(trip.seconds))").font(.system(size: 16, weight: .medium)).monospacedDigit()
                    }
                    .frame(minHeight: 44)
                }
            }
        }
    }
}

private struct TripPage: View {
    let trip: Trip
    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if trip.path.count > 1 { Map { MapPolyline(coordinates: trip.path.map { .init(latitude: $0[0], longitude: $0[1]) }).stroke(.blue, lineWidth: 5) }.frame(height: 240).clipShape(.rect(cornerRadius: 20)) }
                Facts(trip: trip)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    Fact(name: "Hard braking", value: "\(trip.brakes)")
                    Fact(name: "Hard acceleration", value: "\(trip.bolts)")
                    Fact(name: "Above your limit", value: Format.distance(trip.fast))
                }
            }
            .padding(16)
        }
        .navigationTitle(trip.to.isEmpty ? "Drive" : trip.to).navigationBarTitleDisplayMode(.inline)
    }
}

private struct RadarList: View {
    @Environment(Settings.self) private var settings
    @Environment(NavModel.self) private var nav
    @Environment(Radar.self) private var radar
    var body: some View {
        @Bindable var settings = settings
        let here = nav.location
        List {
            Section { Toggle("Warn me about speed cameras", isOn: $settings.radar) } footer: { Text("From OpenStreetMap, where volunteers enter them. Many cameras are missing, so always keep to the limit.") }
            Section("Within about 30 km") {
                if radar.cameras.isEmpty { Text(!settings.radar ? "Turned off." : radar.failed ? "No connection to OpenStreetMap." : "OpenStreetMap knows no speed camera here.").foregroundStyle(.secondary) }
                else if let here {
                    ForEach(radar.cameras.sorted { RouteTracker.metres(here.coordinate, $0.coordinate) < RouteTracker.metres(here.coordinate, $1.coordinate) }.prefix(30)) { c in
                        LabeledContent { Text(Format.distance(RouteTracker.metres(here.coordinate, c.coordinate))).monospacedDigit() } label: { Label(c.limit.map { "Limit \($0) km/h" } ?? "Speed camera", systemImage: "camera.fill") }
                    }
                }
            }
        }
    }
}
