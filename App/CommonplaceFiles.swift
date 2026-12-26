import Foundation

/// Plain copies of everything you've marked, in the app's folder in Files: one per book, and one for the threads.
/// They are yours. Nothing in the app reads them back.
extension Commonplace {
    nonisolated static func markdown(_ books: [(item: Item, passages: [Passage])], threads: [Thread], links: [Link], byID: [String: Passage]) -> [String: String] {
        var out: [String: String] = [:]
        func quote(_ s: String) -> String { s.split(separator: "\n").map { "> \($0)" }.joined(separator: "\n>\n") }

        for (item, passages) in books {
            var s = "# \(item.title)\n"
            if !item.byline.isEmpty { s += "*\(item.byline)*\n" }
            if let link = item.link { s += "<\(link.absoluteString)>\n" }
            for p in passages {
                s += "\n\(quote(p.plain))\n\n"
                s += [p.place == item.title ? "" : p.place, "marked \(p.mark.date.formatted(date: .long, time: .omitted))"].filter { !$0.isEmpty }.joined(separator: ", ") + "\n"
                if let thought = p.mark.thought { s += "\n\(thought)\n" }
                for (other, why) in answers(to: p.id, links: links, byID: byID) { s += "\n- \(why) (\(other.author), *\(other.item.title)*)\n" }
                s += "\n---\n"
            }
            var name = Self.name(item.title)
            if out[name] != nil { name = Self.name("\(item.title), \(item.byline)") }
            out[name] = s
        }
        if !threads.isEmpty {
            out["Threads.md"] = "# Threads\n" + threads.map { t in
                "\n## \(t.title)\n\n\(t.note)\n\n" + t.passages.compactMap { byID[$0] }.map { "\(quote($0.plain))\n>\n> \($0.author), *\($0.item.title)*\n" }.joined(separator: "\n")
            }.joined()
        }
        return out
    }

    private nonisolated static func name(_ s: String) -> String {
        let safe = s.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>").union(.newlines)).joined(separator: " ").split(separator: " ").joined(separator: " ")
        return "\(safe.prefix(120)).md"
    }

    /// Writes what changed and takes away copies of books that no longer have anything in them. Other files in the folder aren't ours to touch.
    nonisolated static func lay(_ sheets: [String: String]) {
        let folder = URL.documentsDirectory, before = UserDefaults.standard.stringArray(forKey: "copies") ?? []
        for (name, text) in sheets {
            let file = folder.appending(path: name), data = Data(text.utf8)
            if (try? Data(contentsOf: file)) != data { try? data.write(to: file, options: .atomic) }
        }
        for gone in before where sheets[gone] == nil { try? FileManager.default.removeItem(at: folder.appending(path: gone)) }
        UserDefaults.standard.set(sheets.keys.sorted(), forKey: "copies")
    }
}
