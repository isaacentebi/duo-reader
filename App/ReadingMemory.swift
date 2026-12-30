import Foundation

/// Rebuild from the originals so edits, cleared chats and removed books disappear too.
nonisolated struct ReadingMemory {
    struct Entry {
        let source, words: String
        let terms: Set<String>
        init(_ source: String, _ words: String) {
            self.source = source
            self.words = words
            terms = ReadingMemory.terms(words)
        }
    }

    private static let common = Set("this that with from have what where when does about could would should there their them these those they some into more than which your just like explain please really think author book passage example deeper another reading situate connect closely philosophically simpler esto para como porque pero esta este sobre donde cuando libro autor".split(separator: " ").map(String.init))
    static func terms(_ s: String) -> Set<String> {
        // Split cheaply at ASCII separators. Leave accented words and other scripts
        // intact for Swift to split and count by character.
        let lower = s.lowercased()
        var result = Set<String>()
        for token in lower.utf8.split(whereSeparator: { $0 < 128 && !(97...122).contains($0) }) where token.count > 3 {
            let word = String(decoding: token, as: UTF8.self)
            if token.allSatisfy({ $0 < 128 }) {
                if !common.contains(word) { result.insert(word) }
            } else {
                for part in word.split(whereSeparator: { !$0.isLetter }) where part.count > 3 {
                    if !common.contains(String(part)) { result.insert(String(part)) }
                }
            }
        }
        return result
    }

    let entries: [Entry]
    func recall(_ query: String, explicit: Bool = false) -> String {
        let wanted = Self.terms(query)
        let matches = entries.compactMap { entry -> (Int, Entry)? in
            let shared = wanted.intersection(entry.terms)
            guard !shared.isEmpty, explicit || shared.count >= 2 else { return nil }
            return (shared.count, entry)
        }.sorted { $0.0 > $1.0 }
        return matches.prefix(explicit ? 5 : 1).map { "[\($0.1.source)] \($0.1.words.prefix(500))" }.joined(separator: "\n")
    }

    // Repeated explanations are evidence of prior discussion, never of agreement or mastery.
    private var discussed: [String: Int] = [:]
    private static func phrases(_ text: String) -> Set<String> {
        let words = text.lowercased().split { !$0.isLetter }.map(String.init)
        return Set(zip(words, words.dropFirst()).compactMap { a, b in
            guard a.count > 2, b.count > 2, !common.contains(a), !common.contains(b) else { return nil }
            return a + " " + b
        })
    }
    func familiar(_ query: String) -> String {
        let seen = Self.phrases(query).filter { discussed[$0, default: 0] > 1 }
        return seen.isEmpty ? "" : "Discussed before: " + seen.sorted().joined(separator: ", ")
    }
    init(entries: [Entry]) { self.entries = entries }

    struct Message: Decodable { let you: Bool, text: String, follows: String?, failed: Bool? }
    static func reader(_ books: [Item], open: Item) -> Self {
        var entries = [Entry](), counts = [String: Int]()
        for book in [open] + books.filter({ $0.id != open.id }) {
            for mark in book.marks {
                if let note = mark.thought { entries.append(Entry("Reader note in \(book.title)", note)) }
            }
            guard book.id != open.id,
                  let data = try? Data(contentsOf: book.folder.appending(path: "talk.json")),
                  let turns = try? JSONDecoder().decode([Message].self, from: data) else { continue }
            for turn in turns where !turn.you && turn.failed != true {
                for phrase in phrases(turn.text) { counts[phrase, default: 0] += 1 }
            }
            for turn in turns where turn.you && turn.follows == nil && turn.text != "Explain this to me." && turn.text != "Picture this" {
                entries.append(Entry("Reader asked in \(book.title)", turn.text))
            }
        }
        var memory = Self(entries: entries)
        memory.discussed = counts.filter { $0.value > 1 }
        return memory
    }

    /// Build the index only as questions reach new sections. A later jump back
    /// still uses the exact end of each paragraph as the spoiler boundary.
    actor Map {
        private struct Paragraph { let section, end: Int, line: Substring }
        private let text: [SectionText]
        private var next = 0
        private var paragraphs: [Paragraph] = []
        private var postings: [String: [Int]] = [:]

        init(_ text: [SectionText]) { self.text = text }

        // A chat in another book can finish in the background. Atomic saves
        // replace its file, so that change also refreshes the reader's memory.
        private struct Source: Equatable {
            let id, title: String
            let notes: [String]
            let file: UInt64?
            let modified: Date?
        }
        private var history: (sources: [Source], memory: ReadingMemory)?
        func memory(_ books: [Item], open: Item) -> ReadingMemory {
            let sources = ([open] + books.filter { $0.id != open.id }).map { book in
                let attributes = book.id == open.id ? nil : try? FileManager.default.attributesOfItem(atPath: book.folder.appending(path: "talk.json").path)
                return Source(id: book.id, title: book.title, notes: book.marks.compactMap(\.thought),
                              file: attributes?[.systemFileNumber] as? UInt64, modified: attributes?[.modificationDate] as? Date)
            }
            if let history, history.sources == sources { return history.memory }
            let memory = ReadingMemory.reader(books, open: open)
            history = (sources, memory)
            return memory
        }

        func earlier(_ query: String, section: Int, offset: Int) -> String {
            let wanted = ReadingMemory.terms(query)
            guard wanted.count >= 2 else { return "" }
            while next < text.count, next <= section {
                var end = 0
                for line in text[next].text.split(separator: "\n", omittingEmptySubsequences: false) {
                    end += line.utf16.count
                    for term in ReadingMemory.terms(String(line)) { postings[term, default: []].append(paragraphs.count) }
                    paragraphs.append(Paragraph(section: next, end: end, line: line))
                    end += 1
                }
                next += 1
            }
            var hits = [Int: Int](), best = Int.max, score = 1
            for term in wanted {
                guard let ids = postings[term] else { continue }
                for id in ids {
                    let p = paragraphs[id]
                    guard (p.section, p.end) <= (section, offset) else { break }
                    hits[id, default: 0] += 1
                    let count = hits[id]!
                    if count > score || (count == score && count > 1 && id < best) { best = id; score = count }
                }
            }
            guard best != Int.max else { return "" }
            let p = paragraphs[best]
            return "[Section \(p.section), \(text[p.section].title), ending at \(p.end)] \(p.line.prefix(500))"
        }
    }
}
