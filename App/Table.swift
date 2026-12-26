import SwiftUI

/// What's in front of you: the library, your red laid over it, and a book over both. The open book is held here and not by a
/// view. SwiftUI keeps old copies of views about, and it would stay in memory with them.
@Observable final class Table {
    private let library: Library
    private let commonplace: Commonplace
    private(set) var reader: Reader?
    var red: Volume?
    @ObservationIgnored private var next: Item?          // waiting for the open book to be put down

    init(_ library: Library, _ commonplace: Commonplace) { self.library = library; self.commonplace = commonplace }

    /// `spot` is for looking something up: the bookmark stays where it was. `still` is for when there's nothing to come from.
    func open(_ item: Item, at spot: Item.Place? = nil, still: Bool = false, then act: (Reader) -> Void = { _ in }) {
        if let reader {
            // One book at a time: this one is put down before the other is picked up.
            if reader.id != item.id { next = item; put() }
            return
        }
        guard let item = library.item(item.id) else { return }
        library.reading = true
        let book = Reader(item, library: library, at: spot)
        book.ties = commonplace.ties(in: item)
        book.closed = { [weak self] in self?.put() }
        act(book)
        if still { reader = book } else { withAnimation(Motion.settle) { reader = book } }
    }

    /// The book goes back in the library, which finds its new order while the page still covers it.
    func put() {
        guard let book = reader else { return }
        book.closed = nil; book.close()
        UserDefaults.standard.removeObject(forKey: "reading")
        library.reading = false
        withAnimation(Motion.settle) { reader = nil } completion: { [weak self] in
            guard let self, reader == nil else { return }
            WebPages.rest(); commonplace.weaveIfNeeded()
            if let item = next { next = nil; open(item) }
        }
    }
}

/// Everything there is, one thing over another.
struct Folio: View {
    @Environment(Library.self) private var library
    @Environment(Desk.self) private var desk
    @Environment(Table.self) private var table
    @Environment(\.horizontalSizeClass) private var width

    var body: some View {
        GeometryReader { geo in
            let span = Span(geo, inner: width == .regular), under = table.reader != nil
            // Each has its height said, or SwiftUI puts what's leaving behind what stays.
            ZStack(alignment: .topLeading) {
                Ground()
                LibraryView(span: span)
                    .opacity(under ? 0 : 1).animation(under ? Motion.leave : Motion.come, value: under)
                    .allowsHitTesting(!under && table.red == nil).accessibilityHidden(under || table.red != nil)
                if let red = table.red { CommonplaceView(volume: red, span: span).allowsHitTesting(!under).accessibilityHidden(under).zIndex(1) }
                if let reader = table.reader {
                    // It comes and goes as one picture, so what's under a menu doesn't show through.
                    ReaderScreen(reader: reader).id(reader.id).compositingGroup()
                        .transition(.asymmetric(insertion: .opacity.animation(Motion.come), removal: .opacity.animation(Motion.leave))).zIndex(2)
                }
            }
        }
        .foregroundStyle(desk.look.ink.color)
        .statusBarHidden().persistentSystemOverlays(.hidden)
        .onAppear {
            // Come back to the page you left, like picking a book up again.
            if table.reader == nil, let item = UserDefaults.standard.string(forKey: "reading").flatMap(library.item) { table.open(item, still: true) }
        }
        .onChange(of: library.arrived) { if let item = library.arrived { library.arrived = nil; table.red = nil; table.open(item) } }
        .onOpenURL { url in if url.scheme == "folio", url.host() == "open" { (library.item(url.lastPathComponent) ?? library.now).map { table.open($0) } } }
    }
}
