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

/// Words as ink puts them on paper. New words darken from left to right, a phrase at a time, however the network delivers them.
struct Inked: TextRenderer {
    static let soft = 26.0              // how many letters are still drying
    var front = 1e6                     // how far the ink has got, in letters
    var base = 0                        // letters before this one are dry whatever the front says
    var shift = 0.0                     // how far behind the front the rest begin
    var animatableData: Double { get { front } set { front = newValue } }
    var displayPadding: EdgeInsets { .init(top: 8, leading: 0, bottom: 8, trailing: 0) }     // any at the sides would widen the lines

    /// How dry a letter is, from 0, not there yet, to 1.
    private func dry(_ i: Int) -> Double {
        if i < base { return 1 }
        let t = min(1, max(0, (front - shift - Double(i)) / Self.soft))
        return t * t * (3 - 2 * t)
    }

    func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
        var i = 0
        for row in layout {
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
}

extension Look {
    /// The type on the page, for setting words beside it: the reader's face at the reader's size and weight.
    func type(_ points: Double? = nil, bold: Bool = false, italic: Bool = false) -> UIFont {
        let size = (points ?? self.size) * face.scale, key = "\(face.rawValue) \(size) \(boldness) \(night) \(bold) \(italic)"
        if let known = Self.cut[key] { return known }
        let made = face.font(size, weight: face.weight(boldness, night: night), bold: bold, italic: italic)
        Self.cut[key] = made
        return made
    }
    private static var cut: [String: UIFont] = [:]
}

extension Look.Face {
    /// `size` is the size of the letters themselves, already scaled.
    func font(_ size: Double, weight: Double?, bold: Bool = false, italic: Bool = false) -> UIFont {
        if let weight {
            let axes: [NSNumber: NSNumber] = [0x77676874: NSNumber(value: min(800, weight + (bold ? 170 : 0))), 0x6F70737A: NSNumber(value: min(72, max(7, size * 0.6)))]
            return UIFont(descriptor: UIFontDescriptor(fontAttributes: [.family: family, .face: italic ? "Italic" : "Regular", UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): axes]), size: size)
        }
        let plain = self == .newYork ? UIFont.systemFont(ofSize: size).fontDescriptor.withDesign(.serif)! : UIFontDescriptor(fontAttributes: [.family: family])
        let traits: UIFontDescriptor.SymbolicTraits = [bold ? .traitBold : [], italic ? .traitItalic : []]
        return UIFont(descriptor: plain.withSymbolicTraits(traits) ?? plain, size: size)
    }
}
