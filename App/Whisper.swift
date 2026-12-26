import NaturalLanguage
import SwiftUI

/// Small things said beside the page, each worked out on its own and kept out of the conversation: who someone is, and where
/// you'd got to.
@Observable final class Whisper {
    private weak var reader: Reader?
    init(_ reader: Reader) { self.reader = reader }

    // MARK: Who's this?

    /// What's said about the name you're holding, as it comes.
    private(set) var said = ""
    @ObservationIgnored private var asking: Task<Void, Never>?
    private struct Known: Codable { var text: String, times: Int }
    @ObservationIgnored private lazy var known: [String: Known] = reader.flatMap { try? JSONDecoder().decode([String: Known].self, from: Data(contentsOf: $0.item.folder.appending(path: "who.json"))) } ?? [:]

    /// The name in the words you've chosen. A name is what the book writes with a capital in the middle of a sentence, and never without.
    func name(in words: String) -> String? {
        let w = words.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters)).replacing(/['’]s?$/, with: ""), parts = w.split(separator: " ")
        guard let reader, w.count > 1, parts.count < 5, parts.allSatisfy({ $0.first!.isUppercase || $0.count < 4 }), parts.first?.first?.isUppercase == true, !w.contains(/^([IVXLCDM]+|I['’].*|Mrs?|Dr|St)$/) else { return nil }
        let small = w.prefix(1).lowercased() + w.dropFirst(), all = reader.text
        guard let seen = all.lazy.compactMap({ Self.find($0.text, w, within: true) }).first, !all.contains(where: { Self.find($0.text, small, within: false) != nil }) else { return nil }
        // A place, a people or a day is better looked up, if a dictionary has it.
        let tagger = NLTagger(tagSchemes: [.nameTypeOrLexicalClass]), at = seen.range(of: w)
        tagger.string = seen
        let kind = at.flatMap { tagger.tag(at: $0.lowerBound, unit: .word, scheme: .nameTypeOrLexicalClass).0 }
        let known = kind == .placeName || kind == .adjective || DateFormatter().weekdaySymbols.contains(w) || DateFormatter().monthSymbols.contains(w)
        return known && UIReferenceLibraryViewController.dictionaryHasDefinition(forTerm: w) ? nil : w
    }
    /// Where a word stands in the text, with some of what's round it; `within` a sentence, if that's asked. Bytes, because this
    /// happens under your finger.
    private static func find(_ text: String, _ word: String, within: Bool) -> String? {
        let w = Array(" \(word)".utf8)
        return text.utf8.withContiguousStorageIfAvailable { all -> String? in
            var from = 0
            while from < all.count, let hit = memmem(all.baseAddress! + from, all.count - from, w, w.count) {
                let i = all.baseAddress!.distance(to: hit.assumingMemoryBound(to: UInt8.self)), end = i + w.count
                let ends = end >= all.count || !(97...122 ~= all[end] || 65...90 ~= all[end] || 0xC3...0xC9 ~= all[end])
                if ends, !within || i > 0 && (97...122 ~= all[i - 1] || all[i - 1] == 44) { return String(decoding: all[max(0, i - 90)..<min(all.count, end + 60)], as: UTF8.self) }
                from = end
            }
            return nil
        } ?? nil
    }

    func who(_ name: String, at p: Passage) {
        asking?.cancel(); said = ""
        asking = Task { [weak self] in
            guard let self, let reader else { return }
            let all = reader.text
            let (times, places) = await Task.detached(priority: .userInitiated) { Self.places(name, in: all, before: p) }.value
            // What was said before still holds, unless there's been a good deal more of them since.
            if let old = known[name], times <= old.times + max(6, old.times / 3) { said = old.text; return }
            guard let brain = Accounts.shared.brain else { said = "Connect ChatGPT or Claude in Settings, and Folio can tell you."; return }
            var talk = [brain.you("<passages>\n\(places)\n</passages>\n\nWho is \(name)?")]
            do {
                try await brain.answer(&talk, system: Self.friend(reader.item), tools: [], book: reader.item.id) { [self] in said += $0 } doing: { _ in }
                known[name] = Known(text: said, times: times)
                try? JSONEncoder().encode(known).write(to: reader.item.folder.appending(path: "who.json"), options: .atomic)
            } catch { if !Task.isCancelled { said = "That didn’t come through. Hold the name again." } }
        }
    }
    private static func friend(_ item: Item) -> String {
        """
        Someone is reading "\(item.title)"\(item.author.isEmpty ? "" : " by \(item.author)"), has come to a name, and can't place it. You lean over and tell them, quietly, in one or two plain sentences and never more than thirty words: who it is to the others, and where they last met them if that helps.
        You're given every kind of place the name has come up so far, in order, the last one being the word under their finger. That is all they've read, and all you may use. If you know more of the book, keep it to yourself: no hint that someone matters, dies, lies or returns. If there's little to go on yet, say little.
        If it's a real person from outside the book, say in a few words who they were and why the author brings them up. If it isn't a person at all, say what it is here.
        Don't start with the name or repeat it. No headings, no lists, no quotation marks around the answer.
        """
    }
    /// How often a name has come up so far, and enough of those places to know who it is: the first few, the latest, and some between.
    nonisolated private static func places(_ name: String, in all: [SectionText], before p: Passage) -> (Int, String) {
        var hits: [(Int, Int)] = []
        for (i, s) in all.enumerated() where i <= p.section {
            let text = s.text as NSString, stop = i == p.section ? min(p.end, text.length) : text.length
            var from = 0
            while from < stop {
                let r = text.range(of: name, options: .literal, range: NSRange(location: from, length: stop - from))
                guard r.location != NSNotFound else { break }
                hits.append((i, r.location)); from = r.upperBound
            }
        }
        let first = 4, last = 8, some = 6, n = hits.count
        let picked = n <= first + last + some ? Array(0..<n) : Array(0..<first) + (0..<some).map { first + (n - first - last) * $0 / some } + Array(n - last..<n)
        var out: [String] = [], end = (-1, 0)
        for k in picked {
            let (i, at) = hits[k], text = all[i].text as NSString
            let from = max(i == end.0 ? end.1 : 0, at - 420), to = min(i == p.section ? p.end : text.length, at + 420)
            guard to > from else { continue }
            out.append("[\(all[i].title)]\n" + text.substring(with: text.rangeOfComposedCharacterSequences(for: NSRange(location: from, length: to - from))))
            end = (i, to)
        }
        return (n, out.joined(separator: "\n…\n"))
    }

    // MARK: Where were we?

    struct Lines: Codable { var text: String, section: Int, offset: Int }
    /// It's been a few days, and there's something to remind you of.
    private(set) var offer: Lines?
    func forget() { if offer != nil { withAnimation(Motion.touch) { offer = nil } } }
    @ObservationIgnored private var leaf: URL? { reader?.item.folder.appending(path: "recap.json") }
    @ObservationIgnored private static var writing: Set<String> = []

    /// You're back. `last` is when you last turned a page.
    func welcome(since last: Date?) {
        guard let reader, let last, let leaf, Date.now.timeIntervalSince(last) > Self.days * 86400, let lines = try? JSONDecoder().decode(Lines.self, from: Data(contentsOf: leaf)) else { return }
        // It was written for this very page.
        if lines.section == reader.item.place.section, abs(lines.offset - reader.item.place.offset) < 3000 { offer = lines }
    }
    #if DEBUG
    private static var days: Double { UserDefaults.standard.string(forKey: "days").flatMap(Double.init) ?? 2 }
    #else
    private static let days = 2.0
    #endif

    /// You're putting the book down. It's written now, so that it's there the moment you're back.
    func farewell() {
        guard let reader, let leaf, reader.item.shelf == .books, let brain = Accounts.shared.brain, !Self.writing.contains(reader.item.id) else { return }
        let place = reader.item.place, all = reader.text, before = all.prefix(place.section).reduce(0) { $0 + $1.text.utf16.count } + place.offset, id = reader.item.id
        guard before > 6000, reader.item.progress < 1 else { return }
        if let old = try? JSONDecoder().decode(Lines.self, from: Data(contentsOf: leaf)), old.section == place.section, abs(old.offset - place.offset) < 3000 { return }
        let item = reader.item, asked = reader.companion.exchanges.suffix(6).map { e in "\(e.question.passage.map { "“\($0.text.prefix(200))” " } ?? "")\(e.question.text)" }.joined(separator: "\n")
        let marked = item.marks.filter { !$0.talk }.sorted { $0.date > $1.date }.prefix(5).map { "“\($0.text.prefix(240))”" + ($0.thought.map { " (their note: \($0))" } ?? "") }.joined(separator: "\n")
        Self.writing.insert(id)
        let work = Task {
            let read = await Task.detached { Self.before(place, in: all) }.value
            var talk = [brain.you("<read>\n\(read)\n</read>\n\n<asked>\n\(asked)\n</asked>\n\n<marked>\n\(marked)\n</marked>")], text = ""
            try await brain.answer(&talk, system: Self.reminder(item), tools: [], book: id) { text += $0 } doing: { _ in }
            if !text.isEmpty { try JSONEncoder().encode(Lines(text: text.trimmingCharacters(in: .whitespacesAndNewlines), section: place.section, offset: place.offset)).write(to: leaf, options: .atomic) }
        }
        let pass = UIApplication.shared.beginBackgroundTask { work.cancel() }
        Task { _ = await work.result; Self.writing.remove(id); UIApplication.shared.endBackgroundTask(pass) }
    }
    /// The last stretch that was read, up to the head of the page.
    nonisolated private static func before(_ place: Item.Place, in all: [SectionText]) -> String {
        var out = "", n = min(place.section, all.count - 1), room = 24_000
        guard n >= 0 else { return "" }
        var end = min(place.offset, all[n].text.utf16.count)
        while n >= 0, room > 0 {
            let text = all[n].text as NSString, from = max(0, end - room)
            out = "[\(all[n].title)]\n" + text.substring(with: NSRange(location: from, length: end - from)) + "\n\n" + out
            room -= end - from; n -= 1
            if n >= 0 { end = all[n].text.utf16.count }
        }
        return out
    }
    private static func reminder(_ item: Item) -> String {
        """
        Someone is reading "\(item.title)"\(item.author.isEmpty ? "" : " by \(item.author)") and will come back to it after some days away. Write what a friend would say to put them back in the room, for them to read before their next page.
        Two short sentences on where things stand: in a story, who was where and what had just happened; in an argument, what the author had just claimed and what it was answering. Be particular to these last pages. Then, only if they asked or noted something that's still open, one more sentence with that question in their own terms. If there's nothing, leave it out and never invent one.
        Under fifty words in all, one sentence to a line. Use only what's in <read>: nothing further on, no hint of what's coming, even if you know the book. No greeting, no headings, no lists.
        """
    }
}
