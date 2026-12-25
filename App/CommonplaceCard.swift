import SwiftUI

/// A passage printed on a card of its own, on the paper you read on.
struct PassageCard: View {
    enum Shape: String, CaseIterable { case square = "Square", tall = "Tall", story = "Story"
        var size: CGSize { switch self { case .square: .init(width: 360, height: 360); case .tall: .init(width: 360, height: 450); case .story: .init(width: 360, height: 640) } }
    }
    @Environment(Desk.self) private var desk
    let passage: Commonplace.Passage, shape: Shape

    private static let grain = UIImage(cgImage: UIImage(contentsOfFile: Bundle.main.path(forResource: "grain", ofType: "png", inDirectory: "Web")!)!.cgImage!, scale: 4, orientation: .up)
    /// The largest that fits is the one that's used.
    private static let sizes: [CGFloat] = [48, 44, 40, 36, 33, 30, 27, 25, 23, 21, 19, 17.5, 16, 14.5, 13, 12, 11, 10, 9, 8]

    var body: some View {
        let words = passage.words.replacing("\n", with: " ")
        VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .vertical) {
                // A poster has air around it, so the tallest shape stops short of the largest type.
                ForEach(Self.sizes.filter { $0 <= (shape == .story ? 38 : 48) }, id: \.self) { s in
                    Quotation(words: words, cut: Cut(size: s, line: (s * (s > 26 ? 1.34 : s > 17 ? 1.42 : 1.48)).rounded()), washed: true, sweep: false)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            HStack(alignment: .lastTextBaseline, spacing: 16) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(passage.author).font(.book(14, .medium).lowercaseSmallCaps()).tracking(0.8)
                    if passage.author != passage.item.title { Text(passage.item.title).font(.book(12.5)).italic().foregroundStyle(desk.look.faint.color) }
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                Text("Folio").font(.book(12.5).lowercaseSmallCaps()).tracking(0.8).foregroundStyle(desk.look.faint.color)
            }
            .padding(.top, 14).overlay(alignment: .top) { Rectangle().fill(desk.look.hair.color).frame(height: 0.5) }.padding(.top, 22)
        }
        .foregroundStyle(desk.look.ink.color)
        .padding(.horizontal, 32).padding(.top, shape == .story ? 72 : 34).padding(.bottom, shape == .story ? 60 : 26)
        .frame(width: shape.size.width, height: shape.size.height)
        .background {
            desk.look.paper.color.overlay { if !desk.look.night { Image(uiImage: Self.grain).resizable(resizingMode: .tile).interpolation(.none).blendMode(.multiply).opacity(0.34) } }
        }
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
    @State private var shape = PassageCard.Shape.square
    @State private var printed: (file: URL, image: UIImage)?

    var body: some View {
        VStack(spacing: Gap.room) {
            GeometryReader { geo in
                let fit = min(geo.size.width / shape.size.width, geo.size.height / shape.size.height, 1.2)
                PassageCard(passage: passage, shape: shape).overlay { Rectangle().strokeBorder(desk.look.hair.color, lineWidth: 0.75) }
                    .scaleEffect(fit).frame(width: shape.size.width * fit, height: shape.size.height * fit).frame(maxWidth: .infinity, maxHeight: .infinity)
                    .id(shape).transition(.opacity)
            }
            HStack(spacing: Gap.near) {
                ForEach(PassageCard.Shape.allCases, id: \.self) { s in Chip(words: s.rawValue, on: shape == s) { withAnimation(Motion.settle) { shape = s } } }
                Spacer(minLength: Gap.near)
                if let printed {
                    ShareLink(item: printed.file, preview: SharePreview("\(passage.author), \(passage.item.title)", image: Image(uiImage: printed.image))) {
                        Text("Share").font(.book(18, .medium)).foregroundStyle(desk.look.paper.color).padding(.horizontal, 26).frame(minHeight: 48).background(desk.look.ink.color, in: .capsule)
                    }
                    .buttonStyle(Press())
                } else { Color.clear.frame(width: 100, height: 48) }
            }
        }
        .padding(.horizontal, Gap.wide).padding(.top, Gap.page).padding(.bottom, Gap.room)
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
