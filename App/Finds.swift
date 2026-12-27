import Foundation

/// Something to read that isn't here yet. Where it lives is all it takes to fetch it.
nonisolated struct Find: Identifiable, Equatable, Sendable {
    var title, by, from: String, link: URL
    var cover: URL?
    var cited = 0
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
        async let a = arxiv(words), b = cited(words, byTitle: true), c = cited(words, byTitle: false), d = gutenberg(words), e = standard(words)
        let (papers, known, near, plain, fine) = await (a, b, c, d, e)
        // arXiv has them all, down to this morning's. How much each is cited is known elsewhere.
        var all: [URL: Find] = [:]
        for find in [papers, known, near].compactMap({ $0 }).joined() { if let old = all[find.link] { all[find.link]!.cited = max(old.cited, find.cited) } else { all[find.link] = find } }
        // The same book twice is one too many. Standard Ebooks' is the better made, and has no subtitle.
        var seen = Set((fine ?? []).map { key($0.title) })
        let books = (fine ?? []) + (plain ?? []).filter { !seen.contains(head($0.title)) && seen.insert(key($0.title + $0.by)).inserted }
        let bookish = rank(books, words), learned = rank(Array(all.values), words)
        return .init(books: Array(bookish.finds.prefix(8)), papers: Array(learned.finds.prefix(12)), lost: [papers, known, near, plain, fine].allSatisfy { $0 == nil }, papersFirst: learned.best > bookish.best)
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
            return (f, share, close, close + log10(1 + Double(f.cited)) * 1.5 - Double(n) * 0.01)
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
        guard var all = await read(url).flatMap(Node.read)?.all("entry").compactMap({ entry -> Find? in
            guard let title = entry.first("title")?.words, let link = entry.first("id")?.words, let id = URL(string: link).flatMap(Fetcher.arxivID) else { return nil }
            return paper(title, entry.all("author").map(\.words), id, 0)
        }) else { return nil }
        guard !all.isEmpty else { return all }
        let known = await works("locations.landing_page_url:" + all.map { "http://arxiv.org/abs/" + $0.link.path().dropFirst(5) }.joined(separator: "|"), all.count) ?? []
        for k in known { if let i = all.firstIndex(where: { $0.link == k.link }) { all[i].cited = k.cited } }
        return all
    }
    private static func paper(_ title: String, _ writers: [String], _ id: String, _ cited: Int) -> Find? {
        guard let link = URL(string: "https://arxiv.org/abs/\(id.replacing(/v\d+$/, with: ""))") else { return nil }
        let names = writers.map { n in let two = n.split(separator: ", "); return two.count == 2 ? "\(two[1]) \(two[0])" : n }
        // It says when it came: 2106.09685, and before 2007 hep-th/9711200.
        let two = id.firstMatch(of: /(?:^|\/)(\d\d)\d\d/)?.1.description ?? "", year = two.isEmpty ? "" : (id.contains("/") && two > "50" ? "19" : "20") + two
        // Some titles have TeX in them. It's read out as well as a line can.
        let title = title.contains("$") ? title.replacing(/\\[a-zA-Z]+\s?|[\$\{\}]/, with: "") : title
        return Find(title: title, by: names.count > 3 ? names[0] + " and others" : names.joined(separator: ", "), from: year, link: link, cited: cited, who: names.joined(separator: " "))
    }

    /// The ones most cited among those with these words, and those they're about.
    private static func cited(_ words: String, byTitle: Bool) async -> [Find]? {
        let here = "locations.source.id:S4306400194", asked = key(words)
        return byTitle ? await works("\(here),title.search:\(asked)", 15, [.init(name: "sort", value: "cited_by_count:desc")]) : await works(here, 15, [.init(name: "search", value: asked)])
    }
    /// OpenAlex, an open index of what's been published and who cites it.
    private static func works(_ filter: String, _ most: Int, _ more: [URLQueryItem] = []) async -> [Find]? {
        struct Works: Decodable {
            struct Work: Decodable {
                struct Place: Decodable { let landing_page_url: String? }
                struct Ship: Decodable { struct Author: Decodable { let display_name: String? }; let author: Author }
                let title: String?, cited_by_count: Int?, locations: [Place], authorships: [Ship]
            }
            let results: [Work]
        }
        let url = URL(string: "https://api.openalex.org/works")!.appending(queryItems: [.init(name: "per_page", value: "\(most)"), .init(name: "select", value: "title,cited_by_count,locations,authorships"), .init(name: "filter", value: filter)] + more)
        guard let file = await read(url), let works = try? JSONDecoder().decode(Works.self, from: Data(contentsOf: file)) else { return nil }
        return works.results.compactMap { w in
            guard let title = w.title, let id = w.locations.lazy.compactMap({ $0.landing_page_url.flatMap(URL.init(string:)).flatMap(Fetcher.arxivID) }).first else { return nil }
            return paper(title.replacing(/<[^>]+>/, with: ""), w.authorships.compactMap(\.author.display_name), id, w.cited_by_count ?? 0)
        }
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
