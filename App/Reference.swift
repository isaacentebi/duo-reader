import Foundation

enum Reference {
    private struct Results: Decodable {
        struct Page: Decodable { let title: String, excerpt: String }
        let pages: [Page]
    }

    static let lookup = Tool(name: "reference", description: "Check public background facts in the English Wikipedia index. Search by subject, not a passage from the book.", input: ["topic": "English topic or name"]) { input in
        guard let topic = input["topic"] as? String else { return "Missing topic." }
        let url = URL(string: "https://en.wikipedia.org/w/rest.php/v1/search/page")!.appending(queryItems: [
            .init(name: "q", value: topic), .init(name: "limit", value: "4")
        ])
        var request = URLRequest(url: url)
        request.setValue("Folio/0.1 (https://github.com/isaacentebi/duo-reader)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            let results = try JSONDecoder().decode(Results.self, from: data)
            let facts = results.pages.map { page in
                page.title + " — " + page.excerpt.replacing(/<[^>]*>/, with: "").replacing("&amp;", with: "&")
            }
            return facts.isEmpty ? "No matching entries." : facts.joined(separator: "\n")
        } catch { return "Reference unavailable." }
    }
}
