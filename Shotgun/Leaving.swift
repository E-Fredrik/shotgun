import SwiftUI
import UIKit

/// Going back to the dashboard: a picture of the big page shrinks into its card while the finished dashboard is already
/// under it. Only the picture moves. The map itself is never animated, building it again takes too long for that.
/// Core Animation runs it, so it stays smooth while the main thread is busy.
@MainActor final class Leaving {
    /// Where the cards stand on the dashboard, in the window.
    var map = CGRect.zero, player = CGRect.zero
    /// What the cards cover on the big map. Its middle, where the car is, belongs in the middle of the small one.
    var covered = EdgeInsets()
    fileprivate weak var stage: UIView?
    private var picture: UIView?

    /// Before the page changes: covers it with its own picture.
    func hold() {
        drop()
        guard let stage, let window = stage.window, let photo = window.snapshotView(afterScreenUpdates: false) else { return }
        let box = UIView(frame: stage.convert(window.bounds, from: nil))
        box.clipsToBounds = true
        box.layer.cornerCurve = .continuous
        photo.frame = box.bounds
        box.addSubview(photo)
        stage.addSubview(box)
        picture = box
    }

    /// After it: shrinks into the card, or only fades when there is none or motion is not wanted.
    func go(into card: CGRect?, covered: EdgeInsets = .init()) {
        guard let stage, let box = picture, let photo = box.subviews.first else { return }
        let whole = box.bounds.size
        if let card, card.width > 1, card.height > 1 {
            let scale = max(card.width / whole.width, card.height / whole.height)
            // As far as the picture still fills the card.
            let spare = CGSize(width: (whole.width * scale - card.width) / 2, height: (whole.height * scale - card.height) / 2)
            let x = min(spare.width, max(-spare.width, (covered.leading - covered.trailing) / 2 * scale)), y = min(spare.height, max(-spare.height, (covered.top - covered.bottom) / 2 * scale))
            UIView.animate(springDuration: 0.5, bounce: 0) {
                box.frame = stage.convert(card, from: nil)
                box.layer.cornerRadius = 22
                photo.transform = .init(scaleX: scale, y: scale)
                photo.center = CGPoint(x: card.width / 2 - x, y: card.height / 2 - y)
            }
            UIView.animate(withDuration: 0.26, delay: 0.14, options: .curveEaseInOut) { box.alpha = 0 } completion: { [weak self] _ in self?.end(box) }
        } else {
            UIView.animate(withDuration: 0.25, delay: 0, options: .curveEaseOut) { box.alpha = 0 } completion: { [weak self] _ in self?.end(box) }
        }
    }
    func drop() { if let picture { end(picture) } }
    private func end(_ box: UIView) {
        box.removeFromSuperview()
        if picture === box { picture = nil }
    }
}

/// Holds the picture, over the cards and under the dock.
struct LeavingStage: UIViewRepresentable {
    let leaving: Leaving
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        leaving.stage = view
        return view
    }
    func updateUIView(_ view: UIView, context: Context) {}
}
