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
    @State private var google: String?
    @Environment(\.verticalSizeClass) private var height

    private enum Results: Equatable { case none, looking, found([Place]), failed(String) }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(title, text: $text).focused($typing).submitLabel(.search).autocorrectionDisabled()
                    if !text.isEmpty { Button("Clear", systemImage: "xmark.circle.fill") { text = "" }.labelStyle(.iconOnly).foregroundStyle(.secondary).frame(width: 44, height: 44).buttonStyle(Press()) }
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
                        if settings.recents.isEmpty, settings.favorites.isEmpty { note("Search for a place, a street or a kind of food") }
                        KeptPlaces { pick($0) }
                    case .looking: ProgressView().controlSize(.large).padding(30)
                    case .found(let places):
                        if places.isEmpty { note("No place found for \"\(lookedFor)\"") }
                        ForEach(places) { place in PlaceRow(place: place, symbol: "mappin") { pick(place) } }
                        googleRow
                    case .failed(let reason): note(reason); googleRow
                    }
                }
                .field(22)
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .padding(.horizontal, 12).padding(.top, 10)
        // With places of before to show, the keyboard waits for a tap: in landscape it would cover them.
        .onAppear { if kind == nil, settings.recents.isEmpty, settings.favorites.isEmpty { typing = true } }
        .task { if let kind { await look(near: kind) } }
        .task(id: text) { await search() }
        .fullScreenCover(item: $google) { words in GoogleFinder(words: words) { pick($0) } }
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

    /// Apple does not know every warung. Google does.
    private var googleRow: some View {
        Button { typing = false; google = lookedFor } label: {
            HStack(spacing: 14) {
                AppIcon(symbol: "map.fill", color: .blue, size: 40, bundle: "com.google.Maps")
                VStack(alignment: .leading, spacing: 1) {
                    Text("Search Google Maps").font(.system(size: 18, weight: .semibold))
                    Text("For \"\(lookedFor)\", then drive there with Shotgun").font(.system(size: 15)).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(.secondary).padding(.trailing, 18)
            }
            .foregroundStyle(.primary).padding(.leading, 14).frame(maxWidth: .infinity, minHeight: 62).contentShape(.rect)
        }
        .buttonStyle(Press()).accessibilityLabel("Search Google Maps")
    }

    private func pick(_ place: Place) { chosen(place); dismiss() }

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
}

/// A place to tap, with a star to keep it.
struct PlaceRow: View {
    let place: Place
    let symbol: String
    var small = false
    let choose: () -> Void
    @Environment(Settings.self) private var settings
    @Environment(NavModel.self) private var nav
    var body: some View {
        let kept = settings.isFavorite(place)
        HStack(spacing: 0) {
            Button(action: choose) {
                HStack(spacing: small ? 10 : 14) {
                    Image(systemName: kept ? "star.fill" : symbol).font(.system(size: small ? 13 : 17, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: small ? 30 : 40, height: small ? 30 : 40).background((kept ? Color.yellow : .gray).gradient, in: .circle)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(place.name).font(.system(size: small ? 16 : 18, weight: .semibold))
                        if !place.detail.isEmpty { Text(place.detail).font(.system(size: small ? 13 : 15)).foregroundStyle(.secondary) }
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                    if let here = nav.location?.coordinate {
                        Text(Format.distance(RouteTracker.metres(here, place.coordinate))).font(.system(size: small ? 13 : 15)).foregroundStyle(.secondary).fixedSize()
                    }
                }
                .foregroundStyle(.primary).padding(.leading, small ? 4 : 14).frame(maxWidth: .infinity, minHeight: small ? 48 : 62).contentShape(.rect)
            }
            .buttonStyle(Press()).accessibilityIdentifier(small ? "kept" : "place")
            Button { settings.toggleFavorite(place) } label: {
                Image(systemName: kept ? "star.fill" : "star").font(.system(size: small ? 16 : 19, weight: .medium)).foregroundStyle(kept ? .yellow : .secondary).frame(width: small ? 44 : 56, height: small ? 48 : 62).contentShape(.rect)
            }
            .buttonStyle(Press()).accessibilityLabel(kept ? "Remove \(place.name) from favourites" : "Add \(place.name) to favourites")
        }
    }
}

/// Favourites first, then the last searches.
struct KeptPlaces: View {
    var small = false
    let choose: (Place) -> Void
    @Environment(Settings.self) private var settings
    var body: some View {
        let recents = settings.recents.filter { !settings.isFavorite($0) }
        VStack(alignment: .leading, spacing: 0) {
            if !settings.favorites.isEmpty { title("Favourites"); ForEach(settings.favorites) { place in PlaceRow(place: place, symbol: "star.fill", small: small) { choose(place) } } }
            if !recents.isEmpty { title("Recents"); ForEach(recents) { place in PlaceRow(place: place, symbol: "clock.fill", small: small) { choose(place) } } }
        }
    }
    private func title(_ text: String) -> some View {
        Text(text).font(.system(size: small ? 14 : 16, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, small ? 4 : 16).padding(.top, small ? 6 : 12).padding(.bottom, 2)
    }
}

extension String: @retroactive Identifiable { public var id: String { self } }
