import CoreText
import SwiftUI

/// A paragraph set the way the reader's page sets one: justified, every line ending chosen with the whole paragraph in
/// mind, words broken where a printer would break them, punctuation hung in the margins.
final class Composition {
    struct Line { let set: CTLine, at: CGPoint, wide: CGFloat, from: Int, to: Int }
    private(set) var lines: [Line] = []
    private(set) var height: CGFloat = 0
    private(set) var middle: CGFloat = 0
    /// How uneven it came out. Lower is better.
    private(set) var cost = 0.0

    /// A way of ending a line: where its words stop, where the next one starts, and whether a word was broken to do it.
    private struct Break { let end: Int, next: Int, hyphen: Bool }

    private init(_ words: NSAttributedString, cut: Cut, measure: CGFloat, follows: Bool) {
        let font = words.length == 0 ? CTFontCreateWithName("EBGaramond" as CFString, cut.size, nil) : words.attribute(.font, at: words.length - 1, effectiveRange: nil) as! CTFont
        let text = words.string as NSString, n = text.length, em = CTFontGetSize(font), lead = cut.line
        middle = Self.middle(font)
        let ascent = CTFontGetAscent(font), descent = CTFontGetDescent(font), foot = lead / 2 + (ascent - descent) / 2

        // Every place a line could end.
        let whole = CTLineCreateWithAttributedString(words)
        func x(_ i: Int) -> CGFloat { CTLineGetOffsetForStringIndex(whole, i, nil) }
        var breaks = [Break(end: 0, next: 0, hyphen: false)], from = 0
        for i in 0...n {
            let c = i < n ? text.character(at: i) : 32
            guard c == 32 || c == 0x2014 || c == 0x2D || c == 0x2013 else { continue }
            let word = NSRange(location: from, length: i - from)
            if word.length > 5 {
                let s = text.substring(with: word) as CFString
                var k = word.length - 2, found: [Int] = []
                while k > 2, case let at = CFStringGetHyphenationLocationBeforeIndex(s, k, CFRange(location: 0, length: word.length), 0, Self.english, nil), at != kCFNotFound, at > 1 { if at < k { found.append(at) }; k = at }
                breaks += found.reversed().map { Break(end: from + $0, next: from + $0, hyphen: true) }
            }
            breaks.append(c == 32 ? Break(end: i, next: min(n, i + 1), hyphen: false) : Break(end: i + 1, next: i + 1, hyphen: false))
            from = i + 1
        }

        // Then the set of endings that leaves the spaces most even, taking the paragraph as a whole.
        let xs = breaks.map { (end: x($0.end), next: x($0.next)) }, dash = Self.wide("-", font), space = Self.wide(" ", font)
        var spaces = [Int](repeating: 0, count: n + 1)
        for i in 0..<n { spaces[i + 1] = spaces[i] + (text.character(at: i) == 32 ? 1 : 0) }
        // What may hang in the margins, measured once: the whole sum below is made of these.
        let outer = Dictionary(uniqueKeysWithValues: ",.’”-".utf16.map { ($0, Self.wide(String(utf16CodeUnits: [$0], count: 1), font) * 0.62) })
        let inner = Dictionary(uniqueKeysWithValues: "“‘".utf16.map { ($0, Self.wide(String(utf16CodeUnits: [$0], count: 1), font) * 0.8) })
        let hangs = breaks.map { $0.hyphen ? dash * 0.62 : $0.end > 0 ? outer[text.character(at: $0.end - 1)] ?? 0 : 0 }, leans = breaks.map { $0.next < n ? inner[text.character(at: $0.next)] ?? 0 : 0 }
        /// Set in a little where one paragraph follows another.
        func dent(_ line: Int) -> CGFloat { follows && line == 0 ? em : 0 }
        func room(_ line: Int) -> CGFloat { measure - dent(line) }
        struct Way { var cost: Double, from: Int, line: Int }
        var best: [[Int: Way]] = Array(repeating: [:], count: breaks.count)
        best[0][0] = Way(cost: 0, from: -1, line: 0)
        for j in 1..<max(2, breaks.count) where j < breaks.count {
            let b = breaks[j], last = j == breaks.count - 1
            for i in stride(from: j - 1, through: 0, by: -1) {
                let natural = xs[j].end - xs[i].next + (b.hyphen ? dash : 0)
                if natural > measure * 1.12 { break }
                let gaps = max(0, spaces[b.end] - spaces[min(b.end, breaks[i].next)])
                for (line, way) in best[i] {
                    let slack = room(line) + hangs[j] + leans[i] - natural, r = slack / (max(0.5, CGFloat(gaps)) * space)
                    guard r > -0.24 || (gaps == 0 && slack > -1) else { continue }
                    let bad = last && r > 0 ? (natural < measure * 0.14 ? 30 : 0) : pow(Double(r < 0 ? -r / 0.24 : r / 0.75), 3) * 100
                    var cost = pow(1 + bad, 2)
                    if b.hyphen { cost += 3600; if breaks[i].hyphen { cost += 9000 } }
                    if way.cost + cost < best[j][line + 1]?.cost ?? .infinity { best[j][line + 1] = Way(cost: way.cost + cost, from: i, line: line) }
                }
            }
        }

        // Set them, sharing out what's left of each line between its words.
        var ends: [Int] = []
        if let (_, way) = best[breaks.count - 1].min(by: { $0.value.cost < $1.value.cost }) {
            cost = way.cost
            var at = breaks.count - 1, step = way
            while step.from >= 0 { ends.append(at); at = step.from; guard step.line > 0 || at > 0, let before = best[at][step.line] else { break }; step = before }
        }
        var behind = 0
        for (k, j) in ends.reversed().enumerated() {
            let b = breaks[j], from = breaks[behind].next, last = j == breaks.count - 1, left = leans[behind]
            behind = j
            guard b.end > from else { continue }
            let run = NSMutableAttributedString(attributedString: words.attributedSubstring(from: NSRange(location: from, length: b.end - from)))
            if b.hyphen { run.append(NSAttributedString(string: "-", attributes: run.attributes(at: run.length - 1, effectiveRange: nil))) }
            let natural = CTLineGetTypographicBounds(CTLineCreateWithAttributedString(run), nil, nil, nil), slack = room(k) + hangs[j] + left - natural
            let gaps = spaces[b.end] - spaces[from]
            if gaps > 0, !last || slack < 0 { for i in from..<b.end where text.character(at: i) == 32 { run.addAttribute(.kern, value: slack / CGFloat(gaps), range: NSRange(location: i - from, length: 1)) } }
            let at = CGPoint(x: dent(k) - left, y: foot + CGFloat(k) * lead)
            let set = CTLineCreateWithAttributedString(run)
            lines.append(Line(set: set, at: at, wide: CTLineGetTypographicBounds(set, nil, nil, nil), from: from, to: b.end))
        }
        height = CGFloat(lines.count) * lead
    }

    func print(in cg: CGContext, inset: CGFloat, ink: Look.RGB) {
        cg.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        cg.setFillColor(UIColor(ink.color).cgColor)
        for line in lines { cg.textPosition = CGPoint(x: line.at.x + inset, y: line.at.y + inset); CTLineDraw(line.set, cg) }
    }

    static let ink = NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String)
    private static let english = Locale(identifier: "en_US") as CFLocale
    static func wide(_ s: String, _ font: CTFont) -> CGFloat { CTLineGetTypographicBounds(CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: font])), nil, nil, nil) }

    /// How far above the line they stand on the middle of a face's letters is, from the top of a d to the foot of a p.
    static func middle(_ font: CTFont) -> CGFloat {
        var glyphs = [CGGlyph](repeating: 0, count: 2)
        CTFontGetGlyphsForCharacters(font, Array("dp".utf16), &glyphs, 2)
        return CTFontGetBoundingRectsForGlyphs(font, .horizontal, glyphs, nil, 2).midY
    }

    // MARK: Setting words once

    private struct Key: Hashable { let words: String, cut: Cut, measure: CGFloat, follows: Bool }
    private static var known: [Key: Composition] = [:]

    static func of(_ words: String, cut: Cut, measure: CGFloat, follows: Bool = false, fonts: Font.Context) -> Composition {
        let key = Key(words: words, cut: cut, measure: measure, follows: follows)
        if let set = known[key] { return set }
        let set = Composition(NSAttributedString(string: words, attributes: [.font: Font.book(cut.size).resolve(in: fonts).ctFont, ink: true]), cut: cut, measure: measure, follows: follows)
        known[key] = set
        return set
    }
}

/// A paragraph, highlighted or not.
struct Paragraph: View {
    @Environment(Desk.self) private var desk
    @Environment(\.fontResolutionContext) private var fonts
    @Environment(\.measure) private var measure
    let words: String, cut: Cut
    /// It follows another paragraph.
    var follows = false
    var hue: Hue?, on: Look.RGB?, sweep = false

    var body: some View {
        let set = Composition.of(words, cut: cut, measure: measure, follows: follows, fonts: fonts), ink = desk.look.ink, edge = cut.size
        Canvas { page, _ in page.withCGContext { set.print(in: $0, inset: edge, ink: ink) } }.padding(-edge)      // room for what hangs in the margin
            .frame(width: measure, height: set.height, alignment: .topLeading)
            .background(alignment: .topLeading) {
                if let hue {
                    // Flush with both edges, as it is on the page.
                    Strokes(lines: set.lines.map { l in
                        let a = abs(l.at.x) < 9 ? 0 : l.at.x, b = abs(l.at.x + l.wide - measure) < 9 ? measure : l.at.x + l.wide
                        return CGRect(x: a, y: l.at.y - set.middle - cut.line / 2, width: b - a, height: cut.line)
                    }, hue: hue, on: on, sweep: sweep)
                }
            }
            .accessibilityElement().accessibilityLabel(words)
    }
}

/// Highlights words set in the ordinary way.
struct Highlit: ViewModifier {
    let hue: Hue, line: Double, face: CTFont
    var on: Look.RGB?, sweep = false
    /// How far the first line reaches out into the margin.
    var hang = 0.0
    func body(content: Content) -> some View {
        content.backgroundPreferenceValue(Text.LayoutKey.self) { set in
            GeometryReader { g in
                let middle = Composition.middle(face), space = Composition.wide(" ", face)
                Strokes(lines: set.flatMap { t in t.layout.enumerated().map { i, l in
                    // A line that was turned still has its last space.
                    let b = l.typographicBounds, at = g[t.origin]
                    return CGRect(x: at.x + b.rect.minX, y: at.y + b.origin.y - middle - line / 2, width: b.width - (i < t.layout.count - 1 ? space : 0), height: line)
                } }.enumerated().map { i, r in i == 0 ? CGRect(x: r.minX - hang, y: r.minY, width: r.width + hang, height: r.height) : r }, hue: hue, on: on, sweep: sweep)
            }
        }
    }
}

/// What a marker leaves: one stroke to a line, behind the words.
struct Strokes: View {
    @Environment(Desk.self) private var desk
    @Environment(\.accessibilityReduceMotion) private var calm
    let lines: [CGRect], hue: Hue
    /// What it's drawn on. Usually the white everything but the book lies on.
    var on: Look.RGB?
    /// Drawn as you watch. Otherwise it's already there.
    var sweep = false
    @State private var down = false
    var body: some View {
        Marks(lines: lines, far: !sweep || calm || down ? 1 : 0).fill(desk.look.marker(hue, on: on ?? desk.look.sheet).color)
            .animation(.linear(duration: 0.28), value: down).onAppear { down = true }.accessibilityHidden(true)
    }
    private struct Marks: Shape {
        let lines: [CGRect]
        var far: Double
        var animatableData: Double { get { far } set { far = newValue } }
        func path(in _: CGRect) -> Path {
            Path { p in
                for (i, l) in lines.enumerated() {
                    let t = min(1, max(0, far * Double(lines.count) - Double(i)))
                    if t > 0 { p.addRoundedRect(in: CGRect(x: l.minX - 3, y: l.minY + 1, width: (l.width + 6) * t, height: l.height - 2), cornerSize: .init(width: 4, height: 4)) }
                }
            }
        }
    }
}

extension EnvironmentValues {
    /// How long a line is on this page. The same inside and out, as in the reader.
    @Entry var measure: CGFloat = 395.5
}
