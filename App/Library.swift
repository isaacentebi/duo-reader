import PDFKit
import SwiftUI
import Synchronization
import UniformTypeIdentifiers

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
        /// You asked about a passage you had already highlighted.
        var asked: Bool?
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
    /// How many characters each part holds (a page, in a PDF), so a book can say how long it is before it's been opened.
    var lengths: [Int]?

    var folder: URL { Library.root.appending(path: id) }
    var files: URL { folder.appending(path: "files") }
    var coverURL: URL? { cover.map { files.appending(path: $0) } }
    var byline: String { author.isEmpty ? site : author }

    /// Academic work, however it arrived. A PDF counts when it came from arXiv or is too short to be a book.
    var isPaper: Bool { kind == .paper || (kind == .pdf && (link?.host()?.hasSuffix("arxiv.org") == true || (lengths?.count ?? 0) <= 60)) }
    /// Who wrote it, short enough for a cover.
    var writers: String { Jacket.names(author) }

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

/// Something on its way in. It holds its place on the shelf until it's ready to read.
struct Arrival: Identifiable, Equatable { let id = UUID().uuidString; let name: String, link: URL?, note: String?; var trouble: String? }

@Observable final class Library {
    nonisolated static let root = URL.applicationSupportDirectory.appending(path: "Books")
    /// Everything ever read, as it is right now.
    private(set) var all: [Item] = []

    /// What the library shows. It holds perfectly still while a book is open, whatever happens to `all`.
    struct Shelf: Equatable { var items: [Item] = [], arriving: [Arrival] = [] }
    private(set) var shelf = Shelf()
    var items: [Item] { shelf.items }
    @ObservationIgnored private var coming: [Arrival] = []
    @ObservationIgnored var reading = false { didSet { if !reading { arrange() } } }
    /// A finished thing keeps the place it was given while it was on its way, so the one turns into the other.
    @ObservationIgnored private var places: [String: String] = [:]
    func place(_ item: Item) -> String { places[item.id] ?? item.id }

    var arrived: Item?              // a book just opened from another app

    init() {
        try? FileManager.default.createDirectory(at: Self.root, withIntermediateDirectories: true)
        let folders = (try? FileManager.default.contentsOfDirectory(at: Self.root, includingPropertiesForKeys: nil)) ?? []
        let books = Mutex(Array<Item?>(repeating: nil, count: folders.count))
        DispatchQueue.concurrentPerform(iterations: folders.count) { i in
            let item = try? JSONDecoder().decode(Item.self, from: Data(contentsOf: folders[i].appending(path: "item.json")))
            books.withLock { $0[i] = item }
        }
        all = books.withLock { $0.compactMap { $0 } }
        arrange()
        Plates.shared.warm(items)
        measure()
        if folders.isEmpty, !UserDefaults.standard.bool(forKey: "gift"), let gift = Bundle.main.url(forResource: "beyond-good-and-evil", withExtension: "epub") {
            UserDefaults.standard.set(true, forKey: "gift")
            Task { await add(file: gift) }
        }
    }

    /// Last opened first; something new goes in front until you open something else.
    private func arrange() {
        guard !reading else { return }
        func last(_ i: Item) -> Date { max(i.opened ?? i.added, i.added) }
        let now = Shelf(items: all.filter { $0.gone != true }.sorted { last($0) > last($1) }, arriving: coming)
        if now != shelf { shelf = now }
    }

    func item(_ id: String) -> Item? { all.first { $0.id == id && $0.gone != true } }

    /// The same books, up to the last page turned. `all` hears about that only when a book is closed.
    @ObservationIgnored private var latest: [String: Item] = [:]

    /// Opening a book and moving a bookmark leave the gallery alone.
    @ObservationIgnored var marksChanged: (() -> Void)?

    func save(_ item: Item) {
        let i = all.firstIndex { $0.id == item.id }, old = i.map { all[$0] }
        if let i { all[i] = item } else { all.append(item) }
        if (old?.marks ?? []) != item.marks || (!item.marks.isEmpty && (old?.gone != item.gone || old?.contents != item.contents)) { marksChanged?() }
        arrange()
        keep(item)
    }

    /// Books that came in before we knew how long they were.
    private func measure() {
        for item in all where item.lengths == nil && item.gone != true {
            Task {
                let found = await Self.lengths(item)
                guard var now = self.item(item.id), !found.isEmpty else { return }
                now.lengths = found; save(now)
            }
        }
    }

    private nonisolated static let disk = DispatchQueue(label: "folio.disk", qos: .utility)
    /// Writes it down without disturbing anything on screen. This is what happens on every page turn.
    func keep(_ item: Item) {
        latest[item.id] = item
        Self.disk.async { try? JSONEncoder().encode(item).write(to: item.folder.appending(path: "item.json"), options: .atomic) }
    }

    func index(_ text: [SectionText], for item: Item) {
        Self.disk.async { try? JSONEncoder().encode(text).write(to: item.folder.appending(path: "text.json"), options: .atomic) }
    }

    /// Takes a book off the shelf. If you marked anything in it, the marks are kept.
    func remove(_ item: Item) {
        guard var kept = all.first(where: { $0.id == item.id }) else { return }
        if kept.marks.isEmpty {
            all.removeAll { $0.id == item.id }
            arrange()
            Self.disk.async { try? FileManager.default.removeItem(at: item.folder) }
        } else {
            kept.gone = true
            save(kept)
            Self.disk.async { try? FileManager.default.removeItem(at: item.files) }
        }
    }

    // MARK: Bringing things in

    func collect() async {
        for note in Inbox.all() where taking.insert(note.id).inserted {
            Task {
                if note.isLink, let url = URL(string: note.body) { await add(link: url, note: note.id) }
                else if let page = try? JSONDecoder().decode(Capture.self, from: Data(note.body.utf8)) { await add(page: page, note: note.id) }
                else { Inbox.done(note.id) }
                taking.remove(note.id)          // if it didn't work, it's tried again when you come back
            }
        }
    }
    @ObservationIgnored private var taking: Set<String> = []

    @discardableResult func add(file: URL) async -> Item? {
        await bring(Self.spoken(file.deletingPathExtension().lastPathComponent), nil) {
            let open = file.startAccessingSecurityScopedResource()
            defer { if open { file.stopAccessingSecurityScopedResource() } }
            return try await file.pathExtension.lowercased() == "pdf" ? Self.pdf(file) : Self.book(file)
        }
    }

    /// `note` is the one it came in on from the share button. It's kept until the thing itself is here.
    func add(link: URL, note: String? = nil) async {
        await bring(link.site, link, note) { try await Fetcher.item(from: link) }
    }

    func add(page: Capture, note: String? = nil) async {
        let link = URL(string: page.url)
        await bring(page.title ?? link?.site ?? "", link, note) {
            guard let link else { throw URLError(.badURL) }
            // Papers have better sources than whatever page happened to be open.
            if page.html == nil || Fetcher.arxivID(link) != nil { return try await Fetcher.item(from: link) }
            return try await Fetcher.article(page)
        }
    }

    @discardableResult private func bring(_ name: String, _ link: URL?, _ note: String? = nil, _ make: () async throws -> Item) async -> Item? {
        if let link, coming.contains(where: { $0.link == link && $0.trouble == nil }) { note.map(Inbox.done); return nil }
        let arrival = Arrival(name: name, link: link, note: note)
        coming.removeAll { $0.link != nil && $0.link == link }
        coming.insert(arrival, at: 0)
        withAnimation(Motion.settle) { arrange() }
        do {
            var item = try await make()
            if let link = item.link, let shelved = all.first(where: { $0.link == link && $0.kind == item.kind && $0.gone != true }) {
                let old = latest[shelved.id] ?? shelved
                // It's already here. If you've ever opened it, that's the one to keep; otherwise the fresh copy takes over.
                if old.opened == nil, old.marks.isEmpty { all.removeAll { $0.id == old.id }; Self.disk.async { try? FileManager.default.removeItem(at: old.folder) } }
                else { try? FileManager.default.removeItem(at: item.folder); item = old; item.added = .now }
            }
            _ = await Plates.shared.make(item)
            places[item.id] = arrival.id
            coming.removeAll { $0.id == arrival.id }
            withAnimation(Motion.settle) { save(item) }
            note.map(Inbox.done)
            if !reading { Feel.keep() }
            return item
        } catch {
            if let i = coming.firstIndex(where: { $0.id == arrival.id }) { coming[i].trouble = Fetcher.words(for: error, link) }
            withAnimation(Motion.settle) { arrange() }
            return nil
        }
    }

    /// Takes whatever was dropped on the page.
    func take(_ things: [NSItemProvider]) -> Bool {
        var took = false
        for thing in things {
            if let kind = [UTType.epub, .pdf].first(where: { thing.hasItemConformingToTypeIdentifier($0.identifier) }) {
                took = true
                _ = thing.loadFileRepresentation(for: kind) { file, _, _ in
                    guard let file else { return }
                    // The dropped file is only lent to us until this returns.
                    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString), copy = folder.appending(path: thing.suggestedName ?? file.lastPathComponent).deletingPathExtension().appendingPathExtension(for: kind)
                    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    guard (try? FileManager.default.copyItem(at: file, to: copy)) != nil else { return }
                    Task { @MainActor in await self.add(file: copy); try? FileManager.default.removeItem(at: folder) }
                }
            } else if thing.canLoadObject(ofClass: URL.self) || thing.canLoadObject(ofClass: String.self) {
                took = true
                _ = thing.loadObject(ofClass: String.self) { words, _ in
                    guard let words, let url = URL(typed: words) else { return }
                    Task { @MainActor in await self.add(link: url) }
                }
            }
        }
        return took
    }

    /// Clears away something that didn't arrive.
    func forget(_ arrival: Arrival) { arrival.note.map(Inbox.done); coming.removeAll { $0.id == arrival.id }; withAnimation(Motion.settle) { arrange() } }

    @concurrent nonisolated static func book(_ file: URL) async throws -> Item {
        var item = Item(kind: .book, title: file.deletingPathExtension().lastPathComponent)
        do {
            try FileManager.default.createDirectory(at: item.files, withIntermediateDirectories: true)
            try Zip.extract(file, to: item.files)
            let epub = try Epub(folder: item.files)
            if !epub.title.isEmpty { item.title = epub.title.curled.calm }
            item.author = epub.author; item.language = epub.language; item.cover = epub.cover
            item.spine = epub.spine; item.contents = epub.contents
            // Not every file says where the book begins. Failing that, it's the first thing on the contents page.
            item.place.section = epub.start > 0 ? epub.start : item.chapters.first?.section ?? 0
            item.lengths = await lengths(item)
            return item
        } catch { try? FileManager.default.removeItem(at: item.folder); throw error }
    }

    @concurrent nonisolated static func pdf(_ file: URL, title: String? = nil, author: String = "", link: URL? = nil) async throws -> Item {
        guard let doc = PDFDocument(url: file), doc.pageCount > 0 else { throw Zip.Problem() }
        let info = doc.documentAttributes ?? [:]
        func said(_ key: PDFDocumentAttribute) -> String { (info[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        // A paper from arXiv says so down the side of its first page, which is enough to know exactly what it is.
        var title = title, author = author, link = link
        if link == nil, let id = doc.page(at: 0)?.string?.firstMatch(of: /arXiv:\s?(\d{4}\.\d{4,5}|[a-z\-.]+\/\d{7})/).map({ String($0.1) }) {
            link = URL(string: "https://arxiv.org/abs/\(id)")
            if let known = await Fetcher.card(id) { title = known.title; author = known.author }
        }
        // The name in the file is often a leftover ("Microsoft Word - draft3.doc"); the big letters on page one aren't.
        let named = said(.titleAttribute), junk = named.count < 4 || named.contains(/(?i)^(microsoft |untitled|slide|layout|pii:|doi:)|\.(docx?|pdf|tex|dvi|indd|rtf|qxd)\b|^[\w.\-\/]*\d[\w.\-\/]*$/)
        var item = Item(kind: .pdf, title: (title ?? (junk ? doc.page(at: 0).flatMap(headline) ?? spoken(file.deletingPathExtension().lastPathComponent) : named)).curled.calm, link: link)
        // One word in the author's place is nearly always whoever's computer it was.
        item.author = author.isEmpty ? (said(.authorAttribute).contains(" ") ? said(.authorAttribute) : "") : author
        try FileManager.default.createDirectory(at: item.files, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: file, to: item.files.appending(path: "document.pdf"))
        let pages = (0..<doc.pageCount).map { SectionText(title: "Page \($0 + 1)", text: doc.page(at: $0)?.string ?? "") }
        try JSONEncoder().encode(pages).write(to: item.folder.appending(path: "text.json"))
        item.lengths = pages.map(\.text.count)
        // A book's first page is usually its cover. A paper's is just page one, and gets a cover of its own.
        if !item.isPaper, let first = doc.page(at: 0), pages[0].text.count < 300 {
            try? first.thumbnail(of: CGSize(width: 900, height: 1350), for: .cropBox).jpegData(compressionQuality: 0.85)?.write(to: item.files.appending(path: "cover.jpg"))
            item.cover = "cover.jpg"
        }
        func visit(_ node: PDFOutline, _ depth: Int) {
            for i in 0..<node.numberOfChildren {
                guard let child = node.child(at: i) else { continue }
                if let page = child.destination?.page, doc.index(for: page) < doc.pageCount, let label = child.label { item.contents.append(.init(title: label, section: doc.index(for: page), anchor: nil, depth: depth)) }
                visit(child, depth + 1)
            }
        }
        doc.outlineRoot.map { visit($0, 0) }
        return item
    }

    /// The largest words near the top of a page.
    private nonisolated static func headline(_ page: PDFPage) -> String? {
        guard let text = page.attributedString?.attributedSubstring(from: NSRange(location: 0, length: min(1500, page.attributedString?.length ?? 0))), text.length > 0 else { return nil }
        var runs: [(size: Double, words: String)] = []
        text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { font, range, _ in
            let size = ((font as? UIFont)?.pointSize ?? 0).rounded(), words = (text.string as NSString).substring(with: range)
            if let last = runs.last, last.size == size || words.allSatisfy(\.isWhitespace) { runs[runs.count - 1].words += words } else { runs.append((size, words)) }
        }
        let tidy = runs.map { (size: $0.size, words: $0.words.split(whereSeparator: \.isWhitespace).joined(separator: " ")) }.filter { (8...220).contains($0.words.count) && $0.words.contains(" ") && !$0.words.hasPrefix("arXiv:") }
        guard let top = tidy.map(\.size).max(), let body = tidy.map(\.size).min(), top > body * 1.12 else { return nil }
        return tidy.first { $0.size == top }?.words
    }

    /// "attention_is_all-you-need" as you'd say it.
    nonisolated static func spoken(_ name: String) -> String {
        guard !name.contains(" ") else { return name }
        let words = name.replacing(/[_\-]+/, with: " ").trimmingCharacters(in: .whitespaces)
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    /// Counts the letters in each part of a book without laying any of it out.
    @concurrent nonisolated static func lengths(_ item: Item) async -> [Int] {
        if item.kind == .pdf { return (try? JSONDecoder().decode([SectionText].self, from: Data(contentsOf: item.folder.appending(path: "text.json"))))?.map(\.text.count) ?? [] }
        return item.spine.map { file in
            guard let data = try? Data(contentsOf: item.files.appending(path: file)) else { return 0 }
            return data.withUnsafeBytes { bytes in
                let body = data.firstRange(of: Data("<body".utf8))?.lowerBound ?? 0
                var n = 0, tag = false, space = true
                for b in bytes[body...] {
                    if b == 0x3C { tag = true } else if b == 0x3E { tag = false }
                    else if !tag, b & 0xC0 != 0x80 { let blank = b <= 0x20; if !blank || !space { n += 1 }; space = blank }
                }
                return n
            }
        }
    }
}

nonisolated extension Item {
    /// A contents page as a printer would set it: chapters, and what's directly inside them. No title page, imprint or
    /// colophon, no numbered paragraphs.
    var chapters: [Heading] {
        // Some books list themselves and hang their chapters underneath. The chapters move up.
        var own: Int?
        let told = contents.compactMap { h -> Heading? in
            var h = h
            if let at = own, h.depth <= at { own = nil }
            if h.title == title { own = h.depth; return nil }
            if own != nil { h.depth -= 1 }
            return h
        }.filter { h in
            !h.title.contains(/(?i)^(\d+[a-z]?|cover|title ?page|half ?title( page)?|imprint|copyright( page)?|colophon|uncopyright|(table of )?contents)$/)
        }
        let top = told.map(\.depth).min() ?? 0
        return told.filter { $0.depth <= top + 1 }.map { var h = $0; h.depth -= top; return h }
    }
    /// The page a chapter starts on. Nobody knows until the pages have been counted, which happens the first time a book is open.
    func page(of h: Heading, _ counted: Reader.Numbers?) -> Int? {
        if kind == .pdf { return h.section + 1 }
        guard let counted, let i = contents.filter({ $0.section == h.section }).firstIndex(where: { $0.title == h.title && $0.offset == h.offset }),
              counted.places.indices.contains(h.section), counted.places[h.section].indices.contains(i) else { return nil }
        return counted.cols.prefix(h.section).reduce(0, +) + counted.places[h.section][i] + 1
    }
    var counted: Reader.Numbers? { (try? JSONDecoder().decode([Reader.Numbers].self, from: Data(contentsOf: folder.appending(path: "pages.json"))))?.first }
    /// "Page 5 of 12", or "34%, about 6 hours left".
    var standing: String {
        guard let lengths, !lengths.isEmpty else { return progress > 0 ? "\(Int(progress * 100))%" : "" }
        if kind == .pdf { return opened == nil ? "\(lengths.count) pages" : "Page \(place.section + 1) of \(lengths.count)" }
        let pace = UserDefaults.standard.object(forKey: "reading pace") as? Double ?? 1100
        let minutes = Double(lengths.reduce(0, +)) * (1 - progress) / pace, hours = Int((minutes / 60).rounded())
        let left = minutes >= 90 ? "about \(hours) hours" : minutes >= 50 ? "about an hour" : "\(max(1, Int(minutes.rounded()))) min"
        return progress < 0.005 ? left.prefix(1).uppercased() + left.dropFirst() : "\(Int(progress * 100))%, \(left) left"
    }
}

nonisolated extension String {
    /// Apostrophes and quotation marks as a printer has them.
    var curled: String {
        replacing(/(^|[\s(\[—–-])"/) { "\($0.1)“" }.replacing("\"", with: "”").replacing(/(^|[\s(\[—–“-])'/) { "\($0.1)‘" }.replacing("'", with: "’")
    }
}

nonisolated extension String {
    /// A title that shouts, said normally.
    var calm: String {
        guard contains(" "), contains(where: \.isLetter), !contains(where: \.isLowercase) else { return self }
        let small: Set = ["a", "an", "the", "of", "to", "in", "on", "and", "or", "for", "by", "at", "with", "as", "from"]
        return lowercased().split(separator: " ").enumerated().map { $0 > 0 && small.contains(String($1)) ? String($1) : $1.prefix(1).uppercased() + $1.dropFirst() }.joined(separator: " ")
    }
}

nonisolated extension URL {
    var site: String { (host() ?? absoluteString).replacing(/^(www|m)\./, with: "") }
    /// A link as people type and paste them: with or without the beginning, or in the middle of a sentence.
    init?(typed words: String) {
        let all = NSRange(words.startIndex..., in: words)
        guard let found = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue).firstMatch(in: words, range: all)?.url, ["http", "https"].contains(found.scheme) else { return nil }
        // Anything without a beginning is tried the safe way first.
        self = found.scheme == "http" && !words.contains("http://") ? URL(string: found.absoluteString.replacing("http://", with: "https://", maxReplacements: 1)) ?? found : found
    }
}
