import SwiftUI

/// Everything that can lie over the page. On the open book a panel is a leaf laid on the right-hand page, so the left
/// one goes on showing what you're doing. On the closed phone, or held tall, it rises from the foot.
struct Panels: ViewModifier {
    @Environment(Desk.self) private var desk
    @Environment(\.horizontalSizeClass) private var width
    @Bindable var reader: Reader
    @Binding var panel: ReaderScreen.Panel?
    @State private var size = CGSize.zero
    @State private var search: Search?
    @State private var pulled = 0.0

    private var spread: Bool { width == .regular && size.width > size.height }
    /// What the little pages in the text settings are set with: the page you're on.
    private var words: String {
        let place = reader.item.place
        guard reader.text.indices.contains(place.section) else { return "" }
        let s = reader.text[place.section].text.utf16
        let from = s.index(s.startIndex, offsetBy: min(place.offset, max(0, s.count - 900))), to = s.index(from, offsetBy: 2000, limitedBy: s.endIndex) ?? s.endIndex
        // Running text only, not the headings above it.
        return (String(s[from..<to]) ?? "").split(separator: "\n").filter { $0.count > 60 }.joined(separator: " ").split(whereSeparator: \.isWhitespace).prefix(120).joined(separator: " ")
    }
    private func close() { panel = nil }

    func body(content: Content) -> some View {
        content
            .overlay {
                ZStack(alignment: .trailing) {
                    // Touching the book closes whatever is lying on it.
                    if panel != nil { Color.clear.contentShape(.rect).onTapGesture(perform: close).accessibilityHidden(true) }
                    if spread, let panel {
                        what(panel, page: true)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background { LeafOnPage() }
                            .frame(width: size.width / 2)
                            .offset(x: pulled)
                            .gesture(Pull(moved: { pulled = max(0, $0.width) }) { end in
                                if end.width > size.width / 5 { close() }
                                withAnimation(Motion.settle) { pulled = 0 }
                            })
                            .transition(.move(edge: .trailing))
                    }
                }
                .ignoresSafeArea(.container)
                .animation(Motion.settle, value: panel)
            }
            .overlay {
                ZStack {
                    if let note = reader.note {
                        NoteView(note: note, at: note.at, spread: spread, close: { reader.note = nil }) { reader.note = nil; if let web = reader.pages as? WebPages { Task { await web.follow(note.href) } } }.id(note.id)
                    }
                }
                .ignoresSafeArea().animation(Motion.settle, value: reader.note?.id)
            }
            .overlay { if let picture = reader.picture { PictureView(url: picture.id, from: picture.from) { reader.picture = nil } } }
            .onGeometryChange(for: CGSize.self) { let e = $0.safeAreaInsets; return CGSize(width: $0.size.width + e.leading + e.trailing, height: $0.size.height + e.top + e.bottom) } action: { size = $0 }
            .sheet(item: Binding { spread ? nil : panel } set: { if !spread { panel = $0 } }) { which in
                what(which, page: false).ignoresSafeArea(.container, edges: .horizontal).statusBarHidden().environment(desk)
            }
            .sheet(isPresented: Binding { reader.talking && width != .regular } set: { on in
                // Opening the phone takes this sheet away too, but then the conversation moves to the facing page.
                if (reader.pages.view.window?.windowScene?.screen.bounds.width ?? 0) < 600 { reader.talking = on }
            }) {
                TalkView(reader: reader, closable: true).ignoresSafeArea(.container, edges: .horizontal).statusBarHidden().environment(desk)
                    .presentationDetents([.medium, .large]).presentationBackground { Leaf() }.presentationBackgroundInteraction(.enabled(upThrough: .medium)).presentationContentInteraction(.scrolls)
            }
            .over($reader.sharing) { SharePassage(passage: $0, close: $1) }
            .onChange(of: panel, initial: true) {
                guard panel != nil else { return }
                withAnimation(Motion.settle) { reader.chrome = false; reader.held = nil }
                if search == nil { search = Search(reader) }
            }
    }

    @ViewBuilder private func what(_ which: ReaderScreen.Panel, page: Bool) -> some View {
        switch which {
        case .look: if words.isEmpty { LookPanel(page: page, low: size.height < 500, close: close) } else { LookPanel(words: words, page: page, low: size.height < 500, close: close) }
        case .contents: ContentsPanel(reader: reader, search: search, page: page, close: close)
        }
    }
}

/// Something that lies over what you're looking at. On the open book it's a leaf laid on the right-hand page, clear of the
/// fold; on the closed phone, or held tall, it rises from the foot.
private struct Over<Item: Identifiable, What: View>: ViewModifier {
    @Environment(Desk.self) private var desk
    @Environment(\.horizontalSizeClass) private var width
    @Binding var item: Item?
    let gone: () -> Void
    /// What lies there. As a leaf it's told how to close itself.
    @ViewBuilder let what: (Item, (() -> Void)?) -> What
    @State private var size = CGSize.zero
    @State private var pulled = 0.0
    private var spread: Bool { width == .regular && size.width > size.height }
    private func close() { Reader.lowerKeyboard(); item = nil; gone() }

    func body(content: Content) -> some View {
        content
            .overlay {
                ZStack(alignment: .trailing) {
                    if spread, let item {
                        Color.clear.contentShape(.rect).onTapGesture(perform: close).accessibilityHidden(true)
                        what(item, close)
                            .frame(maxWidth: .infinity, maxHeight: .infinity).background { LeafOnPage() }
                            .frame(width: size.width / 2).offset(x: pulled)
                            .gesture(Pull(moved: { pulled = max(0, $0.width) }) { end in
                                if end.width > size.width / 5 { close() }
                                withAnimation(Motion.settle) { pulled = 0 }
                            })
                            .transition(.move(edge: .trailing))
                    }
                }
                .ignoresSafeArea(.container).animation(Motion.settle, value: item?.id)
            }
            .onGeometryChange(for: CGSize.self) { let e = $0.safeAreaInsets; return CGSize(width: $0.size.width + e.leading + e.trailing, height: $0.size.height + e.top + e.bottom) } action: { size = $0 }
            .sheet(item: Binding { spread ? nil : item } set: { if !spread { item = $0 } }, onDismiss: { if item == nil { gone() } }) { what($0, nil).statusBarHidden().environment(desk) }
    }
}
struct Shown: Identifiable { let id = 0 }
extension View {
    func over<Item: Identifiable>(_ item: Binding<Item?>, gone: @escaping () -> Void = {}, @ViewBuilder _ what: @escaping (Item, (() -> Void)?) -> some View) -> some View { modifier(Over(item: item, gone: gone, what: what)) }
    func over(_ on: Binding<Bool>, gone: @escaping () -> Void = {}, @ViewBuilder _ what: @escaping ((() -> Void)?) -> some View) -> some View {
        modifier(Over(item: Binding { on.wrappedValue ? Shown() : nil } set: { on.wrappedValue = $0 != nil }, gone: gone) { _, close in what(close) })
    }
}

/// A leaf lying on the right-hand page. It dips into the spine and catches the light there, like the page beneath it.
struct LeafOnPage: View {
    @Environment(Desk.self) private var desk
    var body: some View {
        let night = desk.look.night, shade = night ? Color.black : Color(red: 0.24, green: 0.17, blue: 0.08)
        Leaf()
            .overlay(alignment: .leading) {
                LinearGradient(stops: (0...10).map { let t = Double($0) / 10; return .init(color: shade.opacity((night ? 0.36 : 0.095) * pow(1 - t, 3.2)), location: t) }, startPoint: .leading, endPoint: .trailing).frame(width: 31)
            }
            .shadow(color: .black.opacity(night ? 0.5 : 0.08), radius: 14)
            .ignoresSafeArea()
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
