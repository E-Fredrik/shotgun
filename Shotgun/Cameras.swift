import SwiftUI

/// The government's own live camera pages. Only opened, never taken apart: the city's server gives its pictures to its own page only.
struct CamerasPage: View {
    private enum Site: String, CaseIterable, Identifiable {
        case surabaya = "Surabaya", tolls = "Toll roads"
        var id: Self { self }
        var url: URL { URL(string: self == .surabaya ? "https://dishub.surabaya.go.id/sits_cctv" : "https://bpjt.pu.go.id/cctv/")! }
        var owner: String { self == .surabaya ? "Dishub Surabaya, 111 cameras" : "BPJT, toll roads in all of Indonesia. Not every camera works." }
    }
    @Environment(NavModel.self) private var nav
    @State private var site = Site.surabaya
    @State private var state = Loading.busy
    @State private var tries = 0
    private enum Loading { case busy, ready, failed }
    /// No moving pictures for a moving driver, like in CarPlay.
    private var moving: Bool { (nav.speed ?? 0) > 8 }
    var body: some View {
        SheetPage(title: "Road cameras") {
            VStack(spacing: 8) {
                HStack(spacing: 12) {
                    Picker("Cameras", selection: $site) { ForEach(Site.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).frame(maxWidth: 300)
                    Text(site.owner).font(.system(size: 14)).foregroundStyle(.secondary).lineLimit(2)
                    Spacer(minLength: 0)
                }
                if moving {
                    ContentUnavailableView("Cameras are hidden while you drive", systemImage: "video.slash.fill", description: Text("They come back when the car stands still."))
                } else {
                    ZStack {
                        WebPage(start: site.url, hosts: [site.url.host()!], loaded: { state = .ready }, failed: { state = .failed }).id("\(site)\(tries)").clipShape(.rect(cornerRadius: 16)).opacity(state == .ready ? 1 : 0)
                        switch state {
                        case .busy: VStack(spacing: 10) { ProgressView(); Text("Opening the cameras").foregroundStyle(.secondary) }
                        case .failed: VStack(spacing: 12) { Text("The camera page did not open.").foregroundStyle(.secondary); SoftButton("Try again") { state = .busy; tries += 1 }.frame(width: 160) }
                        case .ready: EmptyView()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .onAppear { state = .busy }.onChange(of: site) { state = .busy }
                }
            }
        }
    }
}
