import CoreLocation
import SwiftUI
import WebKit

/// Where the driver looks on Google's map. Shared by a page and the one that replaces it.
final class GoogleCamera {
    var spot: CLLocationCoordinate2D?
    var zoom = 16.0
}

/// Google's page under the app's own camera. The page itself is slow: it says where it stands 0.4 s after every move, cannot be
/// pinched, and a new page takes seconds. So fingers never reach it. They move finished pictures: the page (larger than the screen),
/// the route and the car, all in the same frame. Google's page catches up behind a still copy of itself.
struct GoogleBoardView: UIViewRepresentable {
    let start: GooglePlace.Middle
    let url: URL
    let camera: GoogleCamera
    let covered: EdgeInsets
    let small: Bool
    /// Google's picture is there. Before that it is black.
    let drawn: Bool
    /// This page is the one on screen.
    let active: Bool
    /// Goes up to zoom in and down to zoom out.
    let zoom: Int
    @Binding var following: Bool
    let loaded: () -> Void
    /// Google's page does not obey any more: a new one is needed.
    let lost: () -> Void
    @Environment(NavModel.self) private var nav

    func makeCoordinator() -> WebPage.Guide { WebPage.Guide(hosts: []) }
    func makeUIView(context: Context) -> GoogleBoard {
        let board = GoogleBoard(web: WebPage.make(url, mapOnly: true, guide: context.coordinator, loaded: loaded), camera: camera, page: start)
        board.zoomed = zoom
        return board
    }
    func updateUIView(_ board: GoogleBoard, context: Context) {
        context.coordinator.loaded = loaded
        board.letGo = { following = false }
        board.lost = lost
        board.scale = small ? 1 : 1.3
        board.free = CGSize(width: (covered.leading - covered.trailing) / 2, height: (covered.top - covered.bottom) / 2)
        board.drawn = drawn
        board.active = active
        board.show(car: nav.snapped ?? nav.location?.coordinate, nav: nav, driving: nav.isDriving, route: nav.isDriving ? nav.ahead : [], coloured: nav.traffic.isOn || !nav.settings.traffic)
        board.follow(following)
        if board.zoomed != zoom { let step = zoom - board.zoomed; board.zoomed = zoom; if active { board.zoom(by: Double(step)) } }
    }
}

final class GoogleBoard: UIView, UIGestureRecognizerDelegate {
    let web: WKWebView
    /// Holds the page. Its own opacity must stay full: a picture of it tells whether Google has drawn.
    private let sheet = UIView()
    /// Google keeps this much on the left for its menu, which is hidden. As much hangs out on the right, so the middle stays the middle.
    private let strip: CGFloat = 80
    var drawn = false { didSet { sheet.alpha = drawn ? 1 : 0.01 } }
    let camera: GoogleCamera
    var letGo: () -> Void = {}, lost: () -> Void = {}
    var zoomed = 0
    /// Drawn smaller and shown larger: fewer pixels to draw, and names that can be read from the driver's seat.
    var scale: CGFloat = 1 { didSet { if scale != oldValue { setNeedsLayout() } } }
    /// How far the middle of the part that no card covers lies from the middle.
    var free = CGSize.zero { didSet { if free != oldValue { setNeedsLayout() } } }
    var active = true { didSet { if active, !oldValue { setNeedsLayout() } } }

    /// What Google's page shows in its middle.
    private var page: GooglePlace.Middle
    /// A copy of the page while it moves behind it.
    private var still: (view: UIView, at: GooglePlace.Middle)?
    private var steering = false, misses = 0
    private let route = RouteView(), car = UIView(), arrow = UIImageView(image: UIImage(systemName: "location.north.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .bold)))
    private var watch: NSKeyValueObservation?

    private var place: CLLocationCoordinate2D?
    private var course = 0.0, driving = false, following = true, touching = false
    private weak var nav: NavModel?
    private var glide: Glide? { nav?.glide }
    private let near = RoadLine(edge: 16, width: 12, closed: 8, joined: true)
    private var flight: (spot: CLLocationCoordinate2D, zoom: Double, toZoom: Double, start: CFTimeInterval, time: Double)?
    private var speed = CGPoint.zero, movedAt: CFTimeInterval = 0
    private var link: CADisplayLink?, lastTick: CFTimeInterval = 0
    private let limits = 4.0...19.0

    init(web: WKWebView, camera: GoogleCamera, page: GooglePlace.Middle) {
        self.web = web; self.camera = camera; self.page = page
        super.init(frame: .zero)
        clipsToBounds = true
        web.isUserInteractionEnabled = false
        sheet.alpha = 0.01; sheet.clipsToBounds = true
        sheet.addSubview(web)
        addSubview(sheet)
        route.isOpaque = false; route.isAccessibilityElement = true; route.accessibilityLabel = "Your route"; route.accessibilityIdentifier = "googleRoute"
        addSubview(route)
        layer.addSublayer(near)
        arrow.tintColor = .white; arrow.contentMode = .center
        car.addSubview(arrow)
        car.backgroundColor = .systemBlue; car.layer.borderColor = UIColor.white.cgColor; car.layer.borderWidth = 3.5
        car.layer.shadowOpacity = 0.35; car.layer.shadowRadius = 3; car.layer.shadowOffset = .init(width: 0, height: 1)
        car.isAccessibilityElement = true; car.accessibilityLabel = "You are here"; car.accessibilityIdentifier = "googleCar"
        addSubview(car)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned)), pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched))
        for g in [pan, pinch] { g.delegate = self; addGestureRecognizer(g) }
        watch = web.observe(\.url) { [weak self] web, _ in MainActor.assumeIsolated { if let self, !self.steering, let now = GooglePlace.middle(web.url) { self.page = now; self.arrange() } } }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func didMoveToWindow() { super.didMoveToWindow(); if window == nil { link?.invalidate(); link = nil } else { setNeedsLayout() } }

    // MARK: What to show

    func show(car new: CLLocationCoordinate2D?, nav: NavModel, driving: Bool, route pieces: [RouteTracker.Stretch], coloured: Bool) {
        let glide = nav.glide
        self.nav = nav; self.driving = driving; near.hollow = !coloured
        route.isHidden = pieces.isEmpty
        if route.set(pieces, coloured: coloured) { route.at = nil }
        if window != nil, !glide.resting { glide.frame(CACurrentMediaTime()); run() }
        place = glide.spot ?? new; course = glide.course
        if camera.spot == nil { camera.spot = place ?? page.spot }
        let size: CGFloat = driving ? 40 : 20
        car.isHidden = place == nil; arrow.isHidden = !driving
        car.bounds = CGRect(x: 0, y: 0, width: size, height: size); car.layer.cornerRadius = size / 2; arrow.frame = car.bounds
        arrow.transform = .init(rotationAngle: course * .pi / 180)
        arrange()
    }
    func follow(_ on: Bool) {
        guard on != following else { return }
        following = on
        if on, active { speed = .zero; fly(to: camera.zoom) }
    }
    func zoom(by step: Double) { speed = .zero; fly(to: min(limits.upperBound, max(limits.lowerBound, ((flight?.toZoom ?? camera.zoom) + step)))) }
    private func fly(to zoom: Double) {
        guard let spot = camera.spot else { return }
        if UIAccessibility.isReduceMotionEnabled { camera.zoom = zoom; if following, let place { camera.spot = place }; return arrange() }
        flight = (spot, camera.zoom, zoom, CACurrentMediaTime(), 0.35)
        run()
    }

    // MARK: Fingers

    func gestureRecognizer(_ a: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith b: UIGestureRecognizer) -> Bool { a.view === self && b.view === self }
    @objc private func panned(_ g: UIPanGestureRecognizer) {
        guard camera.spot != nil else { return }
        switch g.state {
        case .began, .changed:
            touching = true; speed = .zero; flight = nil
            // Two fingers on the way are a pinch: the map stays with the car.
            if g.numberOfTouches > 1, following, driving { g.setTranslation(.zero, in: self); return }
            if following { following = false; letGo() }
            let move = g.translation(in: self)
            g.setTranslation(.zero, in: self)
            shift(by: move)
            if move != .zero { movedAt = CACurrentMediaTime() }
        default:
            touching = false
            // A finger that rested before it left the glass throws nothing.
            if !following, g.state == .ended, CACurrentMediaTime() - movedAt < 0.08, !UIAccessibility.isReduceMotionEnabled { speed = g.velocity(in: self); if hypot(speed.x, speed.y) > 60 { run() } else { speed = .zero } }
        }
        arrange()
    }
    @objc private func pinched(_ g: UIPinchGestureRecognizer) {
        guard let spot = camera.spot else { return }
        touching = g.state == .began || g.state == .changed
        if g.state == .changed {
            flight = nil; speed = .zero
            if !driving, following { following = false; letGo() }
            let new = min(limits.upperBound, max(limits.lowerBound, camera.zoom + log2(g.scale))), f = pow(2, new - camera.zoom)
            g.scale = 1
            if !following {
                // The place between the fingers stays there.
                let p = g.location(in: self), m = middle, off = CGPoint(x: p.x - m.x, y: p.y - m.y)
                camera.spot = Self.move(spot, by: CGPoint(x: off.x * (1 - 1 / f) / scale, y: off.y * (1 - 1 / f) / scale), zoom: camera.zoom)
            }
            camera.zoom = new
        }
        arrange()
    }
    private func shift(by d: CGPoint) { if let spot = camera.spot { camera.spot = Self.move(spot, by: CGPoint(x: -d.x / scale, y: -d.y / scale), zoom: camera.zoom) } }

    // MARK: Every frame

    private func run() {
        guard link == nil, window != nil else { return }
        let made = CADisplayLink(target: self, selector: #selector(tick))
        made.preferredFrameRateRange = .init(minimum: 60, maximum: 120, preferred: 120)
        made.add(to: .main, forMode: .common)
        lastTick = CACurrentMediaTime(); link = made
    }
    @objc private func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime(), dt = min(0.05, now - lastTick)
        lastTick = now
        if let glide { glide.frame(now); place = glide.spot ?? place; course = glide.course; arrow.transform = .init(rotationAngle: course * .pi / 180) }
        if let f = flight {
            let t = min(1, (now - f.start) / f.time), e = 1 - pow(1 - t, 3)
            camera.zoom = f.zoom + (f.toZoom - f.zoom) * e
            if following, let place { camera.spot = .init(latitude: f.spot.latitude + (place.latitude - f.spot.latitude) * e, longitude: f.spot.longitude + (place.longitude - f.spot.longitude) * e) }
            if t == 1 { flight = nil }
        }
        if speed != .zero {
            shift(by: CGPoint(x: speed.x * dt, y: speed.y * dt))
            // The way a scroll view of iOS slows down.
            let slow = pow(0.998, dt * 1000)
            speed = CGPoint(x: speed.x * slow, y: speed.y * slow)
            if hypot(speed.x, speed.y) < 12 { speed = .zero }
        }
        arrange()
        if glide?.resting != false, flight == nil, speed == .zero { link.invalidate(); self.link = nil; arrange() }
    }

    private var middle: CGPoint { CGPoint(x: bounds.midX + free.width, y: bounds.midY + free.height) }
    private var pageSize: CGSize { CGSize(width: bounds.width * 1.6, height: bounds.height * 1.8) }
    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0 else { return }
        let size = CGSize(width: (pageSize.width / scale).rounded(), height: (pageSize.height / scale).rounded())
        if web.bounds.size != size { sheet.bounds.size = size; web.frame = CGRect(origin: .zero, size: size).insetBy(dx: -strip, dy: 0); dropStill() }
        if route.bounds.size != pageSize { route.bounds.size = pageSize; route.at = nil }
        arrange()
    }

    /// Puts every picture where the camera wants it.
    private func arrange() {
        guard active, bounds.width > 0 else { return }
        if following, flight == nil, let place { camera.spot = place }
        guard let spot = camera.spot else { return }
        func put(_ view: UIView, _ at: GooglePlace.Middle, _ scale: CGFloat) {
            let grow = pow(2, camera.zoom - at.zoom), d = GooglePlace.Middle(spot: spot, zoom: camera.zoom).points(to: at.spot)
            view.transform = .init(scaleX: scale * grow, y: scale * grow)
            view.center = CGPoint(x: middle.x + d.width * self.scale, y: middle.y + d.height * self.scale)
        }
        put(sheet, page, scale)
        if let still { put(still.view, still.at, scale) }
        if !route.isHidden {
            // The drawn piece is larger than the screen. Drawn again when its edge comes near or the lines get too thick or thin.
            if let at = route.at {
                let d = GooglePlace.Middle(spot: spot, zoom: camera.zoom).points(to: at.spot), grow = pow(2, camera.zoom - at.zoom)
                if abs(d.width * scale) > bounds.width * 0.28 * grow || abs(d.height * scale) > bounds.height * 0.36 * grow || abs(camera.zoom - at.zoom) > (touching || flight != nil ? 0.35 : 0.01) { route.at = nil }
            }
            if route.at == nil {
                // Its middle is the middle of the screen, not of the free part.
                let centre = Self.move(spot, by: CGPoint(x: -free.width / scale, y: -free.height / scale), zoom: camera.zoom)
                route.at = .init(spot: centre, zoom: camera.zoom); route.scale = scale; route.transform = .identity
                route.setNeedsDisplay()
            }
            put(route, route.at!, 1)
        }
        if let place {
            let d = GooglePlace.Middle(spot: spot, zoom: camera.zoom).points(to: place)
            car.center = CGPoint(x: middle.x + d.width * scale, y: middle.y + d.height * scale)
            let at = GooglePlace.Middle(spot: spot, zoom: camera.zoom)
            near.draw((driving ? nav?.near ?? [] : []).map { piece in (piece.level, piece.points.map { let d = at.points(to: $0); return CGPoint(x: middle.x + d.width * scale, y: middle.y + d.height * scale) }) })
        }
        steer()
    }

    // MARK: Google's page

    /// Moves Google's page after the camera when it is too large, too small or its edge comes near.
    private func steer() {
        guard !steering, drawn, window != nil, misses < 3, let spot = camera.spot else { return }
        // A button press knows where it will end.
        let aim = flight?.toZoom ?? camera.zoom, keys = abs(aim - page.zoom) > 0.6 ? Int((aim - page.zoom).rounded()) : 0
        let zoom = page.zoom + Double(keys)
        // The middle of the screen should be the middle of the page, on the road a piece further on.
        var wish = Self.move(spot, by: CGPoint(x: -free.width / scale, y: -free.height / scale), zoom: camera.zoom)
        let off = GooglePlace.Middle(spot: wish, zoom: camera.zoom).points(to: page.spot), grow = pow(2, camera.zoom - page.zoom)
        let room = CGSize(width: (pageSize.width * grow - bounds.width) / 2, height: (pageSize.height * grow - bounds.height) / 2)
        let near = abs(off.width) * scale > room.width * 0.7 || abs(off.height) * scale > room.height * 0.7
        guard keys != 0 || near else { return }
        if driving, following { let r = course * .pi / 180, far = min(bounds.width, bounds.height) * 0.2 / scale; wish = Self.move(wish, by: CGPoint(x: sin(r) * far, y: -cos(r) * far), zoom: camera.zoom) }
        // First the zoom, it keeps the middle. Then the way that is left, on the new scale.
        let way = GooglePlace.Middle(spot: wish, zoom: zoom).points(to: page.spot), dx = way.width.rounded(), dy = way.height.rounded()
        steering = true
        dropStill()
        if let copy = sheet.snapshotView(afterScreenUpdates: false) {
            copy.isUserInteractionEnabled = false
            insertSubview(copy, aboveSubview: sheet)
            still = (copy, page)
        }
        let goal = GooglePlace.Middle(spot: Self.move(page.spot, by: CGPoint(x: -dx, y: -dy), zoom: zoom), zoom: zoom)
        page = goal
        let before = web.url?.absoluteString ?? ""
        arrange()
        Task { @MainActor [weak self, web] in
            _ = try? await web.callAsyncJavaScript("return await window.shotgunSteer(keys, dx, dy)", arguments: ["keys": keys, "dx": dx, "dy": dy], contentWorld: .page)
            self?.fadeStill()
            // Its address follows later and tells whether it really went there.
            let answer = try? await web.callAsyncJavaScript("return await window.shotgunRests(was)", arguments: ["was": before], contentWorld: .page) as? String
            guard let self else { return }
            if let real = GooglePlace.middle(answer.flatMap { URL(string: $0) } ?? web.url) {
                misses = RouteTracker.metres(real.spot, goal.spot) > 200 || real.zoom != goal.zoom ? misses + 1 : 0
                page = real
            } else { misses += 1 }
            steering = false
            if misses >= 3 { lost() }
            arrange()
        }
    }
    private func dropStill() { still?.view.removeFromSuperview(); still = nil }
    private func fadeStill() {
        guard let old = still?.view else { return }
        UIView.animate(withDuration: 0.2, delay: 0, options: [.allowUserInteraction]) { old.alpha = 0 } completion: { [weak self] _ in
            old.removeFromSuperview()
            if self?.still?.view === old { self?.still = nil }
        }
    }

    /// The place this many points of the page right and down from another.
    static func move(_ from: CLLocationCoordinate2D, by d: CGPoint, zoom: Double) -> CLLocationCoordinate2D {
        let size = 256 * pow(2, zoom), s = min(0.9999, max(-0.9999, sin(from.latitude * .pi / 180)))
        let x = (from.longitude + 180) / 360 + d.x / size, y = 0.5 - log((1 + s) / (1 - s)) / (4 * .pi) + d.y / size
        return .init(latitude: min(84, max(-84, atan(sinh(.pi * (1 - 2 * y))) * 180 / .pi)), longitude: min(179.9, max(-179.9, x * 360 - 180)))
    }

    /// Runs in Google's page. It listens to its own zoom keys and to a mouse. Holding still before letting go keeps it from gliding on.
    static let script = """
    window.shotgunSteer = async (keys, dx, dy) => {
      const el = [...document.querySelectorAll("canvas")].sort((a, b) => b.width * b.height - a.width * a.height)[0], nap = (ms) => new Promise((r) => setTimeout(r, ms));
      if (!el) return;
      for (let i = 0; i < Math.abs(keys); i++) {
        const code = keys > 0 ? 187 : 189;
        el.dispatchEvent(new KeyboardEvent("keydown", { key: keys > 0 ? "+" : "-", keyCode: code, which: code, bubbles: true }));
        await nap(250);
      }
      if (Math.abs(dx) + Math.abs(dy) > 4) {
        const mouse = (type, x, y, down) => el.dispatchEvent(new MouseEvent(type, { bubbles: true, cancelable: true, view: window, clientX: x, clientY: y, button: 0, buttons: down }));
        if (keys) await nap(100);
        mouse("mousedown", 300, 200, 1); mouse("mousemove", 305, 200, 1); mouse("mousemove", 305 + dx, 200 + dy, 1);
        await nap(150);
        mouse("mousemove", 305 + dx, 200 + dy, 1); mouse("mouseup", 305 + dx, 200 + dy, 0);
      }
      // New squares need a moment to be drawn.
      await nap(80);
    };
    window.shotgunRests = async (was) => {
      for (let last = location.href, same = 0, n = 0; n < 60 && (last === was || same < 12); n++) { await new Promise((r) => setTimeout(r, 30)); same = location.href === last ? same + 1 : 0; last = location.href; }
      return location.href;
    };
    """
}

/// The road still to come, drawn like on the other Google map.
private final class RouteView: UIView {
    /// Where the drawn picture belongs. nil: it must be drawn again.
    var at: GooglePlace.Middle?
    var scale: CGFloat = 1
    private var pieces: [RouteTracker.Stretch] = []
    /// Our own traffic is known, or none is wanted: the line has its own colours. Else its middle lets Google's shine through.
    private var coloured = false
    /// True when it is another line than before.
    func set(_ new: [RouteTracker.Stretch], coloured: Bool) -> Bool {
        let same = coloured == self.coloured && new.map(\.id) == pieces.map(\.id) && new.map(\.level) == pieces.map(\.level) && new.first?.points.first?.latitude == pieces.first?.points.first?.latitude && new.first?.points.first?.longitude == pieces.first?.points.first?.longitude 
        pieces = new; self.coloured = coloured
        return !same
    }
    override func draw(_ rect: CGRect) {
        guard let g = UIGraphicsGetCurrentContext() else { return }
        g.setLineCap(.round); g.setLineJoin(.round)
        func line(_ path: CGPath, _ width: CGFloat, _ color: UIColor) { g.addPath(path); g.setLineWidth(width); g.setStrokeColor(color.cgColor); g.strokePath() }
        let whole = path(pieces.flatMap(\.points)), blue = UIColor(AppleMap.blue)
        line(whole, 16, UIColor(AppleMap.edge))
        guard coloured else {
            line(whole, 14, blue)
            g.setBlendMode(.clear); line(whole, 6, .black)
            g.setBlendMode(.normal); line(whole, 6, blue.withAlphaComponent(0.35))
            return
        }
        for piece in pieces {
            let part = path(piece.points)
            if piece.level == .closed { g.setLineDash(phase: 0, lengths: [2, 13]); line(part, 8, .white); g.setLineDash(phase: 0, lengths: []) } else { line(part, 12, piece.level.map { UIColor(Traffic.routeColor($0)) } ?? blue) }
        }
    }
    /// Only what can be seen: a long trip has thousands of points.
    private func path(_ points: [CLLocationCoordinate2D]) -> CGPath {
        let path = CGMutablePath(), seen = bounds.insetBy(dx: -30, dy: -30)
        guard let at else { return path }
        var last: CGPoint?, open = false
        for p in points {
            let d = at.points(to: p), here = CGPoint(x: bounds.midX + d.width * scale, y: bounds.midY + d.height * scale)
            if let last {
                if CGRect(x: min(last.x, here.x), y: min(last.y, here.y), width: abs(here.x - last.x) + 1, height: abs(here.y - last.y) + 1).intersects(seen) {
                    if !open { path.move(to: last); open = true }
                    path.addLine(to: here)
                } else { open = false }
            }
            last = here
        }
        return path
    }
}
