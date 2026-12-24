import CallKit
import ContactsUI
import SwiftUI

/// Knows whether a phone call is going on. iOS does not tell apps who is calling and does not let them answer.
@Observable final class Calls: NSObject, CXCallObserverDelegate {
    private(set) var since: Date?
    var isActive: Bool { since != nil }
    @ObservationIgnored private let observer = CXCallObserver()

    override init() {
        super.init()
        observer.setDelegate(self, queue: .main)
        update()
        #if DEBUG
        // The simulator has no phone, so the tests ask for a pretend call.
        if ProcessInfo.processInfo.arguments.contains("-oncall") { since = .now }
        #endif
    }

    nonisolated func callObserver(_ o: CXCallObserver, callChanged call: CXCall) { MainActor.assumeIsolated { update() } }

    private func update() {
        let talking = observer.calls.contains { $0.hasConnected && !$0.hasEnded }
        since = talking ? since ?? .now : nil
    }
}

struct CallStrip: View {
    let since: Date
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "phone.fill").font(.system(size: 20, weight: .bold))
            Text("On a call").font(.system(size: 19, weight: .semibold))
            Text(since, style: .timer).font(.system(size: 19, weight: .bold)).monospacedDigit()
            Spacer(minLength: 0)
            Text("Turns are shown, not spoken").font(.system(size: 15, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .foregroundStyle(.white).padding(.horizontal, 18).frame(height: 46)
        .background(Color(red: 0.08, green: 0.47, blue: 0.22), in: .rect(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }
}

struct CallsPage: View {
    @Environment(Settings.self) private var settings
    @State private var editing = false
    @State private var sheet: Sheet?
    private enum Sheet: String, Identifiable { case keypad, handsFree; var id: String { rawValue } }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 8)], spacing: 8) {
                ForEach(settings.callers) { caller in
                    tile(caller.name, editing ? "minus.circle.fill" : "phone.fill", caller.number) {
                        if editing { settings.callers.removeAll { $0 == caller } }
                        else if let url = caller.url { UIApplication.shared.open(url) }
                    }
                    .accessibilityLabel(editing ? "Remove \(caller.name)" : "Call \(caller.name)")
                }
                tile("Keypad", "circle.grid.3x3.fill") { sheet = .keypad }
                tile("Add a person", "plus", settings.callers.isEmpty ? "One tap to call them" : nil) {
                    ContactPicker.shared.pick { new in if !settings.callers.contains(new) { settings.callers.append(new) } }
                }
                if !settings.callers.isEmpty {
                    tile(editing ? "Done" : "Remove people", editing ? "checkmark" : "pencil") { editing.toggle() }
                }
                tile("Hands-free calls", "waveform", "Answer without touching") { sheet = .handsFree }
            }
            .padding(.vertical, 4)
        }
        .onChange(of: settings.callers.isEmpty) { editing = false }
        .fullScreenCover(item: $sheet) { which in
            switch which {
            case .keypad: Keypad()
            case .handsFree: HandsFree()
            }
        }
    }

    private func tile(_ title: String, _ symbol: String, _ detail: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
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
        .buttonStyle(Press())
    }
}

private struct SheetPage<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text(title).font(.system(size: 24, weight: .bold))
                Spacer()
                RoundButton("Close", "xmark") { dismiss() }
            }
            content
        }
        .foregroundStyle(.white).padding(8)
        .background(Color.ground.ignoresSafeArea())
        .preferredColorScheme(.dark)
    }
}

private struct Keypad: View {
    @State private var number = ""
    var body: some View {
        SheetPage(title: "Keypad") {
            GeometryReader { box in
                let wide = box.size.width > box.size.height
                let layout = wide ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 12))
                layout {
                    VStack(spacing: 8) {
                        Text(number.isEmpty ? " " : number).font(.system(size: 34, weight: .bold)).lineLimit(1).minimumScaleFactor(0.5)
                            .frame(maxWidth: .infinity, minHeight: 64).background(Color.panel, in: .rect(cornerRadius: 14))
                            .accessibilityIdentifier("number")
                        if wide { Spacer(minLength: 0) }
                        HStack(spacing: 8) {
                            key("+") { if number.isEmpty { number = "+" } }
                            key("Delete", size: 19) { if !number.isEmpty { number.removeLast() } }
                        }
                        .frame(height: 60)
                        Button { if let url = Caller(name: "", number: number).url { UIApplication.shared.open(url) } } label: {
                            Text("Call").font(.system(size: 22, weight: .bold)).foregroundStyle(Color.ground).frame(maxWidth: .infinity, minHeight: 62)
                                .background(.white, in: .rect(cornerRadius: 14))
                        }
                        .buttonStyle(Press()).disabled(number.count < 3).opacity(number.count < 3 ? 0.4 : 1)
                    }
                    Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                        ForEach(["123", "456", "789", "*0#"], id: \.self) { row in
                            GridRow { ForEach(row.map(String.init), id: \.self) { digit in key(digit) { if number.count < 20 { number += digit } } } }
                        }
                    }
                }
            }
        }
    }

    private func key(_ label: String, size: CGFloat = 28, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.system(size: size, weight: .semibold)).foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.panel, in: .rect(cornerRadius: 14))
        }
        .buttonStyle(Press())
    }
}

private struct HandsFree: View {
    var body: some View {
        SheetPage(title: "Hands-free calls") {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("iOS keeps answering calls to itself, so no app can do it. These iPhone settings make it work like CarPlay, on top of Shotgun:")
                    Text("1. Siri, Announce Calls: Always. Siri says who is calling and you answer by voice.")
                    Text("2. Apps, Phone, Incoming Calls: Banner. A call shows a small banner with an answer button, and the map stays visible.")
                    Text("3. Optional: Accessibility, Touch, Call Audio Routing, Auto-Answer Calls. Turn it off again after the drive.")
                    Text("While you talk, Shotgun keeps showing the turns and stops speaking them.").opacity(0.75)
                }
                .font(.system(size: 19, weight: .medium)).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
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
