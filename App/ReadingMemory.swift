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
        Set(s.lowercased().split { !$0.isLetter }.lazy.filter { $0.count > 3 }.map(String.init)).subtracting(common)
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

    struct Message: Decodable { let you: Bool, text: String, follows: String? }
    static func reader(_ books: [Item], open: Item) -> Self {
        var entries = [Entry]()
        for book in [open] + books.filter({ $0.id != open.id }) {
            for mark in book.marks {
                if let note = mark.thought { entries.append(Entry("Reader note in \(book.title)", note)) }
            }
            guard book.id != open.id,
                  let data = try? Data(contentsOf: book.folder.appending(path: "talk.json")),
                  let turns = try? JSONDecoder().decode([Message].self, from: data) else { continue }
            for turn in turns where turn.you && turn.follows == nil && turn.text != "Explain this to me." && turn.text != "Picture this" {
                entries.append(Entry("Reader asked in \(book.title)", turn.text))
            }
        }
        return Self(entries: entries)
    }

    struct Map {
        struct Paragraph { let section, end: Int, entry: Entry }
        let paragraphs: [Paragraph]
        init(_ text: [SectionText]) {
            paragraphs = text.enumerated().flatMap { i, section in
                var end = 0
                return section.text.split(separator: "\n", omittingEmptySubsequences: false).map { line in
                    end += line.utf16.count
                    defer { end += 1 }
                    return Paragraph(section: i, end: end, entry: Entry("Section \(i), \(section.title), ending at \(end)", String(line)))
                }
            }
        }
        func earlier(_ query: String, section: Int, offset: Int) -> String {
            let prior = paragraphs.prefix { ($0.section, $0.end) <= (section, offset) }
            return ReadingMemory(entries: prior.map(\.entry)).recall(query)
        }
    }
}
