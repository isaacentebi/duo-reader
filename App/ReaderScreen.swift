import SwiftUI

struct ReaderScreen: View {
    @Environment(Desk.self) private var desk
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var width
    let reader: Reader
    @State private var panel: Panel?
    @State private var keyboard = 0.0
    @State private var laptop = false
    @State private var spread = false
    @State private var fits = false
    @State private var side = HorizontalEdge.trailing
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
            let (lens, clear, sure) = Camera.shared.at(geo)
            let sheet = sheet(page: page, edge: edge, camera: clear, inner: inner, wide: wide, stacked: laptop)
            // Nothing is shown until it's where it belongs.
            let fits = sure && reader.laid == page, above = fits && !reader.done

            // Where the controls begin: under the camera, or in the same corner without one.
            let tools = Span.rail(lens, across: page.width), title = lens.map { $0.midX < size.width / 2 ? $0.maxX + 12 : 0 } ?? 0

            ZStack(alignment: .topLeading) {
                Ground()
                PageHost(pages: reader.pages, look: desk.look, sheet: sure ? sheet : nil)
                    .frame(width: page.width, height: page.height)
                    .opacity(reader.done ? 0 : 1)
                Foot(reader: reader, sheet: sheet) { panel = .contents }.frame(width: page.width, height: sheet.bottom).offset(y: page.height - sheet.bottom).opacity(above && !reader.chrome ? 1 : 0)
                if reader.chrome {
                    Group {
                        // The lines at the very top and bottom make way for what's laid over them.
                        Shade(edge: .top).frame(width: page.width, height: sheet.top + 14)
                        Shade(edge: .bottom).frame(width: page.width, height: 92).offset(y: page.height - 92)
                    }.allowsHitTesting(false).transition(.opacity)
                    Title(reader: reader, oneLine: inner || lens == nil).padding(.leading, max(sheet.left, title)).padding(.trailing, 84).frame(width: page.width, height: inner || lens == nil ? 48 : 44).offset(y: inner || lens == nil ? 0 : max(8, sheet.top - 62)).transition(.opacity)
                    FootMenu(reader: reader).padding(.horizontal, inner ? 30 : 14).frame(width: page.width).offset(y: page.height - 58).transition(.opacity)
                    Tools(reader: reader, panel: $panel, close: close).position(tools).offset(y: 126).transition(.opacity)
                }
                if fits, let chosen = reader.chosen, reader.held == nil { ChoiceBar(reader: reader).modifier(Beside(spot: chosen.insetBy(dx: 0, dy: -10), page: page, above: true, halves: wide)).transition(.opacity) }
                if fits, let held = reader.held { Group { if held.passing, let name = held.name { WhoBar(reader: reader, held: held, name: name) } else { MarkBar(reader: reader, held: held) } }.id(held.mark.id).modifier(Beside(spot: held.at, page: CGSize(width: page.width, height: min(page.height, size.height - keyboard)), above: true, halves: wide)).transition(.opacity) }
                if reader.done {
                    EndPlate(reader: reader, sheet: sheet).frame(width: page.width, height: page.height).background { Ground() }.contentShape(.rect)
                        .onTapGesture { withAnimation(Motion.settle) { reader.done = false } }
                        .gesture(Pull { _ in withAnimation(Motion.settle) { reader.done = false } })
                        .overlay { Rail([("Library", "chevron.left", close)]).position(tools).offset(y: 24) }
                        .transition(.opacity)
                }
                if laptop {
                    // Set down half open, the conversation has the lower half to itself.
                    // The keyboard needs all of that, so while you type the conversation stands above the fold.
                    let top = keyboard > 0 ? seam * 0.3 : seam + 4, foot = keyboard > 0 ? min(seam, size.height - keyboard) - 8 : size.height - 10
                    TalkView(reader: reader, beside: false).frame(width: size.width - 20, height: foot - top).background { RoundedRectangle(cornerRadius: 28, style: .continuous).fill(desk.look.sheet.color).shadow(color: .black.opacity(keyboard > 0 ? 0.18 : 0), radius: 20, y: 5) }.padding(.horizontal, 10).offset(y: top)
                }
            }
            .onChange(of: laptop, initial: true) { self.laptop = laptop }
            .onChange(of: wide, initial: true) { spread = wide }
            // The answer takes the other side of the fold from the words it's about.
            .onChange(of: (reader.about?.midX ?? 0) > half, initial: true) { side = $1 ? .leading : .trailing }
            .onChange(of: fits, initial: true) { self.fits = fits }
            .ignoresSafeArea()
        }
        // The page holds still while you type; only the conversation makes room.
        .ignoresSafeArea(.keyboard)
        .modifier(Typing(height: $keyboard))
        .foregroundStyle(desk.look.ink.color)
        .preferredColorScheme(desk.look.night ? .dark : .light)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true; UserDefaults.standard.set(reader.item.id, forKey: "reading") }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false; Lamp.shared.off() }
        .onChange(of: Accounts.shared.using) { reader.guide.start(reader); Task { await reader.whisper.learn() } }
        .onChange(of: desk.look.light, initial: true) { Lamp.shared.set(desk.look.light) }
        .onChange(of: phase) { was, now in
            now == .active ? Lamp.shared.set(desk.look.light) : Lamp.shared.off()
            // The book can lie open for days, with the phone in your pocket.
            if now == .background { reader.whisper.farewell() } else if now == .active { reader.whisper.welcome(since: reader.item.turned) }
        }
        .over(Binding { reader.talking && !laptop && (fits || !spread) } set: { if !$0, reader.talking { reader.shut() } }, side: side, rest: [.fraction(0.74), .large], live: true) { spread, _ in TalkView(reader: reader, beside: spread, close: reader.shut).modifier(Asides(reader: reader, on: !spread)) }
        .over(Binding { reader.idea } set: { value in
            if value == nil, let entry = reader.idea, !entry.failed { entry.think(in: reader.library) }
            reader.idea = value
        }, side: side, instant: true) { entry, _, close in
            IdeaView(entry: entry, start: true, close: close)
        }
        .modifier(Panels(reader: reader, panel: $panel))
        .modifier(Asides(reader: reader, on: !reader.talking || laptop || spread))
        .statusBarHidden().persistentSystemOverlays(.hidden)
        .focusable().focusEffectDisabled()
        .onKeyPress(.rightArrow) { [weak reader] in Task { await reader?.pages.turn(true) }; return .handled }
        .onKeyPress(.leftArrow) { [weak reader] in Task { await reader?.pages.turn(false) }; return .handled }
    }

    private func close() { reader.close(); UserDefaults.standard.removeObject(forKey: "reading"); dismiss() }

    /// The page: a comfortable line, in the middle of its half of the phone. Both screens set the same line whatever its margins,
    /// so folding the phone doesn't move a single word.
    private func sheet(page: CGSize, edge: EdgeInsets, camera: Double?, inner: Bool, wide: Bool, stacked: Bool) -> Sheet {
        let across = wide ? page.width / 2 : page.width
        // A line much past 34 ems is hard to follow back, so extra width becomes margin.
        let side = max(35.25 * max(desk.look.margin, 0.7) + (wide ? 4.75 : inner ? 14.75 : 0), (across - desk.look.size * 34) / 2)
        let top = (inner ? 48 : camera.map { $0 + 6 } ?? edge.top + 48).rounded(.up), bottom = stacked ? 36 : max(edge.bottom, 14) + (inner ? 32 : 26)
        return Sheet(screen: page, pages: wide ? 2 : 1, left: side, width: across - side * 2, gap: side * 2, top: top, height: page.height - top - bottom, bottom: bottom, clear: inner ? 0 : 66, open: inner && !stacked)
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

/// The page fading out under something laid over its edge.
private struct Shade: View {
    @Environment(Desk.self) private var desk
    let edge: VerticalEdge
    var body: some View {
        let paper = desk.look.paper.color
        LinearGradient(stops: [.init(color: paper, location: 0), .init(color: paper.opacity(0.94), location: 0.55), .init(color: paper.opacity(0), location: 1)], startPoint: edge == .top ? .top : .bottom, endPoint: edge == .top ? .bottom : .top)
    }
}

private struct PageHost: UIViewRepresentable {
    let pages: any Pages, look: Look, sheet: Sheet?         // no sheet until the screen is known
    func makeUIView(context _: Context) -> UIView { pages.host }
    func updateUIView(_: UIView, context _: Context) { if let sheet { Task { pages.arrange(look, sheet) } } }
}
