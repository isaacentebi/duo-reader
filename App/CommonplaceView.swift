import SwiftUI

/// Where Red lies open. The spread and the closed screen read the same thing, so folding loses nothing.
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

/// Everything you've marked, in red.
struct CommonplaceView: View {
    @Environment(Commonplace.self) private var book
    @Environment(Table.self) private var table
    @Environment(Desk.self) private var desk
    @Bindable var volume: Volume
    let span: Span

    var body: some View {
        ZStack(alignment: .topLeading) {
            if span.spread { spread } else {
                Uncover(from: .leading, size: span.size, close: shut) { page(nil) }
                ForEach(Array(volume.path.enumerated()), id: \.offset) { i, stop in Uncover(from: .leading, size: span.size, close: volume.back) { page(stop) }.zIndex(Double(i + 1)) }
            }
        }
        .ignoresSafeArea()
        .environment(volume).environment(\.measure, measure)
        .foregroundStyle(desk.look.ink.color).tint(desk.look.rubric.color)
        .over($volume.sharing) { passage, _, close in SharePassage(passage: passage, close: close) }
        .over($volume.settings, gone: { book.weaveIfNeeded() }) { SettingsView(close: $0) }
        .transition(.part(span.spread ? 0.5 : 0))
        .accessibilityAction(.escape, shut)
    }
    private func shut() { withAnimation(Motion.carry) { table.red = nil } }
    /// Held upright the glass is wide, but a line of reading isn't.
    private var measure: Double { min(span.measure, 440) }

    // MARK: Open: two facing pages

    private var spread: some View {
        // Lists of books and threads have both pages.
        let alone = volume.section == nil && volume.way != .newest, page = span.page
        return ZStack(alignment: .topLeading) {
            Ground()
            ZStack { left.transition(.over) }.frame(width: alone ? span.size.width : page, height: span.size.height).clipped()
            if !alone { ZStack { right.background { Ground() }.transition(.over) }.frame(width: page, height: span.size.height).offset(x: page) }
            Group {
                if volume.followed > 1 || threadID != nil && volume.held != nil { Act("Back", font: .word) { volume.back() } }
                else if volume.section != nil { Act("Back", font: .word) { volume.up() } }
                else { Act("Library", font: .word, action: shut) }
            }
            .atFoot(span)
            if !alone, let p = shown { PassageWords(passage: p).atFoot(span).offset(x: page) }
        }
    }
    @ViewBuilder private var left: some View {
        switch volume.section {
        case .book(let id): BookWall(id: id, span: span, shown: shown?.id).background { Ground() }.id(id)
        case .thread(let id): if let t = thread(id) { ThreadPage(thread: t, span: span).background { Ground() }.id(id) }
        default: root.background { Ground() }.id(volume.way)
        }
    }
    @ViewBuilder private var right: some View {
        if let p = shown { PassagePage(passage: p, span: span).id(p.id) }
        else if let id = threadID, let t = thread(id) { ThreadEssay(thread: t, span: span).id(id) }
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
        ZStack(alignment: .topLeading) {
            switch stop {
            case nil: ZStack { root.background { Ground() }.id(volume.way).transition(.over) }
            case .book(let id): BookWall(id: id, span: span)
            case .thread(let id): if let t = thread(id) { ThreadPage(thread: t, span: span, whole: true) }
            case .passage(let id): if let p = volume.passage(id, in: book) { PassagePage(passage: p, span: span) }
            }
            Group {
                if case .passage(let id) = stop, let p = volume.passage(id, in: book) { PassageWords(passage: p, back: volume.back) }
                else if stop == nil { Act("Library", font: .word, action: shut) } else { Act("Back", font: .word) { volume.back() } }
            }
            .atFoot(span)
        }
        .frame(width: span.size.width, height: span.size.height, alignment: .topLeading)
    }

    @ViewBuilder private var root: some View {
        switch volume.way {
        case .newest: Wall(span: span, shown: span.spread ? shown?.id : nil)
        case .books: BookList(span: span)
        case .threads: ThreadList(span: span)
        }
    }
}

/// The three ways in. The one you've taken is the title of the page.
struct Ways: View {
    @Environment(Desk.self) private var desk
    @Environment(Volume.self) private var volume
    var body: some View {
        HStack(spacing: 22) {
            ForEach(Volume.Way.allCases, id: \.self) { way in
                let on = volume.way == way
                Button { if !on { Feel.notch(); volume.turn(to: way) } } label: { Text(way.rawValue).font(.book(20)).foregroundStyle(on ? desk.look.ink.color : desk.look.faint.color).fixedSize().frame(minHeight: 44).contentShape(.rect.inset(by: -8)) }
                    .buttonStyle(Press()).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// A page that scrolls. Words fade as they reach the head and the foot, and what hangs in the margins isn't cut off.
struct Leaf<What: View>: View {
    let span: Span
    @ViewBuilder let what: What
    var body: some View {
        ScrollView { VStack(alignment: .leading, spacing: 0) { what }.padding(.top, span.top - 10).padding(.bottom, 84).padding(.horizontal, span.side).frame(maxWidth: .infinity, alignment: .topLeading) }
            .scrollIndicators(.hidden)
            .fading()
    }
}
