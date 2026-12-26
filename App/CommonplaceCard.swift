import SwiftUI

/// A passage as a picture to give away: the words highlighted, as large as they'll go, and along the foot the whole of
/// the book they came from, with where they are in it.
struct PassageCard: View {
    enum Shape: String, CaseIterable { case square = "Square", tall = "Tall", story = "Story"
        var size: CGSize { switch self { case .square: .init(width: 360, height: 360); case .tall: .init(width: 360, height: 450); case .story: .init(width: 360, height: 640) } }
        /// Space above the words and below the line. A story keeps clear of whatever the phone lays over it.
        fileprivate var air: (top: Double, foot: Double) { switch self { case .square, .tall: (20, 28); case .story: (76, 84) } }
    }
    @Environment(Desk.self) private var desk
    @Environment(\.fontResolutionContext) private var fonts
    let passage: Commonplace.Passage, shape: Shape
    private var words: String { passage.words.replacing("\n", with: " ") }
    private static let side = 28.0

    /// The largest that fits is the one that's used. Large type is set close, small type is given room.
    private static let cuts: [Cut] = [48, 45, 42, 39, 36, 33, 30.5, 28, 26, 24, 22, 20, 18.5, 17, 16, 15, 14, 13, 12, 11, 10, 9, 8].map { s in Cut(size: s, line: (s * (s > 30 ? 1.17 : s > 21 ? 1.24 : 1.36)).rounded()) }

    var body: some View {
        let at = passage.item.along(passage.mark.section, passage.mark.start), end = max(at, passage.item.along(passage.mark.section, passage.mark.end)), long = shape.size.width - Self.side * 2
        VStack(alignment: .leading, spacing: 0) {
            GeometryReader { geo in
                ViewThatFits(in: .vertical) {
                    ForEach(cuts(in: geo.size), id: \.size) { Quotation(words: words, cut: $0, hue: passage.mark.shade, on: desk.look.paper, sweep: false) }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            }
            .padding(.horizontal, Self.side)
            Text(passage.source).font(.book(14)).lineLimit(2).padding(.top, 26).padding(.bottom, 12).padding(.horizontal, Self.side)
            BookLine(progress: at, marks: [.init(at: at...end, hue: passage.mark.shade ?? .pink)], length: long, now: Self.side + at * long, thick: 5)
        }
        .foregroundStyle(desk.look.ink.color)
        .padding(.top, shape.air.top).padding(.bottom, shape.air.foot)
        .environment(\.measure, long)
        .frame(width: shape.size.width, height: shape.size.height).background(desk.look.paper.color).clipped()
    }

    /// A paragraph takes whichever of the three largest sizes that fit sets most evenly.
    private func cuts(in room: CGSize) -> [Cut] {
        guard words.count >= Cut.paragraph else { return Self.cuts.filter { cut in !words.split(whereSeparator: \.isWhitespace).contains { Composition.wide(String($0), Font.book(cut.size).resolve(in: fonts).ctFont) > room.width } } }
        let set = Self.cuts.lazy.map { ($0, Composition.of(words, cut: $0, measure: room.width, fonts: fonts)) }
        return set.filter { $0.1.height <= room.height }.prefix(3).min { $0.1.cost < $1.1.cost }.map { [$0.0] } ?? [Self.cuts.last!]
    }

    /// The finished picture, 1440 pixels across.
    static func picture(_ p: Commonplace.Passage, _ shape: Shape, _ desk: Desk) -> UIImage? {
        let press = ImageRenderer(content: PassageCard(passage: p, shape: shape).environment(desk))
        press.scale = 4; press.isOpaque = true
        return press.uiImage
    }
}

struct SharePassage: View {
    @Environment(Desk.self) private var desk
    let passage: Commonplace.Passage, close: () -> Void
    @State private var shape = PassageCard.Shape.square
    @State private var printed: (file: URL, image: UIImage)?

    var body: some View {
        VStack(spacing: 0) {
            Head("Share", close: close)
            Picker("Shape", selection: Binding { shape } set: { s in withAnimation(Motion.settle) { shape = s } }) { ForEach(PassageCard.Shape.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().padding(.horizontal, Gap.side)
            GeometryReader { room in
                let fit = min((room.size.width - 40) / shape.size.width, (room.size.height - 36) / shape.size.height, 1)
                PassageCard(passage: passage, shape: shape).scaleEffect(fit).frame(width: shape.size.width * fit, height: shape.size.height * fit).clipShape(.rect(cornerRadius: 6)).shadow(color: .black.opacity(0.18), radius: 14, y: 5).id(shape).transition(.opacity).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Group {
                if let printed { ShareLink(item: printed.file, preview: SharePreview(passage.source, image: Image(uiImage: printed.image))) { face } } else { face.opacity(0.4) }
            }
            .buttonStyle(Press()).padding(.horizontal, Gap.side).padding(.bottom, Gap.side)
        }
        .foregroundStyle(desk.look.ink.color)
        .task(id: shape) {
            guard let image = PassageCard.picture(passage, shape, desk) else { return }
            let file = URL.temporaryDirectory.appending(path: "\(passage.source) \(shape.rawValue).png".replacing("/", with: " "))
            await Task.detached { try? image.pngData()?.write(to: file, options: .atomic) }.value
            printed = (file, image)
        }
    }
    private var face: some View { Label("Share", systemImage: "square.and.arrow.up").font(.ui(17, .semibold)).foregroundStyle(desk.look.sheet.color).frame(maxWidth: .infinity).frame(height: 50).background(desk.look.ink.color, in: .capsule) }
}
