import SwiftUI

/// A part of the screen given over to something else. It's uncovered from the fold outwards, and folds back into it when
/// you push it there. Nothing underneath moves.
struct Uncover<What: View>: View {
    let from: Edge, size: CGSize, close: () -> Void
    @ViewBuilder let what: What
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pushed = 0.0
    var body: some View {
        let across = from == .leading || from == .trailing, whole = across ? size.width : size.height, away = from == .leading || from == .top ? -1.0 : 1.0
        what.frame(width: size.width, height: size.height).background { Ground() }.contentShape(.rect)
            .modifier(Unfold(open: 1 - pushed, from: from))
            .gesture(Pull(moved: { pushed = min(1, max(0, (across ? $0.width : $0.height) * away / whole)) }) { end in
                if (across ? end.width : end.height) * away > whole * 0.3 { close() }
                else { withAnimation(Motion.carry) { pushed = 0 } }
            })
            .transition(reduceMotion ? .opacity : .unfold(from))
    }
}

/// Everything you can call up over the page: contents, text, a note, a picture, something to share.
struct Panels: ViewModifier {
    @Bindable var reader: Reader
    @Binding var panel: ReaderScreen.Panel?
    @State private var search: Search?

    func body(content: Content) -> some View {
        content
            .over($panel, low: panel == .look ? 330 : nil) { which, spread, close in
                switch which {
                case .look: LookPanel(page: spread, close: close)
                case .contents: ContentsPanel(reader: reader, search: search, page: spread, close: close)
                }
            }
            .over($reader.sharing) { passage, _, close in SharePassage(passage: passage, close: close) }
            .overlay {
                GeometryReader { geo in
                    if let note = reader.note {
                        NoteView(note: note, at: note.at, spread: geo.size.width > 700 && geo.size.width > geo.size.height, close: { reader.note = nil }) { reader.note = nil; if let web = reader.pages as? WebPages { reader.leap { await web.follow(note.href) } } }.id(note.id)
                    }
                }
                .ignoresSafeArea().animation(Motion.settle, value: reader.note?.id)
            }
            .overlay { if let picture = reader.picture { PictureView(url: picture.id, from: picture.from) { reader.picture = nil } } }
            .onChange(of: panel, initial: true) {
                guard panel != nil else { return }
                withAnimation(Motion.touch) { reader.chrome = false; reader.held = nil }
                if search == nil { search = Search(reader) }
            }
    }
}

/// Lays something over a screen: across the fold on the open phone, over all of it on the closed one, or only its foot when
/// what's above should stay in sight.
private struct Over<Item: Identifiable, What: View>: ViewModifier {
    @Environment(\.horizontalSizeClass) private var width
    @Binding var item: Item?
    let low: Double?, gone: () -> Void
    @ViewBuilder let what: (Item, Bool, @escaping () -> Void) -> What
    private func close() { Reader.lowerKeyboard(); withAnimation(Motion.carry) { item = nil }; gone() }

    func body(content: Content) -> some View {
        content.overlay {
            GeometryReader { geo in
                let e = geo.safeAreaInsets, size = CGSize(width: geo.size.width + e.leading + e.trailing, height: geo.size.height + e.top + e.bottom)
                let spread = width == .regular && size.width > size.height, foot = low != nil && !spread
                let part = CGSize(width: spread ? size.width / 2 : size.width, height: foot ? min(low! + e.bottom, size.height) : size.height)
                ZStack(alignment: .bottomTrailing) {
                    if let item {
                        Color.clear.contentShape(.rect).onTapGesture(perform: close).accessibilityHidden(true)
                        Uncover(from: foot ? .bottom : .leading, size: part, close: close) { what(item, spread, close) }.id(item.id)
                    }
                }
                .frame(width: size.width, height: size.height, alignment: .bottomTrailing).ignoresSafeArea()
            }
            .animation(Motion.carry, value: item?.id)
        }
    }
}
struct Shown: Identifiable { let id = 0 }
extension View {
    func over<Item: Identifiable>(_ item: Binding<Item?>, low: Double? = nil, gone: @escaping () -> Void = {}, @ViewBuilder _ what: @escaping (Item, Bool, @escaping () -> Void) -> some View) -> some View { modifier(Over(item: item, low: low, gone: gone, what: what)) }
    func over(_ on: Binding<Bool>, gone: @escaping () -> Void = {}, @ViewBuilder _ what: @escaping (@escaping () -> Void) -> some View) -> some View {
        modifier(Over(item: Binding { on.wrappedValue ? Shown() : nil } set: { on.wrappedValue = $0 != nil }, low: nil, gone: gone) { _, _, close in what(close) })
    }
}

/// A drag on something that lies over the page. It begins as soon as the system's own, which would otherwise take the
/// whole book back to the shelf. Where the words underneath can scroll, up and down is left to them.
struct Pull: UIGestureRecognizerRepresentable {
    var on = true
    var moved: (CGSize) -> Void = { _ in }
    /// Where the drag was heading when it was let go.
    let ended: (CGSize) -> Void

    final class Judge: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let pan = g as? UIPanGestureRecognizer, let view = pan.view else { return true }
            let v = pan.velocity(in: view)
            if abs(v.x) > abs(v.y) { return true }
            var under = view.window?.hitTest(pan.location(in: nil), with: nil)
            while let u = under { if let s = u as? UIScrollView, s.isScrollEnabled, s.contentSize.height + s.adjustedContentInset.top + s.adjustedContentInset.bottom > s.bounds.height + 1 { return false }; under = u.superview }
            return true
        }
    }
    func makeCoordinator(converter _: CoordinateSpaceConverter) -> Judge { Judge() }
    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer { let pan = UIPanGestureRecognizer(); pan.maximumNumberOfTouches = 1; pan.delegate = context.coordinator; pan.isEnabled = on; return pan }
    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context _: Context) { pan.isEnabled = on }
    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context _: Context) {
        let t = pan.translation(in: pan.view?.window), v = pan.velocity(in: pan.view?.window)
        switch pan.state {
        case .changed: moved(.init(width: t.x, height: t.y))
        case .ended: ended(.init(width: t.x + v.x * 0.2, height: t.y + v.y * 0.2))
        case .cancelled, .failed: ended(.zero)
        default: break
        }
    }
}

extension View {
    /// Keeps a line clear of the camera, when there's one in the way at either end.
    func clearOfCamera() -> some View { modifier(Clearance()) }
}
private struct Clearance: ViewModifier {
    @State private var room = EdgeInsets()
    func body(content: Content) -> some View {
        content.padding(room).onGeometryChange(for: EdgeInsets.self) { geo in
            let line = CGRect(origin: .zero, size: geo.size)
            return geo.reservedRegions(kind: .occlusion).map(\.frame).filter { $0.intersects(line) }.reduce(into: EdgeInsets()) { room, camera in
                if camera.midX > line.midX { room.trailing = max(room.trailing, line.maxX - camera.minX + Gap.step) } else { room.leading = max(room.leading, camera.maxX - line.minX + Gap.step) }
            }
        } action: { now in withAnimation(Motion.touch) { room = now } }
    }
}
