import SwiftUI

/// Your commonplace book: every passage you've marked, in every book, and the threads that run between them.
@Observable final class Commonplace {
    /// A passage together with where it came from.
    nonisolated struct Passage: Identifiable, Hashable {
        let mark: Item.Mark, item: Item, place: String
        /// The words as they should be set: one space between words, one line between paragraphs.
        let words: String
        var id: String { mark.id }

        init(mark: Item.Mark, item: Item, place: String) {
            self.mark = mark; self.item = item; self.place = place
            words = mark.text.split(whereSeparator: \.isNewline).map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }.filter { !$0.isEmpty }.joined(separator: "\n")
        }
        /// The same words for taking elsewhere, without the invisible marks publishers put around dashes.
        var plain: String { words.filter { !["\u{FEFF}", "\u{2060}"].contains($0) } }
        var author: String { item.byline.isEmpty ? item.title : item.byline }
        var spot: Item.Place { .init(section: mark.section, offset: mark.start) }
        /// The nearest heading. A bare number says nothing on its own, so it brings the chapter with it.
        var chapter: String {
            let names = item.headings(at: spot).map(\.title).filter { $0 != item.title }
            return names.last.map { $0.count > 5 ? $0 : names.suffix(2).joined(separator: ", ") } ?? ""
        }

        static func == (a: Self, b: Self) -> Bool { a.mark == b.mark && a.item.id == b.item.id && a.place == b.place && a.item.gone == b.item.gone }
        func hash(into h: inout Hasher) { h.combine(mark.id) }
    }
    /// An idea that keeps coming back. `note` is a short essay in Markdown; the passages are what it rests on.
    struct Thread: Codable, Identifiable, Hashable {
        var id = UUID().uuidString
        var title: String
        var note: String
        var passages: [String]
        var updated = Date.now
        var seen = false
    }
    /// Two passages that speak to each other, and what they say.
    struct Link: Codable, Hashable { var a: String, b: String, why: String
        func joins(_ x: String, _ y: String) -> Bool { (a, b) == (x, y) || (a, b) == (y, x) }
    }
    struct Saved: Codable {
        var threads: [Thread] = []
        var links: [Link] = []
        var woven: Set<String> = []          // passages the threads already take into account
    }

    let library: Library
    private var saved: Saved
    /// Newest first.
    private(set) var passages: [Passage] = []
    private var byID: [String: Passage] = [:]
    var open = false
    var weaving = false
    /// What went wrong the last time, if it did.
    var trouble: String?
    @ObservationIgnored private var copying: Task<Void, Never>?
    private static let file = URL.applicationSupportDirectory.appending(path: "commonplace.json")
    private nonisolated static let disk = DispatchQueue(label: "folio.commonplace", qos: .utility)

    init(_ library: Library) {
        self.library = library
        saved = (try? JSONDecoder().decode(Saved.self, from: Data(contentsOf: Self.file))) ?? Saved()
        // A book that is off the shelf was only kept for its passages.
        for item in library.all where item.gone == true && item.marks.isEmpty { library.remove(item) }
        gather()
        library.marksChanged = { [weak self] in self?.gather() }
    }

    /// Asking about a passage you had already marked marks it again; here they are one.
    private func gather() {
        var found: [Passage] = []
        for item in library.all where !item.marks.isEmpty {
            for same in Dictionary(grouping: item.marks, by: { [$0.section, $0.start, $0.end] }).values {
                var mark = same.min { $0.date < $1.date }!
                mark.thought = same.lazy.compactMap(\.thought).first
                mark.talk = same.contains(where: \.talk)
                // Asking what a word means isn't keeping it.
                if same.allSatisfy(\.talk), mark.thought == nil, mark.text.split(whereSeparator: \.isWhitespace).count < 4 { continue }
                found.append(Passage(mark: mark, item: item, place: item.whereabouts(.init(section: mark.section, offset: mark.start))))
            }
        }
        found.sort { ($0.mark.date, $0.id) > ($1.mark.date, $1.id) }
        guard found != passages || passages.isEmpty else { return }
        passages = found
        byID = Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        copyOut()
    }

    // MARK: Looking things up

    func passage(_ id: String) -> Passage? { byID[id] }
    func passages(of thread: Thread) -> [Passage] { thread.passages.compactMap { byID[$0] } }
    /// The ones that still rest on something, latest first.
    var threads: [Thread] { saved.threads.filter { passages(of: $0).count > 1 }.sorted { $0.updated > $1.updated } }
    var links: [Link] { saved.links }
    /// Threads written or rewritten since you last looked.
    var fresh: [Thread] { threads.filter { !$0.seen } }
    /// What a passage speaks to elsewhere.
    func answers(to id: String) -> [(Passage, why: String)] {
        Self.answers(to: id, links: saved.links, byID: byID)
    }
    nonisolated static func answers(to id: String, links: [Link], byID: [String: Passage]) -> [(Passage, why: String)] {
        links.compactMap { l in (l.a == id ? byID[l.b] : l.b == id ? byID[l.a] : nil).map { ($0, why: l.why) } }
    }
    /// The passages in a book that speak to something elsewhere, for the points in its margins.
    func ties(in item: Item) -> Set<String> { Set(saved.links.filter { byID[$0.a] != nil && byID[$0.b] != nil }.flatMap { [$0.a, $0.b] }).intersection(item.marks.map(\.id)) }
    func why(_ a: String, _ b: String) -> String? { saved.links.first { $0.joins(a, b) }?.why }
    func threads(with id: String) -> [Thread] { threads.filter { $0.passages.contains(id) } }
    /// The books that have something in here, the one with the latest passage first.
    var books: [(item: Item, passages: [Passage])] {
        var order: [String] = [], held: [String: [Passage]] = [:]
        for p in passages { if held[p.item.id] == nil { order.append(p.item.id) }; held[p.item.id, default: []].append(p) }
        return order.map { id in (held[id]![0].item, held[id]!.sorted { ($0.mark.section, $0.mark.start) < ($1.mark.section, $1.mark.start) }) }
    }

    // MARK: Changing things

    func see(_ thread: Thread) { if let i = saved.threads.firstIndex(where: { $0.id == thread.id }), !saved.threads[i].seen { saved.threads[i].seen = true; keep() } }

    private func change(_ p: Passage, _ how: (inout [Item.Mark]) -> Void) {
        guard var item = library.all.first(where: { $0.id == p.item.id }) else { return }
        how(&item.marks)
        library.save(item)
    }
    /// What you write beside a passage.
    func write(_ thought: String, beside p: Passage) {
        let thought = thought.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let now = byID[p.id], thought != now.mark.thought ?? "" else { return }
        change(p) { marks in for i in marks.indices where marks[i].covers(p.mark) { marks[i].thought = thought.isEmpty ? nil : thought } }
        saved.woven.remove(p.id); keep()        // the threads should hear what you think
    }
    func remove(_ p: Passage) {
        // An essay that quotes it has to be written again without it.
        saved.woven.subtract(threads(with: p.id).flatMap(\.passages)); keep()
        change(p) { marks in marks.removeAll { $0.covers(p.mark) } }
    }
    func putBack(_ p: Passage) { change(p) { marks in marks.append(p.mark) } }

    // MARK: Weaving

    /// Passages the threads haven't taken into account yet.
    var unwoven: [Passage] { passages.filter { !saved.woven.contains($0.id) } }

    func rewrite(_ change: (inout Saved) -> Void) { change(&saved); keep() }

    // MARK: Keeping

    private func keep() {
        guard let data = try? JSONEncoder().encode(saved) else { return }
        Self.disk.async { try? data.write(to: Self.file, options: .atomic) }
        copyOut()
    }
    /// The plain copies in the Files app, written once things have been still for a moment.
    private func copyOut() {
        copying?.cancel()
        copying = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            Self.disk.async { [books, threads, links, byID] in
                Self.lay(Self.markdown(books, threads: threads, links: links, byID: byID))
            }
        }
    }
}

nonisolated extension Item.Mark {
    func covers(_ m: Item.Mark) -> Bool { (section, start, end) == (m.section, m.start, m.end) }
}

// MARK: For the conversation

extension Commonplace {
    /// Everything you've marked in every book, best matches first. The book you're reading comes last: it has a tool of its own.
    static func search(_ words: String, in library: Library, besides open: Item) -> String {
        func terms(_ s: String) -> [String] { s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init) }
        let wanted = Set(terms(words).filter { $0.count > 2 }.map { String($0.prefix(max(4, $0.count - 2))) })
        // The open book's own copy has whatever was marked a moment ago.
        let all = ([open] + library.all.filter { $0.id != open.id }).flatMap { item in item.marks.map { Passage(mark: $0, item: item, place: item.whereabouts(.init(section: $0.section, offset: $0.start))) } }
        guard !all.isEmpty else { return "The reader hasn't marked anything yet." }
        let scored = all.map { p -> (Passage, Int) in
            let there = terms("\(p.plain) \(p.mark.thought ?? "") \(p.item.title) \(p.item.author)")
            return (p, wanted.count { w in there.contains { $0.hasPrefix(w) } })
        }
        // A small book is handed over whole, so the match can be made on the idea and not the word.
        let found = (all.count > 60 ? scored.filter { $0.1 > 0 } : scored).sorted { ($0.1, $0.0.item.id == open.id ? 0 : 1, $0.0.mark.date) > ($1.1, $1.0.item.id == open.id ? 0 : 1, $1.0.mark.date) }.prefix(60)
        return found.isEmpty ? "Nothing they've marked uses those words. Try others." : found.map { p, _ in
            "[\(p.item.title)\(p.item.byline.isEmpty ? "" : ", \(p.item.byline)"), \(p.place)\(p.item.id == open.id ? ", the book open now" : ""), marked \(p.mark.date.formatted(date: .abbreviated, time: .omitted))] \(p.plain)" + (p.mark.thought.map { "\nThe reader's note: \($0)" } ?? "")
        }.joined(separator: "\n\n")
    }
}
