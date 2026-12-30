import CoreLocation
import SwiftUI

/// One drive, with or without a route.
nonisolated struct Trip: Codable, Identifiable, Equatable {
    var start: Date
    var end: Date
    var metres = 0.0
    /// Where the route went. Empty for a drive without one.
    var to = ""
    var from: Place?
    /// The place the route went to, else where the drive ended, without a name.
    var goal: Place?
    /// Kilometres per hour.
    var top = 0
    /// Hard braking and hard acceleration.
    var brakes = 0, bolts = 0
    /// Metres above the driver's limit.
    var fast = 0.0
    /// The way it went, latitude and longitude, only kept for the newest trips.
    var path: [[Double]] = []
    var id: Date { start }
    var seconds: Double { end.timeIntervalSince(start) }
    var average: Int { seconds > 0 ? Int((metres / seconds * 3.6).rounded()) : 0 }
    var score: Int { DriveScore.of(metres: metres, brakes: brakes, bolts: bolts, fast: fast) }
    /// Ten points for each kilometre driven without a mistake.
    var points: Int { Int((metres / 1000 * Double(score) / 10).rounded()) }
    func rupiah(kmPerLitre: Int, price: Int) -> Double { metres / 1000 / Double(max(1, kmPerLitre)) * Double(price) }
}

/// Trips from older versions lack the newer things. They must not get lost for it.
nonisolated extension Trip {
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        start = try c.decode(Date.self, forKey: .start); end = try c.decode(Date.self, forKey: .end)
        metres = try c.decode(Double.self, forKey: .metres); to = try c.decodeIfPresent(String.self, forKey: .to) ?? ""
        from = try c.decodeIfPresent(Place.self, forKey: .from); goal = try c.decodeIfPresent(Place.self, forKey: .goal)
        top = try c.decodeIfPresent(Int.self, forKey: .top) ?? 0; brakes = try c.decodeIfPresent(Int.self, forKey: .brakes) ?? 0; bolts = try c.decodeIfPresent(Int.self, forKey: .bolts) ?? 0
        fast = try c.decodeIfPresent(Double.self, forKey: .fast) ?? 0; path = try c.decodeIfPresent([[Double]].self, forKey: .path) ?? []
    }
}

/// Turns positions into trips. No UI, no saving.
nonisolated struct TripRecorder {
    /// Longer than a red light or a jam that does not move. After that a new drive begins.
    static let pause = 600.0
    private(set) var trip: Trip?
    /// The last position that counted. Slow metres in between are caught up from here.
    private var last: CLLocation?
    /// The position just before, also a slow one, for braking.
    private var before: CLLocation?
    private var quietUntil = Date.distantPast

    /// A drive goes on when iOS stopped the app in the middle of it.
    init(resuming old: Trip? = nil) { trip = old }

    mutating func add(_ here: CLLocation, to place: Place? = nil, limit: Int = 100) {
        feel(here)
        // Slower than 9 km/h can be walking or a phone that lies still.
        guard (0...50).contains(here.horizontalAccuracy), here.speed >= 2.5 else { return }
        if let old = trip, (0...Self.pause).contains(here.timestamp.timeIntervalSince(old.end)) {
            if let last {
                let far = here.distance(from: last), time = here.timestamp.timeIntervalSince(last.timestamp)
                // Faster than 250 km/h is a GPS error.
                if time > 0, far / time < 70 { trip!.metres += far; if here.speed * 3.6 > Double(limit + 5) { trip!.fast += far } }
            }
            trip!.end = here.timestamp
        } else {
            guard here.speed >= 4.2 else { return }
            trip = Trip(start: here.timestamp, end: here.timestamp, from: Self.spot(here))
        }
        last = here
        trip!.top = max(trip!.top, Int((here.speed * 3.6).rounded()))
        draw(here)
        if let place { trip!.to = place.name; trip!.goal = place } else if trip!.to.isEmpty { trip!.goal = Self.spot(here) }
    }

    /// Speed lost or won in a second or so. GPS measures speed well, better than place.
    private mutating func feel(_ here: CLLocation) {
        defer { before = here.speed >= 0 && (0...50).contains(here.horizontalAccuracy) ? here : nil }
        guard trip != nil, let before, here.speed >= 0, (0...50).contains(here.horizontalAccuracy), here.timestamp > quietUntil else { return }
        let time = here.timestamp.timeIntervalSince(before.timestamp), push = (here.speed - before.speed) / max(time, 0.01)
        guard (0.8...3).contains(time) else { return }
        if push <= -3.5, before.speed >= 5 { trip!.brakes += 1; quietUntil = here.timestamp + 10 } else if push >= 3 { trip!.bolts += 1; quietUntil = here.timestamp + 10 }
    }
    /// A point every 100 m. A long way keeps every second one.
    private mutating func draw(_ here: CLLocation) {
        let c = here.coordinate, new = [(c.latitude * 1e5).rounded() / 1e5, (c.longitude * 1e5).rounded() / 1e5]
        if let old = trip!.path.last, here.distance(from: CLLocation(latitude: old[0], longitude: old[1])) < 100 { return }
        trip!.path.append(new)
        if trip!.path.count > 300 { trip!.path = trip!.path.enumerated().filter { $0.offset % 2 == 0 }.map(\.element) }
    }

    private static func spot(_ at: CLLocation) -> Place { Place(name: "", detail: "", latitude: at.coordinate.latitude, longitude: at.coordinate.longitude) }

    /// Arrived: the next metres belong to another trip.
    mutating func close() { trip = nil; last = nil; before = nil }
}

extension Format {
    /// Rp 12.500, to the nearest hundred: the fuel use is an estimate.
    nonisolated static func rupiah(_ n: Double) -> String {
        "Rp " + ((max(0, n) / 100).rounded() * 100).formatted(.number.precision(.fractionLength(0)).locale(Locale(identifier: "id_ID")))
    }
}

struct TripsPage: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Settings.self) private var settings
    @State private var clearing = false

    var body: some View {
        @Bindable var settings = settings
        let month = settings.trips.filter { Calendar.current.isDate($0.start, equalTo: .now, toGranularity: .month) }
        NavigationStack {
            List {
                Section("This month") {
                    HStack(alignment: .top) {
                        sum(Format.distance(month.reduce(0) { $0 + $1.metres }), "driven")
                        sum(month.isEmpty ? "0 min" : Format.duration(month.reduce(0) { $0 + $1.seconds }), "on the road")
                        sum(Format.rupiah(month.reduce(0) { $0 + cost($1) }), "fuel")
                    }
                    .accessibilityElement(children: .combine).accessibilityIdentifier("tripSum")
                }
                Section {
                    Stepper("\(settings.kmPerLitre) km per litre", value: $settings.kmPerLitre, in: 3...80)
                    Stepper("\(Format.rupiah(Double(settings.fuelPrice))) per litre", value: $settings.fuelPrice, in: 1_000...50_000, step: 50)
                } header: { Text("Your car") } footer: { Text("The cost is an estimate from these two numbers and changes with them, also for old trips. It starts with the price of Pertalite.") }
                Section {
                    reminder("Fill up", every: $settings.fuelEvery, since: $settings.fuelSince, steps: [200, 300, 400, 500, 600], done: "I filled up")
                    reminder("Service", every: $settings.serviceEvery, since: $settings.serviceSince, steps: [2000, 5000, 10_000], done: "Service done")
                } header: { Text("Remind me") } footer: { Text("Counts the kilometres in this log, so drives without Shotgun are missing. Tap the button each time you fill up or had a service.") }
                Section {
                    ForEach(settings.trips) { row($0) }.onDelete { settings.trips.remove(atOffsets: $0) }
                    if settings.trips.isEmpty { Text("Drives show up here by themselves, with or without a route, while Shotgun is open. With a route also when another app is in front.").foregroundStyle(.secondary) }
                    else { Button("Delete all trips", role: .destructive) { clearing = true } }
                } header: { Text("Trips") } footer: { Text("Trips stay on this iPhone.") }
            }
            .confirmationDialog("Delete all trips?", isPresented: $clearing, titleVisibility: .visible) { Button("Delete all", role: .destructive) { settings.trips = [] } }
            .navigationTitle("Trip log").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    @ViewBuilder private func reminder(_ name: String, every: Binding<Int>, since: Binding<Date?>, steps: [Int], done: String) -> some View {
        Picker(name, selection: Binding { every.wrappedValue } set: { every.wrappedValue = $0; if since.wrappedValue == nil { since.wrappedValue = .now } }) {
            Text("Off").tag(0)
            ForEach(steps, id: \.self) { Text("every \($0.formatted(.number.locale(Locale(identifier: "id_ID")))) km").tag($0) }
        }
        if every.wrappedValue > 0, let date = since.wrappedValue {
            LabeledContent("\(Int(settings.kilometres(since: date))) km so far") { Button(done) { since.wrappedValue = .now }.buttonStyle(.bordered) }
        }
    }
    private func cost(_ trip: Trip) -> Double { trip.rupiah(kmPerLitre: settings.kmPerLitre, price: settings.fuelPrice) }
    private func sum(_ value: String, _ name: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.system(size: 22, weight: .bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            Text(name).font(.system(size: 14)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    private func row(_ trip: Trip) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(trip.to.isEmpty ? "Drive" : trip.to).font(.system(size: 18, weight: .semibold)).lineLimit(1)
                Text(trip.start.formatted(.dateTime.weekday().day().month().hour().minute())).font(.system(size: 14)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(Format.distance(trip.metres)) · \(Format.duration(trip.seconds))").font(.system(size: 17, weight: .medium))
                Text(Format.rupiah(cost(trip))).font(.system(size: 14)).foregroundStyle(.secondary)
            }
            .monospacedDigit().lineLimit(1)
        }
        .accessibilityElement(children: .combine).accessibilityIdentifier("trip")
    }
}
