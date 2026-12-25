import SwiftUI

struct ReaderScreen: View {
    @Environment(Desk.self) private var desk
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var width
    @Bindable var reader: Reader
    @State private var panel: Panel?
    @State private var bend = 0.0
    @State private var matte = false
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
            let beside = inner && (reader.talking || laptop)
            let seam = wide ? size.width / 2 : (fold.map { $0.midY + edge.top } ?? size.height * 0.56)
            let page = CGSize(width: beside && wide ? seam : size.width, height: beside && !wide ? seam : size.height)
            // The outer camera sits in a corner. The running head shares its line, so the text can have the full width below.
            let camera = geo.reservedRegions(kind: .occlusion).map { $0.frame.offsetBy(dx: edge.leading, dy: edge.top) }.filter { $0.minY < 60 }.map(\.maxY).min()
            let sheet = sheet(page: page, edge: edge, camera: camera, inner: inner, wide: wide, spread: wide && !beside, stacked: beside && !wide)

            ZStack(alignment: .topLeading) {
                Paper().background { ScreenReader(matte: $matte) }
                PageHost(pages: reader.pages, look: desk.look, sheet: sheet)
                    .frame(width: page.width, height: page.height)
                    .opacity(reader.ready ? 1 : 0)
                if let camera, !inner {
                    Text(reader.chapter).font(.book(13)).italic().lineLimit(1).foregroundStyle(desk.look.faint.color)
                        .padding(.leading, sheet.left).padding(.trailing, 100).frame(width: page.width, height: camera + 8, alignment: .leading)
                        .opacity(reader.ready && !reader.chrome ? 1 : 0).allowsHitTesting(false)
                }
                Footer(reader: reader, sheet: sheet)
                    .frame(width: page.width, height: page.height, alignment: .bottom)
                if wide { Gutter(bend: bend).frame(width: size.width, height: size.height) }
                if beside {
                    TalkView(reader: reader, closable: !laptop)
                        .padding(wide ? .trailing : [], edge.trailing)
                        .padding(.bottom, keyboard > 0 ? keyboard : wide ? 0 : edge.bottom)
                        .padding(wide ? .top : [], wide ? edge.top : 0)
                        .frame(width: wide ? size.width - seam : size.width, height: wide ? size.height : size.height - seam)
                        .offset(x: wide ? seam : 0, y: wide ? 0 : seam)
                        .transition(.opacity)
                }
                if reader.chrome || reader.narrator.on {
                    Controls(reader: reader, panel: $panel, clear: inner ? 0 : 66, half: sheet.pages == 2 ? seam - 44 : nil, close: { reader.close(); UserDefaults.standard.removeObject(forKey: "reading"); dismiss() })
                        .padding(.top, max(edge.top, 12)).padding(.bottom, max(edge.bottom - 8, 14)).padding(.horizontal, 16)
                        .frame(width: page.width, height: page.height)
                        .transition(.opacity)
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
        .onHingeChange { _, now in
            guard let hinge = now.hinge else { return bend = 0 }
            withAnimation(.smooth) { bend = hinge.status == .partiallyOpen ? 1 - min(1, abs(hinge.angle.degrees) / 180) : 0 }
        }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true; UserDefaults.standard.set(reader.item.id, forKey: "reading") }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false; Lamp.shared.off() }
        .onChange(of: desk.look.light, initial: true) { Lamp.shared.set(desk.look.light) }
        .onChange(of: phase) { phase == .active ? Lamp.shared.set(desk.look.light) : Lamp.shared.off() }
        .sheet(item: $panel) { which in
            switch which {
            case .look: LookPanel().ignoresSafeArea(.container, edges: .horizontal).statusBarHidden().presentationDetents([.medium, .large]).presentationBackgroundInteraction(.enabled(upThrough: .medium))
            case .contents: ContentsPanel(reader: reader).statusBarHidden()
            }
        }
        .sheet(isPresented: Binding { reader.talking && width != .regular } set: { on in
            // Opening the phone takes this sheet away too, but then the conversation moves to the facing page.
            if (reader.pages.view.window?.windowScene?.screen.bounds.width ?? 0) < 600 { reader.talking = on }
        }) {
            TalkView(reader: reader, closable: true).ignoresSafeArea(.container, edges: .horizontal).statusBarHidden().presentationDetents([.medium, .large]).presentationBackground { Leaf() }.environment(desk)
                .presentationBackgroundInteraction(.enabled(upThrough: .medium)).presentationContentInteraction(.scrolls)
        }
        .sheet(item: $reader.note) { note in
            NoteView(note: note) { reader.note = nil; if let web = reader.pages as? WebPages { Task { await web.follow(note.href) } } }
        }
        .fullScreenCover(item: $reader.picture) { PictureView(url: $0.id) }
        .confirmationDialog(reader.companion.marked?.text.prefix(120).description ?? "", isPresented: Binding { reader.companion.marked != nil } set: { if !$0 { reader.companion.marked = nil } }, titleVisibility: .visible, presenting: reader.companion.marked) { mark in
            Button("Ask about this") { reader.unmark(mark.id); reader.act(.ask, on: .init(section: mark.section, start: mark.start, end: mark.end, text: mark.text)) }
            Button("Copy") { UIPasteboard.general.string = mark.text }
            Button("Remove highlight", role: .destructive) { reader.unmark(mark.id) }
        }
        .focusable().focusEffectDisabled()
        .onKeyPress(.rightArrow) { Task { await reader.pages.turn(true) }; return .handled }
        .onKeyPress(.leftArrow) { Task { await reader.pages.turn(false) }; return .handled }
    }

    /// The page: a comfortable line length, clear of the camera on the outer screen and of the curve at the fold inside.
    private func sheet(page: CGSize, edge: EdgeInsets, camera: CGFloat?, inner: Bool, wide: Bool, spread: Bool, stacked: Bool) -> Sheet {
        let across = spread ? page.width / 2 : page.width
        // A line much past 34 ems is hard to follow back, so extra width becomes margin.
        let spare = max(0, across - desk.look.size * 34) / 2
        // Both screens set the same line, 395.5 points, so folding the phone doesn't move a single word. Inside, the two
        // margins at the fold read as one, which is what makes two columns an open book.
        let outer = max((inner ? 50 : 35.25) * desk.look.margin, spare), fold = wide ? max(29.5 * desk.look.margin, 24, spare) : outer
        let top = inner ? 48 : camera.map { $0 + 6 } ?? edge.top + 24, bottom = stacked ? 36 : max(edge.bottom, 14) + (inner ? 32 : 26)
        return Sheet(pages: spread ? 2 : 1, left: outer, width: across - outer - fold, gap: wide ? fold * 2 : outer * 2 + 12,
                     top: top, height: page.height - top - bottom, bottom: bottom, matte: matte)
    }
}

private struct PageHost: UIViewRepresentable {
    let pages: any Pages, look: Look, sheet: Sheet
    func makeUIView(context _: Context) -> UIView { pages.view }
    func updateUIView(_: UIView, context _: Context) { Task { pages.arrange(look, sheet) } }
}

/// The dip where two pages meet. It deepens as you close the phone.
private struct Gutter: View {
    @Environment(Desk.self) private var desk
    let bend: Double
    var body: some View {
        let dark = (desk.look.night ? Color.white : .black).opacity(0.035 + 0.13 * bend)
        LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: dark, location: 0.5), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing)
            .frame(width: 56 + 50 * bend).frame(maxWidth: .infinity).allowsHitTesting(false)
    }
}

private struct Footer: View {
    @Environment(Desk.self) private var desk
    let reader: Reader, sheet: Sheet
    var body: some View {
        HStack(spacing: 0) {
            Text(reader.item.kind == .pdf ? "\(reader.col + 1) of \(reader.cols)" : "\(reader.minutesLeft) min left\(reader.item.kind == .book ? " in chapter" : "")")
            Spacer()
            Text("\(Int(reader.item.progress * 100))%")
        }
        .frame(width: Double(sheet.pages) * sheet.width + Double(sheet.pages - 1) * sheet.gap)
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(.book(12)).foregroundStyle(desk.look.faint.color).monospacedDigit()
        .padding(.leading, sheet.left).padding(.bottom, max(6, sheet.bottom - 30))
        .opacity(reader.ready && !reader.chrome && !reader.narrator.on && !reader.turning ? 1 : 0).allowsHitTesting(false)
    }
}

/// Appears when you tap the middle of the page.
private struct Controls: View {
    @Environment(Desk.self) private var desk
    let reader: Reader
    @Binding var panel: ReaderScreen.Panel?
    let clear: CGFloat              // room for the outer camera
    let half: CGFloat?              // on a spread, controls keep to one page, off the fold
    let close: () -> Void
    @State private var spot: Double?

    var body: some View {
        VStack {
            if reader.chrome {
                HStack(spacing: 10) {
                    icon("Library", "chevron.backward", close)
                    Spacer()
                    HStack(spacing: 2) {
                        icon("Contents", "list.bullet", plain: true) { panel = .contents }
                        icon("Text", "textformat", plain: true) { panel = .look; withAnimation { reader.chrome = false } }
                        icon("Read aloud", "headphones", plain: true) { reader.narrator.toggle(); withAnimation { reader.chrome = false } }
                        icon("Talk", "bubble.left.and.text.bubble.right", plain: true) { reader.open() }
                    }
                    .padding(.horizontal, 4).glassEffect(.regular.interactive(), in: .capsule)
                }
                .padding(.trailing, clear)
            }
            Spacer()
            if reader.narrator.on {
                HStack(spacing: 4) {
                    icon(reader.narrator.paused ? "Play" : "Pause", reader.narrator.paused ? "play.fill" : "pause.fill", plain: true) { reader.narrator.toggle() }
                    Button("\(reader.narrator.speed.formatted())×") { reader.narrator.speed = [1: 1.25, 1.25: 1.5, 1.5: 2, 2: 0.75, 0.75: 1][reader.narrator.speed] ?? 1 }.font(.book(15)).frame(minWidth: 48, minHeight: 44).accessibilityLabel("Speed")
                    icon("Stop", "xmark", plain: true) { reader.narrator.stop() }
                }
                .padding(.horizontal, 6).glassEffect(.regular.interactive(), in: .capsule)
                .frame(maxWidth: half ?? .infinity).frame(maxWidth: .infinity, alignment: half == nil ? .center : .trailing)
            }
            if reader.chrome {
                VStack(spacing: 6) {
                    HStack { Text(reader.chapter).lineLimit(1); Spacer(); Text(Date.now, style: .time).foregroundStyle(desk.look.faint.color) }.font(.book(14))
                    HStack(spacing: 14) {
                        Slider(value: Binding { spot ?? reader.item.progress } set: { spot = $0 }) { editing in
                            if !editing, let to = spot { Task { await reader.scrub(to: to); spot = nil } }
                        }
                        .accessibilityLabel("Place in book")
                        Text("\(Int((spot ?? reader.item.progress) * 100))%").font(.book(14)).monospacedDigit().frame(width: 40, alignment: .trailing)
                    }
                }
                .padding(.horizontal, 20).padding(.vertical, 12).frame(maxWidth: half ?? 520).glassEffect(.regular, in: .rect(cornerRadius: 26))
                .frame(maxWidth: .infinity, alignment: half == nil ? .center : .trailing)
            }
        }
    }

    private func icon(_ name: String, _ symbol: String, plain: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 17, weight: .medium)).frame(width: 46, height: 46).contentShape(.rect) }
            .buttonStyle(.plain).accessibilityLabel(name)
            .modifier(Lens(on: !plain))
    }
    private func icon(_ name: String, _ symbol: String, _ action: @escaping () -> Void) -> some View { icon(name, symbol, plain: false, action) }
    private struct Lens: ViewModifier { let on: Bool; func body(content: Content) -> some View { if on { content.glassEffect(.regular.interactive(), in: .circle) } else { content } } }
}
