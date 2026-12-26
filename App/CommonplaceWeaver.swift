import SwiftUI

/// Reads everything you've marked and writes down what the books are saying to each other.
extension Commonplace {
    /// Something has been marked since the last time, and there's someone to ask.
    func weaveIfNeeded() {
        guard !weaving, passages.count > 1, !unwoven.isEmpty, Accounts.shared.brain != nil else { return }
        Task { await weave() }
    }

    func weave() async {
        guard !weaving, passages.count > 1, let brain = Accounts.shared.brain else { return }
        weaving = true; trouble = nil
        let loom = Loom(self)
        // Leaving the app gives it about half a minute more. If that isn't enough, it starts again next time.
        let work = Task { () async throws in
            var talk = [brain.you(loom.words)]
            try await brain.answer(&talk, system: Loom.system, tools: [loom.tool], book: "commonplace") { _ in } doing: { _ in }
        }
        let pass = UIApplication.shared.beginBackgroundTask { work.cancel() }
        do { try await work.value; loom.finish() }
        catch { if !loom.wrote, !(error is CancellationError), (error as? URLError)?.code != .cancelled { trouble = error.localizedDescription } }
        weaving = false
        UIApplication.shared.endBackgroundTask(pass)
    }

    nonisolated static func asked(_ p: Passage) -> [String] { talk(about: p).map(\.asked) }
    /// What you asked about a passage and what you were told, from the conversation in its book.
    nonisolated static func talk(about p: Passage) -> [(asked: String, told: String)] {
        guard p.mark.talk || p.mark.asked == true, let turns = try? JSONSerialization.jsonObject(with: Data(contentsOf: p.item.folder.appending(path: "talk.json"))) as? [[String: Any]] else { return [] }
        return turns.indices.compactMap { i in
            guard turns[i]["you"] as? Bool == true, let about = turns[i]["passage"] as? [String: Any], about["section"] as? Int == p.mark.section, about["start"] as? Int == p.mark.start, let asked = turns[i]["text"] as? String else { return nil }
            let next = i + 1 < turns.count && turns[i + 1]["you"] as? Bool == false ? turns[i + 1]["text"] as? String : nil
            return (asked, next ?? "")
        }
    }
}

/// One sitting at the loom: what the model is shown, and what it hands back.
private final class Loom {
    private let book: Commonplace
    private let passages: [String: Commonplace.Passage]     // by the short names the model sees
    private let threads: [String: Commonplace.Thread]
    private(set) var wrote = false
    private var tries = 0
    let words: String

    init(_ book: Commonplace) {
        self.book = book
        let all = Array(book.passages.reversed()), old = book.threads, new = Set(book.unwoven.map(\.id))
        let names = Dictionary(uniqueKeysWithValues: all.enumerated().map { ($1.id, "p\($0 + 1)") })
        passages = Dictionary(uniqueKeysWithValues: all.map { (names[$0.id]!, $0) })
        threads = Dictionary(uniqueKeysWithValues: old.enumerated().map { ("t\($0 + 1)", $1) })
        var s = "<passages>\n"
        for p in all {
            s += "<passage id=\"\(names[p.id]!)\" book=\"\(p.item.title)\" author=\"\(p.item.byline)\" place=\"\(p.place)\" marked=\"\(p.mark.date.formatted(.iso8601.year().month().day()))\"\(new.contains(p.id) ? " new=\"yes\"" : "")>\n\(p.plain)\n"
            if let thought = p.mark.thought { s += "<note>\(thought)</note>\n" }
            for q in Commonplace.asked(p) { s += "<asked>\(q)</asked>\n" }
            s += "</passage>\n"
        }
        s += "</passages>\n\n<threads>\n"
        for (i, t) in old.enumerated() { s += "<thread id=\"t\(i + 1)\" title=\"\(t.title)\" passages=\"\(t.passages.compactMap { names[$0] }.joined(separator: " "))\">\n\(t.note)\n</thread>\n" }
        s += "</threads>\n\n<links>\n"
        for l in book.links { if let a = names[l.a], let b = names[l.b] { s += "\(a) \(b): \(l.why)\n" } }
        words = s + "</links>"
    }

    static let system = """
    You keep a reader's commonplace book. You are given every passage they have marked in everything they read, with the note they wrote beside it and anything they asked about it, and the threads and links written so far. Passages marked new="yes" have arrived since you last looked. Bring the book up to date with one call to `write`.

    A thread is an idea that several passages are really about, whether they agree, quarrel or see it from different sides.
    Its title is a claim or a tension, never a topic: "Truth as something we need, not something we find", not "Truth".
    Its note is two or three short paragraphs, about 120 to 200 words, for this one reader. Open on a plain sentence of your own and not on a quotation. Say what these authors actually say to each other: who answers whom, where they part, what one sees that the other misses. Name them in the sentence. Rest every step on the words they marked, quoting short stretches exactly, in “curly quotation marks”. Where the reader's own notes or questions show what they keep coming back to, say it plainly. End on what is still open. Do not flatter, summarise the books, or tell the reader what to feel.
    Its passages are listed in the order they should be read, each answering the one before it.

    A link joins two passages that speak to each other, with one plain sentence saying how, naming the authors. It must be about these two passages and no others.

    Be honest. Two passages that share a word but not a question are not connected. Fewer and better: a thread needs at least two passages, usually from different books, and most readers have between one and six threads. Leave a passage alone if nothing speaks to it. If nothing here connects, write nothing: call `write` with empty lists.

    Threads are living. When a new passage belongs to one, rewrite that thread under its id so it reads as a whole, not as an addition. Retitle it if the idea has moved. Return only threads you are changing or starting; the others stay as they are. Let a thread go only when it no longer holds.

    Write simply, in the plain prose of a good essayist. No headings, lists or bold in a note, no exclamation marks and no em dashes. After `write` succeeds, answer with the single word Done.
    """

    var tool: Tool {
        let id: JSON = ["type": "string", "description": "A passage id, such as p12"]
        let shape: JSON = [
            "type": "object", "additionalProperties": false, "required": ["threads", "let_go", "links"],
            "properties": [
                "threads": ["type": "array", "description": "Threads to start or rewrite. Leave out the ones that stand.", "items": [
                    "type": "object", "additionalProperties": false, "required": ["title", "note", "passages"],
                    "properties": [
                        "id": ["type": "string", "description": "The id of the thread being rewritten, such as t2. Leave out for a new one."],
                        "title": ["type": "string", "description": "The idea, as a claim or a tension. No full stop."],
                        "note": ["type": "string", "description": "Two or three short paragraphs separated by a blank line, quoting the passages exactly."],
                        "passages": ["type": "array", "items": id, "description": "At least two passages, in the order they should be read."],
                    ],
                ] as JSON],
                "let_go": ["type": "array", "items": ["type": "string"], "description": "Ids of threads that no longer hold."],
                "links": ["type": "array", "description": "New links, or better sentences for existing ones.", "items": [
                    "type": "object", "additionalProperties": false, "required": ["a", "b", "why"],
                    "properties": ["a": id, "b": id, "why": ["type": "string", "description": "One plain sentence saying what one has to say to the other."]],
                ] as JSON],
            ],
        ]
        return Tool(name: "write", description: "Write in the reader's commonplace book.", input: [:], shape: shape) { [self] in take($0) }
    }

    /// Letters and digits only, so quotation marks, dashes and capitals can't make a true quotation look false.
    private static func bare(_ s: String) -> String { String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }) }

    private func take(_ input: JSON) -> String {
        tries += 1
        var wrong: [String] = [], made: [Commonplace.Thread] = [], pairs: [Commonplace.Link] = []
        // Printer's quotation marks, whatever was typed.
        func curl(_ s: Any?) -> String { (s as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).replacing(/"([^"\n]+)"/) { "“\($0.1)”" }.replacing("'", with: "’") }
        for t in input["threads"] as? [JSON] ?? [] {
            let title = curl(t["title"]), note = curl(t["note"])
            let ids = t["passages"] as? [String] ?? [], known = ids.reduce(into: [String]()) { if passages[$1] != nil, !$0.contains($1) { $0.append($1) } }
            var faults: [String] = []
            for id in ids where passages[id] == nil { faults.append("There is no passage \(id).") }
            if title.isEmpty || note.isEmpty { faults.append("It needs a title and a note.") }
            if known.count < 2 { faults.append("A thread needs at least two passages.") }
            if let id = t["id"] as? String, !id.isEmpty, threads[id] == nil { faults.append("There is no thread \(id). Leave the id out to start a new one.") }
            let source = known.map { Self.bare(passages[$0]!.plain + (passages[$0]!.mark.thought ?? "")) }
            for q in note.matches(of: /“([^”]+)”/).map({ String($0.1) }) where q.split(separator: " ").count > 2 {
                let parts = q.replacing("...", with: "…").split(separator: "…").map { Self.bare(String($0)) }
                if !source.contains(where: { s in parts.allSatisfy(s.contains) }) { faults.append("“\(q)” is not in its passages. Quote them exactly.") }
            }
            if faults.isEmpty {
                var thread = (t["id"] as? String).flatMap { threads[$0] } ?? .init(title: "", note: "", passages: [])
                let all = known.map { passages[$0]!.id }
                if (thread.title, thread.note, thread.passages) != (title, note, all) { (thread.title, thread.note, thread.passages, thread.updated) = (title, note, all, .now) }
                made.append(thread)
            } else { wrong.append("“\(title)”: " + faults.joined(separator: " ")) }
        }
        for l in input["links"] as? [JSON] ?? [] {
            let a = l["a"] as? String ?? "", b = l["b"] as? String ?? "", why = curl(l["why"])
            guard let from = passages[a], let to = passages[b], a != b, !why.isEmpty else { wrong.append("The link between \(a) and \(b) needs two different passages from the list and a sentence."); continue }
            pairs.append(.init(a: from.id, b: to.id, why: why))
        }
        // Mistakes go back to be put right. After the third time, what is sound is kept and the rest is left out.
        if !wrong.isEmpty, tries < 3 { return "Nothing was written yet. Put these right and call write again with everything:\n" + wrong.joined(separator: "\n") }
        let gone = Set((input["let_go"] as? [String] ?? []).compactMap { threads[$0]?.id }).subtracting(made.map(\.id))
        book.rewrite { saved in
            saved.threads.removeAll { t in gone.contains(t.id) || made.contains { $0.id == t.id } }
            saved.threads += made
            saved.links.removeAll { l in pairs.contains { $0.joins(l.a, l.b) } }
            saved.links += pairs
        }
        wrote = true
        finish()
        return "Written."
    }

    /// Everything shown has been considered, connected or not.
    func finish() { book.rewrite { $0.woven.formUnion(passages.values.map(\.id)) } }
}
