import SwiftUI

/// Whatever is drawing the pages: the text engine, or a PDF.
protocol Pages: AnyObject {
    var view: Stand { get }
    func arrange(_ look: Look, _ sheet: Sheet)
    func turn(_ forward: Bool) async
    func go(_ section: Int, _ offset: Int) async
    func go(_ heading: Item.Heading) async
    func flash(_ passage: Passage) async
    func paint(_ marks: [Item.Mark])
    func visible() async -> (section: Int, offset: Int, text: String)
    func take(as hue: Hue?) async -> Passage?       // the words you've chosen, letting go of them, and highlighted if you say in what
    func hold(_ on: Bool)               // taps go to the controls, not the page
    func say(_ section: Int, _ sentence: Sentence?) async
    func box(_ passage: Passage) async -> CGRect?   // where these words are on the screen, if they're on it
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
    private func fits(_ size: CGSize) -> Bool { abs(size.width - bounds.width) < 1 && abs(size.height - bounds.height) < 1 }
    override func layoutSubviews() {
        super.layoutSubviews()
        // Its new size at once too, or the page beside it shows at the edge while the phone is turning.
        if page.frame != bounds { UIView.performWithoutAnimation { page.frame = bounds; page.layoutIfNeeded() } }
        if !fits(laid) { hide() }
    }
    /// At once, whatever else is being animated: turning the phone would have it fade.
    func hide() { laid = .zero; page.layer.removeAllAnimations(); UIView.performWithoutAnimation { page.alpha = 0 } }
    func show(on size: CGSize) {
        guard fits(size) else { return }
        laid = size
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
}
nonisolated struct Sentence: Hashable { var start: Int, end: Int, text: String }
nonisolated struct Passage: Codable, Hashable { var section: Int, start: Int, end: Int, text: String
    /// The same words, give or take one at either end. Nobody chooses a passage twice to the letter.
    func near(_ p: Passage) -> Bool { section == p.section && Double(min(end, p.end) - max(start, p.start)) >= 0.8 * Double(max(end, p.end) - min(start, p.start)) }
}

/// One open book.
@Observable final class Reader: Identifiable {
    enum Ask { case explain, ask, copy, look, mark(Hue) }

    let library: Library
    private(set) var item: Item
    var id: String { item.id }
    private(set) var text: [SectionText] = []
    private(set) var pages: (any Pages)!
    private(set) var companion: Companion!
    private(set) var narrator: Narrator!

    private(set) var end = 0
    private(set) var length = 1
    private(set) var col = 0
    private(set) var cols = 1
    private(set) var up = 1
    private(set) var opens = false      // the page you're on begins a chapter
    private(set) var numbers: Numbers?
    /// The screen the page has been set for. Until that's the one in your hand the page isn't shown, or you'd see it in the
    /// wrong place and then see it move.
    private(set) var laid = CGSize.zero
    var chrome = false { didSet { pages.hold(chrome || held != nil) } }
    var held: Held? { didSet { pages.hold(chrome || held != nil); if held == nil { Self.lowerKeyboard() } } }
    /// You've turned past the last page.
    var done = false
    var chosen: CGRect?             // where the words you're choosing are
    var term: Term?
    struct Term: Identifiable { let id: String }
    /// Where you were before you jumped somewhere else, until you turn a page there.
    private(set) var back: (place: Item.Place, name: String)?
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
    struct Note: Identifiable { let text, href: String; var at: CGPoint?; var id: String { text } }
    struct Picture: Identifiable { let id: URL; var from: CGRect? }
    /// A highlight you've touched, and where it is on the screen.
    struct Held: Equatable { var mark: Item.Mark, at: CGRect }
    /// Where the words you're talking about are. The answer goes to the other side of the fold, so it never covers them.
    private(set) var about: CGRect?
    private var words: Passage?
    /// How many pages each chapter takes in one way of setting the book, and which page each heading falls on.
    struct Numbers: Codable { var shape: String, cols: [Int], places: [[Int]] }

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
        pages = item.kind == .pdf ? PDFPages(self) : WebPages(self)
        companion = Companion(self)
        narrator = Narrator(self)
        library.save(record)
        Task { await loaded() }
    }

    /// What goes on the shelf. Looking something up doesn't move your bookmark, unless you read on from there.
    private var record: Item {
        guard let visit, item.place.section == visit.at.section, abs(item.place.offset - visit.at.offset) < 4000 else { return item }
        var kept = item
        (kept.place, kept.progress, kept.opened, kept.begun) = (visit.was.place, visit.was.progress, visit.was.opened, visit.was.begun)
        return kept
    }

    /// The book's plain text, read in the background so opening it waits for nothing.
    func loaded() async {
        if reading == nil {
            let file = item.folder.appending(path: "text.json")
            reading = Task.detached(priority: .userInitiated) { (try? JSONDecoder().decode([SectionText].self, from: Data(contentsOf: file))) ?? [] }
        }
        let found = await reading!.value
        if text.isEmpty {
            text = found; measure()
            // The library draws the same line, so it goes by the same count.
            let sizes = found.map { $0.text.utf16.count }
            if !sizes.isEmpty, item.lengths != sizes { item.lengths = sizes }
        }
    }
    /// The same, for a book so new it's still being read through.
    func known() async {
        await loaded()
        for _ in 0..<300 where text.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
    }
    private var reading: Task<[SectionText], Never>?

    // MARK: Where you are

    func arrived(section: Int, offset: Int, end: Int, length: Int, col: Int, cols: Int, up: Int, opens: Bool = false, turned byHand: Bool = false) {
        if byHand, back != nil { withAnimation(Motion.touch) { back = nil } }
        if let turned, section == item.place.section, offset == turned.end {
            let minutes = Date.now.timeIntervalSince(turned.at) / 60, read = Double(end - offset)
            // Learn your pace from real page turns, ignoring skims and coffee breaks.
            if minutes > 0.08, minutes < 5, read > 200, read / minutes < 2600 { pace = pace * 0.88 + (read / minutes) * 0.12; UserDefaults.standard.set(pace, forKey: "reading pace") }
        }
        turned = (.now, end)
        (self.end, self.length, self.col, self.cols, self.up) = (end, max(1, length), col, cols, up)
        self.opens = opens && col == 0
        if held != nil { held = nil }
        item.place = .init(section: section, offset: offset)
        measure()
        library.keep(record)
    }

    /// The page is set for this screen, and what stands beside its words goes where they are now.
    func settled(on screen: CGSize, holding mark: Item.Mark? = nil) async {
        if let mark, let at = await pages.box(mark.passage) { held = .init(mark: mark, at: at) }
        if talking, let words, let at = await pages.box(words) { about = at }
        laid = screen
        pages.view.show(on: screen)
    }
    func unsettled() { laid = .zero; chosen = nil; pages.view.hide() }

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
        measure()
        library.save(record)
    }

    /// The book goes back on the shelf, with its place marked.
    func close() { narrator.stop(); companion.voice.stop(); library.save(record); closed?() }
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
        item.kind == .pdf ? col + 1 : numbers.map { $0.cols.prefix(section).reduce(0, +) + col + 1 }
    }
    var number: Int? { number(section: item.place.section, col: col) }
    var last: Int? { item.kind == .pdf ? cols : numbers.map { $0.cols.reduce(0, +) } }
    func number(of heading: Item.Heading) -> Int? {
        if item.kind == .pdf { return heading.section + 1 }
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
                return (item.chapter(at: .init(section: i, offset: left)), item.kind == .pdf ? i + 1 : page)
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
        // Words you asked about open what was said. Touch them again beside it, and there's everything else you can do.
        if mark.talk, let said = companion.said(about: mark.passage), !talking || companion.showing != said.id { companion.show(said); return open(about: spot, mark.passage) }
        withAnimation(Motion.settle) { held = .init(mark: mark, at: spot) }
    }
    /// You've reached the end.
    func finished() {
        if item.finished == nil { item.finished = .now; library.keep(record) }
        withAnimation(Motion.carry) { done = true }
    }
    func think(_ words: String, on id: String) {
        guard let i = item.marks.firstIndex(where: { $0.id == id }) else { return }
        item.marks[i].thought = words.isEmpty ? nil : words
        pages.paint(item.marks); library.save(record)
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
        let stop = item.kind == .book ? next?.offset ?? length : length
        return max(1, Int((Double(stop - item.place.offset) / pace).rounded(.up)))
    }

    /// Goes somewhere else in the book, remembering the way back.
    func leap(_ go: @escaping () async -> Void) {
        let from = back ?? (item.place, number.map { "\($0)" } ?? "\(Int(item.progress * 100))%"), section = item.place.section, page = col
        Task {
            await go()
            if item.place.section != section || col != page { withAnimation(Motion.settle) { back = from } }
        }
    }
    func goBack() { guard let to = back?.place else { return }; withAnimation(Motion.touch) { back = nil }; Task { await pages.go(to.section, to.offset) } }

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
        case .copy: UIPasteboard.general.string = passage.text; Feel.keep()
        case .look: term = .init(id: passage.text)
        case .mark(let hue): mark(passage, hue: hue); Feel.mark()
        case .ask: open(about: spot ?? held?.at, passage); companion.attached = passage
        case .explain:
            open(about: spot ?? held?.at, passage)
            // Once is enough. What it said is still there.
            if let said = companion.said(about: passage, explained: true) { companion.show(said) } else { companion.ask(Companion.explain, about: passage) }
        }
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
    func shut() { companion.voice.stop(); companion.attached = nil; companion.showing = nil; withAnimation(Motion.carry) { talking = false; unread = companion.busy } }

    /// Marking the same words twice adds to the mark that's there, so a note or a tie to another book is never lost.
    /// Without a colour, it's a passage you've asked about.
    func mark(_ p: Passage, hue: Hue? = nil) {
        if let i = item.marks.firstIndex(where: { $0.section == p.section && $0.start == p.start && $0.end == p.end }) {
            if let hue { item.marks[i].hue = hue; item.marks[i].talk = false } else { item.marks[i].asked = true }
        } else {
            var mark = Item.Mark(section: p.section, start: p.start, end: p.end, text: p.text, talk: hue == nil)
            if hue == nil { mark.asked = true }
            mark.hue = hue
            item.marks.append(mark)
        }
        pages.paint(item.marks); library.save(record)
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

    /// A part of the book, sentence by sentence, for reading aloud.
    func sentences(_ section: Int, from offset: Int) -> [Sentence] {
        guard text.indices.contains(section) else { return [] }
        let words = text[section].text
        var out: [Sentence] = []
        words.enumerateSubstrings(in: words.startIndex..., options: .bySentences) { s, r, _, _ in
            let n = NSRange(r, in: words)
            if let s, n.upperBound > offset, s.contains(where: { $0.isLetter || $0.isNumber }) { out.append(.init(start: n.location, end: n.location + s.trimmingCharacters(in: .whitespacesAndNewlines).utf16.count, text: s.split(whereSeparator: \.isWhitespace).joined(separator: " "))) }
        }
        return out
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
