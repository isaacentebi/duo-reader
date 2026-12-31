import SwiftUI

/// Looks for words in a whole book, away from the main thread, so typing never waits.
actor Finder {
    /// A place the words appear, with the sentence around them.
    struct Hit: Identifiable, Hashable { let passage: Passage, excerpt: Range<Int>, before: String, words: String, after: String; var id: Int { passage.section << 32 | passage.start } }
    struct Chapter: Identifiable, Hashable { let id: Int, title: String; var hits: [Hit] }
    struct Found { var chapters: [Chapter] = [], count = 0 }

    private let item: Item, text: [SectionText], places: [(section: Int, offset: Int, title: String)]
    private lazy var sections: [NSString] = text.map { s in
        // One flat run of UTF-16, which is what the search engine reads fastest.
        let flat = Array(s.text.utf16)
        return NSString(characters: flat, length: flat.count)
    }

    init(_ item: Item, _ text: [SectionText]) {
        self.item = item; self.text = text
        var path: [Item.Heading] = [], places: [(section: Int, offset: Int, title: String)] = []
        for h in item.contents where !h.isNumeral {
            path.removeAll { $0.depth >= h.depth }
            if h.title == item.title { continue }
            path.append(h)
            places.append((h.section, h.offset, path.suffix(2).map(\.pointed).joined(separator: ", ")))
        }
        self.places = places
    }

    private static func pattern(_ words: String) -> NSRegularExpression? {
        let bits = words.split { !$0.isLetter && !$0.isNumber }.map { NSRegularExpression.escapedPattern(for: String($0)) }
        return bits.isEmpty ? nil : try? NSRegularExpression(pattern: bits.joined(separator: "[^\\p{L}\\p{N}]+"), options: .caseInsensitive)
    }
    private static func letter(_ c: unichar) -> Bool { Unicode.Scalar(c).map { CharacterSet.alphanumerics.contains($0) } ?? true }

    /// Everywhere the words begin, by chapter. Shows the first `most` in full and counts the rest.
    func search(_ words: String, most: Int = 1000) throws -> Found {
        guard let pattern = Self.pattern(words) else { return Found() }
        var starts: [(Int, NSRange)] = [], inside: [(Int, NSRange)] = [], total = 0, within = 0
        for (i, s) in sections.enumerated() {
            try Task.checkCancellation()
            pattern.enumerateMatches(in: s as String, range: NSRange(location: 0, length: s.length)) { m, _, stop in
                guard let r = m?.range else { return }
                if r.location == 0 || !Self.letter(s.character(at: r.location - 1)) { total += 1; if starts.count < most { starts.append((i, r)) } }
                else { within += 1; if inside.count < most { inside.append((i, r)) } }
                if total & 1023 == 1023, Task.isCancelled { stop.pointee = true }
            }
        }
        try Task.checkCancellation()
        // Words that begin with what you typed; if there are none, words that contain it.
        let hits = total > 0 ? starts : inside
        var out = Found(count: total > 0 ? total : within)
        for (i, r) in hits {
            let k = chapter(i, r.location), hit = sentence(i, r)
            if out.chapters.last?.id == k { out.chapters[out.chapters.count - 1].hits.append(hit) }
            else { out.chapters.append(.init(id: k, title: places.indices.contains(k) ? places[k].title : text[i].title, hits: [hit])) }
        }
        return out
    }

    /// Where a quotation comes from. Forgives dropped words at the ends, and anything the quoter left out with dots.
    func place(of quote: String) -> Passage? {
        let parts = quote.replacing("...", with: "…").split(separator: "…").map(String.init).filter { $0.count > 8 }.sorted { $0.count > $1.count }
        for words in (parts.isEmpty ? [quote] : parts) {
            let bits = words.split(whereSeparator: \.isWhitespace)
            for some in [bits[...], bits.prefix(8), bits.suffix(8)] where some.count > 1 || bits.count == 1 {
                guard let pattern = Self.pattern(some.joined(separator: " ")) else { continue }
                for (i, s) in sections.enumerated() {
                    guard let r = pattern.firstMatch(in: s as String, range: NSRange(location: 0, length: s.length))?.range else { continue }
                    return .init(section: i, start: r.location, end: r.upperBound, text: s.substring(with: r))
                }
            }
        }
        return nil
    }

    func context(for passage: Passage) -> Hit {
        sentence(passage.section, NSRange(location: passage.start, length: passage.end - passage.start))
    }

    private func chapter(_ section: Int, _ offset: Int) -> Int {
        var low = 0, high = places.count
        while low < high { let mid = (low + high) / 2; if (places[mid].section, places[mid].offset) <= (section, offset) { low = mid + 1 } else { high = mid } }
        return low - 1
    }

    private func sentence(_ i: Int, _ r: NSRange) -> Hit {
        let s = sections[i], reach = 130
        func ends(_ k: Int) -> Bool { [0x2E, 0x21, 0x3F, 0x0A].contains(s.character(at: k)) }      // . ! ? and a new line
        var from = r.location, to = r.upperBound, cutFront = false, cutBack = false
        while from > 0, !(ends(from - 1) && (s.character(at: from - 1) == 0x0A || !Self.letter(s.character(at: from)))) { from -= 1; if r.location - from > reach { cutFront = true; break } }
        while to < s.length, s.character(at: to) != 0x0A { to += 1; if ends(to - 1), to >= s.length || !Self.letter(s.character(at: to)) { break }; if to - r.upperBound > reach { cutBack = true; break } }
        // Take the quotation mark that closes the sentence, and never cut a word in two.
        if !cutBack, to < s.length, [0x201D, 0x2019].contains(s.character(at: to)) { to += 1 }
        if cutFront { while from < r.location, Self.letter(s.character(at: from)) { from += 1 } }
        if cutBack { while to > r.upperBound, Self.letter(s.character(at: to - 1)) { to -= 1 } }
        func tidy(_ a: Int, _ b: Int) -> String { s.substring(with: NSRange(location: a, length: b - a)).split(omittingEmptySubsequences: false, whereSeparator: \.isWhitespace).reduce(into: "") { $0 += $1.isEmpty ? "" : ($0.isEmpty ? "" : " ") + $1 } }
        let front = tidy(from, r.location).trimmingCharacters(in: CharacterSet(charactersIn: " ”’)")), back = tidy(r.upperBound, to)
        let gap = r.location > 0 && [0x20, 0x0A, 0xA0].contains(s.character(at: r.location - 1)), after = r.upperBound < s.length && [0x20, 0x0A, 0xA0].contains(s.character(at: r.upperBound))
        return Hit(passage: .init(section: i, start: r.location, end: r.upperBound, text: s.substring(with: r)), excerpt: from..<to,
                   before: (cutFront ? "…" : "") + front + (gap && !front.isEmpty ? " " : ""), words: tidy(r.location, r.upperBound), after: (after && !back.isEmpty ? " " : "") + back + (cutBack ? "…" : ""))
    }
}

nonisolated extension Item {
    /// Where a passage is from, as a printer would put it: the chapter, and its section if the book numbers them.
    func cited(_ place: Place) -> String {
        let path = headings(at: place).filter { $0.title != title }
        return path.isEmpty ? title : path.suffix(2).map(\.pointed).joined(separator: ", ")
    }
}
nonisolated extension Item.Heading {
    /// "I: Prejudices" is how a file says it. A page would put a point between them.
    var pointed: String { title.replacing(/^([IVXLC]+|\d+)[:.]\s+/) { "\($0.1) · " } }
    /// "12", "XIV", "65A", "2.0121": a number with no name.
    var isNumeral: Bool { title.count <= 9 && title.wholeMatch(of: /(\d[\d.]*[A-Za-z]?|[IVXLC]+)[.:)]?/) != nil }
}

/// What you're looking for in this book. It outlives the panel, so you can look at one place and come back for the next.
@Observable final class Search {
    enum Tab: String, CaseIterable { case route = "Route", contents = "Chapters", highlights = "Highlights", find = "Search" }
    // The sheet becomes a new card when the phone opens; keep its place with the search.
    var tab = Tab.contents
    var words = "" { didSet { if words != oldValue { look() } } }
    private(set) var found = Finder.Found()
    private(set) var answered = ""          // the words `found` belongs to
    private let reader: Reader
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var left: Date?

    init(_ reader: Reader) {
        self.reader = reader
        if reader.guide.available { tab = .route }
    }

    var asking: Bool { words.contains { $0.isLetter || $0.isNumber } }
    private func look() {
        work?.cancel()
        guard asking else { found = .init(); answered = ""; return }
        let words = words
        work = Task {
            guard let finder = await reader.companion.finder(), let found = try? await finder.search(words), !Task.isCancelled else { return }
            self.found = found; answered = words
        }
    }
    func leave() { left = .now }
    /// Come back soon and your results are still there. Come back later and it's a fresh page.
    func come() {
        if let left, Date.now.timeIntervalSince(left) > 300 { words = ""; tab = reader.guide.available ? .route : .contents }
        left = nil
    }
}
