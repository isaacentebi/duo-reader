import SwiftUI

/// Something that lies over the page: a card of its own colour, with an edge and a shadow, that you can push away.
struct Card<What: View>: View {
    @Environment(Desk.self) private var desk
    @Environment(\.accessibilityReduceMotion) private var still
    /// The side of the phone it comes in from, and goes back to.
    let side: HorizontalEdge, size: CGSize, close: () -> Void
    @ViewBuilder let what: What
    @State private var pushed = 0.0
    var body: some View {
        let away = side == .leading ? -1.0 : 1.0, shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        what.frame(width: size.width, height: size.height).clipShape(shape)
            .background { shape.fill(desk.look.sheet.color).shadow(color: .black.opacity(desk.look.night ? 0.55 : 0.18), radius: 20, y: 5) }
            .overlay { shape.strokeBorder(desk.look.ink.color.opacity(desk.look.night ? 0.14 : 0.07), lineWidth: 0.5).allowsHitTesting(false) }
            .contentShape(shape)
            .offset(x: pushed * away)
            .gesture(Pull(moved: { pushed = max(0, $0.width * away) }) { end in
                if end.width * away > size.width * 0.35 { close() } else { withAnimation(Motion.carry) { pushed = 0 } }
            })
            .transition(still ? .opacity : .offset(x: (size.width + 50) * away))
    }
}

/// Everything you can call up over the page: contents, text, a note, a picture, something to share.
struct Panels: ViewModifier {
    @Environment(Desk.self) private var desk
    @Bindable var reader: Reader
    @Binding var panel: ReaderScreen.Panel?
    @State private var search: Search?

    func body(content: Content) -> some View {
        content
            .over($panel, rest: panel == .look ? [.height(392), .large] : [.fraction(0.72), .large], low: panel == .look && reader.original ? 330 : nil) { which, _, close in
                switch which {
                case .look: LookPanel(original: reader.original, close: close)
                case .contents: ContentsPanel(reader: reader, search: search, close: close)
                }
            }
            .overlay {
                GeometryReader { geo in
                    if let note = reader.note {
                        NoteView(note: note, at: note.at, spread: geo.size.width > 700 && geo.size.width > geo.size.height, close: { reader.note = nil }) { reader.note = nil; reader.leap { await reader.pages.follow(note.href) } }.id(note.id)
                    }
                }
                .ignoresSafeArea().animation(Motion.settle, value: reader.note?.id)
            }
            .overlay {
                if let picture = reader.picture {
                    PictureView(url: picture.id, from: picture.from) { reader.picture = nil }
                        // While you're looking at a figure is when the thought comes.
                        .overlay(alignment: .bottom) {
                            if let credit = picture.credit {
                                Text(credit).font(.ui(13)).foregroundStyle(desk.look.ink.color).padding(.horizontal, 12).padding(.vertical, 6)
                                    .background(desk.look.paper.color.opacity(0.9), in: .capsule).padding(.bottom, 24).allowsHitTesting(false)
                            } else if let words = picture.words {
                                HStack(spacing: Gap.step) {
                                    thought("Idea") { reader.jot(words, at: picture.from, image: picture.source, paragraph: picture.about) }
                                    thought("Explain") { reader.act(.explain, on: words, at: picture.from) }
                                }.padding(.bottom, 26)
                            }
                        }
                        .ignoresSafeArea()
                }
            }
            .onChange(of: panel, initial: true) {
                guard panel != nil else { return }
                withAnimation(Motion.touch) { reader.chrome = false; reader.held = nil }
                if search == nil { search = Search(reader) }
                if panel == .contents && reader.guide.available { search?.tab = .route }
            }
    }
}

private extension Panels {
    func thought(_ word: String, _ go: @escaping () -> Void) -> some View {
        Button { reader.picture = nil; go() } label: { Text(word).font(.ui(15, .medium)).padding(.horizontal, 18).frame(height: 38).raised(.capsule).frame(minHeight: 44).contentShape(.rect) }.buttonStyle(Press())
    }
}

/// What a passage calls up: what a word means, and a picture of the words to share. Whatever is on top shows it. A page with a
/// sheet over it can't show anything.
struct Asides: ViewModifier {
    let reader: Reader, on: Bool
    func body(content: Content) -> some View {
        content
            .over(Binding { on ? reader.sharing : nil } set: { if on { reader.sharing = $0 } }, rest: [.large]) { passage, _, close in SharePassage(passage: passage, close: close) }
            .sheet(item: Binding { on ? reader.term : nil } set: { if on { reader.term = $0 } }) { Meaning(term: $0.id).ignoresSafeArea().presentationDetents([.medium, .large]) }
    }
}

/// Lays something over a screen. On the open phone it's a card on one side of the fold, with the page still there on the
/// other. On the closed one it's the iPhone's own sheet, coming up from the foot with the page in sight above it.
private struct Over<Item: Identifiable, What: View>: ViewModifier {
    @Environment(Desk.self) private var desk
    @Environment(\.horizontalSizeClass) private var width
    @Binding var item: Item?
    let side: HorizontalEdge, rest: Set<PresentationDetent>, low: Double?
    /// The page can still be read and turned while it's there.
    let live: Bool, instant: Bool, gone: () -> Void
    @ViewBuilder let what: (Item, Bool, @escaping () -> Void) -> What
    @State private var wide = false
    /// Kept, not worked out: when the phone opens, the sheet goes and the card comes, and the sheet mustn't take that for
    /// you putting it away.
    @State private var spread = false
    @State private var keyboard = 0.0
    private func close() { Reader.lowerKeyboard(); withAnimation(Motion.carry) { item = nil }; gone() }

    func body(content: Content) -> some View {
        content
            .overlay {
                GeometryReader { geo in
                    let size = geo.size, edge = 10.0
                    ZStack {
                        if spread, let item {
                            if !live { Color.clear.contentShape(.rect).onTapGesture(perform: close).accessibilityHidden(true).transition(.identity) }
                            Card(side: side, size: CGSize(width: size.width / 2 - edge * 1.5, height: min(low ?? .infinity, size.height - edge * 2 - keyboard)), close: close) { Soon(instant: instant) { what(item, true, close) } }
                                .padding(edge).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: side == .leading ? .topLeading : .topTrailing).id(item.id)
                        }
                    }
                    .frame(width: size.width, height: size.height)
                }
                .ignoresSafeArea().modifier(Typing(height: $keyboard))
                .animation(Motion.carry, value: item?.id)
            }
            // The whole screen, whatever the keyboard has taken of it. Held upright, what's left above a keyboard is wider than
            // it's tall, and the sheet you're typing in would be swapped for a card.
            .background { Color.clear.onGeometryChange(for: Bool.self) { $0.size.width > $0.size.height } action: { wide = $0 }.ignoresSafeArea() }
            // One goes and the other comes without crossing the screen, or for a moment there are two of them.
            .onChange(of: width == .regular && wide, initial: true) { _, now in
                var still = Transaction(); still.disablesAnimations = true
                withTransaction(still) { spread = now }
            }
            .sheet(item: Binding { spread ? nil : item } set: { if !spread, $0 == nil, item != nil { item = nil; gone() } }) { item in
                Soon(instant: instant) { what(item, false, close) }
                    .foregroundStyle(desk.look.ink.color).tint(desk.look.rubric.color)
                    .presentationDetents(rest).presentationDragIndicator(.visible).presentationBackground(desk.look.sheet.color).presentationCornerRadius(28)
                    .presentationBackgroundInteraction(live ? .enabled : .automatic).presentationContentInteraction(.scrolls)
                    // Our own way out is at the head of the card, so none of its width is kept for the iPhone's.
                    .toolbarVerticalBehavior(.disabled).statusBarHidden().persistentSystemOverlays(.hidden)
            }
    }
}
/// A card is on its way the moment you touch, and what's on it follows a frame later, before any of it can be seen. The other
/// way round, the touch would seem to do nothing for as long as that takes to work out.
private struct Soon<What: View>: View {
    let instant: Bool
    @ViewBuilder let what: () -> What
    @State private var here = false
    var body: some View {
        ZStack { Color.clear; if instant || here { what() } }
            .task { guard !instant else { return }; try? await Task.sleep(for: .milliseconds(16)); here = true }
    }
}

/// How much of the screen the keyboard is standing on.
struct Typing: ViewModifier {
    @Binding var height: Double
    @State private var tall = 0.0
    func body(content: Content) -> some View {
        content.background { Color.clear.onGeometryChange(for: Double.self) { $0.frame(in: .global).maxY } action: { tall = $0 }.ignoresSafeArea() }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
                guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
                withAnimation(.smooth(duration: 0.25)) { height = max(0, tall - frame.minY) }
            }
    }
}
struct Shown: Identifiable { let id = 0 }
extension View {
    func over<Item: Identifiable>(_ item: Binding<Item?>, side: HorizontalEdge = .trailing, rest: Set<PresentationDetent> = [.large], low: Double? = nil, live: Bool = false, instant: Bool = false, gone: @escaping () -> Void = {}, @ViewBuilder _ what: @escaping (Item, Bool, @escaping () -> Void) -> some View) -> some View { modifier(Over(item: item, side: side, rest: rest, low: low, live: live, instant: instant, gone: gone, what: what)) }
    func over(_ on: Binding<Bool>, side: HorizontalEdge = .trailing, rest: Set<PresentationDetent> = [.large], low: Double? = nil, live: Bool = false, gone: @escaping () -> Void = {}, @ViewBuilder _ what: @escaping (Bool, @escaping () -> Void) -> some View) -> some View {
        over(Binding { on.wrappedValue ? Shown() : nil } set: { on.wrappedValue = $0 != nil }, side: side, rest: rest, low: low, live: live, gone: gone) { _, spread, close in what(spread, close) }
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
            var under = view.window?.hitTest(pan.location(in: nil), with: nil)
            while let u = under {
                if u is UISlider { return false }
                if let s = u as? UIScrollView, s.isScrollEnabled {
                    let tall = s.contentSize.height + s.adjustedContentInset.top + s.adjustedContentInset.bottom > s.bounds.height + 1, long = s.contentSize.width > s.bounds.width + 1
                    if abs(v.x) > abs(v.y) ? long : tall { return false }
                }
                under = u.superview
            }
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
