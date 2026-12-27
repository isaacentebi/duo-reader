import PDFKit
import SwiftUI

private final class PaperPDF: PDFView {
    override func buildMenu(with builder: any UIMenuBuilder) {
        super.buildMenu(with: builder)
        if builder.system == .context { builder.replaceChildren(ofMenu: .root) { _ in [] } }
    }
}

/// The line beneath words you've asked about.
private final class Stroke: PDFAnnotation {
    var ink = CGColor(gray: 0, alpha: 1)
    override func draw(with kind: PDFDisplayBox, in cg: CGContext) {
        cg.saveGState()
        // PDFKit counts from the corner of what it shows, and the margins are cut off.
        if let corner = page?.bounds(for: kind).origin { cg.translateBy(x: -corner.x, y: -corner.y) }
        cg.setFillColor(ink); cg.fill(CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: 0.8))
        cg.restoreGState()
    }
}

/// LaTeX draws a coloured box round every link. The link is still there without it.
private final class Quiet: PDFAnnotation { override func draw(with _: PDFDisplayBox, in _: CGContext) {} }

/// PDFs keep their own layout, printed on the same paper.
final class PDFPages: NSObject, Pages, UIGestureRecognizerDelegate, PDFDocumentDelegate {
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
    /// The same paper as text. Everything the rest of Folio knows about it, it knows by its place there.
    private let paired: Bool
    /// A comic is a picture. It keeps its own white and black, is never turned into a negative, and has nothing pale around it at night.
    private let comic: Bool
    private var twin: Twin?, parts: [String] = []
    private var asked: (Look, Sheet)?, goal: Int?
    var follow: ((Int, Int, Int, CGPoint) async -> Bool)?
    /// How many pages the file has, and the empty one that keeps an odd last page on its own side of the fold.
    let count: Int

    init(_ reader: Reader, twin: Bool = false) {
        self.reader = reader; paired = twin; comic = reader.item.comic == true
        let document = PDFDocument(url: Original.file(reader.item))
        count = document?.pageCount ?? 0
        super.init()
        document?.delegate = self
        if reader.item.shelf == .papers { document.map { Original.trim($0, of: reader.item) } }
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
        // All of the screen, not only as much of it as the pages take up.
        view.page.addGestureRecognizer(tap)
        if comic {
            pdf.interpolationQuality = .high
            let twice = UITapGestureRecognizer(target: self, action: #selector(closer)); twice.numberOfTapsRequired = 2; twice.delegate = self
            view.page.addGestureRecognizer(twice); tap.require(toFail: twice)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(choosing), name: .PDFViewSelectionChanged, object: pdf)
        NotificationCenter.default.addObserver(self, selector: #selector(changed), name: .PDFViewPageChanged, object: pdf)
    }

    nonisolated func `class`(forAnnotationType kind: String) -> AnyClass { kind == "Link" ? Quiet.self : PDFAnnotation.self }

    /// Tied to its text, the page knows where in the paper it is.
    func tie(to text: [String]) async {
        guard let reader else { return }
        let item = reader.item
        let made = await Task.detached(priority: .userInitiated) {
            // Cut like the one on the screen: PDFKit counts a page's letters by what's left of it.
            let doc = PDFDocument(url: Original.file(item))
            doc.map { Original.trim($0, of: item) }
            return Twin(text: text, pages: (0..<(doc?.pageCount ?? 0)).map { doc?.page(at: $0)?.string ?? "" })
        }.value
        guard made.heads.count == count else { return }
        (twin, parts) = (made, text)
        if let asked, !placed { arrange(asked.0, asked.1) } else if placed, reader.original { paint(reader.item.marks); moved(reflow: true, again: true) }
    }
    /// You've unfolded the phone: this is the page you were on.
    func come() { if let place = reader?.item.place { goal = twin?.page(of: place) } }
    func page(of place: Item.Place) -> Int? { twin?.page(of: place) }

    private func twice(_ g: UIGestureRecognizer) -> Bool { (g as? UITapGestureRecognizer)?.numberOfTapsRequired == 2 }
    // PDFKit has a double touch of its own, which would put a comic straight back.
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { !(twice(g) && twice(other)) }
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { twice(g) && twice(other) }

    /// Closer to a panel, and back to the page. PDFKit's own scale is undone by its page controller, so it's done as a pinch does it.
    @objc private func closer(_ g: UITapGestureRecognizer) {
        guard let lens else { return }
        if close { return lens.setZoomScale(pdf.scaleFactorForSizeToFit, animated: true) }
        let at = g.location(in: lens.delegate?.viewForZooming?(in: lens) ?? lens), k = pdf.scaleFactorForSizeToFit * 2.4, w = lens.bounds.width / k, h = lens.bounds.height / k
        lens.zoom(to: CGRect(x: at.x - w / 2, y: at.y - h / 2, width: w, height: h), animated: true)
    }
    private var lens: UIScrollView? {
        var view = pdf.hitTest(CGPoint(x: pdf.bounds.midX, y: pdf.bounds.midY), with: nil)
        while let v = view, v !== pdf { if let s = v as? UIScrollView, s.maximumZoomScale > s.minimumZoomScale { return s }; view = v.superview }
        return nil
    }
    private var close: Bool { lens.map { $0.zoomScale > pdf.scaleFactorForSizeToFit * 1.05 } ?? false }

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        guard let reader, pdf.currentSelection == nil else { return }
        let p = g.location(in: pdf), x = p.x / pdf.bounds.width
        // The very top is for the controls, whatever is printed there.
        if p.y + pdf.frame.minY < 50 { return reader.touched() }
        // Close to a panel, a touch isn't a turn of the page.
        let close = comic && self.close
        if let page = pdf.page(for: p, nearest: false), let hit = page.annotation(at: pdf.convert(p, to: page)), let id = hit.userName, reader.item.marks.contains(where: { $0.id == id }) { return reader.pick(id, at: pdf.convert(hit.bounds, from: page)) }
        if paired, !reader.chrome, reader.held == nil, let page = pdf.page(for: p, nearest: false), let link = link(at: pdf.convert(p, to: page), on: page) { return open(link, on: page, at: p) }
        if let page = pdf.page(for: p, nearest: false), let doc = pdf.document {
            let at = page.characterIndex(at: pdf.convert(p, to: page))
            if at != NSNotFound, let name = reader.whisper.name(at: at, in: doc.index(for: page)), let s = selection(name.section, name.start, name.end) {
                let spot = pdf.convert(s.bounds(for: page), from: page)
                if spot.insetBy(dx: -3, dy: -2).contains(p) { return reader.meet(name, at: spot) }
            }
        }
        if paired, !reader.chrome, reader.held == nil, let page = pdf.page(for: p, nearest: false), let (thing, area) = thing(at: pdf.convert(p, to: page), on: page) { return show(thing, area, on: page) }
        if close || reader.chrome || reader.held != nil || p.y < pdf.bounds.height * 0.15 { reader.touched() }
        else if x > 0.27, !pdf.canGoToNextPage { reader.finished() }
        else { Task { await turn(x > (sheet.pages == 2 ? 0.2 : 0.27)) } }
    }
    /// PDFKit would go straight to where a link leads, with no way back. So the links are kept here, and taken off the page.
    private var links: [Int: [(box: CGRect, to: PDFDestination?, url: URL?)]] = [:]
    private func unlink(_ n: Int) {
        guard paired, links[n] == nil, let page = pdf.document?.page(at: n) else { return }
        let all = page.annotations.filter { $0.type == "Link" }
        links[n] = all.map { ($0.bounds, $0.destination ?? ($0.action as? PDFActionGoTo)?.destination, $0.url ?? ($0.action as? PDFActionURL)?.url) }
        all.forEach(page.removeAnnotation)
    }
    /// The one under your finger. They're small, "55" and no more, and a finger isn't.
    private func link(at p: CGPoint, on page: PDFPage) -> (box: CGRect, to: PDFDestination?, url: URL?)? {
        func off(_ b: CGRect) -> CGFloat { hypot(max(b.minX - p.x, 0, p.x - b.maxX), max(b.minY - p.y, 0, p.y - b.maxY) * 1.6) }
        let near = pdf.document.flatMap { links[$0.index(for: page)] }?.min { off($0.box) < off($1.box) }
        return near.flatMap { off($0.box) * pdf.scaleFactor < 13 ? $0 : nil }
    }
    // MARK: Figures, tables and equations

    var seek: ((Int) async -> [WebPages.Thing])?
    private var things: [Int: [WebPages.Thing]] = [:], wanted: Set<Int> = []
    /// The ones on this page and the next are looked up before you can touch them.
    private func gather(_ pages: Range<Int>) {
        guard let twin, let seek else { return }
        for part in Set(pages.filter { (0..<count).contains($0) }.flatMap { twin.onPage($0).map { Int($0.part) } }) where wanted.insert(part).inserted { Task { things[part] = await seek(part) } }
    }
    /// What's under your finger, and the piece of the page it takes up.
    private func thing(at p: CGPoint, on page: PDFPage) -> (WebPages.Thing, CGRect)? {
        guard let twin, let n = pdf.document?.index(for: page) else { return nil }
        let words = twin.onPage(n), crop = page.bounds(for: .cropBox)
        func box(_ range: Range<Int>, _ part: Int) -> CGRect? {
            guard let r = twin.page(part, range.lowerBound, range.upperBound), r.page == n, r.to > r.at, let b = page.selection(for: NSRange(location: r.at, length: r.to - r.at))?.bounds(for: page), b.width > 4 else { return nil }
            return b
        }
        let all = Set(words.map { Int($0.part) }).flatMap { things[$0] ?? [] }
        let captions = all.compactMap { t in t.caption.flatMap { box($0, t.words.section) } }
        // Of a picture only the caption is text. It takes up what's above that, as far as the lines of the paper itself, and shares a
        // row with any other beside it.
        for t in all {
            guard var area = t.picture ? t.caption.flatMap({ box($0, t.words.section) }) : box(t.words.start..<t.words.end, t.words.section) else { continue }
            if t.picture {
                let caption = area, beside = captions.filter { $0 != caption && abs($0.maxY - caption.maxY) < 14 && ($0.minX > caption.midX || $0.maxX < caption.midX) }
                let left = beside.filter { $0.midX < caption.midX }.map { ($0.maxX + caption.minX) / 2 }.max() ?? (caption.width > crop.width * 0.55 || abs(caption.midX - crop.midX) < 30 ? crop.minX + 8 : caption.midX > crop.midX ? crop.midX : crop.minX + 8)
                let right = beside.filter { $0.midX > caption.midX }.map { ($0.minX + caption.maxX) / 2 }.min() ?? (caption.width > crop.width * 0.55 || abs(caption.midX - crop.midX) < 30 ? crop.maxX - 8 : caption.midX < crop.midX ? crop.midX : crop.maxX - 8)
                let lines = words.filter { $0.flows && !(Int($0.part) == t.words.section && t.words.start..<t.words.end ~= Int($0.start)) }.compactMap { page.selection(for: NSRange(location: Int($0.at), length: Int($0.to - $0.at)))?.bounds(for: page) }
                let roof = lines.filter { $0.minY > caption.maxY + 20 && $0.midX > left && $0.midX < right }.map(\.minY).min() ?? crop.maxY
                area = CGRect(x: left, y: caption.minY - 4, width: right - left, height: roof - caption.minY - 1).intersection(crop)
            } else if !t.figure {
                // An equation has its line to itself, from one side of the column to the other.
                let across = words.filter { $0.flows }.compactMap { page.selection(for: NSRange(location: Int($0.at), length: Int($0.to - $0.at)))?.bounds(for: page) }.count { $0.minX < crop.midX - 3 && $0.maxX > crop.midX + 3 }
                let column = across > 4 ? crop.insetBy(dx: 10, dy: 0) : CGRect(x: area.midX < crop.midX ? crop.minX + 10 : crop.midX + 2, y: 0, width: crop.width / 2 - 12, height: 1)
                area = CGRect(x: column.minX, y: area.minY - 2, width: column.width, height: area.height + 4).intersection(crop)
            } else { area = area.insetBy(dx: -6, dy: -5).intersection(crop) }
            if area.contains(p) { return (t, area) }
        }
        return nil
    }
    /// Lifted off the page as it's printed there, sharp enough to look at closely, and for the brain to read.
    private func show(_ t: WebPages.Thing, _ area: CGRect, on page: PDFPage) {
        guard let reader else { return }
        let spot = pdf.convert(area, from: page), name = "\(t.figure ? "figure" : "formula")-\(t.words.section)-\(t.words.start).png", file = reader.item.files.appending(path: name)
        let scale = min(4, 2600 / max(area.width, area.height)), how = UIGraphicsImageRendererFormat()
        how.scale = 1; how.opaque = true
        let made = UIGraphicsImageRenderer(size: CGSize(width: area.width * scale, height: area.height * scale), format: how).image { c in
            UIColor.white.setFill(); c.fill(CGRect(x: 0, y: 0, width: area.width * scale, height: area.height * scale))
            c.cgContext.translateBy(x: 0, y: area.height * scale); c.cgContext.scaleBy(x: scale, y: -scale); c.cgContext.translateBy(x: -area.minX, y: -area.minY)
            page.pageRef.map(c.cgContext.drawPDFPage)
        }
        guard (try? made.pngData()?.write(to: file)) != nil else { return }
        reader.picture = .init(id: file, from: spot, words: t.words, about: t.about, source: URL(string: "folio://app/item/\(reader.item.id)/\(name)"))
    }

    private func open(_ link: (box: CGRect, to: PDFDestination?, url: URL?), on page: PDFPage, at p: CGPoint) {
        guard let reader, let doc = pdf.document else { return }
        if let url = link.url { UIApplication.shared.open(url); return }
        Task {
            if let words = page.selection(for: link.box), words.numberOfTextRanges(on: page) > 0 {
                let r = words.range(at: 0, on: page)
                if r.location != NSNotFound, let there = twin?.text(doc.index(for: page), r.location, r.upperBound), await follow?(there.part, there.start, there.end, p) == true { return }
            }
            guard let to = link.to?.page else { return }
            reader.leap { self.pdf.go(to: to); await Task { self.moved() }.value }
        }
    }

    // PDFKit announces a turn before its page controller updates currentPage.
    @objc private func changed() { Task { moved() } }
    private func moved(reflow: Bool = false, again: Bool = false) {
        guard placed else { return }
        // Links still work; they just lose the coloured boxes LaTeX draws around them.
        if !paired { for a in pdf.visiblePages.flatMap(\.annotations) where a.type == "Link" { let none = PDFBorder(); none.lineWidth = 0; a.border = none; a.color = .clear } }
        guard let reader, let page = pdf.currentPage, let doc = pdf.document else { return }
        let i = min(doc.index(for: page), count - 1)
        guard i >= 0, let n = doc.page(at: i)?.numberOfCharacters else { return }
        for k in (i - 2)...(i + 3) where (0..<count).contains(k) { unlink(k) }
        gather(i..<(i + sheet.pages + 1))
        // PDFKit can land on the right page. Keep that bookmark, but number the spread from the left.
        let first = i - i % sheet.pages
        guard paired else {
            guard reflow || reader.item.place.section != i || reader.up != sheet.pages || reader.cols != count else { return }
            reader.arrived(section: i, offset: 0, end: n, length: n, col: first, cols: count, up: sheet.pages, turned: turned, reflow: reflow)
            turned = false
            return
        }
        guard again || reflow || reader.item.leaf != i || reader.up != sheet.pages || reader.cols != count else { return }
        // Until the text is there, all that's known is the page.
        var place = reader.item.place, end = 0, length = 1
        if let twin {
            // The page you left the text on keeps the line you were at.
            if !(reflow && (twin.page(of: place) == i || twin.page(of: place) == first)) { place = twin.heads[i] }
            let next = first + sheet.pages < count ? twin.heads[first + sheet.pages] : Item.Place(section: parts.count)
            length = parts.indices.contains(place.section) ? parts[place.section].utf16.count : 1
            end = next.section == place.section ? max(next.offset, place.offset) : length
        }
        reader.arrived(section: place.section, offset: place.offset, end: end, length: length, col: first, cols: count, up: sheet.pages, turned: turned, reflow: reflow, leaf: i)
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
        guard paired else { return Passage(section: i, start: r.location, end: last.upperBound, text: text) }
        guard let there = twin?.text(i, r.location, last.upperBound), there.end > there.start else { return nil }
        // As it reads in the text, where a formula can be read out.
        return Passage(section: there.part, start: there.start, end: there.end, text: said(there.part, there.start, there.end))
    }
    private func said(_ part: Int, _ start: Int, _ end: Int) -> String {
        guard parts.indices.contains(part) else { return "" }
        let all = parts[part] as NSString, from = max(0, min(start, all.length)), to = max(from, min(end, all.length))
        return all.substring(with: NSRange(location: from, length: to - from))
    }
    func greet(_: [[Names.Spot]]) {}

    func arrange(_ look: Look, _ sheet: Sheet) {
        asked = (look, sheet)
        // Opened somewhere in the middle, it can't know its page before it's tied to its text. A moment later it can.
        if paired, !placed, twin == nil, reader?.item.leaf == nil, reader?.item.place != .init() { return }
        let new = (self.look.stock, self.look.warmth) != (look.stock, look.warmth) || !placed
        self.look = look
        view.page.backgroundColor = desk(look)
        pdf.frame = trimmed ? CGRect(x: 0, y: 24, width: sheet.screen.width, height: sheet.screen.height - 24 - max(sheet.bottom - 10, 24)) : view.page.bounds
        pdf.tintColor = UIColor(look.pick.color)
        tint.backgroundColor = UIColor((comic ? own.paper : look.night ? look.ink : look.paper).color)
        lift.backgroundColor = UIColor(look.paper.color)
        negative.isHidden = !look.night || comic; lift.isHidden = !look.night || comic
        pdf.overrideUserInterfaceStyle = .light
        if new { blank(pdf); reader.map { paint($0.item.marks) } }
        if let goal, placed, self.sheet.screen == sheet.screen, let page = pdf.document?.page(at: goal) { self.goal = nil; pdf.go(to: page) }
        guard !placed || self.sheet.screen != sheet.screen || self.sheet.pages != sheet.pages else {
            // Folded and opened again, nothing about it has changed but that it's seen.
            if view.page.alpha == 0 { Task { moved(reflow: true); await reader?.settled(on: sheet.screen) } }
            return
        }
        // The page controller goes away on a fold. The words belong to the document.
        let chosen = flashing ? nil : pdf.currentSelection?.copy() as? PDFSelection
        if chosen != nil { pdf.clearSelection() }
        defer {
            pdf.layoutIfNeeded(); blank(pdf)
            if let chosen {
                pdf.setCurrentSelection(chosen, animate: false)
                // PDFKit restores the range without its handles. Show which words the bar acts on.
                picked = draw(chosen, ink: look.select)
            }
            Task { await reader?.settled(on: sheet.screen) }
        }
        guard !placed || self.sheet.pages != sheet.pages, let doc = pdf.document, count > 0 else { return self.sheet = sheet }
        let current = (chosen?.pages.first ?? pdf.currentPage).map { doc.index(for: $0) }
        let index = goal ?? (placed ? current : paired ? reader?.item.leaf ?? reader.flatMap { twin?.page(of: $0.item.place) } : reader?.item.place.section)
        goal = nil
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
        blank(pdf)
        doc.page(at: min(count - 1, max(0, index ?? 0))).map(pdf.go(to:))
        placed = true
        moved(reflow: true)
    }
    private func desk(_ look: Look) -> UIColor { comic && look.night ? .black : .white }
    /// The light a comic is seen in: its own white under your lamp, and less of it at night.
    private var own: (paper: Look.RGB, look: Look) {
        var day = look
        if day.night { day.stock = .white }
        return (Look.RGB(look.night ? 0xC4C4C4 : 0xFFFFFF).lit(look.warmth), day)
    }
    /// PDFKit puts a grey desk under its pages each time it lays them out anew.
    private func blank(_ view: UIView) {
        pdf.backgroundColor = desk(look)
        for v in view.subviews where !(String(describing: type(of: v)).contains("PDFPageView")) { if v is UIScrollView || v.backgroundColor != nil { v.backgroundColor = desk(look) }; blank(v) }
    }
    private func selection(_ section: Int, _ start: Int, _ end: Int) -> PDFSelection? {
        guard paired else { return words(section, start, end) }
        return twin?.page(section, start, end).flatMap { words($0.page, $0.at, $0.to) }
    }
    private func words(_ page: Int, _ start: Int, _ end: Int) -> PDFSelection? {
        guard (0..<count).contains(page), let page = pdf.document?.page(at: page),
              start >= 0, start < end, end <= page.numberOfCharacters else { return nil }
        return page.selection(for: NSRange(location: start, length: end - start))
    }
    func turn(_ forward: Bool) async { turned = true; forward ? pdf.goToNextPage(nil) : pdf.goToPreviousPage(nil) }
    func go(_ section: Int, _ offset: Int) async {
        let there = paired ? twin?.page(of: .init(section: section, offset: offset)) ?? -1 : section
        guard (0..<count).contains(there), let page = pdf.document?.page(at: there) else { return }
        pdf.go(to: page)
        // You've arrived once the place says so, or the way back is never offered.
        await Task { moved() }.value
    }
    func go(_ heading: Item.Heading) async { await go(heading.section, 0) }
    func flash(_ p: Passage) async {
        let s = selection(p.section, p.start, p.end)
        // A figure stands wherever there was room for it, and not always where the text comes to it.
        if paired, let page = s?.pages.first { pdf.go(to: page); await Task { moved() }.value } else { await go(p.section, p.start) }
        guard let s else { return }
        flashing = true
        pdf.setCurrentSelection(s, animate: true)
        try? await Task.sleep(for: .seconds(1))
        pdf.clearSelection(); flashing = false
    }
    private func draw(_ m: Item.Mark) -> [PDFAnnotation] {
        guard let s = selection(m.section, m.start, m.end) else { return [] }
        return draw(s, ink: m.shade.map { comic ? own.look.marker($0, on: own.paper) : look.marker($0) } ?? (comic ? own.look : look).faint, id: m.id, line: m.shade == nil)
    }
    private func draw(_ s: PDFSelection, ink: Look.RGB, id: String? = nil, line: Bool = false) -> [PDFAnnotation] {
        guard let page = s.pages.first else { return [] }
        // One even stroke to a line. A formula comes in many small pieces, each as tall as what's in it.
        var rows: [CGRect] = []
        for box in s.selectionsByLine().map({ $0.bounds(for: page) }) where box.width > 0.5 {
            if let k = rows.firstIndex(where: { min($0.maxY, box.maxY) - max($0.minY, box.minY) > 0.4 * min($0.height, box.height) && box.minX - $0.maxX < 40 && $0.minX - box.maxX < 40 }) { rows[k] = rows[k].union(box) } else { rows.append(box) }
        }
        let tall = (rows.map(\.height).min() ?? 11).clamped(9, 13)
        return rows.map { row in
            let box = row.height > tall * 1.5 ? row.insetBy(dx: -1, dy: 0) : CGRect(x: row.minX - 1, y: row.midY - tall / 2 - 0.5, width: row.width + 2, height: tall + 1)
            let a: PDFAnnotation
            if line {
                let under = Stroke(bounds: box, forType: .stamp, withProperties: nil)
                under.ink = self.under(ink); a = under
            } else {
                // PDFKit's own marker, which it draws into the page and not over it, so the words stay as sharp as they were.
                a = PDFAnnotation(bounds: box, forType: .highlight, withProperties: nil)
                a.color = UIColor(cgColor: self.under(ink))
                a.quadrilateralPoints = [CGPoint(x: 0, y: box.height), CGPoint(x: box.width, y: box.height), .zero, CGPoint(x: box.width, y: 0)].map { NSValue(cgPoint: $0) }
            }
            a.userName = id
            page.addAnnotation(a)
            return a
        }
    }
    /// The colour that will look like this one, once the sheets of light above the page have had their say.
    private func under(_ c: Look.RGB) -> CGColor {
        let night = look.night && !comic, over = comic ? own.paper : night ? look.ink : look.paper, under = night ? look.paper : .init(r: 0, g: 0, b: 0)
        func ink(_ want: Double, _ tint: Double, _ base: Double) -> Double { let v = min(1, max(0, (want - base) / (255 - base) * 255 / tint)); return night ? 1 - v : v }
        return CGColor(red: ink(c.r, over.r, under.r), green: ink(c.g, over.g, under.g), blue: ink(c.b, over.b, under.b), alpha: 1)
    }
    func hold(_: Bool) {}
    private lazy var trimmed = reader?.item.shelf == .papers
    func paint(_ marks: [Item.Mark]) {
        drawn.forEach { $0.page?.removeAnnotation($0) }
        drawn = marks.flatMap(draw)
    }
    func visible() async -> (section: Int, offset: Int, text: String) {
        if paired, let twin, let i = reader?.item.leaf {
            // In the words of the text, which has its formulas in full.
            let first = i - i % sheet.pages, head = twin.heads[first], next = first + sheet.pages < count ? twin.heads[first + sheet.pages] : Item.Place(section: parts.count)
            return (head.section, head.offset, said(head.section, head.offset, next.section == head.section ? next.offset : .max))
        }
        let pages = pdf.visiblePages
        return (pages.first.flatMap { pdf.document?.index(for: $0) } ?? 0, 0, pages.compactMap(\.string).joined(separator: "\n"))
    }
    func sight() async -> Data? {
        guard comic, let doc = pdf.document, let page = pdf.currentPage else { return nil }
        let i = doc.index(for: page), first = i - i % sheet.pages, pages = (first..<min(count, first + sheet.pages)).compactMap(doc.page)
        guard !pages.isEmpty else { return nil }
        // Big enough for the smallest lettering.
        let tall = 1500.0
        let sizes = pages.map { let b = $0.bounds(for: .cropBox); return CGSize(width: b.width / b.height * tall, height: tall) }, how = UIGraphicsImageRendererFormat()
        how.scale = 1; how.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: sizes.reduce(0) { $0 + $1.width }, height: tall), format: how).jpegData(withCompressionQuality: 0.5) { c in
            UIColor.white.setFill(); c.fill(CGRect(x: 0, y: 0, width: 9999, height: tall))
            var x = 0.0
            for (page, size) in zip(pages, sizes) {
                let box = page.bounds(for: .cropBox), k = tall / box.height
                c.cgContext.saveGState(); c.cgContext.translateBy(x: x, y: tall); c.cgContext.scaleBy(x: k, y: -k); c.cgContext.translateBy(x: -box.minX, y: -box.minY)
                page.pageRef.map(c.cgContext.drawPDFPage); c.cgContext.restoreGState()
                x += size.width
            }
        }
    }
    func box(_ p: Passage) async -> CGRect? {
        guard let s = selection(p.section, p.start, p.end), let page = s.pages.first, pdf.visiblePages.contains(page) else { return nil }
        return pdf.convert(s.bounds(for: page), from: page)
    }
}

private extension CGFloat { func clamped(_ low: CGFloat, _ high: CGFloat) -> CGFloat { Swift.min(high, Swift.max(low, self)) } }
