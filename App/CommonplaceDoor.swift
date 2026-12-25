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

/// Its cover: the one title in the library with your highlighter across it.
struct CommonplaceCover: View {
    @Environment(Commonplace.self) private var book
    @Environment(Desk.self) private var desk
    var body: some View {
        Color.clear.aspectRatio(0.66, contentMode: .fit).overlay {
            GeometryReader { g in
                let w = g.size.width, size = w * 0.106, small = w * 0.07
                VStack(alignment: .leading, spacing: 0) {
                    Text("Commonplace").font(.book(size, .medium)).fixedSize().modifier(Wash(size: size))
                    Spacer(minLength: 0)
                    if let new = book.fresh.first { Text(new.title).font(.book(small)).italic().lineHeight(.multiple(factor: 1.25)).lineLimit(5).padding(.bottom, w * 0.06) }
                    Rectangle().fill(desk.look.ink.color.opacity(0.5)).frame(height: 0.5).padding(.bottom, w * 0.035)
                    Text(book.count).font(.book(small)).foregroundStyle(desk.look.faint.color).lineLimit(1).minimumScaleFactor(0.7)
                }
                .foregroundStyle(desk.look.ink.color).multilineTextAlignment(.leading)
                .padding(w * 0.1).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .overlay { Rectangle().strokeBorder(desk.look.ink.color.opacity(0.3), lineWidth: 0.5) }
        .contentShape(.rect)
    }
}
