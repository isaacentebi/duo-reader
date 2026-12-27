import Foundation

/// Something to read that isn't here yet. Where it lives is all it takes to fetch it.
nonisolated struct Find: Identifiable, Equatable, Sendable {
    var title, by, from: String, link: URL
    var cover: URL?
    /// How much it matters to those who'd know, where that's known.
    var weight = 0.0
    /// Everyone who wrote it. There's only room to name the first.
    var who = ""
    var id: URL { link }
}

/// One search over the papers of arXiv and the books of Project Gutenberg and Standard Ebooks.
nonisolated enum Finds {
    struct Found: Equatable, Sendable {
        var books: [Find] = [], papers: [Find] = []
        /// None of them could be reached.
        var lost = false
        /// Whichever has the closer match comes first.
        var papersFirst = false
    }

    @concurrent static func search(_ words: String) async -> Found {
        async let a = arxiv(words), b = hugging(words), c = inspire(words), d = gutenberg(words), e = standard(words)
        let (papers, near, physics, plain, fine) = await (a, b, c, d, e)
        // arXiv has them all, down to this morning's, but not which of them everybody means.
        var all: [URL: Find] = [:]
        for find in [papers, near, physics].compactMap({ $0 }).joined() { if let old = all[find.link] { all[find.link]!.weight = max(old.weight, find.weight) } else { all[find.link] = find } }
        // The same book twice is one too many. Standard Ebooks' is the better made, and has no subtitle.
        var seen = Set((fine ?? []).map { key($0.title) })
        let books = (fine ?? []) + (plain ?? []).filter { !seen.contains(head($0.title)) && seen.insert(key($0.title + $0.by)).inserted }
        let bookish = rank(books, words), learned = rank(Array(all.values), words)
        // An idea or a question isn't the name of anything. Then it's what they'd think of that counts.
        let few = bookish.finds.isEmpty && learned.finds.count < 6
        let papersToo = learned.finds + (few ? (near ?? []).filter { n in !learned.finds.contains { $0.link == n.link } } : [])
        return .init(books: Array(bookish.finds.prefix(8)), papers: Array(papersToo.prefix(12)), lost: [papers, near, physics, plain, fine].allSatisfy { $0 == nil }, papersFirst: learned.best > bookish.best)
    }

    private static func key(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") }
    private static func head(_ title: String) -> String { key(String(title.prefix { $0 != ":" && $0 != ";" })) }
    private static func bare(_ s: String) -> String { s.replacing(/^(the|a|an)\s/, with: "") }
    /// The ones that answer to the words, and first among them what everybody means by them.
    private static func rank(_ finds: [Find], _ words: String) -> (finds: [Find], best: Double) {
        let asked = key(words), want = asked.split(separator: " ")
        let all = finds.enumerated().map { n, f -> (find: Find, share: Double, close: Double, score: Double) in
            let title = key(f.title), have = Set((title + " " + key(f.who.isEmpty ? f.by : f.who)).split(separator: " "))
            // The last word may only be begun.
            let share = want.enumerated().reduce(0.0) { $0 + (have.contains($1.element) ? 1 : $1.offset == want.count - 1 && have.contains { h in h.hasPrefix(want.last!) } ? 0.7 : 0) } / Double(max(1, want.count))
            // They came in an order of their own, which decides where nothing else does.
            // How close it comes: its name is what you wrote, or begins with it, or it's by them.
            let close = share * 10 + (bare(head(f.title)) == bare(asked) ? 5 : key(f.who.isEmpty ? f.by : f.who).contains(asked) ? 4 : bare(title).hasPrefix(bare(asked)) ? 3 : 0)
            return (f, share, close, close + f.weight - Double(n) * 0.01)
        }.sorted { $0.score > $1.score }
        let near = all.filter { $0.share >= 0.5 }
        return (near.map(\.find), near.map(\.close).max() ?? 0)
    }

    private static func read(_ url: URL) async -> URL? {
        var ask = Fetcher.request(url)
        ask.timeoutInterval = 9
        guard let (file, r) = try? await URLSession.shared.download(for: ask), (r as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return file
    }

    // MARK: Papers

    /// arXiv asks for three seconds between one question and the next.
    private actor Turn {
        private var free = Date.distantPast
        func mine() async throws { let at = max(free, .now); free = at.addingTimeInterval(3); try await Task.sleep(for: .seconds(at.timeIntervalSinceNow)) }
    }
    private static let turn = Turn()

    /// Every word in the title or among the writers.
    private static func arxiv(_ words: String) async -> [Find]? {
        let each = key(words).split(separator: " ").prefix(9).map { "(ti:\($0) OR au:\($0))" }.joined(separator: " AND ")
        guard !each.isEmpty, (try? await turn.mine()) != nil else { return nil }
        let url = URL(string: "https://export.arxiv.org/api/query")!.appending(queryItems: [.init(name: "search_query", value: each), .init(name: "max_results", value: "60"), .init(name: "sortBy", value: "relevance")])
        return await read(url).flatMap(Node.read)?.all("entry").compactMap { entry in
            guard let title = entry.first("title")?.words, let link = entry.first("id")?.words, let id = URL(string: link).flatMap(Fetcher.arxivID) else { return nil }
            return paper(title, entry.all("author").map(\.words), id, 0)
        }
    }
    private static func paper(_ title: String, _ writers: [String], _ id: String, _ weight: Double) -> Find? {
        guard let link = URL(string: "https://arxiv.org/abs/\(id.replacing(/v\d+$/, with: ""))") else { return nil }
        let names = writers.map { n in let two = n.split(separator: ", "); return two.count == 2 ? "\(two[1]) \(two[0])" : n }
        // It says when it came: 2106.09685, and before 2007 hep-th/9711200.
        let two = id.firstMatch(of: /(?:^|\/)(\d\d)\d\d/)?.1.description ?? "", year = two.isEmpty ? "" : (id.contains("/") && two > "50" ? "19" : "20") + two
        // Some titles have TeX in them. It's read out as well as a line can.
        let title = title.contains("$") ? title.replacing(/\\[a-zA-Z]+\s?|[\$\{\}]/, with: "") : title
        return Find(title: title, by: names.count > 3 ? names[0] + " and others" : names.joined(separator: ", "), from: year, link: link, weight: weight, who: names.joined(separator: " "))
    }

    /// What people in machine learning read, in the order they'd think of it.
    private static func hugging(_ words: String) async -> [Find]? {
        struct Hit: Decodable {
            struct Paper: Decodable { struct Author: Decodable { let name: String? }; let id, title: String, authors: [Author]? }
            let paper: Paper
        }
        let url = URL(string: "https://huggingface.co/api/papers/search")!.appending(queryItems: [.init(name: "q", value: words), .init(name: "limit", value: "20")])
        guard let file = await read(url), let hits = try? JSONDecoder().decode([Hit].self, from: Data(contentsOf: file)) else { return nil }
        return hits.enumerated().compactMap { n, hit in paper(hit.paper.title.split(whereSeparator: \.isWhitespace).joined(separator: " "), (hit.paper.authors ?? []).compactMap(\.name), hit.paper.id, max(0, 6 - Double(n) * 0.5)) }
    }
    /// Physics and the mathematics near it, the most cited first.
    private static func inspire(_ words: String) async -> [Find]? {
        struct Answer: Decodable {
            struct Hits: Decodable { let hits: [Hit] }
            struct Hit: Decodable { let metadata: Paper }
            struct Paper: Decodable {
                struct Title: Decodable { let title: String }
                struct Print: Decodable { let value: String }
                struct Author: Decodable { let full_name: String }
                let titles: [Title], arxiv_eprints: [Print], authors: [Author]?, citation_count: Int?
            }
            let hits: Hits
        }
        let url = URL(string: "https://inspirehep.net/api/literature")!.appending(queryItems: [.init(name: "q", value: key(words) + " and arxiv_eprints.value:*"), .init(name: "sort", value: "mostcited"), .init(name: "size", value: "15"), .init(name: "fields", value: "titles,citation_count,arxiv_eprints,authors.full_name")])
        guard let file = await read(url), let answer = try? JSONDecoder().decode(Answer.self, from: Data(contentsOf: file)) else { return nil }
        return answer.hits.hits.map(\.metadata).compactMap { p in p.titles.first.flatMap { paper($0.title, (p.authors ?? []).map(\.full_name), p.arxiv_eprints.first?.value ?? "", log10(1 + Double(p.citation_count ?? 0)) * 1.5) } }
    }

    // MARK: Books

    private static func gutenberg(_ words: String) async -> [Find]? {
        let url = URL(string: "https://www.gutenberg.org/ebooks/search.opds/")!.appending(queryItems: [.init(name: "query", value: words)])
        // Books in a language you don't use come after the others.
        let mine = Set(Locale.preferredLanguages.compactMap { Locale(identifier: "en").localizedString(forLanguageCode: String($0.prefix(2))) })
        let all = await read(url).flatMap(Node.read)?.all("entry").compactMap { entry -> (Find, Bool)? in
            guard let n = entry.first("id")?.words.firstMatch(of: /\/ebooks\/(\d+)\.opds/)?.1, let title = entry.first("title")?.words else { return nil }
            // Some are recordings. Nothing says so but the little loudspeaker beside them.
            guard !entry.all("link").contains(where: { $0.attributes["href"]?.contains("oL2nkwAAAAlwSFlzAAAASAAAAEgA") == true }) else { return nil }
            let tongue = title.firstMatch(of: /\(([A-Z][a-z]+)\)$/).map { String($0.1) }
            return (Find(title: title.replacing(/\s+:\s+/, with: ": "), by: entry.first("content")?.words ?? "", from: "Project Gutenberg", link: URL(string: "https://www.gutenberg.org/ebooks/\(n)")!, cover: URL(string: "https://www.gutenberg.org/cache/epub/\(n)/pg\(n).cover.medium.jpg")), tongue.map(mine.contains) ?? true)
        }
        return all.map { all in all.filter(\.1).map(\.0) + all.filter { !$0.1 }.map(\.0) }
    }
    private static func standard(_ words: String) async -> [Find]? {
        let home = URL(string: "https://standardebooks.org")!
        return await read(home.appending(path: "ebooks").appending(queryItems: [.init(name: "query", value: words)])).flatMap(Node.read)?.all("li").compactMap { li in
            guard li.attributes["typeof"] == "schema:Book", let path = li.attributes["about"], let link = URL(string: path, relativeTo: home)?.absoluteURL else { return nil }
            let names = li.all("span").filter { $0.attributes["property"] == "schema:name" }.map(\.words)
            // One that isn't in the public domain yet is listed too, without a cover, and can't be had.
            guard let title = names.first, li.first("img") != nil else { return nil }
            return Find(title: title, by: names.dropFirst().joined(separator: ", "), from: "Standard Ebooks", link: link, cover: li.first("img")?.attributes["src"].flatMap { URL(string: $0, relativeTo: home)?.absoluteURL })
        }
    }

    /// The book itself, if the link is to one of theirs.
    static func file(_ page: URL) -> URL? {
        let parts = page.path().split(separator: "/").map(String.init)
        guard parts.first == "ebooks" else { return nil }
        if page.host()?.hasSuffix("gutenberg.org") == true, parts.count == 2, let n = Int(parts[1]) { return URL(string: "https://www.gutenberg.org/ebooks/\(n).epub3.images") }
        if page.host()?.hasSuffix("standardebooks.org") == true, (3...5).contains(parts.count), !parts.contains("downloads") { return page.appending(path: "downloads/\(parts.dropFirst().joined(separator: "_")).epub") }
        return nil
    }
    struct Problem: LocalizedError { var errorDescription: String? { "There’s nothing to read in this one, only pictures or sound." } }
    static func fetch(_ file: URL) async throws -> URL {
        var (got, r) = try await URLSession.shared.download(for: Fetcher.request(file))
        // Standard Ebooks thanks you on a page of its own, which then goes on to the book.
        if r.mimeType != "application/epub+zip", let page = try? String(contentsOf: got, encoding: .utf8), let on = page.firstMatch(of: /http-equiv="refresh" content="0; url=([^"]+)"/)?.1,
           let next = URL(string: String(on).replacing("&amp;", with: "&"), relativeTo: file)?.absoluteURL { (got, r) = try await URLSession.shared.download(for: Fetcher.request(next)) }
        guard r.mimeType == "application/epub+zip" else { throw (r as? HTTPURLResponse)?.statusCode == 404 ? Problem() : URLError(.cannotDecodeContentData) }
        return got
    }
}
