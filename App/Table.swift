import SwiftUI

/// What's in front of you: the library, your red laid over it, a book over both, and the one line that travels between them.
/// The open book is held here and not by a view. SwiftUI keeps old copies of views about, and it would stay in memory with them.
@Observable final class Table {
    private let library: Library
    private let commonplace: Commonplace
    private(set) var reader: Reader?
    var red: Volume?
    /// A book's line, on its way from the library to the page or back.
    var flight: Flight?
    /// The book has been open long enough that nothing of the library can be seen.
    private(set) var covered = false
    /// Where each book's line is in the library just now.
    @ObservationIgnored var lines: [String: Drawn] = [:]
    @ObservationIgnored private var next: Item?          // waiting for the open book to be put down

    /// A line as it lies on the screen.
    struct Drawn: Equatable { var y: Double, fold: Double, length: Double, progress: Double, marks: [ClosedRange<Double>] }
    struct Flight: Identifiable { let id = UUID(); let book: String, from: Drawn, to: Drawn?, joints: [Double] }

    init(_ library: Library, _ commonplace: Commonplace) { self.library = library; self.commonplace = commonplace }

    /// `spot` is for looking something up: the bookmark stays where it was. `still` is for when there's nothing to see it leave.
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
        if still { reader = book; covered = true; return }
        let flight = lines[item.id].flatMap { line in moves && red == nil ? span.map { Flight(book: item.id, from: line, to: Self.lie(book, in: $0), joints: []) } : nil }
        withAnimation(Motion.settle) { self.flight = flight; reader = book } completion: { [weak self] in if self?.reader != nil { self?.covered = true } }
    }
    /// The line has come to rest.
    func landed(_ here: Flight) {
        if flight?.id == here.id { flight = nil }
    }

    /// The book goes back in the library.
    func put() {
        guard let book = reader else { return }
        book.closed = nil; book.close()
        UserDefaults.standard.removeObject(forKey: "reading")
        // The library finds its new order while the page still covers it.
        library.reading = false
        var flight: Flight?
        if moves, red == nil, next == nil, book.chrome || book.plate != nil, let span {
            let joints = book.plate == nil ? book.joints.filter { $0 > 0.004 && $0 < 0.996 } : []
            flight = Flight(book: book.id, from: Self.lie(book, in: span), to: nil, joints: joints.count < 60 ? joints : [])
        }
        withAnimation(Motion.settle) { self.flight = flight; covered = false; reader = nil } completion: { [weak self] in
            guard let self, reader == nil else { return }
            WebPages.rest(); commonplace.weaveIfNeeded()
            if let item = next { next = nil; open(item) }
        }
    }
    @ObservationIgnored var span: Span?
    private var moves: Bool { !UIAccessibility.isReduceMotionEnabled }

    /// Where a book's own screen draws its line: along the foot of the menu, or across its first or last page.
    private static func lie(_ book: Reader, in span: Span) -> Drawn {
        let side = span.margin(Look.saved), wide = span.size.width
        return switch book.plate {
        case .title: Drawn(y: span.page * 0.56, fold: span.fold, length: wide - span.fold - side, progress: 0, marks: [])
        case .end: Drawn(y: span.page * 0.56, fold: wide - side, length: wide - side * 2, progress: 1, marks: book.item.red)
        case nil: Drawn(y: span.page - 42, fold: span.fold, length: wide - span.fold - side, progress: book.item.progress, marks: book.item.red)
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
                    ReaderScreen(reader: reader).id(reader.id).compositingGroup()
                        .transition(.asymmetric(insertion: .opacity.animation(Motion.come), removal: .opacity.animation(Motion.leave))).zIndex(2)
                }
                if let flight = table.flight { Flying(flight: flight, width: span.size.width).id(flight.id).transition(.identity).zIndex(3) }
            }
            .onChange(of: span, initial: true) { table.span = span }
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

/// A book's line on its way. It leaves from exactly where it was and becomes the one that's drawn where it lands.
private struct Flying: View {
    @Environment(Table.self) private var table
    @Environment(Desk.self) private var desk
    let flight: Table.Flight, width: Double
    @State private var at: Table.Drawn
    @State private var folded = false
    @State private var away = false
    init(flight: Table.Flight, width: Double) { self.flight = flight; self.width = width; _at = State(initialValue: flight.from) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            // The one it was drawn from fades with its page. Until it has, this keeps it from being seen twice.
            if flight.to == nil { desk.look.paper.color.frame(height: 6).offset(y: flight.from.y - 3) }
            ZStack {
                BookLine(progress: at.progress, marks: at.marks, length: at.length, now: at.fold).opacity(away || flight.joints.isEmpty ? 1 : 0)
                // The breaks between chapters close as it leaves.
                if !flight.joints.isEmpty { BookLine(progress: at.progress, marks: at.marks, length: at.length, now: at.fold, joints: flight.joints) }
            }
            .scaleEffect(x: folded ? 0.0001 : 1, anchor: UnitPoint(x: at.fold / width, y: 0.5)).offset(y: at.y - 2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).ignoresSafeArea().allowsHitTesting(false)
        .task {
            // By now the library has laid itself out again, and this is where the book's line will be.
            guard let to = flight.to ?? table.lines[flight.book] else { return await fold() }
            await withCheckedContinuation { done in withAnimation(Motion.carry) { at = to; away = true } completion: { done.resume() } }
            // On the way in, it's what you look at until there's a page, and then it goes into the fold.
            if flight.to != nil, let reader = table.reader, reader.plate == nil {
                while !reader.ready, table.reader === reader, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(16)) }
                return await fold()
            }
            table.landed(flight)
        }
    }
    private func fold() async {
        await withCheckedContinuation { done in withAnimation(Motion.fold) { folded = true } completion: { done.resume() } }
        table.landed(flight)
    }
}
