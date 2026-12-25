import SwiftUI

typealias JSON = [String: Any]

/// Something the companion can do with the book while it thinks.
struct Tool { var name, description: String, input: [String: String], shape: JSON? = nil, run: (JSON) -> String
    /// `shape` is a full JSON schema, for tools that take more than a few plain fields.
    var schema: JSON { shape ?? ["type": "object", "properties": input.mapValues { ["type": $0.hasPrefix("#") ? "integer" : "string", "description": $0.trimmingPrefix("#")] }, "required": Array(input.keys).sorted(), "additionalProperties": false] }
}

/// A model provider. `messages` is the provider's own transcript, kept word for word so its built-in compaction works.
protocol Brain {
    var id: String { get }
    func you(_ text: String) -> JSON
    func them(_ text: String) -> JSON
    func answer(_ messages: inout [JSON], system: String, tools: [Tool], book: String, say: (String) -> Void, doing: (String) -> Void) async throws
}

struct BrainError: LocalizedError { var errorDescription: String?; init(_ s: String) { errorDescription = s } }

/// The one long conversation you have with a book.
@Observable final class Companion {
    struct Turn: Codable, Identifiable {
        var id = UUID().uuidString
        var you: Bool
        var text: String
        var passage: Passage?
        var failed = false
        var spoken = false
    }

    private unowned let reader: Reader
    private(set) var turns: [Turn] = []
    var attached: Passage?
    var showing: String?            // turn to scroll to
    var marked: Item.Mark?          // plain highlight you tapped
    private(set) var busy = false
    private(set) var doing: String?
    @ObservationIgnored private var wire: [JSON] = []
    @ObservationIgnored private var wireBrain = ""
    @ObservationIgnored private var work: Task<Void, Never>?
    let voice = Voice()

    private var turnsFile: URL { reader.item.folder.appending(path: "talk.json") }
    private var wireFile: URL { reader.item.folder.appending(path: "wire.json") }

    init(_ reader: Reader) {
        self.reader = reader
        turns = (try? JSONDecoder().decode([Turn].self, from: Data(contentsOf: turnsFile))) ?? []
        if let saved = try? JSONSerialization.jsonObject(with: Data(contentsOf: wireFile)) as? JSON {
            wire = saved["messages"] as? [JSON] ?? []; wireBrain = saved["brain"] as? String ?? ""
        }
    }

    private func save() {
        try? JSONEncoder().encode(turns).write(to: turnsFile, options: .atomic)
        try? JSONSerialization.data(withJSONObject: ["brain": wireBrain, "messages": wire]).write(to: wireFile, options: .atomic)
    }

    func showMark(_ id: String) {
        guard let mark = reader.item.marks.first(where: { $0.id == id }) else { return }
        if mark.talk, let turn = turns.first(where: { $0.passage?.section == mark.section && $0.passage?.start == mark.start }) { showing = turn.id; reader.open() }
        else { marked = mark }
    }

    func forget() {
        work?.cancel(); turns = []; wire = []; save()
        reader.item.marks.filter(\.talk).forEach { reader.unmark($0.id) }
    }

    func ask(_ words: String, about passage: Passage? = nil, aloud: Bool = false) {
        let passage = passage ?? attached
        attached = nil
        turns.append(.init(you: true, text: words, passage: passage, spoken: aloud))
        if let passage { reader.mark(passage, talk: true) }
        reply(aloud: aloud)
    }

    func retry() { turns.removeAll { $0.failed }; reply(aloud: false) }

    func stop() { work?.cancel(); voice.hush() }

    private func reply(aloud: Bool) {
        work?.cancel()
        busy = true; doing = nil
        guard let question = turns.last(where: \.you) else { return }
        let answer = Turn(you: false, text: "")
        turns.append(answer)
        let before = work
        work = Task {
            await before?.value
            await respond(to: question, in: answer.id, aloud: aloud)
            busy = false; doing = nil
            save()
        }
    }

    private func respond(to question: Turn, in id: String, aloud: Bool) async {
        func update(_ change: (inout Turn) -> Void) { if let i = turns.firstIndex(where: { $0.id == id }) { change(&turns[i]) } }
        do {
            guard let brain = Accounts.shared.brain else { throw BrainError("Connect ChatGPT or Claude first.") }
            if wireBrain != brain.id {
                // A different mind takes over: hand it the conversation so far in plain words.
                wire = turns.dropLast(2).filter { !$0.failed && !$0.text.isEmpty }.map { t in
                    t.you ? brain.you((t.passage.map { "<passage>\($0.text)</passage>\n\n" } ?? "") + t.text) : brain.them(t.text)
                }
                wireBrain = brain.id
            }
            let (section, offset, page) = await reader.pages.visible()
            var words = "<page chapter=\"\(reader.item.whereabouts(.init(section: section, offset: offset)))\" section=\"\(section)\" progress=\"\(Int(reader.item.progress * 100))%\">\n\(page)\n</page>\n\n"
            if let p = question.passage { words += "<passage section=\"\(p.section)\">\n\(p.text)\n</passage>\n\n" }
            words += question.text
            if aloud { words += "\n\n(Spoken aloud. Answer the way you'd say it out loud: a few sentences, no formatting.)" }

            var draft = wire + [brain.you(words)]
            if aloud { voice.begin() }
            try await brain.answer(&draft, system: system, tools: tools, book: reader.item.id) { piece in
                update { $0.text += piece }
                self.doing = nil
                if aloud { self.voice.feed(piece) }
            } doing: { what in
                update { if !$0.text.isEmpty, !$0.text.hasSuffix("\n\n") { $0.text += "\n\n" } }
                self.doing = what
            }
            if aloud { voice.finish() }
            wire = draft
        } catch {
            // Keep what was said. If it was cut short, the provider's transcript gets the plain version so nothing is lost.
            if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                if let said = turns.first(where: { $0.id == id })?.text, !said.isEmpty, let brain = Accounts.shared.brain { wire += [brain.you(question.text), brain.them(said)] }
                else { turns.removeAll { $0.id == id } }
            } else {
                voice.hush()
                update { $0.failed = true; $0.text = error.localizedDescription }
            }
        }
    }

    // MARK: What the companion knows

    private var system: String {
        let item = reader.item
        let whole = reader.text.reduce(0) { $0 + $1.text.utf16.count }
        var s = """
        You are the reader's companion inside a book, sitting on the facing page. They are reading "\(item.title)"\(item.author.isEmpty ? "" : " by \(item.author)"), often hard philosophy or research, and they turn to you to understand it. This is one continuous conversation across the whole book, so build on what you've already worked out together.

        Talk like a brilliant friend who knows this work, its arguments and its arguers. Start with the plain meaning, in ordinary words, then what is at stake. Use a concrete example when an idea is abstract. Say when a reading is contested, or when the author is ironic, wrong, or answering someone. Disagree with the reader when they misread. Match length to the question: usually one to three short paragraphs of flowing prose.

        Each message shows the page they have open and any passage they selected. When you quote the text, quote it exactly, as a Markdown blockquote on its own line: the reader can tap it to go there. Don't give away where a story goes beyond the page they're on unless they ask.

        They keep a commonplace book of everything they've marked, in every book, with their notes. When the idea in front of you answers, echoes or contradicts something they may have marked elsewhere, look with the commonplace tool; if it is really there, say so in a sentence, naming that book and quoting it inside your prose rather than as a blockquote. Never force a connection.
        """
        if whole < 120_000, whole > 0 {
            s += "\n\nThe complete text:\n\n" + reader.text.enumerated().map { "<section number=\"\($0)\" title=\"\($1.title)\">\n\($1.text)\n</section>" }.joined(separator: "\n")
        } else {
            s += "\n\nYou can look things up in the book with your tools: check the text rather than quoting from memory. Its sections:\n" + reader.text.enumerated().map { "\($0). \($1.title) (\($1.text.utf16.count) characters)" }.joined(separator: "\n")
        }
        return s
    }

    private var tools: [Tool] {
        [
            Tool(name: "search", description: "Find a word or phrase in the book. Returns each place it appears with the text around it. If the exact phrase is absent, returns the passages that share the most of its words.", input: ["words": "The word or phrase to look for"]) { [reader] in
                let words = $0["words"] as? String ?? ""
                let hits = reader.find(words, limit: 12, apart: 500)
                if !hits.isEmpty { return hits.map { "[section \($0.section), \(reader.text[$0.section].title), at \($0.start)] …\(reader.around($0, 260))…" }.joined(separator: "\n\n") }
                let wanted = Set(words.lowercased().split { !$0.isLetter }.filter { $0.count > 3 }.map(String.init))
                let close = reader.text.enumerated().flatMap { i, s in s.text.split(separator: "\n").map { line in (i, line, wanted.count { line.localizedCaseInsensitiveContains($0) }) } }
                    .filter { $0.2 > 0 }.sorted { $0.2 > $1.2 }.prefix(8)
                return close.isEmpty ? "Not found." : close.map { "[section \($0.0), \(reader.text[$0.0].title)] \($0.1.trimmingCharacters(in: .whitespaces).prefix(900))" }.joined(separator: "\n\n")
            },
            Tool(name: "read", description: "Read the book from a given point: about 12,000 characters of the section, starting at the character position.", input: ["section": "#Section number", "start": "#Character position in the section; 0 for its beginning"]) { [reader] in
                let i = ($0["section"] as? NSNumber)?.intValue ?? 0, from = max(0, ($0["start"] as? NSNumber)?.intValue ?? 0)
                guard reader.text.indices.contains(i) else { return "There is no section \(i)." }
                let s = reader.text[i].text as NSString
                guard from < s.length else { return "The section ends at \(s.length)." }
                let r = s.rangeOfComposedCharacterSequences(for: NSRange(location: from, length: min(12_000, s.length - from)))
                return s.substring(with: r) + (r.upperBound < s.length ? "\n\n[continues at \(r.upperBound) of \(s.length)]" : "\n\n[end of section]")
            },
            Tool(name: "highlights", description: "Everything the reader has highlighted or asked about in this book, in order.", input: [:]) { [reader] _ in
                let marks = reader.item.marks.sorted { ($0.section, $0.start) < ($1.section, $1.start) }
                return marks.isEmpty ? "Nothing yet." : marks.map { "[section \($0.section), \(reader.item.whereabouts(.init(section: $0.section, offset: $0.start)))\($0.talk ? ", asked about" : "")] \($0.text)" }.joined(separator: "\n\n")
            },
            Tool(name: "commonplace", description: "Search everything the reader has marked in any book, article or paper, with the notes they wrote beside it. Finds passages by their words, not their meaning, so give several words the passage might use, including near synonyms. The best matches come first.", input: ["words": "Several words, separated by spaces"]) { [reader] in
                Commonplace.search($0["words"] as? String ?? "", in: reader.library, besides: reader.item)
            },
        ]
    }

    static func describe(_ tool: String, _ input: JSON) -> String {
        switch tool {
        case "search": "Looking for “\(input["words"] as? String ?? "")”"
        case "read": "Reading further"
        default: "Looking through your highlights"
        }
    }
}
