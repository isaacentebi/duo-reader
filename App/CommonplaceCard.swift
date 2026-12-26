import SwiftUI

/// A passage as a picture to give away: a right-hand page of your own book, with the light still falling off into the spine.
struct PassageCard: View {
    enum Shape: String, CaseIterable { case square = "Square", tall = "Tall", story = "Story"
        var size: CGSize { switch self { case .square: .init(width: 360, height: 360); case .tall: .init(width: 360, height: 450); case .story: .init(width: 360, height: 640) } }
        /// Space above and below the words. A story keeps clear of whatever the phone lays over it.
        fileprivate var air: (top: CGFloat, foot: CGFloat) { switch self { case .square: (30, 24); case .tall: (36, 28); case .story: (92, 76) } }
        fileprivate var largest: CGFloat { switch self { case .square: 40; case .tall: 43; case .story: 36 } }
    }
    @Environment(Desk.self) private var desk
    @Environment(\.fontResolutionContext) private var fonts
    let passage: Commonplace.Passage, shape: Shape
    private var words: String { passage.words.replacing("\n", with: " ") }

    private static let grain = UIImage(cgImage: UIImage(contentsOfFile: Bundle.main.path(forResource: "grain", ofType: "png", inDirectory: "Web")!)!.cgImage!, scale: 4, orientation: .up)
    /// The largest that fits is the one that's used. Large type is set close, small type is given room.
    private static let cuts: [Cut] = [47, 45, 43, 40, 37, 34, 31, 28.5, 26, 24, 22, 20, 18.5, 17, 16, 15, 14, 13, 12, 11, 10, 9, 8].map { s in Cut(size: s, line: (s * (s > 30 ? 1.17 : s > 21 ? 1.26 : 1.38)).rounded()) }
    private static let left: CGFloat = 46, right: CGFloat = 34

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            GeometryReader { geo in
                ViewThatFits(in: .vertical) {
                    ForEach(cuts(in: geo.size), id: \.size) { Quotation(words: words, cut: $0, red: true, sweep: false) }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
            }
            HStack(alignment: .lastTextBaseline, spacing: 16) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(passage.author).font(.book(13.5).smallCaps()).tracking(1.3)
                    if passage.author != passage.item.title { Text(passage.item.title).font(.book(15, italic: true)).foregroundStyle(desk.look.faint.color) }
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                Text("Folio").font(.book(11).smallCaps()).tracking(1.6).foregroundStyle(desk.look.faint.color.opacity(0.8))
            }
            .padding(.top, 30)
        }
        .foregroundStyle(desk.look.ink.color)
        .padding(.leading, Self.left).padding(.trailing, Self.right).padding(.top, shape.air.top).padding(.bottom, shape.air.foot)
        .environment(\.measure, shape.size.width - Self.left - Self.right)
        .frame(width: shape.size.width, height: shape.size.height)
        .background {
            desk.look.paper.color
                .overlay { if !desk.look.night { Image(uiImage: Self.grain).resizable(resizingMode: .tile).interpolation(.none).blendMode(.multiply).opacity(0.34) } }
                .overlay { Gutter().frame(width: shape.size.width).offset(x: -shape.size.width / 2) }
        }
        .clipped()
    }

    /// A paragraph takes whichever of the three largest sizes that fit sets most evenly.
    private func cuts(in room: CGSize) -> [Cut] {
        let all = Self.cuts.filter { $0.size <= shape.largest }
        guard words.count >= Cut.paragraph else { return all }
        let set = all.lazy.map { ($0, Composition.of(AttributedString(words), cut: $0, measure: room.width, marks: [(NSRange(location: 0, length: words.utf16.count), "")], fonts: fonts)) }
        return set.filter { $0.1.height <= room.height }.prefix(3).min { $0.1.cost < $1.1.cost }.map { [$0.0] } ?? [all.last!]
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
    let passage: Commonplace.Passage
    /// Given when it lies on the page as a leaf, which has no edge to pull down.
    var close: (() -> Void)?
    @State private var shape = PassageCard.Shape.square
    @State private var printed: (file: URL, image: UIImage)?

    var body: some View {
        VStack(spacing: Gap.room) {
            if let close { HStack { Spacer(); Act("Close", quiet: true, action: close) } }
            GeometryReader { geo in
                let fit = min((geo.size.width - 8) / shape.size.width, (geo.size.height - 8) / shape.size.height, 1.25)
                PassageCard(passage: passage, shape: shape)
                    .scaleEffect(fit).frame(width: shape.size.width * fit, height: shape.size.height * fit)
                    .shadow(color: .black.opacity(desk.look.night ? 0.5 : 0.06), radius: 1.5, y: 1).shadow(color: .black.opacity(desk.look.night ? 0.5 : 0.13), radius: 26, y: 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).id(shape).transition(.opacity)
            }
            HStack(spacing: Gap.room) {
                ForEach(PassageCard.Shape.allCases, id: \.self) { s in
                    Button { withAnimation(Motion.settle) { shape = s } } label: { Running(s.rawValue, on: shape == s).frame(minHeight: 44).contentShape(.rect) }.buttonStyle(Press()).accessibilityAddTraits(shape == s ? .isSelected : [])
                }
                Spacer(minLength: 0)
                if let printed {
                    ShareLink(item: printed.file, preview: SharePreview("\(passage.author), \(passage.item.title)", image: Image(uiImage: printed.image))) {
                        Text("Share").font(.book(18, .medium)).foregroundStyle(desk.look.paper.color).padding(.horizontal, 26).frame(minHeight: 48).background(desk.look.ink.color, in: .capsule)
                    }
                    .buttonStyle(Press())
                } else { Color.clear.frame(width: 100, height: 48) }
            }
        }
        .padding(.horizontal, Gap.wide).padding(.top, close == nil ? 40 : 2).padding(.bottom, Gap.step)
        .foregroundStyle(desk.look.ink.color)
        .presentationDetents([.large]).presentationBackground { Leaf() }.presentationDragIndicator(.visible)
        .task(id: shape) {
            guard let image = PassageCard.picture(passage, shape, desk) else { return }
            let file = URL.temporaryDirectory.appending(path: "\(passage.author), \(passage.item.title) \(shape.rawValue).png".replacing("/", with: " "))
            await Task.detached { try? image.pngData()?.write(to: file, options: .atomic) }.value
            printed = (file, image)
        }
    }
}
