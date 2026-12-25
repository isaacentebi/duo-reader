import SwiftUI

/// The reader's own book, standing on the shelf with the others. Give it the width of a cover and it sets itself.
struct CommonplaceDoor: View {
    @Environment(Commonplace.self) private var book
    @Environment(\.commonplaceShelf) private var shelf
    var body: some View {
        let cover = Button { book.open = true } label: { CommonplaceCover() }.buttonStyle(Press()).accessibilityElement().accessibilityLabel("Commonplace, \(book.count)").accessibilityAddTraits(.isButton)
        if let shelf { cover.matchedTransitionSource(id: "commonplace", in: shelf) } else { cover }
    }
}

/// Holds the open book. This sits around the whole library and not in the door, because folding the phone rebuilds the shelf the door stands on.
struct CommonplaceRoom: ViewModifier {
    @Environment(Commonplace.self) private var book
    @Namespace private var shelf
    func body(content: Content) -> some View {
        @Bindable var book = book
        content.environment(\.commonplaceShelf, shelf)
            .fullScreenCover(isPresented: $book.open) { CommonplaceView().navigationTransition(.zoom(sourceID: "commonplace", in: shelf)) }
    }
}

extension EnvironmentValues { @Entry var commonplaceShelf: Namespace.ID? }

/// Its cover: a ruled notebook in the library's own series, and the one title on the shelf with your highlighter across it.
struct CommonplaceCover: View {
    @Environment(Commonplace.self) private var book
    @Environment(Desk.self) private var desk
    var body: some View {
        Color.clear.aspectRatio(2 / 3, contentMode: .fit).overlay {
            GeometryReader { g in
                let w = g.size.width, edge = w * 0.09, rule = w * 0.148, type = w * 0.111, new = book.fresh.first
                Canvas { page, _ in for i in 1...(new == nil ? 7 : 5) { page.fill(Path(CGRect(x: edge, y: ((edge + rule * CGFloat(i)) * 2).rounded() / 2, width: w - edge * 2, height: 0.5)), with: .color(desk.look.hair.color)) } }
                Text("Commonplace").font(.book(type)).lineHeight(.exact(points: rule)).fixedSize()
                    .background { GeometryReader { t in Pen(strokes: [CGRect(x: -w * 0.02, y: t.size.height / 2 - type * 0.5, width: t.size.width + w * 0.04, height: type * 1.2)]) } }
                    .offset(x: edge + w * 0.02, y: edge - type * 0.16)
                VStack(alignment: .leading, spacing: w * 0.045) {
                    if let new { Even(least: 0.6) { Text(new.title).font(.book(w * 0.076, italic: true)).lineHeight(.exact(points: w * 0.094)).lineLimit(4) } }
                    Text(book.count).font(.book(w * 0.068)).foregroundStyle(desk.look.faint.color).lineLimit(1).minimumScaleFactor(0.8)
                }
                .multilineTextAlignment(.leading).padding(edge).frame(width: w, height: g.size.height, alignment: .bottomLeading)
            }
            .foregroundStyle(desk.look.ink.color)
        }
        .background(desk.look.leaf.color)
        .overlay { Rectangle().strokeBorder(desk.look.ink.color.opacity(0.22), lineWidth: 0.5) }
        .contentShape(.rect)
    }
}
