import Foundation

/// Just enough zip to open a book.
nonisolated struct Zip {
    struct Problem: LocalizedError { var errorDescription: String? { "This file is damaged and can't be opened." } }

    static func extract(_ file: URL, to folder: URL) throws {
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        func u16(_ i: Int) -> Int { Int(data[i]) | Int(data[i + 1]) << 8 }
        func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
        guard data.count > 22, var end = Optional(data.count - 22) else { throw Problem() }
        while end >= 0, u32(end) != 0x0605_4b50 { end -= 1 }
        guard end >= 0 else { throw Problem() }

        let root = folder.standardizedFileURL.path + "/"
        var at = u32(end + 16)
        for _ in 0..<u16(end + 10) {
            guard at + 46 <= data.count, u32(at) == 0x0201_4b50 else { throw Problem() }
            let method = u16(at + 10), packed = u32(at + 20), size = u32(at + 24)
            let nameLength = u16(at + 28), local = u32(at + 42)
            guard at + 46 + nameLength <= data.count else { throw Problem() }
            let name = String(decoding: data[(at + 46)..<(at + 46 + nameLength)], as: UTF8.self)
            at += 46 + nameLength + u16(at + 30) + u16(at + 32)
            let target = folder.appending(path: name).standardizedFileURL
            guard !name.hasSuffix("/"), target.path.hasPrefix(root) else { continue }

            guard local + 30 <= data.count else { throw Problem() }
            let start = local + 30 + u16(local + 26) + u16(local + 28)
            guard start + packed <= data.count else { throw Problem() }
            let body = data.subdata(in: start..<(start + packed))
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            let unpacked: Data
            switch method {
            case 0: unpacked = body
            case 8: unpacked = try (body as NSData).decompressed(using: .zlib) as Data
            default: throw Problem()
            }
            guard unpacked.count == size else { throw Problem() }
            try unpacked.write(to: target)
        }
    }
}

/// A small XML tree.
nonisolated final class Node: NSObject, XMLParserDelegate {
    var name = "", attributes: [String: String] = [:], children: [Node] = [], text = ""
    private var stack: [Node] = []

    static func read(_ url: URL) -> Node? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let root = Node(), parser = XMLParser(data: data)
        root.stack = [root]
        parser.delegate = root
        parser.parse()
        return root.children.isEmpty ? nil : root
    }

    func parser(_: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        let node = Node()
        node.name = name.split(separator: ":").last.map(String.init) ?? name
        node.attributes = attributes
        stack.last?.children.append(node)
        stack.append(node)
    }
    func parser(_: XMLParser, didEndElement _: String, namespaceURI: String?, qualifiedName: String?) { if stack.count > 1 { stack.removeLast() } }
    func parser(_: XMLParser, foundCharacters s: String) { stack.last?.text += s }

    func all(_ name: String) -> [Node] { children.flatMap { ($0.name == name ? [$0] : []) + $0.all(name) } }
    func first(_ name: String) -> Node? { all(name).first }
    var words: String { (text + children.map(\.words).joined(separator: " ")).split(whereSeparator: \.isWhitespace).joined(separator: " ") }
}

nonisolated struct Epub {
    var title = "", author = "", language = "en"
    var spine: [String] = [], contents: [Item.Heading] = []
    var start = 0                   // where the book itself begins, past the title pages

    /// Reads an unpacked book. Every path it returns is relative to `folder`.
    init(folder: URL) throws {
        struct Problem: LocalizedError { var errorDescription: String? { "This doesn't look like an EPUB book." } }
        guard let opfPath = Node.read(folder.appending(path: "META-INF/container.xml"))?.first("rootfile")?.attributes["full-path"],
              let opf = Node.read(folder.appending(path: opfPath)) else { throw Problem() }
        let base = opfPath.split(separator: "/").dropLast().joined(separator: "/")
        func path(_ href: String, from base: String) -> String {
            var parts = base.split(separator: "/").map(String.init)
            for part in (href.removingPercentEncoding ?? href).split(separator: "/") {
                if part == ".." { _ = parts.popLast() } else if part != "." { parts.append(String(part)) }
            }
            return parts.joined(separator: "/")
        }

        let meta = opf.first("metadata")
        title = meta?.first("title")?.words ?? ""
        author = meta?.all("creator").map(\.words).joined(separator: ", ") ?? ""
        language = meta?.first("language")?.words ?? "en"

        let manifest = opf.first("manifest")?.all("item") ?? []
        let byID = Dictionary(manifest.map { ($0.attributes["id"] ?? "", $0) }, uniquingKeysWith: { a, _ in a })
        spine = (opf.first("spine")?.all("itemref") ?? []).filter { $0.attributes["linear"] != "no" }
            .compactMap { byID[$0.attributes["idref"] ?? ""]?.attributes["href"] }.map { path($0, from: base) }
        guard !spine.isEmpty else { throw Problem() }

        func add(_ title: String, _ href: String, _ depth: Int, from base: String) {
            let bits = href.split(separator: "#", maxSplits: 1).map(String.init)
            guard let file = bits.first, let section = spine.firstIndex(of: path(file, from: base)), !title.isEmpty else { return }
            contents.append(.init(title: title, section: section, anchor: bits.count > 1 ? bits[1] : nil, depth: depth))
        }
        func folderOf(_ p: String) -> String { p.split(separator: "/").dropLast().joined(separator: "/") }

        func begin(_ href: String?, from base: String) {
            if start == 0, let file = href?.split(separator: "#").first, let i = spine.firstIndex(of: path(String(file), from: base)) { start = i }
        }
        if let nav = manifest.first(where: { $0.attributes["properties"]?.contains("nav") == true })?.attributes["href"].map({ path($0, from: base) }),
           let tree = Node.read(folder.appending(path: nav)),
           let list = tree.all("nav").first(where: { $0.attributes["epub:type"] == "toc" }) ?? tree.first("nav") {
            func visit(_ node: Node, _ depth: Int) {
                for li in node.children where li.name == "li" {
                    if let a = li.children.first(where: { $0.name == "a" }) { add(a.words, a.attributes["href"] ?? "", depth, from: folderOf(nav)) }
                    li.children.filter { $0.name == "ol" }.forEach { visit($0, depth + 1) }
                }
            }
            list.first("ol").map { visit($0, 0) }
            let marks = tree.all("nav").first { $0.attributes["epub:type"] == "landmarks" }?.all("a") ?? []
            begin(marks.first { $0.attributes["epub:type"]?.contains("bodymatter") == true }?.attributes["href"], from: folderOf(nav))
        }
        if contents.isEmpty, let ncx = manifest.first(where: { $0.attributes["media-type"] == "application/x-dtbncx+xml" })?.attributes["href"].map({ path($0, from: base) }),
           let map = Node.read(folder.appending(path: ncx))?.first("navMap") {
            func visit(_ node: Node, _ depth: Int) {
                for point in node.children where point.name == "navPoint" {
                    add(point.children.first { $0.name == "navLabel" }?.words ?? "", point.children.first { $0.name == "content" }?.attributes["src"] ?? "", depth, from: folderOf(ncx))
                    visit(point, depth + 1)
                }
            }
            visit(map, 0)
        }
        begin(opf.first("guide")?.all("reference").first { ["text", "start"].contains($0.attributes["type"]) }?.attributes["href"], from: base)
        // Nobody said where the book begins, so step past the pages that are plainly front matter.
        if start == 0, let first = spine.firstIndex(where: { path in
            let name = (path.split(separator: "/").last ?? "").lowercased()
            return !["cover", "title", "imprint", "copyright", "colophon", "toc", "contents", "nav", "wrap"].contains { name.contains($0) }
        }), first < 8 { start = first }
    }
}

nonisolated extension Epub {
    /// Project Gutenberg puts its terms before the first page and after the last, and marks them as its own. The book is what's
    /// between them.
    mutating func unwrap(_ folder: URL) {
        var bare: Set<Int> = []
        for (i, name) in spine.enumerated() {
            let file = folder.appending(path: name)
            guard var text = try? String(contentsOf: file, encoding: .utf8), text.contains("pg-boilerplate") else { continue }
            while let open = text.firstMatch(of: /<(\w+)[^>]*\bpg-boilerplate\b[^>]*>/) {
                // To where it's closed, past any others of its kind inside it.
                let tag = String(open.1), marks = text[open.range.lowerBound...].matches(of: try! Regex("<(/?)\(tag)\\b[^>]*>", as: (Substring, Substring).self))
                var depth = 0, end = text.endIndex
                for m in marks { depth += m.output.1.isEmpty ? 1 : -1; if depth == 0 { end = m.range.upperBound; break } }
                guard end < text.endIndex else { break }
                text.removeSubrange(open.range.lowerBound..<end)
            }
            try? Data(text.utf8).write(to: file)
            let body = text.range(of: "<body").map { text[$0.lowerBound...] } ?? text[...]
            if i > 0, !body.contains("<img"), body.replacing(/<[^>]+>/, with: "").allSatisfy(\.isWhitespace) { bare.insert(i) }
        }
        contents.removeAll { bare.contains($0.section) || $0.anchor?.hasPrefix("pg-") == true || $0.title.localizedCaseInsensitiveContains("project gutenberg") }
        // Nothing left in it, so it's no page at all.
        for i in bare.sorted(by: >) {
            spine.remove(at: i)
            for k in contents.indices where contents[k].section > i { contents[k].section -= 1 }
            if start > i { start -= 1 }
        }
    }
}
