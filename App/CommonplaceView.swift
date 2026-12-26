import SwiftUI

/// Where Highlights lies open. The spread and the closed screen read the same thing, so folding loses nothing.
@Observable final class Volume {
    enum Way: String, CaseIterable { case newest = "Newest", books = "Books", threads = "Threads" }
    enum Stop: Hashable { case book(String), thread(String), passage(String) }

    var way = Way.newest
    var path: [Stop] = []
    var sharing: Commonplace.Passage?
    /// Taken out a moment ago. It can be put back until you turn away.
    var removed: Commonplace.Passage?
    var settings = false
    /// The passage at the head of each wall, kept so it's still there after a fold.
    @ObservationIgnored var tops: [String: String] = [:]

    /// What the left page shows: the last book or thread turned to, if any.
    var section: Stop? { path.last { if case .passage = $0 { false } else { true } } }
    /// The passage in hand, and how many you followed to get to it.
    var held: String? { if case .passage(let id) = path.last { id } else { nil } }
    var followed: Int { path.reversed().prefix { if case .passage = $0 { true } else { false } }.count }

    func turn(to way: Way) { withAnimation(Motion.settle) { self.way = way; path = [] } }
    func turn(to stop: Stop) { withAnimation(Motion.carry) { path.append(stop) } }
    func back() { withAnimation(Motion.carry) { _ = path.popLast() } }
    /// Leaves the book or thread on the left page.
    func up() { withAnimation(Motion.carry) { while let last = path.popLast() { if case .passage = last { continue }; break } } }
    /// Picks a passage. On the spread it takes the place of the one before it.
    func take(_ id: String) {
        guard held != id else { return }
        withAnimation(Motion.carry) { path.removeLast(followed); path.append(.passage(id)) }
    }

    func remove(_ p: Commonplace.Passage, from book: Commonplace) {
        take(p.id)
        withAnimation(Motion.settle) { removed = p; book.remove(p) }
    }
    func passage(_ id: String, in book: Commonplace) -> Commonplace.Passage? { book.passage(id) ?? (removed?.id == id ? removed : nil) }
}

/// Everything you've marked.
struct CommonplaceView: View {
    @Environment(Commonplace.self) private var book
    @Environment(Table.self) private var table
    @Environment(Desk.self) private var desk
    @Bindable var volume: Volume
    let span: Span

    var body: some View {
        ZStack(alignment: .topLeading) {
            if span.spread { spread } else {
                Pushed(size: span.size, ground: ground, back: shut) { page(nil) }
                ForEach(Array(volume.path.enumerated()), id: \.offset) { i, stop in Pushed(size: span.size, ground: ground, back: volume.back) { page(stop) }.zIndex(Double(i + 1)) }
            }
        }
        .ignoresSafeArea()
        .environment(volume).environment(\.measure, measure)
        .foregroundStyle(desk.look.ink.color).tint(desk.look.rubric.color)
        .over($volume.sharing) { passage, _, close in SharePassage(passage: passage, close: close) }
        .over($volume.settings, gone: { book.weaveIfNeeded() }) { SettingsView(close: $1) }
        .transition(span.spread ? .opacity : .identity)
        .accessibilityAction(.escape, shut)
    }
    private func shut() { withAnimation(Motion.carry) { table.volume = nil } }
    /// Held upright the glass is wide, but a line of reading isn't.
    private var measure: Double { min(span.measure, 440) }

    // MARK: Open: two facing pages

    private var spread: some View {
        // Lists of books and threads have both pages.
        let alone = volume.section == nil && volume.way != .newest, page = span.page
        return ZStack(alignment: .topLeading) {
            ground
            ZStack { left.transition(.opacity) }.frame(width: alone ? span.size.width - Span.rail : page, height: span.size.height, alignment: .topLeading).clipped()
            if !alone {
                Rectangle().fill(desk.look.hair.color).frame(width: 0.5, height: span.size.height).offset(x: page)
                ZStack { right.transition(.opacity) }.frame(width: page - Span.rail, height: span.size.height).clipped().offset(x: page)
            }
            rail(alone ? nil : shown) {
                if volume.followed > 1 || threadID != nil && volume.held != nil { volume.back() } else if volume.section != nil { volume.up() } else { shut() }
            }
        }
    }
    private var ground: Color { desk.look.sheet.color }
    /// The way back, and what you can do with the passage you're looking at.
    private func rail(_ p: Commonplace.Passage?, back: @escaping () -> Void) -> some View {
        VStack(spacing: 12) {
            Rail([("Back", "chevron.left", back)])
            if let p { PassageTools(passage: p) }
        }
        .frame(width: 48).padding(.leading, span.railAt.x - 24).padding(.top, span.railAt.y)
    }
    @ViewBuilder private var left: some View {
        switch volume.section {
        case .book(let id): BookWall(id: id, span: span.facing, shown: shown?.id).background(ground).id(id)
        case .thread(let id): if let t = thread(id) { ThreadPage(thread: t, span: span.facing).background(ground).id(id) }
        default: root(span.facing).background(ground).id(volume.way)
        }
    }
    @ViewBuilder private var right: some View {
        if let p = shown { PassagePage(passage: p, span: span.railed).id(p.id) }
        else if let id = threadID, let t = thread(id) { ThreadEssay(thread: t, span: span.railed).id(id) }
    }
    private var threadID: String? { if case .thread(let id) = volume.section { id } else { nil } }
    private func thread(_ id: String) -> Commonplace.Thread? { book.threads.first { $0.id == id } }
    /// The passage on the right: the one you picked, or until then the first in the list.
    private var shown: Commonplace.Passage? {
        if let p = volume.held.flatMap({ volume.passage($0, in: book) }) { return p }
        return switch volume.section {
        case .book(let id): book.books.first { $0.item.id == id }?.passages.first
        case .thread: nil
        default: volume.way == .newest ? book.passages.first : nil
        }
    }

    // MARK: Closed, or held upright: one page at a time

    private func page(_ stop: Volume.Stop?) -> some View {
        let span = span.railed
        return ZStack(alignment: .topLeading) {
            Group {
                switch stop {
                case nil: root(span).background(ground).id(volume.way).transition(.opacity)
                case .book(let id): BookWall(id: id, span: span)
                case .thread(let id): if let t = thread(id) { ThreadPage(thread: t, span: span, whole: true) }
                case .passage(let id): if let p = volume.passage(id, in: book) { PassagePage(passage: p, span: span) }
                }
            }.frame(width: span.size.width)
            rail(passage(at: stop)) { if stop == nil { shut() } else { volume.back() } }
        }
        .frame(width: self.span.size.width, height: self.span.size.height, alignment: .topLeading)
    }

    private func passage(at stop: Volume.Stop?) -> Commonplace.Passage? { if case .passage(let id) = stop { volume.passage(id, in: book) } else { nil } }

    @ViewBuilder private func root(_ span: Span) -> some View {
        switch volume.way {
        case .newest: Wall(span: span, shown: span.spread ? shown?.id : nil)
        case .books: BookList(span: self.span.spread ? Span(size: CGSize(width: self.span.size.width - Span.rail, height: span.size.height), spread: true, side: 40, top: span.top, lens: nil) : span)
        case .threads: ThreadList(span: self.span.spread ? Span(size: CGSize(width: self.span.size.width - Span.rail, height: span.size.height), spread: true, side: 40, top: span.top, lens: nil) : span)
        }
    }
}

/// The name of the place, and the three ways through it.
struct Ways: View {
    @Environment(Volume.self) private var volume
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Highlights").font(.display).accessibilityAddTraits(.isHeader)
            Picker("Show", selection: Binding { volume.way } set: { volume.turn(to: $0) }) { ForEach(Volume.Way.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 420)
        }
        .padding(.bottom, Gap.near)
    }
}

/// A page that scrolls.
struct Leaf<What: View>: View {
    let span: Span
    @ViewBuilder let what: What
    var body: some View {
        ScrollView { VStack(alignment: .leading, spacing: 0) { what }.padding(.top, span.top - 10).padding(.bottom, Gap.page).padding(.horizontal, span.side).frame(maxWidth: .infinity, alignment: .topLeading) }
            .scrollIndicators(.hidden)
    }
}

/// One screen on top of another, coming in from the side, and pushed back the way it came.
private struct Pushed<What: View>: View {
    let size: CGSize, ground: Color, back: () -> Void
    @ViewBuilder let what: What
    @State private var pushed = 0.0
    var body: some View {
        what.frame(width: size.width, height: size.height).background { ground.shadow(color: .black.opacity(0.14), radius: 14) }.contentShape(.rect)
            .offset(x: pushed)
            .gesture(Pull(moved: { pushed = max(0, $0.width) }) { end in if end.width > size.width * 0.35 { back() } else { withAnimation(Motion.carry) { pushed = 0 } } })
            .transition(.offset(x: size.width + 20))
    }
}
