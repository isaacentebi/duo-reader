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
            let beside = inner && (reader.talking || laptop)
            let seam = wide ? size.width / 2 : (fold.map { $0.midY + edge.top } ?? size.height * 0.56)
            let page = CGSize(width: beside && wide ? seam : size.width, height: beside && !wide ? seam : size.height)
            // The outer camera sits in a corner. The running head shares its line, so the text can have the full width below.
            let camera = geo.reservedRegions(kind: .occlusion).map { $0.frame.offsetBy(dx: edge.leading, dy: edge.top) }.filter { $0.minY < 60 }.map(\.maxY).min()
            let sheet = sheet(page: page, edge: edge, camera: camera, inner: inner, wide: wide, spread: wide && !beside, stacked: beside && !wide)

            ZStack(alignment: .topLeading) {
                Paper()
                PageHost(pages: reader.pages, look: desk.look, sheet: sheet)
                    .frame(width: page.width, height: page.height)
                    .opacity(reader.ready && reader.plate == nil ? 1 : 0).animation(Motion.settle, value: reader.ready)
                margins(sheet, page: page)
                if wide { Gutter().frame(width: size.width, height: size.height) }
                if let plate = reader.plate {
                    Group { if plate == .title { TitlePlate(item: reader.item, spread: sheet.pages == 2) } else { EndPlate(item: reader.item) } }
                        .frame(width: page.width, height: page.height).contentShape(.rect)
                        .onTapGesture { withAnimation(Motion.carry) { reader.plate = nil } }
                        .gesture(DragGesture(minimumDistance: 20).onEnded { _ in withAnimation(Motion.carry) { reader.plate = nil } })
                        .overlay(alignment: .topLeading) { IconButton("Library", "chevron.backward", quiet: true, action: close).padding(.leading, sheet.left - 16).frame(height: sheet.top) }
                        .transition(.opacity)
                }
                if let chosen = reader.chosen, reader.held == nil {
                    ChoiceBar(reader: reader).modifier(Beside(spot: chosen, page: page, above: true)).transition(.opacity.combined(with: .scale(scale: 0.95)))
                }
                if let held = reader.held {
                    MarkSlip(reader: reader, held: held).id(held.mark.id)
                        .modifier(Beside(spot: held.at, page: CGSize(width: page.width, height: page.height - keyboard)))
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: held.at.midY < page.height * 0.5 ? .top : .bottom)))
                }
                if beside {
                    TalkView(reader: reader, closable: !laptop)
                        .padding(wide ? .trailing : [], edge.trailing)
                        .padding(.bottom, keyboard > 0 ? keyboard : wide ? 0 : edge.bottom)
                        .padding(wide ? .top : [], wide ? edge.top : 0)
                        .frame(width: wide ? size.width - seam : size.width, height: wide ? size.height : size.height - seam)
                        .offset(x: wide ? seam : 0, y: wide ? 0 : seam)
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
        .sheet(item: $reader.term) { Meaning(term: $0.id).ignoresSafeArea().presentationDetents([.medium, .large]) }
        .fullScreenCover(item: $reader.picture) { PictureView(url: $0.id) }
        .focusable().focusEffectDisabled()
        .onKeyPress(.rightArrow) { Task { await reader.pages.turn(true) }; return .handled }
        .onKeyPress(.leftArrow) { Task { await reader.pages.turn(false) }; return .handled }
    }

    private func close() { reader.close(); UserDefaults.standard.removeObject(forKey: "reading"); dismiss() }

    @ViewBuilder private func margins(_ sheet: Sheet, page: CGSize) -> some View {
        let quiet = reader.ready && reader.plate == nil && !reader.turning && !reader.chrome
        ZStack {
            Head(reader: reader, sheet: sheet).opacity(quiet ? 1 : 0)
            TopControls(reader: reader, sheet: sheet, panel: $panel, close: close).opacity(reader.chrome ? 1 : 0).allowsHitTesting(reader.chrome)
        }
        .frame(width: page.width, height: sheet.top)
        ZStack {
            Foot(reader: reader, sheet: sheet).opacity(quiet && !reader.narrator.on ? 1 : 0)
            BottomControls(reader: reader, sheet: sheet).opacity(reader.chrome ? 1 : 0).allowsHitTesting(reader.chrome)
            if reader.narrator.on, !reader.chrome { NarratorBar(reader: reader).transition(.opacity) }
        }
        .frame(width: page.width, height: sheet.bottom).offset(y: page.height - sheet.bottom)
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
                     top: top, height: page.height - top - bottom, bottom: bottom, clear: inner ? 0 : 66, matte: inner)
    }
}

/// Puts a slip just under a passage, or just over it when there's no room below.
private struct Beside: ViewModifier {
    let spot: CGRect, page: CGSize
    var above = false               // prefer to sit over it
    @State private var size = CGSize(width: 332, height: 130)
    func body(content: Content) -> some View {
        let over = spot.minY - 14 - size.height > 8, under = spot.maxY + 16 + size.height < page.height - 12
        let below = above ? !over && under : under
        content.onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .position(x: min(max(spot.midX, size.width / 2 + 14), page.width - size.width / 2 - 14),
                      y: below ? spot.maxY + 16 + size.height / 2 : over ? spot.minY - 14 - size.height / 2 : page.height - size.height / 2 - 14)
    }
}

private struct PageHost: UIViewRepresentable {
    let pages: any Pages, look: Look, sheet: Sheet
    func makeUIView(context _: Context) -> UIView { pages.view }
    func updateUIView(_: UIView, context _: Context) { Task { pages.arrange(look, sheet) } }
}

/// The dip where two pages meet. It deepens, with your hands, as you close the phone.
private struct Gutter: View {
    @Environment(Desk.self) private var desk
    @State private var bend = 0.0
    var body: some View {
        let dark = (desk.look.night ? Color.white : Color(red: 0.2, green: 0.14, blue: 0.06)).opacity((desk.look.night ? 0.03 : 0.055) + 0.13 * bend)
        LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: dark.opacity(0.35), location: 0.34), .init(color: dark, location: 0.5), .init(color: dark.opacity(0.35), location: 0.66), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing)
            .frame(width: 64 + 56 * bend).frame(maxWidth: .infinity).allowsHitTesting(false)
            .onHingeChange { _, now in bend = now.hinge.map { $0.status == .partiallyOpen ? 1 - min(1, abs($0.angle.degrees) / 180) : 0 } ?? 0 }
    }
}
