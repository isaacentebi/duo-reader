import Foundation

/// Resolve the book's own article titles, never a search for the word under a finger.
nonisolated struct Illustration: Codable, Equatable {
    let site, title, filename: String
    let image: URL
    var credit: String { site == "wikipedia" ? "Wikipedia" : site.capitalized + " Wiki" }

    private struct Result: Decodable {
        struct Query: Decodable {
            struct Change: Decodable { let from, to: String }
            struct Page: Decodable {
                struct Thumbnail: Decodable { let source: URL }
                let title: String
                let pageimage: String?
                let thumbnail: Thumbnail?
            }
            let normalized, redirects: [Change]?
            let pages: [Page]
        }
        let query: Query
    }

    private static let web: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpAdditionalHeaders = ["User-Agent": "BookIllustrations/1.0"]
        config.httpShouldSetCookies = false
        return URLSession(configuration: config)
    }()

    static func find(_ articles: [Int: String]) async throws -> [Int: Illustration] {
        var sites: [String: [String: [Int]]] = [:], found: [Int: Illustration] = [:]
        for (i, article) in articles {
            let pair = article.components(separatedBy: " / ")
            guard pair.count == 2, !pair[0].isEmpty, !pair[1].isEmpty,
                  pair[0].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }),
                  !pair[1].contains("|"), !pair[1].contains("#") else { continue }
            sites[pair[0], default: [:]][pair[1], default: []].append(i)
        }
        for (site, entries) in sites {
            let base = site == "wikipedia" ? "https://en.wikipedia.org/w/api.php" : "https://\(site).fandom.com/api.php"
            let titles = entries.keys.sorted()
            for start in stride(from: 0, to: titles.count, by: 50) {
                let batch = titles[start...].prefix(50)
                let url = URL(string: base + "?action=query&format=json&formatversion=2&redirects=1&prop=pageimages&piprop=thumbnail%7Cname&pithumbsize=600")!.appending(queryItems: [.init(name: "titles", value: batch.joined(separator: "|"))])
                let (data, response) = try await web.data(from: url)
                if (response as? HTTPURLResponse)?.statusCode == 404 { continue }
                let query = try JSONDecoder().decode(Result.self, from: data).query
                let changes = (query.normalized ?? []) + (query.redirects ?? [])
                for title in batch {
                    let resolved = changes.reduce(title) { $0 == $1.from ? $1.to : $0 }
                    guard let page = query.pages.first(where: { $0.title == resolved }), let image = page.thumbnail?.source,
                          image.scheme == "https", let file = page.pageimage else { continue }
                    for i in entries[title] ?? [] {
                        found[i] = .init(site: site, title: resolved, filename: file, image: image)
                    }
                }
            }
        }
        return found
    }

    func fetch(to file: URL) async throws -> Data {
        if let kept = try? Data(contentsOf: file) { return kept }
        let (data, response) = try await Self.web.data(from: image)
        guard response.mimeType?.hasPrefix("image/") == true, (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        try Task.checkCancellation()
        try data.write(to: file, options: .atomic)
        return data
    }
}
