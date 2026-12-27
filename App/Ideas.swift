import SwiftUI
import UserNotifications

/// One file per thought. Dictating another sentence never rewrites the rest of the notebook.
nonisolated struct Idea: Codable, Identifiable {
    var id = UUID().uuidString, date = Date.now
    let paper, title: String, link: URL?, passage: Passage
    var image: URL?, paragraph: String?
    var words = "", insight = "", moves: [String] = [], plans: [String: String] = [:]
    var ties: [String: String] = [:], reminder: Date?
    var place: Item.Place { .init(section: passage.section, offset: passage.start) }
    var source: String { "\(title)\n\(link?.absoluteString ?? "")\n\(passage.text)" }
    /// Its picture is a formula cut from the page, and says all there is to say.
    var formula: Bool { image?.lastPathComponent.hasPrefix("formula-") == true }
    var empty: Bool { words.allSatisfy(\.isWhitespace) }

    static let folder = URL.applicationSupportDirectory.appending(path: "Ideas")
    private static let disk = DispatchQueue(label: "ideas")
    func keep() {
        Self.disk.async {
            let url = Self.folder.appending(path: id + ".json")
            if empty { try? FileManager.default.removeItem(at: url); return }
            do {
                try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
                try JSONEncoder().encode(self).write(to: url, options: .atomic)
            } catch { print("Could not keep idea: \(error.localizedDescription)") }
        }
    }
}

@Observable final class Notebook: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notebook()
    var entries: [Entry] = []
    var reveal: String?

    override init() {
        super.init()
        UNUserNotificationCenter.current().delegate = self
        let files = (try? FileManager.default.contentsOfDirectory(at: Idea.folder, includingPropertiesForKeys: nil)) ?? []
        entries = files.compactMap { url -> Idea? in
            try? JSONDecoder().decode(Idea.self, from: Data(contentsOf: url))
        }.sorted { $0.date > $1.date }.map { Entry($0) }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let id = response.notification.request.identifier
        await MainActor.run { self.reveal = id }
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .list] }

    func entry(_ id: String) -> Entry? { entries.first { $0.id == id } }
}

@Observable final class Entry: Identifiable {
    let id: String
    private(set) var idea: Idea
    var move: String?
    private(set) var planning: String?
    private(set) var writing = false
    private(set) var failed = false
    private(set) var draft = ""
    private var work: Task<Void, Never>?

    init(_ idea: Idea) { self.idea = idea; id = idea.id }

    func write(_ words: String) {
        guard words != idea.words else { return }
        let was = idea.empty
        if writing || failed || !idea.insight.isEmpty || !idea.moves.isEmpty || idea.reminder != nil {
            work?.cancel()
            writing = false; failed = false; draft = ""; planning = nil; move = nil
            if idea.reminder != nil { UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id]) }
            idea.insight = ""; idea.moves = []; idea.ties = [:]; idea.plans = [:]; idea.reminder = nil
        }
        idea.words = words
        if was != idea.empty {
            if was { Notebook.shared.entries.insert(self, at: 0) }
            else { Notebook.shared.entries.removeAll { $0.id == id } }
        }
        idea.keep()
    }

    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    func think(in library: Library, plan: String? = nil) {
        guard !idea.empty, !writing, plan.map({ idea.plans[$0] == nil }) ?? idea.moves.isEmpty else { return }
        guard let brain = Accounts.shared.brain else { failed = true; return }
        planning = plan; writing = true; failed = false; draft = ""
        let saved = plan == nil ? Notebook.shared.entries.filter { $0.id != id }.map(\.idea) : []
        let papers = library.items.filter { $0.shelf == .papers && $0.id != idea.paper }
        work = Task {
            let others = await Self.matches(idea, saved)
            guard !Task.isCancelled else { return }
            let input = Self.context(idea, others, papers, plan)
            let figure = await Self.sight(of: idea)
            guard !Task.isCancelled else { return }
            var talk = [brain.you(input, seeing: figure)]
            do {
                try await brain.answer(&talk, system: plan == nil ? Self.reply : Self.brief, tools: [], book: id) { piece in
                    if !Task.isCancelled { self.draft += piece }
                } doing: { _ in }
                guard !Task.isCancelled else { return }
                if let plan {
                    if !draft.isEmpty { idea.plans[plan] = draft; idea.keep() }
                    failed = draft.isEmpty
                } else {
                    let answer = Answer(draft)
                    idea.insight = answer.insight; idea.moves = answer.moves
                    for (n, why) in answer.ties where others.indices.contains(n) {
                        idea.ties[others[n].id] = why
                    }
                    failed = idea.insight.isEmpty || idea.moves.isEmpty
                    idea.keep()
                    if let date = Self.clock.date(from: answer.when), date > .now { await remind(date) }
                }
                guard !Task.isCancelled else { return }
            } catch { if Task.isCancelled { return }; failed = true }
            draft = ""
            writing = false
        }
    }

    /// The figure it's about, no larger than it needs to be to read its axes.
    @concurrent private static func sight(of idea: Idea) async -> Data? {
        guard !idea.formula, let source = idea.image, let file = Shelf.file(for: source), let image = UIImage(contentsOfFile: file.path(percentEncoded: false)) else { return nil }
        let scale = min(1, 1400 / max(image.size.width, image.size.height, 1)), size = CGSize(width: image.size.width * scale, height: image.size.height * scale), how = UIGraphicsImageRendererFormat()
        how.scale = 1; how.opaque = true
        return UIGraphicsImageRenderer(size: size, format: how).jpegData(withCompressionQuality: 0.85) { c in
            UIColor.white.setFill(); c.fill(CGRect(origin: .zero, size: size)); image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    private func remind(_ date: Date) async {
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true, !Task.isCancelled else { return }
        let note = UNMutableNotificationContent()
        note.title = idea.title; note.body = idea.words; note.sound = .default
        let at = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        do {
            try await center.add(.init(identifier: id, content: note, trigger: UNCalendarNotificationTrigger(dateMatching: at, repeats: false)))
            if !Task.isCancelled { idea.reminder = date; idea.keep() }
        } catch { return }
    }

    struct Answer {
        var insight = "", when = "", moves: [String] = [], ties: [Int: String] = [:]
        init(_ text: String) {
            for row in text.split(whereSeparator: \.isNewline) {
                let line = row.trimmingCharacters(in: .whitespaces), rest = line.dropFirst().trimmingCharacters(in: .whitespaces)
                switch line.first {
                case ">": if !rest.isEmpty { moves.append(rest) }
                case "!": when = rest
                case "@":
                    let digits = rest.prefix(while: \.isNumber)
                    if let n = Int(digits) { ties[n - 1] = String(rest.dropFirst(digits.count).drop(while: { $0 == ":" || $0.isWhitespace })) }
                default: insight += (insight.isEmpty ? "" : " ") + line
                }
            }
        }
    }

    /// A word shared with every entry tells us nothing. Look up distinctive words across
    /// the entire notebook, so an old experiment has the same chance as yesterday’s.
    @concurrent private static func matches(_ idea: Idea, _ saved: [Idea]) async -> [Idea] {
        func terms(_ text: String) -> Set<String> {
            Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.filter { $0.count > 3 }.map { String($0.prefix(6)) })
        }
        let query = terms(idea.words + " " + idea.passage.text)
        let found = saved.map { terms($0.words + " " + $0.title).intersection(query) }
        var count: [String: Int] = [:]
        for words in found { for word in words { count[word, default: 0] += 1 } }
        return zip(saved, found).compactMap { other, words in
            words.contains { count[$0, default: 0] * count[$0, default: 0] <= saved.count } ? other : nil
        }
    }

    private static func context(_ idea: Idea, _ others: [Idea], _ papers: [Item], _ plan: String?) -> String {
        var text = "Paper: \(idea.title)\nSource: \(idea.paragraph ?? idea.passage.text)\nMy idea: \(idea.words)"
        if let plan { return text + "\nObservation: \(idea.insight)\nTest: \(plan)" }
        text += "\nLocal time: \(clock.string(from: .now))\nEarlier ideas:"
        for (i, other) in others.enumerated() { text += "\n\(i + 1). \(other.title) — \(other.words)" }
        text += "\nOther papers: " + papers.map(\.title).joined(separator: " • ")
        return text
    }

    private static let reply = """
    You're the sharp lab partner of someone reading a paper. They've just said a thought out loud. Plain text, in their language, no invented details, no headings.
    First one sentence: the thing about their thought that matters most. Correct a wrong premise, or name the mechanism it hangs on, or the catch.
    Then a line that begins with > and says what to do next, today, in two short sentences starting with a verb. If they want something built or reproduced, it's that: the smallest piece worth building first, in what they asked for, on which data, and which number or behaviour in the paper says it's right. Otherwise it's the cheapest test that could change their mind: what's compared with what, what's measured, what they'd see if they're right. One batch beats a training run.
    A second > line only when they asked for a second, different thing.
    A line that begins with @1, @2 and so on, by the number of an earlier idea, only when that idea truly changes this one: how, in one sentence.
    A line that begins with ! and a time as YYYY-MM-DD HH:mm only when they ask to be reminded: the next such time, 09:00 unless they say. Never mention scheduling otherwise.
    """

    private static let brief = """
    Write a self-contained brief for the job they picked, ready for a coding agent to carry out today.
    Start with the smallest version that tells them something. For something to build: the pieces in order, shapes, the exact equations and settings the paper gives and where it gives them, and the check that says each piece is right. For something to test: data, splits, matched controls, steps, measurements, what would refute the idea. Then what would still be unknown. End with a compact runnable starter or a precise procedure if code makes no sense. State dependencies, check shapes and units. Distinguish proposed choices from reported facts. Never invent results, costs, citations or access to files. Use concise Markdown, short headings and fenced code. Write in the reader’s language.
    """
}
