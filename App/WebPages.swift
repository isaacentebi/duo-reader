import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// The page. Choosing words brings up our own bar, not the system's bubble, which hides the lines you're reading.
final class PageView: WKWebView {
    override func buildMenu(with builder: any UIMenuBuilder) {
        super.buildMenu(with: builder)
        if builder.system == .context { builder.replaceChildren(ofMenu: .root) { _ in [] } }
    }
}

final class WebPages: NSObject, Pages, WKScriptMessageHandler, UIScrollViewDelegate {
    private weak var reader: Reader?
    private let web: WKWebView
    private let ear: Ear
    let view = Stand()
    private var look = Look(), sheet = Sheet()
    private var opened = false

    /// There is one web view, for every book: starting one and loading the type takes a third of a second, and each is a
    /// whole process. Between books it's given a clean page.
    private static let one = make()
    private static var used = false
    static func warm() { _ = one }
    static func rest() {
        guard used else { return }
        used = false
        one.0.scrollView.delegate = nil
        one.1.pages?.stopTurn()
        one.1.pages = nil
        one.1.clean(one.0)
    }
    fileprivate static func setup(_ ear: any WKScriptMessageHandler) -> WKWebViewConfiguration {
        let setup = WKWebViewConfiguration()
        setup.setURLSchemeHandler(Shelf(), forURLScheme: "folio")
        setup.userContentController.add(ear, name: "folio")
        setup.userContentController.addScriptMessageHandler(Hyphenator(), contentWorld: .page, name: "hyphens")
        return setup
    }
    private static func make() -> (WKWebView, Ear) {
        let ear = Ear(), setup = setup(ear)
        let web = PageView(frame: CGRect(x: 0, y: 0, width: 951, height: 669), configuration: setup)
        // The iPhone's own scrolling: the real page under the finger, at the full speed of the glass. Only the landing is ours.
        web.scrollView.delaysContentTouches = false       // a finger on a word is felt at once (and UIKit crashes on the outer screen without it)
        web.scrollView.showsHorizontalScrollIndicator = false; web.scrollView.showsVerticalScrollIndicator = false
        web.scrollView.bounces = false; web.scrollView.scrollsToTop = false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.allowsLinkPreview = false
        #if DEBUG
        web.isInspectable = true
        #endif
        web.navigationDelegate = ear
        ear.clean(web)
        return (web, ear)
    }

    init(_ reader: Reader) {
        self.reader = reader
        Self.rest()
        Self.used = true
        (web, ear) = Self.one
        super.init()
        ear.pages = self
        web.frame = view.page.bounds
        web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.page.addSubview(web)
        web.scrollView.delegate = self
        #if DEBUG
        // Try things on the live page: write JavaScript to tmp/try.js in the app's container, read tmp/try.out.
        Task { [weak self] in
            let ask = URL.temporaryDirectory.appending(path: "try.js"), out = URL.temporaryDirectory.appending(path: "try.out")
            while self != nil {
                if let self, self.view.window != nil, let code = try? String(contentsOf: ask, encoding: .utf8) {
                    try? FileManager.default.removeItem(at: ask)
                    do { try "\(try await self.web.callAsyncJavaScript(code, arguments: [:], in: nil, contentWorld: .page) ?? "nil")".write(to: out, atomically: true, encoding: .utf8) }
                    catch { try? "\(error)".write(to: out, atomically: true, encoding: .utf8) }
                }
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
        #endif
    }

    // MARK: Turning a page by hand

    /// The first and last screens on the strip you can get to.
    private var strip = 0.0...0.0
    private var screen = 0
    private var choosing = false
    private var dragWidth = 0.0, goal = 0.0, speed = 0.0, start = 0.0, caught = 0.0
    private var gliding: CADisplayLink?, released = 0.0, origin = 0.0

    private func stopTurn() {
        gliding?.invalidate()
        gliding = nil
        dragWidth = 0
    }

    func scrollViewWillBeginDragging(_ scroll: UIScrollView) {
        // Caught while it was landing, the next swipe goes on from the page it was landing on.
        let landing = gliding != nil && dragWidth == scroll.bounds.width ? goal : scroll.contentOffset.x
        stopTurn()
        guard opened, scroll.bounds.width > 0 else { return }
        dragWidth = scroll.bounds.width
        start = (landing / dragWidth).rounded()
        caught = scroll.contentOffset.x / dragWidth
        screen = Int(exactly: start) ?? screen
        goal = start * dragWidth
        speed = 0
        guard let reader, reader.held != nil || reader.chosen != nil else { return }
        if reader.chosen != nil { Task { await js("getSelection().removeAllRanges()") } }
        withAnimation(Motion.touch) { reader.held = nil; reader.chosen = nil }
    }
    func scrollViewDidScroll(_ scroll: UIScrollView) {
        let wide = scroll.bounds.width
        // A finger choosing words near the edge sets WebKit scrolling, towards the ones it thinks you're reaching for. The
        // page keeps still, here and in WebKit's own idea of where it is.
        if choosing, dragWidth == 0, wide > 0 {
            let still = CGPoint(x: (scroll.contentOffset.x / wide).rounded() * wide, y: 0)
            if scroll.contentOffset != still { scroll.contentOffset = still; Task { await js("scrollTo(x, 0)", ["x": still.x]) } }
        }
        // WebKit also scrolls when it places a chapter or changes screen size. Only a finger can turn a page here.
        guard dragWidth > 0, wide == dragWidth, opened else { return }
        // The book has a beginning and an end, and the page won't go past either.
        let x = min(strip.upperBound * wide, max(strip.lowerBound * wide, scroll.contentOffset.x))
        if x != scroll.contentOffset.x || scroll.contentOffset.y != 0 { scroll.contentOffset = CGPoint(x: x, y: 0) }
        guard let now = Int(exactly: (x / wide).rounded()), now != screen else { return }
        screen = now
        Feel.land()
        web.callAsyncJavaScript("F.at(k)", arguments: ["k": now], in: nil, in: .page, completionHandler: nil)
    }
    /// Let go and the page goes where it was heading, at the speed it was going, and is there in a fifth of a second. (The
    /// system's own paging takes half of one.)
    func scrollViewWillEndDragging(_ scroll: UIScrollView, withVelocity v: CGPoint, targetContentOffset end: UnsafeMutablePointer<CGPoint>) {
        guard dragWidth > 0, dragWidth == scroll.bounds.width else { return }
        let wide = dragWidth, x = scroll.contentOffset.x / wide
        // One page on or back from where you were, going by which way the finger went. Turning round half-way calls it off.
        let gone = x - caught, to = abs(v.x) < 0.15 ? (start + gone).rounded() : v.x > 0 ? (gone > 0 ? start + 1 : start) : (gone < 0 ? start - 1 : start)
        goal = min(strip.upperBound, max(strip.lowerBound, min(start + 1, max(start - 1, to)))) * wide
        // A fast flick near the landing mustn't carry the page past its destination and then pull it back.
        let distance = goal - scroll.contentOffset.x
        speed = distance * v.x > 0 ? copysign(min(abs(v.x * 1000), 27 * abs(distance)), distance) : 0
        end.pointee = scroll.contentOffset
    }
    func scrollViewDidEndDragging(_ scroll: UIScrollView, willDecelerate _: Bool) {
        guard dragWidth > 0, dragWidth == scroll.bounds.width else { return stopTurn() }
        scroll.setContentOffset(scroll.contentOffset, animated: false)
        origin = scroll.contentOffset.x
        released = CACurrentMediaTime()
        pulled(scroll)
        guard goal != origin else { return stopTurn() }
        gliding = CADisplayLink(target: self, selector: #selector(glide))
        gliding?.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        gliding?.add(to: .main, forMode: .common)
    }
    @objc private func glide(_ link: CADisplayLink) {
        guard link === gliding, ear.pages === self, web.scrollView.bounds.width == dragWidth else { return stopTurn() }
        // Solve from the release, never from the last pixel-rounded position.
        let t = max(0, link.targetTimestamp - released), away = origin - goal
        let next = (away + (speed + 27 * away) * t) * exp(-27 * t)
        let landed = abs(next) < 0.4
        web.scrollView.contentOffset.x = landed ? goal : goal + next
        if landed { stopTurn() }
    }
    /// Pulling on at the last page finishes the book.
    private func pulled(_ scroll: UIScrollView) {
        guard scroll.contentOffset.x >= strip.upperBound * scroll.bounds.width - 1, scroll.panGestureRecognizer.translation(in: scroll).x < -60, let reader, reader.item.place.section == reader.item.spine.count - 1 else { return }
        reader.finished()
    }

    // MARK: Talking to the page

    @discardableResult private func js(_ body: String, _ arguments: [String: Any] = [:]) async -> Any? {
        guard ear.pages === self else { return nil }        // another book is open now
        do { return try await web.callAsyncJavaScript(body, arguments: arguments, in: nil, contentWorld: .page) }
        catch { print("page:", error); return nil }
    }

    private final class Ear: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        weak var pages: WebPages?
        var loaded = false
        func clean(_ web: WKWebView) {
            pages?.stopTurn()
            web.scrollView.isScrollEnabled = true
            pages?.reader?.unsettled()
            loaded = false; pages?.opened = false
            web.load(URLRequest(url: URL(string: "folio://app/reader.html")!))
        }
        /// iOS takes the page away when memory is short. It's set again where you were.
        func webViewWebContentProcessDidTerminate(_ web: WKWebView) { clean(web) }
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
            if (m.body as? [String: Any])?["type"] as? String == "ready" { loaded = true }
            if loaded { pages?.userContentController(c, didReceive: m) }
        }
    }

    func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let reader, let m = message.body as? [String: Any], let type = m["type"] as? String else { return }
        func n(_ k: String) -> Int { (m[k] as? NSNumber)?.intValue ?? 0 }
        func d(_ k: String) -> Double { (m[k] as? NSNumber)?.doubleValue ?? 0 }
        func s(_ k: String) -> String { m[k] as? String ?? "" }
        switch type {
        case "ready": Task { await openIfReady() }
        case "strip":
            let from = d("from"), to = d("to")
            if from.isFinite, to.isFinite, from <= to { strip = from...to }
        case "page": if resting { return }
            reader.arrived(section: n("section"), offset: n("offset"), end: n("end"), length: n("length"), col: n("col"), cols: n("cols"), up: n("up"), opens: m["opens"] as? Bool ?? false, turned: m["turned"] as? Bool ?? false, reflow: m["reflow"] as? Bool ?? false)
        case "tap": reader.touched()
        case "end": reader.finished()
        case "note": reader.note = .init(text: s("text"), href: s("href"), at: CGPoint(x: d("x"), y: d("y")), paper: Citation(s("title"), s("text"), s("link")))
        case "jump": let to = s("href"); reader.leap { await reader.pages.follow(to) }
        case "link": if let url = URL(string: s("url")) { UIApplication.shared.open(url) }
        case "object":
            // From the closer look at a formula or a table.
            let words = Passage(section: n("section"), start: n("start"), end: n("end"), text: s("text"))
            let spot = CGRect(x: d("x"), y: d("y"), width: d("w"), height: d("h"))
            guard s("to") == "idea" else { return reader.act(.explain, on: words, at: spot) }
            let about = s("about"), formula = m["formula"] as? Bool == true
            Task { reader.jot(words, at: spot, image: formula ? await clipping(spot, of: reader.item) : nil, paragraph: about) }
        case "image": if let url = URL(string: s("url")), let file = Shelf.file(for: url) { reader.picture = .init(id: file, from: CGRect(x: d("x"), y: d("y"), width: d("w"), height: d("h")), words: n("end") > 0 ? .init(section: n("section"), start: n("start"), end: n("end"), text: s("text")) : nil, source: url) }
        case "selecting":
            choosing = m["on"] as? Bool == true
            if reader.chosen != nil { withAnimation(Motion.touch) { reader.chosen = nil } }
        case "chosen": reader.choose(.init(section: n("section"), start: n("start"), end: n("end"), text: s("text")), at: CGRect(x: d("x"), y: d("y"), width: d("w"), height: d("h")))
        case "name": reader.meet(.init(section: n("section"), start: n("start"), end: n("end"), text: s("text")), at: CGRect(x: d("x"), y: d("y"), width: d("w"), height: d("h")))
        case "copy": UIPasteboard.general.string = s("text")
        case "mark": reader.pick(s("id"), at: CGRect(x: d("x"), y: d("y"), width: d("w"), height: d("h")))
        default: break
        }
    }

    /// A formula, cut out of the page as it's printed there. No letters on a line say it as well.
    private func clipping(_ spot: CGRect, of item: Item) async -> URL? {
        let how = WKSnapshotConfiguration(), name = "formula-\(UUID().uuidString.prefix(8)).png"
        how.rect = spot.insetBy(dx: -12, dy: -10).intersection(web.bounds)
        guard let png = try? await web.takeSnapshot(configuration: how).pngData(), (try? png.write(to: item.files.appending(path: name))) != nil else { return nil }
        return URL(string: "folio://app/item/\(item.id)/\(name)")
    }

    func take(as hue: Hue?) async -> Passage? {
        guard let r = await js("return F.selection(hue)", ["hue": hue?.rawValue ?? NSNull()]) as? [String: Any], let text = r["text"] as? String, !text.isEmpty else { return nil }
        func n(_ k: String) -> Int { (r[k] as? NSNumber)?.intValue ?? 0 }
        return Passage(section: n("section"), start: n("start"), end: n("end"), text: text)
    }

    // MARK: Pages

    func arrange(_ look: Look, _ sheet: Sheet) {
        guard ear.pages === self else { return }
        // Brightness belongs to the screen and changes nothing in the document.
        var look = look
        look.light = nil
        guard look != self.look || sheet != self.sheet || !opened else { return }
        stopTurn()
        if sheet.screen != self.sheet.screen { reader?.chosen = nil }
        (self.look, self.sheet) = (look, sheet)
        web.tintColor = UIColor(look.pick.color); web.backgroundColor = UIColor(look.paper.color)
        Task {
            guard opened else { return await openIfReady() }
            let focus = reader?.focus.map { ["section": $0.section, "start": $0.start, "end": $0.end] }
            await js("await F.look(look, focus)", ["look": style, "focus": focus ?? NSNull()])
            // Only the last word counts. A fold can bring several.
            guard (look, sheet) == (self.look, self.sheet) else { return }
            await reader?.settled(on: sheet.screen)
            await number()
        }
    }

    private var study: Study?
    /// Reads a new book through, and finds out how many pages each chapter takes in this setting, or remembers from last time.
    private func number() async {
        guard let reader, let shape = await js("return F.shape()") as? String else { return }
        study?.end(); study = nil
        let new = reader.text.isEmpty
        if reader.numbered(for: shape), !new { return }
        let mine = Study(in: view.page)
        study = mine
        defer { mine.end(); if study === mine { study = nil } }
        await mine.js("await F.study(book, look)", ["book": volume, "look": style])
        if new { await index { await mine.js($0, $1) } }
        let headings = Dictionary(grouping: reader.item.contents, by: \.section)
        let places = reader.item.spine.indices.map { headings[$0]?.map(\.offset) ?? [] }
        guard let found = await mine.js("return await F.count(places)", ["places": places]) as? [String: Any], study === mine, let cols = found["cols"] as? [Int], let at = found["at"] as? [[Int]] else { return }
        reader.number(.init(shape: shape, cols: cols, places: at))
    }
    private var volume: [String: Any] {
        guard let item = reader?.item else { return [:] }
        return Self.volume(item)
    }
    private static func volume(_ item: Item) -> [String: Any] {
        return ["base": "/item/\(item.id)/", "spine": item.spine.map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? $0 }, "web": item.kind != .book, "paper": item.shelf == .papers, "lang": item.language]
    }

    private var style: [String: Any] {
        let line = (look.size * look.lead).rounded(), rows = (sheet.height / line).rounded(.down), face = look.face
        return ["night": look.night, "pages": sheet.pages, "even": look.justify, "complete": face.complete, "vars": [
            "--paper": look.paper.css, "--ink": look.ink.css, "--faint": look.faint.css, "--hair": look.hair.css, "--select": look.select.css,
            "--size": "\(look.size * face.scale)px", "--line": "\(line)px", "--font": look.face.css, "--align": look.justify ? "justify" : "left", "--wrap": look.justify ? "wrap" : "pretty",
            // Faces with one weight get a hair more ink around each letter instead, as e-ink does.
            "--weight": "\(Int(face.weight(look.boldness, night: look.night) ?? 400))", "--stroke": face.light == nil ? "\(look.boldness * 0.03)" : "0", "--optical": "\(look.size * 0.6)",
            "--l": "\(sheet.left)px", "--w": "\(sheet.width)px", "--gap": "\(sheet.gap)px", "--top": "\(sheet.top + ((sheet.height - rows * line) / 2).rounded())px", "--h": "\(rows * line)px",
        ].merging(Hue.allCases.map { ("--\($0.rawValue)", look.marker($0).css) }) { $1 }]
    }

    /// Something else is showing the pages. This has the words.
    private var resting = false
    func rest() { resting = true; stopTurn(); study?.end(); study = nil }
    func wake() {
        resting = false; sheet = Sheet()
        guard opened, let place = reader?.item.place else { return }
        Task { await js("F.stand(s, o)", ["s": place.section, "o": place.offset]) }
    }
    /// The words alone, for when the page isn't shown.
    func read() async {
        for _ in 0..<200 where !ear.loaded { try? await Task.sleep(for: .milliseconds(25)) }
        guard resting, let reader else { return }
        await divide()
        await reader.loaded()
        guard reader.text.isEmpty else { return }
        await js("F.take(book)", ["book": volume])
        await index { await self.js($0, $1) }
    }
    /// A link on the authors' page, which is the same link here.
    func touch(_ section: Int, _ start: Int, _ end: Int, _ at: CGPoint) async -> Bool {
        await js("return await F.touch(b, s, a, e, x, y)", ["b": volume, "s": section, "a": start, "e": end, "x": at.x, "y": at.y]) as? Bool ?? false
    }
    /// A figure, a table or an equation, and where it stands in the text. `picture` if it has no words of its own but its caption.
    struct Thing { let words: Passage, about: String, caption: Range<Int>?, figure, picture: Bool }
    func things(in section: Int) async -> [Thing] {
        guard let all = await js("return await F.things(b, s)", ["b": volume, "s": section]) as? [[String: Any]] else { return [] }
        return all.compactMap { t in
            func n(_ k: String) -> Int { (t[k] as? NSNumber)?.intValue ?? 0 }
            guard n("end") > n("start") else { return nil }
            return Thing(words: .init(section: section, start: n("start"), end: n("end"), text: t["text"] as? String ?? ""), about: t["about"] as? String ?? "",
                         caption: n("from") >= 0 && n("to") > n("from") ? n("from")..<n("to") : nil, figure: t["figure"] as? Bool ?? false, picture: t["picture"] as? Bool ?? false)
        }
    }
    func place(of href: String) async -> Item.Place? {
        guard let found = await js("return await F.whereis(b, h)", ["b": volume, "h": href]) as? [Int], found.count == 2 else { return nil }
        return .init(section: found[0], offset: found[1])
    }

    private func openIfReady() async {
        guard let reader, ear.loaded, ear.pages === self, !opened, !resting, view.bounds.width > 0 else { return }
        opened = true
        await divide()
        let item = reader.item, (look, sheet) = (look, sheet)
        await js("await F.open(book, place, look, marks)", [
            "book": volume,
            "place": ["section": item.place.section, "offset": item.place.offset], "look": style, "marks": encode(item.marks),
        ])
        if (look, sheet) == (self.look, self.sheet) { await reader.settled(on: sheet.screen) }
        greet(reader.whisper.spots)
        await reader.loaded()
        await number()
    }

    /// A long paper or article is one page when it comes, and a page that long takes seconds to set. The first time it's opened it's
    /// divided at its headings.
    private func divide() async {
        guard let reader, reader.item.kind != .book, reader.item.spine.count == 1, (reader.item.lengths ?? [.max]).reduce(0, +) > 30_000,
              let parts = await js("return await F.parts(book)", ["book": volume]) as? [[String: String]], parts.count > 1 else { return }
        let files = reader.item.files, names = parts.compactMap { $0["name"] }
        // The whole of it is left as it is, beside them.
        do {
            for part in parts { try Data(part["html"]!.utf8).write(to: files.appending(path: part["name"]!), options: .atomic) }
        } catch { return }
        let was = reader.item
        reader.divided(names)
        await js("F.take(book)", ["book": volume])
        await index { await self.js($0, $1) }
        reader.settle(from: was)
    }

    private func index(_ ask: (String, [String: Any]) async -> Any?) async {
        guard let reader else { return }
        await Self.index(reader, ask)
    }

    /// An unopened EPUB has no saved text yet. Use the same extraction as the
    /// reader, without taking over its web view or laying out a single page.
    static func indexForChat(_ reader: Reader) async {
        let study = Study(in: UIView(frame: CGRect(x: 0, y: 0, width: 669, height: 951)))
        defer { study.end() }
        await study.js("F.take(book)", ["book": volume(reader.item)])
        await index(reader) { await study.js($0, $1) }
    }

    private static func index(_ reader: Reader, _ ask: (String, [String: Any]) async -> Any?) async {
        let headings = Dictionary(grouping: reader.item.contents, by: \.section)
        let anchors = reader.item.spine.indices.map { headings[$0]?.compactMap(\.anchor) ?? [] }
        guard let found = await ask("return await F.text(anchors)", ["anchors": anchors]) as? [[String: Any]] else { return }
        func n(_ v: Any?) -> Int { (v as? NSNumber)?.intValue ?? 0 }
        var contents = reader.item.contents.filter { found.indices.contains($0.section) }.map { h in
            var h = h
            h.offset = h.anchor.map { n((found[h.section]["at"] as? [String: Any])?[$0]) } ?? 0
            return h
        }
        if contents.isEmpty {
            contents = found.enumerated().flatMap { i, s in (s["heads"] as? [[String: Any]] ?? []).compactMap { h in
                guard let title = h["title"] as? String, !title.isEmpty, title != reader.item.title else { return nil }
                return Item.Heading(title: title, section: i, anchor: nil, depth: max(0, n(h["depth"]) - 2), offset: n(h["offset"]))
            } }
        }
        reader.indexed(found.map { $0["text"] as? String ?? "" }, contents: contents)
    }

    func turn(_ forward: Bool) async { await js(forward ? "flip(true)" : "flip(false)") }
    func hold(_ on: Bool) { Task { await js("F.hold(on)", ["on": on]) } }
    func go(_ section: Int, _ offset: Int) async { await js("await F.go(s, o)", ["s": section, "o": offset]) }
    func go(_ h: Item.Heading) async {
        guard let anchor = h.anchor else { return await go(h.section, h.offset) }
        guard let reader, reader.item.spine.indices.contains(h.section) else { return }
        await follow("/item/\(reader.item.id)/\(reader.item.spine[h.section].addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "")#\(anchor)")
    }
    func follow(_ href: String) async { await js("await F.link(h)", ["h": href]) }
    /// Briefly mark the exact words the answer discusses, without moving the reader.
    func notice(_ p: Passage, in answer: String) {
        let phrases = answer.matches(of: /[“"]([^”"\n]+)[”"]/).map { String($0.1) }
        guard !phrases.isEmpty, !UIAccessibility.isReduceMotionEnabled else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(340))
            guard reader?.talking == false else { return }
            await js("F.notice(i, a, b, phrases)", ["i": p.section, "a": p.start, "b": p.end, "phrases": phrases])
        }
    }

    func flash(_ p: Passage) async { await js("await F.flash(s, a, b)", ["s": p.section, "a": p.start, "b": p.end]) }
    func paint(_ marks: [Item.Mark]) { Task { await js("F.marks(m)", ["m": encode(marks)]) } }
    private func encode(_ marks: [Item.Mark]) -> [[String: Any]] { marks.map { ["id": $0.id, "section": $0.section, "start": $0.start, "end": $0.end, "hue": $0.shade?.rawValue ?? NSNull(), "note": $0.thought?.isEmpty == false] } }

    func visible() async -> (section: Int, offset: Int, text: String) {
        let r = await js("return await F.visible()") as? [String: Any] ?? [:]
        return ((r["section"] as? NSNumber)?.intValue ?? 0, (r["offset"] as? NSNumber)?.intValue ?? 0, r["text"] as? String ?? "")
    }
    func greet(_ names: [[Names.Spot]]) {
        guard opened, !names.isEmpty else { return }
        let places = "[\(names.map { "[\($0.map { "\($0.start),\($0.end)" }.joined(separator: ","))]" }.joined(separator: ","))]"
        Task { await js("F.greet(n)", ["n": places]) }
    }
    func box(_ p: Passage) async -> CGRect? {
        guard let r = await js("return F.box(s, a, b)", ["s": p.section, "a": p.start, "b": p.end]) as? [String: Any] else { return nil }
        func d(_ k: String) -> Double { (r[k] as? NSNumber)?.doubleValue ?? 0 }
        return CGRect(x: d("x"), y: d("y"), width: d("w"), height: d("h"))
    }
}

/// A second web view, under the page and never seen. It's a process of its own, so whatever is worked out in it, for however
/// long, can't hold up a finger on the page. It's gone again as soon as it's done.
private final class Study: NSObject, WKScriptMessageHandler {
    private var web: WKWebView?
    private var ready = false, waiting: [CheckedContinuation<Void, Never>] = []
    init(in view: UIView) {
        super.init()
        let web = WKWebView(frame: view.bounds, configuration: WebPages.setup(self))
        web.isUserInteractionEnabled = false; web.accessibilityElementsHidden = true
        view.insertSubview(web, at: 0)
        web.load(URLRequest(url: URL(string: "folio://app/reader.html")!))
        self.web = web
    }
    func userContentController(_: WKUserContentController, didReceive m: WKScriptMessage) {
        guard (m.body as? [String: Any])?["type"] as? String == "ready" else { return }
        ready = true; go()
    }
    private func go() { waiting.forEach { $0.resume() }; waiting = [] }
    @discardableResult func js(_ body: String, _ arguments: [String: Any]) async -> Any? {
        if !ready, web != nil { await withCheckedContinuation { waiting.append($0) } }
        return try? await web?.callAsyncJavaScript(body, arguments: arguments, in: nil, contentWorld: .page)
    }
    func end() { web?.configuration.userContentController.removeAllScriptMessageHandlers(); web?.removeFromSuperview(); web = nil; go() }
}

/// Serves the page engine and the files inside each book to the web view.
final class Shelf: NSObject, WKURLSchemeHandler {
    nonisolated static func file(for url: URL) -> URL? {
        let parts = url.path(percentEncoded: false).split(separator: "/").map(String.init)
        let root = parts.first == "item" && parts.count > 2 ? Library.root.appending(path: parts[1]).appending(path: "files") : Bundle.main.url(forResource: "Web", withExtension: nil)!
        let file = root.appending(path: (parts.first == "item" ? Array(parts.dropFirst(2)) : parts).joined(separator: "/")).standardizedFileURL
        return file.path.hasPrefix(root.standardizedFileURL.path) ? file : nil
    }
    func webView(_: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url, let file = Self.file(for: url), let data = try? Data(contentsOf: file, options: .mappedIfSafe) else {
            return task.didFailWithError(URLError(.fileDoesNotExist))
        }
        let type = file.pathExtension == "xhtml" ? "application/xhtml+xml" : UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": type, "Content-Length": "\(data.count)"])!)
        task.didReceive(data)
        task.didFinish()
    }
    func webView(_: WKWebView, stop _: any WKURLSchemeTask) {}
}

/// Where words may be split, from the dictionaries built into iOS.
private final class Hyphenator: NSObject, WKScriptMessageHandlerWithReply {
    func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
        guard let ask = message.body as? [String: Any], let words = ask["words"] as? [String], let lang = ask["lang"] as? String else { return ([:], nil) }
        return (await Self.split(words, lang), nil)
    }
    @concurrent nonisolated static func split(_ words: [String], _ lang: String) async -> [String: [Int]] {
        let locale = [lang, String(lang.prefix(2)), "en"].lazy.map { Locale(identifier: $0) as CFLocale }.first(where: CFStringIsHyphenationAvailableForLocale)
        guard let locale, lang.prefix(2) == (CFLocaleGetIdentifier(locale)?.rawValue as String? ?? "").prefix(2) else { return [:] }
        var out: [String: [Int]] = [:]
        for word in words {
            let s = word as CFString, n = CFStringGetLength(s)
            var at = n, found: [Int] = []
            while at > 0 {
                let k = CFStringGetHyphenationLocationBeforeIndex(s, at, CFRange(location: 0, length: n), 0, locale, nil)
                guard k != kCFNotFound, k > 0, k < at else { break }
                if k >= 2, n - k >= 3 { found.append(k) }
                at = k
            }
            if !found.isEmpty { out[word] = found.reversed() }
        }
        return out
    }
}
