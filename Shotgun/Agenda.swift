import EventKit
import MapKit
import SwiftUI
import UserNotifications

/// An appointment somewhere else, and when to leave for it.
nonisolated struct Appointment: Equatable, Identifiable {
    var id: String
    var title: String
    var place: Place
    var start: Date
    /// Seconds on the road, with the usual traffic of that hour.
    var travel: Double
    /// Five minutes to park and walk in.
    static let spare = 300.0
    var leave: Date { start.addingTimeInterval(-travel - Self.spare) }

    /// Shown from three hours before leaving until it begins.
    func isDue(at now: Date) -> Bool { leave.timeIntervalSince(now) < 3 * 3600 && now < start }
    func isLate(at now: Date) -> Bool { leave.timeIntervalSince(now) < 60 }

    /// A calendar also holds links to calls. Nobody drives there.
    static func isAddress(_ text: String) -> Bool {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return words.count > 2 && !words.contains("://") && !["online", "zoom", "google meet", "microsoft teams", "whatsapp"].contains(where: words.hasPrefix)
    }
}

/// Reads the calendar of the iPhone, only when the driver turned it on. Nothing leaves the phone but the address, which Apple Maps looks up.
@MainActor @Observable final class Agenda: NSObject, UNUserNotificationCenterDelegate {
    private(set) var next: Appointment?
    /// iOS says no. Only its own settings can change that.
    private(set) var refused = false
    @ObservationIgnored private let settings: Settings
    @ObservationIgnored private let nav: NavModel
    @ObservationIgnored private let store = EKEventStore()
    @ObservationIgnored private var found: [String: Place] = [:]
    #if DEBUG
    @ObservationIgnored private var seeded = false
    #endif

    init(settings: Settings, nav: NavModel) {
        self.settings = settings; self.nav = nav
        super.init()
        UNUserNotificationCenter.current().delegate = self
    }

    func turn(_ on: Bool) async {
        settings.tellLeave = on
        guard on else { next = nil; plan([]); return }
        let allowed = (try? await store.requestFullAccessToEvents()) == true
        refused = !allowed
        guard allowed else { settings.tellLeave = false; return }
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        await look()
    }

    /// Runs while the app is on screen.
    func watch() async {
        while !Task.isCancelled {
            await look()
            try? await Task.sleep(for: .seconds(nav.location == nil ? 3 : 300))
        }
    }

    private func look() async {
        guard settings.tellLeave, EKEventStore.authorizationStatus(for: .event) == .fullAccess else { if next != nil { next = nil }; return }
        guard let here = nav.location else { return }
        #if DEBUG
        seed()
        #endif
        let now = Date.now
        // A day and a half ahead: the warning for the morning also comes when the app was last open the evening before.
        let events = store.events(matching: store.predicateForEvents(withStart: now, end: now.addingTimeInterval(36 * 3600), calendars: nil))
            .filter { !$0.isAllDay && $0.startDate > now && $0.status != .canceled && $0.attendees?.first(where: \.isCurrentUser)?.participantStatus != .declined }
            .sorted { $0.startDate < $1.startDate }
        var all: [Appointment] = []
        for event in events where all.count < 5 {
            guard let place = await place(of: event, near: here), !Task.isCancelled else { continue }
            guard here.distance(from: CLLocation(latitude: place.latitude, longitude: place.longitude)) > 300 else { continue }
            guard let travel = await travel(from: here, to: place, by: event.startDate) else { continue }
            all.append(Appointment(id: "\(event.calendarItemIdentifier) \(event.startDate.timeIntervalSince1970)", title: event.title ?? "Appointment", place: place, start: event.startDate, travel: travel))
        }
        guard !Task.isCancelled, settings.tellLeave else { return }
        // Without a connection no way is found. The times from before are better than none.
        if all.isEmpty, let old = next, events.contains(where: { $0.startDate == old.start }) { return }
        if next != all.first { next = all.first }
        plan(all)
    }

    private func place(of event: EKEvent, near here: CLLocation) async -> Place? {
        let title = event.title ?? "Appointment"
        if let spot = event.structuredLocation?.geoLocation?.coordinate { return Place(name: title, detail: event.location ?? "", latitude: spot.latitude, longitude: spot.longitude) }
        guard let address = event.location, Appointment.isAddress(address) else { return nil }
        if var known = found[address] { known.name = title; return known }
        let ask = MKLocalSearch.Request()
        ask.naturalLanguageQuery = address
        ask.region = MKCoordinateRegion(center: here.coordinate, latitudinalMeters: 60_000, longitudinalMeters: 60_000)
        // "Room 3" can be anywhere in the world. Further than a drive is a wrong guess.
        guard let hit = try? await MKLocalSearch(request: ask).start().mapItems.first?.location, hit.distance(from: here) < 150_000 else { return nil }
        let place = Place(name: title, detail: address, latitude: hit.coordinate.latitude, longitude: hit.coordinate.longitude)
        found[address] = place
        return place
    }

    private func travel(from here: CLLocation, to place: Place, by arrival: Date) async -> Double? {
        let ask = MKDirections.Request()
        ask.source = MKMapItem(location: here, address: nil)
        ask.destination = MKMapItem(location: CLLocation(latitude: place.latitude, longitude: place.longitude), address: nil)
        ask.transportType = .automobile
        ask.arrivalDate = arrival
        ask.tollPreference = settings.avoidTolls ? .avoid : .any
        let way = MKDirections(request: ask)
        return try? await NavModel.answer(within: 10) { done in way.calculateETA { reply, error in done(reply.map { .success($0.expectedTravelTime) } ?? .failure(error ?? MKError(.unknown))) } }
    }

    /// iOS shows these at their time, also when Shotgun is closed.
    private func plan(_ all: [Appointment]) {
        let centre = UNUserNotificationCenter.current()
        centre.removeAllPendingNotificationRequests()
        for a in all {
            let wait = a.leave.addingTimeInterval(-600).timeIntervalSinceNow
            guard wait > 1 else { continue }
            let note = UNMutableNotificationContent()
            note.title = "Leave at \(a.leave.formatted(date: .omitted, time: .shortened))"
            note.body = "\(a.title): \(Format.duration(a.travel)) with the usual traffic."
            note.sound = .default
            centre.add(UNNotificationRequest(identifier: a.id, content: note, trigger: UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false)))
        }
    }

    nonisolated func userNotificationCenter(_ centre: UNUserNotificationCenter, willPresent note: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .sound] }

    #if DEBUG
    /// "-fakeevent 90" puts a real event 90 minutes from now into the calendar of the simulator, "-fakeaddress" gives it only words as its place.
    private func seed() {
        guard !seeded else { return }
        seeded = true
        let words = ProcessInfo.processInfo.arguments
        guard let at = words.firstIndex(of: "-fakeevent"), words.count > at + 1, let minutes = Double(words[at + 1]), let home = store.defaultCalendarForNewEvents else { return }
        for old in store.events(matching: store.predicateForEvents(withStart: .now.addingTimeInterval(-86400), end: .now.addingTimeInterval(2 * 86400), calendars: nil)) where old.title.hasPrefix("Shotgun test") {
            try? store.remove(old, span: .thisEvent)
        }
        let event = EKEvent(eventStore: store)
        event.title = "Shotgun test dentist"; event.calendar = home
        event.startDate = .now.addingTimeInterval(minutes * 60); event.endDate = event.startDate.addingTimeInterval(1800)
        if words.contains("-fakeaddress") { event.location = "Tunjungan Plaza, Surabaya" } else {
            let spot = EKStructuredLocation(title: "Dentist"); spot.geoLocation = CLLocation(latitude: -7.2752, longitude: 112.6420); event.structuredLocation = spot
        }
        try? store.save(event, span: .thisEvent)
    }
    #endif
}

/// Beside the search on the dashboard: when to leave, one tap from the route.
struct LeaveButton: View {
    let appointment: Appointment
    let now: Date
    @Environment(NavModel.self) private var nav
    var body: some View {
        let late = appointment.isLate(at: now)
        Button { nav.choose(appointment.place) } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text(late ? "Leave now" : "Leave \(appointment.leave.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)))").font(.system(size: 18, weight: .bold)).monospacedDigit()
                Text(appointment.title).font(.system(size: 14, weight: .medium)).opacity(0.85)
            }
            .lineLimit(1).foregroundStyle(.white).padding(.horizontal, 16).frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
            .background(late ? Color(red: 0.80, green: 0.30, blue: 0.05) : .blue, in: .capsule)
        }
        .buttonStyle(Press()).accessibilityElement(children: .combine).accessibilityValue("\(Format.duration(appointment.travel)) on the road").accessibilityIdentifier("leave")
    }
}
