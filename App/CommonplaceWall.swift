import SwiftUI

/// Every passage you've marked, the latest first.
struct Wall: View {
    @Environment(Commonplace.self) private var book
    let span: Span
    var body: some View {
        Slips(name: "newest", passages: book.passages, span: span) {
            Ways()
            if book.passages.isEmpty { Text("Draw along a passage in any book. It turns red, and it’s kept here.").font(.text).lineHeight(.exact(points: 26)).padding(.top, Gap.room) }
        }
    }
}

/// The books that have something in here, each with its red on it.
struct BookList: View {
    @Environment(Commonplace.self) private var book
    @Environment(Volume.self) private var volume
    let span: Span
    var body: some View {
        let books = book.books, wide = min(span.measure, 440), most = books.map { sqrt($0.item.size) }.max() ?? 1
        Leaf(span: span) {
            LazyVStack(alignment: .leading, spacing: 0) {
                Ways().padding(.bottom, Gap.room)
                ForEach(books, id: \.item.id) { item, passages in
                    Button { volume.turn(to: .book(item.id)) } label: {
                        VStack(alignment: .leading, spacing: 7) {
                            Text(item.title).font(.text).lineLimit(2).multilineTextAlignment(.leading)
                            BookLine(progress: 0, marks: item.red, length: max(12, wide * sqrt(item.size) / most), now: 0)
                        }
                        .padding(.top, 14).padding(.bottom, 12).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                    }
                    .buttonStyle(Press()).accessibilityElement().accessibilityLabel(item.title).accessibilityValue(passages.count == 1 ? "1 passage" : "\(passages.count) passages").accessibilityAddTraits(.isButton)
                }
            }
        }
    }
}

/// One book's passages, in the order they come.
struct BookWall: View {
    @Environment(Commonplace.self) private var book
    @Environment(Desk.self) private var desk
    let id: String, span: Span
    var body: some View {
        if let (item, passages) = book.books.first(where: { $0.item.id == id }) {
            Slips(name: id, passages: passages, span: span, placed: true) {
                VStack(alignment: .leading, spacing: Gap.step) {
                    Text(item.title).font(.book(37)).tracking(-0.4).lineLimit(4).minimumScaleFactor(0.7)
                    if item.gone == true { Text("It’s not in your library any more. What you marked is kept.").font(.text).foregroundStyle(desk.look.faint.color) }
                    BookLine(progress: 0, marks: item.red, length: min(span.measure, 440), now: 0)
                }
                .padding(.top, Gap.hair)
            }
        }
    }
}

/// A run of passages, only as many made at a time as can be seen.
private struct Slips<Title: View>: View {
    @Environment(Volume.self) private var volume
    let name: String, passages: [Commonplace.Passage], span: Span
    var placed = false
    @ViewBuilder let title: Title
    private static var gutter: Double { 44 }

    var body: some View {
        // Held upright there's room for two side by side.
        let columns = span.measure > 500 ? 2 : 1, one = (span.measure - Self.gutter * Double(columns - 1)) / Double(columns)
        ScrollViewReader { scroll in
            Leaf(span: span) {
                VStack(alignment: .leading, spacing: 0) {
                    title.padding(.bottom, Gap.room)
                    HStack(alignment: .top, spacing: Self.gutter) {
                        ForEach(Array(dealt(columns, one).enumerated()), id: \.offset) { _, column in
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(column) { p in PassageSlip(passage: p, placed: placed) { volume.take(p.id) }.padding(.top, Gap.step).padding(.bottom, 34).id(p.id) }
                            }
                            .scrollTargetLayout().frame(width: one)
                        }
                    }
                    .environment(\.measure, one)
                }
            }
            .onScrollTargetVisibilityChange(idType: String.self) { volume.tops[name] = $0.first }
            .onAppear { if let id = volume.tops[name], id != passages.first?.id { scroll.scrollTo(id, anchor: .top) } }
        }
    }
    /// Deals them into columns so they come out about even.
    private func dealt(_ columns: Int, _ wide: Double) -> [[Commonplace.Passage]] {
        guard columns > 1 else { return [passages] }
        var out = Array(repeating: [Commonplace.Passage](), count: columns), tall = Array(repeating: 0.0, count: columns)
        for p in passages {
            let i = tall.firstIndex(of: tall.min()!)!, cut = Cut.of(p.words, alone: false)
            out[i].append(p)
            tall[i] += min(12, (Double(p.words.count) * cut.size * 0.45 / wide).rounded(.up)) * cut.line + 90 + (p.mark.thought == nil ? 0 : 60)
        }
        return out
    }
}

struct PassageSlip: View {
    let passage: Commonplace.Passage
    var placed = false          // in its own book, say where rather than whose
    let go: () -> Void

    var body: some View {
        Button(action: go) {
            VStack(alignment: .leading, spacing: Gap.near) {
                Quotation(words: passage.words, cut: .of(passage.words, alone: false), red: true, sweep: false, lines: 12)
                Source(words: placed ? passage.chapter : passage.source)
                if let thought = passage.mark.thought { Text(thought).font(.text).lineHeight(.exact(points: 25)).multilineTextAlignment(.leading).lineLimit(4) }
            }
            .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
        }
        .buttonStyle(Press()).accessibilityElement(children: .combine)
    }
}

extension Commonplace.Passage {
    /// Whose words they are.
    var source: String { author == item.title ? item.title : "\(author), \(item.title)" }
}
