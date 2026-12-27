import SwiftUI

/// A paper has two kinds of page. On the open phone it's the one its authors set. On the closed one it's the same words, as text
/// that fits. Fold it, and you're at the same place.
final class PaperPages: Pages {
    private weak var reader: Reader?
    private let text: WebPages
    private var original: PDFPages?
    private var now: any Pages
    private var asked: (Look, Sheet)?
    let host = UIView()
    var view: Stand { now.view }

    init(_ reader: Reader) {
        self.reader = reader
        text = WebPages(reader); now = text
        lay(text.view)
        if Original.here(reader.item) { bring() }
        else { Task { [weak self] in await Original.complete(reader.item); self?.come() } }
    }
    private func lay(_ stand: Stand) { stand.frame = host.bounds; stand.autoresizingMask = [.flexibleWidth, .flexibleHeight]; host.addSubview(stand) }

    private func bring() {
        guard let reader, original == nil else { return }
        let pages = PDFPages(reader, twin: true)
        guard pages.count > 0 else { return }
        pages.follow = { [weak self] section, start, end, at in await self?.text.touch(section, start, end, at) ?? false }
        pages.seek = { [weak self] section in await self?.text.things(in: section) ?? [] }
        original = pages
        lay(pages.view)
        // The two are tied together once the text is there: at once, but for a paper that has never been opened. That one is read
        // through first, by whichever of them is showing.
        Task { [weak self] in
            for _ in 0..<900 {
                guard let self, let reader = self.reader, reader.text.isEmpty else { break }
                if asked != nil, now === original { await text.read() }
                if reader.text.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
            }
            guard let self, let reader = self.reader, !reader.text.isEmpty else { return }
            await pages.tie(to: reader.text.map(\.text))
        }
    }
    /// The authors' pages have only just arrived. If you've started reading, they wait until the phone is next opened.
    private func come() {
        guard let reader, Original.here(reader.item) else { return }
        bring()
        if let asked, reader.held == nil, reader.chosen == nil, !reader.talking, !reader.moved { arrange(asked.0, asked.1) }
    }

    func arrange(_ look: Look, _ sheet: Sheet) {
        asked = (look, sheet)
        // Half open, the page has half a screen, and a whole printed one would be too small to read there.
        let next: any Pages = sheet.open ? original ?? text : text
        if next !== now {
            now.view.hide()
            now = next
            reader?.original = next === original
            if next === original { text.rest(); original?.come() } else { text.wake() }
            next.paint(reader?.item.marks ?? [])
        }
        now.arrange(look, sheet)
    }
    func page(of place: Item.Place) -> Int? { now === original ? original?.page(of: place) : nil }

    func turn(_ forward: Bool) async { await now.turn(forward) }
    func go(_ section: Int, _ offset: Int) async { await now.go(section, offset) }
    func go(_ heading: Item.Heading) async { now === original ? await now.go(heading.section, heading.offset) : await now.go(heading) }
    func follow(_ href: String) async {
        guard now === original else { return await text.follow(href) }
        if let place = await text.place(of: href) { await now.go(place.section, place.offset) }
    }
    func flash(_ passage: Passage) async { await now.flash(passage) }
    func paint(_ marks: [Item.Mark]) { now.paint(marks) }
    func visible() async -> (section: Int, offset: Int, text: String) { await now.visible() }
    func take(as hue: Hue?) async -> Passage? { await now.take(as: hue) }
    func hold(_ on: Bool) { now.hold(on) }
    func box(_ passage: Passage) async -> CGRect? { await now.box(passage) }
    func greet(_: [[Names.Spot]]) {}
}
