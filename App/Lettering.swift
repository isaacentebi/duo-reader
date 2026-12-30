import PDFKit
import Vision

/// Comics and scans are pictures of pages: the words are there to see, and not to touch, search or ask about. They're read once,
/// when the file comes in, and laid over the page where they're drawn, without being seen. The pictures stay as they are.
nonisolated enum Lettering {
    /// The same file with its words in it, or nil if it already has them, or has none.
    static func add(to file: URL) throws -> URL? {
        guard let doc = PDFDocument(url: file), doc.pageCount > 0,
              (0..<doc.pageCount).allSatisfy({ (doc.page(at: $0)?.numberOfCharacters ?? 0) < 8 }) else { return nil }
        let out = file.deletingLastPathComponent().appending(path: "lettered-\(file.lastPathComponent)")
        var complete = false
        defer { if !complete { try? FileManager.default.removeItem(at: out) } }
        guard let pdf = CGContext(out as CFURL, mediaBox: nil, doc.documentAttributes.map { a in
            [kCGPDFContextTitle: a[PDFDocumentAttribute.titleAttribute], kCGPDFContextAuthor: a[PDFDocumentAttribute.authorAttribute]].compactMapValues { $0 } as CFDictionary } ?? nil) else { return nil }
        var found = false
        for n in 1...doc.pageCount {
            try Task.checkCancellation()
            Library.say("Reading page \(n) of \(doc.pageCount)")
            autoreleasepool {
                // Opened afresh for each page, or it holds on to every picture it has shown.
                guard let page = CGPDFDocument(file as CFURL)?.page(at: n) else { return }
                let crop = page.getBoxRect(.cropBox), turned = page.rotationAngle % 180 != 0, size = turned ? CGSize(width: crop.height, height: crop.width) : crop.size
                var box = CGRect(origin: .zero, size: size)
                pdf.beginPage(mediaBox: &box)
                pdf.saveGState(); pdf.concatenate(page.getDrawingTransform(.cropBox, rect: box, rotate: 0, preserveAspectRatio: true)); pdf.drawPDFPage(page); pdf.restoreGState()
                for block in read(page, box) { for line in block { found = true; line.forEach { set($0, in: pdf) } } }
                pdf.endPage()
            }
        }
        pdf.closePDF()
        complete = found
        return found ? out : nil
    }

    struct Word { let text: String, box: CGRect }
    typealias Line = [Word]

    /// One size for every word, stretched to fit where it's drawn: a font for each would lose some of them.
    private static let font = CTFontCreateWithName("Helvetica" as CFString, 10, nil)
    private static func set(_ w: Word, in pdf: CGContext) {
        func line(_ s: String) -> CTLine { CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.init(kCTFontAttributeName as String): font])) }
        let wide = CTLineGetTypographicBounds(line(w.text), nil, nil, nil)
        guard wide > 0 else { return }
        pdf.saveGState()
        pdf.translateBy(x: w.box.minX, y: w.box.minY + w.box.height * 0.2); pdf.scaleBy(x: w.box.width / wide, y: w.box.height / 10)
        pdf.setTextDrawingMode(.invisible)
        pdf.textMatrix = .identity; pdf.textPosition = .zero
        CTLineDraw(line(w.text + " "), pdf)
        pdf.restoreGState()
    }

    /// Whether the pages are drawn rather than set. On a page of type nearly everything is bare paper; on a comic, whatever its
    /// paper, much of it isn't.
    static func drawn(_ doc: PDFDocument) -> Bool {
        let some = stride(from: 0, to: doc.pageCount, by: max(1, doc.pageCount / 12)).compactMap { doc.page(at: $0) }
        // Slides are full of colour too, and lie on their side.
        guard doc.pageCount > 3, some.count(where: { let b = $0.bounds(for: .cropBox); return b.height > b.width }) * 2 > some.count else { return false }
        let shares = some.map { page -> Double in
            autoreleasepool {
                let box = page.bounds(for: .cropBox), w = 120, h = Int(120 * box.height / max(1, box.width)), k = 120 / box.width
                guard h > 20, h < 600, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return 0 }
                c.setFillColor(gray: 1, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
                c.scaleBy(x: k, y: k); c.translateBy(x: -box.minX, y: -box.minY)
                page.draw(with: .cropBox, to: c)
                guard let dots = c.data?.assumingMemoryBound(to: UInt8.self) else { return 0 }
                var tones = [Int](repeating: 0, count: 16)
                for i in 0..<w * h { tones[Int(dots[i]) >> 4] += 1 }
                let paper = tones.indices.max { tones[$0] < tones[$1] }!
                return Double(tones.indices.filter { abs($0 - paper) > 4 }.reduce(0) { $0 + tones[$1] }) / Double(w * h)
            }
        }
        return shares.sorted()[shares.count / 2] > 0.24
    }

    /// The words on a page, caption by caption.
    static func read(_ page: CGPDFPage, _ box: CGRect) -> [[Line]] {
        let k = 2600 / max(box.width, box.height)
        guard let c = CGContext(data: nil, width: Int(box.width * k), height: Int(box.height * k), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return [] }
        c.setFillColor(gray: 1, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: c.width, height: c.height))
        c.interpolationQuality = .high
        c.scaleBy(x: k, y: k); c.concatenate(page.getDrawingTransform(.cropBox, rect: box, rotate: 0, preserveAspectRatio: true)); c.drawPDFPage(page)
        guard let image = c.makeImage() else { return [] }
        let ask = VNRecognizeTextRequest()
        ask.recognitionLevel = .accurate; ask.usesLanguageCorrection = true; ask.automaticallyDetectsLanguage = true
        try? VNImageRequestHandler(cgImage: image).perform([ask])
        let lines: [(box: CGRect, words: Line)] = (ask.results ?? []).compactMap { r in
            guard let best = r.topCandidates(1).first, best.string.contains(where: \.isLetter) else { return nil }
            let words = best.string.split(separator: " ").compactMap { w in
                (try? best.boundingBox(for: w.startIndex..<w.endIndex))??.boundingBox.on(box).word(String(w))
            }
            return words.isEmpty ? nil : (r.boundingBox.on(box), words)
        }
        // Lines close under one another are one caption.
        var blocks: [(box: CGRect, lines: [(box: CGRect, words: Line)])] = []
        for l in lines.sorted(by: { $0.box.maxY > $1.box.maxY }) {
            if let i = blocks.lastIndex(where: { b in let last = b.lines.last!.box; return last.minY - l.box.maxY < l.box.height * 0.9 && last.minY - l.box.maxY > -l.box.height && min(b.box.maxX, l.box.maxX) - max(b.box.minX, l.box.minX) > 0.5 * min(b.box.width, l.box.width) && abs(last.height - l.box.height) < 0.6 * l.box.height }) {
                blocks[i].lines.append(l); blocks[i].box = blocks[i].box.union(l.box)
            } else { blocks.append((l.box, [l])) }
        }
        // Across a row of panels, then down to the next.
        var rows: [[(box: CGRect, lines: [(box: CGRect, words: Line)])]] = []
        for b in blocks { if let i = rows.indices.last, let first = rows[i].first, first.box.maxY - b.box.maxY < max(24, first.box.height * 0.5) { rows[i].append(b) } else { rows.append([b]) } }
        return rows.flatMap { $0.sorted { $0.box.minX < $1.box.minX } }.map { $0.lines.map(\.words) }
    }
}
private nonisolated extension CGRect {
    func on(_ b: CGRect) -> CGRect { CGRect(x: b.minX + minX * b.width, y: b.minY + minY * b.height, width: width * b.width, height: height * b.height) }
    func word(_ s: String) -> Lettering.Word { .init(text: s, box: self) }
}
