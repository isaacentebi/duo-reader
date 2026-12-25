import SwiftUI

/// How the page looks. One set of choices, used by the page, the library and the conversation alike.
nonisolated struct Look: Codable, Equatable {
    enum Stock: String, Codable, CaseIterable { case ink = "E-ink", cream = "Paper", night = "Night" }
    enum Face: String, Codable, CaseIterable { case literata = "Literata", charter = "Charter", iowan = "Iowan", palatino = "Palatino", newYork = "New York", athelas = "Athelas"
        var css: String { switch self { case .literata: "Literata"; case .charter: "Charter"; case .iowan: "'Iowan Old Style'"; case .palatino: "Palatino"; case .newYork: "ui-serif"; case .athelas: "Athelas" } }
        var name: String { switch self { case .literata: "Literata"; case .charter: "Charter-Roman"; case .iowan: "IowanOldStyle-Roman"; case .palatino: "Palatino-Roman"; case .newYork: ".AppleSystemUIFontSerif"; case .athelas: "Athelas-Regular" } }
    }

    var stock = Stock.ink
    var light: Double?              // nil follows the iPhone
    var warmth = 0.1
    var face = Face.literata
    var size = 18.0
    var boldness = 0.3
    var lead = 1.4
    var margin = 1.0
    var justify = true
    var glide = false

    struct RGB { var r, g, b: Double
        var color: Color { Color(red: r / 255, green: g / 255, blue: b / 255) }
        var css: String { "rgb(\(Int(r.rounded())), \(Int(g.rounded())), \(Int(b.rounded())))" }
        func mix(_ o: RGB, _ t: Double) -> RGB { RGB(r: r + (o.r - r) * t, g: g + (o.g - g) * t, b: b + (o.b - b) * t) }

        private static func linear(_ v: Double) -> Double { let c = v / 255; return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        private static func coded(_ y: Double) -> Double { 255 * (y <= 0.0031308 ? y * 12.92 : 1.055 * pow(y, 1 / 2.4) - 0.055) }
        var luminance: Double { 0.2126 * Self.linear(r) + 0.7152 * Self.linear(g) + 0.0722 * Self.linear(b) }
        /// The ink that stands out from this paper by exactly `ratio` to 1.
        func ink(_ ratio: Double) -> RGB { let v = Self.coded(luminance / ratio); return RGB(r: v + 1, g: v, b: v - 2) }

        /// The same surface under a warmer lamp: 0 is 6500 K daylight, 1 is 2700 K, the range a Kindle's light covers.
        func lit(_ warmth: Double) -> RGB {
            let mired = 154 + (370 - 154) * warmth, t = 1_000_000 / mired / 100
            func blue(_ t: Double) -> Double { 138.5177 * log(t - 10) - 305.0448 }
            // A Kindle's amber runs yellower than a true flame, and so does paper. (Straight blackbody looks pink here.)
            let cut = 1 - min(1, blue(t) / blue(65))
            return RGB(r: r, g: g * (1 - cut * (0.27 + 0.18 * warmth)), b: b * (1 - cut))
        }
    }
    var night: Bool { stock == .night }
    var paper: RGB {
        switch stock {
        case .ink: RGB(r: 224, g: 223, b: 219).lit(warmth)      // E Ink's white is a cool, slightly dull grey
        case .cream: RGB(r: 247, g: 243, b: 234).lit(warmth)
        case .night: RGB(r: 0, g: 0, b: 0)                      // OLED pixels that are off can't glow or flicker
        }
    }
    /// Current e-ink is about 20:1. The matte inner screen scatters light into the black, so it starts a little deeper.
    func ink(matte: Bool) -> RGB { night ? RGB(r: 160, g: 157, b: 151).lit(warmth) : paper.ink((stock == .ink ? 20 : 24) * (matte ? 1.3 : 1)) }
    var ink: RGB { ink(matte: false) }
    var faint: RGB { ink.mix(paper, 0.46) }
    var hair: RGB { ink.mix(paper, 0.82) }

    static var saved: Look {
        get { UserDefaults.standard.data(forKey: "look").flatMap { try? JSONDecoder().decode(Look.self, from: $0) } ?? Look() }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "look") }
    }
}

@Observable final class Desk { var look = Look.saved { didSet { Look.saved = look } } }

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
            .overlay { if !matte, !desk.look.night { Image(uiImage: Self.grain).resizable(resizingMode: .tile).interpolation(.none).blendMode(.multiply) } }
            .background { ScreenReader(matte: $matte) }
            .ignoresSafeArea()
    }
}

/// A sheet laid over the page. At night it needs a little light of its own or its edge disappears.
struct Leaf: View {
    @Environment(Desk.self) private var desk
    var body: some View { Paper().overlay { if desk.look.night { Color(white: 0.09).ignoresSafeArea() } } }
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
    static func book(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .custom("Literata", size: size).weight(weight) }
}
