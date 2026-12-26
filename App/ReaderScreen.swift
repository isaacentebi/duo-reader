import SwiftUI

struct ReaderScreen: View {
    @Environment(Desk.self) private var desk
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var width
    @Bindable var reader: Reader
    @State private var panel: Panel?
    @State private var keyboard = 0.0
    @Environment(\.scenePhase) private var phase
    enum Panel: Identifiable { case look, contents; var id: Self { self } }

    var body: some View {
        GeometryReader { geo in
            let edge = geo.safeAreaInsets
            let size = CGSize(width: geo.size.width + edge.leading + edge.trailing, height: geo.size.height + edge.top + edge.bottom)
            let inner = width == .regular
            let wide = inner && size.width > size.height
            let fold = geo.reservedRegions(kind: .division).first?.frame
            // Set down like a laptop, the page stands above the fold and the conversation lies below it.
            let laptop = inner && !wide && fold != nil
            let seam = fold.map { $0.midY + edge.top } ?? size.height * 0.56
            let page = CGSize(width: size.width, height: laptop ? seam : size.height), half = size.width / 2
            // The outer camera sits in a corner. The first line of the page starts below it.
            let camera = geo.reservedRegions(kind: .occlusion).map { $0.frame.offsetBy(dx: edge.leading, dy: edge.top) }.filter { $0.minY < 60 }.map(\.maxY).min()
            let sheet = sheet(page: page, edge: edge, camera: camera, inner: inner, wide: wide, stacked: laptop)
            // The answer takes the other side of the fold from the words it's about.
            let left = wide && (reader.about?.midX ?? 0) > half

            ZStack(alignment: .topLeading) {
                Ground()
                PageHost(pages: reader.pages, look: desk.look, sheet: sheet)
                    .frame(width: page.width, height: page.height)
                    .opacity(reader.ready && reader.plate == nil ? 1 : 0).animation(Motion.settle, value: reader.ready)
                ZStack {
                    if reader.narrator.on { NarratorBar(reader: reader).frame(width: wide ? half : page.width).frame(maxWidth: .infinity, alignment: .trailing) }
                    else if reader.chrome { FootMenu(reader: reader, sheet: sheet).transition(.opacity) } else { Foot(reader: reader, sheet: sheet).transition(.opacity) }
                }
                .frame(width: page.width, height: sheet.bottom).offset(y: page.height - sheet.bottom).opacity(reader.ready && reader.plate == nil ? 1 : 0)
                if reader.chrome { TopMenu(reader: reader, sheet: sheet, panel: $panel, close: close).frame(width: page.width, height: sheet.top).transition(.opacity) }
                if let chosen = reader.chosen, reader.held == nil { ChoiceBar(reader: reader).modifier(Beside(spot: chosen.insetBy(dx: 0, dy: -10), page: page, above: true, halves: wide)).transition(.opacity) }
                if let held = reader.held { MarkBar(reader: reader, held: held).id(held.mark.id).modifier(Beside(spot: held.at, page: CGSize(width: page.width, height: page.height - keyboard), above: true, halves: wide)).transition(.opacity) }
                if let plate = reader.plate {
                    Group { if plate == .title { TitlePlate(item: reader.item, sheet: sheet) } else { EndPlate(reader: reader, sheet: sheet) } }
                        .frame(width: page.width, height: page.height).contentShape(.rect)
                        .onTapGesture { withAnimation(Motion.settle) { reader.plate = nil } }
                        .gesture(Pull { _ in withAnimation(Motion.settle) { reader.plate = nil } })
                        .overlay(alignment: .bottomLeading) { Act("Library", font: .text, action: close).padding(.leading, sheet.left).padding(.bottom, 20) }
                        .transition(.opacity)
                }
                if laptop {
                    TalkView(reader: reader, sheet: sheet, beside: false, laid: true).padding(.bottom, keyboard).frame(width: size.width, height: size.height - seam).background { Ground() }.offset(y: seam)
                } else if reader.talking {
                    let part = CGSize(width: wide ? half : size.width, height: size.height)
                    Uncover(from: left ? .trailing : .leading, size: part, close: reader.shut) { TalkView(reader: reader, sheet: sheet, beside: wide).padding(.bottom, keyboard) }.frame(width: size.width, alignment: wide && !left ? .trailing : .leading)
                        .zIndex(1)
                }
            }
            .ignoresSafeArea()
        }
        // The page holds still while you type; only the conversation makes room.
        .ignoresSafeArea(.keyboard)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect, let window = reader.pages.view.window else { return }
            withAnimation(.smooth(duration: 0.25)) { keyboard = max(0, window.bounds.height - window.convert(frame, from: nil).minY) }
        }
        .foregroundStyle(desk.look.ink.color)
        .statusBarHidden().persistentSystemOverlays(.hidden)
        .preferredColorScheme(desk.look.night ? .dark : .light)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true; UserDefaults.standard.set(reader.item.id, forKey: "reading") }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false; Lamp.shared.off() }
        .onChange(of: desk.look.light, initial: true) { Lamp.shared.set(desk.look.light) }
        .onChange(of: phase) { phase == .active ? Lamp.shared.set(desk.look.light) : Lamp.shared.off() }
        .modifier(Panels(reader: reader, panel: $panel))
        .sheet(item: $reader.term) { Meaning(term: $0.id).ignoresSafeArea().presentationDetents([.medium, .large]) }
        .focusable().focusEffectDisabled()
        .onKeyPress(.rightArrow) { [weak reader] in Task { await reader?.pages.turn(true) }; return .handled }
        .onKeyPress(.leftArrow) { [weak reader] in Task { await reader?.pages.turn(false) }; return .handled }
    }

    private func close() { reader.close(); UserDefaults.standard.removeObject(forKey: "reading"); dismiss() }

    /// The page: a comfortable line, in the middle of its half of the phone. Both screens set the same line, 395.5 points,
    /// so folding the phone doesn't move a single word.
    private func sheet(page: CGSize, edge: EdgeInsets, camera: CGFloat?, inner: Bool, wide: Bool, stacked: Bool) -> Sheet {
        let across = wide ? page.width / 2 : page.width
        // A line much past 34 ems is hard to follow back, so extra width becomes margin.
        let side = max((wide ? 40 : inner ? 50 : 35.25) * desk.look.margin, (across - desk.look.size * 34) / 2, 24)
        let top = inner ? 48 : camera.map { $0 + 6 } ?? edge.top + 24, bottom = stacked ? 36 : max(edge.bottom, 14) + (inner ? 32 : 26)
        return Sheet(pages: wide ? 2 : 1, left: side, width: across - side * 2, gap: side * 2, top: top, height: page.height - top - bottom, bottom: bottom, clear: inner ? 0 : 66)
    }
}

/// Puts a slip just under a passage, or just over it when there's no room below.
struct Beside: ViewModifier {
    let spot: CGRect, page: CGSize
    var above = false               // prefer to sit over it
    var halves = false              // keep to its own side of the fold
    func body(content: Content) -> some View {
        Placement(spot: spot, page: page, above: above, halves: halves) { content }
    }

    // Measure and place together so the first frame is already beside the words.
    private struct Placement: Layout {
        let spot: CGRect, page: CGSize, above: Bool, halves: Bool
        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { page }
        func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
            guard let bar = subviews.first else { return }
            let width = halves ? page.width / 2 : page.width
            let proposal = ProposedViewSize(width: width - 28, height: nil)
            let size = bar.sizeThatFits(proposal)
            let over = spot.minY - 14 - size.height, under = spot.maxY + 16
            let below = (!above || over < 8) && under + size.height <= page.height - 12
            let leading = halves && spot.midX > width ? width : 0
            let x = min(max(spot.midX - size.width / 2, leading + 14), leading + width - size.width - 14)
            let y = below ? under : over >= 8 ? over : page.height - size.height - 14
            bar.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), proposal: proposal)
        }
    }
}

private struct PageHost: UIViewRepresentable {
    let pages: any Pages, look: Look, sheet: Sheet
    func makeUIView(context _: Context) -> UIView { pages.view }
    func updateUIView(_: UIView, context _: Context) { Task { pages.arrange(look, sheet) } }
}
