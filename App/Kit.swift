import SwiftUI

// One hand for the whole app. Screens use these and nothing else: no loose sizes, colours, springs or haptics.

extension Font {
    /// One scale for everything. 14 is the floor: smaller letters slow a reader down.
    static let display = Font.book(35), title = Font.book(28), heading = Font.book(22, .semibold)
    static let text = Font.book(18), small = Font.book(16), fine = Font.book(14)
    /// Words that name what's beside or below them.
    static let label = Font.book(16)
}

/// How a quotation is cut: a few words get large type and room, a long paragraph is set small and calm.
struct Cut: Hashable { let size: CGFloat, line: CGFloat
    private static let steps = [Cut(size: 44, line: 51), Cut(size: 33, line: 40), Cut(size: 25, line: 32), Cut(size: 19, line: 27), Cut(size: 17, line: 24)]
    /// Past this it's a paragraph, and set as one: justified, with its words broken where a printer would.
    static let paragraph = 330
    /// `alone` is for a page that holds nothing else. In company everything goes a step quieter.
    static func of(_ words: String, alone: Bool) -> Cut { steps[(words.count < 64 ? 0 : words.count < 150 ? 1 : words.count < paragraph ? 2 : 3) + (alone ? 0 : 1)] }
}

/// Distances, on the same four-point grid everywhere.
enum Gap { static let hair = 4.0, near = 8.0, step = 12.0, room = 20.0, wide = 32.0, page = 44.0 }

enum Motion {
    /// Something under your finger answering.
    static let touch = Animation.spring(duration: 0.14, bounce: 0)
    /// Things coming and going.
    static let settle = Animation.spring(duration: 0.24, bounce: 0)
    /// Something larger being uncovered.
    static let carry = Animation.spring(duration: 0.3, bounce: 0)
}

/// What you feel. Used sparingly: reading is quiet.
enum Feel {
    private static let soft = UIImpactFeedbackGenerator(style: .soft), light = UIImpactFeedbackGenerator(style: .light), step = UISelectionFeedbackGenerator()
    /// Ink going down on the page.
    static func mark() { soft.impactOccurred(intensity: 0.7) }
    /// A page passing.
    static func land() { soft.impactOccurred(intensity: 0.35) }
    /// Something kept or finished.
    static func keep() { light.impactOccurred(intensity: 0.8) }
    /// A slider passing a notch.
    static func notch() { step.selectionChanged() }
}

/// Every button gives a little under the finger.
struct Press: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.62 : 1).scaleEffect(configuration.isPressed ? 0.975 : 1).animation(Motion.touch, value: configuration.isPressed)
    }
}

/// A symbol you can tap, always 44 points across.
struct IconButton: View {
    @Environment(Desk.self) private var desk
    let name: String, symbol: String
    var quiet = false
    let action: () -> Void
    init(_ name: String, _ symbol: String, quiet: Bool = false, action: @escaping () -> Void) { self.name = name; self.symbol = symbol; self.quiet = quiet; self.action = action }
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 17, weight: .regular)).contentTransition(.symbolEffect(.replace)).frame(width: 44, height: 44).contentShape(.rect)
        }
        .buttonStyle(Press()).foregroundStyle(quiet ? desk.look.faint.color : desk.look.ink.color).accessibilityLabel(name)
    }
}

/// The one button that matters on a screen: ink, with paper-coloured words.
struct InkButton: View {
    @Environment(Desk.self) private var desk
    let words: String, action: () -> Void
    init(_ words: String, action: @escaping () -> Void) { self.words = words; self.action = action }
    var body: some View {
        Button(action: action) {
            Text(words).font(.book(18, .medium)).lineLimit(1).foregroundStyle(desk.look.paper.color).padding(.horizontal, 26).frame(minHeight: 48).background(desk.look.ink.color, in: .capsule)
        }.buttonStyle(Press())
    }
}

/// A printed rule.
struct Rule: View {
    @Environment(Desk.self) private var desk
    var body: some View { Rectangle().fill(desk.look.hair.color).frame(height: 0.5) }
}

struct Heading: View {
    @Environment(Desk.self) private var desk
    let words: String
    init(_ words: String) { self.words = words }
    var body: some View { Text(words).font(.label).foregroundStyle(desk.look.faint.color) }
}

/// One of a few words to choose from. The chosen one stands, the others step back.
struct Choice: View {
    @Environment(Desk.self) private var desk
    let words: String
    var on = false, font = Font.text, tracking = 0.0
    let action: () -> Void
    var body: some View {
        Button { if !on { Feel.notch() }; action() } label: {
            Text(words).font(font).tracking(tracking).lineLimit(1).foregroundStyle(on ? desk.look.ink.color : desk.look.faint.color).fixedSize()
                .frame(minHeight: 44).contentShape(.rect)
        }
        .buttonStyle(Press()).animation(Motion.touch, value: on).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Something you can do, said in a word.
struct Act: View {
    @Environment(Desk.self) private var desk
    let words: String
    var quiet = false, font = Font.small
    let action: () -> Void
    init(_ words: String, quiet: Bool = false, font: Font = .small, action: @escaping () -> Void) { self.words = words; self.quiet = quiet; self.font = font; self.action = action }
    var body: some View {
        Button(action: action) { Text(words).font(font).lineLimit(1).fixedSize().foregroundStyle(quiet ? desk.look.faint.color : desk.look.ink.color).frame(minHeight: 44).contentShape(.rect.inset(by: -8)) }.buttonStyle(Press())
    }
}

/// A value on a printed scale: a rule with notches you can feel, the longest one being where it started. The mark follows
/// your finger exactly; the value moves only from notch to notch.
struct Scale<Mark: View>: View {
    @Environment(Desk.self) private var desk
    let name: String, reading: String
    @Binding var value: Double
    let range: ClosedRange<Double>, step: Double
    var home: Double?
    /// How much of the rule to leave open around the mark.
    var clear = 11.0
    @ViewBuilder let mark: Mark
    @State private var hand: Double?            // where the finger holds the mark, 0 to 1
    @State private var began: Double?
    @State private var width = 1.0

    private var notches: Int { Int(((range.upperBound - range.lowerBound) / step).rounded()) }
    private func part(_ v: Double) -> Double { min(1, max(0, (v - range.lowerBound) / (range.upperBound - range.lowerBound))) }
    private var inset: Double { 11 }
    private func x(_ part: Double) -> Double { inset + part * (width - inset * 2) }

    var body: some View {
        let at = hand ?? part(value)
        Rules(at: x(at), clear: clear, notches: notches, home: home.map { Int((part($0) * Double(notches)).rounded()) }, inset: inset, ink: desk.look.ink.color, hair: desk.look.hair.mix(desk.look.ink, 0.12).color)
            .overlay(alignment: .leading) { mark.scaleEffect(hand == nil ? 1 : 1.25).animation(Motion.touch, value: hand == nil).frame(width: 60).offset(x: x(at) - 30).allowsHitTesting(false) }
            .frame(height: 44).contentShape(.rect)
            .onGeometryChange(for: Double.self) { $0.size.width } action: { width = max(1, $0) }
            .gesture(DragGesture(minimumDistance: 0).onChanged(drag).onEnded { _ in
                withAnimation(Motion.settle) { hand = nil }
                began = nil
            })
            .accessibilityElement().accessibilityLabel(name).accessibilityValue(reading)
            .accessibilityAdjustableAction { way in set(value + (way == .increment ? step : -step)) }
    }

    private func drag(_ g: DragGesture.Value) {
        let long = width - inset * 2
        if began == nil {
            // Take the mark where it is if you touched it; otherwise it comes to your finger.
            let from = part(value), touched = (g.startLocation.x - inset) / long
            began = abs(from - touched) * long < 26 ? from : touched
            withAnimation(Motion.touch) { hand = min(1, max(0, began!)) }
        }
        let now = min(1, max(0, began! + g.translation.width / long))
        if abs(g.translation.width) > 0 { hand = now }
        set(range.lowerBound + now * (range.upperBound - range.lowerBound))
    }
    private func set(_ v: Double) {
        let snapped = min(range.upperBound, max(range.lowerBound, range.lowerBound + ((v - range.lowerBound) / step).rounded() * step))
        guard abs(snapped - value) > step / 4 else { return }
        value = snapped
        home.map { abs($0 - snapped) < step / 4 } == true ? Feel.mark() : Feel.notch()
    }

    private struct Rules: View, Animatable {
        var at: Double
        let clear: Double, notches: Int, home: Int?, inset: Double, ink: Color, hair: Color
        var animatableData: Double { get { at } set { at = newValue } }
        var body: some View {
            Canvas { ctx, size in
                let mid = size.height / 2, long = size.width - inset * 2
                func line(_ a: CGPoint, _ b: CGPoint, _ colour: Color, _ w: Double) { ctx.stroke(Path { $0.move(to: a); $0.addLine(to: b) }, with: .color(colour), lineWidth: w) }
                if at - clear > inset { line(.init(x: inset, y: mid), .init(x: at - clear, y: mid), ink, 1) }
                if at + clear < size.width - inset { line(.init(x: at + clear, y: mid), .init(x: size.width - inset, y: mid), hair, 1) }
                for i in 0...max(1, notches) {
                    let x = inset + long * Double(i) / Double(max(1, notches)), tall = i == home ? 7.0 : 3.0
                    guard abs(x - at) > clear else { continue }
                    line(.init(x: x, y: mid - tall), .init(x: x, y: mid + tall), x < at ? ink : hair, i == home ? 1 : 0.5)
                }
            }
        }
    }
}
extension Scale where Mark == Dot {
    init(_ name: String, reading: String, value: Binding<Double>, in range: ClosedRange<Double>, step: Double, home: Double? = nil) {
        self.init(name: name, reading: reading, value: value, range: range, step: step, home: home) { Dot() }
    }
}
/// The plain mark on a scale: a drop of ink.
struct Dot: View {
    @Environment(Desk.self) private var desk
    var body: some View { Circle().fill(desk.look.ink.color).frame(width: 13, height: 13) }
}

extension View {
    /// Lines come and go softly at the edges of something that scrolls. Give the content the same margins, so nothing at rest is faded.
    func soft(top: Double, bottom: Double = 0) -> some View {
        mask { VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: top)
            Color.black
            if bottom > 0 { LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: bottom) }
        }.padding(.bottom, bottom > 0 ? 0 : -Gap.page) }
    }
}

/// Something small standing over the page: the page's colours the other way round, and nothing else. No box, no shadow.
struct Slip: ViewModifier {
    @Environment(Desk.self) private var desk
    func body(content: Content) -> some View { content.background(desk.look.paper.color) }
}

/// Something you can do, said large. The page has stepped back to make room for it.
struct Say: View {
    @Environment(Desk.self) private var desk
    let words: String, action: () -> Void
    init(_ words: String, action: @escaping () -> Void) { self.words = words; self.action = action }
    var body: some View { Button(action: action) { Text(words).font(.book(27)).foregroundStyle(desk.look.ink.color).lineLimit(1).fixedSize().frame(minHeight: 46).contentShape(.rect.inset(by: -6)) }.buttonStyle(Press()) }
}

/// A book, drawn as what it is: one long line of words. Black is what you've read, red is what you marked, and `now` is
/// where the fold is. What's behind you lies to the left of it and what's ahead to the right.
struct BookLine: View {
    @Environment(Desk.self) private var desk
    let progress: Double, marks: [ClosedRange<Double>], length: Double
    /// Where you are, across the space it's given.
    let now: Double
    var joints: [Double] = [], thick = 4.0
    var body: some View {
        Stroke(progress: progress, now: now, length: length, marks: marks, joints: joints, thick: thick, ink: desk.look.ink.color, ahead: desk.look.hair.mix(desk.look.ink, 0.1).color, red: desk.look.rubric.color).frame(height: thick).accessibilityHidden(true)
    }
    private struct Stroke: View, Animatable {
        var progress: Double, now: Double, length: Double
        let marks: [ClosedRange<Double>], joints: [Double], thick: Double, ink: Color, ahead: Color, red: Color
        var animatableData: AnimatablePair<Double, AnimatablePair<Double, Double>> { get { .init(progress, .init(now, length)) } set { progress = newValue.first; now = newValue.second.first; length = newValue.second.second } }
        var body: some View {
            Canvas { c, size in
                func x(_ at: Double) -> Double { now + (at - progress) * length }
                func lay(_ a: Double, _ b: Double, _ colour: Color) { c.fill(Path(CGRect(x: a, y: 0, width: max(0, b - a), height: thick)), with: .color(colour)) }
                lay(x(progress), x(1), ahead); lay(x(0), x(progress), ink)
                for m in marks { let mid = (x(m.lowerBound) + x(m.upperBound)) / 2, w = max(thick, x(m.upperBound) - x(m.lowerBound)); lay(mid - w / 2, mid + w / 2, red) }
                c.blendMode = .destinationOut
                for j in joints { c.fill(Path(CGRect(x: x(j) - 1, y: 0, width: 2, height: thick)), with: .color(.black)) }
            }
        }
    }
}

/// How things come and go: they're uncovered where they lie, from the fold outwards. Nothing slides and nothing is stacked.
struct Unfold: ViewModifier {
    var open: Double
    let from: Edge
    func body(content: Content) -> some View { content.clipShape(Part(open: open, from: from)) }
    private struct Part: Shape {
        var open: Double
        let from: Edge
        var animatableData: Double { get { open } set { open = newValue } }
        func path(in r: CGRect) -> Path {
            let w = r.width * open, h = r.height * open
            let part = switch from {
            case .leading: CGRect(x: r.minX, y: r.minY, width: w, height: r.height)
            case .trailing: CGRect(x: r.maxX - w, y: r.minY, width: w, height: r.height)
            case .top: CGRect(x: r.minX, y: r.minY, width: r.width, height: h)
            case .bottom: CGRect(x: r.minX, y: r.maxY - h, width: r.width, height: h)
            }
            return Path(part)
        }
    }
}
extension AnyTransition {
    static func unfold(_ from: Edge) -> AnyTransition { .modifier(active: Unfold(open: 0, from: from), identity: Unfold(open: 1, from: from)) }
}
