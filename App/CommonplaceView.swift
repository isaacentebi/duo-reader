import SwiftUI

/// Where the commonplace book lies open. The spread and the closed screen read the same thing, so folding loses nothing.
@Observable final class Volume {
    enum Way: String, CaseIterable { case newest = "Newest", books = "Books", threads = "Threads" }
    enum Stop: Hashable { case book(String), thread(String), passage(String) }

    var way = Way.newest
    var path: [Stop] = []
    var sharing: Commonplace.Passage?
    var removing: Commonplace.Passage?
    var reader: Reader?
    var settings = false
    /// The passage at the head of each wall, kept so it's still there after a fold.
    @ObservationIgnored var tops: [String: String] = [:]
    @ObservationIgnored private var visit: (was: Item, at: Item.Place)?

    /// What the left page shows: the last book or thread turned to, if any.
    var section: Stop? { path.last { if case .passage = $0 { false } else { true } } }
    /// The passage in hand, and how many you followed to get to it.
    var held: String? { if case .passage(let id) = path.last { id } else { nil } }
    /// What the right-hand page shows until you pick something.
    var lead: String?
    var shown: String? { held ?? (section == nil || way == .books ? lead : nil) }
    var followed: Int { path.reversed().prefix { if case .passage = $0 { true } else { false } }.count }

    func turn(to way: Way) { withAnimation(Motion.settle) { self.way = way; path = [] } }
    func turn(to stop: Stop) { withAnimation(Motion.settle) { path.append(stop) } }
    func back() { withAnimation(Motion.settle) { _ = path.popLast() } }
    /// Leaves the book or thread on the left page.
    func up() { withAnimation(Motion.settle) { while let last = path.popLast() { if case .passage = last { continue }; break } } }
    /// Picks a slip off the wall. On the spread it takes the place of the one before it.
    func take(_ id: String) {
        guard held != id else { return }
        withAnimation(Motion.settle) { path.removeLast(followed); path.append(.passage(id)) }
    }

    /// Opens the book where the passage is. Looking something up doesn't move your bookmark, unless you read on from there.
    func open(_ p: Commonplace.Passage, from book: Commonplace, then act: ((Reader) -> Void)? = nil) {
        let library = book.library
        guard let was = library.item(p.item.id) else { return }
        var there = was
        there.place = p.spot; there.opened = there.opened ?? .now      // no title page: you're here for the passage
        visit = (was, p.spot)
        let reader = Reader(there, library: library)
        reader.ties = book.ties(in: was)
        self.reader = reader
        act?(reader)
    }
    func returned(to library: Library) {
        defer { visit = nil }
        guard let visit, var item = library.item(visit.was.id), item.place.section == visit.at.section, abs(item.place.offset - visit.at.offset) < 4000 else { return }
        item.place = visit.was.place; item.progress = visit.was.progress; item.opened = visit.was.opened
        library.save(item)
    }
}

struct CommonplaceView: View {
    @Environment(Commonplace.self) private var book
    @Environment(Library.self) private var library
    @Environment(Desk.self) private var desk
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dismiss) private var dismiss
    @State private var volume = Volume()
    @Namespace private var space

    var body: some View {
        GeometryReader { geo in
            if width == .regular, geo.size.width > 760 { spread(geo.size.width) } else { single(geo.size.width, columns: width == .regular ? 2 : 1) }
        }
        .ignoresSafeArea(.container)
        .background { Paper() }
        .environment(volume)
        .foregroundStyle(desk.look.ink.color)
        .statusBarHidden().persistentSystemOverlays(.hidden)
        .preferredColorScheme(desk.look.night ? .dark : .light)
        .fullScreenCover(item: $volume.reader, onDismiss: { volume.returned(to: library); book.weaveIfNeeded() }) { ReaderScreen(reader: $0) }
        .sheet(item: $volume.sharing) { SharePassage(passage: $0) }
        .sheet(isPresented: $volume.settings, onDismiss: { book.weaveIfNeeded() }) { SettingsView() }
        .confirmationDialog("Remove this passage?", isPresented: Binding { volume.removing != nil } set: { if !$0 { volume.removing = nil } }, titleVisibility: .visible, presenting: volume.removing) { p in
            Button("Remove", role: .destructive) { if volume.held == p.id { volume.back() }; withAnimation(Motion.settle) { book.remove(p) } }
        } message: { p in Text(p.mark.thought == nil ? "The highlight goes from \(p.item.title) too." : "The highlight goes from \(p.item.title) too, and so does your note.") }
    }

    // MARK: Open: two facing pages

    /// The margins are the reader's own: wide outside, narrower at the fold, where two of them meet and read as one.
    private static let outer: CGFloat = 50, inner: CGFloat = 29.5

    private func spread(_ whole: CGFloat) -> some View {
        let half = whole / 2, measure = half - Self.outer - Self.inner
        return ZStack {
            VStack(spacing: 0) {
                PageHead(back: volume.section == nil ? "Library" : "Back", ways: true) { if volume.section == nil { dismiss() } else { volume.up() } }.frame(width: measure)
                ZStack { if volume.way != .threads || !volume.path.isEmpty { left.transition(.opacity) } }.frame(width: measure).frame(maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, Self.outer)
            if volume.way == .threads, volume.path.isEmpty {
                ThreadList(spread: true).padding(.horizontal, Self.outer).padding(.top, PageHead<EmptyView>.tall(true)).transition(.opacity)
            } else {
                ZStack { right.transition(.opacity) }.frame(width: measure).frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, Self.outer)
            }
            Gutter().frame(width: whole).ignoresSafeArea()
        }
        .environment(\.measure, measure)
        .onChange(of: first?.id, initial: true) { volume.lead = first?.id }.onDisappear { volume.lead = nil }
    }
    @ViewBuilder private var left: some View {
        switch volume.section {
        case .book(let id): BookWall(id: id).id(id)
        case .thread(let id): if let t = book.threads.first(where: { $0.id == id }) { ThreadNote(thread: t).id(id) }
        default: if volume.way == .books { BookList() } else { Wall() }
        }
    }
    @ViewBuilder private var right: some View {
        if let id = volume.held, let p = book.passage(id) { PassagePage(passage: p, back: volume.followed > 1 || threadID != nil).id(id) }
        else if let id = threadID, let t = book.threads.first(where: { $0.id == id }) { ThreadVoices(thread: t).id(id) }
        else if let p = first { PassagePage(passage: p, back: false).id(p.id) }
    }
    private var threadID: String? { if case .thread(let id) = volume.section { id } else { nil } }
    /// Until you pick one, the book falls open somewhere: at an older passage, a different one each day, and one with something to say if it can.
    private var first: Commonplace.Passage? {
        var all = book.passages
        if case .book(let id) = volume.section { all = all.filter { $0.item.id == id } }
        let older = all.count > 5 ? Array(all.dropFirst(3)) : Array(all.suffix(1)), speaking = older.filter { !book.answers(to: $0.id).isEmpty }
        let from = (speaking.isEmpty ? older : speaking).sorted { $0.id < $1.id }
        return from.isEmpty ? nil : from[Int(Date.now.timeIntervalSinceReferenceDate / 86400) % from.count]
    }

    // MARK: Closed, or held upright: one page at a time

    private func single(_ whole: CGFloat, columns: Int) -> some View {
        // Held upright the glass is wide, but a line of reading isn't, so passages take one measure and walls take two.
        let line = columns == 2 ? 440 : min(395.5, whole - 70.5), wall = columns == 2 ? whole - Self.outer * 2 : line
        return NavigationStack(path: $volume.path) {
            VStack(spacing: 0) {
                PageHead(back: "Library", ways: true) { dismiss() }
                ZStack {
                    switch volume.way {
                    case .newest: Wall(columns: columns).transition(.opacity)
                    case .books: BookList().transition(.opacity)
                    case .threads: ThreadList().transition(.opacity)
                    }
                }
            }
            .background { SwipeBack() }
            .modifier(Page(measure: wall))
            .navigationDestination(for: Volume.Stop.self) { stop in
                switch stop {
                case .passage(let id): Group { if let p = book.passage(id) { PassagePage(passage: p, back: true) } }.modifier(Page(measure: line))
                case .book(let id): VStack(spacing: 0) { PageHead(back: "Books") { volume.back() }; BookWall(id: id, columns: columns) }.modifier(Page(measure: wall))
                case .thread(let id): Group { if let t = book.threads.first(where: { $0.id == id }) { VStack(spacing: 0) { PageHead(back: "Threads") { volume.back() }; ThreadPage(thread: t) } } }.modifier(Page(measure: line))
                }
            }
        }
        // Swiping goes back a page. Only from the first one does it put the book away.
        .interactiveDismissDisabled(!volume.path.isEmpty)
    }

    private struct Page: ViewModifier {
        @Environment(Desk.self) private var desk
        let measure: CGFloat
        func body(content: Content) -> some View {
            content.frame(width: measure).environment(\.measure, measure).frame(maxWidth: .infinity, maxHeight: .infinity).background { Paper() }.foregroundStyle(desk.look.ink.color)
                .ignoresSafeArea(.container).toolbar(.hidden, for: .navigationBar).navigationBarBackButtonHidden()
        }
    }
}

/// Without a bar at the top iOS stops letting you swipe back. This lets you again.
private struct SwipeBack: UIViewControllerRepresentable {
    final class Hand: UIViewController, UIGestureRecognizerDelegate {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            for g in [navigationController?.interactivePopGestureRecognizer, navigationController?.interactiveContentPopGestureRecognizer] { g?.isEnabled = true; g?.delegate = self }
        }
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let nav = navigationController, nav.viewControllers.count > 1, nav.transitionCoordinator == nil else { return false }
            if g is UIScreenEdgePanGestureRecognizer { return true }
            guard let v = (g as? UIPanGestureRecognizer)?.velocity(in: nav.view) else { return true }
            return v.x > abs(v.y) * 1.4
        }
    }
    func makeUIViewController(context _: Context) -> Hand { Hand() }
    func updateUIViewController(_: Hand, context _: Context) {}
}

/// The line above the page, where a book has its running head: the way back, the three ways in, and where you are.
struct PageHead<Trail: View>: View {
    @Environment(Desk.self) private var desk
    @Environment(Volume.self) private var volume
    @Environment(Commonplace.self) private var book
    @Environment(\.horizontalSizeClass) private var width
    let back: String?
    var ways = false
    let go: () -> Void
    @ViewBuilder let trail: Trail
    static func tall(_ inner: Bool) -> CGFloat { inner ? 48 : 58 }

    init(back: String?, ways: Bool = false, go: @escaping () -> Void, @ViewBuilder trail: () -> Trail = { EmptyView() }) { self.back = back; self.ways = ways; self.go = go; self.trail = trail() }

    var body: some View {
        HStack(spacing: Gap.room) {
            if let back { IconButton(back, "chevron.backward", quiet: true, action: go).padding(.leading, -16).padding(.trailing, -Gap.near) }
            if ways {
                ForEach(Volume.Way.allCases, id: \.self) { way in
                    let on = volume.way == way, new = way == .threads && !book.fresh.isEmpty
                    Button { volume.turn(to: way) } label: {
                        Running(way.rawValue, on: on)
                            .overlay(alignment: .trailing) { if new { Circle().fill(desk.look.pen.color).frame(width: 5, height: 5).offset(x: 10, y: 0.5).transition(.opacity) } }
                            .frame(minHeight: 44).contentShape(.rect)
                    }
                    .buttonStyle(Press()).accessibilityAddTraits(on ? .isSelected : []).accessibilityHint(new ? "Something new" : "")
                }
            }
            Spacer(minLength: 0)
            // The outer camera has the corner to itself.
            trail.padding(.trailing, width == .regular ? 0 : 40)
        }
        .frame(height: Self.tall(width == .regular), alignment: width == .regular ? .center : .bottom)
    }
}
