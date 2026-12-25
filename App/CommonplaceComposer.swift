import CoreText
import SwiftUI

/// A paragraph set the way the reader's page sets one: justified, every line ending chosen with the whole paragraph in
/// mind, words broken where a printer would break them, punctuation hung in the margins. It can open with a capital three
/// lines deep, and knows which of its letters you marked, so they can be printed in red.
final class Composition {
    struct Line { let set: CTLine, at: CGPoint, from: Int, to: Int }
    struct Stretch { let at: CGRect, id: String }
    private(set) var lines: [Line] = []
    /// Where each marked stretch lies, a piece to a line, for a finger to find.
    private(set) var stretches: [Stretch] = []
    /// How many letters the longest marked stretch has.
    private(set) var marked = 0
    private(set) var capital: (set: CTLine, at: CGPoint, red: Bool)?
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
            capital = (letter, CGPoint(x: -box.minX - 1.5, y: foot + 2 * lead), marks.contains { $0.0.location == 0 })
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
                let from = first ? 0 : l.at.x + a
                stretches.append(Stretch(at: CGRect(x: from - 3, y: l.at.y - foot, width: l.at.x + b - from + 6, height: lead), id: id))
            }
            marked = max(marked, range.length)
        }
    }

    /// Print it. The red has soaked in as far as letter `front` of each marked stretch.
    func print(in cg: CGContext, inset: CGFloat, ink: Look.RGB, red: Look.RGB, front: Double) {
        cg.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        func put(_ run: CTRun, _ at: CGPoint, _ glyphs: Range<Int>, _ colour: Look.RGB) {
            guard !glyphs.isEmpty else { return }
            cg.setFillColor(UIColor(colour.color).cgColor)
            cg.textPosition = CGPoint(x: at.x + inset, y: at.y + inset)
            CTRunDraw(run, cg, CFRange(location: glyphs.lowerBound, length: glyphs.count))
        }
        if let capital { for run in CTLineGetGlyphRuns(capital.set) as! [CTRun] { put(run, capital.at, 0..<CTRunGetGlyphCount(run), capital.red ? ink.mix(red, soaked(0, front)) : ink) } }
        for line in lines {
            for run in CTLineGetGlyphRuns(line.set) as! [CTRun] {
                let n = CTRunGetGlyphCount(run)
                guard front > 0, let start = (CTRunGetAttributes(run) as NSDictionary)[Self.red] as? Int else { put(run, line.at, 0..<n, ink); continue }
                var letters = [CFIndex](repeating: 0, count: n)
                CTRunGetStringIndices(run, CFRange(location: 0, length: 0), &letters)
                let depths = letters.map { soaked(line.from + $0 - start, front) }, wet = depths.firstIndex { $0 < 1 } ?? n, clear = depths.firstIndex { $0 == 0 } ?? n
                put(run, line.at, 0..<wet, red)
                for i in wet..<max(wet, clear) { put(run, line.at, i..<i + 1, ink.mix(red, depths[i])) }
                put(run, line.at, max(wet, clear)..<n, ink)
            }
        }
    }

    static let ink = NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String)
    /// On a marked letter: where its stretch begins.
    private static let red = NSAttributedString.Key("rubric")
    private static let english = Locale(identifier: "en_US") as CFLocale
    static func wide(_ s: String, _ font: CTFont) -> CGFloat { CTLineGetTypographicBounds(CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: font])), nil, nil, nil) }

    // MARK: Setting words once

    private struct Key: Hashable { let words: String, cut: Cut, measure: CGFloat, opens, follows: Bool, marks: [NSRange] }
    private static var known: [Key: Composition] = [:]

    /// `words` may lean on *italics*. `marks` are stretches of them to be printed in red, each with a name of its own.
    static func of(_ words: AttributedString, cut: Cut, measure: CGFloat, opens: Bool = false, follows: Bool = false, marks: [(NSRange, String)] = [], fonts: Font.Context) -> Composition {
        // Only a letter can stand as a capital. An essay that starts with a quotation starts plainly.
        let opens = opens && words.characters.first?.isUppercase == true
        let key = Key(words: String(words.characters), cut: cut, measure: measure, opens: opens, follows: follows, marks: marks.map(\.0))
        if let set = known[key] { return set }
        let roman = Font.book(cut.size).resolve(in: fonts).ctFont, italic = Font.book(cut.size, italic: true).resolve(in: fonts).ctFont
        let text = NSMutableAttributedString()
        for run in words.runs { text.append(NSAttributedString(string: String(words[run.range].characters), attributes: [.font: run.inlinePresentationIntent?.contains(.emphasized) == true ? italic : roman, ink: true])) }
        for (range, _) in marks { text.addAttribute(red, value: range.location, range: range) }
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
    @Environment(\.fontResolutionContext) private var fonts
    @Environment(\.measure) private var measure
    let words: AttributedString, cut: Cut
    /// It begins something, or it follows another paragraph.
    var opens = false, follows = false
    var marks: [(NSRange, String)] = [], red = true, sweep = false
    var touch: ((String) -> Void)?

    var body: some View {
        let set = Composition.of(words, cut: cut, measure: measure, opens: opens, follows: follows, marks: marks, fonts: fonts)
        Soak(letters: set.marked, red: red, sweep: sweep) { Print(set: set, edge: cut.size, front: $0) }
            .overlay(alignment: .topLeading) {
                if let touch { ForEach(Array(set.stretches.enumerated()), id: \.offset) { _, s in Color.clear.contentShape(.rect).frame(width: s.at.width, height: s.at.height).offset(x: s.at.minX, y: s.at.minY).onTapGesture { touch(s.id) } } }
            }
            .frame(width: measure, height: set.height, alignment: .topLeading)
            .accessibilityElement().accessibilityLabel(String(words.characters))
    }

    private struct Print: View, Animatable {
        @Environment(Desk.self) private var desk
        let set: Composition, edge: CGFloat
        var front: Double
        var animatableData: Double { get { front } set { front = newValue } }
        var body: some View {
            let ink = desk.look.ink, red = desk.look.rubric
            Canvas { page, _ in page.withCGContext { set.print(in: $0, inset: edge, ink: ink, red: red, front: front) } }.padding(-edge)      // room for what hangs in the margin
        }
    }
}

/// Red soaking into words from the first letter to the last, a few letters still damp at its edge, as it does on the page.
struct Soak<Words: View>: View {
    @Environment(\.accessibilityReduceMotion) private var calm
    let letters: Int, red: Bool
    /// Let it soak in as you watch. Otherwise it's already there.
    var sweep = false
    /// The words, with the red as far as the letter it's given.
    @ViewBuilder let words: (Double) -> Words
    @State private var down = false

    var body: some View {
        let far = Double(letters + 18), on = red && (down || !sweep)
        words(on ? far : 0).animation(calm ? nil : on ? .linear(duration: min(0.85, far / 170)) : .easeOut(duration: 0.2), value: on).onAppear { down = true }
    }
}
/// How red letter `i` is when the red has reached `front`.
nonisolated func soaked(_ i: Int, _ front: Double) -> Double { min(1, max(0, (front - Double(i)) / 18)) }

extension EnvironmentValues {
    /// How long a line is on this page. The same inside and out, as in the reader.
    @Entry var measure: CGFloat = 395.5
}
