import SwiftUI

/// The turn that comes now, large enough to see without looking for it. For the pages without a map: there the card itself grows.
struct BigTurn: View {
    /// As wide as the cover on the Music page, so the song and its keys stay free.
    let wide: Bool
    @Environment(NavModel.self) private var nav
    /// Tapped away, at a red light for example. The next turn shows again.
    @Binding var hidden: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { now in
            ZStack {
                if !hidden, nav.isTurnNear(at: now.date), let g = nav.guidance {
                    Button { hidden = true } label: { sign(g) }
                        .buttonStyle(Press()).transition(.scale(0.9).combined(with: .opacity))
                        .accessibilityElement(children: .combine).accessibilityIdentifier("bigTurn").accessibilityHint("Hides this turn")
                }
            }
            .animation(.spring(duration: 0.3), value: nav.isTurnNear(at: now.date)).animation(.spring(duration: 0.3), value: hidden)
        }
        .onChange(of: nav.guidance) { old, new in
            guard hidden, let old, let new else { hidden = false; return }
            // Two turns can have the same words. The way to the next one is longer again.
            if new.instruction != old.instruction || new.distance > old.distance + 30 { hidden = false }
        }
    }

    private func sign(_ g: Guidance) -> some View {
        VStack(spacing: 6) {
            Image(systemName: g.symbol).font(.system(size: 120, weight: .bold)).frame(maxHeight: 150)
            Text(Format.distance(g.distance)).font(.system(size: 46, weight: .heavy)).monospacedDigit().contentTransition(.numericText())
            Text(g.instruction).font(.system(size: 22, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.7).multilineTextAlignment(.center)
            if let then = g.then { HStack(spacing: 8) { Text("then"); Image(systemName: then.symbol) }.font(.system(size: 20, weight: .bold)).opacity(0.85) }
        }
        .foregroundStyle(.white).padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.04, green: 0.36, blue: 0.85), in: .rect(cornerRadius: 26))
        .frame(maxWidth: wide ? 285 : .infinity, maxHeight: wide ? .infinity : 330)
    }
}
