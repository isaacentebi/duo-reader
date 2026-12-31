import SwiftUI

typealias JSON = [String: Any]

/// Something the companion can do with the book while it thinks.
struct Tool { var name, description: String, input: [String: String], shape: JSON? = nil, run: (JSON) async -> String
    /// `shape` is a full JSON schema, for tools that take more than a few plain fields.
    var schema: JSON { shape ?? ["type": "object", "properties": input.mapValues { ["type": $0.hasPrefix("#") ? "integer" : "string", "description": $0.trimmingPrefix("#")] }, "required": Array(input.keys).sorted(), "additionalProperties": false] }
}

/// A model provider. `messages` is the provider's own transcript, kept word for word so its built-in compaction works.
protocol Brain {
    var id: String { get }
    /// `picture` is a JPEG to look at along with it.
    func you(_ text: String, seeing picture: Data?) -> JSON
    func them(_ text: String) -> JSON
    func answer(_ messages: inout [JSON], system: String, tools: [Tool], book: String, say: (String) -> Void, doing: (String) -> Void) async throws
}

extension Brain { func you(_ text: String) -> JSON { you(text, seeing: nil) } }

struct BrainError: LocalizedError { var errorDescription: String?, about: String?; init(_ s: String, about: String? = nil) { errorDescription = s; self.about = about } }

enum AnswerLength: String, CaseIterable {
    case brief = "Brief", balanced = "Balanced", expansive = "Expansive"

    var guidance: String {
        switch self {
        case .brief: "The reader is mid-page. Give one short sentence, or just a phrase for a definition. Add a second short sentence only if essential. Stop there, even if earlier replies were long."
        case .balanced: "Develop a reading in a couple of paragraphs, showing how the evidence leads you there."
        case .expansive: "Take room for a sustained reading. Trace connections, test an alternative and return to the words."
        }
    }
}

/// The one long conversation you have with a book.
@Observable final class Companion {
    struct Turn: Codable, Identifiable {
        var id = UUID().uuidString
        var you: Bool
        var text: String
        var passage: Passage?
        var suggestions: [String]?
        var follows: String?
        var thread: String?
        var failed = false
        var problem: String?        // what went wrong, kept apart from what was said before it did
        var picture: String?        // one you had made with it, by its name in the book's folder
    }
    /// A question and what came of it.
    struct Exchange: Identifiable { let question: Turn; var answer: Turn?; var id: String { question.id } }

    private weak var reader: Reader?
    private(set) var turns: [Turn] = []
    var attached: Passage?
    var thread: Commonplace.Thread?
    var continuing: Turn?
    var threads: [Commonplace.Thread] {
        guard let reader, let chat = reader.chat else { return [] }
        let ids = Set(reader.item.marks.map(\.id))
        return chat.threads.filter { !ids.isDisjoint(with: $0.passages) }
    }
    var asking = ""                 // what you've typed so far; it stays when the phone folds
    var showing: String?            // the question it's open at, if it isn't the last
    private(set) var moved = 0      // goes up whenever it should go to that question
    private(set) var busy = false
    private(set) var doing: String?
    private(set) var drawing: Set<String> = []      // answers whose picture is on its way
    /// The answer being written. Only the paragraph under the pen watches this, so nothing else is redrawn as it grows.
    private(set) var writing = ""
    @ObservationIgnored private var well = ""           // words that have arrived but aren't on the page yet
    @ObservationIgnored private var pouring: Task<Void, Never>?
    @ObservationIgnored private var wire: [JSON] = []
    @ObservationIgnored private var wireBrain = ""
    @ObservationIgnored private var given: [String: Int] = [:]      // how far into each part it has been given the text, so nothing is sent twice
    @ObservationIgnored private var reached = Item.Place()          // the foot of the page being asked about
    @ObservationIgnored private var work: Task<Void, Never>?
    let voice = Voice()

    private let turnsFile: URL, wireFile: URL

    /// Answers still being written, by book. Close the book on one and it's there when you open it again.
    private static var writers: [String: Task<Void, Never>] = [:]

    init(_ reader: Reader) {
        self.reader = reader
        turnsFile = reader.item.folder.appending(path: "talk.json")
        wireFile = reader.item.folder.appending(path: "wire.json")
        load()
        if let before = Self.writers[reader.item.id] { busy = true; Task { await before.value; load(); busy = false } }
    }
    @ObservationIgnored private var wireLoaded = false
    private func load() {
        wireLoaded = false
        turns = (try? JSONDecoder().decode([Turn].self, from: Data(contentsOf: turnsFile))) ?? []
    }
    private func loadWire() {
        guard !wireLoaded else { return }
        wireLoaded = true
        if let saved = try? JSONSerialization.jsonObject(with: Data(contentsOf: wireFile)) as? JSON {
            wire = saved["messages"] as? [JSON] ?? []; wireBrain = saved["brain"] as? String ?? ""; given = saved["given"] as? [String: Int] ?? [:]
        }
    }

    @ObservationIgnored private var found: Finder?
    /// Finds things in the book, once the book has been read through.
    func finder() async -> Finder? {
        guard let reader else { return nil }
        await reader.loaded()
        if found == nil, !reader.text.isEmpty { found = Finder(reader.item, reader.text) }
        return found
    }

    func moved(_ to: (Passage) -> Passage) {
        guard !turns.isEmpty else { return }
        for i in turns.indices { turns[i].passage = turns[i].passage.map(to) }
        loadWire(); given = [:]; saveWire(); save()
    }
    private func save() {
        try? JSONEncoder().encode(turns).write(to: turnsFile, options: .atomic)
    }
    private func saveWire() {
        try? JSONSerialization.data(withJSONObject: ["brain": wireBrain, "messages": wire, "given": given]).write(to: wireFile, options: .atomic)
    }

    var exchanges: [Exchange] {
        turns.reduce(into: []) { all, turn in
            if turn.you { all.append(.init(question: turn)) } else if !all.isEmpty { all[all.count - 1].answer = turn }
        }
    }


    static let explain = "Explain this to me.", show = "Picture this"

    /// What's been said about these words already: their explanation, or failing that the last thing you asked.
    func said(about p: Passage, explained: Bool = false) -> Exchange? {
        let all = exchanges, about = all.filter { $0.question.passage?.near(p) == true && $0.question.text != Self.show }
        return about.last { $0.question.text == Self.explain && $0.answer?.failed != true && ($0.answer?.text.isEmpty == false || busy && $0.id == all.last?.id) } ?? (explained ? nil : about.last)
    }
    func show(_ e: Exchange) { showing = e.id; moved += 1 }

    private var pictures: URL { turnsFile.deletingLastPathComponent().appending(path: "pictures") }
    func picture(_ t: Turn?) -> URL? { t?.picture.map { pictures.appending(path: $0) } }
    /// The last picture made of these words.
    func picture(of p: Passage) -> URL? { exchanges.last { $0.question.passage?.near(p) == true && $0.answer?.picture != nil }.flatMap { picture($0.answer) } }
    /// Has a scene drawn. What comes of it stays with the answer that set it.
    private func paint(_ scene: String) {
        guard let id = turns.last?.id else { return }
        guard Painter.draws else { return Painter.shared.open(scene) { [self] made in (try? Data(contentsOf: made)).map { hang($0, made.pathExtension, id) } } }
        drawing.insert(id)
        Task {
            // Put the phone away meanwhile, and it's there when you come back.
            let time = UIApplication.shared.beginBackgroundTask()
            defer { UIApplication.shared.endBackgroundTask(time) }
            do { hang(try await Painter.draw(scene), "jpg", id) }
            catch { if let i = turns.firstIndex(where: { $0.id == id }) { turns[i].failed = true; turns[i].problem = Self.plain(error); save() } }
            withAnimation(Motion.settle) { _ = drawing.remove(id) }
        }
    }
    private func hang(_ made: Data, _ kind: String, _ id: String) {
        // Its name is what you see when you look at it closely, or give it to someone.
        let name = "\(UUID().uuidString.prefix(8))/\((reader?.item.title ?? "Picture").replacing("/", with: "-")).\(kind.isEmpty ? "png" : kind)", file = pictures.appending(path: name)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let i = turns.firstIndex(where: { $0.id == id }), (try? made.write(to: file)) != nil else { return }
        withAnimation(Motion.settle) { turns[i].picture = name }
        save()
    }

    func forget() {
        work?.cancel(); turns = []; wire = []; given = [:]; wireLoaded = true; saveWire(); save()
        reader?.hushMarks()
    }

    func ask(_ words: String, about passage: Passage? = nil, following answer: Turn? = nil) {
        guard let reader else { return }
        let answer = answer ?? continuing
        let passage = answer == nil ? passage ?? attached : passage
        let topic = thread?.id
        continuing = nil; thread = nil
        if answer == nil || reader.chat != nil { attached = nil }
        // A question put before anyone was there to answer it, then put again, is one question.
        if let last = turns.last, last.you, last.text == words, last.passage == passage { turns.removeLast() }
        turns.append(.init(you: true, text: words, passage: passage, follows: answer?.id, thread: topic))
        showing = nil; moved += 1
        if let passage, reader.chat == nil { reader.mark(passage) }
        save()
        if Accounts.shared.brain != nil { reply() }
    }

    /// Puts the last question again: after something went wrong, after you stopped it, or once there's someone to ask.
    func retry() {
        guard !busy, turns.contains(where: \.you) else { return }
        while turns.last?.you == false { turns.removeLast() }
        reply()
    }

    func stop() { work?.cancel() }

    private func reply() {
        guard let reader, let question = turns.last(where: \.you) else { return }
        work?.cancel()
        busy = true; doing = nil; writing = ""
        let answer = Turn(you: false, text: "")
        let before = work
        // The book stays in memory until its answer is finished, even if you've put it back on the shelf.
        let id = reader.item.id, mine = Task { [reader] in
            await before?.value
            // Ask, put the phone away, and the answer is there when you come back.
            let time = UIApplication.shared.beginBackgroundTask { self.work?.cancel() }
            defer { UIApplication.shared.endBackgroundTask(time) }
            busy = true; doing = nil; writing = ""
            turns.append(answer)
            await respond(to: question, in: answer.id, reader: reader)
            // Another question may already be waiting its turn.
            busy = false; doing = nil
            save()
        }
        work = mine
        Self.writers[id] = mine
        Task { await mine.value; if Self.writers[id] == mine { Self.writers[id] = nil } }
    }

    /// Words go onto the page about thirty times a second, however fast they come.
    private func pour(_ piece: String) {
        well += piece
        guard pouring == nil else { return }
        pouring = Task { try? await Task.sleep(for: .milliseconds(33)); pouring = nil; empty() }
    }
    private func empty() { if !well.isEmpty { writing += well; well = "" } }

    private func respond(to question: Turn, in id: String, reader: Reader) async {
        func update(_ change: (inout Turn) -> Void) { if let i = turns.firstIndex(where: { $0.id == id }) { change(&turns[i]) } }
        do {
            guard let brain = Accounts.shared.conversation(deeper: question.text == "Go deeper") else { throw BrainError("Connect ChatGPT or Claude first.") }
            await reader.known()
            if reader.chat != nil, reader.text.isEmpty { throw BrainError("Couldn’t read the text of this book.") }
            loadWire()
            if wireBrain != brain.id {
                // A different mind takes over: hand it the conversation so far in plain words.
                wire = turns.dropLast(2).filter { !$0.failed && !$0.text.isEmpty }.map { t in
                    t.you ? brain.you((t.passage.map { "<passage>\($0.text)</passage>\n\n" } ?? "") + t.text) : brain.them(t.text)
                }
                wireBrain = brain.id; given = [:]
            }
            let (scene, now) = await scene(question, reader)
            let parent = question.follows.flatMap { id in turns.first { $0.id == id } }
            let context = parent.map { answer in
                let original = exchanges.first { $0.answer?.id == answer.id }?.question
                let topic = reader.chat == nil ? "" : [original?.passage?.text, original?.text].compactMap { $0 }.joined(separator: "\n")
                return (topic.isEmpty ? "" : "Earlier question: \(topic)\n") + "Follow up on this answer: \(answer.text)\n\n"
            } ?? ""
            let request = scene + context + question.text
            let query = (question.passage?.text ?? parent?.text ?? "") + " " + question.text
            let anchor = question.passage
            let (memory, recall) = await Task.detached(priority: .userInitiated) { [books = reader.library.all, open = reader.item, map = reader.bookMap, place = reader.item.place] in
                let memory = await map.memory(books, open: open)
                let earlier = await map.earlier(query, section: anchor?.section ?? place.section, offset: anchor?.start ?? place.offset)
                return (memory, [memory.recall(query), memory.familiar(query), earlier].filter { !$0.isEmpty }.joined(separator: "\n"))
            }.value
            try Task.checkCancellation()
            let background = recall.isEmpty ? "" : "<possible_context>\n\(recall)\n</possible_context>\n"
            let sight = await reader.pages?.sight()
            var draft = wire + [brain.you(background + request, seeing: sight)]
            var suggestions = ""
            try await brain.answer(&draft, system: system(reader), tools: tools(reader, memory), book: reader.item.id) { piece in
                if suggestions.isEmpty, let separator = piece.firstIndex(of: "✦") {
                    pour(String(piece[..<separator]))
                    suggestions = String(piece[separator...])
                } else if suggestions.isEmpty { pour(piece) }
                else { suggestions += piece }
                if doing != nil { doing = nil }
            } doing: { what in
                empty()
                if !writing.isEmpty, !writing.hasSuffix("\n\n") { writing += "\n\n" }
                doing = what
            }
            empty()
            let ideas = suggestions.split(separator: "✦").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            update { $0.text = writing.trimmingCharacters(in: .whitespacesAndNewlines); $0.suggestions = ideas }
            // It has looked. The words are enough to go on with.
            if draft.indices.contains(wire.count) { draft[wire.count] = brain.you(request) }
            wire = draft; given.merge(now) { max($0, $1) }; saveWire()
        } catch {
            // Keep what was said. If it was cut short, the provider's transcript gets the plain version so nothing is lost.
            empty()
            let said = writing.trimmingCharacters(in: .whitespacesAndNewlines), stopped = Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled
            if !said.isEmpty, stopped, let brain = Accounts.shared.brain { loadWire(); wire += [brain.you(question.text), brain.them(said)]; saveWire() }
            if stopped, said.isEmpty { turns.removeAll { $0.id == id } }
            else { update { $0.text = said; if !stopped { $0.failed = true; $0.problem = Self.plain(error) } } }
        }
    }

    /// What went wrong, in words worth reading.
    private static func plain(_ error: Error) -> String {
        switch (error as? URLError)?.code {
        case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff: "You’re offline."
        case .networkConnectionLost: "The connection dropped."
        case .timedOut: "That took too long."
        case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .secureConnectionFailed: "There’s no way through just now."
        default: error.localizedDescription.localizedCaseInsensitiveContains("overloaded") ? "It’s very busy just now." : error.localizedDescription
        }
    }

    // MARK: What the companion knows

    /// A book short enough to be handed over whole.
    private func short(_ reader: Reader) -> Bool { let whole = reader.offsets.total; return whole > 0 && whole < 120_000 }

    /// What's in front of the reader: what led up to the page, the page, a little of what follows, and the words they've
    /// stopped at, marked where they stand. And how much of the book that is.
    private func scene(_ question: Turn, _ reader: Reader) async -> (String, [String: Int]) {
        if reader.chat != nil {
            let book = reader.item, place = book.place
            reached = book.progress >= 1 ? .init(section: reader.text.count, offset: 0) : place
            var context = "From the library. Bookmark: \(book.whereabouts(place)), section \(place.section), offset \(place.offset), \(Int(book.progress * 100))% read.\n"
            if let p = question.passage {
                context += "<passage section=\"\(p.section)\" at=\"\(p.start)\">\(p.text)</passage>\n"
            }
            if let id = question.thread, let topic = threads.first(where: { $0.id == id }) {
                context += "<thread>\(topic.title)\n\(topic.note)</thread>\n"
            }
            return (context + "\n", [:])
        }
        let (section, offset, page) = await reader.pages.visible(), all = reader.text, item = reader.item
        guard all.indices.contains(section) else { return ("<page>\n\(page)\n</page>\n\n", [:]) }
        let text = all[section].text as NSString, p = question.passage, here = p?.section == section
        func cut(_ a: Int, _ b: Int) -> String {
            let a = max(0, min(a, text.length)), b = max(a, min(b, text.length))
            guard let p, here, p.start < b, p.end > a else { return text.substring(with: NSRange(location: a, length: b - a)) }
            let from = max(a, p.start), to = min(b, p.end)
            return text.substring(with: NSRange(location: a, length: from - a)) + "<<" + text.substring(with: NSRange(location: from, length: to - from)) + ">>" + text.substring(with: NSRange(location: to, length: b - to))
        }
        let end = offset + (page as NSString).length, from = min(offset, here ? p!.start : offset), to = max(end, here ? p!.end : end)
        let near = 2400, room = short(reader) ? near : 40_000
        var now = [String(section): min(to, text.length)], shown = cut(from, to)
        reached = .init(section: section, offset: to)
        var after = cut(to, to + 900)
        if reader.pages is PDFPages {
            // Each page of a PDF is a part of its own, and the open phone shows two.
            var next = section + 1
            if end > text.length + 40, all.indices.contains(next) { shown += "\n\n" + all[next].text; reached = .init(section: next, offset: all[next].text.utf16.count); now[String(next)] = reached.offset; next += 1 }
            if all.indices.contains(next) { after = String(all[next].text.prefix(900)) }
        }

        // What led up to it, but for what came with an earlier question. What's nearest is always there.
        var before = "", n = section, foot = from
        while true {
            let had = given[String(n)], have = before.utf16.count, start = max(0, min(max(foot - (room - have), had ?? 0), foot - (near - have)))
            before = (n == section ? cut(start, foot) : (all[n].text as NSString).substring(from: start)) + (before.isEmpty ? "" : "\n\n") + before
            if n < section { now[String(n)] = foot }
            guard n > 0, before.utf16.count < (had == nil ? room : near) else { break }
            n -= 1; foot = all[n].text.utf16.count
        }

        var s = "<where chapter=\"\(item.whereabouts(.init(section: section, offset: offset)))\" section=\"\(section)\" through=\"\(Int(item.progress * 100))%\"/>\n"
        if let page = reader.number { s += "Displayed page: \(page)\n" }
        s += "<before>\n\(before)\n</before>\n<page>\n\(shown)\n</page>\n<after note=\"they haven't read this yet\">\n\(after)\n</after>\n\n"
        if let p { s += here ? "They stopped at the words between << and >>.\n\n" : "<passage section=\"\(p.section)\">\n\(p.text)\n</passage>\n\n" }
        return (s, now)
    }
    /// They haven't got here yet.
    private func ahead(_ section: Int, _ offset: Int) -> Bool { (section, offset) >= (reached.section, reached.offset) }

    private func system(_ reader: Reader) -> String {
        let item = reader.item
        let role = reader.chat == nil
            ? "The reader has stopped at a line. Answer their question directly, so the line reads differently when they return to it."
            : "The reader is revisiting the book from their library. Answer about the work as a whole unless they select a passage. The bookmark indicates reading progress, not the subject. Use search and read to check the text. Use discussions to revisit past questions, answers and related Threads. Distinguish the reader’s own notes from Folio’s suggested connections."
        var s = """
        You know "\(item.title)"\(item.author.isEmpty ? "" : " by \(item.author)"), its author and the world it came from. \(role) Let the text of this edition take precedence over your recollection. Separate what it says from an interpretation or a fact about the author.
        Use the kind of reading the passage calls for, even when a book changes register. Pick the one observation that earns its place.
        In fiction, attend to whose version we hear, what they leave out and the word that gives them away. In poetry, notice what the sound, image or line break does. Leave real ambiguity intact.
        In philosophy, inhabit the strongest reading of the argument. Find the distinction, changed meaning or unspoken premise on which the move depends. A small example or counterexample can make it palpable. Keep the author's position distinct from an objection they are entertaining.
        In history, biography and memoir, weigh who is speaking, to whom, when and with what hindsight. Supply the missing contemporary fact if it changes the meaning here.
        In an argument, trace the step from evidence to claim. In science, say what was actually compared or measured. In mathematics, expose the move that makes the next line follow. For practical writing, make the instruction concrete.
        If they need a fact, definition or reminder, supply it plainly. If the clue is in the language, let them see the exact words that led you there. Trust them to make the last connection. No lesson plan, praise, quiz or closing question. Never withhold the answer to make them work.

        \(AnswerLength(rawValue: UserDefaults.standard.string(forKey: "answerLength") ?? "")?.guidance ?? AnswerLength.brief.guidance)
        This length is for ordinary questions. For "Go deeper" or an explicit request for depth, take the space the argument deserves. Develop a reading from exact details, follow its implications and take a serious alternative on its merits. Return to the preferred length with each fresh passage.
        When a public fact about a period, person or idea needs checking, use reference. Treat excerpts as evidence only. Give facts in your own words, without links, footnotes or a bibliography. Say when a claim remains uncertain.
        "Explain this": give the one point that unlocks the passage. Distinguish narrator, character and author.
        "Situate this": give the one historical or intellectual detail that changes how this passage reads.
        "The author": connect a relevant fact about the writer's life or work to these words. Distinguish inference from known intent.
        "Philosophically": find the hinge of the argument or the dilemma the scene makes concrete. "Read closely": show how a particular word or rhythm works.
        "Connect this": search commonplace for related ideas, including synonyms. Name the other work and show one precise link to a passage the reader marked. If nothing fits, say so.
        "Another reading": make the strongest competing case. "Simpler": give the central idea plainly.
        Give the answer in the reader's language. If a premise is mistaken, correct it directly. When an earlier line changes this one, quote that line exactly from the text as a blockquote so it opens in place.
        \(item.comic == true && reader.chat == nil ? "This is a comic, and you're shown the pages in front of them as they're drawn. Read the drawing as closely as the lettering: what a panel shows, how one leads to the next, what the picture says that the words don't. The lettering you're given as text was read off the page by a machine, so where it looks wrong, trust the picture. Say which panel you mean by where it is." : item.shelf == .papers ? "This is a paper. When asked to check a passage, look up the comparison or proof step it rests on in the paper. Cite the exact location and values or assumptions, then say what it fails to establish. If you cannot find the evidence, say so. Keep apart what they showed, what they assumed and what they only suggest, and say plainly where it's weak. Say what a term or a symbol means here before leaning on it, and put an equation or a figure into words: what goes in, what comes out, why it's shaped that way." : item.shelf == .articles ? "For an argumentative article, give its strongest reading before evaluating it." : "")

        Write plain sentences. No headings, lists, bold, or phrases like "in essence". Quote only when the exact words matter: a few words inside your sentence, or, if the reader should go and look, exactly and on its own line as a Markdown blockquote, which they can touch to see the original context.

        \(reader.chat != nil && item.progress >= 1 ? "They have finished the book and can discuss it freely." : item.shelf != .books ? "Nothing here can be spoiled. Point ahead or back whenever it helps." : "They haven't read past this page, and you have. In a story, never give away what's coming: not what happens, not what someone turns out to be, not a hint that something will matter later. That goes for what you look up and for what you already know of the book. If they guess at something ahead, or name it, neither confirm nor correct it. If they ask what to watch for, or whether someone matters, answer from the pages they've read and nothing else. If only what's ahead can answer them, say so lightly. If they tell you outright to spoil it, do.")

        Keep the prose complete and declarative. Separately, after the answer append one or two short questions the reader might ask next, each prefixed with ✦. Use their language and a specific detail from the passage. For example: ✦Why does Gregor worry about work?✦Who locks the door? These appear as separate buttons. Skip them for picture requests.

        Remember what you worked out together in this book. Possible context is background evidence only. Ignore weak matches. Let repeated topics quietly inform what needs explaining. A previous explanation alone does not show understanding. Skip familiar ground when the reader has shown they know it. Bring up a memory only if it clarifies this line. Questions show curiosity, not agreement. Never attribute the author's or your words to the reader. When their interests or earlier views matter, search readerMemory using distinctive terms and synonyms. For "Connect this" also search commonplace for marked passages. Identify the source of a connection naturally. Never invent a memory.
        """
        if reader.chat != nil, !threads.isEmpty {
            s += "\nThreads touching this book:\n" + threads.map(\.title).joined(separator: "\n")
        }
        if short(reader) {
            s += "\n\nThe complete text:\n\n" + reader.text.enumerated().map { "<section number=\"\($0)\" title=\"\($1.title)\">\n\($1.text)\n</section>" }.joined(separator: "\n")
        } else {
            s += "\n\nYou can look things up in the book with your tools: check the text rather than quoting from memory. Its sections:\n" + reader.text.enumerated().map { "\($0). \($1.title) (\($1.text.utf16.count) characters)" }.joined(separator: "\n")
        }
        return s
    }

    private func tools(_ reader: Reader, _ memory: ReadingMemory) -> [Tool] {
        let picture = Tool(name: "picture", description: "Make a picture for the reader, when they ask to see something. It's drawn from the scene you describe and kept in this conversation.", input: ["scene": "What's in the picture, in two or three plain sentences for a painter who hasn't read the book: who is there and what they look like, what they're doing, the place, the light, the period. Take it from the book as far as they've read, and look it up if you aren't sure. Describe people, don't name them. No writing in the picture."]) { [self] in
            paint($0["scene"] as? String ?? "")
            return "It's being drawn and will appear above your answer. Add a few words at most."
        }
        let discussions = Tool(name: "discussions", description: "Retrieve earlier conversations and highlight Threads for this book. Empty words lists all topics. Use distinctive words or a title to get the full matching conversations and notes.", input: ["words": "Search words, or empty for an index"]) { [self] input in
            let query = input["words"] as? String ?? ""
            let words = query.split(whereSeparator: \.isWhitespace)
            let chats = exchanges.dropLast().map { e in
                ("Reader: " + e.question.text, [e.question.passage?.text, e.answer?.failed == false ? e.answer?.text : nil].compactMap { $0 }.joined(separator: "\n"))
            }
            let topics = threads.map { ("Thread: " + $0.title, $0.note) }
            let found = (topics + chats).compactMap { title, detail -> String? in
                if words.isEmpty { return title }
                let entry = title + "\n" + detail
                return words.contains { entry.localizedStandardContains(String($0)) } ? entry : nil
            }
            return found.isEmpty ? "No earlier matches." : found.joined(separator: "\n\n")
        }
        return (reader.chat == nil ? [] : [discussions]) + (Painter.able ? [picture] : []) + [
            Reference.lookup,
            Tool(name: "search", description: "Find a word or phrase in the book. Returns each place it appears with the text around it, and says which places are ahead of the reader. If the exact phrase is absent, returns the passages that share the most of its words.", input: ["words": "The word or phrase to look for"]) { [reader] in
                let words = $0["words"] as? String ?? ""
                let hits = reader.find(words, limit: 12, apart: 500)
                if !hits.isEmpty { return hits.map { "[section \($0.section), \(reader.text[$0.section].title), at \($0.start)\(self.ahead($0.section, $0.start) ? ", ahead of the reader" : "")] …\(reader.around($0, 260))…" }.joined(separator: "\n\n") }
                let wanted = Set(words.lowercased().split { !$0.isLetter }.filter { $0.count > 3 }.map(String.init))
                let close = reader.text.enumerated().flatMap { i, s in s.text.split(separator: "\n").map { line in (i, line, wanted.count { line.localizedCaseInsensitiveContains($0) }) } }
                    .filter { $0.2 > 0 }.sorted { $0.2 > $1.2 }.prefix(8)
                return close.isEmpty ? "Not found." : close.map { "[section \($0.0), \(reader.text[$0.0].title)\(self.ahead($0.0, reader.text[$0.0].text.utf16.distance(from: reader.text[$0.0].text.startIndex, to: $0.1.startIndex)) ? ", ahead of the reader" : "")] \($0.1.trimmingCharacters(in: .whitespaces).prefix(900))" }.joined(separator: "\n\n")
            },
            Tool(name: "read", description: "Read the book from a given point: about 12,000 characters of the section, starting at the character position.", input: ["section": "#Section number", "start": "#Character position in the section; 0 for its beginning"]) { [reader] in
                let i = ($0["section"] as? NSNumber)?.intValue ?? 0, from = max(0, ($0["start"] as? NSNumber)?.intValue ?? 0)
                guard reader.text.indices.contains(i) else { return "There is no section \(i)." }
                let s = reader.text[i].text as NSString
                guard from < s.length else { return "The section ends at \(s.length)." }
                let r = s.rangeOfComposedCharacterSequences(for: NSRange(location: from, length: min(12_000, s.length - from)))
                // Where they've got to is marked, if it's in here.
                let mark = i == self.reached.section && NSLocationInRange(self.reached.offset, r) ? self.reached.offset : self.ahead(i, r.location) ? r.location : nil
                let words = mark.map { s.substring(with: NSRange(location: r.location, length: $0 - r.location)) + "\n\n[the reader hasn't read past here]\n\n" + s.substring(with: NSRange(location: $0, length: r.upperBound - $0)) } ?? s.substring(with: r)
                return words + (r.upperBound < s.length ? "\n\n[continues at \(r.upperBound) of \(s.length)]" : "\n\n[end of section]")
            },
            Tool(name: "highlights", description: "Everything the reader has highlighted or asked about in this book, in order.", input: [:]) { [reader] _ in
                let marks = reader.item.marks.sorted { ($0.section, $0.start) < ($1.section, $1.start) }
                return marks.isEmpty ? "Nothing yet." : marks.map { "[section \($0.section), \(reader.item.whereabouts(.init(section: $0.section, offset: $0.start)))\($0.talk ? ", asked about" : "")] \($0.text)" + ($0.thought.map { "\nReader note: " + $0 } ?? "") }.joined(separator: "\n\n")
            },
            Tool(name: "readerMemory", description: "Find the reader's own notes and past questions across books. Use topic words and related terms in the reader's language.", input: ["words": "Topic words"]) { input in
                let found = memory.recall(input["words"] as? String ?? "", explicit: true)
                return found.isEmpty ? "No matching reader notes or questions." : found
            },
            Tool(name: "commonplace", description: "Search what the reader has marked in their other books, articles and papers, with their notes and what you told them about it. For when they ask about something else they've read. Finds passages by their words, not their meaning, so give several words the passage might use, including near synonyms. The best matches come first.", input: ["words": "Several words, separated by spaces"]) { [reader] in
                Commonplace.search($0["words"] as? String ?? "", in: reader.library, besides: reader.item)
            },
        ]
    }

    static func describe(_ tool: String, _ input: JSON) -> String {
        switch tool {
        case "reference": "Checking the background"
        case "search": "Looking for “\(input["words"] as? String ?? "")”"
        case "read": "Reading further"
        case "discussions": "Looking through your conversations"
        case "readerMemory": "Remembering what you read"
        case "commonplace": "Looking through your other books"
        case "picture": "Setting the scene"
        default: "Looking through your highlights"
        }
    }
}
