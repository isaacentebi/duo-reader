import SwiftUI

/// A picture lifted off the page, in full colour, on a clean sheet of the same paper. Pinch to look closer, drag it down
/// or touch beside it to put it back.
struct PictureView: View {
    @Environment(Desk.self) private var desk
    @Environment(\.dismiss) private var dismiss
    let url: URL
    /// Where it sits on the page.
    var from: CGRect?
    var close: (() -> Void)?
    var body: some View {
        Plate(url: url, from: from, look: desk.look) { close?() ?? dismiss() }.ignoresSafeArea()
            .accessibilityElement().accessibilityLabel("Picture").accessibilityAddTraits([.isImage, .isModal]).accessibilityAction(.escape) { close?() ?? dismiss() }
    }

    private struct Plate: UIViewRepresentable {
        let url: URL, from: CGRect?, look: Look, done: () -> Void
        func makeUIView(context _: Context) -> Stage { Stage(url, from: from, paper: UIColor(look.paper.color), night: look.night, done: done) }
        func updateUIView(_: Stage, context _: Context) {}
    }
}

private final class Stage: UIView, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    private let backdrop = UIView(), gap = UIView(), scroller = UIScrollView(), picture = UIImageView()
    private let from: CGRect?, done: () -> Void
    private var fitted = CGSize.zero, bleed = 1.0, shown = false, closing = false, start = CGAffineTransform.identity

    init(_ url: URL, from: CGRect?, paper: UIColor, night: Bool, done: @escaping () -> Void) {
        self.from = from; self.done = done
        super.init(frame: .zero)
        backdrop.backgroundColor = paper; backdrop.alpha = 0
        scroller.delegate = self
        scroller.contentInsetAdjustmentBehavior = .never
        scroller.showsVerticalScrollIndicator = false; scroller.showsHorizontalScrollIndicator = false
        scroller.clipsToBounds = false
        scroller.decelerationRate = .fast
        scroller.alpha = 0
        // Where it was printed is bare paper while it's in your hand.
        gap.backgroundColor = paper; gap.alpha = 0; gap.frame = (from ?? .zero).insetBy(dx: -1, dy: -1)
        addSubview(gap); addSubview(backdrop); addSubview(scroller); scroller.addSubview(picture)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(dragged)); pan.maximumNumberOfTouches = 1; pan.delegate = self
        let twice = UITapGestureRecognizer(target: self, action: #selector(closer)); twice.numberOfTapsRequired = 2
        let once = UITapGestureRecognizer(target: self, action: #selector(tapped)); once.require(toFail: twice)
        [pan, twice, once].forEach(addGestureRecognizer)
        Task {
            guard let image = await UIImage(contentsOfFile: url.path(percentEncoded: false))?.byPreparingForDisplay() else { return done() }
            picture.image = image
            // At night a line drawing with nothing behind it gets a sheet of its own, in the light there is.
            if night, let alpha = image.cgImage?.alphaInfo, ![.none, .noneSkipFirst, .noneSkipLast].contains(alpha) {
                let edge = max(image.size.width, image.size.height) * 0.04, size = CGSize(width: image.size.width + edge * 2, height: image.size.height + edge * 2), how = UIGraphicsImageRendererFormat()
                how.scale = image.scale; how.opaque = true
                bleed = size.width / image.size.width
                picture.image = UIGraphicsImageRenderer(size: size, format: how).image { c in
                    UIColor(red: 0.83, green: 0.81, blue: 0.77, alpha: 1).setFill(); c.fill(CGRect(origin: .zero, size: size))
                    image.draw(at: CGPoint(x: edge, y: edge))
                }
            }
            setNeedsLayout()
        }
    }
    required init?(coder _: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        backdrop.frame = bounds
        guard let image = picture.image, bounds.width > 0, image.size.width > 0, scroller.bounds.size != bounds.size else { return }
        let room = bounds.insetBy(dx: 20, dy: 28), k = min(room.width / image.size.width, room.height / image.size.height)
        fitted = CGSize(width: image.size.width * k, height: image.size.height * k)
        scroller.zoomScale = 1
        scroller.bounds.size = bounds.size; scroller.center = CGPoint(x: bounds.midX, y: bounds.midY)
        picture.frame = CGRect(origin: .zero, size: fitted)
        scroller.contentSize = fitted
        scroller.maximumZoomScale = max(4, 2 / k)
        centre()
        if !shown { shown = true; open() }
    }

    private func centre() {
        let x = max(0, (bounds.width - scroller.contentSize.width) / 2), y = max(0, (bounds.height - scroller.contentSize.height) / 2)
        scroller.contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
    }
    func viewForZooming(in _: UIScrollView) -> UIView? { picture }
    func scrollViewDidZoom(_: UIScrollView) { centre() }

    /// The place on the page, as a movement away from the middle of the screen.
    private var home: CGAffineTransform {
        guard let from, fitted.width > 0, from.width > 1 else { return CGAffineTransform(scaleX: 0.94, y: 0.94) }
        return CGAffineTransform(translationX: from.midX - bounds.midX, y: from.midY - bounds.midY).scaledBy(x: from.width * bleed / fitted.width, y: from.width * bleed / fitted.width)
    }
    private func spring(_ move: @escaping () -> Void, then: @escaping () -> Void = {}) {
        let still = UIAccessibility.isReduceMotionEnabled
        UIView.animate(springDuration: still ? 0.25 : 0.46, bounce: 0, options: [.allowUserInteraction, .beginFromCurrentState], animations: move) { _ in then() }
    }
    private func open() {
        if !UIAccessibility.isReduceMotionEnabled { scroller.transform = home }
        UIView.animate(withDuration: 0.1) { self.scroller.alpha = 1; self.gap.alpha = 1 }
        spring { self.scroller.transform = .identity; self.backdrop.alpha = 1 }
    }
    private func close() {
        guard !closing else { return }
        closing = true
        isUserInteractionEnabled = false            // the page can be touched again at once
        let home = home
        spring({ self.scroller.setZoomScale(1, animated: false); self.scroller.contentOffset = CGPoint(x: -self.scroller.contentInset.left, y: -self.scroller.contentInset.top)
            self.scroller.transform = home; self.backdrop.alpha = 0; if self.from == nil { self.scroller.alpha = 0 } }) { self.done() }
        // Its colours sink back into the page as it lands.
        if from != nil { UIView.animate(withDuration: 0.14, delay: 0.3) { self.scroller.alpha = 0; self.gap.alpha = 0 } }
    }

    @objc private func tapped(_ g: UITapGestureRecognizer) { close() }
    @objc private func closer(_ g: UITapGestureRecognizer) {
        if scroller.zoomScale > 1.02 { return scroller.setZoomScale(1, animated: true) }
        let at = g.location(in: picture), side = CGSize(width: bounds.width / 2.6, height: bounds.height / 2.6)
        scroller.zoom(to: CGRect(x: at.x - side.width / 2, y: at.y - side.height / 2, width: side.width, height: side.height), animated: true)
    }

    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        g is UIPanGestureRecognizer ? scroller.zoomScale <= 1.01 : true
    }
    @objc private func dragged(_ pan: UIPanGestureRecognizer) {
        let moved = pan.translation(in: self), v = pan.velocity(in: self)
        switch pan.state {
        case .began:
            // Catch it wherever it is, even on its way back.
            start = scroller.layer.presentation()?.affineTransform() ?? scroller.transform
            scroller.layer.removeAllAnimations()
            scroller.transform = start
        case .changed:
            let away = min(1, hypot(moved.x, moved.y) / 420)
            scroller.transform = CGAffineTransform(translationX: start.tx + moved.x, y: start.ty + moved.y).scaledBy(x: start.a * (1 - away * 0.22), y: start.d * (1 - away * 0.22))
            backdrop.alpha = 1 - away * 0.9
        case .ended, .cancelled:
            if hypot(moved.x + v.x * 0.16, moved.y + v.y * 0.16) > 120 { close() } else { spring { self.scroller.transform = .identity; self.backdrop.alpha = 1 } }
        default: break
        }
    }
}
