import Foundation
import PDFKit

struct Citation: Equatable {
    let title: String, link: URL?, doi: String?
    init?(_ title: String, _ text: String, _ href: String) {
        guard !title.isEmpty else { return nil }
        self.title = title
        doi = (href + " " + text).firstMatch(of: /10\.\d{4,9}\/[^\s]+/)?.0.description.trimmingCharacters(in: CharacterSet(charactersIn: ".,;"))
        if let id = text.firstMatch(of: /(?i:arxiv:\s*|abs\/)(\d{4}\.\d{4,5}|[a-z.\-]+\/\d{7})/)?.1 {
            link = URL(string: "https://arxiv.org/abs/\(id)")
        } else { link = URL(string: href).flatMap { $0.host() == nil ? nil : $0 } }
    }

    var web: URL { link ?? doi.flatMap { URL(string: "https://doi.org/\($0)") } ?? URL(string: "https://scholar.google.com")!.appending(queryItems: [.init(name: "q", value: title)]) }

    func fetch(in library: Library) async -> Item? {
        func key(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
        func matches(_ name: String?) -> Bool { name.map(key) == key(title) }
        if let old = library.all.first(where: { $0.gone != true && ($0.kind == .paper || $0.kind == .pdf) && matches($0.title) }) { return old }
        // Even a printed identifier can be wrong. Check the catalogue before bringing anything in.
        let id = link.flatMap(Fetcher.arxivID)
        let query = id.map { URLQueryItem(name: "id_list", value: $0) } ?? URLQueryItem(name: "search_query", value: "ti:\"\(title)\"")
        let url = URL(string: "https://export.arxiv.org/api/query")!.appending(queryItems: [query])
        if let file = try? await URLSession.shared.download(for: Fetcher.request(url)).0,
           let entry = Node.read(file)?.all("entry").first(where: { matches($0.first("title")?.words) }),
           let address = entry.first("id")?.words, let source = URL(string: address),
           let paper = try? await Fetcher.item(from: source) {
            library.save(paper)
            return paper
        }

        // Publishers often link to an abstract with a separate, public PDF.
        if id == nil, link != nil || doi != nil,
           let (file, response) = try? await URLSession.shared.download(for: Fetcher.request(web)) {
            if response.mimeType == "application/pdf", let paper = await read(file, web) { return paper }
            if let html = try? String(contentsOf: file, encoding: .utf8),
               let path = html.firstMatch(of: /(?i)<meta[^>]*citation_pdf_url[^>]*content=["']([^"']+)/)?.1,
               let pdf = URL(string: String(path), relativeTo: response.url)?.absoluteURL,
               let copy = try? await URLSession.shared.download(for: Fetcher.request(pdf)).0,
               let paper = await read(copy, pdf) { return paper }
        }
        struct Work: Decodable {
            struct Copy: Decodable { let pdf_url: URL? }
            let title: String?, best_oa_location: Copy?
        }
        struct Results: Decodable { let results: [Work] }
        let filter = doi.map { "doi:\($0)" } ?? "title.search:\(title)"
        let search = URL(string: "https://api.openalex.org/works")!.appending(queryItems: [.init(name: "filter", value: filter)])
        if let data = try? await URLSession.shared.data(for: Fetcher.request(search)).0,
           let works = try? JSONDecoder().decode(Results.self, from: data),
           let work = works.results.first(where: { matches($0.title) }), let pdf = work.best_oa_location?.pdf_url,
           let file = try? await URLSession.shared.download(for: Fetcher.request(pdf)).0 {
            return await read(file, pdf)
        }
        return nil

        func read(_ file: URL, _ pdf: URL) async -> Item? {
            guard var paper = try? await Library.pdf(file, link: pdf) else { return nil }
            guard matches(paper.title) || key(PDFDocument(url: file)?.page(at: 0)?.string ?? "").contains(key(title)) else {
                try? FileManager.default.removeItem(at: paper.folder)
                return nil
            }
            paper.title = title
            library.save(paper)
            return paper
        }
    }
}
