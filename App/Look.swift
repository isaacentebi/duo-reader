import SwiftUI

/// How the page looks. One set of choices, used by the page, the library and the conversation alike.
nonisolated struct Look: Codable, Equatable {
    enum Stock: String, Codable, CaseIterable { case book = "Book", white = "White", ink = "E-ink", dusk = "Dusk", night = "Night" }
    enum Face: String, Codable, CaseIterable {
        case garamond = "Garamond", newsreader = "Newsreader", alegreya = "Alegreya", baskerville = "Baskerville", literata = "Literata", source = "Source Serif", charter = "Charter", iowan = "Iowan", palatino = "Palatino", newYork = "New York", athelas = "Athelas", hanken = "Hanken", avenir = "Avenir"
        private var cut: (family: String, scale: Double, light: Double?) {
            switch self {
            case .garamond: ("EB Garamond", 1.19, 400)
            case .newsreader: ("Newsreader", 1.12, 380)
            case .alegreya: ("Alegreya", 1.07, 400)
            case .baskerville: ("Baskerville", 1.17, nil)
            case .literata: ("Literata", 1, 340)
            case .source: ("Source Serif 4", 1.01, 355)
            case .charter: ("Charter", 1.02, nil)
            case .iowan: ("Iowan Old Style", 1.02, nil)
            case .palatino: ("Palatino", 1.03, nil)
            case .newYork: ("ui-serif", 1.02, nil)
            case .athelas: ("Athelas", 1.12, nil)
            case .hanken: ("Hanken Grotesk", 0.97, 340)
            case .avenir: ("Avenir Next", 0.96, nil)
            }
        }
        var family: String { cut.family }
        var css: String { self == .newYork ? "ui-serif" : "'\(cut.family)'" }
        /// Size for size these look alike: each is scaled so its small letters stand as tall as the others'.
        var scale: Double { cut.scale }
        /// Faces that come with every weight, and where on that scale the lightest setting falls. The rest have one weight.
        var light: Double? { cut.light }
        func weight(_ boldness: Double, night: Bool) -> Double? { light.map { $0 + boldness * 220 - (night ? 18 : 0) } }       // light letters on dark look heavier than they are
        /// Has real small capitals and raised figures, drawn rather than shrunk.
        var complete: Bool { [.garamond, .literata, .alegreya, .source].contains(self) }
    }

    var stock = Stock.book
    var light: Double?              // nil follows the iPhone
    var warmth = 0.0
    var face = Face.garamond
    var size = 18.0
    var boldness = 0.25
    var lead = 1.4
    var margin = 1.0
    var justify = true
    /// Steps to choose from, the best for most eyes in the middle.
    static let leads = [1.25, 1.4, 1.55, 1.7, 1.9], margins = [0.7, 1, 1.5]

    struct RGB: Equatable { var r, g, b: Double
        var color: Color { Color(red: r / 255, green: g / 255, blue: b / 255) }
        var css: String { "rgb(\(Int(r.rounded())), \(Int(g.rounded())), \(Int(b.rounded())))" }
        func mix(_ o: RGB, _ t: Double) -> RGB { RGB(r: r + (o.r - r) * t, g: g + (o.g - g) * t, b: b + (o.b - b) * t) }

        /// The same surface under a warmer lamp, from daylight (0) to candlelight (1).
        func lit(_ w: Double) -> RGB { RGB(r: r, g: g * pow(0.82, w), b: b * pow(0.52, w)) }
        init(r: Double, g: Double, b: Double) { (self.r, self.g, self.b) = (r, g, b) }
        init(_ hex: Int) { self.init(r: Double(hex >> 16 & 255), g: Double(hex >> 8 & 255), b: Double(hex & 255)) }
    }

    /// Paper, ink, second ink, printed rule, accent, selection. Ink is above 8.9 to 1 on every paper, the second ink and
    /// the accent above 5.
    private var palette: (Int, Int, Int, Int, Int, Int) {
        switch stock {
        case .book: (0xF6F2E8, 0x231F1B, 0x6E665C, 0xDBD2C5, 0xA5371C, 0xCDD6DD)
        case .white: (0xF8F7F5, 0x1F1D1B, 0x6B6763, 0xDAD7D2, 0xA5371C, 0xCBD8E6)
        case .ink: (0xE2E1DE, 0x211F1D, 0x605D59, 0xC5C3BE, 0x962F17, 0xBCC8D3)
        case .dusk: (0x272421, 0xCDC4B7, 0x9A9184, 0x443F39, 0xE5815F, 0x2F3E4F)
        case .night: (0x000000, 0xB3AA9D, 0x857D72, 0x2C2925, 0xD9704F, 0x1E2C3C)
        }
    }
    /// Light letters on a dark page.
    var night: Bool { stock == .night || stock == .dusk }
    var paper: RGB { RGB(palette.0).lit(warmth) }
    var ink: RGB { RGB(palette.1).lit(warmth) }
    var faint: RGB { RGB(palette.2).lit(warmth) }
    var hair: RGB { RGB(palette.3).lit(warmth) }
    /// The app's one accent: what to press, and the line beside a quotation.
    var rubric: RGB { RGB(palette.4).lit(warmth * 0.5) }
    var select: RGB { RGB(palette.5).lit(warmth) }
    /// What lies over the page: chat, contents, settings. Clean and neutral where the page is warm, so you always know which
    /// one you're on. After dark it's a shade lighter than the page, as anything nearer to you is.
    var sheet: RGB { RGB(stock == .night ? 0x1C1B1A : stock == .dusk ? 0x37322D : 0xFFFFFF).lit(warmth) }
    /// Hollows in it: a field to write in, your own words, a button.
    var well: RGB { RGB(stock == .night ? 0x2D2B29 : stock == .dusk ? 0x47413A : 0xF0F0F1).lit(warmth) }
    /// A marker drawn over the page, behind the words. By day it's clear ink, and takes the colour of what it's on.
    func marker(_ hue: Hue, on ground: RGB? = nil) -> RGB {
        guard !night else { return hue.dark.lit(warmth) }
        let c = hue.clear, g = ground ?? paper
        return RGB(r: c.r * g.r / 255, g: c.g * g.g / 255, b: c.b * g.b / 255)
    }
    /// Words you're still choosing.
    var pick: RGB { night ? RGB(0x6FA8E6) : RGB(0x2D6CB3) }

    /// A paper isn't read like a novel. White, a face made for text with numbers in it, smaller and closer set, so that more of an
    /// argument is in sight at once.
    static let paper = Look(stock: .white, face: .source, size: 16, boldness: 0.25, lead: 1.4, margin: 0.7)
}

typealias Hue = Item.Hue
nonisolated extension Hue {
    /// The ink on white paper, the same after dark, and a drop of it to pick it by.
    var clear: Look.RGB { switch self { case .yellow: .init(0xFFF886); case .green: .init(0xC4EFA8); case .blue: .init(0xBADFFF); case .pink: .init(0xFFC6D3); case .purple: .init(0xDECBFF) } }
    var dark: Look.RGB { switch self { case .yellow: .init(0x484006); case .green: .init(0x21462A); case .blue: .init(0x1B4163); case .pink: .init(0x5E2A3C); case .purple: .init(0x443570) } }
    var bright: Look.RGB { switch self { case .yellow: .init(0xFFE94A); case .green: .init(0x7FD069); case .blue: .init(0x62B2F5); case .pink: .init(0xFA86A2); case .purple: .init(0xB18CF2) } }
}

@Observable final class Desk {
    var folded = false
    var readingLook: Look {
        var page = look
        if folded { page.size -= 1 }
        return page
    }

    /// Books and articles are set one way and papers another, each as you last left it. This is whichever is in front of you.
    var look: Look { didSet { Self.keep(look, papers); follow() } }
    private(set) var papers = false
    private var other: Look
    func turn(to papers: Bool) {
        guard papers != self.papers else { return }
        (self.papers, look, other) = (papers, other, look)
    }
    /// The hour and the lamp are the same for both: what you do about them in one is done in the other.
    private func follow() {
        guard other.light != look.light || other.warmth != look.warmth || other.night != look.night else { return }
        (other.light, other.warmth) = (look.light, look.warmth)
        if other.night != look.night { other.stock = look.night ? look.stock : papers ? .book : .white }
        Self.keep(other, !papers)
    }
    private static func key(_ papers: Bool) -> String { papers ? "paper look" : "look" }
    private static func keep(_ look: Look, _ papers: Bool) { UserDefaults.standard.set(try? JSONEncoder().encode(look), forKey: key(papers)) }
    private static func kept(_ papers: Bool) -> Look? { UserDefaults.standard.data(forKey: key(papers)).flatMap { try? JSONDecoder().decode(Look.self, from: $0) } }
    /// Once the app is running, and not a moment before: a web view made any earlier has touches that don't work, and crashes.
    init() {
        let books = Self.kept(false) ?? Look()
        var papers = Self.kept(true) ?? .paper
        (papers.light, papers.warmth) = (books.light, books.warmth)
        if papers.night != books.night { papers.stock = books.night ? books.stock : .white }
        look = books; other = papers
        Task { WebPages.warm() }
    }
}

/// What everything stands on: one flat colour, edge to edge.
struct Ground: View {
    @Environment(Desk.self) private var desk
    var body: some View { desk.look.paper.color.ignoresSafeArea() }
}

/// The reading light. iPhones dim the last stretch by pulsing the panel, which some eyes feel, so below about a third
/// this keeps the panel steady and darkens the picture instead. The light you see is the same.
final class Lamp {
    private final class ShadeController: UIViewController {
        override var prefersStatusBarHidden: Bool { true }
        override var prefersHomeIndicatorAutoHidden: Bool { true }
    }
    static let shared = Lamp()
    private static let steady = 0.35
    private var before: CGFloat?
    private var shade: UIWindow?

    func set(_ light: Double?) {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        guard let light else { return off() }
        if before == nil { before = scene.screen.brightness }
        scene.screen.brightness = max(light, Self.steady)
        let dim = light < Self.steady ? max(0.12, light / Self.steady) : 1       // already in the screen's own gamma
        if dim == 1 { shade?.isHidden = true; return }
        if shade == nil {
            let w = UIWindow(windowScene: scene)
            w.windowLevel = .alert + 1; w.isUserInteractionEnabled = false; w.backgroundColor = .clear
            w.rootViewController = ShadeController(); w.rootViewController?.view.backgroundColor = .black
            shade = w
        }
        shade?.rootViewController?.view.alpha = 1 - dim
        shade?.isHidden = false
    }
    /// Hands the iPhone its own brightness back.
    func off() {
        if let before, let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first { scene.screen.brightness = before }
        before = nil; shade?.isHidden = true; shade = nil
    }
}

extension Font {
    /// The voice of the app, matching the page: EB Garamond, after the type Claude Garamont cut in the 1540s. Sizes are
    /// given as they look; the letters themselves are set a little larger, because Garamond is drawn small on the body.
    static func book(_ size: CGFloat, _ weight: Font.Weight = .regular, italic: Bool = false) -> Font {
        let w: Double = switch weight { case .regular: size < 17 ? 440 : 420; case .medium: 500; case .semibold: 580; case .bold: 660; default: 420 }
        let key = "\(size) \(w) \(italic)"
        if let known = cut[key] { return known }
        let axes: [NSNumber: NSNumber] = [0x77676874: NSNumber(value: w)]
        let face = UIFontDescriptor(fontAttributes: [.family: "EB Garamond", .face: italic ? "Italic" : "Regular", UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): axes])
        let made = Font(UIFont(descriptor: face, size: size * Look.Face.garamond.scale))
        cut[key] = made
        return made
    }
    private static var cut: [String: Font] = [:]
}
