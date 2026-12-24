import MapKit
import SwiftUI

struct SearchPage: View {
    let title: String
    let chosen: (Place) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(Settings.self) private var settings
    @Environment(NavModel.self) private var nav
    @State private var text = ""
    @State private var results: Results = .none
    @State private var lookedFor = ""
    @FocusState private var typing: Bool

    private enum Results: Equatable { case none, looking, found([Place]), failed }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                TextField(title, text: $text)
                    .font(.system(size: 24, weight: .semibold)).focused($typing).submitLabel(.search).autocorrectionDisabled()
                    .padding(.horizontal, 18).frame(height: 56).background(Color.panel, in: .rect(cornerRadius: 14))
                RoundButton("Close search", "xmark") { dismiss() }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(PlaceSearch.nearby, id: \.name) { item in
                        Button { typing = false; Task { await lookNearby(item.kind, item.name) } } label: {
                            Label(item.name, systemImage: item.symbol).font(.system(size: 18, weight: .semibold)).foregroundStyle(.white)
                                .padding(.horizontal, 14).frame(height: 48).background(Color.panel, in: .rect(cornerRadius: 12))
                        }
                        .buttonStyle(Press())
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                LazyVStack(spacing: 6) {
                    switch results {
                    case .none: ForEach(settings.recents) { row($0, "clock.arrow.circlepath") }
                    case .looking: ProgressView().controlSize(.large).padding(30)
                    case .found(let places):
                        if places.isEmpty { note("No place found for \"\(lookedFor)\"") }
                        ForEach(places) { row($0, "mappin") }
                    case .failed: note("Search did not work. Check your internet connection.")
                    }
                }
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .padding(.horizontal, 8).padding(.top, 8)
        .background(Color.ground.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onAppear { typing = true }
        .task(id: text) { await search() }
    }

    private func search() async {
        let wanted = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard wanted.count > 1 else { results = .none; return }
        lookedFor = wanted
        do {
            try await Task.sleep(for: .milliseconds(400))
            if results == .none || results == .failed { results = .looking }
            let places = try await PlaceSearch.find(wanted, near: nav.location?.coordinate)
            try Task.checkCancellation()
            var seen = Set<String>()
            results = .found(places.filter { seen.insert($0.id).inserted })
        } catch { if !Task.isCancelled { results = .failed } }
    }

    private func lookNearby(_ kind: MKPointOfInterestCategory, _ name: String) async {
        text = ""
        lookedFor = name
        // Clearing the text shows the recent places again. Wait for that, then replace them.
        try? await Task.sleep(for: .milliseconds(50))
        guard let here = nav.location?.coordinate else { results = .failed; return }
        results = .looking
        let found = try? await PlaceSearch.nearest(kind, to: here)
        guard text.isEmpty, lookedFor == name else { return }
        results = found.map(Results.found) ?? .failed
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 20, weight: .medium)).foregroundStyle(.white.opacity(0.75)).padding(24)
    }

    private func row(_ place: Place, _ symbol: String) -> some View {
        Button { chosen(place); dismiss() } label: {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.system(size: 20, weight: .semibold)).frame(width: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(place.name).font(.system(size: 20, weight: .semibold))
                    if !place.detail.isEmpty { Text(place.detail).font(.system(size: 15, weight: .medium)).opacity(0.7) }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                if let here = nav.location?.coordinate {
                    Text(Format.distance(RouteTracker.metres(here, place.coordinate))).font(.system(size: 16, weight: .semibold)).opacity(0.7).fixedSize()
                }
            }
            .foregroundStyle(.white).padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 62)
            .background(Color.panel, in: .rect(cornerRadius: 14))
        }
        .buttonStyle(Press())
        .accessibilityIdentifier("place")
    }
}
