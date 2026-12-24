import ContactsUI
import SwiftUI

struct Launcher: Identifiable {
    var name: String
    var symbol: String
    var color: Color
    var link: String
    var id: String { name }
    var url: URL { URL(string: link)! }

    static let all = [
        Launcher(name: "Google Maps", symbol: "map.fill", color: .init(red: 0.10, green: 0.45, blue: 0.91), link: "comgooglemaps://"),
        Launcher(name: "Waze", symbol: "car.fill", color: .init(red: 0.05, green: 0.52, blue: 0.68), link: "waze://"),
        Launcher(name: "Spotify", symbol: "waveform", color: .init(red: 0.07, green: 0.50, blue: 0.24), link: "spotify:"),
        Launcher(name: "YouTube Music", symbol: "play.circle.fill", color: .init(red: 0.80, green: 0.08, blue: 0.10), link: "youtubemusic://"),
        Launcher(name: "Podcasts", symbol: "mic.fill", color: .init(red: 0.52, green: 0.25, blue: 0.76), link: "podcasts://"),
        Launcher(name: "WhatsApp", symbol: "message.fill", color: .init(red: 0.06, green: 0.50, blue: 0.36), link: "whatsapp://"),
        Launcher(name: "Telegram", symbol: "paperplane.fill", color: .init(red: 0.11, green: 0.47, blue: 0.70), link: "tg://"),
        Launcher(name: "Messages", symbol: "bubble.left.fill", color: .init(red: 0.10, green: 0.52, blue: 0.20), link: "sms:"),
        Launcher(name: "Gojek", symbol: "bag.fill", color: .init(red: 0.00, green: 0.48, blue: 0.10), link: "gojek://"),
        Launcher(name: "Grab", symbol: "takeoutbag.and.cup.and.straw.fill", color: .init(red: 0.00, green: 0.46, blue: 0.24), link: "grab://"),
    ]
    static var installed: [Launcher] { all.filter { UIApplication.shared.canOpenURL($0.url) } }

    /// Starts navigation in the Google Maps app, or on Google's website when the app is missing. Needs no key.
    static func googleMaps(to place: Place) -> URL {
        var url = URLComponents(string: "https://www.google.com/maps/dir/")!
        url.queryItems = ["api": "1", "destination": "\(place.latitude),\(place.longitude)", "travelmode": "driving", "dir_action": "navigate"]
            .map { URLQueryItem(name: $0.key, value: $0.value) }
        return url.url!
    }
}

struct AppsPage: View {
    @State private var settingsOpen = false
    @State private var apps: [Launcher] = []
    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 12)], spacing: 16) {
                ForEach(apps) { app in tile(app.name, app.symbol, app.color) { UIApplication.shared.open(app.url) } }
                tile("Settings", "gearshape.fill", .init(white: 0.36)) { settingsOpen = true }
            }
            .padding(.vertical, 12)
        }
        .onAppear { apps = Launcher.installed }
        .fullScreenCover(isPresented: $settingsOpen) { SettingsPage() }
    }

    private func tile(_ name: String, _ symbol: String, _ color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 34, weight: .semibold)).frame(width: 78, height: 78).background(color, in: .rect(cornerRadius: 19))
                Text(name).font(.system(size: 16, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .foregroundStyle(.white).frame(maxWidth: .infinity)
        }
        .buttonStyle(Press())
    }
}

struct CallsPage: View {
    @Environment(Settings.self) private var settings
    @State private var editing = false
    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 8)], spacing: 8) {
                ForEach(settings.callers) { caller in
                    Button {
                        if editing { settings.callers.removeAll { $0 == caller } }
                        else if let url = caller.url { UIApplication.shared.open(url) }
                    } label: { row(caller.name, editing ? "minus.circle.fill" : "phone.fill", detail: caller.number) }
                    .buttonStyle(Press())
                    .accessibilityLabel(editing ? "Remove \(caller.name)" : "Call \(caller.name)")
                }
                Button { ContactPicker.shared.pick { new in if !settings.callers.contains(new) { settings.callers.append(new) } } } label: {
                    row("Add a person", "plus", detail: settings.callers.isEmpty ? "One tap to call them from here" : nil)
                }
                .buttonStyle(Press())
                if !settings.callers.isEmpty {
                    Button { editing.toggle() } label: { row(editing ? "Done" : "Remove people", editing ? "checkmark" : "pencil", detail: nil) }.buttonStyle(Press())
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func row(_ title: String, _ symbol: String, detail: String?) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 22, weight: .bold)).frame(width: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 21, weight: .semibold))
                if let detail { Text(detail).font(.system(size: 15, weight: .medium)).opacity(0.7) }
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white).padding(.horizontal, 16).frame(maxWidth: .infinity, minHeight: 78)
        .background(Color.panel, in: .rect(cornerRadius: 16))
    }
}

/// Apple's own contact picker. It needs no access to the address book: the app only gets the number that is tapped.
final class ContactPicker: NSObject, CNContactPickerDelegate {
    static let shared = ContactPicker()
    private var done: ((Caller) -> Void)?

    func pick(_ done: @escaping (Caller) -> Void) {
        self.done = done
        let picker = CNContactPickerViewController()
        picker.delegate = self
        picker.displayedPropertyKeys = [CNContactPhoneNumbersKey]
        picker.predicateForEnablingContact = NSPredicate(format: "phoneNumbers.@count > 0")
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        window?.rootViewController?.present(picker, animated: true)
    }

    func contactPicker(_ picker: CNContactPickerViewController, didSelect property: CNContactProperty) {
        guard let number = (property.value as? CNPhoneNumber)?.stringValue else { return }
        let name = CNContactFormatter.string(from: property.contact, style: .fullName) ?? number
        done?(Caller(name: name, number: number))
    }
}

struct SettingsPage: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Settings.self) private var settings
    @Environment(Spotify.self) private var spotify

    var body: some View {
        @Bindable var settings = settings
        NavigationStack {
            Form {
                Section("Car") {
                    Picker("Driver sits on the", selection: $settings.driverOnRight) {
                        Text("Left").tag(false)
                        Text("Right").tag(true)
                    }
                    Toggle("Avoid toll roads", isOn: $settings.avoidTolls)
                }
                Section("Saved places") {
                    saved("Home", settings.home) { settings.home = nil }
                    saved("Work", settings.work) { settings.work = nil }
                    if !settings.recents.isEmpty { Button("Clear recent places", role: .destructive) { settings.recents = [] } }
                }
                if spotify.isLoggedIn {
                    Section("Spotify") { Button("Log out of Spotify", role: .destructive) { spotify.logOut() } }
                }
            }
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
    }

    @ViewBuilder private func saved(_ name: String, _ place: Place?, clear: @escaping () -> Void) -> some View {
        LabeledContent(name) {
            if let place { HStack { Text(place.name).lineLimit(1); Button("Remove", role: .destructive, action: clear) } } else { Text("Not set") }
        }
    }
}
