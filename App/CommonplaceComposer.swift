import CoreText
import SwiftUI

/// A paragraph set the way the reader's page sets one: justified, every line ending chosen with the whole paragraph in
/// mind, words broken where a printer would break them, punctuation hung in the margins. It can open with a capital three
/// lines deep, and knows where each marked stretch lies so the highlighter can go under it.
final class Composition {
    struct Line { let set: CTLine, at: CGPoint, from: Int, to: Int }
    struct Stroke { let at: CGRect, id: String }
    private(set) var lines: [Line] = []
    private(set) var strokes: [Stroke] = []
    private(set) var capital: (set: CTLine, at: CGPoint)?
    private(set) var height: CGFloat = 0
    /// How uneven it came out. Lower is better.
    private(set) var cost = 0.0

    /// A way of ending a line: where its words stop, where the next one starts, and whether a word was broken to do it.
    private struct Break { let end: Int, next: Int, hyphen: Bool }

    private init(_ words: NSAttributedString, cut: Cut, measure: CGFloat, opens: Bool, follows: Bool, marks: [(NSRange, String)]) {
        let font = words.length == 0 ? CTFontCreateWithName("EBGaramond" as CFString, cut.size, nil) : words.attribute(.font, at: words.length - 1, effectiveRange: nil) as! CTFont
        let text = words.string as NSString, n = text.length, em = CTFontGetSize(font), lead = cut.line
        let ascent = CTFontGetAscent(font), descent = CTFontGetDescent(font), foot = lead / 2 + (ascent - descent) / 2

        // The capital stands with its foot on the third line and its head level with the first.
        var start = 0, indent: CGFloat = 0
        if opens, n > 1, text.substring(to: 1).first!.isUppercase {
            let cap = CTFontGetCapHeight(font) / em, big = CTFontCreateCopyWithAttributes(font, (2 * lead + cap * em) / cap, nil, nil)
            let letter = CTLineCreateWithAttributedString(NSAttributedString(string: text.substring(to: 1), attributes: [.font: big, Self.ink: true])), box = CTLineGetBoundsWithOptions(letter, .useGlyphPathBounds)
            capital = (letter, CGPoint(x: -box.minX - 1.5, y: foot + 2 * lead))
            indent = box.width + em * 0.32; start = 1
        }

        // Every place a line could end.
        let whole = CTLineCreateWithAttributedString(words)
        func x(_ i: Int) -> CGFloat { CTLineGetOffsetForStringIndex(whole, i, nil) }
        var breaks = [Break(end: start, next: start, hyphen: false)], from = start
        for i in start...n {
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
        /// Beside the capital, or set in a little where one paragraph follows another.
        func dent(_ line: Int) -> CGFloat { capital != nil ? (line < 3 ? indent : 0) : follows && line == 0 ? em : 0 }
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
            lines.append(Line(set: CTLineCreateWithAttributedString(run), at: at, from: from, to: b.end))
        }
        height = CGFloat(max(lines.count, capital == nil ? 0 : 3)) * lead

        for (range, id) in marks {
            for (k, l) in lines.enumerated() where l.from < range.upperBound && l.to > range.location {
                let a = CTLineGetOffsetForStringIndex(l.set, max(range.location, l.from) - l.from, nil)
                let b = range.upperBound >= l.to ? CTLineGetTypographicBounds(l.set, nil, nil, nil) : CTLineGetOffsetForStringIndex(l.set, range.upperBound - l.from, nil)
                // A stretch that begins with the capital takes the capital in.
                let first = k == 0 && range.location == 0 && capital != nil
                strokes.append(Stroke(at: Pen.stroke(from: first ? -2 : l.at.x + a, to: l.at.x + b, base: l.at.y, cut: cut), id: id))
            }
        }
    }

    static let ink = NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String)
    private static let english = Locale(identifier: "en_US") as CFLocale
    static func wide(_ s: String, _ font: CTFont) -> CGFloat { CTLineGetTypographicBounds(CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: font])), nil, nil, nil) }

    // MARK: Setting words once

    private struct Key: Hashable { let words: String, cut: Cut, measure: CGFloat, opens, follows: Bool, marks: [NSRange] }
    private static var known: [Key: Composition] = [:]

    /// `words` may lean on *italics*. `marks` are stretches of them to be washed, each with a name of its own.
    static func of(_ words: AttributedString, cut: Cut, measure: CGFloat, opens: Bool = false, follows: Bool = false, marks: [(NSRange, String)] = [], fonts: Font.Context) -> Composition {
        // Only a letter can stand as a capital. An essay that starts with a quotation starts plainly.
        let opens = opens && words.characters.first?.isUppercase == true
        let key = Key(words: String(words.characters), cut: cut, measure: measure, opens: opens, follows: follows, marks: marks.map(\.0))
        if let set = known[key] { return set }
        let roman = Font.book(cut.size).resolve(in: fonts).ctFont, italic = Font.book(cut.size, italic: true).resolve(in: fonts).ctFont
        let text = NSMutableAttributedString()
        for run in words.runs { text.append(NSAttributedString(string: String(words[run.range].characters), attributes: [.font: run.inlinePresentationIntent?.contains(.emphasized) == true ? italic : roman, ink: true])) }
        func made(_ text: NSAttributedString) -> Composition { Composition(text, cut: cut, measure: measure, opens: opens, follows: follows, marks: marks) }
        var best: Composition?
        // After the capital come small capitals, as a chapter begins: two to four words of them, whichever sets best.
        if opens, let phrase = text.string.firstMatch(of: /^\S+(?:\s+[^\s,;:.!?—“]+){1,3}/) {
            let caps = Font.book(cut.size).lowercaseSmallCaps().resolve(in: fonts).ctFont, said = String(phrase.0)
            for end in said.indices.filter({ said[$0].isWhitespace }).dropFirst() + [said.endIndex] {
                let tried = NSMutableAttributedString(attributedString: text)
                tried.addAttributes([.font: caps, .kern: cut.size * 0.05], range: NSRange(location: 0, length: said[..<end].utf16.count))
                let one = made(tried)
                if one.cost < best?.cost ?? .infinity { best = one }
            }
        }
        let set = best ?? made(text)
        known[key] = set
        return set
    }
}

/// A paragraph on the page. Touching a marked stretch says which one.
struct Paragraph: View {
    @Environment(Desk.self) private var desk
    @Environment(\.fontResolutionContext) private var fonts
    @Environment(\.measure) private var measure
    let words: AttributedString, cut: Cut
    /// It begins something, or it follows another paragraph.
    var opens = false, follows = false
    var marks: [(NSRange, String)] = [], washed = true, sweep = false
    var touch: ((String) -> Void)?

    var body: some View {
        let set = Composition.of(words, cut: cut, measure: measure, opens: opens, follows: follows, marks: marks, fonts: fonts), edge = cut.size
        Canvas { page, _ in
            page.withCGContext { cg in
                cg.setFillColor(UIColor(desk.look.ink.color).cgColor)
                cg.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
                for (line, at) in set.lines.map({ ($0.set, $0.at) }) + (set.capital.map { [($0.set, $0.at)] } ?? []) { cg.textPosition = CGPoint(x: at.x + edge, y: at.y + edge); CTLineDraw(line, cg) }
            }
        }
        .padding(-edge)             // room for what hangs in the margin
        .background(alignment: .topLeading) { if washed, !set.strokes.isEmpty { Pen(strokes: set.strokes.map(\.at), sweep: sweep).transition(.opacity) } }
        .overlay(alignment: .topLeading) {
            if let touch { ForEach(Array(set.strokes.enumerated()), id: \.offset) { _, s in Color.clear.contentShape(.rect).frame(width: s.at.width, height: s.at.height).offset(x: s.at.minX, y: s.at.minY).onTapGesture { touch(s.id) } } }
        }
        .frame(width: measure, height: set.height, alignment: .topLeading)
        .accessibilityElement().accessibilityLabel(String(words.characters))
    }
}

/// The highlighter. One stroke to a line, laid under the ink, the ink of it pooling a little where a stroke begins and ends.
struct Pen: View {
    @Environment(Desk.self) private var desk
    let strokes: [CGRect]
    /// Lay it down as you watch, line after line at one speed. Otherwise it's already there.
    var sweep = false
    @State private var down = false

    var body: some View {
        let total = strokes.reduce(0) { $0 + $1.width }, speed = max(1500, total / 0.55)
        ZStack(alignment: .topLeading) {
            ForEach(Array(strokes.enumerated()), id: \.offset) { i, s in
                let before = strokes.prefix(i).reduce(0) { $0 + $1.width }
                UnevenRoundedRectangle(cornerRadii: .init(topLeading: 3, bottomLeading: 2, bottomTrailing: 4, topTrailing: 2))
                    .fill(LinearGradient(stops: [.init(color: desk.look.pool.color, location: 0), .init(color: desk.look.wash.color, location: min(0.5, 7 / s.width)), .init(color: desk.look.wash.color, location: max(0.5, 1 - 9 / s.width)), .init(color: desk.look.pool.color, location: 1)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: s.width, height: s.height)
                    .scaleEffect(x: down || !sweep ? 1 : 0.001, anchor: .leading)
                    .animation(.timingCurve(0.3, 0.1, 0.5, 1, duration: s.width / speed).delay(before / speed), value: down)
                    .offset(x: s.minX, y: s.minY)
            }
        }
        .frame(width: 0, height: 0, alignment: .topLeading)
        .onAppear { down = true }.allowsHitTesting(false).accessibilityHidden(true)
    }

    /// Where a stroke lies, for words that stand on `base`. It never quite touches the lines above and below.
    static func stroke(from: CGFloat, to: CGFloat, base: CGFloat, cut: Cut) -> CGRect {
        let tall = min(cut.size * 1.24, cut.line * 0.9), over = max(2.5, cut.size * 0.11)
        return CGRect(x: from - over, y: base - cut.size * 0.36 - tall / 2, width: to - from + over * 2 + cut.size * 0.04, height: tall)
    }
}

extension EnvironmentValues {
    /// How long a line is on this page. The same inside and out, as in the reader.
    @Entry var measure: CGFloat = 395.5
}
