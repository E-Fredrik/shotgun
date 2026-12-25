import MapKit
import SwiftUI

/// Draws all traffic as one shape per colour, straight on the MKMapView inside SwiftUI's Map.
/// SwiftUI only knows single lines and builds all of them again on every change: 450 of them stopped an iPhone 13 for half a second,
/// again and again while driving. When no MKMapView is found, `works` stays false and AppleMap draws the lines itself.
struct TrafficLines: UIViewRepresentable {
    let roads: [Traffic.Road]
    let jams: [Traffic.Jam]
    @Binding var works: Bool

    func makeCoordinator() -> Painter { Painter() }
    func makeUIView(context: Context) -> Finder {
        let view = Finder()
        view.isUserInteractionEnabled = false
        view.found = { map in
            context.coordinator.map = map
            Task { works = map != nil }
            context.coordinator.paint()
        }
        return view
    }
    func updateUIView(_ view: Finder, context: Context) {
        context.coordinator.want(roads, jams)
        view.look()
    }
    static func dismantleUIView(_ view: Finder, coordinator: Painter) { coordinator.stop() }

    /// Sits next to the map and finds it once both are in the window.
    final class Finder: UIView {
        var found: (MKMapView?) -> Void = { _ in }
        private weak var map: MKMapView?
        override func didMoveToWindow() { super.didMoveToWindow(); look() }
        func look() {
            guard window != nil, map?.window == nil else { return }
            var up = superview
            for _ in 0..<12 {
                guard let here = up else { break }
                if let map = Self.search(here) { self.map = map; return found(map) }
                up = here.superview
            }
            found(nil)
        }
        private static func search(_ view: UIView) -> MKMapView? {
            if let map = view as? MKMapView { return map }
            for child in view.subviews { if let map = search(child) { return map } }
            return nil
        }
    }

    final class Flow: MKMultiPolyline { var color = UIColor.clear }
    final class Closed: MKMultiPolyline {}

    /// Stands between the map and SwiftUI's own delegate: answers for our shapes, passes everything else on.
    final class Painter: NSObject, MKMapViewDelegate {
        weak var map: MKMapView?
        /// The map follows the car in every frame. SwiftUI would build everything again each time it heard of that.
        var quiet = false { didSet { if oldValue, !quiet, let map { original?.mapView?(map, regionDidChangeAnimated: false) } } }
        private weak var original: (any MKMapViewDelegate)?
        private var shown: [any MKOverlay] = []
        private var roads: [Traffic.Road] = [], jams: [Traffic.Jam] = [], painted = false

        func want(_ roads: [Traffic.Road], _ jams: [Traffic.Jam]) {
            let same = painted && self.jams == jams && self.roads.count == roads.count && zip(self.roads, roads).allSatisfy { $0.line === $1.line }
            // SwiftUI may put its own delegate back.
            if same { if map?.delegate !== self { listen() }; return }
            (self.roads, self.jams) = (roads, jams)
            paint()
        }
        private func listen() {
            guard let map, map.delegate !== self else { return }
            original = map.delegate
            map.delegate = self
        }
        func paint() {
            guard let map else { return }
            listen()
            var new: [any MKOverlay] = Traffic.Flow.allCases.compactMap { flow in
                let lines = roads.filter { $0.flow == flow }.map(\.line)
                guard !lines.isEmpty else { return nil }
                let shape = Flow(lines); shape.color = UIColor(flow.color); return shape
            }
            for (level, color) in [(Traffic.Level.slow, UIColor(Traffic.color(.slow))), (.heavy, UIColor(Traffic.color(.heavy))), (.stopped, UIColor(Traffic.color(.stopped)))] {
                let lines = jams.filter { $0.level == level }.map { MKPolyline(coordinates: $0.road, count: $0.road.count) }
                if !lines.isEmpty { let shape = Flow(lines); shape.color = color; new.append(shape) }
            }
            let closed = jams.filter { $0.level == .closed }.map { MKPolyline(coordinates: $0.road, count: $0.road.count) }
            if !closed.isEmpty { new.append(Closed(closed)) }
            let old = shown
            // The route lies one level higher and has its own colours.
            map.addOverlays(new, level: .aboveRoads)
            shown = new; painted = true
            // The new picture is drawn first, so the colours never blink.
            Task { [weak map] in try? await Task.sleep(for: .milliseconds(400)); map?.removeOverlays(old) }
        }
        func stop() {
            map?.removeOverlays(shown); shown = []
            if map?.delegate === self { map?.delegate = original }
        }

        func mapView(_ map: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
            switch overlay {
            case let flow as Flow:
                let r = MKMultiPolylineRenderer(multiPolyline: flow)
                r.strokeColor = flow.color; r.lineWidth = 4; r.lineCap = .round; r.lineJoin = .round
                return r
            case let closed as Closed:
                let r = MKMultiPolylineRenderer(multiPolyline: closed)
                r.strokeColor = UIColor(Traffic.color(.closed)); r.lineWidth = 5; r.lineCap = .round; r.lineDashPattern = [2, 9]
                return r
            default: return original?.mapView?(map, rendererFor: overlay) ?? MKOverlayRenderer(overlay: overlay)
            }
        }
        func mapView(_ map: MKMapView, regionWillChangeAnimated animated: Bool) { if !quiet { original?.mapView?(map, regionWillChangeAnimated: animated) } }
        func mapViewDidChangeVisibleRegion(_ map: MKMapView) { if !quiet { original?.mapViewDidChangeVisibleRegion?(map) } }
        func mapView(_ map: MKMapView, regionDidChangeAnimated animated: Bool) { if !quiet { original?.mapView?(map, regionDidChangeAnimated: animated) } }
        override func responds(to selector: Selector!) -> Bool { super.responds(to: selector) || (original as? NSObject)?.responds(to: selector) == true }
        override func forwardingTarget(for selector: Selector!) -> Any? { original }
    }
}
