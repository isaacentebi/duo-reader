import SwiftUI

/// The companion's one mark: a printed rule that comes alive. It lies still when there's nothing to say, a slow swell runs
/// along it while it thinks, and it moves with your voice, or its own.
struct InkLine: View {
    enum Mood { case still, thinking, listening, speaking }
    @Environment(Desk.self) private var desk
    @Environment(\.accessibilityReduceMotion) private var calm
    let mood: Mood
    var level: () -> Float = { 0 }
    /// Carries the line smoothly from one moment to the next.
    private final class Hand { var at: Date?, phase = 0.0, height = 0.0, swell = 0.0 }
    @State private var hand = Hand()

    var body: some View {
        TimelineView(.animation(paused: mood == .still)) { time in
            Canvas { ctx, size in
                let dt = min(0.05, max(0, hand.at.map { time.date.timeIntervalSince($0) } ?? 0))
                hand.at = time.date
                let loud = Double(level())
                let goal: Double = switch mood { case .still: 0; case .thinking: 0; case .listening: 0.07 + loud * 0.93; case .speaking: 0.2 + loud * 0.6 }
                // Quick to rise, slow to fall, like breath.
                hand.height += (goal - hand.height) * (1 - exp(-dt * (goal > hand.height ? 14 : 5)))
                hand.swell += ((mood == .thinking ? 1 : 0) - hand.swell) * (1 - exp(-dt * 5))
                hand.phase += dt * (mood == .speaking ? 4.2 : 3)
                let mid = size.height / 2, tall = mid - 2, n = max(24, Int(size.width / 3)), p = hand.phase
                func y(_ u: Double) -> Double {
                    let window = pow(sin(.pi * u), 1.6)
                    let voice = hand.height * (0.62 * sin(u * 13 - p * 1.7) + 0.38 * sin(u * 21 + p * 1.1) * sin(u * 5 - p * 0.6))
                    // One swell, there and back.
                    let where_ = 0.5 - 0.34 * cos(p * 0.62), d = (u - where_) / 0.13
                    return (voice + hand.swell * 0.62 * exp(-d * d) * sin((u - where_) * 26 - p * 2.2)) * window * tall
                }
                if calm {
                    let thick = 1 + (hand.height * 5) + hand.swell
                    return ctx.fill(Path(roundedRect: CGRect(x: 0, y: mid - thick / 2, width: size.width, height: thick), cornerRadius: thick / 2), with: .color(desk.look.ink.color))
                }
                // A pen's line: fuller where it swings, fine where it rests, running out to nothing at both ends.
                var top: [CGPoint] = [], under: [CGPoint] = []
                for i in 0...n {
                    let u = Double(i) / Double(n), h = y(u), half = (0.55 + min(1.1, abs(h) * 0.075)) * min(1, sin(.pi * u) * 7 + 0.25)
                    top.append(.init(x: u * size.width, y: mid + h - half)); under.append(.init(x: u * size.width, y: mid + h + half))
                }
                ctx.fill(Path { $0.addLines(top + under.reversed()); $0.closeSubpath() }, with: .color(desk.look.ink.color))
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: Ink going down

/// Marks words as highlighted.
struct Amber: TextAttribute {}

/// Words as ink puts them on paper. The highlighter goes under them, one stroke to a line, pooling a little where it begins
/// and ends, exactly as on the page of the book. New words darken from left to right, a phrase at a time, however the
/// network delivers them.
struct Inked: TextRenderer {
    static let soft = 26.0              // how many letters are still drying
    var front = 1e6                     // how far the ink has got, in letters
    var base = 0                        // letters before this one are dry whatever the front says
    var shift = 0.0                     // how far behind the front the rest begin
    let wash: Color, pool: Color
    let line: Double                    // the height of a line
    let middle: Double                  // how far the middle of the letters sits above the line they stand on
    let gap: Double                     // the width of a space
    var animatableData: Double { get { front } set { front = newValue } }
    var displayPadding: EdgeInsets { .init(top: 8, leading: 0, bottom: 8, trailing: 0) }     // any at the sides would widen the lines

    init(_ look: Look, font: UIFont, line: Double, front: Double = 1e6, base: Int = 0, shift: Double = 0) {
        wash = look.wash.color; pool = look.pool.color; self.line = line; self.front = front; self.base = base; self.shift = shift
        middle = (font.ascender + font.descender) / 2
        gap = (" " as NSString).size(withAttributes: [.font: font]).width
    }

    /// How dry a letter is, from 0, not there yet, to 1.
    private func dry(_ i: Int) -> Double {
        if i < base { return 1 }
        let t = min(1, max(0, (front - shift - Double(i)) / Self.soft))
        return t * t * (3 - 2 * t)
    }

    func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
        var i = 0
        for row in layout {
            var under: (left: Double, right: Double, before: Double, last: Double)?, n = i
            for run in row {
                if run[Amber.self] != nil {
                    for letter in run where dry(n) > 0.4 {
                        let r = letter.typographicBounds.rect
                        if r.width > 0 { under = (min(under?.left ?? r.minX, r.minX), r.maxX, r.minX, r.width) }
                        n += 1
                    }
                } else { n += run.count }
            }
            // The pen lifts at the last word, not at the space after it.
            if let under { stroke(under.left, abs(under.last - gap) < gap * 0.06 ? under.before : under.right, row.origin.y, in: ctx) }
            for run in row {
                if dry(i + run.count) == 1 { ctx.draw(run); i += run.count; continue }
                for letter in run {
                    let t = dry(i)
                    i += 1
                    guard t > 0 else { continue }
                    var wet = ctx
                    wet.opacity = t
                    wet.draw(letter)
                }
            }
        }
    }

    private func stroke(_ left: Double, _ right: Double, _ base: Double, in ctx: GraphicsContext) {
        let box = CGRect(x: left - 2.5, y: base - middle - line * 0.42, width: right - left + 5, height: line * 0.88)
        let shape = UnevenRoundedRectangle(topLeadingRadius: 3, bottomLeadingRadius: 2, bottomTrailingRadius: 4, topTrailingRadius: 2).path(in: box)
        let a = min(0.5, 7 / box.width), b = max(0.5, 1 - 9 / box.width)
        ctx.fill(shape, with: .linearGradient(Gradient(stops: [.init(color: pool, location: 0), .init(color: wash, location: a), .init(color: wash, location: b), .init(color: pool, location: 1)]),
                                              startPoint: CGPoint(x: box.minX, y: 0), endPoint: CGPoint(x: box.maxX, y: 0)))
    }
}

extension Look {
    /// The type on the page, for setting words beside it: the reader's face at the reader's size and weight.
    func type(_ points: Double? = nil, bold: Bool = false, italic: Bool = false) -> UIFont {
        let size = (points ?? self.size) * face.scale, key = "\(face.rawValue) \(size) \(boldness) \(night) \(bold) \(italic)"
        if let known = Self.cut[key] { return known }
        let made: UIFont
        switch face {
        case .garamond, .literata:
            let plain = face == .garamond ? 400 + boldness * 200 - (night ? 15 : 0) : 340 + boldness * 240 - (night ? 20 : 0)
            var axes: [NSNumber: NSNumber] = [0x77676874: NSNumber(value: min(800, plain + (bold ? 170 : 0)))]
            if face == .literata { axes[0x6F70737A] = NSNumber(value: min(72, max(7, size * 0.6))) }
            made = UIFont(descriptor: UIFontDescriptor(fontAttributes: [.family: face.name, .face: italic ? "Italic" : "Regular", UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): axes]), size: size)
        default:
            let plain = face == .newYork ? UIFont.systemFont(ofSize: size).fontDescriptor.withDesign(.serif)! : UIFontDescriptor(name: face.name, size: size)
            let traits: UIFontDescriptor.SymbolicTraits = [bold ? .traitBold : [], italic ? .traitItalic : []]
            made = UIFont(descriptor: plain.withSymbolicTraits(traits) ?? plain, size: size)
        }
        Self.cut[key] = made
        return made
    }
    private static var cut: [String: UIFont] = [:]
}
