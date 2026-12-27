import PDFKit

/// The pages of a paper as its authors set them. The file comes along with the paper, and its empty margins are measured once, so
/// that the words can have the whole screen.
nonisolated enum Original {
    static func file(_ item: Item) -> URL { item.files.appending(path: "document.pdf") }
    static func here(_ item: Item) -> Bool { FileManager.default.fileExists(atPath: file(item).path) }
    private static func trims(_ item: Item) -> URL { item.folder.appending(path: "trim.json") }

    /// Papers that came without theirs, and ones whose margins nobody has measured.
    @concurrent static func complete(_ item: Item) async {
        guard item.shelf == .papers, item.gone != true else { return }
        if item.kind == .paper, !here(item) {
            guard let id = item.link.flatMap({ Fetcher.arxivID($0) }), let (got, r) = try? await URLSession.shared.download(for: Fetcher.request(URL(string: "https://arxiv.org/pdf/\(id)")!)),
                  (r as? HTTPURLResponse)?.statusCode == 200, let doc = PDFDocument(url: got), doc.pageCount > 0 else { return }
            keep(measure(doc), item)
            try? FileManager.default.moveItem(at: got, to: file(item))
        } else if !FileManager.default.fileExists(atPath: trims(item).path), let doc = PDFDocument(url: file(item)) { keep(measure(doc), item) }
    }
    private static func keep(_ boxes: [CGRect], _ item: Item) { try? JSONEncoder().encode(boxes).write(to: trims(item), options: .atomic) }

    /// Cuts the empty margins off, leaving a little air.
    static func trim(_ doc: PDFDocument, of item: Item) {
        guard let boxes = try? JSONDecoder().decode([CGRect].self, from: Data(contentsOf: trims(item))), boxes.count == doc.pageCount else { return }
        for (i, box) in boxes.enumerated() where box.width > 80 && box.height > 80 { doc.page(at: i)?.setBounds(box.insetBy(dx: -16, dy: -4), for: .cropBox) }
    }

    /// Where there's ink on each page. All get the same room, so the type is one size throughout, and only a wider table or figure
    /// gets more.
    private static func measure(_ doc: PDFDocument) -> [CGRect] {
        let ink = (0..<doc.pageCount).map { i in doc.page(at: i).flatMap { inked($0, first: i == 0) } }, found = ink.compactMap { $0 }
        guard !found.isEmpty else { return ink.map { _ in .zero } }
        func usual(_ of: (CGRect) -> CGFloat, _ share: Double) -> CGFloat { let s = found.map(of).sorted(); return s[min(s.count - 1, Int(Double(s.count) * share))] }
        let left = usual(\.minX, 0.2), right = usual(\.maxX, 0.8), foot = usual(\.minY, 0.2), head = usual(\.maxY, 0.8)
        let room = CGRect(x: left, y: foot, width: right - left, height: head - foot)
        return ink.map { $0.map { $0.union(room) } ?? room }
    }
    private static func inked(_ page: PDFPage, first: Bool) -> CGRect? {
        let box = page.bounds(for: .cropBox), k = 0.5, w = Int(box.width * k), h = Int(box.height * k)
        guard page.rotation == 0, w > 40, h > 40, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        c.setFillColor(gray: 1, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        c.scaleBy(x: k, y: k); c.translateBy(x: -box.minX, y: -box.minY)
        page.draw(with: .cropBox, to: c)
        guard let dots = c.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        // arXiv prints its own line up the side of the first page.
        let from = first ? Int(40 * k) : 0
        func dark(_ x: Int, _ y: Int) -> Bool { dots[y * w + x] < 215 }
        // Rows of ink, from the foot of the page up.
        var rows: [(low: Int, high: Int, left: Int, right: Int)] = []
        for y in 0..<h {
            let row = h - 1 - y
            guard let l = (from..<w).first(where: { dark($0, row) }), let r = (from..<w).last(where: { dark($0, row) }) else { continue }
            if let last = rows.last, y - last.high <= 1 { rows[rows.count - 1] = (last.low, y, min(last.left, l), max(last.right, r)) } else { rows.append((y, y, l, r)) }
        }
        // The page number. Folio has its own.
        if rows.count > 2, let foot = rows.first, foot.right - foot.left < Int(34 * k), rows[1].low - foot.high > Int(9 * k) { rows.removeFirst() }
        guard let low = rows.first?.low, let high = rows.last?.high, let l = rows.map(\.left).min(), let r = rows.map(\.right).max() else { return nil }
        return CGRect(x: box.minX + Double(l) / k, y: box.minY + Double(low) / k, width: Double(r - l + 1) / k, height: Double(high - low + 1) / k)
    }
}
