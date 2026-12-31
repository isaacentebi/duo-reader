import SwiftUI

/// What's in front of you: the library, your highlights laid over it, and a book over both. The open book is held here and not by a
/// view. SwiftUI keeps old copies of views about, and it would stay in memory with them.
@Observable final class Table {
    private let library: Library
    private let commonplace: Commonplace
    private(set) var reader: Reader?
    var volume: Volume?
    var bookChat: Reader?
    func discuss(_ item: Item) {
        guard let current = library.item(item.id) else { return }
        bookChat = Reader(current, library: library, chat: commonplace)
    }
    var notebook = false
    var selectedIdea: Entry?
    /// The cover you touched, and where it was, while it's growing into the page.
    private(set) var lift: (item: Item, from: CGRect)?
    func landed() { withAnimation(.easeOut(duration: 0.16)) { lift = nil } }
    fileprivate var next: (Item, Item.Place?)?
    private(set) var trail: [(id: String, title: String, place: Item.Place)] = []
    var finding: Citation?
    var missed: Citation?

    func follow(_ paper: Citation) {
        guard let book = reader else { return }
        let from = book.item
        finding = paper; missed = nil
        Task {
            let item = await paper.fetch(in: library)
            guard reader === book, finding == paper else { return }
            finding = nil
            guard let item, item.id != from.id else { missed = paper; return }
            trail.append((from.id, from.title, from.place))
            next = (item, nil); put()
        }
    }

    func returnToPaper() {
        guard let last = trail.popLast(), let item = library.item(last.id) else { return }
        // Only told where to open if that isn't where its bookmark is, or reading on from there wouldn't move it.
        next = (item, item.place == last.place ? nil : last.place); put()
    }

    private let desk: Desk
    init(_ library: Library, _ commonplace: Commonplace, _ desk: Desk) { self.library = library; self.commonplace = commonplace; self.desk = desk }

    /// `spot` is for looking something up: the bookmark stays where it was. `still` is for when there's nothing to come from.
    func open(_ item: Item, at spot: Item.Place? = nil, from cover: CGRect? = nil, still: Bool = false, then act: (Reader) -> Void = { _ in }) {
        if let reader {
            // One book at a time: this one is put down before the other is picked up.
            if reader.id != item.id { trail.removeAll(); next = (item, spot); put() }
            return
        }
        guard let item = library.item(item.id) else { return }
        bookChat = nil
        library.reading = true
        desk.turn(to: item.shelf == .papers || item.comic == true)
        lift = still ? nil : cover.map { (item, $0) }
        let book = Reader(item, library: library, at: spot)
        book.closed = { [weak self] in self?.put() }
        act(book)
        if still || lift != nil { reader = book } else { withAnimation(Motion.settle) { reader = book } }
    }

    /// The book goes back in the library, which finds its new order while the page still covers it.
    func put() {
        guard let book = reader else { return }
        if next == nil { trail.removeAll() }
        finding = nil; missed = nil
        book.closed = nil; book.close()
        UserDefaults.standard.removeObject(forKey: "reading")
        library.reading = false
        withAnimation(Motion.settle) { reader = nil } completion: { [weak self] in
            guard let self, reader == nil else { return }
            desk.turn(to: false)
            WebPages.rest(); commonplace.weaveIfNeeded()
            if let (item, place) = next { open(item, at: place); next = nil }
        }
    }
}

/// Everything there is, one thing over another.
struct Folio: View {
    @Environment(Library.self) private var library
    @Environment(Desk.self) private var desk
    @Environment(Table.self) private var table
    @Environment(\.horizontalSizeClass) private var width

    var body: some View {
        GeometryReader { geo in
            let span = Span(geo, inner: width == .regular), under = table.next != nil || (table.reader != nil && table.lift == nil)
            // Each has its height said, or SwiftUI puts what's leaving behind what stays.
            ZStack(alignment: .topLeading) {
                Ground()
                LibraryView(span: span)
                    .opacity(under ? 0 : 1).animation(under ? .linear(duration: 0.01).delay(0.2) : .linear(duration: 0.01), value: under)
                    .allowsHitTesting(!under && table.reader == nil && table.volume == nil && !table.notebook).accessibilityHidden(under || table.volume != nil || table.notebook)
                if table.notebook { NotebookView(span: span).allowsHitTesting(!under).accessibilityHidden(under).zIndex(1) }
                if let volume = table.volume { CommonplaceView(volume: volume, span: span).allowsHitTesting(!under).accessibilityHidden(under).zIndex(1) }
                if let reader = table.reader {
                    // It comes and goes as one picture, so what's under a menu doesn't show through.
                    ReaderScreen(reader: reader).id(reader.id)
                        // The library behind it reaches past the safe area, and would stretch this along with it.
                        .frame(width: geo.size.width, height: geo.size.height).compositingGroup()
                        .opacity(table.lift == nil ? 1 : 0).transaction(value: table.lift == nil) { $0.animation = nil }
                        .transition(.asymmetric(insertion: .opacity.animation(Motion.come), removal: .opacity.animation(.easeOut(duration: 0.18)))).zIndex(2)
                }
                if let lift = table.lift { Opening(item: lift.item, from: lift.from, size: span.size, landed: table.landed).ignoresSafeArea().zIndex(3).transition(.opacity) }
            }
            .task(id: Camera.word(geo)) { await Camera.shared.hear(Camera.word(geo)) }
        }
        .foregroundStyle(desk.look.ink.color)
        .statusBarHidden().persistentSystemOverlays(.hidden)
        .onHingeChange { _, state in
            let closed = state.hinge?.status == .closed
            if desk.folded != closed { desk.folded = closed }
        }
        .onAppear {
            // Come back to the page you left, like picking a book up again.
            if table.reader == nil, let item = UserDefaults.standard.string(forKey: "reading").flatMap(library.item) { table.open(item, still: true) }
        }
        .onChange(of: Notebook.shared.reveal, initial: true) {
            guard let id = Notebook.shared.reveal, let entry = Notebook.shared.entry(id) else { return }
            Notebook.shared.reveal = nil; table.volume = nil; table.selectedIdea = entry; table.notebook = true; table.put()
        }
        .onChange(of: library.arrived) { if let item = library.arrived { library.arrived = nil; table.volume = nil; table.open(item) } }
        .onOpenURL { url in if url.scheme == "folio", url.host() == "open" { (library.item(url.lastPathComponent) ?? library.now).map { table.open($0) } } }
    }
}

/// A book opening: the cover you touched grows into the page, which is ready by the time it gets there. The page itself never
/// moves, so nothing on it has to be set twice.
private struct Opening: View {
    @Environment(Desk.self) private var desk
    let item: Item, from: CGRect, size: CGSize, landed: () -> Void
    @State private var open = 0.0
    var body: some View {
        let w = from.width + (size.width - from.width) * open, h = from.height + (size.height - from.height) * open
        desk.look.paper.color
            .overlay { Cover(item: item, width: from.width, height: from.height).scaleEffect(max(w / from.width, h / from.height)).opacity(1 - min(1, open * 1.6)) }
            .frame(width: w, height: h).clipShape(.rect(cornerRadius: 6 + 20 * open * (1 - open), style: .continuous))
            .shadow(color: .black.opacity(0.2 * (1 - open)), radius: 24, y: 8)
            .position(x: from.midX + (size.width / 2 - from.midX) * open, y: from.midY + (size.height / 2 - from.midY) * open)
            .onAppear { withAnimation(Motion.open, completionCriteria: .logicallyComplete) { open = 1 } completion: { landed() } }
            .accessibilityHidden(true)
    }
}
