import SwiftUI

/// Where the dashboard and the app pages stand. Only small helpers read the position, so a swipe moves finished pictures.
/// When the whole screen read it, the map and all its lines were built again for every frame.
@Observable final class Pager {
    /// 0 is the dashboard, 1 the first app page. -1 is the first app page too: from the dashboard both directions lead there.
    private(set) var at: CGFloat = 0
    @ObservationIgnored var last = 1
    @ObservationIgnored var calm = false
    /// Called when a page has come to rest. Everything expensive waits for this.
    @ObservationIgnored var settled: (Int) -> Void = { _ in }
    @ObservationIgnored private var start: CGFloat?
    @ObservationIgnored private var goal = 0
    var isHeld: Bool { start != nil }
    @ObservationIgnored private(set) var isMoving = false

    func drag(_ dx: CGFloat, width: CGFloat) {
        let from = start ?? CGFloat(goal)
        start = from
        isMoving = true
        guard !calm else { return }
        var move = Transaction()
        move.tracksVelocity = true
        withTransaction(move) { at = Self.place(from: from, moved: -dx / width, last: last) }
    }

    /// dx: how far the finger went. flick: where it would have ended.
    func release(_ dx: CGFloat, flick: CGFloat, width: CGFloat) {
        guard let from = start else { return }
        start = nil
        go(to: Self.target(from: Int(from), moved: dx, flick: flick, width: width, last: last))
    }

    func go(to page: Int) {
        goal = page
        isMoving = true
        let done = { [weak self] in
            guard let self, goal == page, start == nil else { return }
            // Both ends show the same page, so this jump is not seen.
            isMoving = false
            if page < 0 { goal = 1; at = 1 }
            settled(abs(page))
        }
        if calm { at = CGFloat(page); done(); return }
        withAnimation(.spring(duration: 0.36, bounce: 0)) { at = CGFloat(page) } completion: { done() }
    }

    /// Without a movement, for the buttons of the other pages.
    func jump(to page: Int) { start = nil; isMoving = false; goal = page; at = CGFloat(page) }

    /// Follows the finger one to one and gets harder to pull past the last page.
    nonisolated static func place(from: CGFloat, moved: CGFloat, last: Int) -> CGFloat {
        let low: CGFloat = from <= 0 ? -1 : 0, high = CGFloat(last), to = from + moved
        if to > high { return high + (to - high) * 0.25 }
        if to < low { return low + (to - low) * 0.25 }
        return to
    }
    nonisolated static func target(from: Int, moved: CGFloat, flick: CGFloat, width: CGFloat, last: Int) -> Int {
        // A flick back at the end means: stay.
        guard abs(moved) > 12, moved * flick > 0, max(abs(moved), abs(flick)) > width * 0.18 else { return from }
        return min(last, max(from <= 0 ? -1 : 0, from + (moved < 0 ? 1 : -1)))
    }
}

/// Puts a view on its place in the row of pages, or on a fixed one.
struct Paged: ViewModifier {
    let pager: Pager
    let index: Int
    let width: CGFloat
    var fixed: CGFloat?
    /// Pages beside the screen are not there for VoiceOver.
    var onlyInPlace = false
    func body(content: Content) -> some View {
        content.offset(x: fixed ?? (CGFloat(index) - pager.at) * width).accessibilityHidden(onlyInPlace && Int(pager.at.rounded()) != index)
    }
}

/// Swiping to the next page. Its state lives here, so that touching the screen builds nothing else again.
struct Swipes: ViewModifier {
    let pager: Pager
    let width: CGFloat
    var on = true
    @GestureState private var touching = false
    func body(content: Content) -> some View {
        content
            .highPriorityGesture(DragGesture(minimumDistance: 12, coordinateSpace: .global)
                .updating($touching) { _, touching, _ in touching = true }
                .onChanged { move in
                    let d = move.translation
                    if pager.isHeld || abs(d.width) > abs(d.height) { pager.drag(d.width, width: width) }
                }
                .onEnded { pager.release($0.translation.width, flick: $0.predictedEndTranslation.width, width: width) }, including: on ? .all : .subviews)
            // A call or an alert can end the touch without telling the gesture.
            .onChange(of: touching) { if !touching { pager.release(0, flick: 0, width: width) } }
    }
}

/// The first app page on the left side of the dashboard. Only there while a finger pulls it in.
struct LeftPage: View {
    let pager: Pager
    var body: some View { if pager.at < 0 { AppsPage(page: 0) } }
}

struct PageDots: View {
    let count: Int
    let pager: Pager
    var body: some View {
        let now = Int(abs(pager.at).rounded())
        HStack(spacing: 7) { ForEach(0..<count, id: \.self) { Circle().fill(Color.primary.opacity($0 == now ? 0.85 : 0.28)).frame(width: 6, height: 6) } }
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}
