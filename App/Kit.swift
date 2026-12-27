import SwiftUI

// One hand for the whole app. Screens use these and nothing else: no loose sizes, colours, springs or haptics.

extension Font {
    /// Two voices. `Font.book` is for the book's own words and nothing else. The app, and whoever you talk to in it, speaks
    /// in the iPhone's type, so one can't be taken for the other.
    static func ui(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight) }
    static let display = ui(32, .bold), title = ui(26, .bold), heading = ui(20, .semibold)
    static let text = ui(17), small = ui(15), fine = ui(13)
    /// Words that name what's beside or below them.
    static let label = ui(15, .semibold)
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
enum Gap { static let hair = 4.0, near = 8.0, step = 12.0, room = 20.0, wide = 32.0, page = 44.0
    /// From the edge of a card to what's on it.
    static let side = 22.0
}

enum Motion {
    /// Something under your finger answering.
    static let touch = Animation.spring(duration: 0.14, bounce: 0)
    /// Things coming and going.
    static let settle = Animation.spring(duration: 0.24, bounce: 0)
    /// Something larger coming over the page.
    static let carry = Animation.spring(duration: 0.34, bounce: 0)
    /// A book opening.
    static let open = Animation.spring(duration: 0.36, bounce: 0)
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

/// A round button standing on a card.
struct RoundButton: View {
    @Environment(Desk.self) private var desk
    let name: String, symbol: String, action: () -> Void
    init(_ name: String, _ symbol: String, action: @escaping () -> Void) { self.name = name; self.symbol = symbol; self.action = action }
    var body: some View { Button(action: action) { RoundFace(symbol: symbol) }.buttonStyle(Press()).accessibilityLabel(name) }
}
struct RoundFace: View {
    @Environment(Desk.self) private var desk
    let symbol: String
    var body: some View { Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).accessibilityHidden(true).foregroundStyle(desk.look.faint.color).frame(width: 32, height: 32).background(desk.look.well.color, in: .circle).frame(width: 44, height: 44).contentShape(.rect) }
}

/// The head of a card: what it is, and the way out, always in the same two places.
struct Head<Tools: View>: View {
    @Environment(Desk.self) private var desk
    let words: String, close: (() -> Void)?
    @ViewBuilder let tools: Tools
    init(_ words: String, close: (() -> Void)?, @ViewBuilder tools: () -> Tools = { EmptyView() }) { self.words = words; self.close = close; self.tools = tools() }
    var body: some View {
        HStack(spacing: 0) {
            Text(words).font(.heading).lineLimit(1).accessibilityAddTraits(.isHeader)
            Spacer(minLength: Gap.step)
            tools
            if let close { RoundButton("Close", "xmark", action: close) }
        }
        .foregroundStyle(desk.look.ink.color).padding(.leading, Gap.side).padding(.trailing, Gap.side - 6).frame(height: 44).padding(.top, 16).padding(.bottom, Gap.near)
    }
}

/// The one button that matters on a screen: ink, with paper-coloured words.
struct InkButton: View {
    @Environment(Desk.self) private var desk
    let words: String, action: () -> Void
    init(_ words: String, action: @escaping () -> Void) { self.words = words; self.action = action }
    var body: some View {
        Button(action: action) {
            Text(words).font(.ui(17, .semibold)).lineLimit(1).foregroundStyle(desk.look.paper.color).padding(.horizontal, 24).frame(minHeight: 48).background(desk.look.ink.color, in: .capsule)
        }.buttonStyle(Press())
    }
}

extension View {
    /// All of a box you write in takes the touch, not only its line of words.
    func writes(_ pen: FocusState<Bool>.Binding) -> some View { contentShape(.rect).onTapGesture { pen.wrappedValue = true } }
    /// The keyboard is there from the start. Something still on its way off the screen can hold it back for a moment, so it's asked
    /// for until it comes.
    func ready(_ pen: FocusState<Bool>.Binding, if so: Bool) -> some View {
        task(id: so) {
            guard so else { return }
            for _ in 0..<12 where !pen.wrappedValue { pen.wrappedValue = true; try? await Task.sleep(for: .milliseconds(80)) }
        }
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

/// One of a few words to choose from. The chosen one is filled in.
struct Choice: View {
    @Environment(Desk.self) private var desk
    let words: String
    var on = false, font = Font.ui(15, .medium), tracking = 0.0
    let action: () -> Void
    var body: some View {
        Button { if !on { Feel.notch() }; action() } label: {
            Text(words).font(font).tracking(tracking).lineLimit(1).foregroundStyle(on ? desk.look.sheet.color : desk.look.ink.color).fixedSize()
                .padding(.horizontal, 14).frame(minHeight: 34).background(on ? desk.look.ink.color : desk.look.well.color, in: .capsule).frame(minHeight: 44).contentShape(.rect)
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

/// A book, drawn as what it is: one long line of words. Black is what you've read, what you marked has its marker's
/// colour, and `now` is where the fold is. What's behind you lies to the left of it and what's ahead to the right.
struct BookLine: View {
    /// A highlight along the line, from 0 to 1.
    struct Stretch { let at: ClosedRange<Double>, hue: Hue }
    @Environment(Desk.self) private var desk
    let progress: Double, marks: [Stretch], length: Double
    /// Where you are, across the space it's given.
    let now: Double
    var joints: [Double] = [], thick = 4.0
    var body: some View {
        Stroke(progress: progress, now: now, length: length, marks: marks, joints: joints, thick: thick, ink: desk.look.ink.color, ahead: desk.look.hair.mix(desk.look.ink, 0.1).color).frame(height: thick).accessibilityHidden(true)
    }
    private struct Stroke: View, Animatable {
        var progress: Double, now: Double, length: Double
        let marks: [Stretch], joints: [Double], thick: Double, ink: Color, ahead: Color
        var animatableData: AnimatablePair<Double, AnimatablePair<Double, Double>> { get { .init(progress, .init(now, length)) } set { progress = newValue.first; now = newValue.second.first; length = newValue.second.second } }
        var body: some View {
            Canvas { c, size in
                func x(_ at: Double) -> Double { now + (at - progress) * length }
                func lay(_ a: Double, _ b: Double, _ colour: Color) { c.fill(Path(CGRect(x: a, y: 0, width: max(0, b - a), height: thick)), with: .color(colour)) }
                lay(x(progress), x(1), ahead); lay(x(0), x(progress), ink)
                for m in marks { let mid = (x(m.at.lowerBound) + x(m.at.upperBound)) / 2, w = max(thick, x(m.at.upperBound) - x(m.at.lowerBound)); lay(mid - w / 2, mid + w / 2, m.hue.bright.color) }
                c.blendMode = .destinationOut
                for j in joints { c.fill(Path(CGRect(x: x(j) - 1, y: 0, width: 2, height: thick)), with: .color(.black)) }
            }
        }
    }
}

extension Font {
    /// Something you can touch, in a word: a title in a list, or a thing to do.
    static let word = Font.ui(17)
}

extension Motion {
    /// One screen giving way to another. What's going goes first, so two sets of words are never read at once.
    static let leave = Animation.easeOut(duration: 0.08), come = Animation.easeOut(duration: 0.12).delay(0.08)
}

extension Cut {
    /// A quotation among others, or with a page to itself. Short ones are a little larger; none of them shouts.
    static func calm(_ words: String, alone: Bool = false) -> Cut {
        let n = words.count
        return alone ? (n < 90 ? Cut(size: 24, line: 32) : n < paragraph ? Cut(size: 21, line: 29) : Cut(size: 18, line: 26)) : (n < 90 ? Cut(size: 19, line: 26) : Cut(size: 17, line: 24))
    }
}

/// Where the camera is, on this screen and this way up. iOS says so a moment after the screen has changed, and until then goes
/// on about the last one. Whatever stood around it would be drawn in the wrong place and then moved, so what iOS says is
/// remembered, and only believed once it has stopped changing its mind.
@Observable final class Camera {
    static let shared = Camera()
    /// What iOS is saying now.
    struct Word: Hashable { let pose: String, at: [Double] }
    private var known = UserDefaults.standard.dictionary(forKey: "cameras") as? [String: [Double]] ?? [:]

    static func word(_ geo: GeometryProxy) -> Word {
        let edge = geo.safeAreaInsets, at = geo.reservedRegions(kind: .occlusion).first?.frame.offsetBy(dx: edge.leading, dy: edge.top)
        return Word(pose: "\(Int(geo.size.width + edge.leading + edge.trailing)) \(Int(geo.size.height + edge.top + edge.bottom)) \(Int(edge.leading)) \(Int(edge.trailing))", at: at.map { [$0.minX, $0.minY, $0.width, $0.height] } ?? [])
    }
    func hear(_ word: Word) async {
        try? await Task.sleep(for: .milliseconds(400))
        guard !Task.isCancelled, known[word.pose] != word.at else { return }
        known[word.pose] = word.at
        UserDefaults.standard.set(known, forKey: "cameras")
    }
    /// `lens` is the camera when it's at the top, among the titles and controls. `clear` is how much it takes from the page, the
    /// same whichever way round a sideways phone is held. `sure` is false until this screen has been seen once.
    func at(_ geo: GeometryProxy) -> (lens: CGRect?, clear: Double?, sure: Bool) {
        let word = Self.word(geo), at = known[word.pose] ?? word.at, tall = geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom
        guard at.count == 4 else { return (nil, nil, known[word.pose] != nil) }
        let r = CGRect(x: at[0], y: at[1], width: at[2], height: at[3]), clear = min(r.maxY, tall - r.minY)
        return (r.minY < 60 ? r : nil, clear < 100 ? clear : nil, known[word.pose] != nil)
    }
}

/// The screen in your hand: how big it is, where the fold runs, and the margins. They're the reader's own.
struct Span: Equatable {
    let size: CGSize, spread: Bool, side: Double, top: Double
    /// The camera, when it's in the way.
    let lens: CGRect?
    init(size: CGSize, spread: Bool, side: Double, top: Double, lens: CGRect?) { (self.size, self.spread, self.side, self.top, self.lens) = (size, spread, side, top, lens) }
    /// Leaves room down the side for the controls.
    static let rail = 62.0
    var railed: Span { Span(size: CGSize(width: size.width - Self.rail * (spread ? 2 : 1), height: size.height), spread: spread, side: spread ? 40 : Gap.side, top: spread ? 30 : max(26, head), lens: lens) }
    var facing: Span { Span(size: size, spread: spread, side: side, top: 30, lens: lens) }
    /// Where the middle of the controls is, and where they begin.
    var railAt: CGPoint { Self.rail(lens, across: size.width) }
    /// Always on the right: under the camera if it's there, and at the top if it isn't.
    static func rail(_ lens: CGRect?, across: Double) -> CGPoint { lens.flatMap { $0.midX > across / 2 ? CGPoint(x: $0.midX, y: $0.maxY + 14) : nil } ?? CGPoint(x: across - 38, y: 14) }
    /// Held sideways, the camera can be over the title. How far down that pushes it.
    var head: Double { lens.map { $0.midX < size.width / 2 ? $0.maxY + 6 : 0 } ?? 0 }

    init(_ geo: GeometryProxy, inner: Bool) {
        let edge = geo.safeAreaInsets
        size = CGSize(width: geo.size.width + edge.leading + edge.trailing, height: geo.size.height + edge.top + edge.bottom)
        spread = inner && size.width > size.height
        side = spread ? 40 : inner ? 50 : 35.25
        lens = Camera.shared.at(geo).lens
        top = inner ? 44 : lens.map { $0.maxY + 6 } ?? edge.top + 24
    }
    /// A page: half the open phone, or all of the closed one. And how long a line of words on it is.
    var page: Double { spread ? size.width / 2 : size.width }
    var measure: Double { page - side * 2 }
    /// A list runs in two columns with the fold between them, or in one. And how wide each is, and what's between.
    var columns: Int { size.width - side * 2 > 500 ? 2 : 1 }
    var gap: Double { spread ? side * 2 : 44 }
    var column: Double { (size.width - side * 2 - gap * Double(columns - 1)) / Double(columns) }
    var grid: [GridItem] { Array(repeating: GridItem(.fixed(column), spacing: gap, alignment: .topLeading), count: columns) }
}

/// The name of the thing you're looking at.
struct Name: View {
    let words: String
    init(_ words: String) { self.words = words }
    var body: some View { Text(words).font(.title).multilineTextAlignment(.leading).accessibilityAddTraits(.isHeader) }
}

extension Item {
    /// How long it is, in letters. Something with no words in it, like a scan, is guessed at from its pages.
    var size: Double { let l = lengths ?? []; return Double(max(l.reduce(0, +), l.count * 600, 1200)) }
    /// How far through a place is, 0 to 1.
    func along(_ section: Int, _ offset: Int) -> Double { min(1, Double((lengths ?? []).prefix(section).reduce(0, +) + offset) / size) }
    /// The highlights along its line.
    var stretches: [BookLine.Stretch] { marks.compactMap { m in m.shade.map { let a = along(m.section, m.start); return .init(at: a...max(a, along(m.section, m.end)), hue: $0) } } }
    var writers: String { author.writers }
    /// How long to draw its line, when the longest here is `room`. A line grows with the square root of its book, so a novel
    /// and an essay can share a screen.
    func drawn(in room: Double, longest: Double) -> Double { max(24, room * sqrt(size / longest)) }
}
