import SwiftUI

// One hand for the whole app. Screens use these and nothing else: no loose sizes, colours, springs or haptics.

extension Font {
    /// One scale for everything. 14 is the floor: smaller letters slow a reader down.
    static let display = Font.book(35), title = Font.book(28), heading = Font.book(22, .semibold)
    static let text = Font.book(18), small = Font.book(16), fine = Font.book(14)
    /// Labels that sit above things, in true small capitals. Give them `tracking(1.2)`, or use `Heading`.
    static let label = Font.book(15).smallCaps()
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
    static let touch = Animation.spring(duration: 0.2, bounce: 0)
    /// Things coming and going.
    static let settle = Animation.spring(duration: 0.34, bounce: 0)
    /// A page, a book or a card moving through space.
    static let carry = Animation.spring(duration: 0.48, bounce: 0.06)
}

/// What you feel. Used sparingly: reading is quiet.
enum Feel {
    private static let soft = UIImpactFeedbackGenerator(style: .soft), light = UIImpactFeedbackGenerator(style: .light), step = UISelectionFeedbackGenerator()
    /// Ink going down on the page.
    static func mark() { soft.impactOccurred(intensity: 0.7) }
    /// A sheet landing.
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
            Text(words).font(.book(18, .medium)).foregroundStyle(desk.look.paper.color).padding(.horizontal, 26).frame(minHeight: 48).background(desk.look.ink.color, in: .capsule)
        }.buttonStyle(Press())
    }
}

/// A choice you can tap, outlined; `on` draws it in full ink.
struct Chip: View {
    @Environment(Desk.self) private var desk
    let words: String
    var on = false, font = Font.small
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(words).font(font).lineLimit(1).padding(.horizontal, 15).frame(minHeight: 40)
                .overlay { Capsule().strokeBorder(on ? desk.look.ink.color : desk.look.hair.color, lineWidth: on ? 1.25 : 0.75) }.contentShape(.capsule)
        }.buttonStyle(Press()).accessibilityAddTraits(on ? .isSelected : [])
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
    var body: some View { Text(words).font(.label).tracking(1.2).foregroundStyle(desk.look.faint.color) }
}

/// A slip of paper lying on the page.
struct Slip: ViewModifier {
    @Environment(Desk.self) private var desk
    func body(content: Content) -> some View {
        let night = desk.look.night
        content.background {
            RoundedRectangle(cornerRadius: 12).fill(desk.look.leaf.color)
                .shadow(color: .black.opacity(night ? 0.4 : 0.05), radius: 2, y: 1).shadow(color: .black.opacity(night ? 0.5 : 0.1), radius: 30, y: 14)
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(desk.look.hair.color.opacity(0.7), lineWidth: 0.5) }
        }
    }
}
