import SwiftUI

/// Every passage you've marked, the latest first.
struct Wall: View {
    @Environment(Commonplace.self) private var book
    let span: Span
    /// The one that's open on the other page.
    var shown: String?
    var body: some View {
        Slips(name: "newest", passages: book.passages, span: span, shown: shown) {
            Ways()
            if book.passages.isEmpty { Text("Hold a word in any book, drag to choose a passage, and touch Highlight. It’s kept here.").font(.word).lineHeight(.exact(points: 25)).padding(.top, Gap.near) }
        }
    }
}

/// The books that have something in here, each with its highlights along its line.
struct BookList: View {
    @Environment(Commonplace.self) private var book
    @Environment(Volume.self) private var volume
    @Environment(Desk.self) private var desk
    let span: Span
    var body: some View {
        let books = book.books
        Leaf(span: span) {
            Ways().padding(.bottom, Gap.near)
            LazyVGrid(columns: span.grid, alignment: .leading, spacing: 0) {
                ForEach(books, id: \.item.id) { item, passages in
                    Button { volume.turn(to: .book(item.id)) } label: {
                        HStack(spacing: 14) {
                            Cover(item: item, width: 48, height: 72)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title).font(.ui(16, .medium)).lineLimit(2).multilineTextAlignment(.leading)
                                Text(passages.count == 1 ? "1 highlight" : "\(passages.count) highlights").font(.fine).foregroundStyle(desk.look.faint.color)
                                BookLine(progress: 0, marks: item.stretches, length: span.column - 62, now: 0).clipShape(.capsule).padding(.top, 6)
                            }
                        }
                        .padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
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
    var shown: String?
    var body: some View {
        if let (item, passages) = book.books.first(where: { $0.item.id == id }) {
            Slips(name: id, passages: passages, span: span, shown: shown, placed: true) {
                VStack(alignment: .leading, spacing: Gap.step) {
                    Name(item.title)
                    if item.gone == true { Text("It’s not in your library any more. What you marked is kept.").font(.small).foregroundStyle(desk.look.faint.color) }
                    BookLine(progress: 0, marks: item.stretches, length: min(span.measure, 440), now: 0)
                }
                .padding(.top, Gap.hair)
            }
        }
    }
}

/// A run of passages, only as many made at a time as can be seen.
private struct Slips<Title: View>: View {
    @Environment(Volume.self) private var volume
    let name: String, passages: [Commonplace.Passage], span: Span, shown: String?
    var placed = false
    @ViewBuilder let title: Title

    var body: some View {
        // Held upright there's room for two side by side.
        let columns = span.spread ? 1 : span.columns, one = span.column
        ScrollViewReader { scroll in
            Leaf(span: span) {
                VStack(alignment: .leading, spacing: 0) {
                    title.padding(.bottom, Gap.near)
                    HStack(alignment: .top, spacing: span.gap) {
                        ForEach(Array(dealt(columns, one).enumerated()), id: \.offset) { _, column in
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(column) { p in PassageSlip(passage: p, placed: placed, shown: p.id == shown) { volume.take(p.id) }.padding(.vertical, 6).id(p.id) }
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
            let i = tall.firstIndex(of: tall.min()!)!, cut = Cut.calm(p.words)
            out[i].append(p)
            tall[i] += min(12, (Double(p.words.count) * cut.size * 0.45 / wide).rounded(.up)) * cut.line + 60 + (p.mark.thought == nil ? 0 : 40)
        }
        return out
    }
}

struct PassageSlip: View {
    @Environment(Desk.self) private var desk
    let passage: Commonplace.Passage
    var placed = false          // in its own book, say where rather than whose
    var shown = false           // it's open on the other page
    let go: () -> Void

    var body: some View {
        Button(action: go) {
            VStack(alignment: .leading, spacing: Gap.hair) {
                Quoted(passage.words, hue: passage.mark.shade, lines: 8).padding(.bottom, Gap.hair)
                Source(words: placed ? passage.chapter : passage.source)
                if let thought = passage.mark.thought { Text(thought).font(.small).lineHeight(.exact(points: 22)).multilineTextAlignment(.leading).lineLimit(4) }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(desk.look.well.color, in: .rect(cornerRadius: 18, style: .continuous))
            .overlay { if shown { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(desk.look.ink.color, lineWidth: 2) } }.contentShape(.rect)
        }
        .buttonStyle(Press()).accessibilityElement(children: .combine).accessibilityAddTraits(shown ? .isSelected : [])
    }
}

extension Commonplace.Passage {
    /// Whose words they are.
    var source: String { author == item.title ? item.title : "\(author), \(item.title)" }
}
