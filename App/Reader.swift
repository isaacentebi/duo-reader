import SwiftUI

/// Whatever is drawing the pages: the text engine, or a PDF.
protocol Pages: AnyObject {
    var view: Stand { get }
    var host: UIView { get }            // what holds it on the screen
    func follow(_ href: String) async
    func arrange(_ look: Look, _ sheet: Sheet)
    func turn(_ forward: Bool) async
    func go(_ section: Int, _ offset: Int) async
    func go(_ heading: Item.Heading) async
    func flash(_ passage: Passage) async
    func paint(_ marks: [Item.Mark])
    func visible() async -> (section: Int, offset: Int, text: String)
    func take(as hue: Hue?) async -> Passage?       // the words you've chosen, letting go of them, and highlighted if you say in what
    func hold(_ on: Bool)               // taps go to the controls, not the page
    func box(_ passage: Passage) async -> CGRect?   // where these words are on the screen, if they're on it
    func sight() async -> Data?         // what's on the screen, for the brain to look at, if there's more to it than words
    func greet(_ names: [[Names.Spot]])   // where the names are that answer when they're touched
}

extension Pages {
    var host: UIView { view }
    func follow(_: String) async {}
    func sight() async -> Data? { nil }
}

/// What the page stands on. A page is only ever seen set for the screen it's on. The moment the screen changes it's gone, not a
/// frame of it in the wrong place, and it comes back once it has been set again.
final class Stand: UIView {
    let page = UIView()
    private var laid = CGSize.zero
    override init(frame: CGRect) {
        super.init(frame: frame)
        page.frame = bounds; page.alpha = 0; page.clipsToBounds = true
        addSubview(page)
    }
    required init?(coder _: NSCoder) { nil }
    override func layoutSubviews() {
        super.layoutSubviews()
        // Its new size at once too, or the page beside it shows at the edge while the phone is turning.
        if page.frame != bounds { UIView.performWithoutAnimation { page.frame = bounds; page.layoutIfNeeded() } }
        look()
    }
    func show(on size: CGSize) { laid = size; look() }
    func hide() { laid = .zero; look() }
    /// Seen or not follows from the two sizes and nothing else. While you're away iOS tries the app on in other sizes for its
    /// pictures and puts it back, and a page that had to be told to return would never hear of it.
    private func look() {
        let fits = abs(laid.width - bounds.width) < 1 && abs(laid.height - bounds.height) < 1
        guard fits != (page.alpha > 0) else { return }
        // Gone at once, whatever else is being animated: turning the phone would have it fade.
        guard fits else { page.layer.removeAllAnimations(); return UIView.performWithoutAnimation { page.alpha = 0 } }
        UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseOut, .allowUserInteraction, .beginFromCurrentState]) { self.page.alpha = 1 }
    }
}

/// The size and shape of the page on the current screen.
nonisolated struct Sheet: Equatable {
    var screen = CGSize.zero
    var pages = 1
    var left = 30.0, width = 400.0, gap = 60.0        // outer margin, line length, and the space between two pages' text
    var top = 40.0, height = 600.0
    var bottom = 44.0
    var clear = 0.0                                    // room for the camera at the end of the top line
    var open = false                                   // the inner screen, all of it
}
nonisolated struct Passage: Codable, Hashable { var section: Int, start: Int, end: Int, text: String
    /// The same words, give or take one at either end. Nobody chooses a passage twice to the letter.
    func near(_ p: Passage) -> Bool { section == p.section && Double(min(end, p.end) - max(start, p.start)) >= 0.8 * Double(max(end, p.end) - min(start, p.start)) }
}

/// One open book.
@Observable final class Reader: Identifiable {
    enum Ask { case idea, check, explain, ask, note, copy, look, show, remove, mark(Hue) }

    let library: Library
    private(set) var item: Item
    var id: String { item.id }
    private(set) var text: [SectionText] = [] {
        didSet {
            bookMap = text.isEmpty ? nil : Task.detached(priority: .utility) { [text] in ReadingMemory.Map(text) }
        }
    }
    private(set) var pages: (any Pages)!
    private(set) var companion: Companion!
    private(set) var whisper: Whisper!

    private(set) var end = 0
    private(set) var length = 1
    private(set) var col = 0
    private(set) var cols = 1
    private(set) var up = 1
    private(set) var opens = false      // the page you're on begins a chapter
    private(set) var numbers: Numbers?
    /// The pages in front of you are the authors' own, and so are their numbers.
    var original = false
    private(set) var moved = false      // you've turned a page since you opened it
    /// The screen the page has been set for. Until that's the one in your hand the page isn't shown, or you'd see it in the
    /// wrong place and then see it move.
    private(set) var laid = CGSize.zero
    var chrome = false { didSet { pages.hold(chrome || held != nil) } }
    var held: Held? {
        didSet {
            pages.hold(chrome || held != nil); if held == nil { Self.lowerKeyboard() }
            if held?.passing == true || oldValue?.passing == true, held?.mark != oldValue?.mark { pages.paint(item.marks + (held?.passing == true ? [held!.mark] : [])) }
        }
    }
    /// You've turned past the last page.
    var done = false
    var chosen: CGRect?             // where the words you're choosing are
    private(set) var name: Passage?  // the name in them
    private(set) var under: [Item.Mark] = []    // and what's already marked there
    /// The thought you're writing down.
    var idea: Entry?
    var term: Term?
    struct Term: Identifiable { let id: String }
    var back: Item.ReturnPoint? { item.returnPoint }
    private(set) var word: Passage?
    var talking = false { didSet { if !talking { Self.lowerKeyboard() } } }     // the conversation is open
    /// You closed the conversation while an answer was being written, or haven't read it yet.
    var unread = false
    /// A field that slides away while you're typing in it would leave its keyboard standing on the page.
    /// (Only a field: the page lets go of the words you've chosen when it's told to resign.)
    /// Never in the middle of what's going on: a card being swiped away is still working out its own place, and the keyboard
    /// going would ask it again before it's done, which SwiftUI doesn't survive.
    static func lowerKeyboard() { Task { UIApplication.shared.sendAction(#selector(UITextField.lower), to: nil, from: nil, for: nil) } }
    /// A passage being made into a picture to give away.
    var sharing: Commonplace.Passage?
    var note: Note?
    var picture: Picture?
    /// `ours` when it's Folio speaking, and not the book. `paper` when it's a reference to one.
    struct Note: Identifiable { let text, href: String; var at: CGPoint?, paper: Citation?, ours = false; var id: String { text } }
    /// `words` are what's printed with it, in a paper: what an idea about it hangs on.
    struct Picture: Identifiable { let id: URL; var from: CGRect?, words: Passage?, about: String?, source: URL?, credit: String? }
    /// A highlight you've touched, and where it is on the screen.
    struct Held: Equatable { var mark: Item.Mark, at: CGRect
        var name: Passage?      // whose name it is
        var passing = false     // you've only asked who it is, and nothing of it stays on the page
        var noting = false      // you're about to write beside it
    }
    /// Where the words you're talking about are. The answer goes to the other side of the fold, so it never covers them.
    private(set) var about: CGRect?
    private var words: Passage?
    /// Keep the passage in view on a fold, unless you've already read on past it.
    var focus: Passage? { idea?.idea.passage ?? held?.mark.passage ?? (talking ? words : nil) }
    /// How many pages each chapter takes in one way of setting the book, and which page each heading falls on.
    struct Numbers: Codable { var shape: String, cols: [Int], places: [[Int]] }

    let guide = ReadingGuide()
    var routeTime: String? { guide.route?.time(at: pace) }
    private var pace = UserDefaults.standard.object(forKey: "reading pace") as? Double ?? 1100   // characters a minute
    private var turned: (at: Date, end: Int)?
    /// The book as it was, if you only came to look something up, and what you came for.
    private let visit: (was: Item, at: Item.Place)?

    init(_ item: Item, library: Library, at spot: Item.Place? = nil) {
        self.library = library
        self.item = item
        visit = spot.map { (item, $0) }
        if let spot { self.item.place = spot }
        self.item.opened = .now
        self.item.begun = item.begun ?? .now
        pages = switch item.kind { case .pdf: PDFPages(self); case .paper: PaperPages(self); default: WebPages(self) }
        companion = Companion(self)
        whisper = Whisper(self)
        whisper.welcome(since: item.turned)
        library.save(record)
        Task { await Accounts.shared.prepareLookups() }
        Task { await loaded(); await whisper.learn() }
    }

    /// What goes on the shelf. Looking something up doesn't move your bookmark, unless you read on from there.
    private var record: Item {
        guard let visit, item.place.section == visit.at.section, abs(item.place.offset - visit.at.offset) < 4000 else { return item }
        var kept = item
        (kept.place, kept.progress, kept.opened, kept.begun, kept.turned) = (visit.was.place, visit.was.progress, visit.was.opened, visit.was.begun, visit.was.turned)
        return kept
    }

    /// The book's plain text, read in the background so opening it waits for nothing.
    func loaded() async {
        if reading == nil {
            let file = item.folder.appending(path: "text.json")
            reading = Task.detached(priority: .userInitiated) { (try? JSONDecoder().decode([SectionText].self, from: Data(contentsOf: file))) ?? [] }
        }
        let mine = reading, found = await mine!.value
        if text.isEmpty, mine == reading {
            text = found; measure()
            // The library draws the same line, so it goes by the same count.
            let sizes = found.map { $0.text.utf16.count }
            if !sizes.isEmpty, item.lengths != sizes { item.lengths = sizes }
            if laid != .zero { guide.start(self) }
        }
    }
    /// The same, for a book so new it's still being read through.
    func known() async {
        await loaded()
        for _ in 0..<300 where text.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
    }
    private var reading: Task<[SectionText], Never>?
    /// A long paper is in parts now, and will be read through again.
    func divided(_ names: [String]) {
        item.spine = names; item.lengths = nil; item.contents = []
        text = []; numbers = nil; reading = Task { [] }
        for old in ["text.json", "pages.json"] { try? FileManager.default.removeItem(at: item.folder.appending(path: old)) }
    }
    /// Whatever stood at a place in the whole of it goes to the same words in one of the parts.
    func settle(from was: Item) {
        guard !text.isEmpty else { return }
        let all = text.map { $0.text as NSString }
        func now(_ at: Int) -> (part: Int, offset: Int) {
            var left = at
            for (i, t) in all.enumerated() { if left < t.length || i == all.count - 1 { return (i, min(left, t.length)) }; left -= t.length }
            return (0, 0)
        }
        /// The count comes out a letter or two wrong here and there. The words themselves don't.
        func moved(_ p: Passage) -> Passage {
            let near = now(p.start), long = p.end - p.start
            let found = [near.part, near.part + 1, near.part - 1].filter(all.indices.contains).lazy.compactMap { i -> (Int, Int)? in
                let from = i == near.part ? max(0, near.offset - 600) : i < near.part ? max(0, all[i].length - 600) : 0, room = min(all[i].length - from, 1200 + long)
                let hits = sequence(first: all[i].range(of: p.text, options: .literal, range: NSRange(location: from, length: room))) { r in
                    let next = r.location + 1
                    return next + long > from + room ? nil : all[i].range(of: p.text, options: .literal, range: NSRange(location: next, length: from + room - next))
                }.prefix { $0.location != NSNotFound }
                return hits.map(\.location).min { abs($0 - near.offset) < abs($1 - near.offset) }.map { (i, $0) }
            }.first ?? near
            return .init(section: found.0, start: found.1, end: found.1 + long, text: p.text)
        }
        let place = now(was.place.offset)
        item.place = .init(section: place.part, offset: place.offset)
        for i in item.marks.indices { let p = moved(item.marks[i].passage); (item.marks[i].section, item.marks[i].start, item.marks[i].end) = (p.section, p.start, p.end) }
        if let point = back {
            let at = now(point.place.offset)
            item.returnPoint?.place = .init(section: at.part, offset: at.offset)
        }
        companion.moved(moved)
        measure(); library.save(record)
    }

    // MARK: Where you are

    func arrived(section: Int, offset: Int, end: Int, length: Int, col: Int, cols: Int, up: Int, opens: Bool = false, turned byHand: Bool = false, reflow: Bool = false, leaf: Int? = nil) {
        if !reflow { if (section, offset) != (item.place.section, item.place.offset) { whisper.forget() }; item.turned = .now }
        if let turned, section == item.place.section, offset == turned.end {
            let minutes = Date.now.timeIntervalSince(turned.at) / 60, read = Double(end - offset)
            // Learn your pace from real page turns, ignoring skims and coffee breaks.
            if minutes > 0.08, minutes < 5, read > 200, read / minutes < 2600 { pace = pace * 0.88 + (read / minutes) * 0.12; UserDefaults.standard.set(pace, forKey: "reading pace") }
        }
        turned = (.now, end)
        (self.end, self.length, self.col, self.cols, self.up) = (end, max(1, length), col, cols, up)
        self.opens = opens && col == 0
        if !reflow, held != nil { held = nil }
        if !reflow { moved = true }
        item.place = .init(section: section, offset: offset); item.leaf = leaf
        measure()
        library.keep(record)
    }

    @ObservationIgnored private var setting = 0
    /// The page is set for this screen, and what stands beside its words goes where they are now.
    func settled(on screen: CGSize) async {
        // A second fold can finish while the first is still finding the words.
        setting += 1
        let mine = setting, picked = held?.mark
        let at: CGRect? = if let picked { await pages.box(picked.passage) } else { nil }
        let topic: CGRect? = if let words = idea?.idea.passage ?? (talking ? words : nil) { await pages.box(words) } else { nil }
        guard setting == mine else { return }
        if let picked, held?.mark.id == picked.id {
            if let at { held!.at = at } else { held = nil }
        }
        if talking || idea != nil { about = topic }
        laid = screen
        pages.view.show(on: screen)
        guide.start(self)
    }
    func unsettled() { setting += 1; laid = .zero; chosen = nil; pages.view.hide() }

    @ObservationIgnored private(set) var bookMap: Task<ReadingMemory.Map, Never>?
    private func measure() {
        let total = text.reduce(0) { $0 + $1.text.utf16.count }
        guard total > 0 else { return }
        let last = item.place.section == text.count - 1 && end >= length
        item.progress = last ? 1 : Double(text.prefix(item.place.section).reduce(0) { $0 + $1.text.utf16.count } + item.place.offset) / Double(total)
    }

    func indexed(_ sections: [String], contents: [Item.Heading]) {
        item.contents = contents
        text = sections.enumerated().map { i, s in SectionText(title: item.whereabouts(.init(section: i, offset: contents.first { $0.section == i }?.offset ?? 0)), text: s) }
        item.lengths = sections.map(\.utf16.count)
        library.index(text, for: item)
        if laid != .zero { guide.start(self) }
        measure()
        library.save(record)
    }

    /// The book goes back on the shelf, with its place marked.
    func close() { companion.voice.stop(); library.save(record); away = true; whisper.farewell(); closed?() }
    @ObservationIgnored private var away = false
    @ObservationIgnored var closed: (() -> Void)?

    // MARK: Page numbers

    private var numbersFile: URL { item.folder.appending(path: "pages.json") }
    /// True if this way of setting the book has been counted before.
    func numbered(for shape: String) -> Bool {
        if numbers?.shape == shape { return true }
        numbers = nil
        let known = (try? JSONDecoder().decode([Numbers].self, from: Data(contentsOf: numbersFile))) ?? []
        guard let match = known.first(where: { $0.shape == shape }), match.cols.count == item.spine.count else { return false }
        withAnimation(Motion.settle) { numbers = match }
        return true
    }
    func number(_ n: Numbers) {
        withAnimation(Motion.settle) { numbers = n }
        let known = (try? JSONDecoder().decode([Numbers].self, from: Data(contentsOf: numbersFile))) ?? []
        try? JSONEncoder().encode(([n] + known.filter { $0.shape != n.shape }).prefix(4).map { $0 }).write(to: numbersFile, options: .atomic)
    }
    /// The number printed on a page. A PDF brings its own.
    func number(section: Int, col: Int) -> Int? {
        item.kind == .pdf || original ? col + 1 : numbers.map { $0.cols.prefix(section).reduce(0, +) + col + 1 }
    }
    /// Which of the authors' pages a place in the text is on.
    func page(of p: Guide.Point) -> Int? { original ? leaf(of: .init(section: p.section, offset: p.offset)) : nil }
    private func leaf(of place: Item.Place) -> Int? { (pages as? PaperPages)?.page(of: place).map { $0 + 1 } }
    var number: Int? { number(section: item.place.section, col: col) }
    var last: Int? { item.kind == .pdf || original ? cols : numbers.map { $0.cols.reduce(0, +) } }
    func number(of heading: Item.Heading) -> Int? {
        if item.kind == .pdf { return heading.section + 1 }
        if original { return leaf(of: .init(section: heading.section, offset: heading.offset)) }
        guard let numbers, let i = item.contents.filter({ $0.section == heading.section }).firstIndex(of: heading), numbers.places.indices.contains(heading.section), numbers.places[heading.section].indices.contains(i) else { return nil }
        return number(section: heading.section, col: numbers.places[heading.section][i])
    }

    /// Where the main chapters begin, from 0 to 1 through the book.
    var joints: [Double] {
        let sizes = text.map { $0.text.utf16.count }, total = Double(sizes.reduce(0, +))
        guard total > 0 else { return [] }
        // The outermost level that really divides the book up: some nest every chapter under the book's own title.
        for depth in 0...3 {
            let at = item.contents.filter { $0.depth == depth && text.indices.contains($0.section) }.map { Double(sizes.prefix($0.section).reduce(0, +) + $0.offset) / total }
            if at.count > 2, zip([0] + at, at + [1]).allSatisfy({ $1 - $0 < 0.45 }) { return at }
        }
        return []
    }
    /// What lies at a point in the book: its chapter and, once pages are counted, its number.
    func spot(at fraction: Double) -> (chapter: String, page: Int?) {
        var left = Int(Double(text.reduce(0) { $0 + $1.text.utf16.count }) * fraction)
        for (i, s) in text.enumerated() {
            let n = s.text.utf16.count
            if left < n || i == text.count - 1 {
                let page = fraction == 1 ? last : numbers.flatMap { $0.cols.indices.contains(i) ? number(section: i, col: Int(Double($0.cols[i]) * Double(left) / Double(max(1, n)))) : nil }
                return (item.chapter(at: .init(section: i, offset: left)), item.kind == .pdf ? i + 1 : original ? leaf(of: .init(section: i, offset: left)) : page)
            }
            left -= n
        }
        return (item.title, nil)
    }

    // MARK: Being touched

    /// The top of the page, or anywhere while something is open over it.
    func touched() {
        if held != nil { withAnimation(Motion.touch) { held = nil } }
        else { withAnimation(chrome ? Motion.touch : Motion.settle) { chrome.toggle() } }
    }
    func pick(_ id: String, at spot: CGRect) {
        guard let mark = item.marks.first(where: { $0.id == id }) else { return }
        // A name you've highlighted still says whose it is, unless you've had the words explained.
        let name = companion.said(about: mark.passage) == nil ? whisper.name(in: mark.passage) : nil
        name.map(whisper.who)
        withAnimation(Motion.settle) { held = .init(mark: mark, at: spot, name: name) }
    }
    /// You've reached the end.
    func finished() {
        if item.finished == nil { item.finished = .now; library.keep(record) }
        withAnimation(Motion.carry) { done = true }
    }
    /// What you write beside a passage is kept as you wrote it, there and then. A moment later it's tidied.
    func think(_ words: String, on id: String) {
        guard let mark = item.marks.first(where: { $0.id == id }), put(words, on: id, from: mark.thought) else { return }
        rough = nil
        guard !words.isEmpty else { return }
        tidying = id
        Task {
            let clean = await Tidy.up(words, beside: mark.text)
            if tidying == id { tidying = nil }
            if let clean, put(clean, on: id, from: words) { rough = (id, words) }
        }
    }
    /// Puts back what you wrote, as you wrote it.
    func untidy() { if let rough, let now = item.marks.first(where: { $0.id == rough.id })?.thought { _ = put(rough.words, on: rough.id, from: now) }; rough = nil }
    /// The note being tidied, and how the last one read before it was.
    private(set) var tidying: String?
    private(set) var rough: (id: String, words: String)?
    /// Only if what's there is still what was there: you may have written on meanwhile. The book may have been put down, and then
    /// this is an old copy of it.
    private func put(_ words: String, on id: String, from was: String?) -> Bool {
        guard var now = away ? library.item(item.id) : item, let i = now.marks.firstIndex(where: { $0.id == id && $0.thought == was }) else { return false }
        now.marks[i].thought = words.isEmpty ? nil : words
        if away { library.save(now) } else { item = now; pages.paint(item.marks); library.save(record) }
        return true
    }

    var chapter: String { item.chapter(at: item.place) }
    /// How far through the book a place is, 0 to 1.
    func along(_ section: Int, _ offset: Int) -> Double {
        let sizes = text.map { $0.text.utf16.count }, total = Double(sizes.reduce(0, +))
        return total > 0 ? Double(sizes.prefix(section).reduce(0, +) + offset) / total : 0
    }
    /// Your highlights, along the line of the whole book.
    var stretches: [BookLine.Stretch] { item.marks.compactMap { m in m.shade.map { let a = along(m.section, m.start); return .init(at: a...max(a, along(m.section, m.end)), hue: $0) } } }
    var minutesLeft: Int {
        let next = item.contents.first { $0.depth == 0 && $0.section == item.place.section && $0.offset > item.place.offset }
        // Of the chapter, in a book. Of all of it, in anything else.
        let left = item.kind == .book ? (next?.offset ?? length) - item.place.offset : length - item.place.offset + text.dropFirst(item.place.section + 1).reduce(0) { $0 + $1.text.utf16.count }
        return max(1, Int((Double(left) / pace).rounded(.up)))
    }

    /// Goes somewhere else in the book, remembering the way back.
    func leap(_ go: @escaping () async -> Void) {
        let from = back ?? .init(place: item.place, name: number.map { "\($0)" } ?? "\(Int(item.progress * 100))%"), section = item.place.section, page = col
        Task {
            await go()
            if back == nil, item.place.section != section || col != page {
                withAnimation(Motion.settle) { item.returnPoint = from }
                library.keep(record)
            }
        }
    }
    func dismissReturn() {
        withAnimation(Motion.touch) { item.returnPoint = nil }
        library.keep(record)
    }
    func goBack() {
        guard let to = back?.place else { return }
        Task { await pages.go(to.section, to.offset); dismissReturn() }
    }

    /// Jump to a point in the whole book, 0 to 1.
    func scrub(to fraction: Double) async {
        var left = Int(Double(text.reduce(0) { $0 + $1.text.utf16.count }) * fraction)
        for (i, s) in text.enumerated() {
            let n = s.text.utf16.count
            if left < n || i == text.count - 1 { return await pages.go(i, min(left, max(0, n - 1))) }
            left -= n
        }
    }

    // MARK: Marks

    /// You've touched a name. Touch it again, and it's put away.
    func meet(_ p: Passage, at spot: CGRect) {
        if chrome || held?.name == p { return touched() }
        whisper.who(p)
        withAnimation(Motion.settle) { held = .init(mark: .init(section: p.section, start: p.start, end: p.end, text: p.text, talk: true), at: spot, name: p, passing: true) }
    }
    func choose(_ p: Passage, at spot: CGRect) {
        name = whisper.name(in: p)
        word = name == nil && p.text.contains(where: \.isLetter) && !p.text.contains(where: \.isWhitespace) ? p : nil
        name.map(whisper.who)
        under = marks(under: p)
        withAnimation(Motion.touch) { held = nil; chrome = false; chosen = spot }
    }
    func act(_ ask: Ask) {
        let spot = chosen
        withAnimation(Motion.touch) { chosen = nil }
        Task {
            let hue: Hue? = if case .mark(let h) = ask { h } else { nil }
            guard let words: Passage = await pages.take(as: hue) else { return }
            act(ask, on: words, at: spot)
        }
    }
    func act(_ ask: Ask, on passage: Passage, at spot: CGRect? = nil) {
        switch ask {
        case .idea: jot(passage, at: spot ?? held?.at, paragraph: paragraph(around: passage))
        case .copy: UIPasteboard.general.string = passage.text; Feel.keep()
        case .look: term = .init(id: passage.text)
        case .mark(let hue): mark(passage, hue: hue); Feel.mark()
        case .remove: for m in marks(under: passage) { unmark(m.id) }
        case .note: note(beside: passage, at: spot ?? held?.at ?? .zero)
        case .show: open(about: spot ?? held?.at, passage); companion.ask(Companion.show, about: passage)
        case .ask: open(about: spot ?? held?.at, passage); companion.attached = passage
        case .check:
            open(about: spot ?? held?.at, passage)
            companion.ask("Check this against the paper.", about: passage)
        case .explain:
            open(about: spot ?? held?.at, passage)
            // Once is enough. What it said is still there.
            if let said = companion.said(about: passage, explained: true) { companion.show(said) } else { companion.ask(Companion.explain, about: passage) }
        }
    }

    func pageIdea(_ suggestion: String = "") {
        Task {
            let page = await pages.visible()
            jot(.init(section: page.section, start: page.offset, end: page.offset + page.text.utf16.count, text: page.text), at: nil)
            idea?.write(suggestion)
        }
    }

    /// A few chosen words need their sentence. Keep just the paragraph they belong to,
    /// with the exact selection marked, even if the paper is later taken off the shelf.
    private func paragraph(around passage: Passage) -> String? {
        guard text.indices.contains(passage.section), !passage.text.contains(where: \.isNewline) else { return nil }
        let all = text[passage.section].text as NSString
        guard passage.start >= 0, passage.start < passage.end, passage.end <= all.length else { return nil }
        let range = NSRange(location: passage.start, length: passage.end - passage.start)
        guard all.substring(with: range) == passage.text else { return nil }
        let part = all.paragraphRange(for: range)
        return all.substring(with: NSRange(location: part.location, length: passage.start - part.location))
            + "<<" + passage.text + ">>"
            + all.substring(with: NSRange(location: passage.end, length: NSMaxRange(part) - passage.end))
    }

    func jot(_ passage: Passage, at spot: CGRect?, image: URL? = nil, paragraph: String? = nil) {
        chrome = false; held = nil; chosen = nil
        about = spot
        idea = Entry(Idea(paper: item.id, title: item.title, link: item.link, passage: passage, image: image, paragraph: paragraph))
    }

    func open(about spot: CGRect? = nil, _ words: Passage? = nil) {
        about = spot; self.words = words
        withAnimation(Motion.carry) { talking = true; unread = false; chrome = false; held = nil; chosen = nil }
    }
    /// Back to an answer, beside the words it's about if they're still in front of you.
    func reopen() {
        Task {
            var at: CGRect?
            if let words { at = await pages.box(words) }
            open(about: at, words)
        }
    }
    /// Puts the conversation away. An answer still being written goes on, and says so at the foot of the page.
    func shut() {
        let exchange = companion.showing.flatMap { id in companion.exchanges.first { $0.id == id } } ?? companion.exchanges.last
        companion.voice.stop(); companion.attached = nil; companion.showing = nil
        withAnimation(Motion.carry) { talking = false; unread = companion.busy }
        if let passage = exchange?.question.passage, let answer = exchange?.answer, !answer.failed, !companion.busy,
           let page = pages as? WebPages {
            page.notice(passage, in: answer.text)
        }
    }

    /// What's marked in these words already, the one with most of them first.
    private func marks(under p: Passage) -> [Item.Mark] {
        func shared(_ m: Item.Mark) -> Int { min(m.end, p.end) - max(m.start, p.start) }
        return item.marks.filter { $0.section == p.section && shared($0) > 0 }.sorted { shared($0) > shared($1) }
    }
    /// Marking the same words again, or a few more round them, adds to the mark that's there, so a note or a tie to another book is
    /// never lost. Without a colour, it's a passage you've asked about.
    func mark(_ p: Passage, hue: Hue? = nil) {
        let same = marks(under: p).first { $0.passage.near(p) || hue != nil && p.start <= $0.start && p.end >= $0.end }
        if let i = item.marks.firstIndex(where: { $0.id == same?.id }) {
            if let hue { (item.marks[i].hue, item.marks[i].talk) = (hue, false); (item.marks[i].start, item.marks[i].end, item.marks[i].text) = (p.start, p.end, p.text) } else { item.marks[i].asked = true }
        } else {
            var mark = Item.Mark(section: p.section, start: p.start, end: p.end, text: p.text, talk: hue == nil)
            if hue == nil { mark.asked = true }
            mark.hue = hue
            item.marks.append(mark)
        }
        pages.paint(item.marks); library.save(record)
    }
    /// A note hangs on a highlight. If there isn't one there yet, it's made, in the colour you used last.
    private func note(beside p: Passage, at spot: CGRect) {
        func inside(_ m: Item.Mark) -> Bool { m.shade != nil && (min(m.end, p.end) - max(m.start, p.start)) * 2 >= p.end - p.start }
        if marks(under: p).first(where: inside) == nil { mark(p, hue: item.marks.last { $0.hue != nil }?.hue ?? .yellow) }
        guard let mark = marks(under: p).first(where: inside) else { return }
        withAnimation(Motion.settle) { held = .init(mark: mark, at: spot, noting: true) }
    }
    /// The conversation starts over. What you wrote beside a passage stays, as an ordinary highlight.
    func hushMarks() {
        for i in item.marks.indices where item.marks[i].talk && item.marks[i].thought?.isEmpty == false { item.marks[i].talk = false }
        item.marks.removeAll(where: \.talk)
        pages.paint(item.marks); library.save(record)
    }
    func unmark(_ id: String) {
        item.marks.removeAll { $0.id == id }
        pages.paint(item.marks); library.save(record)
    }

    /// Finds words anywhere in the book, forgiving quote marks and spacing.
    func find(_ words: String, limit: Int = 60, apart: Int = 0) -> [Passage] {
        let bits = words.split { !$0.isLetter && !$0.isNumber }.map { NSRegularExpression.escapedPattern(for: String($0)) }
        guard !bits.isEmpty, let search = try? NSRegularExpression(pattern: bits.joined(separator: "[^\\p{L}\\p{N}]+"), options: .caseInsensitive) else { return [] }
        var out: [Passage] = []
        for (i, s) in text.enumerated() {
            for m in search.matches(in: s.text, range: NSRange(location: 0, length: s.text.utf16.count)) {
                if let last = out.last, last.section == i, m.range.location - last.start < apart { continue }
                out.append(.init(section: i, start: m.range.location, end: m.range.upperBound, text: (s.text as NSString).substring(with: m.range)))
                if out.count == limit { return out }
            }
        }
        return out
    }

    func around(_ p: Passage, _ reach: Int) -> String {
        let s = text[p.section].text as NSString, from = max(0, p.start - reach), to = min(s.length, p.end + reach)
        return s.substring(with: s.rangeOfComposedCharacterSequences(for: NSRange(location: from, length: to - from))).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

private extension UITextField { @objc func lower() { resignFirstResponder() } }
private extension UITextView { @objc func lower() { resignFirstResponder() } }
