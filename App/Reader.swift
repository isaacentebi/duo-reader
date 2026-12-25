import SwiftUI

/// Whatever is drawing the pages: the text engine, or a PDF.
protocol Pages: AnyObject {
    var view: UIView { get }
    func arrange(_ look: Look, _ sheet: Sheet)
    func turn(_ forward: Bool) async
    func go(_ section: Int, _ offset: Int) async
    func go(_ heading: Item.Heading) async
    func flash(_ passage: Passage) async
    func paint(_ marks: [Item.Mark])
    func visible() async -> (section: Int, offset: Int, text: String)
    func sentences(_ section: Int, from offset: Int) async -> [Sentence]
    func say(_ section: Int, _ sentence: Sentence?) async
}

/// The size and shape of the page on the current screen.
nonisolated struct Sheet: Equatable {
    var pages = 1
    var left = 30.0, width = 400.0, gap = 60.0        // outer margin, line length, and the space between two pages' text
    var top = 40.0, height = 600.0
    var bottom = 44.0
    var matte = false
}
nonisolated struct Sentence: Hashable { var start: Int, end: Int, text: String }
nonisolated struct Passage: Codable, Hashable { var section: Int, start: Int, end: Int, text: String }

/// One open book.
@Observable final class Reader: Identifiable {
    enum Ask { case explain, ask, mark }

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
    var ready = false
    var chrome = false
    var turning = false             // a sheet is in the air
    var talking = false             // the conversation is open
    var note: Note?
    var picture: Picture?
    struct Note: Identifiable { let text, href: String; var id: String { text } }
    struct Picture: Identifiable { let id: URL }

    private var pace = UserDefaults.standard.object(forKey: "pace") as? Double ?? 1100   // characters a minute
    private var turned: (at: Date, end: Int)?

    init(_ item: Item, library: Library) {
        self.library = library
        self.item = item
        self.item.opened = .now
        text = (try? JSONDecoder().decode([SectionText].self, from: Data(contentsOf: item.folder.appending(path: "text.json")))) ?? []
        pages = item.kind == .pdf ? PDFPages(self) : WebPages(self)
        companion = Companion(self)
        narrator = Narrator(self)
        library.save(self.item)
    }

    // MARK: Where you are

    func arrived(section: Int, offset: Int, end: Int, length: Int, col: Int, cols: Int, up: Int) {
        if let turned, section == item.place.section, offset == turned.end {
            let minutes = Date.now.timeIntervalSince(turned.at) / 60, read = Double(end - offset)
            // Learn your pace from real page turns, ignoring skims and coffee breaks.
            if minutes > 0.08, minutes < 5, read > 200 { pace = pace * 0.88 + (read / minutes) * 0.12; UserDefaults.standard.set(pace, forKey: "pace") }
        }
        turned = (.now, end)
        (self.end, self.length, self.col, self.cols, self.up) = (end, max(1, length), col, cols, up)
        ready = true
        item.place = .init(section: section, offset: offset)
        measure()
        library.keep(item)
    }

    private func measure() {
        let total = text.reduce(0) { $0 + $1.text.utf16.count }
        guard total > 0 else { return }
        let last = item.place.section == text.count - 1 && end >= length
        item.progress = last ? 1 : Double(text.prefix(item.place.section).reduce(0) { $0 + $1.text.utf16.count } + item.place.offset) / Double(total)
    }

    func indexed(_ sections: [String], contents: [Item.Heading]) {
        item.contents = contents
        text = sections.enumerated().map { i, s in SectionText(title: item.whereabouts(.init(section: i, offset: contents.first { $0.section == i }?.offset ?? 0)), text: s) }
        try? JSONEncoder().encode(text).write(to: item.folder.appending(path: "text.json"), options: .atomic)
        measure()
        library.save(item)
    }

    /// The book goes back on the shelf, with its place marked.
    func close() { narrator.stop(); companion.voice.stop(); library.save(item) }

    var chapter: String { item.chapter(at: item.place) }
    var minutesLeft: Int {
        let next = item.contents.first { $0.depth == 0 && $0.section == item.place.section && $0.offset > item.place.offset }
        let stop = item.kind == .book ? next?.offset ?? length : length
        return max(1, Int((Double(stop - item.place.offset) / pace).rounded(.up)))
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

    func act(_ ask: Ask, on passage: Passage) {
        switch ask {
        case .mark: mark(passage, talk: false)
        case .ask: companion.attached = passage; open()
        case .explain: open(); companion.ask("Explain this to me.", about: passage)
        }
    }

    func open() { withAnimation(.smooth(duration: 0.3)) { talking = true; chrome = false } }

    func mark(_ p: Passage, talk: Bool) {
        item.marks.append(.init(section: p.section, start: p.start, end: p.end, text: p.text, talk: talk))
        pages.paint(item.marks); library.save(item)
    }
    func unmark(_ id: String) {
        item.marks.removeAll { $0.id == id }
        pages.paint(item.marks); library.save(item)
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
