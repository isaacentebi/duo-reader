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
    var red = false, sweep = true
    /// Past this many lines a paragraph trails off.
    var lines = Int.max

    var body: some View {
        if words.count < Cut.paragraph, !words.contains("\n") { line } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(paragraphs.enumerated()), id: \.offset) { i, p in
                    Paragraph(words: AttributedString(p), cut: cut, follows: i > 0, marks: [(NSRange(location: 0, length: p.utf16.count), "")], red: red, sweep: sweep)
                }
            }
        }
    }

    private var line: some View {
        // An opening quotation mark stands out in the margin, so the letters line up beneath each other.
        let mark = words.first.flatMap { "“‘".contains($0) ? String($0) : nil }, said = mark == nil ? words : String(words.dropFirst())
        let font = Font.book(cut.size), face = font.resolve(in: fonts).ctFont, hang = mark.map { Composition.wide($0, face) } ?? 0
        return Soak(letters: words.count, red: red, sweep: sweep) { front in
            Even(type: CTTypesetterCreateWithAttributedString(NSAttributedString(string: said, attributes: [.font: face]))) {
                Text(said).font(font).lineHeight(.exact(points: cut.line)).multilineTextAlignment(.leading).foregroundStyle(.white).textRenderer(Reddening(front: front, ink: desk.look.ink, red: desk.look.rubric))
                    .overlay(alignment: .topLeading) { if let mark { Text(mark).font(font).lineHeight(.exact(points: cut.line)).fixedSize().foregroundStyle((front > 0 ? desk.look.rubric : desk.look.ink).color).offset(x: -hang) } }
            }
        }
        .accessibilityElement().accessibilityLabel(words)
    }
    private var paragraphs: [String] {
        var left = lines, out: [String] = []
        for p in words.components(separatedBy: "\n") where left > 0 {
            let set = Composition.of(AttributedString(p), cut: cut, measure: measure, follows: !out.isEmpty, marks: [(NSRange(location: 0, length: p.utf16.count), "")], fonts: fonts)
            if set.lines.count > left {
                let kept = (p as NSString).substring(to: set.lines[left - 1].to), stop = kept.lastIndex(where: \.isWhitespace) ?? kept.endIndex
                out.append(kept[..<stop].trimmingCharacters(in: .whitespaces.union(.punctuationCharacters)) + "…")
            } else { out.append(p) }
            left -= set.lines.count
        }
        return out
    }
}

/// Words turning from ink to red. They're set in white, and each letter is tinted as it's put down.
private struct Reddening: TextRenderer {
    var front: Double
    let ink: Look.RGB, red: Look.RGB
    var animatableData: Double { get { front } set { front = newValue } }
    func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
        var i = 0
        for run in layout.lazy.joined() {
            let depths = run.indices.map { soaked(i + $0, front) }, wet = depths.firstIndex { $0 < 1 } ?? run.count, clear = max(wet, depths.firstIndex { $0 == 0 } ?? run.count)
            func put(_ part: Range<Int>, _ colour: Look.RGB) {
                guard !part.isEmpty else { return }
                var pen = ctx
                pen.addFilter(.colorMultiply(colour.color))
                pen.draw(run[part])
            }
            put(0..<wet, red)
            for k in wet..<clear { put(k..<k + 1, ink.mix(red, depths[k])) }
            put(clear..<run.count, ink)
            i += run.count
        }
    }
}

/// Whose words they are: the author in small capitals, the book in italic. In a narrow column each gets a line.
struct Source: View {
    @Environment(Desk.self) private var desk
    let passage: Commonplace.Passage
    var size: CGFloat = 15, stacked = false
    var body: some View {
        let author = Text(passage.author).font(.book(size - 1).smallCaps()).tracking(1.1), title = Text(passage.author == passage.item.title ? "" : passage.item.title).font(.book(size, italic: true))
        Text(stacked ? "\(author)\n\(title)" : "\(author)  \(title)").lineHeight(.exact(points: 21)).lineLimit(3).foregroundStyle(desk.look.faint.color).multilineTextAlignment(.leading)
    }
}

/// Words that name where you are, at the head of a page.
struct Running: View {
    @Environment(Desk.self) private var desk
    let words: String
    var on = false
    init(_ words: String, on: Bool = false) { self.words = words; self.on = on }
    var body: some View {
        // "I: Prejudices" is how a file says it. A page would put a point between them.
        let said = words.replacing(/^([IVXLC]+|\d+)[:.]\s+/) { "\($0.1) · " }
        // Garamond's small 1 is an I, so figures keep their ordinary shape.
        said.matches(of: /\d+|\D+/).reduce(Text("")) { so, m in Text("\(so)\(Text(String(m.0)).font(m.0.first!.isNumber ? .book(14) : .book(14).smallCaps()))") }.tracking(1.1).lineLimit(1).foregroundStyle(on ? desk.look.ink.color : desk.look.faint.color)
    }
}

/// A page that scrolls. Words fade out as they reach the head and the foot, and what hangs in the margins isn't cut off.
struct Column: ViewModifier {
    var foot: CGFloat = 28
    func body(content: Content) -> some View {
        content.scrollIndicators(.hidden).scrollClipDisabled().mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 14)
                Rectangle()
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: foot)
            }
            .padding(.horizontal, -28)
        }
    }
}

/// A thread's essay. It opens like a chapter, and what it quotes from your marks is printed in your red. Touch
/// those words and you go there.
struct Essay: View {
    let note: String, passages: [Commonplace.Passage], go: (String) -> Void

    var body: some View {
        let sources = passages.map { ($0.id, Self.bare($0.words)) }
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(note.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.enumerated()), id: \.offset) { i, p in
                let words = Self.rich(p)
                Paragraph(words: words, cut: Cut(size: 18, line: 26), opens: i == 0, follows: i > 0, marks: Self.quoted(String(words.characters), sources), touch: go)
            }
        }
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
