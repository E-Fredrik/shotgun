import MapKit
import SwiftUI
import UIKit.UIGestureRecognizerSubclass

/// Draws the car over Apple's map and moves the map with it, in every frame. SwiftUI's Map can only jump or glide in a straight line
/// from one position to the next, and builds its whole content again for each. So this moves the MKMapView inside it.
struct CarPilot: UIViewRepresentable {
    @Binding var following: Bool
    /// How much closer or farther than normal the driver wants the map.
    @Binding var scale: Double
    /// The map stays in the middle of the rest.
    let covered: EdgeInsets
    /// Told now and then what the map shows, for the traffic.
    let look: (MKCoordinateRegion) -> Void
    @Environment(NavModel.self) private var nav

    func makeUIView(context: Context) -> CarView { CarView(nav: nav) }
    func updateUIView(_ view: CarView, context: Context) {
        view.letGo = { following = false }
        view.pinched = { scale = min(nav.isDriving ? 12 : 4000, max(0.1, scale * $0)) }
        let idle = switch nav.phase { case .idle, .arrived: true; default: false }
        view.look = look
        view.show(driving: nav.isDriving, idle: idle, following: following, speed: max(0, nav.location?.speed ?? 0), scale: scale, road: nav.guidance?.road ?? "", covered: covered)
    }
    static func dismantleUIView(_ view: CarView, coordinator: ()) { view.stop() }
}

final class CarView: UIView {
    var letGo: () -> Void = {}, pinched: (Double) -> Void = { _ in }, look: (MKCoordinateRegion) -> Void = { _ in }
    private let nav: NavModel, glide: Glide, road = RoadLine(edge: 12, width: 8.5, closed: 6), finder = TrafficLines.Finder(), car = UIView(), sign = Sign()
    private weak var map: MKMapView?
    /// How far away the camera is without a trip. iOS alone would show three kilometres.
    static let idle = 2400.0
    private var driving = false, idle = false, following = false, speed = 0.0, scale = 1.0
    private var link: CADisplayLink?, lastTick = 0.0, lookedAt = 0.0
    /// What the map shows now, apart from the car: it moves to the wanted view a little in every frame.
    private var view: (off: (Double, Double), distance: Double, heading: Double, pitch: Double)?
    private let fingers = Fingers()
    private var pinching = false

    init(nav: NavModel) {
        self.nav = nav; glide = nav.glide
        super.init(frame: .zero)
        isUserInteractionEnabled = false; clipsToBounds = true
        car.bounds = CGRect(x: 0, y: 0, width: 40, height: 40); car.backgroundColor = .systemBlue
        car.layer.cornerRadius = 20; car.layer.borderColor = UIColor.white.cgColor; car.layer.borderWidth = 3.5
        car.layer.shadowOpacity = 0.35; car.layer.shadowRadius = 4; car.layer.shadowOffset = .init(width: 0, height: 1)
        let arrow = UIImageView(image: UIImage(systemName: "location.north.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .bold)))
        arrow.tintColor = .white; arrow.contentMode = .center; arrow.frame = car.bounds
        car.addSubview(arrow)
        car.isAccessibilityElement = true; car.accessibilityLabel = "Your car"; car.accessibilityIdentifier = "car"
        layer.addSublayer(road)
        for v in [finder, sign, car] { addSubview(v); v.isHidden = v !== finder }
        fingers.changed = { [weak self] in self?.touched($0, moved: $1) }
        finder.found = { [weak self] map in
            guard let self else { return }
            self.map = map
            map?.addGestureRecognizer(fingers)
            run()
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func didMoveToWindow() { super.didMoveToWindow(); if window == nil { rest() } else { run() } }

    func show(driving: Bool, idle: Bool, following: Bool, speed: Double, scale: Double, road: String, covered: EdgeInsets) {
        if covered != self.covered { self.covered = covered; settled = false }
        if driving != self.driving || idle != self.idle || following != self.following { view = nil; settled = false }
        (self.driving, self.idle, self.following, self.speed, self.scale) = (driving, idle, following, speed, scale)
        sign.text = road
        finder.look()
        if !driving { car.isHidden = true; sign.isHidden = true; self.road.draw([]) }
        if !active { rest() }
        run()
    }
    func stop() { rest() }
    private var active: Bool { driving || (idle && following && nav.location != nil && !(settled && glide.resting)) }
    private var settled = false, covered = EdgeInsets()
    private func rest() { link?.invalidate(); link = nil; view = nil; (map?.delegate as? TrafficLines.Painter)?.quiet = false }

    private func run() {
        guard link == nil, active, window != nil, map != nil else { return }
        let made = CADisplayLink(target: self, selector: #selector(tick))
        made.preferredFrameRateRange = .init(minimum: 30, maximum: 60, preferred: 60)
        made.add(to: .main, forMode: .common)
        lastTick = CACurrentMediaTime(); link = made
    }

    /// Setting the camera would end every drag and pinch, so the map waits under a finger. One finger then moves it away from the car,
    /// two only zoom.
    private func touched(_ count: Int, moved: CGFloat) {
        guard following, let map else { pinching = false; return }
        if count > 1 { pinching = true } else if count == 1, !pinching, moved > 10 { letGo() }
        guard count == 0 else { return }
        view = nil; settled = false
        if pinching { pinching = false; pinched(map.camera.centerCoordinateDistance / range) }
        run()
    }
    /// How far away the camera should be: further when fast.
    private var range: Double { (driving ? min(1100, 340 + speed * 20) : Self.idle) * scale }

    @objc private func tick(_ link: CADisplayLink) {
        guard let map, map.window != nil else { return rest() }
        let now = CACurrentMediaTime(), dt = min(0.1, now - lastTick)
        lastTick = now
        // Another page is shown, the map waits far off the screen.
        guard let window, window.bounds.intersects(convert(bounds, to: nil)) else { return }
        glide.frame(now)
        guard let spot = glide.spot else { return }
        (map.delegate as? TrafficLines.Painter)?.quiet = following
        if following, fingers.count == 0 {
            steer(map, spot, dt)
            if now - lookedAt > 2 { lookedAt = now; look(map.region) }
        }
        guard driving else { if !active { rest() }; return }
        let p = map.convert(spot, toPointTo: self)
        road.draw((nav.near + nav.ahead).flatMap { piece in seen(piece.points, map).map { (piece.level, $0.map { map.convert($0, toPointTo: self) }) } })
        car.isHidden = false; car.center = p
        // In a turn the arrow is a little ahead of the map, and the driver may have turned the map.
        car.transform = .init(rotationAngle: (glide.course - map.camera.heading) * .pi / 180)
        sign.isHidden = sign.text.isEmpty; sign.center = CGPoint(x: p.x, y: p.y + 45)
    }

    /// The parts of a line that lie in front of the camera, without points too close to matter. Towards the horizon and behind the
    /// camera there is no place on the screen.
    private func seen(_ points: [CLLocationCoordinate2D], _ map: MKMapView) -> [[CLLocationCoordinate2D]] {
        let c = map.camera, r = Double.pi / 180, p = c.pitch * r, h = c.centerCoordinateDistance * cos(p), kx = 111_195 * cos(c.centerCoordinate.latitude * r)
        let low = p > 0.05 ? (0.15 - cos(p)) * h / sin(p) : -4 * h, high = 4.5 * h, back = c.centerCoordinateDistance * sin(p)
        func front(_ q: CLLocationCoordinate2D) -> Double {
            (q.longitude - c.centerCoordinate.longitude) * kx * sin(c.heading * r) + (q.latitude - c.centerCoordinate.latitude) * 111_195 * cos(c.heading * r) + back
        }
        var out: [[CLLocationCoordinate2D]] = [], line: [CLLocationCoordinate2D] = [], last: (at: CLLocationCoordinate2D, front: Double)?
        for (n, q) in points.enumerated() {
            let f = front(q)
            if let from = last {
                if n < points.count - 1, !line.isEmpty, RouteTracker.metres(from.at, q) < h * 0.004 { continue }
                let a = min(max(from.front, low), high), b = min(max(f, low), high), way = f - from.front
                func cut(_ x: Double) -> CLLocationCoordinate2D {
                    let t = abs(way) < 1e-9 ? 0 : (x - from.front) / way
                    return .init(latitude: from.at.latitude + t * (q.latitude - from.at.latitude), longitude: from.at.longitude + t * (q.longitude - from.at.longitude))
                }
                let inside = max(from.front, f) > low && min(from.front, f) < high
                if inside { if line.isEmpty { line = [a == from.front ? from.at : cut(a)] }; line.append(b == f ? q : cut(b)) }
                if !inside || b != f { if line.count > 1 { out.append(line) }; line = [] }
            }
            last = (q, f)
        }
        if line.count > 1 { out.append(line) }
        return out
    }

    /// Looks ahead of the car, further when fast.
    private func steer(_ map: MKMapView, _ spot: CLLocationCoordinate2D, _ dt: Double) {
        let range = range, heading = driving ? glide.course : 0, pitch = driving ? 50.0 : 0, lead = driving ? 0.09 : 0, near = 1 - exp(-dt / 0.3)
        func centre(_ v: Double, _ heading: Double) -> CLLocationCoordinate2D { RouteTracker.step(spot, v * lead, heading) }
        if view == nil {
            let c = map.camera, m = centre(c.centerCoordinateDistance, c.heading)
            view = ((c.centerCoordinate.latitude - m.latitude, c.centerCoordinate.longitude - m.longitude), c.centerCoordinateDistance, c.heading, Double(c.pitch))
        }
        guard var v = view else { return }
        v.off = (v.off.0 * (1 - near), v.off.1 * (1 - near))
        v.distance *= pow(range / v.distance, near); v.pitch += (pitch - v.pitch) * near
        let turn = RouteTracker.turn(from: v.heading, to: heading)
        v.heading = (v.heading + turn * near + 360).truncatingRemainder(dividingBy: 360)
        view = v
        settled = !driving && abs(v.distance / range - 1) < 0.002 && abs(turn) < 0.1 && abs(v.pitch) < 0.1 && hypot(v.off.0, v.off.1) < 1e-6
        let m = centre(v.distance, v.heading)
        map.camera = MKMapCamera(lookingAtCenter: .init(latitude: m.latitude + v.off.0, longitude: m.longitude + v.off.1), fromDistance: v.distance, pitch: v.pitch, heading: v.heading)
    }
}

/// Tells how many fingers touch the map. It never recognises anything, so it takes nothing from the map's own gestures.
private final class Fingers: UIGestureRecognizer {
    var changed: (_ count: Int, _ moved: CGFloat) -> Void = { _, _ in }
    private(set) var count = 0
    private var start = CGPoint.zero
    init() { super.init(target: nil, action: nil); cancelsTouchesInView = false; delaysTouchesEnded = false }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if count == 0 { start = touches.first!.location(in: nil) }
        count += touches.count; changed(count, 0)
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) { let p = touches.first!.location(in: nil); changed(count, hypot(p.x - start.x, p.y - start.y)) }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { lift(touches) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { lift(touches) }
    private func lift(_ touches: Set<UITouch>) { count = max(0, count - touches.count); changed(count, 0); if count == 0 { state = .failed } }
    override func reset() { super.reset(); if count > 0 { count = 0; changed(0, 0) } }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
}

/// The road still to come, new in every frame, so it starts at the car and nothing sticks out behind it.
final class RoadLine: CALayer {
    private let edge = CAShapeLayer(), parts: [CAShapeLayer]
    private let widths: (edge: CGFloat, line: CGFloat, closed: CGFloat)
    /// Lets the map shine through its middle, for a map with its own traffic.
    var hollow = false
    /// joined: another picture goes on with the line, a round dark end would show on it.
    init(edge e: CGFloat, width: CGFloat, closed: CGFloat, joined: Bool = false) {
        widths = (e, width, closed); parts = (0..<5).map { _ in CAShapeLayer() }
        super.init()
        for layer in [edge] + parts { layer.fillColor = nil; layer.lineJoin = .round; addSublayer(layer) }
        edge.strokeColor = UIColor(AppleMap.edge).cgColor; edge.lineCap = joined ? .butt : .round
        for (n, layer) in parts.enumerated() { layer.strokeColor = (n == 0 ? UIColor(AppleMap.blue) : UIColor(Traffic.routeColor(Traffic.Level(rawValue: n)!))).cgColor; layer.lineCap = .round }
        parts[4].lineDashPattern = [2, 11]
    }
    override init(layer: Any) { widths = (0, 0, 0); parts = []; super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }
    func draw(_ pieces: [(level: Traffic.Level?, points: [CGPoint])]) {
        let whole = CGMutablePath(), paths = parts.map { _ in CGMutablePath() }
        for piece in pieces { whole.addLines(between: piece.points); paths[piece.level?.rawValue ?? 0].addLines(between: piece.points) }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        edge.path = whole; edge.lineWidth = widths.edge
        for (layer, path) in zip(parts, paths) { layer.path = path; layer.lineWidth = layer === parts[4] ? widths.closed : widths.line + (hollow ? 2 : 0) }
        mask = hollow && !whole.isEmpty ? Self.ring(whole, widths.edge) : nil
        CATransaction.commit()
    }
    private static func ring(_ path: CGPath, _ width: CGFloat) -> CALayer {
        let m = CAShapeLayer()
        func stroke(_ w: CGFloat) -> CGPath { path.copy(strokingWithWidth: w, lineCap: .round, lineJoin: .round, miterLimit: 1) }
        m.path = stroke(width + 1).subtracting(stroke(6))
        return m
    }
}

/// The name of the road, under the car.
private final class Sign: UIView {
    private let label = UILabel()
    var text = "" { didSet { if text != oldValue { label.text = text; let s = label.intrinsicContentSize; bounds = CGRect(x: 0, y: 0, width: min(280, s.width + 24), height: s.height + 10); label.frame = bounds.insetBy(dx: 12, dy: 5) } } }
    init() {
        super.init(frame: .zero)
        backgroundColor = .systemBlue; layer.cornerRadius = 8; layer.borderWidth = 1.5; layer.borderColor = UIColor.white.withAlphaComponent(0.85).cgColor
        label.font = .systemFont(ofSize: 16, weight: .semibold); label.textColor = .white
        addSubview(label)
    }
    required init?(coder: NSCoder) { fatalError() }
}
