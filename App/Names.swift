import Foundation

/// Finding names in a book's text. It only looks at letters; which of them are someone or something is for the brain to say.
nonisolated enum Names {
    /// Someone, somewhere or something in a book, by every name the book gives it.
    struct Entry: Codable { var kind: Kind, names: [String], article: String? }
    enum Kind: String, Codable { case person, place, thing }
    struct Spot { var start, end, who: Int }
    struct Candidate { var name: String, times: Int, place: String }
    private struct Word { var start, end: Int, text: String, opens: Bool, joined: Bool, small = false }

    /// One kind of hyphen and one of apostrophe, whatever the printer used.
    static func plain(_ s: some StringProtocol) -> String { plain(Array(s.utf16)[...]) }
    private static func plain(_ s: ArraySlice<UInt16>) -> String {
        String(decoding: s.lazy.filter { $0 != 0xAD }.map { $0 == 0x2010 || $0 == 0x2011 ? 0x2D : $0 == 0x2019 ? 0x27 : $0 }, as: UTF16.self)
    }
    private static let joiners: Set<String> = ["of", "the", "de", "la", "le", "du", "des", "del", "della", "di", "da", "van", "von", "der", "den", "ter", "al", "el", "bin", "ibn"]
    private static func letter(_ u: UInt16) -> Bool { u < 0xC0 ? (u | 32) >= 97 && (u | 32) <= 122 : u < 0x2000 && u != 0xD7 && u != 0xF7 }
    private static func digit(_ u: UInt16) -> Bool { u >= 48 && u <= 57 }
    private static func tie(_ u: UInt16) -> Bool { u == 0x2D || u == 0x27 || u == 0x2019 || u == 0xAD || u == 0x2010 || u == 0x2011 }
    private static func capital(_ u: UInt16) -> Bool { u < 0xC0 ? u >= 65 && u <= 90 : Unicode.Scalar(u)?.properties.isUppercase == true }

    /// The words with a capital, and the little ones that hold a name together. `opens` a sentence; `joined` to the word before by
    /// a single space. Mawhrin-Skel is one word, and so is O’Brien. `lines`: in a PDF, the end of a line is a space. Any other
    /// small word is only kept if it's asked for.
    private static func words(_ all: [UInt16], lines: Bool, small wanted: Set<String> = [], lower: ((String, Int) -> Void)? = nil) -> [Word] {
        all.withUnsafeBufferPointer { all in
            var out: [Word] = [], i = 0, last = -1, bare = true
            let sizes = Set(wanted.map { $0.utf16.count })
            func space(_ u: UInt16) -> Bool { u == 32 || u == 0xA0 || lines && u == 10 }
            while i < all.count {
                guard letter(all[i]) else { i += 1; continue }
                let from = i
                while i < all.count, letter(all[i]) || i > from && (digit(all[i]) || tie(all[i]) && i + 1 < all.count && (letter(all[i + 1]) || digit(all[i + 1]))) { i += 1 }
                var end = i
                if end - from > 2, all[end - 1] | 32 == 115, all[end - 2] == 0x27 || all[end - 2] == 0x2019 { end -= 2 }       // Gurgeh’s
                let big = capital(all[from]), before = last, open = !bare
                last = end == i ? end : -1; bare = true       // nothing follows on from Gurgeh’s
                // Most words of a book are neither, and nothing more is done about them.
                if !big, lower == nil, end - from > 5, !sizes.contains(end - from) { continue }
                let text = plain(Array(all[from..<end])[...])
                if text == "I" { continue }
                // What stands between this word and the one before: a space, or the dot of Mr. and a space.
                let gap = before < 0 ? 9 : from - before
                let joined = open && space(all[from - 1]) && (gap == 1 || gap == 2 && all[before] == 46 && (out.last.map { $0.end == before && $0.text.count < 4 } ?? false))
                if big {
                    var k = from - 1
                    while k >= 0, space(all[k]) { k -= 1 }
                    out.append(.init(start: from, end: end, text: text, opens: k < 0 || !(letter(all[k]) || all[k] == 44), joined: joined)); bare = false
                } else {
                    lower?(text, from)
                    if joiners.contains(text) || wanted.contains(text) { out.append(.init(start: from, end: end, text: text, opens: false, joined: joined, small: true)); bare = false }
                }
            }
            return out
        }
    }

    /// Everything a book writes with a capital, the way it writes it, with how often and one of the places. And the words it uses
    /// again and again that no dictionary has, because it made them up.
    static func candidates(in all: [String], lines: Bool, limit: Int = 1100, unknown: ([String]) async -> [String]) async -> [Candidate] {
        var small: [String: Int] = [:], big: [String: Int] = [:], first: [String: (page: Int, start: Int)] = [:]
        let texts = all.map { Array($0.utf16) }
        let pages = texts.enumerated().map { n, text in words(text, lines: lines) { word, at in small[word, default: 0] += 1; if first[word] == nil { first[word] = (n, at) } } }
        for w in pages.joined() where !w.small && !w.opens { big[w.text, default: 0] += 1 }
        /// A capital that's only there because a sentence begins.
        func mere(_ w: Word) -> Bool { w.opens && big[w.text, default: 0] < max(1, small[w.text.lowercased(), default: 0]) }
        var seen: [String: (times: Int, page: Int, start: Int, end: Int, within: Bool)] = [:]
        for (n, page) in pages.enumerated() {
            var i = 0
            while i < page.count {
                guard !page[i].small, !mere(page[i]), !(page[i].opens && page[i].text.count > 1 && page[i].text == page[i].text.uppercased()) else { i += 1; continue }
                var j = i + 1, end = i
                while j < page.count, page[j].joined, j - i < 8 { if !page[j].small { end = j }; j += 1 }
                let name = page[i...end].map(\.text).joined(separator: " "), within = !page[i].opens
                if name.count > 1, small[name.lowercased(), default: 0] < 40 * big[name, default: 1] {
                    var s = seen[name] ?? (0, n, page[i].start, page[end].end, within)
                    s.times += 1
                    if within, !s.within { (s.page, s.start, s.end, s.within) = (n, page[i].start, page[end].end, true) }
                    seen[name] = s
                }
                i = end + 1
            }
        }
        func place(_ page: Int, _ start: Int, _ end: Int) -> String {
            let text = texts[page]
            return String(decoding: text[max(0, start - 60)..<min(text.count, end + 60)], as: UTF16.self).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        let made = await unknown(small.filter { $0.value > 2 && $0.key.count > 2 }.map(\.key)).sorted { (small[$0]!, $1) > (small[$1]!, $0) }.prefix(limit / 4)
        return seen.sorted { ($0.value.times, $1.key) > ($1.value.times, $0.key) }.prefix(limit).map { Candidate(name: $0, times: $1.times, place: place($1.page, $1.start, $1.end)) }
            + made.map { Candidate(name: $0, times: small[$0]!, place: place(first[$0]!.page, first[$0]!.start, first[$0]!.start + $0.utf16.count)) }
    }

    /// What the brain made of them: a line for each, its kind and then its names. A name that isn't in the book is dropped.
    static func entries(_ answer: String, from list: [Candidate]) -> [Entry] {
        var left = Set(list.map(\.name))
        return answer.split(separator: "\n").compactMap { line in
            guard let colon = line.firstIndex(of: ":"), let kind = Kind(rawValue: line[..<colon].trimmingCharacters(in: .whitespaces)) else { return nil }
            let parts = line[line.index(after: colon)...].components(separatedBy: " @ ")
            let names = parts[0].split(separator: "|").map { plain($0.trimmingCharacters(in: .whitespaces)) }.filter { left.remove($0) != nil }
            return names.isEmpty ? nil : .init(kind: kind, names: names, article: parts.count == 2 ? parts[1] : "")
        }
    }

    /// Every place one of them is named, the longest name that fits.
    static func spots(of cast: [Entry], in all: [String], lines: Bool) -> [[Spot]] {
        var forms: [String: [(words: [String], who: Int)]] = [:]
        for (who, one) in cast.enumerated() { for name in one.names { let w = name.split(separator: " ").map(String.init); forms[w[0], default: []].append((w, who)) } }
        for k in forms.keys { forms[k]!.sort { $0.words.count > $1.words.count } }
        let small = Set(forms.keys.filter { $0.first!.isLowercase })
        return all.map { text in
            let page = words(Array(text.utf16), lines: lines, small: small)
            var out: [Spot] = [], i = 0
            while i < page.count {
                let fit = forms[page[i].text]?.first { f in i + f.words.count <= page.count && f.words.indices.dropFirst().allSatisfy { page[i + $0].joined && page[i + $0].text == f.words[$0] } }
                guard let fit else { i += 1; continue }
                out.append(.init(start: page[i].start, end: page[i + fit.words.count - 1].end, who: fit.who)); i += fit.words.count
            }
            return out
        }
    }

    /// Enough of the places a name has come up to know who it is: the first few, the latest, and some between. Stop at the touched name.
    static func context(_ who: Int, _ spots: [[Spot]], in all: [SectionText], section: Int, start: Int, end: Int) -> String {
        let lead = max(0, start - 3500)
        let hits = spots.prefix(section + 1).enumerated().flatMap { i, s in s.filter { $0.who == who && (i < section || $0.start < lead) }.map { (i, $0.start) } }
        let first = 4, last = 8, some = 6, n = hits.count
        let picked = n <= first + last + some ? Array(0..<n) : Array(0..<first) + (0..<some).map { first + (n - first - last) * $0 / some } + Array(n - last..<n)
        func piece(_ i: Int, _ from: Int, _ to: Int) -> String {
            let text = all[i].text as NSString
            return text.substring(with: NSRange(location: from, length: to - from))
        }
        var out: [String] = [], done = (-1, 0)
        for k in picked {
            let (i, at) = hits[k], from = max(i == done.0 ? done.1 : 0, at - 420), to = min(i == section ? lead : .max, at + (k == n - 1 ? 3500 : 420), all[i].text.utf16.count)
            guard to > from else { continue }
            out.append(piece(i, from, to)); done = (i, to)
        }
        // A narrator may be named only in the heading. Include how their last section ended.
        if let (i, _) = hits.last, i < section {
            let to = all[i].text.utf16.count, from = max(done.1, to - 3500)
            if from < to { out.append(piece(i, from, to)) }
        }
        return (out.isEmpty ? "" : "<before>\n\(out.joined(separator: "\n…\n"))\n</before>\n\n") + "<page>\n\(piece(section, lead, end))\n</page>"
    }
}
