import SwiftUI

/// The cover of anything that came without one, in the manner of a publisher's series. Eight printed rules and one size of
/// type: who wrote it, what it's called, where it came from. The type never shrinks. A long title takes more room, and
/// the rules left over close up beneath it.
struct Jacket: View, Animatable {
    var author = "", title = "", source = ""
    let ground: Color, ink: Color, line: Color
    /// How many of the rules are down, for a cover that's still being made.
    var ruled = 8.0
    var animatableData: Double { get { ruled } set { ruled = newValue } }

    /// Who wrote it, short enough for a cover.
    nonisolated static func names(_ author: String) -> String {
        let people = author.split(separator: /\s*(?:[,;&]| and )\s*/).map(String.init).filter { !["Jr.", "Jr", "Sr.", "PhD", "MD"].contains($0) }
        return people.count > 2 ? "\(people[0]) and others" : people.joined(separator: " and ")
    }

    var body: some View {
        // Everything is a share of the cover's width, so a cover is the same drawing at every size.
        Canvas { page, size in Setting.of(author, title, source, measure: 100 / 9 - 2, height: 150 / 9 - 2).draw(on: page, at: CGPoint(x: size.width * 0.09, y: size.width * 0.09), type: size.width * 0.09, ink: ink, line: line, ruled: ruled) }
            .background(ground).aspectRatio(2 / 3, contentMode: .fit)
            .accessibilityHidden(true)
    }
}

/// Words and rules in their places, measured in ems. Worked out once and good for every size, so nothing moves as a cover grows.
struct Setting {
    enum Part { case author, title, source }
    var rules = [0.0], lines: [(words: String, base: Double, part: Part)] = []
    private let measure: Double
    private static let lead = 1.32, air = 0.66
    private static var known: [String: Setting] = [:]

    static func of(_ author: String, _ title: String, _ source: String, measure: Double, height: Double) -> Setting {
        let key = "\(author)\n\(title)\n\(source)\n\(measure) \(height)"
        if let known = known[key] { return known }
        let made = Setting(author, title, source, measure, height)
        known[key] = made
        return made
    }

    private init(_ author: String, _ title: String, _ source: String, _ measure: Double, _ height: Double) {
        self.measure = measure
        let by = Array(Self.break(author, measure, .author).prefix(3)), foot = Array(Self.break(source, measure, .source).prefix(3))
        func tall(_ n: Int) -> Double { n == 0 ? 0 : Double(n) * Self.lead + Self.air }
        let end = height - tall(foot.count)                                         // where the last rule goes
        let room = max(1, Int((end - tall(by.count) - Self.air - 5 * 0.33) / Self.lead))
        var name = Self.break(title, measure)
        // A title that won't fit gives up its subtitle before it gives up its ending.
        if name.count > room, let cut = title.firstIndex(where: { ":?–—".contains($0) }), title.distance(from: title.startIndex, to: cut) > 8 {
            name = Self.break((title[..<cut] + (title[cut] == "?" ? "?" : "")).trimmingCharacters(in: .whitespaces), measure)
        }
        if name.count > room { name = Array(name.prefix(room)); name[room - 1] = name[room - 1].trimmingCharacters(in: .punctuationCharacters) + "…" }

        var y = 0.0
        func put(_ block: [String], _ part: Part) { for (i, l) in block.enumerated() { lines.append((l, y + Self.air / 2 + Self.lead * Double(i) + 0.95, part)) } }
        for (block, part) in [(by, Part.author), (name, .title)] where !block.isEmpty { put(block, part); y += tall(block.count); rules.append(y) }
        let left = 8 - rules.count, step = (end - y) / Double(left)
        for i in 1...left { rules.append(y + step * Double(i)) }
        y = end; put(foot, .source)
    }

    func draw(on page: GraphicsContext, at corner: CGPoint, type: Double, ink: Color, line: Color, ruled: Double = 8) {
        for (i, y) in rules.enumerated() where Double(i) < ruled {
            page.fill(Path(CGRect(x: corner.x, y: ((corner.y + y * type) * 2).rounded() / 2, width: measure * type * min(1, ruled - Double(i)), height: 0.5)), with: .color(line))
        }
        for l in lines {
            let words = page.resolve(Text(l.words).font(Font(Self.face(l.part, type))).foregroundStyle(ink))
            page.draw(words, at: CGPoint(x: corner.x, y: corner.y + l.base * type - words.firstBaseline(in: words.measure(in: CGSize(width: 9999, height: 999)))), anchor: .topLeading)
        }
    }

    /// A title broken into even lines, for setting on its own.
    static func even(_ title: String, _ measure: Double) -> String { `break`(title, measure).joined(separator: "\n") }

    /// Titles stand upright; names lean.
    private static func face(_ part: Part, _ size: Double) -> UIFont { .garamond(size, italic: part == .author) }

    /// The fewest lines that will do, as even as they'll go, without leaving a small word hanging at the end of one.
    private static func `break`(_ s: String, _ measure: Double, _ part: Part = .title) -> [String] {
        let font = face(part, 11), room = 11 * measure
        func wide(_ s: String) -> Double { (s as NSString).size(withAttributes: [.font: font]).width }
        var bits: [(text: String, gap: String)] = []
        for word in s.split(whereSeparator: \.isWhitespace) {
            var rest = String(word), gap = " "
            while wide(rest) > room {
                // Break a very long word where it already has a hyphen, or failing that where a printer would put one.
                let hyphen = rest.indices.dropFirst().last { "-–—/.".contains(rest[$0]) && $0 < rest.index(before: rest.endIndex) && wide(String(rest[...$0])) <= room }
                if let hyphen { bits.append((String(rest[...hyphen]), gap)); rest = String(rest[rest.index(after: hyphen)...]) }
                else {
                    var cut = rest.count - 1
                    while cut > 1, wide(rest.prefix(cut) + "-") > room { cut -= 1 }
                    let nice = CFStringGetHyphenationLocationBeforeIndex(rest as CFString, cut + 1, CFRange(location: 0, length: (rest as NSString).length), 0, Locale(identifier: "en_US") as CFLocale, nil)
                    if nice > 1 { cut = nice }
                    bits.append((rest.prefix(cut) + "-", gap)); rest = String(rest.dropFirst(cut))
                }
                gap = ""
            }
            bits.append((rest, gap))
        }
        guard !bits.isEmpty else { return [] }
        func run(_ a: Int, _ b: Int) -> String { bits[a...b].enumerated().map { $0 == 0 ? $1.text : $1.gap + $1.text }.joined() }
        let small: Set = ["a", "an", "the", "of", "to", "in", "on", "and", "or", "is", "are", "for", "by", "at", "with", "as", "from", "that", "&"]
        var best: [(count: Int, cost: Double, from: Int)] = [(0, 0, 0)]
        for end in bits.indices {
            var pick = (count: Int.max, cost: Double.infinity, from: end)
            for start in stride(from: end, through: 0, by: -1) {
                let w = wide(run(start, end))
                if w > room, start < end { break }
                let last = end == bits.count - 1, slack = (room - w) / room
                let cost = best[start].cost + slack * slack * (last ? 0.6 : 1) + (!last && small.contains(bits[end].text.lowercased()) ? 0.12 : 0)
                let count = best[start].count + 1
                if count < pick.count || (count == pick.count && cost < pick.cost) { pick = (count, cost, start) }
            }
            best.append(pick)
        }
        var out: [String] = [], at = bits.count
        while at > 0 { out.insert(run(best[at].from, at - 1), at: 0); at = best[at].from }
        return out
    }
}

extension UIFont {
    /// The app's Garamond, for places `Font.book` can't reach. Sizes are given as they look, as they are there.
    static func garamond(_ size: CGFloat, italic: Bool = false) -> UIFont {
        let axes: [NSNumber: NSNumber] = [0x77676874: NSNumber(value: size < 17 ? 440 : 420)]
        return UIFont(descriptor: UIFontDescriptor(fontAttributes: [.family: "EB Garamond", .face: italic ? "Italic" : "Regular", UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): axes]), size: size * 1.19)
    }
}
