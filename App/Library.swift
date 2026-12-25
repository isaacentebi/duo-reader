import PDFKit
import SwiftUI

nonisolated struct Item: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case book, article, paper, pdf }
    struct Heading: Codable, Hashable { var title: String, section: Int, anchor: String?, depth: Int, offset = 0 }
    struct Place: Codable, Hashable { var section = 0, offset = 0 }
    /// A highlight. `talk` marks a passage you asked about.
    struct Mark: Codable, Hashable, Identifiable {
        var id = UUID().uuidString
        /// What you wrote beside it, if anything.
        var thought: String?
        var section: Int
        var start: Int
        var end: Int
        var text: String
        var talk = false
        var date = Date.now
    }

    var id = UUID().uuidString
    var kind: Kind
    var title: String
    var author = ""
    var site = ""
    var link: URL?
    var language = "en"
    var cover: String?
    var spine: [String] = []
    var contents: [Heading] = []
    var added = Date.now
    var begun: Date?
    var opened: Date?
    var finished: Date?
    var place = Place()
    var progress = 0.0
    var marks: [Mark] = []
    /// The book is off the shelf, but what you marked in it is kept.
    var gone: Bool?

    var folder: URL { Library.root.appending(path: id) }
    var files: URL { folder.appending(path: "files") }
    var coverURL: URL? { cover.map { files.appending(path: $0) } }
    var byline: String { author.isEmpty ? site : author }

    /// The headings a place sits under, outermost first.
    func headings(at place: Place) -> [Heading] {
        var path: [Heading] = []
        for h in contents where (h.section, h.offset) <= (place.section, place.offset) { path.removeAll { $0.depth >= h.depth }; path.append(h) }
        return path
    }
    func chapter(at place: Place) -> String { headings(at: place).first { $0.title != title }?.title ?? title }
    func whereabouts(_ place: Place) -> String { let p = headings(at: place).filter { $0.title != title }; return p.isEmpty ? title : p.map(\.title).joined(separator: ", ") }
}

nonisolated struct SectionText: Codable, Hashable { var title: String, text: String }

@Observable final class Library {
    nonisolated static let root = URL.applicationSupportDirectory.appending(path: "Books")
    /// Everything ever read. `items` is what's on the shelf.
    private(set) var all: [Item] = []
    var items: [Item] { all.filter { $0.gone != true } }
    var working: [String] = []      // what's being brought in right now
    var problem: String?
    var arrived: Item?              // a book just opened from another app

    init() {
        try? FileManager.default.createDirectory(at: Self.root, withIntermediateDirectories: true)
        let folders = (try? FileManager.default.contentsOfDirectory(at: Self.root, includingPropertiesForKeys: nil)) ?? []
        all = folders.compactMap { try? JSONDecoder().decode(Item.self, from: Data(contentsOf: $0.appending(path: "item.json"))) }
        sort()
        if folders.isEmpty, let gift = Bundle.main.url(forResource: "beyond-good-and-evil", withExtension: "epub") {
            Task { await add(file: gift) }
        }
    }

    private func sort() { all.sort { ($0.opened ?? $0.added) > ($1.opened ?? $1.added) } }

    func item(_ id: String) -> Item? { items.first { $0.id == id } }

    func save(_ item: Item) {
        if let i = all.firstIndex(where: { $0.id == item.id }) { all[i] = item } else { all.append(item) }
        sort()
        keep(item)
    }

    private nonisolated static let disk = DispatchQueue(label: "folio.disk", qos: .utility)
    /// Writes it down without disturbing anything on screen. This is what happens on every page turn.
    func keep(_ item: Item) {
        Self.disk.async { try? JSONEncoder().encode(item).write(to: item.folder.appending(path: "item.json"), options: .atomic) }
    }

    func remove(_ item: Item) {
        guard var kept = all.first(where: { $0.id == item.id }), !kept.marks.isEmpty else {
            all.removeAll { $0.id == item.id }
            try? FileManager.default.removeItem(at: item.folder)
            return
        }
        kept.gone = true
        save(kept)
        try? FileManager.default.removeItem(at: item.files)
    }

    // MARK: Bringing things in

    func collect() async {
        for note in Inbox.empty() {
            if note.isLink { if let url = URL(string: note.body) { await add(link: url) } }
            else if let page = try? JSONDecoder().decode(Capture.self, from: Data(note.body.utf8)) { await add(page: page) }
        }
    }

    @discardableResult func add(file: URL) async -> Item? {
        await bring(file.deletingPathExtension().lastPathComponent) {
            let open = file.startAccessingSecurityScopedResource()
            defer { if open { file.stopAccessingSecurityScopedResource() } }
            return try await file.pathExtension.lowercased() == "pdf" ? Self.pdf(file) : Self.book(file)
        }
    }

    func add(link: URL) async {
        await bring(link.host() ?? "link") { try await Fetcher.item(from: link) }
    }

    func add(page: Capture) async {
        await bring(page.title ?? "page") {
            guard let url = URL(string: page.url) else { throw URLError(.badURL) }
            // Papers have better sources than whatever page happened to be open.
            if page.html == nil || Fetcher.arxivID(url) != nil { return try await Fetcher.item(from: url) }
            return try await Fetcher.article(page)
        }
    }

    @discardableResult private func bring(_ name: String, _ make: () async throws -> Item) async -> Item? {
        working.append(name)
        defer { working.removeAll { $0 == name } }
        do {
            let item = try await make()
            if let link = item.link, let old = all.first(where: { $0.link == link }), old.marks.isEmpty { remove(old) }
            withAnimation { save(item) }
            return item
        } catch { problem = "Couldn't add \(name). \(error.localizedDescription)"; return nil }
    }

    @concurrent nonisolated static func book(_ file: URL) async throws -> Item {
        var item = Item(kind: .book, title: file.deletingPathExtension().lastPathComponent)
        do {
            try FileManager.default.createDirectory(at: item.files, withIntermediateDirectories: true)
            try Zip.extract(file, to: item.files)
            let epub = try Epub(folder: item.files)
            if !epub.title.isEmpty { item.title = epub.title }
            item.author = epub.author; item.language = epub.language; item.cover = epub.cover
            item.spine = epub.spine; item.contents = epub.contents; item.place.section = epub.start
            return item
        } catch { try? FileManager.default.removeItem(at: item.folder); throw error }
    }

    @concurrent nonisolated static func pdf(_ file: URL, title: String? = nil, author: String = "", link: URL? = nil) async throws -> Item {
        guard let doc = PDFDocument(url: file) else { throw Zip.Problem() }
        let info = doc.documentAttributes ?? [:]
        let named = (info[PDFDocumentAttribute.titleAttribute] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
        var item = Item(kind: .pdf, title: title ?? (named.count > 3 ? named : file.deletingPathExtension().lastPathComponent), link: link)
        item.author = author.isEmpty ? (info[PDFDocumentAttribute.authorAttribute] as? String ?? "") : author
        try FileManager.default.createDirectory(at: item.files, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: file, to: item.files.appending(path: "document.pdf"))
        if let page = doc.page(at: 0) {
            try? page.thumbnail(of: CGSize(width: 600, height: 900), for: .cropBox).jpegData(compressionQuality: 0.8)?
                .write(to: item.files.appending(path: "cover.jpg"))
            item.cover = "cover.jpg"
        }
        func visit(_ node: PDFOutline, _ depth: Int) {
            for i in 0..<node.numberOfChildren {
                guard let child = node.child(at: i) else { continue }
                if let page = child.destination?.page, let label = child.label { item.contents.append(.init(title: label, section: doc.index(for: page), anchor: nil, depth: depth)) }
                visit(child, depth + 1)
            }
        }
        doc.outlineRoot.map { visit($0, 0) }
        let pages = (0..<doc.pageCount).map { SectionText(title: "Page \($0 + 1)", text: doc.page(at: $0)?.string ?? "") }
        try JSONEncoder().encode(pages).write(to: item.folder.appending(path: "text.json"))
        return item
    }
}
