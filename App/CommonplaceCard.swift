import SwiftUI

/// A passage as a picture to give away: the words in red, as large as they'll go, and along the foot the whole of the book
/// they came from, with this much of it red.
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
                    ForEach(cuts(in: geo.size), id: \.size) { Quotation(words: words, cut: $0, red: true, sweep: false) }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            }
            .padding(.horizontal, Self.side)
            Text(passage.source).font(.book(14)).lineLimit(2).padding(.top, 26).padding(.bottom, 12).padding(.horizontal, Self.side)
            BookLine(progress: at, marks: [at...end], length: long, now: Self.side + at * long, thick: 5)
        }
        .foregroundStyle(desk.look.ink.color)
        .padding(.top, shape.air.top).padding(.bottom, shape.air.foot)
        .environment(\.measure, long)
        .frame(width: shape.size.width, height: shape.size.height).background(desk.look.paper.color).clipped()
    }

    /// A paragraph takes whichever of the three largest sizes that fit sets most evenly.
    private func cuts(in room: CGSize) -> [Cut] {
        guard words.count >= Cut.paragraph else { return Self.cuts.filter { cut in !words.split(whereSeparator: \.isWhitespace).contains { Composition.wide(String($0), Font.book(cut.size).resolve(in: fonts).ctFont) > room.width } } }
        let set = Self.cuts.lazy.map { ($0, Composition.of(AttributedString(words), cut: $0, measure: room.width, marks: [(NSRange(location: 0, length: words.utf16.count), "")], fonts: fonts)) }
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
    @Environment(\.horizontalSizeClass) private var width
    let passage: Commonplace.Passage, close: () -> Void
    @State private var shape = PassageCard.Shape.square
    @State private var printed: (file: URL, image: UIImage)?

    var body: some View {
        let look = desk.look
        GeometryReader { geo in
            let inner = width == .regular, side = inner ? geo.size.width < 500 ? 40 : 50 : 35.25
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 26) {
                    ForEach(PassageCard.Shape.allCases, id: \.self) { s in
                        Button { if shape != s { Feel.notch(); withAnimation(Motion.settle) { shape = s } } } label: { Text(s.rawValue).font(.word).fixedSize().foregroundStyle(shape == s ? look.ink.color : look.faint.color).frame(minHeight: 44).contentShape(.rect.inset(by: -8)) }.buttonStyle(Press()).accessibilityAddTraits(shape == s ? .isSelected : [])
                    }
                }
                GeometryReader { room in
                    let fit = min(room.size.width / shape.size.width, room.size.height / shape.size.height, 0.8)
                    PassageCard(passage: passage, shape: shape).scaleEffect(fit, anchor: .topLeading).frame(width: shape.size.width * fit, height: shape.size.height * fit, alignment: .topLeading).id(shape).transition(.opacity)
                }
                .padding(.top, Gap.near).padding(.bottom, Gap.step)
                HStack {
                    Act("Close", font: .word, action: close)
                    Spacer()
                    if let printed { ShareLink(item: printed.file, preview: SharePreview(passage.source, image: Image(uiImage: printed.image))) { Text("Share").font(.word).frame(minHeight: 44).contentShape(.rect.inset(by: -12)) }.buttonStyle(Press()) }
                }
            }
            .padding(.horizontal, side).padding(.top, inner ? 34 : 46).padding(.bottom, 10)
        }
        .foregroundStyle(look.ink.color)
        // A shade off the paper, so you can see where the picture ends.
        .background(look.paper.mix(look.ink, look.night ? 0.14 : 0.08).color)
        .task(id: shape) {
            guard let image = PassageCard.picture(passage, shape, desk) else { return }
            let file = URL.temporaryDirectory.appending(path: "\(passage.source) \(shape.rawValue).png".replacing("/", with: " "))
            await Task.detached { try? image.pngData()?.write(to: file, options: .atomic) }.value
            printed = (file, image)
        }
    }
}
