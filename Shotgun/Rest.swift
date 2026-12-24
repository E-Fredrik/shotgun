import SwiftUI
import UIKit

/// Keeps still pictures from burning into the screen. Every minute everything but the map moves by a few points, so no edge stays on
/// the same pixels. What nobody touched for a while gets darker, any touch brings it back at once.
@Observable final class Rest {
    enum Depth: Int { case none, dock, all }
    private(set) var nudge = CGSize.zero
    private(set) var depth = Depth.none
    @ObservationIgnored private var touched = Date.now
    @ObservationIgnored private var step = 0

    /// A round over nine places. Three points are wider than the lines of the letters.
    nonisolated static let places: [CGSize] = [(0, 0), (3, 0), (3, 3), (0, 3), (-3, 3), (-3, 0), (-3, -3), (0, -3), (3, -3)].map { CGSize(width: $0.0, height: $0.1) }
    /// Three minutes without a touch: the strip with the apps. Ten minutes in a parked car without a trip: everything.
    nonisolated static func depth(untouched: TimeInterval, busy: Bool) -> Depth { untouched > 600 && !busy ? .all : untouched > 180 ? .dock : .none }

    func touch() { touched = .now; if depth != .none { depth = .none } }
    /// busy: the car moves or a trip runs.
    func watch(_ busy: () -> Bool) async {
        let quick = ProcessInfo.processInfo.arguments.contains("-quickrest") ? 60.0 : 1
        var moved = Date.now
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(quick > 1 ? 1 : 5))
            let now = Self.depth(untouched: Date.now.timeIntervalSince(touched) * quick, busy: busy())
            if now != depth { depth = now }
            if Date.now.timeIntervalSince(moved) * quick >= 60 { moved = .now; step += 1; nudge = Self.places[step % Self.places.count] }
        }
    }
}

/// Hears every touch of the window without taking it from anybody.
struct TouchWatch: UIViewRepresentable {
    let touched: () -> Void
    final class Ear: UIGestureRecognizer {
        var heard: () -> Void = {}
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) { heard(); state = .failed }
    }
    final class Spot: UIView {
        let ear = Ear()
        override func didMoveToWindow() { super.didMoveToWindow(); ear.view?.removeGestureRecognizer(ear); window?.addGestureRecognizer(ear) }
    }
    func makeUIView(context: Context) -> Spot { let spot = Spot(); spot.isUserInteractionEnabled = false; spot.ear.cancelsTouchesInView = false; return spot }
    func updateUIView(_ spot: Spot, context: Context) { spot.ear.heard = touched }
}

/// Dark comes slowly and leaves at once.
struct Shade: View {
    let dark: Double
    var body: some View { Color.black.opacity(dark).allowsHitTesting(false).animation(.easeInOut(duration: dark == 0 ? 0.2 : 2), value: dark) }
}

struct Resting: ViewModifier {
    let rest: Rest
    @Environment(NavModel.self) private var nav
    @Environment(\.scenePhase) private var scene
    func body(content: Content) -> some View {
        content
            .overlay { Shade(dark: rest.depth == .all ? 0.6 : 0).ignoresSafeArea() }
            .background { TouchWatch { rest.touch() } }
            .task(id: scene) { if scene == .active { rest.touch(); await rest.watch { nav.isDriving || (nav.speed ?? 0) > 3 } } }
    }
}
