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
                    Controls(reader: reader, panel: $panel, clear: inner ? 0 : 66, half: sheet.pages == 2 ? seam - 44 : nil, close: { reader.narrator.stop(); reader.companion.voice.stop(); UserDefaults.standard.removeObject(forKey: "reading"); dismiss() })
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
        let outer = max((inner ? 36 : 24) * desk.look.margin, spare), fold = wide ? max(24 + 20 * desk.look.margin, spare) : outer
        let top = inner ? 40 : camera.map { $0 + 6 } ?? edge.top + 24, bottom = (stacked ? 12 : max(edge.bottom, 14)) + 24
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
        .opacity(reader.ready && !reader.chrome && !reader.narrator.on ? 1 : 0).allowsHitTesting(false)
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

// MARK: Panels

struct LookPanel: View {
    @Environment(Desk.self) private var desk
    var body: some View {
        @Bindable var desk = desk
        ScrollView {
            VStack(spacing: 24) {
                HStack(spacing: 12) {
                    ForEach(Look.Stock.allCases, id: \.self) { stock in
                        let there = { var l = desk.look; l.stock = stock; return l }()
                        Button { withAnimation { desk.look.stock = stock } } label: {
                            Text(stock.rawValue).font(.book(16)).foregroundStyle(there.ink.color).frame(maxWidth: .infinity, minHeight: 58)
                                .background(there.paper.color, in: .rect(cornerRadius: 14))
                                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(desk.look.ink.color.opacity(desk.look.stock == stock ? 0.9 : 0.18), lineWidth: desk.look.stock == stock ? 1.5 : 0.5) }
                        }.buttonStyle(.plain)
                    }
                }
                VStack(spacing: 16) {
                    HStack(spacing: 14) {
                        Image(systemName: "sun.min").frame(width: 26).foregroundStyle(desk.look.faint.color)
                        Slider(value: Binding { desk.look.light ?? UIScreen.main.brightness } set: { desk.look.light = $0 }, in: 0.02...1).accessibilityLabel("Light")
                        Button { desk.look.light = nil } label: { Image(systemName: desk.look.light == nil ? "a.circle.fill" : "a.circle").frame(width: 26, height: 44).contentShape(.rect) }.buttonStyle(.plain).accessibilityLabel("Follow iPhone brightness")
                    }
                    row("Warmth", "lightbulb", "lightbulb.fill", $desk.look.warmth, 0...1, 0.05)
                }
                VStack(spacing: 16) {
                    row("Size", "textformat.size.smaller", "textformat.size.larger", $desk.look.size, 13...34, 1)
                    row("Boldness", "a", "bold", $desk.look.boldness, 0...1, 0.1)
                    row("Spacing", "text.justify", "arrow.up.and.down.text.horizontal", $desk.look.lead, 1.2...1.9, 0.05)
                    row("Margins", "rectangle.portrait", "rectangle.portrait.inset.filled", $desk.look.margin, 0.5...2.4, 0.1)
                }
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(Look.Face.allCases, id: \.self) { face in
                            Button { desk.look.face = face } label: {
                                Text(face.rawValue).font(face == .newYork ? .system(size: 17, design: .serif) : .custom(face.name, size: 17)).padding(.horizontal, 16).frame(minHeight: 44)
                                    .overlay { Capsule().strokeBorder(desk.look.ink.color.opacity(desk.look.face == face ? 0.9 : 0.18), lineWidth: desk.look.face == face ? 1.5 : 0.5) }
                            }.buttonStyle(.plain)
                        }
                    }.padding(.horizontal, 24)
                }.scrollIndicators(.hidden).padding(.horizontal, -24)
                VStack(spacing: 10) {
                    Toggle("Justified lines", isOn: $desk.look.justify)
                    Toggle("Sliding page turns", isOn: $desk.look.glide)
                }.font(.book(16))
            }
            .padding(24).padding(.top, 8)
        }
        .foregroundStyle(desk.look.ink.color).tint(desk.look.ink.color)
        .presentationBackground { Leaf() }.presentationDragIndicator(.visible)
    }
    private func row(_ name: String, _ less: String, _ more: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ step: Double) -> some View {
        HStack(spacing: 14) {
            Image(systemName: less).frame(width: 26).foregroundStyle(desk.look.faint.color)
            Slider(value: Binding { value.wrappedValue } set: { v in let s = (v / step).rounded() * step; if s != value.wrappedValue { value.wrappedValue = s } }, in: range).accessibilityLabel(name)
            Image(systemName: more).frame(width: 26).foregroundStyle(desk.look.faint.color)
        }
    }
}

private struct ContentsPanel: View {
    @Environment(Desk.self) private var desk
    @Environment(\.dismiss) private var dismiss
    let reader: Reader
    @State private var words = ""
    private enum Tab: String, CaseIterable { case contents = "Contents", highlights = "Highlights" }
    @State private var tab = Tab.contents

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroll in
                List {
                    if !words.isEmpty {
                        ForEach(reader.find(words), id: \.self) { hit in
                            line { Text(reader.around(hit, 70)).font(.book(15)).lineLimit(3) } go: { await reader.pages.flash(hit) }
                        }
                    } else if tab == .contents {
                        let here = reader.item.headings(at: reader.item.place).last
                        ForEach(reader.item.contents, id: \.self) { h in
                            line { Text(h.title).font(.book(17, h == here ? .bold : .regular)).padding(.leading, CGFloat(h.depth) * 18) } go: { await reader.pages.go(h) }.id(h)
                        }.onAppear { scroll.scrollTo(here, anchor: .center) }
                    } else {
                        if reader.item.marks.isEmpty { Text("Hold a word, then drag to choose a passage.").font(.book(16)).italic().foregroundStyle(desk.look.faint.color).listRowBackground(Color.clear).listRowSeparator(.hidden) }
                        ForEach(reader.item.marks.sorted { ($0.section, $0.start) < ($1.section, $1.start) }) { m in
                            line {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(m.text).font(.book(16)).lineLimit(6)
                                    Text(reader.item.whereabouts(.init(section: m.section, offset: m.start)) + (m.talk ? " · Asked about" : "")).font(.book(13)).foregroundStyle(desk.look.faint.color)
                                }
                            } go: { await reader.pages.flash(.init(section: m.section, start: m.start, end: m.end, text: m.text)) }
                            .swipeActions { Button("Remove", role: .destructive) { reader.unmark(m.id) } }
                        }
                    }
                }
                .listStyle(.plain).scrollContentBackground(.hidden)
            }
            .background { Leaf() }
            .searchable(text: $words, prompt: "Search this book")
            .toolbar {
                ToolbarItem(placement: .principal) { Picker("", selection: $tab) { ForEach(Tab.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented).fixedSize() }
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .foregroundStyle(desk.look.ink.color)
    }

    private func line(@ViewBuilder _ label: () -> some View, go: @escaping () async -> Void) -> some View {
        Button { dismiss(); withAnimation { reader.chrome = false }; Task { await go() } } label: { label().frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect) }
            .buttonStyle(.plain).listRowBackground(Color.clear).listRowSeparatorTint(desk.look.hair.color).padding(.vertical, 4)
    }
}

private struct NoteView: View {
    @Environment(Desk.self) private var desk
    let note: Reader.Note, go: () -> Void
    @State private var height = 160.0
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(note.text).font(.book(17)).lineSpacing(5).textSelection(.enabled)
                if !note.href.isEmpty { Button("Go to note", action: go).font(.book(15)).italic().foregroundStyle(desk.look.faint.color) }
            }
            .padding(26).padding(.top, 8).frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .foregroundStyle(desk.look.ink.color)
        .presentationDetents([.height(min(height + 20, 520)), .large]).presentationBackground { Leaf() }
    }
}

/// Pictures in full colour, with pinch to zoom.
private struct PictureView: View {
    @Environment(\.dismiss) private var dismiss
    let url: URL
    @State private var zoom = 1.0
    @State private var base = 1.0
    @State private var at = CGSize.zero
    @State private var from = CGSize.zero
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let image = UIImage(contentsOfFile: url.path(percentEncoded: false)) {
                Image(uiImage: image).resizable().scaledToFit().background(.white).scaleEffect(zoom).offset(at)
                    .gesture(MagnifyGesture().onChanged { zoom = max(1, base * $0.magnification) }.onEnded { _ in base = zoom; if zoom == 1 { withAnimation { at = .zero; from = .zero } } })
                    .simultaneousGesture(DragGesture().onChanged { if zoom > 1 { at = CGSize(width: from.width + $0.translation.width, height: from.height + $0.translation.height) } }.onEnded { d in
                        if zoom > 1 { from = at } else if abs(d.translation.height) > 80 { dismiss() }
                    })
            }
        }
        .onTapGesture { dismiss() }
    }
}
