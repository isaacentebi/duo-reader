import SwiftUI

/// The highlighter, laid under the ink one line at a time, the way the page itself does it.
struct Wash: ViewModifier {
    /// A stretch inside a longer text that is washed on its own.
    struct Stretch: TextAttribute {}

    let size: CGFloat
    var on = true
    /// Lay it down as you watch, from the first word to the last. Otherwise it's already there.
    var sweep = false
    /// Only the marked stretches, not the whole text.
    var stretches = false
    /// An opening quotation mark in the margin, which the first line has to reach out to.
    var hang: CGFloat = 0

    func body(content: Content) -> some View {
        content.backgroundPreferenceValue(Text.LayoutKey.self) { texts in
            if on, let text = texts.first {
                GeometryReader { geo in Strokes(lines: lines(text.layout), sweep: sweep).offset(x: geo[text.origin].x, y: geo[text.origin].y) }.transition(.opacity)
            }
        }
    }

    private func lines(_ layout: Text.Layout) -> [CGRect] {
        var out: [CGRect] = []
        for (n, line) in layout.enumerated() {
            var from: CGFloat?, to: CGFloat = 0
            let base = line.typographicBounds.origin.y
            func end() { if let f = from { let l = f - 3 - (n == 0 ? hang : 0); out.append(CGRect(x: l, y: base - size * 0.93, width: to - l + 3, height: size * 1.26)) }; from = nil }
            for run in line {
                guard !stretches || run[Stretch.self] != nil else { end(); continue }
                let r = run.typographicBounds.rect
                from = from ?? r.minX; to = r.maxX
                // The space a line was broken at has no ink over it, so it gets no wash under it.
                if n < layout.count - 1, run == line.last, let space = run.last?.typographicBounds.width, space < size * 0.31 { to -= space }
            }
            end()
        }
        return out
    }
    private struct Strokes: View {
        @Environment(Desk.self) private var desk
        let lines: [CGRect], sweep: Bool
        @State private var laid = false
        var body: some View {
            Strips(lines: lines, laid: laid || !sweep ? 1 : 0).fill(desk.look.wash.color).onAppear { withAnimation(Motion.carry) { laid = true } }
        }
    }
    private struct Strips: Shape {
        let lines: [CGRect]
        var laid: Double
        var animatableData: Double { get { laid } set { laid = newValue } }
        func path(in _: CGRect) -> Path {
            var path = Path(), left = lines.reduce(0) { $0 + $1.width } * min(1, laid)
            for l in lines where left > 0.5 { path.addRoundedRect(in: CGRect(x: l.minX, y: l.minY, width: min(left, l.width), height: l.height), cornerSize: CGSize(width: 3, height: 3)); left -= l.width }
            return path
        }
    }
}

/// Breaks lines so they come out even and no word is left alone on the last, the way a title page is set by hand.
struct Even: Layout {
    /// The narrowest it may go, as a part of the column. A paragraph gives a little; a title gives a lot.
    var least = 0.45
    /// Knowing the words and their font lets the breaks be worked out without laying the text out over and over.
    var type: CTTypesetter?
    /// Text that would run past this many lines is cut off, and keeps the full column.
    var most = Int.max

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
        if type == nil || Int(full) <= most { while high - low > 3 { let mid = (low + high) / 2; if height(mid) > full + 0.5 { low = mid } else { high = mid } } }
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

/// A passage, set by its length. `washed` has the highlighter across it.
struct Quotation: View {
    @Environment(\.fontResolutionContext) private var fonts
    let words: String, cut: Cut
    var washed = false, sweep = true
    var lines: Int?

    var body: some View {
        // An opening quotation mark stands out in the margin, so the letters line up beneath each other.
        let mark = words.first.flatMap { "“‘".contains($0) ? String($0) : nil }, hang = mark == nil ? 0 : cut.size * (mark == "‘" ? 0.25 : 0.43)
        let said = mark == nil ? words : String(words.dropFirst()), font = Font.book(cut.size)
        let text = Text(said).font(font).lineHeight(.exact(points: cut.line)).multilineTextAlignment(.leading).lineLimit(lines)
            .modifier(Wash(size: cut.size, on: washed, sweep: sweep, hang: hang))
            .overlay(alignment: .topLeading) { if let mark { Text(mark).font(font).lineHeight(.exact(points: cut.line)).fixedSize().offset(x: -hang) } }
        Group {
            if said.count < 330, !said.contains("\n") {
                Even(type: CTTypesetterCreateWithAttributedString(NSAttributedString(string: said, attributes: [.font: font.resolve(in: fonts).ctFont])), most: lines ?? .max) { text }
            } else { text }
        }
        .accessibilityElement().accessibilityLabel(words)
    }
}

/// Whose words they are: the author in small capitals, the book in italic. In a narrow column each gets a line.
struct Source: View {
    @Environment(Desk.self) private var desk
    let passage: Commonplace.Passage
    var font = Font.fine, stacked = false
    var body: some View {
        let author = Text(passage.author).font(font.lowercaseSmallCaps()).tracking(0.7), title = Text(passage.author == passage.item.title ? "" : passage.item.title).italic()
        Text(stacked ? "\(author)\n\(title)" : "\(author)  \(title)").font(font).lineHeight(.exact(points: stacked ? 21 : 22)).lineLimit(3)
            .foregroundStyle(desk.look.faint.color).multilineTextAlignment(.leading)
    }
}

/// A column that scrolls. It cuts off at the top and bottom of the page but not at the sides, where washes and quotation marks hang out.
struct Column: ViewModifier {
    private struct Slot: Shape { func path(in r: CGRect) -> Path { Path(r.insetBy(dx: -Gap.wide, dy: 0)) } }
    func body(content: Content) -> some View { content.scrollIndicators(.hidden).scrollClipDisabled().clipShape(Slot()) }
}

/// A thread's note. Wherever it quotes something you marked, your highlighter is under the words, and touching them goes there.
struct Essay: View {
    @Environment(Desk.self) private var desk
    let note: String, passages: [Commonplace.Passage], go: (String) -> Void
    var size: CGFloat = 18, line: CGFloat = 28

    var body: some View {
        let sources = passages.map { ($0.id, Self.bare($0.words)) }
        VStack(alignment: .leading, spacing: line * 0.6) {
            ForEach(Array(note.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.enumerated()), id: \.offset) { _, p in
                Even(least: 0.92) { set(p, sources).font(.book(size)).lineHeight(.exact(points: line)).modifier(Wash(size: size, stretches: true)) }
            }
        }
        .environment(\.openURL, OpenURLAction { url in
            guard url.scheme == "passage" else { return .systemAction }
            go(url.lastPathComponent); return .handled
        })
    }
    private static func bare(_ s: String) -> String { String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }) }
    private static func rich(_ s: String) -> AttributedString { (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible))) ?? AttributedString(s) }

    private func set(_ s: String, _ sources: [(String, String)]) -> Text {
        var out = Text(""), at = s.startIndex
        for m in s.matches(of: /“([^”]+)”/) {
            let parts = m.1.replacing("...", with: "…").split(separator: "…").map { Self.bare(String($0)) }.filter { !$0.isEmpty }
            guard m.1.count > 8, let from = sources.first(where: { s in !parts.isEmpty && parts.allSatisfy(s.1.contains) }) else { continue }
            var words = Self.rich(String(m.1))
            words.link = URL(string: "passage://p/\(from.0)"); words.foregroundColor = desk.look.ink.color
            out = Text("\(out)\(Text(Self.rich(String(s[at..<m.range.lowerBound]) + "“")))\(Text(words).customAttribute(Wash.Stretch()))")
            at = m.1.endIndex
        }
        return Text("\(out)\(Text(Self.rich(String(s[at...]))))")
    }
}

/// The dip where two pages meet.
struct Fold: View {
    @Environment(Desk.self) private var desk
    var body: some View {
        LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: (desk.look.night ? Color.white : .black).opacity(0.035), location: 0.5), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing)
            .frame(width: 56).frame(maxWidth: .infinity).ignoresSafeArea().allowsHitTesting(false)
    }
}
