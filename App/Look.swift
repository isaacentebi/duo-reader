import SwiftUI

/// How the page looks. One set of choices, used by the page, the library and the conversation alike.
nonisolated struct Look: Codable, Equatable {
    enum Stock: String, Codable, CaseIterable { case book = "Book", white = "White", ink = "E-ink", dusk = "Dusk", night = "Night" }
    enum Face: String, Codable, CaseIterable { case literata = "Literata", charter = "Charter", iowan = "Iowan", palatino = "Palatino", newYork = "New York", athelas = "Athelas"
        var css: String { switch self { case .literata: "Literata"; case .charter: "Charter"; case .iowan: "'Iowan Old Style'"; case .palatino: "Palatino"; case .newYork: "ui-serif"; case .athelas: "Athelas" } }
        var name: String { switch self { case .literata: "Literata"; case .charter: "Charter-Roman"; case .iowan: "IowanOldStyle-Roman"; case .palatino: "Palatino-Roman"; case .newYork: ".AppleSystemUIFontSerif"; case .athelas: "Athelas-Regular" } }
    }

    var stock = Stock.book
    var light: Double?              // nil follows the iPhone
    var warmth = 0.0
    var face = Face.literata
    var size = 18.0
    var boldness = 0.25
    var lead = 1.4
    var margin = 1.0
    var justify = true

    struct RGB { var r, g, b: Double
        var color: Color { Color(red: r / 255, green: g / 255, blue: b / 255) }
        var css: String { "rgb(\(Int(r.rounded())), \(Int(g.rounded())), \(Int(b.rounded())))" }
        func mix(_ o: RGB, _ t: Double) -> RGB { RGB(r: r + (o.r - r) * t, g: g + (o.g - g) * t, b: b + (o.b - b) * t) }

        /// The same surface under a warmer lamp, from daylight (0) to candlelight (1).
        func lit(_ w: Double) -> RGB { RGB(r: r, g: g * pow(0.82, w), b: b * pow(0.52, w)) }
        init(r: Double, g: Double, b: Double) { (self.r, self.g, self.b) = (r, g, b) }
        init(_ hex: Int) { self.init(r: Double(hex >> 16 & 255), g: Double(hex >> 8 & 255), b: Double(hex & 255)) }
    }

    /// Paper, ink, second ink, printed rule, highlighter, selection. Ink is above 8.9 to 1 on every paper, the second ink
    /// above 5. The highlighter is the only colour in the app: it belongs to the reader.
    private var palette: (Int, Int, Int, Int, Int, Int) {
        switch stock {
        case .book: (0xF6F2E8, 0x231F1B, 0x6E665C, 0xDBD2C5, 0xF6DB8C, 0xCDD6DD)
        case .white: (0xF8F7F5, 0x1F1D1B, 0x6B6763, 0xDAD7D2, 0xFBE58F, 0xCBD8E6)
        case .ink: (0xE2E1DE, 0x211F1D, 0x605D59, 0xC5C3BE, 0xEBD489, 0xBCC8D3)
        case .dusk: (0x272421, 0xCDC4B7, 0x9A9184, 0x443F39, 0x4A3B1B, 0x2F3E4F)
        case .night: (0x000000, 0xB3AA9D, 0x857D72, 0x2C2925, 0x33280D, 0x1E2C3C)
        }
    }
    /// Light letters on a dark page.
    var night: Bool { stock == .night || stock == .dusk }
    var paper: RGB { RGB(palette.0).lit(warmth) }
    var ink: RGB { RGB(palette.1).lit(warmth) }
    var faint: RGB { RGB(palette.2).lit(warmth) }
    var hair: RGB { RGB(palette.3).lit(warmth) }
    var wash: RGB { RGB(palette.4).lit(warmth) }
    var select: RGB { RGB(palette.5).lit(warmth) }
    /// The highlighter itself, strong enough for a line or a handle.
    var pen: RGB { night ? RGB(0xC79A3C).lit(warmth) : RGB(0xC08A1E).lit(warmth) }
    /// Amber words on ink.
    var lit: RGB { night ? RGB(0x7A5410) : RGB(0xF3CE6E).lit(warmth) }
    /// A sheet lying on the page: the same paper, a shade nearer the lamp.
    var leaf: RGB { night ? paper.mix(ink, 0.075) : paper.mix(RGB(0xFFFFFF), 0.35) }

    static var saved: Look {
        get { UserDefaults.standard.data(forKey: "look").flatMap { try? JSONDecoder().decode(Look.self, from: $0) } ?? Look() }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "look") }
    }
}

@Observable final class Desk {
    var look = Look.saved { didSet { Look.saved = look } }
    init() { Task { WebPages.warm() } }
}

/// What the glass is like. The Duo's inner screen is etched matte and scales its picture to fit the panel; the outer
/// one is glossy and shows every pixel exactly.
enum Glass { static func matte(_ screen: UIScreen) -> Bool { UIDevice.current.userInterfaceIdiom == .phone && min(screen.bounds.width, screen.bounds.height) > 600 } }

/// The paper. On glossy glass it gets the faint tooth e-ink has, one grain to a pixel. The matte screen has its own.
struct Paper: View {
    @Environment(Desk.self) private var desk
    @Environment(\.horizontalSizeClass) private var width
    @State private var matte = false
    private static let grain = UIImage(cgImage: UIImage(contentsOfFile: Bundle.main.path(forResource: "grain", ofType: "png", inDirectory: "Web")!)!.cgImage!, scale: 3, orientation: .up)
    var body: some View {
        desk.look.paper.color
            .overlay { if !matte, !desk.look.night { Image(uiImage: Self.grain).resizable(resizingMode: .tile).interpolation(.none).blendMode(.multiply).opacity(0.34) } }
            .background { ScreenReader(matte: $matte) }
            .ignoresSafeArea()
    }
}

/// A sheet laid over the page. At night it needs a little light of its own or its edge disappears.
struct Leaf: View {
    @Environment(Desk.self) private var desk
    var body: some View { desk.look.leaf.color.ignoresSafeArea() }
}

struct ScreenReader: UIViewRepresentable {
    @Binding var matte: Bool
    final class Probe: UIView {
        var tell: (Bool) -> Void = { _ in }
        override func didMoveToWindow() { super.didMoveToWindow(); look() }
        override func layoutSubviews() { super.layoutSubviews(); look() }
        func look() { guard let screen = window?.windowScene?.screen else { return }; let m = Glass.matte(screen); DispatchQueue.main.async { self.tell(m) } }
    }
    func makeUIView(context _: Context) -> Probe { Probe() }
    func updateUIView(_ v: Probe, context _: Context) { v.tell = { if matte != $0 { matte = $0 } }; v.look() }
}

/// The reading light. iPhones dim the last stretch by pulsing the panel, which some eyes feel, so below about a third
/// this keeps the panel steady and darkens the picture instead. The light you see is the same.
final class Lamp {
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
        if shade == nil {
            let w = UIWindow(windowScene: scene)
            w.windowLevel = .alert + 1; w.isUserInteractionEnabled = false; w.backgroundColor = .clear
            w.rootViewController = UIViewController(); w.rootViewController?.view.backgroundColor = .black
            shade = w
        }
        shade?.rootViewController?.view.alpha = 1 - dim
        shade?.isHidden = dim == 1
    }
    /// Hands the iPhone its own brightness back.
    func off() {
        if let before, let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first { scene.screen.brightness = before }
        before = nil; shade?.isHidden = true; shade = nil
    }
}

extension Font {
    /// Literata, cut for the size it is really seen at: a phone's 18 points is a book's 9 or so, which wants sturdier letters.
    static func book(_ size: CGFloat, _ weight: Font.Weight = .regular, italic: Bool = false) -> Font {
        let w: Double = switch weight { case .regular: size < 16 ? 420 : 400; case .medium: 480; case .semibold: 560; case .bold: 640; default: 400 }
        let key = "\(size) \(w) \(italic)"
        if let known = cut[key] { return known }
        let axes: [NSNumber: NSNumber] = [0x77676874: NSNumber(value: w), 0x6F70737A: NSNumber(value: min(72, max(7, size * 0.6)))]
        let face = UIFontDescriptor(fontAttributes: [.family: "Literata", .face: italic ? "Italic" : "Regular", UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): axes])
        let made = Font(UIFont(descriptor: face, size: size))
        cut[key] = made
        return made
    }
    private static var cut: [String: Font] = [:]
}
