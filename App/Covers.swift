import ImageIO
import PDFKit
import SwiftUI

/// The picture each thing is known by: a book's own cover, a PDF's first page, an article's first picture.
final class Covers {
    static let shared = Covers()
    private let ready = NSCache<NSString, UIImage>()
    private var none: Set<String> = []
    func known(_ item: Item) -> UIImage? { ready.object(forKey: item.id as NSString) }

    func load(_ item: Item) async -> UIImage? {
        if let here = known(item) { return here }
        guard !none.contains(item.id) else { return nil }
        let found = await Self.find(item)
        if let found { ready.setObject(found, forKey: item.id as NSString) } else { none.insert(item.id) }
        return found
    }

    @concurrent private nonisolated static func find(_ item: Item) async -> UIImage? {
        let kept = item.folder.appending(path: "cover.jpg")
        if let small = read(kept, 700) { return small }
        let from: URL? = switch item.kind {
        case .book: Epub.cover(in: item.files)
        case .article: (try? FileManager.default.contentsOfDirectory(at: item.files, includingPropertiesForKeys: nil))?.filter { $0.lastPathComponent.hasPrefix("img-") && ["jpg", "jpeg", "png", "webp"].contains($0.pathExtension.lowercased()) }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }.first { size($0) > 300 }
        case .paper, .pdf: nil
        }
        var made = from.flatMap { read($0, 700) }
        if item.kind == .pdf { made = PDFDocument(url: item.files.appending(path: "document.pdf"))?.page(at: 0)?.thumbnail(of: CGSize(width: 480, height: 700), for: .cropBox) }
        try? made?.jpegData(compressionQuality: 0.86)?.write(to: kept, options: .atomic)
        return made
    }
    private nonisolated static func read(_ url: URL, _ most: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let picture = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: most] as CFDictionary) else { return nil }
        return UIImage(cgImage: picture)
    }
    private nonisolated static func size(_ url: URL) -> Int {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let about = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return 0 }
        return min(about[kCGImagePropertyPixelWidth] as? Int ?? 0, about[kCGImagePropertyPixelHeight] as? Int ?? 0)
    }
}

/// A cover, or when there isn't one, a plain coloured one with its name on. Each keeps its colour, so you know it by sight.
struct Cover: View {
    @Environment(Desk.self) private var desk
    let item: Item
    var width = 112.0, height = 168.0
    @State private var late: UIImage?
    private static let cloths = [0x35505F, 0x8A4531, 0x47604A, 0x5E4A68, 0xA0793F, 0x4B4A48]
    var body: some View {
        let picture = Covers.shared.known(item) ?? late, shape = RoundedRectangle(cornerRadius: min(width, height) > 80 ? 6 : 8, style: .continuous)
        ZStack {
            if let picture { Image(uiImage: picture).resizable().aspectRatio(contentMode: .fill).frame(width: width, height: height) }
            else {
                let cloth = Look.RGB(Self.cloths[item.id.unicodeScalars.reduce(0) { $0 &+ Int($1.value) } % Self.cloths.count])
                cloth.color
                if width > 80 {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(item.title).font(.book(width * 0.125, .medium)).lineSpacing(1).lineLimit(6).minimumScaleFactor(0.8)
                        Spacer(minLength: 4)
                        Text(item.writers.isEmpty ? item.site : item.writers).font(.ui(width * 0.078)).lineLimit(2).opacity(0.8)
                    }.foregroundStyle(.white).padding(width * 0.1).frame(width: width, height: height, alignment: .topLeading)
                } else { Text(String((item.site.isEmpty ? item.title : item.site).prefix(1)).uppercased()).font(.book(height * 0.5, .medium)).foregroundStyle(.white) }
            }
        }
        .frame(width: width, height: height).clipShape(shape).overlay { shape.strokeBorder(desk.look.ink.color.opacity(0.12), lineWidth: 0.5) }
        .background { shape.fill(desk.look.sheet.color).shadow(color: .black.opacity(width > 80 ? 0.2 : 0), radius: 7, y: 4) }
        .task(id: item.id) { late = await Covers.shared.load(item) }
        .accessibilityHidden(true)
    }
}

nonisolated extension Epub {
    /// The picture a book says is its cover, or failing that one that's named like it.
    static func cover(in folder: URL) -> URL? {
        guard let opfPath = Node.read(folder.appending(path: "META-INF/container.xml"))?.first("rootfile")?.attributes["full-path"], let opf = Node.read(folder.appending(path: opfPath)) else { return nil }
        let all = opf.first("manifest")?.all("item") ?? [], said = opf.first("metadata")?.all("meta").first { $0.attributes["name"] == "cover" }?.attributes["content"]
        let found = all.first { $0.attributes["properties"]?.contains("cover-image") == true } ?? all.first { $0.attributes["id"] == said && said != nil } ?? all.first { ($0.attributes["media-type"] ?? "").hasPrefix("image/") && ($0.attributes["href"] ?? "").lowercased().contains("cover") }
        return found?.attributes["href"].map { folder.appending(path: opfPath).deletingLastPathComponent().appending(path: $0.removingPercentEncoding ?? $0) }
    }
}
