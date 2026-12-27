import Foundation

/// A paper twice over: as its authors set it, page by page, and as running text that fits any screen. The two say the same words in
/// nearly the same order, so a place in one is a place in the other. Everything you do in a paper is kept by its place in the text.
nonisolated struct Twin {
    /// Where a word stands: in the text, and on a page. Each counts its letters from its own beginning.
    struct Word { var part, start, end, page, at, to: Int32, flows: Bool }
    /// Every word the two have in common, in the order of the text.
    private(set) var words: [Word] = []
    /// Where each page begins in the text. Figures and tables float, so it goes by the lines that run on from the page before.
    private(set) var heads: [Item.Place] = []

    private struct Token { var hash: UInt64, group, start, end: Int32 }
    /// Words and numbers, however they're printed: ﬁ is f and i, and a capital is a letter like any other.
    private static func tokens(_ texts: [String]) -> [Token] {
        var out: [Token] = []
        for (g, text) in texts.enumerated() {
            let u = Array(text.utf16)
            var i = 0
            while i < u.count {
                func kind(_ c: UInt16) -> Int { c >= 48 && c <= 57 ? 2 : (c | 32) >= 97 && (c | 32) <= 122 || c >= 0xC0 && c < 0x250 && c != 0xD7 && c != 0xF7 || c >= 0xFB00 && c <= 0xFB04 ? 1 : 0 }
                let k = kind(u[i])
                guard k > 0 else { i += 1; continue }
                let from = i
                var h: UInt64 = 14695981039346656037, letters = 0
                func add(_ c: UInt16) { h = (h ^ UInt64(c)) &* 1099511628211; letters += 1 }
                while i < u.count, kind(u[i]) == k {
                    switch u[i] {
                    case 0xFB00: add(102); add(102)
                    case 0xFB01: add(102); add(105)
                    case 0xFB02: add(102); add(108)
                    case 0xFB03: add(102); add(102); add(105)
                    case 0xFB04: add(102); add(102); add(108)
                    case let c: add(c < 0x80 ? c | 32 : c)
                    }
                    i += 1
                }
                // The single letters of formulas come in any order.
                if k == 2 || letters > 1 { out.append(.init(hash: h, group: Int32(g), start: Int32(from), end: Int32(i))) }
            }
        }
        return out
    }

    init(text: [String], pages: [String]) {
        let a = Self.tokens(text), b = Self.tokens(pages)
        guard a.count > 8, b.count > 8 else { heads = pages.map { _ in .init() }; return }
        var pair = [Int32](repeating: -1, count: a.count), taken = [Bool](repeating: false, count: b.count)
        // Words in a row that come up once in each are the same words. From there it goes on both ways for as long as they agree.
        for run in [5, 4, 3] {
            func once(_ t: [Token], _ free: (Int) -> Bool) -> [UInt64: Int] {
                var seen: [UInt64: Int] = [:]
                seen.reserveCapacity(t.count)
                for i in 0...(t.count - run) where free(i) { let k = t[i..<(i + run)].reduce(UInt64(run)) { ($0 &* 31 &+ $1.hash) &* 0x9E3779B97F4A7C15 }; seen[k] = seen[k] == nil ? i : -1 }
                return seen
            }
            let there = once(b) { !taken[$0] }
            for (k, i) in once(a, { pair[$0] < 0 }) where i >= 0 {
                guard let j = there[k], j >= 0 else { continue }
                func tie(_ x: Int, _ y: Int) -> Bool {
                    guard a.indices.contains(x), b.indices.contains(y), pair[x] < 0, !taken[y], a[x].hash == b[y].hash else { return false }
                    pair[x] = Int32(y); taken[y] = true
                    return true
                }
                var n = 0
                while tie(i + n, j + n) { n += 1 }
                n = 1
                while tie(i - n, j - n) { n += 1 }
            }
        }
        // What's left between two pairs that stand close together in both: a word split at the end of a line, a number set differently.
        var last = -1
        for i in a.indices where pair[i] >= 0 {
            if last >= 0, i - last > 1, i - last < 40 {
                let from = Int(pair[last]) + 1, to = Int(pair[i])
                if from < to, to - from < 60 {
                    var y = from
                    for x in (last + 1)..<i { if let hit = (y..<to).first(where: { !taken[$0] && b[$0].hash == a[x].hash }) { pair[x] = Int32(hit); taken[hit] = true; y = hit + 1 } }
                }
            }
            last = i
        }
        // The longest stretch of words that go forward in both is the paper itself. The rest floats.
        var order: [(place: Int, word: Int)] = [], tails: [Int] = [], before = [Int](repeating: -1, count: b.count), from = [Int](repeating: -1, count: b.count)
        for (x, y) in pair.enumerated() where y >= 0 { from[Int(y)] = x }
        for y in b.indices where from[y] >= 0 {
            let x = from[y]
            var lo = 0, hi = tails.count
            while lo < hi { let mid = (lo + hi) / 2; from[tails[mid]] < x ? (lo = mid + 1) : (hi = mid) }
            before[y] = lo > 0 ? tails[lo - 1] : -1
            if lo == tails.count { tails.append(y) } else { tails[lo] = y }
        }
        var flows = Set<Int>(), y = tails.last ?? -1
        while y >= 0 { flows.insert(y); y = before[y] }
        order = []
        words = pair.enumerated().compactMap { x, y in y < 0 ? nil : .init(part: a[x].group, start: a[x].start, end: a[x].end, page: b[Int(y)].group, at: b[Int(y)].start, to: b[Int(y)].end, flows: flows.contains(Int(y))) }
        var next = Item.Place()
        heads = pages.map { _ in .init(section: -1) }
        for w in words where w.flows && heads[Int(w.page)].section < 0 { heads[Int(w.page)] = .init(section: Int(w.part), offset: Int(w.start)) }
        // The first page has the title, and the text has its own before that. A page of nothing but pictures begins where the last one did.
        if !heads.isEmpty { heads[0] = .init() }
        for i in heads.indices { if heads[i].section < 0 { heads[i] = next } else { next = heads[i] } }
    }

    /// How much of the text was found on the pages, from 0 to 1.
    func share(of text: [String]) -> Double { Double(words.reduce(0) { $0 + Int($1.end - $1.start) }) / Double(max(1, Self.tokens(text).reduce(0) { $0 + Int($1.end - $1.start) })) }

    /// The first word at this place in the text, or after it.
    private func first(_ part: Int, _ offset: Int) -> Int {
        var lo = 0, hi = words.count
        while lo < hi { let mid = (lo + hi) / 2; (Int(words[mid].part), Int(words[mid].end)) <= (part, offset) ? (lo = mid + 1) : (hi = mid) }
        return lo
    }
    /// Words in the text, on their page. Of a formula the page has its own version: all that stands between the words round it.
    func page(_ part: Int, _ start: Int, _ end: Int) -> (page: Int, at: Int, to: Int)? {
        let i = first(part, start)
        guard words.indices.contains(i) else { return nil }
        var j = i
        while j < words.count, Int(words[j].part) == part, Int(words[j].start) < end { j += 1 }
        if j == i {
            guard i > 0, words[i - 1].page == words[i].page, words[i].at > words[i - 1].to else { return (Int(words[i].page), Int(words[i].at), Int(words[i].to)) }
            return (Int(words[i].page), Int(words[i - 1].to), Int(words[i].at))
        }
        // It may run over the page. What's on the first is shown.
        let w = words[i], same = words[i..<j].filter { $0.page == w.page && $0.at >= w.at }.max { $0.to < $1.to } ?? w
        let into = max(0, min(start - Int(w.start), Int(w.to - w.at) - 1)), over = Int(same.end) > end ? min(Int(same.end) - end, Int(same.to - same.at) - 1) : 0
        return (Int(w.page), Int(w.at) + into, Int(same.to) - over)
    }
    /// Words on a page, in the text.
    func text(_ page: Int, _ at: Int, _ to: Int) -> (part: Int, start: Int, end: Int)? {
        let here = onPage(page)
        guard !here.isEmpty else { return nil }
        let inside = here.filter { Int($0.to) > at && Int($0.at) < to }
        guard let a = inside.first, let b = inside.last(where: { $0.part == a.part && $0.start >= a.start && $0.start - a.start < Int32(to - at) * 3 + 200 }) else {
            // Nothing but signs: it's what stands between the words before and after.
            guard let l = here.last(where: { Int($0.to) <= at }), let r = here.first(where: { Int($0.at) >= to && $0.part == l.part && $0.start > l.end }) else { return nil }
            return (Int(l.part), Int(l.end), Int(r.start))
        }
        return (Int(a.part), Int(a.start) + max(0, min(at - Int(a.at), Int(a.end - a.start) - 1)), Int(b.end) - max(0, min(Int(b.to) - to, Int(b.end - b.start) - 1)))
    }
    /// What's on a page, in the order it's printed.
    func onPage(_ page: Int) -> [Word] { words.filter { $0.page == page }.sorted { $0.at < $1.at } }
    /// The page a place in the text is on.
    func page(of place: Item.Place) -> Int {
        let i = first(place.section, place.offset)
        if words.indices.contains(i), words[i].flows, Int(words[i].part) == place.section, Int(words[i].start) - place.offset < 1500 { return Int(words[i].page) }
        return heads.lastIndex { ($0.section, $0.offset) <= (place.section, place.offset) } ?? 0
    }
}
