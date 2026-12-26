import UIKit

/// One sheet of paper turning about the spine, held by your finger. It's drawn by the system's own compositor from
/// pictures of the pages, so it runs at the screen's full 120 frames a second; the web view underneath only manages 60.
final class PageTurn: UIView {
    /// Pictures of the pages. On a spread the spine is the fold; on a single page it is the left edge.
    struct Faces { var front: CGImage?, back: CGImage?, still: CGImage? }

    private struct Strip { let front = CALayer(), back = CALayer(), frontShade = CALayer(), backShade = CALayer() }
    private let strips = (0..<18).map { _ in Strip() }
    private let still = CALayer(), shadow = CAGradientLayer(), air = CALayer()
    let spread: Bool, forward: Bool
    private let paper: CGColor, depth: Double
    var blocked = false                 // there's no page that way
    var changed = false                 // the real page underneath has already moved on
    private var link: CADisplayLink?
    private var landed: (Bool) -> Void = { _ in }
    private var velocity = 0.0, goal = 0.0
    /// 0 lies flat on the right, 1 lies flat on the left.
    private(set) var turned = 0.0

    private var spine: CGFloat { spread ? bounds.midX : 0 }
    private var leaf: CGFloat { spread ? bounds.width / 2 : bounds.width }

    /// How far the finger travels to carry the sheet all the way over.
    var reach = 1.0

    init(frame: CGRect, spread: Bool, forward: Bool, look: Look) {
        self.spread = spread; self.forward = forward
        paper = UIColor(look.paper.color).cgColor
        // On dark paper a shadow can't be seen, so the sheet catches a little light instead.
        let shadeColor = look.night ? UIColor(look.ink.color).cgColor : UIColor(red: 0.16, green: 0.11, blue: 0.05, alpha: 1).cgColor
        depth = look.night ? 0.6 : 1
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = true
        var lens = CATransform3DIdentity
        lens.m34 = -1 / 3200
        air.sublayerTransform = lens
        air.frame = bounds
        shadow.startPoint = CGPoint(x: 0, y: 0.5); shadow.endPoint = CGPoint(x: 1, y: 0.5)
        layer.addSublayer(still); layer.addSublayer(shadow); layer.addSublayer(air)
        for s in strips {
            for (face, shade) in [(s.front, s.frontShade), (s.back, s.backShade)] {
                face.isDoubleSided = false
                face.backgroundColor = self.paper
                face.anchorPoint = CGPoint(x: 0, y: 0.5)
                shade.backgroundColor = shadeColor
                face.addSublayer(shade)
                air.addSublayer(face)
            }
        }
        turned = forward ? 0 : spread ? 1 : 0.5
    }
    required init?(coder _: NSCoder) { fatalError() }

    func show(_ faces: Faces) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let n = CGFloat(strips.count)
        if let still = faces.still {
            self.still.contents = still
            // On a spread, the page that stays put is the one opposite the sheet being lifted.
            self.still.contentsRect = spread ? CGRect(x: forward ? 0 : 0.5, y: 0, width: 0.5, height: 1) : CGRect(x: 0, y: 0, width: 1, height: 1)
            self.still.frame = CGRect(x: spread && !forward ? leaf : 0, y: 0, width: leaf, height: bounds.height)
        }
        self.still.isHidden = self.still.contents == nil
        for (i, s) in strips.enumerated() {
            let k = CGFloat(i)
            if let front = faces.front { s.front.contents = front; s.front.contentsRect = spread ? CGRect(x: 0.5 + k / n / 2, y: 0, width: 1 / n / 2, height: 1) : CGRect(x: k / n, y: 0, width: 1 / n, height: 1) }
            if let back = faces.back { s.back.contents = back; s.back.contentsRect = CGRect(x: 0.5 - (k + 1) / n / 2, y: 0, width: 1 / n / 2, height: 1) }
        }
        CATransaction.commit()
        pose(turned)
    }

    /// Lays the sheet out part-way over. Paper held by its edge bends: the edge leads and the spine follows.
    func pose(_ t: Double) {
        turned = min(1, max(0, t))
        let n = strips.count, w = leaf / CGFloat(n), angle = acos(1 - 2 * turned), lift = sin(angle)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        var x = 0.0, z = 0.0
        for (i, s) in strips.enumerated() {
            let along = (Double(i) + 0.5) / Double(n)
            let lead = forward ? -0.62 * lift * pow(1 - along, 1.4) + 0.16 * lift * along : 0.62 * lift * pow(1 - along, 1.4) - 0.16 * lift * along
            let a = min(.pi, max(0, angle + lead))
            let place = CATransform3DRotate(CATransform3DMakeTranslation(x, 0, z), -a, 0, 1, 0)
            for (face, shade) in [(s.front, s.frontShade), (s.back, s.backShade)] {
                face.bounds = CGRect(x: 0, y: 0, width: w + 0.6, height: bounds.height)
                face.position = CGPoint(x: spine, y: bounds.midY)
                shade.frame = face.bounds
            }
            s.front.transform = place
            // The back of the same strip, facing the other way.
            s.back.transform = CATransform3DRotate(CATransform3DTranslate(place, w, 0, 0), .pi, 0, 1, 0)
            s.frontShade.opacity = Float(depth * 0.13 * pow(sin(min(a, .pi / 2)), 1.8))
            s.backShade.opacity = Float(depth * 0.10 * pow(sin(max(a, .pi / 2)), 1.4))
            x += w * cos(a); z += w * sin(a)
        }
        // Its shadow falls on the page being uncovered.
        let reach = leaf * (0.25 + 0.55 * lift), right = turned < 0.5
        shadow.frame = CGRect(x: right ? spine : spine - reach, y: 0, width: reach, height: bounds.height)
        shadow.colors = [UIColor(red: 0.16, green: 0.11, blue: 0.05, alpha: 0.17 * lift).cgColor, UIColor(red: 0.16, green: 0.11, blue: 0.05, alpha: 0).cgColor]
        shadow.startPoint = CGPoint(x: right ? 0 : 1, y: 0.5); shadow.endPoint = CGPoint(x: right ? 1 : 0, y: 0.5)
        shadow.isHidden = !spread && !right
        CATransaction.commit()
    }

    /// Lets go. The sheet falls whichever way it was heading, carrying the finger's speed.
    func release(over: Bool, speed: Double, then landed: @escaping (Bool) -> Void) {
        goal = over ? 1 : 0; velocity = speed; self.landed = landed
        link = CADisplayLink(target: self, selector: #selector(fall))
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        link?.add(to: .main, forMode: .common)
    }
    @objc private func fall(_ link: CADisplayLink) {
        let dt = min(1 / 30, link.targetTimestamp - link.timestamp), stiffness = 260.0, damping = 2 * stiffness.squareRoot()
        velocity += (stiffness * (goal - turned) - damping * velocity) * dt
        let next = turned + velocity * dt
        if abs(goal - next) < 0.0015 && abs(velocity) < 0.05 || (goal == 1 ? next >= 1 : next <= 0) { finish() } else { pose(next) }
    }
    /// Puts the sheet down at once, for when you've already started on the next.
    func finish() {
        guard link != nil else { return }
        link?.invalidate(); link = nil
        pose(goal)
        landed(goal == 1)
    }
}

/// Turns the pages with your finger, whatever is drawing them.
final class Turner: NSObject, UIGestureRecognizerDelegate {
    var look = Look(), sheet = Sheet()
    /// Nothing else wants the finger just now.
    var free: () -> Bool = { true }
    /// A picture of the pages you're looking at.
    var now: () -> CGImage? = { nil }
    /// Moves the real pages, and comes back once they're drawn. False if there's no page that way.
    var flip: (Bool) async -> Bool = { _ in false }
    var photo: () async -> CGImage? = { nil }

    private unowned let view: UIView
    private weak var reader: Reader?
    private var hand: PageTurn?

    init(_ view: UIView, _ reader: Reader) {
        self.view = view; self.reader = reader
        super.init()
        let pan = UIPanGestureRecognizer(target: self, action: #selector(dragged))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        view.addGestureRecognizer(pan)
    }

    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard let pan = g as? UIPanGestureRecognizer, free() else { return false }
        let v = pan.velocity(in: view)
        return abs(v.x) > abs(v.y) * 1.3
    }
    /// Anything under the finger that scrolls waits to see whether this is a page being turned.
    func gestureRecognizer(_: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { other is UIPanGestureRecognizer && other.view?.isDescendant(of: view) == true }

    @objc private func dragged(_ pan: UIPanGestureRecognizer) {
        let spread = sheet.pages == 2, wide = view.bounds.width, leaf = spread ? wide / 2 : wide
        let moved = pan.translation(in: view).x, speed = pan.velocity(in: view).x
        switch pan.state {
        case .began:
            hand?.finish()
            let forward = speed < 0
            guard let old = now() else { return pan.state = .cancelled }
            let turn = PageTurn(frame: view.bounds, spread: spread, forward: forward, look: look)
            turn.show(forward ? .init(front: old, still: spread ? old : nil) : .init(back: spread ? old : nil, still: old))
            // The edge of the paper goes with the finger, and is all the way over by the time the finger runs out of screen.
            let start = pan.location(in: view).x - moved
            turn.reach = max(leaf * 0.7, forward ? start : wide - start) * (spread ? 1 : 2)
            view.addSubview(turn)
            hand = turn
            reader?.turning = true
            Task {
                // The real page changes underneath while the sheet still covers it.
                guard await flip(forward) else { turn.blocked = true; return }
                turn.changed = true
                let new = await photo()
                turn.show(forward ? .init(back: spread ? new : nil) : .init(front: new))
            }
        case .changed:
            guard let turn = hand else { return }
            let t = max(0, turn.forward ? -moved / turn.reach : moved / turn.reach)
            // First or last page: it lifts a little, then won't go.
            let lifted = turn.blocked ? 0.05 * (1 - exp(-t * 7)) : t
            turn.pose(turn.forward ? lifted : (spread ? 1 : 0.5) - lifted)
        case .ended, .cancelled:
            guard let turn = hand else { return }
            let flick = -speed / turn.reach, at = turn.turned + flick * 0.16
            let over = turn.blocked ? !turn.forward : spread ? at > 0.5 : at > (turn.forward ? 0.14 : 0.36)
            if turn.blocked, turn.forward, moved < -60 { reader?.finished() }
            turn.release(over: over, speed: flick) { [weak self] over in
                guard let self else { return }
                if over == turn.forward { Feel.land() }
                Task {
                    // Put back down: the page underneath goes back too, before the sheet is taken away.
                    if over != turn.forward, turn.changed { _ = await self.flip(!turn.forward) }
                    turn.removeFromSuperview()
                    if self.hand === turn { self.hand = nil; self.reader?.turning = false }
                }
            }
        default: break
        }
    }
}
