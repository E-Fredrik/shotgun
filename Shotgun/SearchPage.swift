import MapKit
import os
import SwiftUI

struct SearchPage: View {
    let title: String
    let kind: PlaceSearch.Kind?
    let chosen: (Place) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(Settings.self) private var settings
    @Environment(NavModel.self) private var nav
    @State private var text = ""
    @State private var results: Results = .none
    @State private var lookedFor = ""
    @FocusState private var typing: Bool
    @Environment(\.verticalSizeClass) private var height

    private enum Results: Equatable { case none, looking, found([Place]), failed(String) }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(title, text: $text).focused($typing).submitLabel(.search).autocorrectionDisabled()
                    if !text.isEmpty { Button("Clear", systemImage: "xmark.circle.fill") { text = "" }.labelStyle(.iconOnly).foregroundStyle(.secondary).frame(width: 44, height: 44) }
                }
                .font(.system(size: 21, weight: .medium)).padding(.leading, 18).padding(.trailing, 6).frame(height: 52).field(26)
                RoundButton("Close search", "xmark") { dismiss() }
            }
            // While typing in landscape there is only room for the results above the keyboard.
            if !(typing && height == .compact && !text.isEmpty) { ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(PlaceSearch.nearby) { kind in Chip(kind.name, kind.symbol, kind.color) { typing = false; Task { await look(near: kind) } }.frame(width: 72) }
                }
            }
            .fixedSize(horizontal: false, vertical: true) }
            ScrollView {
                LazyVStack(spacing: 0) {
                    switch results {
                    case .none:
                        if settings.recents.isEmpty { note("Search for a place, a street or a kind of food") }
                        ForEach(settings.recents) { row($0, "clock.fill") }
                    case .looking: ProgressView().controlSize(.large).padding(30)
                    case .found(let places):
                        if places.isEmpty { note("No place found for \"\(lookedFor)\"") }
                        ForEach(places) { row($0, "mappin") }
                    case .failed(let reason): note(reason)
                    }
                }
                .field(22)
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .padding(.horizontal, 12).padding(.top, 10)
        .onAppear { if kind == nil { typing = true } }
        .task { if let kind { await look(near: kind) } }
        .task(id: text) { await search() }
    }

    private func search() async {
        let wanted = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty else { if kind == nil || !lookedFor.isEmpty, !isNearby { results = .none }; return }
        guard wanted.count > 1 else { return }
        lookedFor = wanted
        do {
            try await Task.sleep(for: .milliseconds(300))
            if results == .none { results = .looking }
            let places = try await PlaceSearch.find(wanted, near: nav.location?.coordinate)
            try Task.checkCancellation()
            show(places)
        } catch {
            guard !Task.isCancelled else { return }
            Logger(subsystem: "shotgun", category: "search").error("search failed: \(error, privacy: .public)")
            results = .failed("Search did not work. Check your internet connection.")
        }
    }

    private var isNearby: Bool { PlaceSearch.nearby.contains { $0.name == lookedFor } }

    private func look(near kind: PlaceSearch.Kind) async {
        lookedFor = kind.name
        text = ""
        results = .looking
        var here = nav.location?.coordinate
        for _ in 0..<15 where here == nil { try? await Task.sleep(for: .milliseconds(200)); here = nav.location?.coordinate }
        guard let here else { results = .failed("Your position is not known yet."); return }
        let found = try? await PlaceSearch.nearest(kind.category, to: here)
        guard text.isEmpty, lookedFor == kind.name else { return }
        if let found { show(found) } else { results = .failed("Search did not work. Check your internet connection.") }
    }

    private func show(_ places: [Place]) {
        var seen = Set<String>()
        results = .found(places.filter { seen.insert($0.id).inserted })
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 18)).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(24).frame(maxWidth: .infinity)
    }

    private func row(_ place: Place, _ symbol: String) -> some View {
        Button { chosen(place); dismiss() } label: {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).foregroundStyle(.white).frame(width: 40, height: 40).background(.gray.gradient, in: .circle)
                VStack(alignment: .leading, spacing: 1) {
                    Text(place.name).font(.system(size: 18, weight: .semibold))
                    if !place.detail.isEmpty { Text(place.detail).font(.system(size: 15)).foregroundStyle(.secondary) }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                if let here = nav.location?.coordinate {
                    Text(Format.distance(RouteTracker.metres(here, place.coordinate))).font(.system(size: 15)).foregroundStyle(.secondary).fixedSize()
                }
            }
            .foregroundStyle(.primary).padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 62).contentShape(.rect)
        }
        .buttonStyle(Press()).accessibilityIdentifier("place")
    }
}
