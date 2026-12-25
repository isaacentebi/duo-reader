import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// A web view whose text menu starts with what you'd want to do with a passage.
final class PageView: WKWebView {
    var act: (Reader.Ask) -> Void = { _ in }
    override func buildMenu(with builder: any UIMenuBuilder) {
        super.buildMenu(with: builder)
        guard builder.system == .context else { return }
        for clutter in [UIMenu.Identifier.share, .autoFill, .learn, .replace] { builder.remove(menu: clutter) }
        builder.insertSibling(UIMenu(options: .displayInline, children: [
            UIAction(title: "Explain") { [weak self] _ in self?.act(.explain) },
            UIAction(title: "Ask…") { [weak self] _ in self?.act(.ask) },
            UIAction(title: "Highlight") { [weak self] _ in self?.act(.mark) },
        ]), beforeMenu: .standardEdit)
    }
}

final class WebPages: NSObject, Pages, WKScriptMessageHandler, UIGestureRecognizerDelegate {
    private unowned let reader: Reader
    private let web: PageView
    let view = UIView()
    private var ghost: UIView?
    private var look = Look(), sheet = Sheet()
    private var loaded = false, opened = false

    init(_ reader: Reader) {
        self.reader = reader
        let setup = WKWebViewConfiguration()
        setup.setURLSchemeHandler(Shelf(), forURLScheme: "folio")
        web = PageView(frame: CGRect(x: 0, y: 0, width: 400, height: 600), configuration: setup)
        super.init()
        setup.userContentController.add(Ear(self), name: "folio")
        setup.userContentController.addScriptMessageHandler(Hyphenator(), contentWorld: .page, name: "hyphens")
        web.act = { [weak self] ask in Task { await self?.act(ask) } }
        web.scrollView.isScrollEnabled = false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.allowsLinkPreview = false
        web.isOpaque = false
        web.backgroundColor = .clear
        #if DEBUG
        web.isInspectable = true
        #endif
        web.frame = view.bounds
        web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(web)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(dragged))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        view.addGestureRecognizer(pan)
        web.load(URLRequest(url: URL(string: "folio://app/reader.html")!))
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
        let moved = pan.translation(in: view).x, speed = pan.velocity(in: view).x
        let reach = view.bounds.width * (sheet.pages == 2 ? 0.92 : 1)
        switch pan.state {
        case .began:
            sheetInHand?.finish()
            let forward = speed < 0
            guard let old = picture else { return pan.state = .cancelled }
            let hand = PageTurn(frame: view.bounds, spread: sheet.pages == 2, forward: forward, paper: UIColor(look.paper.color))
            hand.show(forward ? .init(front: old, still: sheet.pages == 2 ? old : nil) : .init(back: sheet.pages == 2 ? old : nil, still: old))
            view.addSubview(hand)
            sheetInHand = hand
            reader.turning = true
            Task {
                // The real page changes underneath while the sheet still covers it.
                guard await js(forward ? "return await F.next()" : "return await F.prev()") as? Bool == true else { hand.blocked = true; return }
                hand.changed = true
                let new = await photo()
                hand.show(forward ? .init(back: sheet.pages == 2 ? new : nil) : .init(front: new))
            }
        case .changed:
            guard let hand = sheetInHand else { return }
            let t = hand.forward ? -moved / reach : 1 - moved / reach
            // First or last page: it lifts a little, then won't go.
            hand.pose(hand.blocked ? (hand.forward ? 0.06 * (1 - exp(-t * 6)) : 1 - 0.06 * (1 - exp(-(1 - t) * 6))) : t)
        case .ended, .cancelled:
            guard let hand = sheetInHand else { return }
            let flick = -speed / reach, over = hand.blocked ? !hand.forward : hand.turned + flick * 0.18 > 0.5
            hand.release(over: over, speed: flick) { [weak self] over in
                guard let self else { return }
                Task {
                    // Put back down: the page underneath goes back too, before the sheet is taken away.
                    if over != hand.forward, hand.changed { await self.js(hand.forward ? "return await F.prev()" : "return await F.next()") }
                    hand.removeFromSuperview()
                    if self.sheetInHand === hand { self.sheetInHand = nil; self.reader.turning = false }
                }
            }
        default: break
        }
    }

    // MARK: Talking to the page

    @discardableResult private func js(_ body: String, _ arguments: [String: Any] = [:]) async -> Any? {
        do { return try await web.callAsyncJavaScript(body, arguments: arguments, in: nil, contentWorld: .page) }
        catch { print("page:", error); return nil }
    }

    private final class Ear: NSObject, WKScriptMessageHandler {
        weak var pages: WebPages?
        init(_ pages: WebPages) { self.pages = pages }
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) { pages?.userContentController(c, didReceive: m) }
    }

    func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let m = message.body as? [String: Any], let type = m["type"] as? String else { return }
        func n(_ k: String) -> Int { (m[k] as? NSNumber)?.intValue ?? 0 }
        func s(_ k: String) -> String { m[k] as? String ?? "" }
        switch type {
        case "ready": loaded = true; Task { await openIfReady() }
        case "selecting": selecting = m["on"] as? Bool ?? false
        case "page": photograph(); reader.arrived(section: n("section"), offset: n("offset"), end: n("end"), length: n("length"), col: n("col"), cols: n("cols"), up: n("up"))
        case "tap":
            let x = m["x"] as? Double ?? 0, y = m["y"] as? Double ?? 0
            if reader.chrome { withAnimation(.easeOut(duration: 0.2)) { reader.chrome = false } }
            // Kindle's map: the top opens the controls, the left edge goes back, everywhere else goes on.
            else if y < 0.16 { withAnimation(.easeOut(duration: 0.2)) { reader.chrome = true } }
            else { Task { await turn(x > (sheet.pages == 2 ? 0.2 : 0.27)) } }
        case "note": reader.note = .init(text: s("text"), href: s("href"))
        case "jump": Task { await follow(s("href")) }
        case "link": if let url = URL(string: s("url")) { UIApplication.shared.open(url) }
        case "image": if let url = URL(string: s("url")), let file = Shelf.file(for: url) { reader.picture = .init(id: file) }
        case "copy": UIPasteboard.general.string = s("text")
        case "mark": reader.companion.showMark(s("id"))
        default: break
        }
    }

    private func act(_ ask: Reader.Ask) async {
        guard let r = await js("return await F.selection()") as? [String: Any], let text = r["text"] as? String, !text.isEmpty else { return }
        func n(_ k: String) -> Int { (r[k] as? NSNumber)?.intValue ?? 0 }
        reader.act(ask, on: Passage(section: n("section"), start: n("start"), end: n("end"), text: text))
    }

    // MARK: Pages

    func arrange(_ look: Look, _ sheet: Sheet) {
        guard look != self.look || sheet != self.sheet || !opened else { return }
        (self.look, self.sheet) = (look, sheet)
        Task { opened ? await settle { await self.js("await F.look(look)", ["look": self.style]) } : await openIfReady() }
    }

    private var style: [String: Any] {
        let line = (look.size * look.lead).rounded(), rows = (sheet.height / line).rounded(.down), ink = look.ink(matte: sheet.matte), literata = look.face == .literata
        return ["night": look.night, "glide": look.glide, "pages": sheet.pages, "even": look.justify, "vars": [
            "--paper": look.paper.css, "--ink": ink.css, "--faint": look.faint.css, "--grain": sheet.matte || look.night ? "0" : "1",
            "--mark": look.night ? "rgba(168,163,154,.26)" : "rgba(60,52,32,.17)", "--say": look.night ? "rgba(168,163,154,.2)" : "rgba(60,52,32,.11)",
            "--size": "\(look.size)px", "--line": "\(line)px", "--font": look.face.css, "--align": look.justify ? "justify" : "left", "--wrap": look.justify ? "wrap" : "pretty",
            // Literata can really change weight; other faces get a hair more ink around each letter, as e-ink does. The
            // matte screen softens thin strokes, so it gets a little extra.
            "--weight": "\(literata ? 370 + Int(look.boldness * 260) + (sheet.matte ? 30 : 0) : 400)", "--stroke": literata ? "0" : "\(look.boldness * 0.035 + (sheet.matte ? 0.004 : 0))",
            "--l": "\(sheet.left)px", "--w": "\(sheet.width)px", "--gap": "\(sheet.gap)px", "--top": "\(sheet.top + ((sheet.height - rows * line) / 2).rounded())px", "--h": "\(rows * line)px",
        ]]
    }

    private func openIfReady() async {
        guard loaded, !opened, view.bounds.width > 0 else { return }
        opened = true
        let item = reader.item
        await js("await F.open(book, place, look, marks)", [
            "book": ["base": "/item/\(item.id)/", "spine": item.spine.map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? $0 }, "web": item.kind != .book, "lang": item.language],
            "place": ["section": item.place.section, "offset": item.place.offset], "look": style, "marks": encode(item.marks),
        ])
        if reader.text.isEmpty { await index() }
    }

    private func index() async {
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

    /// E-ink doesn't slide. The new page is simply there, with the old one's ink fading out underneath it.
    private func settle(_ change: () async -> Void) async {
        ghost?.removeFromSuperview()
        let old = web.snapshotView(afterScreenUpdates: false)
        if let old { old.frame = view.bounds; old.isUserInteractionEnabled = false; view.addSubview(old); ghost = old }
        await change()
        guard let old else { return }
        old.alpha = 0.3
        UIView.animate(withDuration: 0.26, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) { old.alpha = 0 } completion: { _ in old.removeFromSuperview() }
    }

    func turn(_ forward: Bool) async {
        let call = forward ? "return await F.next()" : "return await F.prev()"
        if look.glide { await js(call) } else { await settle { await self.js(call) } }
    }
    func go(_ section: Int, _ offset: Int) async { await settle { await self.js("await F.go(s, o)", ["s": section, "o": offset]) } }
    func go(_ h: Item.Heading) async {
        guard let anchor = h.anchor else { return await go(h.section, h.offset) }
        await follow("/item/\(reader.item.id)/\(reader.item.spine[h.section].addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "")#\(anchor)")
    }
    func follow(_ href: String) async { await settle { await self.js("await F.link(h)", ["h": href]) } }
    func flash(_ p: Passage) async { await settle { await self.js("await F.flash(s, a, b)", ["s": p.section, "a": p.start, "b": p.end]) } }
    func paint(_ marks: [Item.Mark]) { Task { await js("F.marks(m)", ["m": encode(marks)]) } }
    private func encode(_ marks: [Item.Mark]) -> [[String: Any]] { marks.map { ["id": $0.id, "section": $0.section, "start": $0.start, "end": $0.end, "talk": $0.talk] } }

    func visible() async -> (section: Int, offset: Int, text: String) {
        let r = await js("return await F.visible()") as? [String: Any] ?? [:]
        return ((r["section"] as? NSNumber)?.intValue ?? 0, (r["offset"] as? NSNumber)?.intValue ?? 0, r["text"] as? String ?? "")
    }
    func sentences(_ section: Int, from offset: Int) async -> [Sentence] {
        (await js("return await F.sentences(s, o)", ["s": section, "o": offset]) as? [[String: Any]] ?? []).map {
            Sentence(start: ($0["start"] as? NSNumber)?.intValue ?? 0, end: ($0["end"] as? NSNumber)?.intValue ?? 0, text: $0["text"] as? String ?? "")
        }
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
                if k >= 3, n - k >= 3 { found.append(k) }
                at = k
            }
            if !found.isEmpty { out[word] = found.reversed() }
        }
        return out
    }
}
