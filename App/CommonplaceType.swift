import SwiftUI

/// Breaks lines so they come out even and no word is left alone on the last, the way a title page is set by hand.
struct Even: Layout {
    /// The narrowest it may go, as a part of the column.
    var least = 0.45
    /// Knowing the words and their font lets the breaks be worked out without laying the text out over and over.
    var type: CTTypesetter?

    struct Cache { var sizes: [CGFloat: CGSize] = [:] }
    func makeCache(subviews _: Subviews) -> Cache { Cache() }
    func updateCache(_ cache: inout Cache, subviews _: Subviews) { cache.sizes = [:] }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        guard let text = subviews.first else { return .zero }
        guard let width = proposal.width, width.isFinite, width > 0 else { return text.sizeThatFits(proposal) }
        if let known = cache.sizes[width] { return known }
        func height(_ w: CGFloat) -> CGFloat { type.map { CGFloat(Self.lines($0, w)) } ?? text.sizeThatFits(.init(width: w, height: nil)).height }
        let full = height(width)
        var low = width * least, high = width
        while high - low > 3 { let mid = (low + high) / 2; if height(mid) > full + 0.5 { low = mid } else { high = mid } }
        let set = min(width, high.rounded(.up) + 2), size = CGSize(width: set, height: text.sizeThatFits(.init(width: set, height: nil)).height)
        cache.sizes[width] = size
        return size
    }
    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout Cache) {
        subviews.first?.place(at: bounds.origin, proposal: .init(width: bounds.width, height: nil))
    }
    private static func lines(_ type: CTTypesetter, _ width: CGFloat) -> Int {
        var at = 0, n = 0
        while case let taken = CTTypesetterSuggestLineBreak(type, at, width), taken > 0 { at += taken; n += 1 }
        return n
    }
}

/// A passage, set by its length: large and ragged if it's a line or two, justified like a page if it's a paragraph.
struct Quotation: View {
    @Environment(Desk.self) private var desk
    @Environment(\.fontResolutionContext) private var fonts
    @Environment(\.measure) private var measure
    let words: String, cut: Cut
    /// The marker it's highlighted with, what that's drawn on, and whether you see it being drawn.
    var hue: Hue?, on: Look.RGB?, sweep = true

    var body: some View {
        if words.count < Cut.paragraph, !words.contains("\n") { line } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(words.components(separatedBy: "\n").enumerated()), id: \.offset) { i, p in Paragraph(words: p, cut: cut, follows: i > 0, hue: hue, on: on, sweep: sweep) }
            }
        }
    }

    private var line: some View {
        // An opening quotation mark stands out in the margin, so the letters line up beneath each other.
        let mark = words.first.flatMap { "“‘".contains($0) ? String($0) : nil }, said = mark == nil ? words : String(words.dropFirst())
        let font = Font.book(cut.size), face = font.resolve(in: fonts).ctFont, hang = mark.map { Composition.wide($0, face) } ?? 0
        let text = Even(type: CTTypesetterCreateWithAttributedString(NSAttributedString(string: said, attributes: [.font: face]))) {
            Text(said).font(font).lineHeight(.exact(points: cut.line)).multilineTextAlignment(.leading)
                .overlay(alignment: .topLeading) { if let mark { Text(mark).font(font).lineHeight(.exact(points: cut.line)).fixedSize().offset(x: -hang).transformPreference(Text.LayoutKey.self) { $0 = [] } } }
        }
        .foregroundStyle(desk.look.ink.color)
        return Group { if let hue { text.modifier(Highlit(hue: hue, line: cut.line, face: face, on: on, sweep: sweep, hang: hang)) } else { text } }
            .accessibilityElement().accessibilityLabel(words)
    }
}

/// Whose words they are, or where in the book.
struct Source: View {
    @Environment(Desk.self) private var desk
    let words: String
    var body: some View { Text(words).font(.fine).lineHeight(.exact(points: 20)).lineLimit(3).foregroundStyle(desk.look.faint.color).multilineTextAlignment(.leading) }
}

/// A thread's essay, in the app's voice. What it quotes from your highlights is in the book's, and still highlighted.
/// Touch those words and you go there.
struct Essay: View {
    let note: String, passages: [Commonplace.Passage], go: (String) -> Void

    @Environment(Desk.self) private var desk
    var body: some View {
        let sources = passages.map { ($0.id, Self.bare($0.words)) }
        VStack(alignment: .leading, spacing: Gap.step) {
            ForEach(Array(note.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.enumerated()), id: \.offset) { _, p in
                Text(told(p, sources)).font(.text).lineHeight(.exact(points: 25)).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
        }
        .environment(\.openURL, OpenURLAction { go($0.lastPathComponent); return .handled })
    }
    private func told(_ p: String, _ sources: [(String, String)]) -> AttributedString {
        var words = Self.rich(p)
        for (range, id) in Self.quoted(String(words.characters), sources) {
            guard let r = Range<AttributedString.Index>(range, in: words) else { continue }
            words[r].font = .book(18); words[r].foregroundColor = desk.look.ink.color; words[r].backgroundColor = passages.first { $0.id == id }?.mark.shade.map { desk.look.marker($0, on: desk.look.sheet).color }; words[r].link = URL(string: "folio://passage/\(id)")
        }
        return words
    }
    private static func bare(_ s: String) -> String { String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }) }
    private static func rich(_ s: String) -> AttributedString { (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible))) ?? AttributedString(s) }
    /// The stretches between quotation marks that really are in the passages, and which passage each is from.
    private static func quoted(_ s: String, _ sources: [(String, String)]) -> [(NSRange, String)] {
        s.matches(of: /“([^”]+)”/).compactMap { m in
            let parts = m.1.split(separator: "…").map { bare(String($0)) }.filter { !$0.isEmpty }
            guard m.1.count > 8, !parts.isEmpty, let from = sources.first(where: { s in parts.allSatisfy(s.1.contains) }) else { return nil }
            return (NSRange(m.1.startIndex..<m.1.endIndex, in: s), from.0)
        }
    }
}
