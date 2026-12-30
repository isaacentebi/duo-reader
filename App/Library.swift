import PDFKit
import SwiftUI
import Synchronization
import UniformTypeIdentifiers

nonisolated struct Item: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case book, article, paper, pdf }
    struct Heading: Codable, Hashable { var title: String, section: Int, anchor: String?, depth: Int, offset = 0 }
    struct Place: Codable, Hashable { var section = 0, offset = 0 }
    /// The markers you can highlight with.
    enum Hue: String, Codable, CaseIterable { case yellow, green, blue, pink, purple }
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
        var hue: Hue?
        /// Its marker's colour, if it was highlighted and not only asked about. The first ones were made before there was a choice.
        var shade: Hue? { hue ?? (talk ? nil : .pink) }
        var passage: Passage { .init(section: section, start: start, end: end, text: text) }
    }

    var id = UUID().uuidString
    var kind: Kind
    var title: String
    var author = ""
    var site = ""
    var link: URL?
    var language = "en"
    var spine: [String] = []
    var contents: [Heading] = []
    var added = Date.now
    var begun: Date?
    var opened: Date?
    var turned: Date?               // when you last turned a page
    var finished: Date?
    struct ReturnPoint: Codable, Hashable { var place: Place, name: String }
    var returnPoint: ReturnPoint?
    var place = Place()
    var leaf: Int?                  // the page that's on, if the pages were the authors' own
    var progress = 0.0
    var marks: [Mark] = []
    var writer: String?
    /// The book is off the shelf, but what you marked in it is kept.
    var gone: Bool?
    /// How many characters each part holds (a page, in a PDF), so a book can say how long it is before it's been opened.
    var lengths: [Int]?
    /// Its pages are drawn. They're shown in their own black and white or colour, and the brain is given them to look at.
    var comic: Bool?

    var folder: URL { Library.root.appending(path: id) }
    var files: URL { folder.appending(path: "files") }
    var byline: String { author.isEmpty ? site : author }

    /// The headings a place sits under, outermost first.
    func headings(at place: Place) -> [Heading] {
        var path: [Heading] = []
        for h in contents where (h.section, h.offset) <= (place.section, place.offset) { path.removeAll { $0.depth >= h.depth }; path.append(h) }
        return path
    }
    enum Shelf { case books, papers, articles }
    /// Where it stands in the library. A PDF is a paper, unless it's as long as a book.
    var shelf: Shelf { switch kind { case .book: .books; case .article: .articles; case .paper: .papers; case .pdf: comic == true || (lengths?.count ?? 0) > 80 ? .books : .papers } }

    func chapter(at place: Place) -> String { headings(at: place).first { $0.title != title }?.title ?? title }
    func whereabouts(_ place: Place) -> String { let p = headings(at: place).filter { $0.title != title }; return p.isEmpty ? title : p.map(\.title).joined(separator: ", ") }
}

nonisolated struct SectionText: Codable, Hashable { var title: String, text: String }

/// Something on its way in. It holds its place in the library until it's ready to read.
struct Arrival: Identifiable, Equatable { let id = UUID().uuidString; let name: String, link: URL?, note: String?; var trouble, doing: String? }

@Observable final class Library {
    nonisolated static let root = URL.applicationSupportDirectory.appending(path: "Books")
    /// Everything ever read, as it is right now.
    private(set) var all: [Item] = []

    /// What the library shows. It holds perfectly still while a book is open, whatever happens to `all`.
    struct Shelf: Equatable { var items: [Item] = [], arriving: [Arrival] = [] }
    private(set) var shelf = Shelf()
    var items: [Item] { shelf.items }
    /// What you're in the middle of: the last thing you had open and didn't finish. Failing that, whatever has waited longest.
    var now: Item? {
        let open = items.filter { $0.opened != nil }.sorted { $0.opened! > $1.opened! }
        return open.first { $0.progress < 1 } ?? items.filter { $0.opened == nil && $0.writer == nil }.min { $0.added < $1.added } ?? open.first
    }
    @ObservationIgnored private var coming: [Arrival] = []
    @ObservationIgnored var reading = false { didSet { if !reading { arrange() } } }
    /// A finished thing keeps the place it was given while it was on its way, so the one turns into the other.
    @ObservationIgnored private var places: [String: String] = [:]
    func place(_ item: Item) -> String { places[item.id] ?? item.id }

    var arrived: Item?              // something you want open now, as soon as it is here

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
        measure()
        if folders.isEmpty, !UserDefaults.standard.bool(forKey: "gift"), let gift = Bundle.main.url(forResource: "beyond-good-and-evil", withExtension: "epub") {
            UserDefaults.standard.set(true, forKey: "gift")
            Task { await add(file: gift) }
        }
        // Reza Negarestani and Keith Tilford's comic, from its publisher. It's tried again next time if it didn't come through.
        let comic = URL(string: "https://viewer.antikythera.org/api/pdf/j57afwf4dt8ch4zb1222qp6dyd8m50ax.pdf")!
        if !UserDefaults.standard.bool(forKey: "comic") {
            Task { if all.contains(where: { $0.link == comic }) { UserDefaults.standard.set(true, forKey: "comic") } else if await add(link: comic) != nil { UserDefaults.standard.set(true, forKey: "comic") } }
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

    var writers = (try? JSONDecoder().decode([String: Writer].self, from: UserDefaults.standard.data(forKey: "writers") ?? Data())) ?? [:] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(writers), forKey: "writers") }
    }
    @ObservationIgnored var checking: Set<String> = []
    @ObservationIgnored private var looked = Date.distantPast

    /// It has a line in the library while its latest post is on the way.
    @discardableResult func followSite(_ home: URL, or give: Bool = true) async -> Bool {
        let row = Arrival(name: home.site, link: home, note: nil)
        coming.removeAll { $0.link == home }; coming.insert(row, at: 0)
        withAnimation(Motion.settle) { arrange() }
        let found = await follow(home)
        coming.removeAll { $0.id == row.id }
        if !found, give { coming.insert(Arrival(name: home.site, link: home, note: nil, trouble: "Couldn’t find a feed for this site."), at: 0) }
        withAnimation(Motion.settle) { arrange() }
        return found
    }
    /// New posts from everyone you follow, one after another, once you've settled in.
    private func catchUp() async {
        guard !writers.isEmpty, Date.now.timeIntervalSince(looked) > 1200 else { return }
        looked = .now
        try? await Task.sleep(for: .seconds(2))
        for site in writers.keys.sorted() { await refresh(site) }
    }

    func collect() async {
        Task { await catchUp() }
        // Papers have the pages their authors set. The ones that came before that get theirs now, one after another.
        Task { for item in all { await Original.complete(item) } }
        // A paper that came without so much as a title didn't come through. It's fetched again.
        for item in all where item.kind == .paper && item.title.isEmpty && item.gone != true { remove(item); Task { await add(link: item.link!) } }
        let notes = Inbox.all()
        for note in notes where taking.insert(note.id).inserted {
            Task {
                var item: Item?
                if note.isLink, let url = URL(string: note.body) { item = await add(link: url, note: note.id) }
                else if let page = try? JSONDecoder().decode(Capture.self, from: Data(note.body.utf8)) { item = await add(page: page, note: note.id) }
                else { Inbox.done(note.id) }
                // You came straight here from sharing it, so it's what you want to read, whatever was open before.
                if note.id == notes.last?.id, Date.now.timeIntervalSince(note.left) < 90, let item { arrived = item }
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

    /// Opens what you've just brought in, unless you've started reading something else meanwhile.
    func show(_ item: Item?) { if !reading, let item { arrived = item } }

    /// `note` is the one it came in on from the share button. It's kept until the thing itself is here.
    @discardableResult func add(link: URL, note: String? = nil) async -> Item? {
        // A front page is somewhere to follow. If there's nothing to follow there, it may still be something to read.
        if note == nil, link.path().isEmpty || link.path() == "/", link.query() == nil, await followSite(link, or: false) { return nil }
        // Something you've already been reading is opened, not fetched again.
        let link = Fetcher.arxivID(link).flatMap { URL(string: "https://arxiv.org/abs/\($0)") } ?? link
        if let here = all.first(where: { $0.link == link && $0.gone != true && ($0.opened != nil || !$0.marks.isEmpty) }) { note.map(Inbox.done); return latest[here.id] ?? here }
        return await bring(link.site, link, note) { try await Fetcher.item(from: link) }
    }

    @discardableResult func add(page: Capture, note: String? = nil) async -> Item? {
        let link = URL(string: page.url)
        return await bring(page.title ?? link?.site ?? "", link, note) {
            guard let link else { throw URLError(.badURL) }
            // Papers have better sources than whatever page happened to be open, and a page about a book isn't the book.
            if page.html == nil || Fetcher.arxivID(link) != nil || Finds.file(link) != nil { return try await Fetcher.item(from: link) }
            return try await Fetcher.article(page)
        }
    }

    /// How it's getting on, for the line that holds its place. Something big takes a while.
    @TaskLocal nonisolated static var teller: (@Sendable (String) -> Void)?
    nonisolated static func say(_ words: String) { teller?(words) }

    @discardableResult private func bring(_ name: String, _ link: URL?, _ note: String? = nil, _ make: () async throws -> Item) async -> Item? {
        if let link, coming.contains(where: { $0.link == link && $0.trouble == nil }) { note.map(Inbox.done); return nil }
        let arrival = Arrival(name: name, link: link, note: note)
        coming.removeAll { $0.link != nil && $0.link == link }
        coming.insert(arrival, at: 0)
        withAnimation(Motion.settle) { arrange() }
        do {
            var item = try await Self.$teller.withValue({ words in
                Task { @MainActor in if let i = self.coming.firstIndex(where: { $0.id == arrival.id }), self.coming[i].doing != words { self.coming[i].doing = words; self.arrange() } }
            }) { try await make() }
            if let link = item.link, let shelved = all.first(where: { $0.link == link && $0.kind == item.kind && $0.gone != true }) {
                let old = latest[shelved.id] ?? shelved
                // It's already here. If you've ever opened it, that's the one to keep; otherwise the fresh copy takes over.
                if old.opened == nil, old.marks.isEmpty { all.removeAll { $0.id == old.id }; Self.disk.async { try? FileManager.default.removeItem(at: old.folder) } }
                else { try? FileManager.default.removeItem(at: item.folder); item = old; item.added = .now }
            }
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
                    Task { @MainActor in self.show(await self.add(link: url)) }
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
            var epub = try Epub(folder: item.files)
            epub.unwrap(item.files)
            if !epub.title.isEmpty { item.title = epub.title.curled.calm }
            item.author = epub.author; item.language = epub.language
            item.spine = epub.spine; item.contents = epub.contents
            // Not every file says where the book begins. Failing that, it's the first thing on the contents page.
            item.place.section = epub.start > 0 ? epub.start : item.chapters.first?.section ?? 0
            item.lengths = await lengths(item)
            return item
        } catch { try? FileManager.default.removeItem(at: item.folder); throw error }
    }

    @concurrent nonisolated static func pdf(_ file: URL, title: String? = nil, author: String = "", link: URL? = nil) async throws -> Item {
        let lettered = try Lettering.add(to: file)
        defer { lettered.map { try? FileManager.default.removeItem(at: $0) } }
        guard let first = PDFDocument(url: file), first.pageCount > 0, let doc = lettered.map(PDFDocument.init(url:)) ?? first else { throw Zip.Problem() }
        let info = first.documentAttributes ?? [:]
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
        if let lettered { try FileManager.default.moveItem(at: lettered, to: item.files.appending(path: "document.pdf")) } else { try FileManager.default.copyItem(at: file, to: item.files.appending(path: "document.pdf")) }
        item.comic = Lettering.drawn(first) ? true : nil
        let pages = (0..<doc.pageCount).map { SectionText(title: "Page \($0 + 1)", text: doc.page(at: $0)?.string ?? "") }
        try JSONEncoder().encode(pages).write(to: item.folder.appending(path: "text.json"))
        item.lengths = pages.map(\.text.count)
        func visit(_ node: PDFOutline, _ depth: Int) {
            for i in 0..<node.numberOfChildren {
                guard let child = node.child(at: i) else { continue }
                if let page = child.destination?.page, first.index(for: page) < first.pageCount, let label = child.label { item.contents.append(.init(title: label, section: first.index(for: page), anchor: nil, depth: depth)) }
                visit(child, depth + 1)
            }
        }
        first.outlineRoot.map { visit($0, 0) }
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
