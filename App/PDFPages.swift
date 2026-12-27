import PDFKit
import SwiftUI

private final class PaperPDF: PDFView {
    override func buildMenu(with builder: any UIMenuBuilder) {
        super.buildMenu(with: builder)
        if builder.system == .context { builder.replaceChildren(ofMenu: .root) { _ in [] } }
    }
}

/// A marker drawn behind the words, or a line beneath them.
private final class Stroke: PDFAnnotation {
    var line = false, ink = CGColor(gray: 0, alpha: 1)
    override func draw(with _: PDFDisplayBox, in cg: CGContext) {
        cg.saveGState()
        let box = line ? CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: 0.8) : bounds
        cg.clip(to: box); cg.setFillColor(ink); cg.fill(box)
        // An annotation lies on top of its page, so the words under it are printed again.
        if !line, let words = page?.pageRef { cg.setBlendMode(.multiply); cg.drawPDFPage(words) }
        cg.restoreGState()
    }
}

/// PDFs keep their own layout, printed on the same paper.
final class PDFPages: NSObject, Pages, UIGestureRecognizerDelegate {
    private weak var reader: Reader?
    private let pdf = PaperPDF()
    /// Sheets of light over the page. At night the first turns white paper black, the second gives the words their ink and the
    /// third lifts the black to the colour of the paper. By day one is enough, and gives the paper its colour.
    private let negative = UIView(), tint = UIView(), lift = UIView()
    private var look = Look()
    let view = Stand()
    private var drawn: [PDFAnnotation] = []
    private var turned = false          // the page changed because you turned it
    private var placed = false, sheet = Sheet(), flashing = false
    /// How many pages the file has, and the empty one that keeps an odd last page on its own side of the fold.
    private let count: Int

    init(_ reader: Reader) {
        self.reader = reader
        let document = PDFDocument(url: reader.item.files.appending(path: "document.pdf"))
        count = document?.pageCount ?? 0
        super.init()
        pdf.document = document
        pdf.displayDirection = .horizontal
        pdf.pageShadowsEnabled = false
        pdf.backgroundColor = .white
        for v in [pdf, negative, tint, lift] { v.frame = view.page.bounds; v.autoresizingMask = [.flexibleWidth, .flexibleHeight]; view.page.addSubview(v) }
        for (v, how) in [(negative, "differenceBlendMode"), (tint, "multiplyBlendMode"), (lift, "screenBlendMode")] { v.isUserInteractionEnabled = false; v.layer.compositingFilter = how }
        negative.backgroundColor = .white
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        // A long press belongs to PDFKit even when there's no word under the finger.
        let hold = UILongPressGestureRecognizer()
        hold.delegate = self
        hold.cancelsTouchesInView = false
        pdf.addGestureRecognizer(hold)
        tap.require(toFail: hold)
        tap.delegate = self
        pdf.addGestureRecognizer(tap)
        NotificationCenter.default.addObserver(self, selector: #selector(choosing), name: .PDFViewSelectionChanged, object: pdf)
        NotificationCenter.default.addObserver(self, selector: #selector(changed), name: .PDFViewPageChanged, object: pdf)
    }

    func gestureRecognizer(_: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer) -> Bool { true }

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        guard let reader, pdf.currentSelection == nil else { return }
        let p = g.location(in: pdf), x = p.x / pdf.bounds.width
        if let page = pdf.page(for: p, nearest: false), let hit = page.annotation(at: pdf.convert(p, to: page)), let id = hit.userName, reader.item.marks.contains(where: { $0.id == id }) { return reader.pick(id, at: pdf.convert(hit.bounds, from: page)) }
        if let page = pdf.page(for: p, nearest: false), let doc = pdf.document {
            let at = page.characterIndex(at: pdf.convert(p, to: page))
            if at != NSNotFound, let name = reader.whisper.name(at: at, in: doc.index(for: page)), let s = selection(name.section, name.start, name.end) {
                let spot = pdf.convert(s.bounds(for: page), from: page)
                if spot.insetBy(dx: -3, dy: -2).contains(p) { return reader.meet(name, at: spot) }
            }
        }
        if reader.chrome || reader.held != nil || p.y < pdf.bounds.height * 0.15 { reader.touched() }
        else if x > 0.27, !pdf.canGoToNextPage { reader.finished() }
        else { Task { await turn(x > (sheet.pages == 2 ? 0.2 : 0.27)) } }
    }
    // PDFKit announces a turn before its page controller updates currentPage.
    @objc private func changed() { Task { moved() } }
    private func moved(reflow: Bool = false) {
        guard placed else { return }
        // Links still work; they just lose the coloured boxes LaTeX draws around them.
        for a in pdf.visiblePages.flatMap(\.annotations) where a.type == "Link" { let none = PDFBorder(); none.lineWidth = 0; a.border = none; a.color = .clear }
        guard let reader, let page = pdf.currentPage, let doc = pdf.document else { return }
        let i = min(doc.index(for: page), count - 1)
        guard i >= 0, let n = doc.page(at: i)?.numberOfCharacters else { return }
        // PDFKit can land on the right page. Keep that bookmark, but number the spread from the left.
        let first = i - i % sheet.pages
        guard reflow || reader.item.place.section != i || reader.up != sheet.pages || reader.cols != count else { return }
        reader.arrived(section: i, offset: 0, end: n, length: n, col: first, cols: count, up: sheet.pages, turned: turned, reflow: reflow)
        turned = false
    }

    private var picked: [PDFAnnotation] = []
    private var wait: Task<Void, Never>?
    @objc private func choosing() {
        wait?.cancel()
        picked.forEach { $0.page?.removeAnnotation($0) }
        picked = []
        withAnimation(Motion.touch) { reader?.chosen = nil }
        guard pdf.currentSelection?.string?.isEmpty == false, !flashing else { return }
        wait = Task {
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled, let s = pdf.currentSelection, let page = s.pages.first else { return }
            passage(s).map { reader?.choose($0, at: pdf.convert(s.bounds(for: page), from: page)) }
        }
    }
    func take(as _: Hue?) async -> Passage? {
        guard let p = pdf.currentSelection.flatMap(passage) else { return nil }
        pdf.clearSelection()
        return p
    }
    private func passage(_ s: PDFSelection) -> Passage? {
        guard let page = s.pages.first, let doc = pdf.document, let text = s.string, s.numberOfTextRanges(on: page) > 0 else { return nil }
        let r = s.range(at: 0, on: page), last = s.range(at: s.numberOfTextRanges(on: page) - 1, on: page), i = doc.index(for: page)
        guard (0..<count).contains(i), r.location != NSNotFound, last.location != NSNotFound else { return nil }
        return Passage(section: i, start: r.location, end: last.upperBound, text: text)
    }
    func greet(_: [[Names.Spot]]) {}

    func arrange(_ look: Look, _ sheet: Sheet) {
        tint.backgroundColor = UIColor((look.night ? look.ink : look.paper).color)
        lift.backgroundColor = UIColor(look.paper.color)
        negative.isHidden = !look.night; lift.isHidden = !look.night
        pdf.overrideUserInterfaceStyle = .light
        if (self.look.stock, self.look.warmth) != (look.stock, look.warmth) || !placed { self.look = look; reader.map { paint($0.item.marks) } }
        guard !placed || self.sheet.screen != sheet.screen || self.sheet.pages != sheet.pages else { return }
        // The page controller goes away on a fold. The words belong to the document.
        let chosen = flashing ? nil : pdf.currentSelection?.copy() as? PDFSelection
        if chosen != nil { pdf.clearSelection() }
        defer {
            pdf.layoutIfNeeded()
            if let chosen {
                pdf.setCurrentSelection(chosen, animate: false)
                // PDFKit restores the range without its handles. Show which words the bar acts on.
                picked = draw(chosen, ink: look.select)
            }
            Task { await reader?.settled(on: sheet.screen) }
        }
        guard !placed || self.sheet.pages != sheet.pages, let doc = pdf.document, count > 0 else { return self.sheet = sheet }
        let current = (chosen?.pages.first ?? pdf.currentPage).map { doc.index(for: $0) }
        let index = placed ? current : reader?.item.place.section
        self.sheet = sheet
        // The page controller keeps its neighbours during a swipe. Retire it before changing the last pair.
        if placed {
            placed = false
            pdf.usePageViewController(false)
        }
        if sheet.pages == 2, count % 2 == 1, let last = doc.page(at: count - 1) {
            let empty = PDFPage()
            empty.setBounds(last.bounds(for: .cropBox), for: .mediaBox); empty.rotation = last.rotation
            doc.insert(empty, at: count)
        } else if doc.pageCount > count { doc.removePage(at: count) }
        pdf.displayMode = sheet.pages == 2 ? .twoUp : .singlePage
        pdf.usePageViewController(true)
        pdf.autoScales = true
        doc.page(at: min(count - 1, max(0, index ?? 0))).map(pdf.go(to:))
        placed = true
        moved(reflow: true)
    }
    private func selection(_ section: Int, _ start: Int, _ end: Int) -> PDFSelection? {
        guard (0..<count).contains(section), let page = pdf.document?.page(at: section),
              start >= 0, start < end, end <= page.numberOfCharacters else { return nil }
        return page.selection(for: NSRange(location: start, length: end - start))
    }
    func turn(_ forward: Bool) async { turned = true; forward ? pdf.goToNextPage(nil) : pdf.goToPreviousPage(nil) }
    func go(_ section: Int, _: Int) async {
        guard (0..<count).contains(section), let page = pdf.document?.page(at: section) else { return }
        pdf.go(to: page)
        // You've arrived once the place says so, or the way back is never offered.
        await Task { moved() }.value
    }
    func go(_ heading: Item.Heading) async { await go(heading.section, 0) }
    func flash(_ p: Passage) async {
        await go(p.section, p.start)
        guard let s = selection(p.section, p.start, p.end) else { return }
        flashing = true
        pdf.setCurrentSelection(s, animate: true)
        try? await Task.sleep(for: .seconds(1))
        pdf.clearSelection(); flashing = false
    }
    private func draw(_ m: Item.Mark) -> [PDFAnnotation] {
        guard let s = selection(m.section, m.start, m.end) else { return [] }
        return draw(s, ink: m.shade.map { look.marker($0) } ?? look.faint, id: m.id, line: m.shade == nil)
    }
    private func draw(_ s: PDFSelection, ink: Look.RGB, id: String? = nil, line: Bool = false) -> [PDFAnnotation] {
        guard let page = s.pages.first else { return [] }
        return s.selectionsByLine().map { part in
            let a = Stroke(bounds: part.bounds(for: page), forType: .stamp, withProperties: nil)
            a.userName = id; a.line = line; a.ink = under(ink)
            page.addAnnotation(a)
            return a
        }
    }
    /// The colour that will look like this one, once the sheets of light above the page have had their say.
    private func under(_ c: Look.RGB) -> CGColor {
        let over = look.night ? look.ink : look.paper, under = look.night ? look.paper : .init(r: 0, g: 0, b: 0)
        func ink(_ want: Double, _ tint: Double, _ base: Double) -> Double { let v = min(1, max(0, (want - base) / (255 - base) * 255 / tint)); return look.night ? 1 - v : v }
        return CGColor(red: ink(c.r, over.r, under.r), green: ink(c.g, over.g, under.g), blue: ink(c.b, over.b, under.b), alpha: 1)
    }
    func hold(_: Bool) {}
    func paint(_ marks: [Item.Mark]) {
        drawn.forEach { $0.page?.removeAnnotation($0) }
        drawn = marks.flatMap(draw)
    }
    func visible() async -> (section: Int, offset: Int, text: String) {
        let pages = pdf.visiblePages
        return (pages.first.flatMap { pdf.document?.index(for: $0) } ?? 0, 0, pages.compactMap(\.string).joined(separator: "\n"))
    }
    func box(_ p: Passage) async -> CGRect? {
        guard let s = selection(p.section, p.start, p.end), let page = s.pages.first, pdf.visiblePages.contains(page) else { return nil }
        return pdf.convert(s.bounds(for: page), from: page)
    }
}
