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

final class WebPages: NSObject, Pages, WKScriptMessageHandler, UIGestureRecognizerDelegate {
    private weak var reader: Reader?
    private let web: PageView
    private let ear: Ear
    let view = UIView()
    private var look = Look(), sheet = Sheet()
    private var opened = false

    /// There is one web view, for every book: starting one and loading the type takes a third of a second, and each is a
    /// whole process. Between books it's given a clean page.
    private static let one = make()
    private static var used = false
    static func warm() { _ = one }
    static func rest() {
        guard used else { return }
        used = false; one.1.pages = nil; one.1.clean(one.0)
    }
    private static func make() -> (PageView, Ear) {
        let setup = WKWebViewConfiguration(), ear = Ear()
        setup.setURLSchemeHandler(Shelf(), forURLScheme: "folio")
        setup.userContentController.add(ear, name: "folio")
        setup.userContentController.addScriptMessageHandler(Hyphenator(), contentWorld: .page, name: "hyphens")
        let web = PageView(frame: CGRect(x: 0, y: 0, width: 951, height: 669), configuration: setup)
        web.scrollView.isScrollEnabled = false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.allowsLinkPreview = false
        web.isOpaque = false
        web.backgroundColor = .clear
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
        web.frame = view.bounds
        web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(web)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(dragged))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        view.addGestureRecognizer(pan)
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

    private var sheetInHand: PageTurn?
    private var picture: CGImage?       // the pages you're looking at, ready to be lifted
    private var selecting = false
    private var pictures = 0

    /// Photographs the pages once they've settled, so the next turn can start on the very first movement.
    private func photograph() {
        pictures += 1
        let mine = pictures
        picture = nil
        Task {
            try? await Task.sleep(for: .milliseconds(120))
            guard mine == pictures else { return }
            let shot = await photo()
            if mine == pictures { picture = shot }
        }
    }
    private func photo() async -> CGImage? {
        let how = WKSnapshotConfiguration()
        how.afterScreenUpdates = false
        return try? await web.takeSnapshot(configuration: how).cgImage
    }

    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard let pan = g as? UIPanGestureRecognizer, !selecting else { return false }
        let v = pan.velocity(in: view)
        return abs(v.x) > abs(v.y) * 1.3
    }

    @objc private func dragged(_ pan: UIPanGestureRecognizer) {
        let spread = sheet.pages == 2, wide = view.bounds.width, leaf = spread ? wide / 2 : wide
        let moved = pan.translation(in: view).x, speed = pan.velocity(in: view).x
        switch pan.state {
        case .began:
            sheetInHand?.finish()
            let forward = speed < 0
            guard let old = picture else { return pan.state = .cancelled }
            let hand = PageTurn(frame: view.bounds, spread: spread, forward: forward, look: look)
            hand.show(forward ? .init(front: old, still: spread ? old : nil) : .init(back: spread ? old : nil, still: old))
            // The edge of the paper goes with the finger, and is all the way over by the time the finger runs out of screen.
            let start = pan.location(in: view).x - moved
            hand.reach = max(leaf * 0.7, forward ? start : wide - start) * (spread ? 1 : 2)
            view.addSubview(hand)
            sheetInHand = hand
            reader?.turning = true
            Task {
                // The real page changes underneath while the sheet still covers it.
                guard await js(forward ? "return await F.next()" : "return await F.prev()") as? Bool == true else { hand.blocked = true; return }
                hand.changed = true
                let new = await photo()
                hand.show(forward ? .init(back: spread ? new : nil) : .init(front: new))
            }
        case .changed:
            guard let hand = sheetInHand else { return }
            let t = max(0, hand.forward ? -moved / hand.reach : moved / hand.reach)
            // First or last page: it lifts a little, then won't go.
            let lifted = hand.blocked ? 0.05 * (1 - exp(-t * 7)) : t
            hand.pose(hand.forward ? lifted : (spread ? 1 : 0.5) - lifted)
        case .ended, .cancelled:
            guard let hand = sheetInHand else { return }
            let flick = -speed / hand.reach, at = hand.turned + flick * 0.16
            let over = hand.blocked ? !hand.forward : spread ? at > 0.5 : at > (hand.forward ? 0.14 : 0.36)
            if hand.blocked, hand.forward, moved < -60 { reader?.finished() }
            hand.release(over: over, speed: flick) { [weak self] over in
                guard let self else { return }
                if over == hand.forward { Feel.land() }
                Task {
                    // Put back down: the page underneath goes back too, before the sheet is taken away.
                    if over != hand.forward, hand.changed { await self.js(hand.forward ? "return await F.prev()" : "return await F.next()"); try? await Task.sleep(for: .milliseconds(20)) }
                    hand.removeFromSuperview()
                    if self.sheetInHand === hand { self.sheetInHand = nil; self.reader?.turning = false }
                }
            }
        default: break
        }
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
        case "selecting": selecting = m["on"] as? Bool ?? false; withAnimation(Motion.touch) { reader.chosen = nil }
        case "chosen": withAnimation(Motion.settle) { reader.chosen = CGRect(x: d("x"), y: d("y"), width: d("w"), height: d("h")) }
        case "page": photograph(); reader.arrived(section: n("section"), offset: n("offset"), end: n("end"), length: n("length"), col: n("col"), cols: n("cols"), up: n("up"), opens: m["opens"] as? Bool ?? false)
        case "still": photograph()          // the ink is dry
        case "tap": reader.touched()
        case "end": reader.finished()
        case "note": reader.note = .init(text: s("text"), href: s("href"), at: CGPoint(x: d("x"), y: d("y")))
        case "jump": Task { await follow(s("href")) }
        case "link": if let url = URL(string: s("url")) { UIApplication.shared.open(url) }
        case "image": if let url = URL(string: s("url")), let file = Shelf.file(for: url) { reader.picture = .init(id: file, from: CGRect(x: d("x"), y: d("y"), width: d("w"), height: d("h"))) }
        case "copy": UIPasteboard.general.string = s("text")
        case "mark": reader.pick(s("id"), at: CGRect(x: d("x"), y: d("y"), width: d("w"), height: d("h")))
        default: break
        }
    }

    func take() async -> Passage? {
        guard let r = await js("return await F.selection()") as? [String: Any], let text = r["text"] as? String, !text.isEmpty else { return nil }
        func n(_ k: String) -> Int { (r[k] as? NSNumber)?.intValue ?? 0 }
        return Passage(section: n("section"), start: n("start"), end: n("end"), text: text)
    }

    // MARK: Pages

    func arrange(_ look: Look, _ sheet: Sheet) {
        guard look != self.look || sheet != self.sheet || !opened else { return }
        (self.look, self.sheet) = (look, sheet)
        // Choosing words already looks like the ink about to go down on them.
        web.tintColor = UIColor(look.rubric.color)
        Task { if opened { await js("await F.look(look)", ["look": style]); await number() } else { await openIfReady() } }
    }

    /// Finds out how many pages each chapter takes in this setting, or remembers from last time.
    private func number() async {
        guard let reader, let shape = await js("return F.shape()") as? String else { return }
        if reader.numbered(for: shape) { return }
        let places = reader.item.spine.indices.map { i in reader.item.contents.filter { $0.section == i }.map(\.offset) }
        guard let found = await js("return await F.count(places)", ["places": places]) as? [String: Any], let cols = found["cols"] as? [Int], let at = found["at"] as? [[Int]] else { return }
        reader.number(.init(shape: shape, cols: cols, places: at))
    }

    private var style: [String: Any] {
        let line = (look.size * look.lead).rounded(), rows = (sheet.height / line).rounded(.down), face = look.face, literata = face == .literata
        return ["night": look.night, "pages": sheet.pages, "even": look.justify, "complete": face.complete, "vars": [
            "--paper": look.paper.css, "--ink": look.ink.css, "--faint": look.faint.css, "--hair": look.hair.css, "--rubric": look.rubric.css, "--select": look.select.css,
            "--grain": sheet.matte || look.night ? "0" : "0.34",
            "--size": "\(look.size * face.scale)px", "--line": "\(line)px", "--font": look.face.css, "--align": look.justify ? "justify" : "left", "--wrap": look.justify ? "wrap" : "pretty",
            // Literata can really change weight; other faces get a hair more ink around each letter, as e-ink does.
            // Light letters on dark look heavier than they are, so they're cut a little finer.
            "--weight": "\(face == .garamond ? 400 + Int(look.boldness * 200) - (look.night ? 15 : 0) : literata ? 340 + Int(look.boldness * 240) - (look.night ? 20 : 0) : 400)", "--stroke": face.complete ? "0" : "\(look.boldness * 0.03)", "--optical": "\(look.size * 0.6)",
            "--l": "\(sheet.left)px", "--w": "\(sheet.width)px", "--gap": "\(sheet.gap)px", "--top": "\(sheet.top + ((sheet.height - rows * line) / 2).rounded())px", "--h": "\(rows * line)px",
        ]]
    }

    private func openIfReady() async {
        guard let reader, ear.loaded, ear.pages === self, !opened, view.bounds.width > 0 else { return }
        opened = true
        let item = reader.item
        await js("await F.open(book, place, look, marks)", [
            "book": ["base": "/item/\(item.id)/", "spine": item.spine.map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? $0 }, "web": item.kind != .book, "lang": item.language],
            "place": ["section": item.place.section, "offset": item.place.offset], "look": style, "marks": encode(item.marks),
        ])
        await reader.loaded()
        if reader.text.isEmpty { await index() }
        await number()
    }

    private func index() async {
        guard let reader else { return }
        let anchors = reader.item.spine.indices.map { i in reader.item.contents.filter { $0.section == i }.compactMap(\.anchor) }
        guard let found = await js("return await F.text(anchors)", ["anchors": anchors]) as? [[String: Any]] else { return }
        func n(_ v: Any?) -> Int { (v as? NSNumber)?.intValue ?? 0 }
        var contents = reader.item.contents.map { h in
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
    func press(_ id: String?) { Task { await js("F.press(id)", ["id": id ?? NSNull()]) } }
    func go(_ section: Int, _ offset: Int) async { await js("await F.go(s, o)", ["s": section, "o": offset]) }
    func go(_ h: Item.Heading) async {
        guard let anchor = h.anchor else { return await go(h.section, h.offset) }
        guard let reader else { return }
        await follow("/item/\(reader.item.id)/\(reader.item.spine[h.section].addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "")#\(anchor)")
    }
    func follow(_ href: String) async { await js("await F.link(h)", ["h": href]) }
    func flash(_ p: Passage) async { await js("await F.flash(s, a, b)", ["s": p.section, "a": p.start, "b": p.end]) }
    func paint(_ marks: [Item.Mark]) { Task { await js("F.marks(m)", ["m": encode(marks)]) } }
    private func encode(_ marks: [Item.Mark]) -> [[String: Any]] { marks.map { ["id": $0.id, "section": $0.section, "start": $0.start, "end": $0.end, "talk": $0.talk, "tie": $0.thought?.isEmpty == false || reader?.tied($0.id) == true] } }

    func visible() async -> (section: Int, offset: Int, text: String) {
        let r = await js("return await F.visible()") as? [String: Any] ?? [:]
        return ((r["section"] as? NSNumber)?.intValue ?? 0, (r["offset"] as? NSNumber)?.intValue ?? 0, r["text"] as? String ?? "")
    }
    func say(_ section: Int, _ s: Sentence?) async {
        await js("await F.say(s, a, b)", ["s": section, "a": s.map { $0.start as Any } ?? NSNull(), "b": s?.end ?? 0])
    }
}

/// Serves the page engine and the files inside each book to the web view.
private final class Shelf: NSObject, WKURLSchemeHandler {
    static func file(for url: URL) -> URL? {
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
