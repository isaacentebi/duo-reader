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
    /// What the right-hand page shows until you pick something.
    var lead: String?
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
        .transition(.part(span.fold / span.size.width))
        .accessibilityAction(.escape, shut)
    }
    private func shut() { withAnimation(Motion.carry) { table.red = nil } }
    /// Held upright the glass is wide, but a line of reading isn't.
    private var measure: Double { min(span.measure, 440) }

    // MARK: Open: two facing pages

    private var spread: some View {
        let half = span.fold, alone = volume.section == nil && volume.way == .threads
        return ZStack(alignment: .topLeading) {
            Ground()
            ZStack { left.transition(.over) }.frame(width: alone ? span.size.width : half, height: span.size.height).clipped()
            if !alone { ZStack { right.background { Ground() }.transition(.over) }.frame(width: half, height: span.size.height).offset(x: half) }
            Group {
                if volume.followed > 1 || threadID != nil && volume.held != nil { Act("Back", font: .text) { volume.back() } }
                else if volume.section != nil { Act("Back", font: .text) { volume.up() } }
                else { Act("Library", font: .text, action: shut) }
            }
            .modifier(AtFoot(span: span))
            if !alone, let p = shown { PassageWords(passage: p).padding(.leading, span.side).padding(.trailing, span.side).frame(width: half).modifier(AtFoot(span: span, side: 0)).offset(x: half) }
        }
        .onChange(of: first?.id, initial: true) { if !leading { volume.lead = first?.id } }
    }
    @ViewBuilder private var left: some View {
        switch volume.section {
        case .book(let id): BookWall(id: id, span: span).background { Ground() }.id(id)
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
    /// The passage on the right: the one you picked, or until then wherever it fell open.
    private var shown: Commonplace.Passage? { volume.held.flatMap { volume.passage($0, in: book) } ?? (threadID == nil ? first : nil) }

    /// Until you pick one, it falls open somewhere: at an older passage, a different one each day, and one with something to say if it can.
    /// The passage lying open belongs there, so it stays, whatever else has changed.
    private var leading: Bool {
        guard let p = volume.lead.flatMap(book.passage) else { return false }
        if case .book(let id) = volume.section { return p.item.id == id }
        return true
    }
    private var first: Commonplace.Passage? {
        if leading { return volume.lead.flatMap(book.passage) }
        var all = book.passages
        if case .book(let id) = volume.section { all = all.filter { $0.item.id == id } }
        let older = all.count > 5 ? Array(all.dropFirst(3)) : Array(all.suffix(1)), speaking = older.filter { !book.answers(to: $0.id).isEmpty }
        let from = (speaking.isEmpty ? older : speaking).sorted { $0.id < $1.id }
        return from.isEmpty ? nil : from[Int(Date.now.timeIntervalSinceReferenceDate / 86400) % from.count]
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
            HStack(spacing: 0) {
                if stop == nil { Act("Library", font: .text, action: shut) } else { Act("Back", font: .text) { volume.back() } }
                if case .passage(let id) = stop, let p = volume.passage(id, in: book) { Spacer(minLength: Gap.near); PassageWords(passage: p) }
            }
            .frame(maxWidth: 480, alignment: .leading).modifier(AtFoot(span: span))
        }
        .frame(width: span.size.width, height: span.size.height, alignment: .topLeading)
    }

    @ViewBuilder private var root: some View {
        switch volume.way {
        case .newest: Wall(span: span)
        case .books: BookList(span: span)
        case .threads: ThreadList(span: span)
        }
    }
}

/// Where the words at the foot of a screen stand. The same place everywhere.
struct AtFoot: ViewModifier {
    let span: Span
    var side: Double?
    func body(content: Content) -> some View { content.padding(.horizontal, side ?? span.side).padding(.bottom, 10).frame(height: span.size.height, alignment: .bottom) }
}

/// The three ways in. The one you've taken is the title of the page.
struct Ways: View {
    @Environment(Desk.self) private var desk
    @Environment(Volume.self) private var volume
    var body: some View {
        HStack(spacing: 24) {
            ForEach(Volume.Way.allCases, id: \.self) { way in
                let on = volume.way == way
                Button { if !on { Feel.notch(); volume.turn(to: way) } } label: { Text(way.rawValue).font(.book(27)).foregroundStyle(on ? desk.look.ink.color : desk.look.faint.mix(desk.look.paper, 0.35).color).fixedSize().frame(minHeight: 46).contentShape(.rect.inset(by: -8)) }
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
        ScrollView { what.padding(.top, span.top - 12).padding(.bottom, 92).padding(.horizontal, span.side).frame(maxWidth: .infinity, alignment: .topLeading) }
            .scrollIndicators(.hidden)
            .mask { VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 24)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 32)
                Color.clear.frame(height: 48)
            } }
    }
}
