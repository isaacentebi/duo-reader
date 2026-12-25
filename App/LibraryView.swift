import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @Environment(Library.self) private var library
    @Environment(Desk.self) private var desk
    @Environment(\.horizontalSizeClass) private var width
    @State private var reader: Reader?
    @State private var adding = false
    @State private var settings = false
    @State private var choosing = false
    @State private var dropping = false
    @State private var leaving: Item?
    @State private var scrolled = false
    @State private var spot = ScrollPosition(edge: .top)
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
                    left(now, page).frame(width: page.across, height: page.size.height, alignment: .topLeading)
                    right(now, page).frame(width: page.across, height: page.size.height).offset(x: page.across)
                    Dip().frame(width: page.size.width, height: page.size.height)
                } else {
                    right(now, page).frame(width: page.across, height: page.size.height)
                }
            }
            .ignoresSafeArea()
        }
        .ignoresSafeArea(.keyboard)
        .foregroundStyle(desk.look.ink.color)
        .statusBarHidden().persistentSystemOverlays(.hidden)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.epub, .pdf], allowsMultipleSelection: true) { r in
            let files = (try? r.get()) ?? []
            if !files.isEmpty { withAnimation(Motion.settle) { adding = false } }
            for url in files { Task { await library.add(file: url) } }
        }
        .onDrop(of: [.epub, .pdf, .url, .plainText], isTargeted: Binding { dropping } set: { on in withAnimation(Motion.settle) { dropping = on } }) { library.take($0) }
        .sheet(isPresented: $settings) { SettingsView() }
        .fullScreenCover(item: Binding { reader } set: { next in
            // The book goes back before the page shrinks, so it lands where it now belongs.
            if next == nil { library.reading = false }
            reader = next
        }) { reader in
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

    private func open(_ item: Item, at heading: Item.Heading? = nil) {
        guard var item = library.item(item.id) else { return }
        if let heading { item.place = .init(section: heading.section, offset: heading.offset) }
        library.reading = true
        let book = Reader(item, library: library)
        reader = book
        // Before a book has been opened once, a heading partway through a file is only known by its anchor.
        if let heading, heading.anchor != nil, heading.offset == 0, book.text.isEmpty {
            Task { while !book.ready { try? await Task.sleep(for: .milliseconds(60)) }; await book.pages.go(heading) }
        }
    }

    // MARK: The pages

    private func left(_ now: Item?, _ page: Leaflet) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Heading(now.map { $0.printed ? $0.writers : $0.source.isEmpty ? "Reading" : $0.source } ?? "Folio").lineLimit(1).frame(height: 44)
            Spacer().frame(height: page.first - page.head - 22)
            if let now {
                if now.printed {
                    volume(now) { Cover(item: now, size: .page) }.frame(width: page.plate)
                    ViewThatFits(in: .horizontal) {
                        Text(now.title).font(.display).lineLimit(1).fixedSize()
                        Text(now.title).font(.title).lineLimit(2)
                    }.padding(.top, 18)
                    Spacer(minLength: 0)
                } else {
                    volume(now) { TitlePage(item: now) }.padding(.bottom, Gap.room)
                }
                Standing(item: now) { open(now) }
            } else if library.shelf.arriving.isEmpty {
                TitlePage(title: "Nothing to read yet").padding(.bottom, 68)
            }
        }
        .padding(.top, page.head - 22).padding(.bottom, page.bottom).padding(.leading, page.outer).padding(.trailing, page.inner)
    }

    /// On one page, the book you're reading heads the shelf.
    @ViewBuilder private func top(_ now: Item, _ page: Leaflet) -> some View {
        let half = (page.measure - page.gap) / 2
        if now.printed {
            HStack(alignment: .bottom, spacing: page.gap) {
                volume(now) { Cover(item: now, size: .page) }.frame(width: half)
                VStack(alignment: .leading, spacing: Gap.hair) {
                    Text(now.title).font(half > 230 ? .title : .heading).lineLimit(5).padding(.top, half > 230 ? -9 : -6)
                    Text(now.writers).font(.small).foregroundStyle(desk.look.faint.color)
                    Spacer()
                    Standing(item: now, stacked: true) { open(now) }
                }.frame(width: half, height: half * 1.5, alignment: .topLeading)
            }
        } else {
            VStack(alignment: .leading, spacing: Gap.room) {
                volume(now) { TitlePage(item: now) }.frame(height: half * 1.5)
                Standing(item: now) { open(now) }
            }
        }
    }

    private func right(_ now: Item?, _ page: Leaflet) -> some View {
        let here = library.shelf, rest = here.items.filter { $0.id != now?.id }, alone = rest.isEmpty && here.arriving.isEmpty && !dropping
        return ScrollView {
            VStack(alignment: .leading, spacing: Gap.page) {
                if now == nil, here.arriving.isEmpty, !page.spread { TitlePage(title: "Nothing to read yet").frame(height: 190) }
                if adding || (now == nil && here.arriving.isEmpty) { AddSlip(choose: { choosing = true }, done: { withAnimation(Motion.settle) { adding = false } }).transition(.opacity) }
                if !page.spread, let now { top(now, page) }
                ForEach(here.arriving.filter { $0.trouble != nil }) { Trouble(arrival: $0).transition(.opacity) }
                if alone, let now, !now.chapters.isEmpty {
                    VStack(alignment: .leading, spacing: Gap.room) {
                        if !page.spread { Heading("Contents") }
                        Chapters(item: now) { open(now, at: $0) }.padding(.top, -13)
                    }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(page.cover), spacing: page.gap, alignment: .bottom), count: page.columns), alignment: .leading, spacing: page.gap * 1.5) {
                    CommonplaceDoor()
                    if dropping { Jacket(stock: .book, look: desk.look).transition(.opacity) }
                    ForEach(volumes(rest)) { v in
                        switch v {
                        case .coming(let a, _): Coming(arrival: a)
                        case .here(let item, _): volume(item) { Cover(item: item) }
                        }
                    }
                }
            }
            .padding(.top, page.first - page.under).padding(.bottom, page.bottom).padding(.leading, page.spread ? page.inner : page.outer).padding(.trailing, page.outer)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.hidden).scrollPosition($spot)
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y > 4 } action: { _, now in withAnimation(Motion.touch) { scrolled = now } }
        .overlay(alignment: .top) { Rule().opacity(scrolled ? 1 : 0) }
        .padding(.top, page.under)
        .overlay(alignment: .top) {
            HStack(spacing: Gap.room) {
                Heading(page.spread && alone && now != nil ? "Contents" : "Library")
                Spacer()
                if !here.items.isEmpty || !here.arriving.isEmpty {
                    word(adding ? "Close" : "Add") { withAnimation(Motion.settle) { adding.toggle(); if adding { spot.scrollTo(edge: .top) } } }
                }
                word("Settings") { settings = true }
            }
            .frame(height: 44)
            .padding(.leading, page.spread ? page.inner : page.outer).padding(.trailing, max(page.outer, page.camera))
            .padding(.top, page.head - 22)
        }
    }

    private func word(_ s: String, _ go: @escaping () -> Void) -> some View {
        Button(action: go) { Text(s).font(.label).tracking(0.9).frame(minHeight: 44).contentShape(.rect) }.buttonStyle(Press())
    }

    private enum Volume: Identifiable {
        case coming(Arrival, String), here(Item, String)
        var id: String { switch self { case .coming(_, let id), .here(_, let id): id } }
    }
    private func volumes(_ items: [Item]) -> [Volume] {
        library.shelf.arriving.filter { $0.trouble == nil }.map { .coming($0, $0.id) } + items.map { .here($0, library.place($0)) }
    }

    /// A cover you can open. The page grows out of it and goes back into it.
    private func volume(_ item: Item, @ViewBuilder _ face: () -> some View) -> some View {
        Button { open(item) } label: { face().contentShape(.rect) }
            .buttonStyle(Press())
            .matchedTransitionSource(id: item.id, in: shelf) { $0.background(.clear).clipShape(.rect(cornerRadius: 0)) }
            .accessibilityLabel([item.title, item.writers].filter { !$0.isEmpty }.joined(separator: ", "))
            .contextMenu {
                if let link = item.link { ShareLink("Share", item: link) }
                Button("Delete", systemImage: "trash", role: .destructive) { leaving = item }
            }
            .confirmationDialog("Delete \(item.title)?", isPresented: Binding { leaving?.id == item.id } set: { if !$0 { leaving = nil } }, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { withAnimation(Motion.settle) { library.remove(item) } }
            } message: { if !item.marks.isEmpty { Text("Your highlights are kept.") } }
    }
}

/// The measure of a library page. It's the reader's own page, so nothing shifts sideways when a book opens, and the outer
/// screen carries the same column as the right-hand page inside.
private struct Leaflet {
    let size: CGSize, spread: Bool, across: Double, outer: Double, inner: Double, head: Double, camera: Double
    let gap = 20.0, bottom = 52.0
    init(_ geo: GeometryProxy, inner big: Bool) {
        let edge = geo.safeAreaInsets
        size = CGSize(width: geo.size.width + edge.leading + edge.trailing, height: geo.size.height + edge.top + edge.bottom)
        spread = big && size.width > size.height
        across = spread ? size.width / 2 : size.width
        outer = big ? 50 : 35.25
        inner = spread ? 29.5 : outer
        let hole = geo.reservedRegions(kind: .occlusion).map { $0.frame.offsetBy(dx: edge.leading, dy: edge.top) }.filter { $0.minY < 60 }.first
        // print("leaflet", size, edge, geo.reservedRegions(kind: .occlusion).map(\.frame), geo.reservedRegions(kind: .division).map(\.frame))
        head = big ? 48 : hole?.midY ?? 48
        camera = hole.map { [size] in size.width - $0.minX + 12 } ?? 0
    }
    var measure: Double { across - outer - inner }
    var columns: Int { max(3, Int((measure + gap) / 138)) }
    var cover: Double { (measure - gap * Double(columns - 1)) / Double(columns) }
    /// The book you're reading stands two covers wide and two rows tall, on the same lines as the shelf across from it.
    var plate: Double { cover * 2 + gap }
    /// The bottom of the line at the head of the page. What's on the shelf slides away beneath it.
    var under: Double { head + 22 }
    /// Where the first row of covers begins.
    var first: Double { head + 38 }
}

/// The title page of something with no picture on its cover: the series setting, straight on the paper, at display size.
private struct TitlePage: View {
    @Environment(Desk.self) private var desk
    var author = "", title: String
    init(item: Item) { author = item.writers; title = item.title }
    init(title: String) { self.title = title }
    var body: some View {
        let look = desk.look
        Canvas { page, size in
            Setting.of(author, title, "", measure: size.width / 35, height: size.height / 35 - 0.02, rules: 4).draw(on: page, at: .zero, type: 35, ink: look.ink.color, line: look.hair.color)
        }
    }
}

/// Where you are, and the way back in.
private struct Standing: View {
    @Environment(Desk.self) private var desk
    let item: Item
    var stacked = false
    let go: () -> Void
    var body: some View {
        let begun = item.progress > 0.005, chapter = item.chapter(at: item.place)
        let words = VStack(alignment: .leading, spacing: 2) {
            if begun, chapter != item.title { Text(chapter).font(.text).lineLimit(stacked ? 3 : 1) }
            Text(item.standing).font(.fine).foregroundStyle(desk.look.faint.color)
        }
        let way = InkButton(begun ? "Continue" : "Begin", action: go).fixedSize()
        if stacked { VStack(alignment: .leading, spacing: Gap.room) { words; way } }
        else { HStack(spacing: Gap.room) { words; Spacer(minLength: 0); way } }
    }
}

/// A printed contents page: the page number follows the title, an em away.
private struct Chapters: View {
    @Environment(Desk.self) private var desk
    let item: Item, go: (Item.Heading) -> Void
    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(item.chapters, id: \.self) { h in
                Button { go(h) } label: {
                    Text("\(Text(h.title))\u{2003}\(Text(item.page(of: h).map(String.init) ?? "").foregroundStyle(desk.look.faint.color))")
                        .font(.text).multilineTextAlignment(.leading).padding(.leading, Double(h.depth) * Gap.room).padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                }.buttonStyle(Press())
            }
        }
    }
}

/// A cover still being made. Its rules go down one by one, and when the thing arrives it becomes the finished cover.
private struct Coming: View {
    @Environment(Desk.self) private var desk
    let arrival: Arrival
    @State private var ruled = 1.0
    var body: some View {
        Jacket(title: arrival.name, stock: .book, look: desk.look, ruled: ruled)
            .overlay { Rectangle().strokeBorder(desk.look.ink.color.opacity(0.22), lineWidth: 0.5) }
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
            Rule()
            Text(arrival.name).font(.fine).foregroundStyle(desk.look.faint.color).lineLimit(1).padding(.top, Gap.step)
            Text(arrival.trouble ?? "").font(.text).padding(.top, 2)
            HStack(spacing: Gap.room) {
                if let link = arrival.link { word("Try again") { Task { await library.add(link: link) } } }
                word("Dismiss") { library.forget(arrival) }
            }
            Rule()
        }
    }
    private func word(_ s: String, _ go: @escaping () -> Void) -> some View {
        Button(action: go) { Text(s).font(.label).tracking(0.9).frame(minHeight: 44).contentShape(.rect) }.buttonStyle(Press())
    }
}

/// Adding something, on the page itself: a line to write a link on, and the other two ways in.
private struct AddSlip: View {
    @Environment(Library.self) private var library
    @Environment(Desk.self) private var desk
    @Environment(\.scenePhase) private var phase
    let choose: () -> Void, done: () -> Void
    @State private var words = ""
    @State private var copied = false
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rule()
            HStack(spacing: Gap.step) {
                TextField("", text: $words, prompt: Text("Type or paste a link").foregroundStyle(desk.look.faint.color))
                    .font(.text).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.return).onSubmit { add(words) }
                    .accessibilityLabel("Link")
                if URL(typed: words) != nil { Chip(words: "Add", on: true) { add(words) }.transition(.opacity) }
            }
            .frame(height: 58).animation(Motion.touch, value: URL(typed: words) != nil)
            Rule()
            HStack(spacing: Gap.near) {
                if copied { Chip(words: "Use the link you copied") { paste() } }
                Chip(words: "Choose a file", action: choose)
            }.padding(.top, Gap.room)
            Text("Or share an article to Folio from Safari, or drop a book or PDF here.").font(.fine).foregroundStyle(desk.look.faint.color).padding(.top, Gap.step)
        }
        // This only asks whether there is a link. iOS keeps what it says to itself until you tap.
        .task(id: phase) { copied = ((try? await UIPasteboard.general.detectedPatterns(for: [\.probableWebURL])) ?? []).contains(\.probableWebURL) }
    }
    private func paste() {
        Task {
            if let s = try? await UIPasteboard.general.detectedValues(for: [\.probableWebURL]).probableWebURL, !s.isEmpty { add(s) }
            else { withAnimation(Motion.touch) { copied = false } }
        }
    }
    private func add(_ s: String) {
        guard let url = URL(typed: s) else { return }
        words = ""; done()
        Task { await library.add(link: url) }
    }
}

/// The dip where the two pages meet. It deepens as you close the phone.
private struct Dip: View {
    @Environment(Desk.self) private var desk
    @State private var bend = 0.0
    var body: some View {
        let dark = (desk.look.night ? Color.white : .black).opacity(0.035 + 0.13 * bend)
        LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: dark, location: 0.5), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing)
            .frame(width: 56 + 50 * bend).frame(maxWidth: .infinity).allowsHitTesting(false)
            .onHingeChange { _, now in
                guard let hinge = now.hinge else { return bend = 0 }
                withAnimation(.smooth) { bend = hinge.status == .partiallyOpen ? 1 - min(1, abs(hinge.angle.degrees) / 180) : 0 }
            }
    }
}
