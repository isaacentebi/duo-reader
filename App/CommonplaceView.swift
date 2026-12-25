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
    func open(_ p: Commonplace.Passage, in library: Library, then act: ((Reader) -> Void)? = nil) {
        guard let was = library.item(p.item.id) else { return }
        var there = was
        there.place = p.spot
        visit = (was, p.spot)
        let reader = Reader(there, library: library)
        self.reader = reader
        act?(reader)
    }
    func returned(to library: Library) {
        defer { visit = nil }
        guard let visit, var item = library.item(visit.was.id), item.place.section == visit.at.section, abs(item.place.offset - visit.at.offset) < 4000 else { return }
        item.place = visit.was.place; item.progress = visit.was.progress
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
            if width == .regular, geo.size.width > 760 { spread(geo.size.width / 2) } else { single(columns: width == .regular ? 2 : 1) }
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

    private func spread(_ half: CGFloat) -> some View {
        ZStack {
            if volume.way == .threads, volume.path.isEmpty {
                VStack(spacing: 0) {
                    Head(back: "Library", ways: true) { dismiss() }.padding(.leading, Gap.page)
                    ThreadList(columns: 2)
                }
                .transition(.opacity)
            } else {
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        Head(back: volume.section == nil ? "Library" : "Back", ways: true) { if volume.section == nil { dismiss() } else { volume.up() } }
                        ZStack { left.transition(.opacity) }.frame(maxHeight: .infinity)
                    }
                    .padding(.leading, Gap.page).padding(.trailing, Gap.wide).frame(width: half)
                    ZStack { right.transition(.opacity) }
                        .padding(.leading, Gap.wide).padding(.trailing, Gap.page).frame(width: half)
                }
                .transition(.opacity)
            }
            Fold()
        }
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

    private func single(columns: Int) -> some View {
        NavigationStack(path: $volume.path) {
            VStack(spacing: 0) {
                Head(back: "Library", ways: true) { dismiss() }.padding(.horizontal, columns == 2 ? Gap.page : Gap.wide)
                ZStack {
                    switch volume.way {
                    case .newest: Wall(columns: columns).transition(.opacity)
                    case .books: BookList().transition(.opacity)
                    case .threads: ThreadList(columns: 1, margin: columns == 2 ? Gap.page : Gap.wide).transition(.opacity)
                    }
                }
                .padding(.horizontal, volume.way == .threads ? 0 : columns == 2 ? Gap.page : Gap.wide)
            }
            .background { SwipeBack() }
            .modifier(Page())
            .navigationDestination(for: Volume.Stop.self) { stop in
                Group {
                    switch stop {
                    case .passage(let id): if let p = book.passage(id) { PassagePage(passage: p, back: true) }
                    case .book(let id): VStack(spacing: 0) { Head(back: "Books") { volume.back() }; BookWall(id: id, columns: columns) }
                    case .thread(let id): if let t = book.threads.first(where: { $0.id == id }) { VStack(spacing: 0) { Head(back: "Threads") { volume.back() }; ThreadPage(thread: t) } }
                    }
                }
                .padding(.horizontal, margin(stop, columns))
                .modifier(Page())
            }
        }
        // Swiping goes back a page. Only from the first one does it put the book away.
        .interactiveDismissDisabled(!volume.path.isEmpty)
    }
    /// Held upright the glass is wide, but a line of reading isn't.
    private func margin(_ stop: Volume.Stop, _ columns: Int) -> CGFloat { if columns == 1 { return Gap.wide }; if case .book = stop { return Gap.page }; return 104 }

    private struct Page: ViewModifier {
        @Environment(Desk.self) private var desk
        func body(content: Content) -> some View {
            content.frame(maxWidth: .infinity, maxHeight: .infinity).background { Paper() }.foregroundStyle(desk.look.ink.color)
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

/// The line across the head of a page: the way back, and the three ways in.
struct Head: View {
    @Environment(Desk.self) private var desk
    @Environment(Volume.self) private var volume
    @Environment(Commonplace.self) private var book
    let back: String?
    var ways = false
    let go: () -> Void
    @Namespace private var line

    var body: some View {
        HStack(spacing: Gap.room) {
            if let back { IconButton(back, "chevron.backward", quiet: true, action: go).padding(.leading, -14) }
            if ways {
                ForEach(Volume.Way.allCases, id: \.self) { way in
                    let on = volume.way == way
                    Button { volume.turn(to: way) } label: {
                        Text(way.rawValue).font(.label).tracking(0.9).foregroundStyle(on ? desk.look.ink.color : desk.look.faint.color)
                            .overlay(alignment: .bottom) { if on { Rectangle().fill(desk.look.ink.color).frame(height: 1).offset(y: 5).matchedGeometryEffect(id: "line", in: line) } }
                            .overlay(alignment: .trailing) { if way == .threads, !book.fresh.isEmpty { Circle().fill(desk.look.ink.color).frame(width: 5, height: 5).offset(x: 10, y: 1) } }
                            .frame(minHeight: 44).contentShape(.rect)
                    }
                    .buttonStyle(Press()).accessibilityAddTraits(on ? .isSelected : []).accessibilityHint(way == .threads && !book.fresh.isEmpty ? "Something new" : "")
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.top, Gap.step)
    }
}
