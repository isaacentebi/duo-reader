import WebKit

struct Writer: Codable {
    let feed: URL
    // Kept apart from the articles so deleting a post doesn't bring it back tomorrow.
    var seen: Set<String>
    var waiting: Set<String> = []

    struct Issue: Decodable { var alternate: URL?, posts: [Capture]? }

    static func read(_ url: URL, seen: Set<String>? = nil) async throws -> Issue {
        let (data, response) = try await URLSession.shared.data(for: Fetcher.request(url))
        guard let source = String(data: data, encoding: .utf8) else { throw Fetcher.Problem() }
        let script = try String(contentsOf: Bundle.main.url(forResource: "feed", withExtension: "js", subdirectory: "Web")!, encoding: .utf8)
        let web = WKWebView()
        web.customUserAgent = Fetcher.request(url).value(forHTTPHeaderField: "User-Agent")
        var args: [String: Any] = ["source": source, "url": (response.url ?? url).absoluteString]
        args["known"] = seen.map { Array($0) as Any } ?? NSNull()
        let answer = try await web.callAsyncJavaScript(script + "\nreturn JSON.stringify(feed(source, url, known))", arguments: args, in: nil, contentWorld: .defaultClient)
        guard let json = answer as? String else { throw Fetcher.Problem() }
        return try JSONDecoder().decode(Issue.self, from: Data(json.utf8))
    }

    static func find(_ home: URL) async -> (URL, [Capture])? {
        if home.site == "paulgraham.com" {
            let essays = home.appending(path: "articles.html")
            guard let posts = try? await read(essays).posts, !posts.isEmpty else { return nil }
            return (essays, posts)
        }
        let page = try? await read(home)
        if let posts = page?.posts, !posts.isEmpty { return (home, posts) }
        var tried: Set<URL> = []
        let paths = ["feed", "rss", "atom.xml"]
        for url in [page?.alternate].compactMap({ $0 }) + paths.map({ home.appending(path: $0) }) where tried.insert(url).inserted {
            if let posts = try? await read(url).posts, !posts.isEmpty { return (url, posts) }
        }
        return nil
    }
}

extension Library {
    func follow(_ home: URL) async -> Bool {
        let site = home.site
        if writers[site] != nil { return true }
        guard let (feed, posts) = await Writer.find(home), let latest = posts.first else { return false }
        guard writers[site] == nil else { return true }
        writers[site] = Writer(feed: feed, seen: Set(posts.dropFirst().map(\.url)))
        await refresh(site, posts: [latest])
        return true
    }

    func refresh(_ site: String, posts: [Capture]? = nil) async {
        guard var writer = writers[site], checking.insert(site).inserted else { return }
        defer { checking.remove(site) }
        let issue: [Capture]
        if let posts { issue = posts }
        else { issue = (try? await Writer.read(writer.feed, seen: writer.seen).posts) ?? [] }
        guard writers[site]?.feed == writer.feed else { return }
        let links = Set(issue.map(\.url))
        let retry = writer.waiting.subtracting(links).map { Capture(url: $0, extract: true) }
        for post in retry + issue.reversed() where !writer.seen.contains(post.url) {
            guard writers[site]?.feed == writer.feed else { return }
            guard let link = URL(string: post.url) else { continue }
            writer.waiting.insert(post.url)
            writers[site] = writer
            if !all.contains(where: { $0.link == link }) {
                guard var item = try? await Fetcher.post(post, link) else { continue }
                if writers[site]?.feed != writer.feed || all.contains(where: { $0.link == item.link }) {
                    try? FileManager.default.removeItem(at: item.folder)
                    guard writers[site]?.feed == writer.feed else { return }
                } else {
                    item.writer = site
                    save(item)
                }
            }
            writer.waiting.remove(post.url)
            writer.seen.insert(post.url)
            writers[site] = writer
        }
    }
}
