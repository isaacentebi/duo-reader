import SwiftUI
import UniformTypeIdentifiers

/// Holds the open book. SwiftUI keeps old copies of a view about, and a book held by the view itself would stay in memory with them.
@Observable private final class Table { var reader: Reader? }

struct LibraryView: View {
    @Environment(Library.self) private var library
    @Environment(Desk.self) private var desk
    @Environment(Commonplace.self) private var commonplace
    @Environment(\.horizontalSizeClass) private var width
    @State private var table = Table()
    private var reader: Reader? { get { table.reader } nonmutating set { table.reader = newValue } }
    @State private var next: Item?          // waiting for the open book to be put down
    @State private var adding = false
    @State private var settings = false
    @State private var choosing = false
    @State private var dropping = false
    @State private var held: Item?
    @State private var ledge = 0.0          // how far down the page the shelf begins
    @Namespace private var shelf

    /// What you're in the middle of: the last thing you had open and didn't finish. Failing that, whatever has waited longest.
    private var now: Item? {
        let items = library.shelf.items, open = items.filter { $0.opened != nil }.sorted { $0.opened! > $1.opened! }
        return open.first { $0.progress < 1 } ?? items.filter { $0.opened == nil }.min { $0.added < $1.added } ?? open.first
    }

    var body: some View {
        GeometryReader { geo in
            let page = Leaflet(geo, inner: width == .regular), now = now
            ZStack(alignment: .topLeading) {
                Paper()
                if page.spread {
                    // Open like a book: what you're in the middle of on the left, everything else on the right.
                    left(now, page).frame(width: page.measure, height: page.size.height).padding(.leading, page.outer)
                    right(now, page).frame(width: page.across, height: page.size.height).offset(x: page.across)
                    Gutter().frame(width: page.size.width, height: page.size.height)
                } else {
                    right(now, page).frame(width: page.across, height: page.size.height)
                }
                if adding {
                    Color.clear.contentShape(.rect).onTapGesture { add(false) }.accessibilityHidden(true)
                    AddSlip(choose: { choosing = true }, done: { add(false) }).frame(width: 330).modifier(Slip())
                        .padding(.top, page.strip).padding(.trailing, page.outer - 14).frame(width: page.size.width, alignment: .trailing)
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .topTrailing)))
                }
                if held != nil {
                    Color.clear.contentShape(.rect).onTapGesture { hold(nil) }.gesture(DragGesture(minimumDistance: 4).onChanged { _ in hold(nil) }).accessibilityHidden(true)
                }
            }
            .overlayPreferenceValue(Spot.self) { spot in
                GeometryReader { g in
                    if let held, let spot {
                        // It keeps to its own page, off the fold.
                        let side = page.spread && g[spot].midX > page.across ? page.across : 0
                        HeldSlip(item: held, drop: { hold(nil) }).id(held.id)
                            .modifier(Beside(spot: g[spot].offsetBy(dx: -side, dy: 0), page: CGSize(width: page.across, height: page.size.height)))
                            .frame(width: page.across, height: page.size.height).offset(x: side)
                            .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    }
                }
            }
            .ignoresSafeArea()
        }
        .ignoresSafeArea(.keyboard)
        .foregroundStyle(desk.look.ink.color)
        .statusBarHidden().persistentSystemOverlays(.hidden)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.epub, .pdf], allowsMultipleSelection: true) { r in
            let files = (try? r.get()) ?? []
            if !files.isEmpty { add(false) }
            for url in files { Task { await library.add(file: url) } }
        }
        .onDrop(of: [.epub, .pdf, .url, .plainText], isTargeted: Binding { dropping } set: { on in withAnimation(Motion.settle) { dropping = on } }) { library.take($0) }
        .over($settings) { SettingsView(close: $0) }
        .fullScreenCover(item: Binding { reader } set: { if $0 == nil { put() } }, onDismiss: { WebPages.rest(); commonplace.weaveIfNeeded(); if let item = next { next = nil; open(item) } }) { reader in
            ReaderScreen(reader: reader).navigationTransition(.zoom(sourceID: reader.id, in: shelf))
        }
        .onAppear {
            // Come back to the page you left, like picking a book up again.
            guard reader == nil, let item = UserDefaults.standard.string(forKey: "reading").flatMap(library.item) else { return }
            var still = Transaction(); still.disablesAnimations = true
            withTransaction(still) { open(item) }
        }
        .onChange(of: library.arrived) { if let item = library.arrived { library.arrived = nil; open(item) } }
        .onOpenURL { url in if url.scheme == "folio", url.host() == "open" { (library.item(url.lastPathComponent) ?? now).map { open($0) } } }
    }

    private func add(_ on: Bool) { withAnimation(on ? Motion.settle : Motion.touch) { adding = on } }

    private func hold(_ item: Item?) {
        if item != nil { Feel.mark() }
        withAnimation(item == nil ? Motion.touch : Motion.settle) { held = item }
    }

    private func open(_ item: Item, at heading: Item.Heading? = nil) {
        if let reader {
            // One book at a time: this one is put down before the other is picked up.
            if reader.id != item.id { next = item; put() }
            return
        }
        guard var item = library.item(item.id) else { return }
        if let heading { item.place = .init(section: heading.section, offset: heading.offset) }
        library.reading = true
        let book = Reader(item, library: library)
        book.ties = commonplace.ties(in: item)
        reader = book
        // Before a book has been opened once, a heading partway through a file is only known by its anchor.
        if let heading, heading.anchor != nil, heading.offset == 0, item.opened == nil {
            Task { while !book.ready { try? await Task.sleep(for: .milliseconds(60)) }; await book.pages.go(heading) }
        }
    }

    /// The book goes back on the shelf while the page still covers it, so the page shrinks to where the book now belongs.
    private func put() {
        // Swiped away or closed by the button, it's the same.
        reader?.close()
        UserDefaults.standard.removeObject(forKey: "reading")
        library.reading = false
        reader = nil
    }

    // MARK: The pages

    /// A title page: the cover, what it's called, who wrote it, and where you are.
    private func left(_ now: Item?, _ page: Leaflet) -> some View {
        VStack(spacing: 0) {
            if let now {
                if now.printed {
                    volume(now) { Cover(item: now) }.frame(width: page.plate, height: page.plate * 1.5).padding(.bottom, 22)
                    title(now, page.measure)
                } else {
                    Spacer().frame(height: 96)
                    volume(now) { title(now, page.measure).frame(maxWidth: .infinity).padding(.vertical, Gap.room) }
                }
                Spacer(minLength: Gap.near)
                Standing(item: now, centred: true) { open(now) }
            } else if library.shelf.arriving.isEmpty {
                Spacer().frame(height: 96)
                empty
                Spacer()
            }
        }
        .padding(.top, page.first).padding(.bottom, page.bottom)
    }

    /// Large and quiet. A name leans, a title stands.
    private func title(_ item: Item, _ measure: Double) -> some View {
        VStack(spacing: item.printed ? 2 : Gap.step) {
            if !item.printed, !item.writers.isEmpty { Text(item.writers).font(.book(22, italic: true)) }
            ViewThatFits(in: .horizontal) {
                if item.printed { Text(item.title).font(.display).lineLimit(1).fixedSize() }
                Text(Setting.even(item.title, measure / (item.printed ? 28 : 35))).font(item.printed ? .title : .display).lineHeight(.multiple(factor: 1.04)).lineLimit(item.printed ? 2 : 7)
            }
            if item.printed, !item.writers.isEmpty { Text(item.writers).font(.book(20, italic: true)).lineLimit(1) }
            if !item.printed, !item.source.isEmpty { Heading(item.source).padding(.top, Gap.hair) }
        }.multilineTextAlignment(.center)
    }

    private var empty: some View {
        VStack(spacing: Gap.step) {
            Text("Nothing to read yet").font(.display)
            Text("Share an article from Safari, open a book\nfrom Files, or paste a link.").font(.book(20, italic: true)).foregroundStyle(desk.look.faint.color)
        }.multilineTextAlignment(.center).frame(maxWidth: .infinity)
    }

    /// On one page, the book you're reading heads the shelf.
    @ViewBuilder private func top(_ now: Item, _ page: Leaflet) -> some View {
        let half = (page.measure - page.gap) / 2
        if now.printed {
            HStack(spacing: page.gap) {
                volume(now) { Cover(item: now) }.frame(width: half)
                VStack(alignment: .leading, spacing: 6) {
                    Text(now.title).font(half > 230 ? .display : .title).lineHeight(.multiple(factor: 1.02)).lineLimit(5).padding(.top, half > 230 ? -6 : -5)
                    Text(now.writers).font(.book(half > 230 ? 20 : 18, italic: true))
                    Spacer()
                    Standing(item: now) { open(now) }
                }.frame(width: half, height: half * 1.5, alignment: .topLeading)
            }
        } else {
            VStack(spacing: Gap.wide) {
                volume(now) { title(now, page.measure).frame(maxWidth: .infinity) }.padding(.top, Gap.wide)
                Standing(item: now, centred: true) { open(now) }
            }
        }
    }

    private func right(_ now: Item?, _ page: Leaflet) -> some View {
        let here = library.shelf, rest = here.items.filter { $0.id != now?.id }, alone = rest.isEmpty && here.arriving.isEmpty && !dropping
        let bare = now == nil && here.arriving.isEmpty
        return ScrollView {
            VStack(alignment: .leading, spacing: Gap.page) {
                if bare {
                    if !page.spread { empty.padding(.top, Gap.page) }
                    AddSlip(choose: { choosing = true }, done: {}).frame(width: 330).modifier(Slip()).frame(maxWidth: .infinity).padding(.top, page.spread ? 92 : 0)
                }
                if !page.spread, let now { top(now, page) }
                ForEach(here.arriving.filter { $0.trouble != nil }) { Trouble(arrival: $0).transition(.opacity) }
                if alone, let now, !now.chapters.isEmpty {
                    VStack(alignment: .leading, spacing: Gap.room) {
                        if !page.spread { Heading("Contents") }
                        Chapters(item: now) { open(now, at: $0) }.padding(.top, -11)
                    }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(page.cover), spacing: page.gap, alignment: .bottom), count: page.columns), alignment: .leading, spacing: page.row) {
                    if !commonplace.passages.isEmpty { CommonplaceDoor() }
                    if dropping { Jacket(stock: .book, look: desk.look).transition(.opacity) }
                    ForEach(volumes(rest)) { v in
                        switch v {
                        case .coming(let a, _): Coming(arrival: a)
                        case .here(let item, _): volume(item) { Cover(item: item, shelf: true) }
                        }
                    }
                }
                .onGeometryChange(for: Double.self) { $0.frame(in: .named("page")).minY } action: { ledge = $0 }
            }
            .coordinateSpace(.named("page"))
            .padding(.top, page.first - page.strip).padding(.bottom, page.below).padding(.leading, page.spread ? page.inner : page.outer).padding(.trailing, page.outer)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.hidden).scrollTargetBehavior(Rows(ledge: ledge, pitch: page.pitch, free: alone))
        .padding(.top, page.strip)
        .overlay(alignment: .top) {
            HStack(spacing: Gap.room) {
                Heading(page.spread && alone && now != nil ? "Contents" : "Library")
                Spacer()
                if !bare { Word("Add") { add(!adding) } }
                Word("Settings") { settings = true }
            }
            .frame(height: page.strip)
            .padding(.leading, page.spread ? page.inner : page.outer).padding(.trailing, max(page.outer, page.camera))
        }
    }

    private enum Volume: Identifiable {
        case coming(Arrival, String), here(Item, String)
        var id: String { switch self { case .coming(_, let id), .here(_, let id): id } }
    }
    private func volumes(_ items: [Item]) -> [Volume] {
        library.shelf.arriving.filter { $0.trouble == nil }.map { .coming($0, $0.id) } + items.map { .here($0, library.place($0)) }
    }

    /// Something you can open. The page grows out of it and goes back into it. Hold it to share it or let it go.
    private func volume(_ item: Item, @ViewBuilder _ face: () -> some View) -> some View {
        Button { if held == nil { open(item) } } label: { face().contentShape(.rect) }
            .buttonStyle(Press())
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.38).onEnded { _ in hold(item) })
            .matchedTransitionSource(id: item.id, in: shelf) { $0.background(.clear).clipShape(.rect(cornerRadius: 0)) }
            .anchorPreference(key: Spot.self, value: .bounds) { held?.id == item.id ? $0 : nil }
            .accessibilityLabel([item.title, item.writers].filter { !$0.isEmpty }.joined(separator: ", "))
            .accessibilityAction(named: "Delete") { hold(item) }
    }
    /// Where the cover you're holding is.
    private struct Spot: PreferenceKey {
        static var defaultValue: Anchor<CGRect>? { nil }
        static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
    }
}

/// The measure of a library page. It's the reader's own page, so nothing shifts sideways when a book opens, and the outer
/// screen carries the same column as the right-hand page inside.
private struct Leaflet {
    let size: CGSize, spread: Bool, across: Double, outer: Double, inner: Double, camera: Double
    /// The line at the head of the page, and what slides away beneath it.
    let strip: Double
    let gap = 27.0, row = 22.0, bottom = 52.0
    init(_ geo: GeometryProxy, inner big: Bool) {
        let edge = geo.safeAreaInsets
        size = CGSize(width: geo.size.width + edge.leading + edge.trailing, height: geo.size.height + edge.top + edge.bottom)
        spread = big && size.width > size.height
        across = spread ? size.width / 2 : size.width
        outer = big ? 50 : 35.25
        inner = spread ? 29.5 : outer
        let hole = geo.reservedRegions(kind: .occlusion).map { $0.frame.offsetBy(dx: edge.leading, dy: edge.top) }.filter { $0.minY < 60 }.first
        strip = big ? 48 : hole.map { $0.maxY + 6 } ?? max(48, edge.top + 24)
        camera = big ? 0 : hole.map { [size] in size.width - $0.minX + 12 } ?? 0
    }
    var measure: Double { across - outer - inner }
    /// Three rows of covers fill a page of the open spread, with the next just showing.
    var columns: Int { max(3, Int((measure + gap) / 140)) }
    var cover: Double { (measure - gap * Double(columns - 1)) / Double(columns) }
    var plate: Double { 208 }
    /// Where the first row of covers begins.
    var first: Double { strip + 14 }
    /// From one row to the next, and the room below the last so that it, too, comes to rest on the line.
    var pitch: Double { cover * 1.5 + row }
    var below: Double { let room = size.height - first + row; return room - (room / pitch).rounded(.down) * pitch + row }
}

/// The shelf always stops on a whole row, so the page is composed wherever you leave it.
private struct Rows: ScrollTargetBehavior {
    let ledge: Double, pitch: Double, free: Bool
    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        let y = target.rect.minY, end = context.contentSize.height - context.containerSize.height
        if y < ledge { if !free { target.rect.origin.y = y < ledge / 2 ? 0 : min(ledge, end) } }
        else if y < end { target.rect.origin.y = min(ledge + ((y - ledge) / pitch).rounded() * pitch, end) }
    }
}

/// A word you can tap, set like a running head.
private struct Word: View {
    let word: String, go: () -> Void
    init(_ word: String, go: @escaping () -> Void) { self.word = word; self.go = go }
    var body: some View { Button(action: go) { Text(word).font(.label).tracking(1.2).frame(minHeight: 44).contentShape(.rect) }.buttonStyle(Press()) }
}

private extension String {
    /// "I: Loomings" is how a file says it. A page puts a point between them.
    var pointed: String { replacing(/^([IVXLC]+|\d+)[:.]\s+/) { "\($0.1) · " } }
}

/// Where you are, and the way back in.
private struct Standing: View {
    @Environment(Desk.self) private var desk
    let item: Item
    var centred = false
    let go: () -> Void
    var body: some View {
        let begun = item.opened != nil, chapter = item.chapter(at: item.place)
        VStack(alignment: centred ? .center : .leading, spacing: 0) {
            if begun, chapter != item.title { Text(chapter.pointed).font(.small).lineLimit(centred ? 1 : 3) }
            Text(item.standing).font(.fine).foregroundStyle(desk.look.faint.color)
            InkButton(begun ? "Continue" : "Begin", action: go).fixedSize().padding(.top, Gap.step)
        }
    }
}

/// A printed contents page: the page number follows the title, an em away.
private struct Chapters: View {
    @Environment(Desk.self) private var desk
    let item: Item, go: (Item.Heading) -> Void
    @State private var counted: Reader.Numbers?
    init(item: Item, go: @escaping (Item.Heading) -> Void) { self.item = item; self.go = go; _counted = State(initialValue: item.counted) }
    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(item.chapters, id: \.self) { h in
                Button { go(h) } label: {
                    Text("\(Text(h.title.pointed))\u{2003}\(Text(item.page(of: h, counted).map { "\($0)" } ?? "").foregroundStyle(desk.look.faint.color))")
                        .font(.text).multilineTextAlignment(.leading).padding(.leading, Double(h.depth) * Gap.room).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                }.buttonStyle(Press())
            }
        }
        .onChange(of: item) { counted = item.counted }
    }
}

/// A cover still being made. Its rules go down one by one, and when the thing arrives it becomes the finished cover.
private struct Coming: View {
    @Environment(Desk.self) private var desk
    let arrival: Arrival
    @State private var ruled = 1.0
    var body: some View {
        Jacket(title: arrival.name, stock: .book, look: desk.look, ruled: ruled)
            .overlay { Rectangle().strokeBorder(desk.look.ink.color.opacity(0.2), lineWidth: 0.5) }
            .onAppear { withAnimation(.timingCurve(0.2, 0.5, 0.4, 1, duration: 9)) { ruled = 8 } }
            .accessibilityElement().accessibilityLabel("Adding \(arrival.name)")
    }
}

/// Something that didn't arrive: what happened, and what you can do about it.
private struct Trouble: View {
    @Environment(Library.self) private var library
    @Environment(Desk.self) private var desk
    let arrival: Arrival
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(arrival.trouble ?? "").font(.text)
            Text(arrival.link?.absoluteString.replacing(/^https?:\/\/(www\.)?/, with: "") ?? arrival.name).font(.book(16, italic: true)).foregroundStyle(desk.look.faint.color).lineLimit(1).truncationMode(.middle).padding(.top, 2)
            HStack(spacing: Gap.room) {
                if let link = arrival.link { Word("Try again") { Task { await library.add(link: link, note: arrival.note) } } }
                Word("Dismiss") { library.forget(arrival) }
            }
        }
    }
}

/// Hold a cover and this rises beside it.
private struct HeldSlip: View {
    @Environment(Library.self) private var library
    @Environment(Desk.self) private var desk
    let item: Item, drop: () -> Void
    @State private var sure = false
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if sure || item.link == nil {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Delete this \(item.kind == .article ? "article" : item.isPaper ? "paper" : "book")?")
                    if !item.marks.isEmpty { Text("Your highlights are kept.").foregroundStyle(desk.look.faint.color) }
                }.font(.small).padding(.horizontal, 20).padding(.top, 13).padding(.bottom, 9)
                Rule().padding(.horizontal, 20)
                HStack(spacing: 0) {
                    act("Delete") { drop(); withAnimation(Motion.settle) { library.remove(item) } }
                    Spacer()
                    act("Keep", drop)
                }.padding(.horizontal, 10)
            } else {
                HStack(spacing: 0) {
                    if let link = item.link { ShareLink(item: link) { face("Share") }.buttonStyle(Press()) }
                    Spacer()
                    act("Delete") { withAnimation(Motion.settle) { sure = true } }
                }.padding(.horizontal, 10)
            }
        }
        .frame(width: 226).modifier(Slip())
    }
    private func act(_ name: String, _ go: @escaping () -> Void) -> some View { Button(action: go) { face(name) }.buttonStyle(Press()) }
    private func face(_ name: String) -> some View { Text(name).font(.small).padding(.horizontal, 10).frame(minHeight: 48).contentShape(.rect) }
}

/// Adding something: a line to write a link on, and what else you can do, in words.
private struct AddSlip: View {
    @Environment(Library.self) private var library
    @Environment(Desk.self) private var desk
    @Environment(\.scenePhase) private var phase
    let choose: () -> Void, done: () -> Void
    @State private var words = ""
    @State private var lost = false             // what you typed isn't a link
    @State private var copied = false
    @FocusState private var writing: Bool
    var body: some View {
        let ready = URL(typed: words) != nil
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                TextField("", text: $words, prompt: Text("Type or paste a link").foregroundStyle(desk.look.faint.color))
                    .font(.book(17, italic: true)).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.done).onSubmit { add(words) }.focused($writing)
                    .accessibilityLabel("Link").padding(.leading, 10)
                if ready { act("Add") { add(words) }.transition(.opacity) }
            }.frame(height: 52).animation(Motion.touch, value: ready).onChange(of: words) { withAnimation(Motion.touch) { lost = false } }
            Rule().padding(.horizontal, 10)
            if lost { Text("That isn’t a link.").font(.book(16, italic: true)).foregroundStyle(desk.look.faint.color).padding(.horizontal, 10).padding(.top, Gap.step).transition(.opacity) }
            HStack(spacing: 0) {
                if copied { act("Use copied link") { paste() }; Spacer() }
                act("Choose a file", choose)
            }
        }
        .padding(.horizontal, 10).tint(desk.look.rubric.color)
        // This only asks whether there is a link. iOS keeps what it says to itself until you tap.
        .task(id: phase) { copied = ((try? await UIPasteboard.general.detectedPatterns(for: [\.probableWebURL])) ?? []).contains(\.probableWebURL) }
    }
    private func act(_ name: String, _ go: @escaping () -> Void) -> some View {
        Button(action: go) { Text(name).font(.small).lineLimit(1).padding(.horizontal, 10).frame(minHeight: 48).contentShape(.rect) }.buttonStyle(Press())
    }
    private func paste() {
        Task {
            if let s = try? await UIPasteboard.general.detectedValues(for: [\.probableWebURL]).probableWebURL, !s.isEmpty { add(s) }
            else { withAnimation(Motion.touch) { copied = false }; writing = true }     // you said no, or it wasn't one after all
        }
    }
    private func add(_ s: String) {
        guard let url = URL(typed: s) else { return withAnimation(Motion.touch) { lost = !s.isEmpty } }
        words = ""; done()
        Task { await library.add(link: url) }
    }
}
