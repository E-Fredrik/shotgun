import CoreLocation
import SwiftUI

/// Sends where this car is, when the driver switched that on, and looks where the friends are.
@MainActor @Observable final class LiveFriends {
    struct Mate: Identifiable {
        var id: String, name: String
        var car: LiveCar? = nil
        /// The way the car came while this app looked. Saved nowhere.
        var trail: [CLLocationCoordinate2D] = []
        var from: LiveCar.Pose?, movedAt = Date.distantPast
        /// Where the map draws it: between two looks the car glides on.
        func pose(at now: Date) -> LiveCar.Pose? { car?.pose.map { LiveCar.between(from, $0, now.timeIntervalSince(movedAt) / 10) } }
    }
    private(set) var mates: [Mate] = []
    private(set) var failed = false
    /// Friends see where this trip goes.
    var along = false
    /// A place the driver wants to see on the map.
    var wanted: Place?

    @ObservationIgnored private let settings: Settings
    @ObservationIgnored private let nav: NavModel
    @ObservationIgnored private let friends: Friends
    @ObservationIgnored private var beacon = Beacon()
    @ObservationIgnored private var pack = Pack()
    @ObservationIgnored private var unsent: [String: Any]?
    @ObservationIgnored private var sentAt = Date.distantPast
    @ObservationIgnored private var lookAt = Date.distantPast
    @ObservationIgnored private var listAt = Date.distantPast
    @ObservationIgnored private var sending = false
    @ObservationIgnored private var looking = false
    @ObservationIgnored private var onScreen = false

    init(settings: Settings, nav: NavModel, friends: Friends) {
        self.settings = settings; self.nav = nav; self.friends = friends
        nav.moved = { [weak self] in self?.moved($0) }
    }

    /// Where the trip goes, while there is one.
    var goal: LiveCar.Goal? {
        switch nav.phase {
        case .preview(let p), .driving(let p): nav.walking ? nil : .init(name: p.name, at: p.coordinate)
        default: nil
        }
    }

    // MARK: Mine

    func share(_ on: Bool) {
        settings.shareCar = on; settings.dropCar = !on; beacon = Beacon(); along = false; unsent = nil
        if !on { Task { await drop() } }
    }
    private func moved(_ here: CLLocation) {
        let goal = goal
        if goal == nil, along { along = false }
        guard friends.joined else { return }
        if settings.shareCar, !nav.walking {
            // A record that did not get through is tried again with the next one, else a parked car would look lost.
            unsent = beacon.next(here, course: nav.course, home: settings.home?.coordinate, shape: settings.carShape, tint: settings.carTint, goal: along ? goal : nil) ?? unsent
            if unsent != nil { Task { await send() } }
        }
        // Behind another app only a shared trip goes on looking, for the voice.
        if !onScreen, nav.isDriving, mates.contains(where: { $0.car?.goal != nil }) { Task { await look() } }
    }
    private func send() async {
        guard let car = unsent, !sending, Date.now.timeIntervalSince(sentAt) >= 5 else { return }
        sending = true; sentAt = .now
        do { try await friends.sendCar(car); if unsent?["at"] as? Int == car["at"] as? Int { unsent = nil } }
        catch Friends.Problem.refused(let code, _) where code == 401 || code == 403 { unsent = nil } catch {}
        sending = false
        if !settings.shareCar { await drop() }
    }
    /// Takes the car off the server. Without a connection it goes on trying, also after a restart.
    private func drop() async {
        guard settings.dropCar, !sending, friends.joined else { return }
        sending = true; sentAt = .now
        do { try await friends.dropCar(); settings.dropCar = false } catch Friends.Problem.refused(let code, _) where code == 401 || code == 403 { settings.dropCar = false } catch {}
        sending = false
    }

    // MARK: Friends

    /// Runs while the app is on screen.
    func watch() async {
        onScreen = true; lookAt = .distantPast
        defer { onScreen = false }
        while !Task.isCancelled {
            if !friends.joined { if !mates.isEmpty { mates = [] }; listAt = .distantPast }
            else { if settings.dropCar, Date.now.timeIntervalSince(sentAt) > 10 { await drop() }; if unsent != nil { await send() }; await look() }
            try? await Task.sleep(for: .seconds(1))
        }
    }
    func lookNow() { lookAt = .distantPast }

    private func look() async {
        guard !looking, Date.now >= lookAt else { return }
        looking = true
        defer { looking = false }
        do {
            // Who is a friend changes seldom.
            if Date.now.timeIntervalSince(listAt) > 900 { try await friends.reload(); listAt = .now; count(friends.others.count * 3 + 2) }
            let people = friends.others
            count(people.count * 2)
            var found: [(Racer, LiveCar?)] = []
            for p in people { found.append((p, LiveCar(try await friends.readCar(p.id)))) }
            mates = found.map { p, car in place(p, car) }
            if failed { failed = false }
            talk()
        } catch { if !failed { failed = true } }
        lookAt = .now.addingTimeInterval(LiveCar.pause(mates.compactMap(\.car), now: Self.now, reads: count(0)))
    }
    private func place(_ p: Racer, _ car: LiveCar?) -> Mate {
        let old = mates.first { $0.id == p.id }
        var new = old ?? Mate(id: p.id, name: p.name)
        new.name = p.name; new.car = car
        guard let car, car.isOnMap(Self.now), let pose = car.pose else { new.trail = []; new.from = nil; return new }
        if old?.car?.when != car.when { new.from = old?.pose(at: .now); new.movedAt = .now }
        let step = new.trail.last.map { RouteTracker.metres($0, pose.at) } ?? .infinity
        if car.drives, step > 15 { new.trail = (step > 1000 ? [] : new.trail.suffix(13)) + [pose.at] }
        return new
    }
    private func talk() {
        guard let here = nav.location?.coordinate else { return }
        if let text = pack.hint(at: here, goal: nav.isDriving ? goal?.at : nil, cars: mates.map { ($0.id, $0.name, $0.car) }, now: Self.now) { nav.announce(text, language: "en-US") }
    }
    static var now: Int { Int(Date.now.timeIntervalSince1970) }

    /// Reads of today, over all starts of the app.
    @discardableResult private func count(_ more: Int) -> Int {
        let day = Date.now.formatted(.iso8601.year().month().day()), store = UserDefaults.standard, n = (store.string(forKey: "liveDay") == day ? store.integer(forKey: "liveReads") : 0) + more
        if more > 0 { store.set(day, forKey: "liveDay"); store.set(n, forKey: "liveReads") }
        return n
    }
}

extension LiveCar.Tint {
    var color: Color {
        switch self {
        case .blue: Color(red: 0.18, green: 0.48, blue: 0.94); case .red: Color(red: 0.9, green: 0.21, blue: 0.18); case .green: Color(red: 0.12, green: 0.62, blue: 0.23); case .yellow: Color(red: 0.95, green: 0.72, blue: 0.02)
        case .orange: Color(red: 0.94, green: 0.48, blue: 0.07); case .purple: Color(red: 0.55, green: 0.36, blue: 0.96); case .white: Color(white: 0.95); case .black: Color(red: 0.17, green: 0.18, blue: 0.2)
        }
    }
}

/// A car from above, front up. Our own drawing, the same numbers as `SHAPES` in `docs/live.js`.
struct CarPicture: View {
    let shape: LiveCar.Shape, tint: LiveCar.Tint
    var size: CGFloat = 46
    /// Width, length, corner, start and end of the glass, and of a loading bed.
    private var form: [CGFloat] {
        switch shape { case .hatch: [18, 34, 7, 11, 30]; case .sedan: [18, 40, 7, 13, 31]; case .suv: [20, 38, 6, 11, 35]; case .van: [20, 42, 5, 8, 39]; case .pickup: [20, 43, 5, 10, 21, 24, 41]; case .sport: [19, 38, 9, 16, 29] }
    }
    var body: some View {
        Canvas { g, s in
            let f = form, k = s.width / 46, w = f[0], x = (46 - w) / 2, y = (46 - f[1]) / 2, dark = Color(red: 0.06, green: 0.07, blue: 0.1)
            func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> Path { Path(roundedRect: CGRect(x: x * k, y: y * k, width: w * k, height: h * k), cornerRadius: r * k) }
            let whole = box(x, y, w, f[1], f[2])
            g.fill(whole, with: .color(tint.color)); g.stroke(whole, with: .color(.white), lineWidth: 2 * k)
            g.fill(box(x + 2.5, y + f[3], w - 5, f[4] - f[3], 4), with: .color(dark.opacity(0.82)))
            g.fill(box(x + 4, y + f[3] + 6, w - 8, max(3, f[4] - f[3] - 11), 2), with: .color(tint.color))
            if f.count > 5 { g.fill(box(x + 3, y + f[5], w - 6, f[6] - f[5], 2), with: .color(dark.opacity(0.55))) }
            for side in [x + 1.5, x + w - 5.5] { g.fill(box(side, y + 0.8, 4, 2.4, 1), with: .color(Color(red: 1, green: 0.96, blue: 0.78))) }
        }
        .frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// A friend on the map.
struct MateMark: View {
    let mate: LiveFriends.Mate, car: LiveCar
    /// The way the car points on the screen.
    let turned: Double
    var body: some View {
        CarPicture(shape: car.shape, tint: car.tint).rotationEffect(.degrees(turned)).shadow(color: .black.opacity(0.4), radius: 3, y: 2).opacity(car.isLive(LiveFriends.now) ? 1 : 0.6)
            .overlay(alignment: .bottom) {
                Text(mate.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).lineLimit(1).frame(maxWidth: 130).fixedSize()
                    .padding(.horizontal, 8).padding(.vertical, 2).background(.black.opacity(0.72), in: .rect(cornerRadius: 8)).offset(y: 22)
            }
            .allowsHitTesting(false).accessibilityElement().accessibilityLabel("\(mate.name), \(LiveCar.status(car, LiveFriends.now))")
    }
}

/// The Friends part of the TripRank page.
struct LiveList: View {
    let close: () -> Void, logIn: () -> Void
    @Environment(Settings.self) private var settings
    @Environment(NavModel.self) private var nav
    @Environment(Friends.self) private var friends
    @Environment(LiveFriends.self) private var live
    @Environment(\.openPage) private var openPage
    @State private var asking = false

    var body: some View {
        List {
            if friends.joined { sharing; people; car } else {
                Section { Button("Log in or create an account", action: logIn) } footer: { Text("See the cars of your friends on the map, and show them yours when you want to. That needs a free account.") }
            }
        }
        .onAppear { live.lookNow() }
        .confirmationDialog("Show your car to all your friends?", isPresented: $asking, titleVisibility: .visible) { Button("Switch it on") { live.share(true) } } message: {
            Text("All your friends (\(friends.others.count)) see where you drive and where you park, each time, until you switch it off. " + (settings.home == nil ? "You have not saved Home. Save it first, and nobody sees your car near it." : "Around Home, 300 m, no place is sent."))
        }
    }

    @ViewBuilder private var sharing: some View {
        Section {
            Toggle("Friends see my car while I drive", isOn: Binding { settings.shareCar } set: { if $0 { asking = true } else { live.share(false) } }).font(.system(size: 18, weight: .semibold))
            if settings.shareCar, let goal = live.goal {
                Toggle(isOn: Binding { live.along } set: { live.along = $0 }) { VStack(alignment: .leading) { Text("Take friends along"); Text("They see \(goal.name) and can drive there too").font(.system(size: 14)).foregroundStyle(.secondary) } }
            }
        } footer: {
            Text(settings.dropCar ? "Off. Your car leaves the server when there is a connection." : !settings.shareCar ? "Off. Nobody sees where you are." : settings.home == nil ? "On. Save Home under Search, then nobody sees your car within 300 m of it." : "On, but never within 300 m of Home. Switch it off and your car is gone right away.")
        }
    }
    private var people: some View {
        Section {
            TimelineView(.periodic(from: .now, by: 5)) { _ in
                let now = LiveFriends.now, all = live.mates.sorted { ($0.car?.isLive(now) == true ? 1 : 0, $0.car?.when ?? 0, $1.name) > ($1.car?.isLive(now) == true ? 1 : 0, $1.car?.when ?? 0, $0.name) }
                VStack(spacing: 12) {
                    if all.isEmpty { Text("Add a friend under Ranks. When they switch this on too, their car shows up on your map.").foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
                    ForEach(all) { row($0, now) }
                }
            }
            if live.failed { Text("No connection. Places may be old").font(.system(size: 15, weight: .semibold)) }
        } header: { Text("Friends") } footer: { Text("Places are up to 20 seconds old, so never drive by them.") }
    }
    private func row(_ m: LiveFriends.Mate, _ now: Int) -> some View {
        HStack(spacing: 12) {
            CarPicture(shape: m.car?.shape ?? .hatch, tint: m.car?.tint ?? .black, size: 42).rotationEffect(.degrees(90))
            VStack(alignment: .leading, spacing: 2) {
                Text(m.name).font(.system(size: 18, weight: .semibold)).lineLimit(1)
                Text(detail(m, now)).font(.system(size: 14)).foregroundStyle(m.car?.isLive(now) == true ? .green : .secondary)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            if let car = m.car, car.isLive(now), let goal = car.goal {
                Button("Drive there too") { nav.choose(Place(name: goal.name, detail: "With \(m.name)", latitude: goal.at.latitude, longitude: goal.at.longitude)); live.along = settings.shareCar; close() }.buttonStyle(.borderedProminent)
            } else if let car = m.car, car.isOnMap(now), let pose = car.pose {
                Button("Show") { settings.googleMap = false; openPage(.drive); live.wanted = Place(name: m.name, detail: "", latitude: pose.at.latitude, longitude: pose.at.longitude); close() }.buttonStyle(.bordered)
            }
        }
        .frame(minHeight: 44)
    }
    private func detail(_ m: LiveFriends.Mate, _ now: Int) -> String {
        var parts = [LiveCar.status(m.car, now)]
        if let car = m.car, car.isOnMap(now), let pose = car.pose, let here = nav.location { parts.append(Format.distance(RouteTracker.metres(here.coordinate, pose.at))) }
        if let car = m.car, car.isLive(now), let goal = car.goal { parts.append("to \(goal.name)") }
        return parts.joined(separator: ", ")
    }
    private var car: some View {
        Section {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: 8)], spacing: 8) { ForEach(LiveCar.Shape.allCases) { s in choice(s.name, settings.carShape == s) { settings.carShape = s } label: { CarPicture(shape: s, tint: settings.carTint, size: 42) } } }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: 8)], spacing: 8) { ForEach(LiveCar.Tint.allCases) { t in choice(t.rawValue.capitalized, settings.carTint == t) { settings.carTint = t } label: { Circle().fill(t.color).stroke(.white.opacity(0.8), lineWidth: 2).frame(width: 30, height: 30) } } }
        } header: { Text("My car") } footer: { Text("Only accepted friends see it, and only the last place. There is no trail on the server and no speed. Behind other apps it goes on during a trip or while your car's Bluetooth is connected.") }
    }
    private func choice(_ name: String, _ on: Bool, _ action: @escaping () -> Void, @ViewBuilder label: () -> some View) -> some View {
        Button(action: action) { label().frame(maxWidth: .infinity, minHeight: 52).background(.white.opacity(0.1), in: .rect(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).stroke(.white, lineWidth: on ? 2.5 : 0)) }
            .buttonStyle(.plain).accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
    }
}
