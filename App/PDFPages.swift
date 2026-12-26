import PDFKit
import SwiftUI

private final class PaperPDF: PDFView {
    override func buildMenu(with builder: any UIMenuBuilder) {
        super.buildMenu(with: builder)
        if builder.system == .context { builder.replaceChildren(ofMenu: .root) { _ in [] } }
    }
}

/// Prints the words under it again, in red, or draws a line beneath them.
private final class RedInk: PDFAnnotation {
    var line = false, red = CGColor(gray: 0, alpha: 1)
    override func draw(with _: PDFDisplayBox, in cg: CGContext) {
        cg.saveGState()
        if line { cg.setFillColor(red.copy(alpha: 0.6)!); cg.fill(CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: 0.8)) } else if let words = page?.pageRef {
            cg.clip(to: bounds)
            cg.setFillColor(.init(gray: 1, alpha: 1)); cg.fill(bounds)
            cg.drawPDFPage(words)
            // Lightening leaves white paper white and turns black to the red.
            cg.setBlendMode(.screen); cg.setFillColor(red); cg.fill(bounds)
        }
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
    private var hand: Turner!, look = Look()
    let view = UIView()
    private var drawn: [PDFAnnotation] = []
    private var spoken: PDFAnnotation?
    private var turned = false          // the page changed because you turned it
    private var placed = false, sheet = Sheet(), flashing = false
    /// How many pages the file has, and the empty one that keeps an odd last page on its own side of the fold.
    private var count = 0, blank: PDFPage?

    init(_ reader: Reader) {
        self.reader = reader
        super.init()
        pdf.document = PDFDocument(url: reader.item.files.appending(path: "document.pdf"))
        count = pdf.document?.pageCount ?? 0
        pdf.displayDirection = .horizontal
        pdf.pageShadowsEnabled = false
        pdf.backgroundColor = .white
        for v in [pdf, negative, tint, lift] { v.frame = view.bounds; v.autoresizingMask = [.flexibleWidth, .flexibleHeight]; view.addSubview(v) }
        for (v, how) in [(negative, "differenceBlendMode"), (tint, "multiplyBlendMode"), (lift, "screenBlendMode")] { v.isUserInteractionEnabled = false; v.layer.compositingFilter = how }
        negative.backgroundColor = .white
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.delegate = self
        pdf.addGestureRecognizer(tap)
        hand = Turner(view, reader)
        hand.free = { [pdf] in pdf.currentSelection == nil && pdf.scaleFactor <= pdf.scaleFactorForSizeToFit * 1.05 }
        hand.now = { [weak self] in self?.photo() }
        hand.photo = hand.now
        hand.flip = { [weak self, pdf] on in
            guard let self, on ? pdf.canGoToNextPage : pdf.canGoToPreviousPage else { return false }
            await turn(on)
            try? await Task.sleep(for: .milliseconds(90))       // PDFKit draws the page a moment after it says it has
            return true
        }
        NotificationCenter.default.addObserver(self, selector: #selector(choosing), name: .PDFViewSelectionChanged, object: pdf)
        NotificationCenter.default.addObserver(self, selector: #selector(moved), name: .PDFViewPageChanged, object: pdf)
    }

    func gestureRecognizer(_: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer) -> Bool { true }

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        guard let reader, pdf.currentSelection == nil else { return }
        let p = g.location(in: pdf), x = p.x / pdf.bounds.width
        if let page = pdf.page(for: p, nearest: false), let hit = page.annotation(at: pdf.convert(p, to: page)), let id = hit.userName, reader.item.marks.contains(where: { $0.id == id }) { return reader.pick(id, at: pdf.convert(hit.bounds, from: page)) }
        if reader.chrome || reader.held != nil || p.y < pdf.bounds.height * 0.15 { reader.touched() }
        else if x > 0.27, !pdf.canGoToNextPage { reader.finished() }
        else { Task { await turn(x > (sheet.pages == 2 ? 0.2 : 0.27)) } }
    }
    private func photo() -> CGImage? { UIGraphicsImageRenderer(bounds: view.bounds).image { _ in view.drawHierarchy(in: view.bounds, afterScreenUpdates: false) }.cgImage }
    @objc private func moved() {
        // Links still work; they just lose the coloured boxes LaTeX draws around them.
        for a in pdf.visiblePages.flatMap(\.annotations) where a.type == "Link" { let none = PDFBorder(); none.lineWidth = 0; a.border = none; a.color = .clear }
        guard let reader, placed, let page = pdf.currentPage, let doc = pdf.document else { return }
        let i = doc.index(for: page), n = page.numberOfCharacters
        reader.arrived(section: i, offset: 0, end: n, length: n, col: i, cols: count, up: sheet.pages, turned: turned)
        turned = false
    }

    private var wait: Task<Void, Never>?
    @objc private func choosing() {
        wait?.cancel()
        withAnimation(Motion.touch) { reader?.chosen = nil }
        guard pdf.currentSelection?.string?.isEmpty == false, !flashing else { return }
        wait = Task {
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled, let s = pdf.currentSelection, let page = s.pages.first else { return }
            withAnimation(Motion.settle) { reader?.chosen = pdf.convert(s.bounds(for: page), from: page) }
        }
    }
    func take() async -> Passage? {
        guard let s = pdf.currentSelection, let page = s.pages.first, let doc = pdf.document, let text = s.string, s.numberOfTextRanges(on: page) > 0 else { return nil }
        let r = s.range(at: 0, on: page), last = s.range(at: s.numberOfTextRanges(on: page) - 1, on: page)
        pdf.clearSelection()
        return Passage(section: doc.index(for: page), start: r.location, end: last.upperBound, text: text)
    }

    func arrange(_ look: Look, _ sheet: Sheet) {
        tint.backgroundColor = UIColor((look.night ? look.ink : look.paper).color)
        lift.backgroundColor = UIColor(look.paper.color)
        negative.isHidden = !look.night; lift.isHidden = !look.night
        pdf.overrideUserInterfaceStyle = .light
        hand.look = look; hand.sheet = sheet
        if self.look.rubric != look.rubric || !placed { self.look = look; reader.map { paint($0.item.marks) } }
        if self.sheet != sheet || !placed {
            self.sheet = sheet
            let page = placed ? pdf.currentPage : reader.flatMap { pdf.document?.page(at: $0.item.place.section) }
            if sheet.pages == 2, count % 2 == 1, blank == nil, let doc = pdf.document, let last = doc.page(at: count - 1) {
                let empty = PDFPage()
                empty.setBounds(last.bounds(for: .cropBox), for: .mediaBox); empty.rotation = last.rotation
                doc.insert(empty, at: count); blank = empty
            } else if sheet.pages == 1, blank != nil { pdf.document?.removePage(at: count); blank = nil }
            pdf.displayMode = sheet.pages == 2 ? .twoUp : .singlePage
            pdf.autoScales = true
            page.map(pdf.go(to:))
            placed = true
            moved()
        }
    }
    func turn(_ forward: Bool) async { turned = true; forward ? pdf.goToNextPage(nil) : pdf.goToPreviousPage(nil) }
    func go(_ section: Int, _: Int) async { pdf.document?.page(at: section).map(pdf.go(to:)) }
    func go(_ heading: Item.Heading) async { await go(heading.section, 0) }
    func flash(_ p: Passage) async {
        await go(p.section, p.start)
        guard let s = pdf.document?.page(at: p.section)?.selection(for: NSRange(location: p.start, length: p.end - p.start)) else { return }
        flashing = true
        pdf.setCurrentSelection(s, animate: true)
        try? await Task.sleep(for: .seconds(1))
        pdf.clearSelection(); flashing = false
    }
    private func draw(_ section: Int, _ start: Int, _ end: Int, talk: Bool, id: String) -> [PDFAnnotation] {
        guard let page = pdf.document?.page(at: section), let s = page.selection(for: NSRange(location: start, length: end - start)) else { return [] }
        return s.selectionsByLine().map { line in
            let a = RedInk(bounds: line.bounds(for: page), forType: .stamp, withProperties: nil)
            a.line = talk; a.userName = id; a.red = red
            page.addAnnotation(a)
            return a
        }
    }
    /// The red, before the sheets of light above the page have had their say.
    private var red: CGColor {
        let r = look.rubric, over = look.night ? look.ink : look.paper, under = look.night ? look.paper : .init(r: 0, g: 0, b: 0)
        func ink(_ want: Double, _ tint: Double, _ base: Double) -> Double { let v = min(1, max(0, (want - base) / (255 - base) * 255 / tint)); return look.night ? 1 - v : v }
        return CGColor(red: ink(r.r, over.r, under.r), green: ink(r.g, over.g, under.g), blue: ink(r.b, over.b, under.b), alpha: 1)
    }
    func hold(_: Bool) {}
    func press(_: String?) {}
    func paint(_ marks: [Item.Mark]) {
        drawn.forEach { $0.page?.removeAnnotation($0) }
        drawn = marks.flatMap { draw($0.section, $0.start, $0.end, talk: $0.talk, id: $0.id) }
    }
    func visible() async -> (section: Int, offset: Int, text: String) {
        let pages = pdf.visiblePages
        return (pages.first.flatMap { pdf.document?.index(for: $0) } ?? 0, 0, pages.compactMap(\.string).joined(separator: "\n"))
    }
    func say(_ section: Int, _ s: Sentence?) async {
        flashing = s != nil
        guard let s else { return pdf.clearSelection() }
        if pdf.visiblePages.allSatisfy({ pdf.document?.index(for: $0) != section }) { await go(section, 0) }
        pdf.setCurrentSelection(pdf.document?.page(at: section)?.selection(for: NSRange(location: s.start, length: s.end - s.start)), animate: false)
    }
}
