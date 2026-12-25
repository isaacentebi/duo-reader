import SwiftUI

/// Your commonplace book: every passage you've marked, in every book, and the threads that run between them.
@Observable final class Commonplace {
    /// A passage together with where it came from.
    struct Passage: Identifiable, Hashable { let mark: Item.Mark, item: Item, place: String; var id: String { mark.id } }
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
    struct Link: Codable, Hashable { var a: String, b: String, why: String }
    private struct Saved: Codable {
        var threads: [Thread] = []
        var links: [Link] = []
        var woven: Set<String> = []          // passages the threads already take into account
    }

    private let library: Library
    private var saved: Saved
    private(set) var weaving = false
    private static let file = URL.applicationSupportDirectory.appending(path: "commonplace.json")

    var threads: [Thread] { saved.threads }
    var links: [Link] { saved.links }

    init(_ library: Library) {
        self.library = library
        saved = (try? JSONDecoder().decode(Saved.self, from: Data(contentsOf: Self.file))) ?? Saved()
    }

    /// Newest first.
    var passages: [Passage] {
        library.all.flatMap { item in item.marks.map { Passage(mark: $0, item: item, place: item.whereabouts(.init(section: $0.section, offset: $0.start))) } }.sorted { $0.mark.date > $1.mark.date }
    }
    /// What a passage speaks to elsewhere.
    func answers(to id: String) -> [(Passage, why: String)] {
        let all = Dictionary(passages.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return saved.links.compactMap { l in (l.a == id ? all[l.b] : l.b == id ? all[l.a] : nil).map { ($0, why: l.why) } }
    }
    func threads(with id: String) -> [Thread] { saved.threads.filter { $0.passages.contains(id) } }

    func see(_ thread: Thread) { if let i = saved.threads.firstIndex(where: { $0.id == thread.id }), !saved.threads[i].seen { saved.threads[i].seen = true; write() } }
    private func write() { try? JSONEncoder().encode(saved).write(to: Self.file, options: .atomic) }
}
