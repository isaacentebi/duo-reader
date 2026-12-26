import ImageIO
import SwiftUI

/// Real covers, printed on the page. On the shelf they're in ink, each kept as a printer's plate, a picture of where the ink
/// goes, so it takes the colour of whatever paper is on the table and costs nothing to show again. The book you're in the
/// middle of is printed in full colour.
final class Plates {
    static let shared = Plates()
    enum Size: Int, CaseIterable { case shelf = 384, page = 828 }
    private var ready: [String: UIImage] = [:]
    private func key(_ id: String, _ size: Size, _ night: Bool) -> String { size == .page ? id : "\(id) \(night)" }

    func plate(_ item: Item, _ size: Size, night: Bool) -> UIImage? { ready[key(item.id, size, night)] }

    /// Has the first shelves printed before anything is on screen, and the rest straight after.
    func warm(_ items: [Item]) {
        let night = Look.saved.night, covers = items.filter(\.printed)
        for (i, item) in covers.prefix(10).enumerated() {
            ready[key(item.id, .shelf, night)] = Self.read(item, .shelf, night)
            if i == 0 { ready[key(item.id, .page, night)] = Self.read(item, .page, night) }
        }
        Task { for item in covers { _ = await load(item, .shelf, night: night) } }
    }

    func load(_ item: Item, _ size: Size, night: Bool) async -> UIImage? {
        if let here = plate(item, size, night: night) { return here }
        let made = await Self.fetch(item, size, night)
        ready[key(item.id, size, night)] = made
        return made
    }
    /// Cuts the plates for something new, before it takes its place.
    func make(_ item: Item) async { if item.printed { for size in Size.allCases { _ = await load(item, size, night: Look.saved.night) } } }

    @concurrent private nonisolated static func fetch(_ item: Item, _ size: Size, _ night: Bool) async -> UIImage? {
        if let kept = read(item, size, night) { return kept }
        cut(item)
        return read(item, size, night)
    }

    private nonisolated static func file(_ item: Item, _ size: Size) -> URL { item.folder.appending(path: size == .shelf ? "plate-ink.jpg" : "plate-colour.jpg") }

    /// Takes the picture that came with the book and saves it small in greys and large in colour.
    private nonisolated static func cut(_ item: Item) {
        guard let url = item.coverURL, let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let picture = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 1500] as CFDictionary) else { return }
        // Most covers are a hair off two to three. Those are trimmed to it, so a shelf of them lines up; odd shapes are left alone.
        let shape = Double(picture.height) / Double(picture.width), tall = (1.38...1.68).contains(shape) ? 1.5 : shape
        for size in Size.allCases {
            var w = Double(size.rawValue), h = w * tall
            if tall > 1.5 { h = w * 1.5; w = h / tall }
            let ink = size == .shelf
            guard let page = CGContext(data: nil, width: Int(w), height: Int(h.rounded()), bitsPerComponent: 8, bytesPerRow: 0, space: ink ? CGColorSpaceCreateDeviceGray() : CGColorSpace(name: CGColorSpace.sRGB)!,
                                       bitmapInfo: ink ? CGImageAlphaInfo.none.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue) else { continue }
            page.interpolationQuality = .high
            page.setFillColor(gray: 1, alpha: 1); page.fill(CGRect(x: 0, y: 0, width: w, height: h))
            let scale = max(w / Double(picture.width), h / Double(picture.height)), pw = Double(picture.width) * scale, ph = Double(picture.height) * scale
            page.draw(picture, in: CGRect(x: (w - pw) / 2, y: (h - ph) / 2, width: pw, height: ph))
            guard let made = page.makeImage(), let out = CGImageDestinationCreateWithURL(file(item, size) as CFURL, "public.jpeg" as CFString, 1, nil) else { continue }
            CGImageDestinationAddImage(out, made, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
            CGImageDestinationFinalize(out)
        }
    }

    private nonisolated static func read(_ item: Item, _ size: Size, _ night: Bool) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(file(item, size) as CFURL, nil), let print = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { return nil }
        if size == .page { return UIImage(cgImage: print, scale: 3, orientation: .up) }
        // Greys become ink: dark parts carry it on light paper, light parts on dark paper.
        guard let page = CGContext(data: nil, width: print.width, height: print.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let all = CGRect(x: 0, y: 0, width: print.width, height: print.height)
        page.setFillColor(gray: 0, alpha: 1)
        if !night { page.fill(all); page.setBlendMode(.destinationOut) }
        page.clip(to: all, mask: print)
        page.fill(all)
        return page.makeImage().map { UIImage(cgImage: $0, scale: 3, orientation: .up).withRenderingMode(.alwaysTemplate) }
    }
}

/// A cover: the book's own, or a jacket from the series. Two wide to three tall, standing on its bottom edge.
struct Cover: View {
    @Environment(Desk.self) private var desk
    let item: Item
    /// On the shelf covers are printed in ink. Anywhere else a cover stands alone, and has its colours.
    var shelf = false
    @State private var late: UIImage?
    var body: some View {
        let look = desk.look, size = shelf ? Plates.Size.shelf : .page
        if item.printed {
            Color.clear.aspectRatio(2 / 3, contentMode: .fit).overlay(alignment: .bottom) {
                if let plate = Plates.shared.plate(item, size, night: look.night) ?? late {
                    Image(uiImage: plate).resizable().aspectRatio(contentMode: .fit)
                        .foregroundStyle(look.ink.color).colorMultiply(shelf ? .white : look.night ? Color(white: 0.8) : look.paper.color)
                        .background(look.paper.color).overlay { edge }
                }
            }
            .task(id: look.night) { late = await Plates.shared.load(item, size, night: look.night) }
        } else {
            Jacket(author: item.writers, title: item.title, source: item.source, stock: item.kind == .article ? .article : item.isPaper ? .paper : .book, look: look).overlay { edge }
        }
    }
    private var edge: some View { Rectangle().strokeBorder(desk.look.ink.color.opacity(0.2), lineWidth: 0.5) }
}

extension Item {
    /// It came with a cover of its own.
    var printed: Bool { cover != nil && !isPaper }
    /// What stands at the foot of a jacket.
    var source: String {
        if isPaper { return link?.host()?.hasSuffix("arxiv.org") == true ? "arXiv" : site.isEmpty ? lengths.map { "\($0.count) pages" } ?? "" : site }
        // An address too long for its line can do without its ending.
        return site == author ? "" : site.count > 17 && !site.contains(" ") ? site.split(separator: ".").dropLast().joined(separator: ".") : site
    }
}

extension Jacket {
    /// Books are ink on paper, articles a greyer stock, papers solid ink with pale type. After dark all three are dark and
    /// the type stays pale, so nothing on the shelf glares.
    enum Stock { case book, article, paper }
    init(author: String = "", title: String = "", source: String = "", stock: Stock, look: Look, ruled: Double = 8) {
        let ground = switch stock {
        case .book: look.paper
        case .article: look.paper.mix(look.ink, look.night ? 0.13 : 0.12)
        case .paper: look.night ? look.paper.mix(look.ink, 0.27) : look.ink
        }
        let ink = stock == .paper && !look.night ? look.paper : look.ink
        self.init(author: author, title: title, source: source, ground: ground.color, ink: ink.color, line: ground.mix(ink, 0.4).color, ruled: ruled)
    }
}
