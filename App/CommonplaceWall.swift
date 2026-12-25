import SwiftUI

/// Every passage you've marked, set as slips.
struct Wall: View {
    @Environment(Commonplace.self) private var book
    @Environment(Desk.self) private var desk
    var columns = 1
    var body: some View {
        Slips(name: "newest", passages: book.passages, columns: columns) {
            VStack(alignment: .leading, spacing: Gap.room) {
                Text("Commonplace").font(.book(44)).lineHeight(.exact(points: 48))
                if book.passages.isEmpty {
                    Text("Hold a word in any book, draw across a passage and choose Highlight. It will be here, beside everything else you’ve marked.").font(.book(19)).lineHeight(.exact(points: 28))
                } else { Text(book.count).font(.book(17, italic: true)).foregroundStyle(desk.look.faint.color) }
            }
        }
    }
}

extension Commonplace {
    var count: String {
        let n = passages.count, b = Set(passages.map(\.item.id)).count
        return "\(n) passage\(n == 1 ? "" : "s") from \(b) book\(b == 1 ? "" : "s")"
    }
}

/// The books that have something in here, set like a contents page.
struct BookList: View {
    @Environment(Commonplace.self) private var book
    @Environment(Volume.self) private var volume
    @Environment(Desk.self) private var desk
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Gap.room) {
                Text("Books").font(.book(44)).lineHeight(.exact(points: 48)).padding(.top, Gap.wide).padding(.bottom, Gap.step)
                ForEach(book.books, id: \.item.id) { item, passages in
                    Button { volume.turn(to: .book(item.id)) } label: {
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(alignment: .lastTextBaseline, spacing: Gap.near) {
                                Text(item.title).font(.book(23)).lineHeight(.exact(points: 29)).lineLimit(2).multilineTextAlignment(.leading).layoutPriority(1)
                                Leader()
                                Text("\(passages.count)").font(.book(19))
                            }
                            if !item.byline.isEmpty { Text(item.byline).font(.book(16, italic: true)).foregroundStyle(desk.look.faint.color).lineLimit(1) }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(Press()).accessibilityElement(children: .combine)
                }
            }
            .padding(.bottom, Gap.page)
        }
        .modifier(Column())
    }
    /// The dots that lead the eye across.
    private struct Leader: View {
        @Environment(Desk.self) private var desk
        var body: some View {
            Canvas { ctx, size in
                var x = size.width - 1
                while x > 2 { ctx.fill(Path(ellipseIn: CGRect(x: x, y: size.height - 1.5, width: 1.3, height: 1.3)), with: .color(desk.look.faint.color)); x -= 7 }
            }
            .frame(height: 6).frame(minWidth: 24, maxWidth: .infinity).accessibilityHidden(true)
        }
    }
}

/// One book's passages, in the order they come.
struct BookWall: View {
    @Environment(Commonplace.self) private var book
    @Environment(Desk.self) private var desk
    let id: String
    var columns = 1
    var body: some View {
        if let (item, passages) = book.books.first(where: { $0.item.id == id }) {
            Slips(name: id, passages: passages, columns: columns, placed: true) {
                VStack(alignment: .leading, spacing: Gap.step) {
                    Text(item.title).font(.book(38)).lineHeight(.exact(points: 43))
                    if !item.byline.isEmpty { Text(item.byline).font(.book(17, italic: true)).foregroundStyle(desk.look.faint.color) }
                    if item.gone == true { Text("No longer on your shelf. What you marked is kept.").font(.fine).foregroundStyle(desk.look.faint.color) }
                }
            }
        }
    }
}

/// A run of slips, only as many made at a time as can be seen.
private struct Slips<Title: View>: View {
    @Environment(Volume.self) private var volume
    @Environment(\.measure) private var measure
    let name: String, passages: [Commonplace.Passage], columns: Int
    var placed = false
    @ViewBuilder let title: Title
    private static var gutter: CGFloat { 52 }

    var body: some View {
        let one = (measure - Self.gutter * CGFloat(columns - 1)) / CGFloat(columns)
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    title.padding(.top, Gap.wide).padding(.bottom, Gap.page)
                    HStack(alignment: .top, spacing: Self.gutter) {
                        ForEach(Array(dealt(one).enumerated()), id: \.offset) { _, column in
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(column) { p in PassageSlip(passage: p, placed: placed, narrow: columns > 1) { volume.take(p.id) }.padding(.bottom, 54).id(p.id) }
                            }
                            .scrollTargetLayout().frame(width: one)
                        }
                    }
                    .environment(\.measure, one)
                }
            }
            .modifier(Column())
            .onScrollTargetVisibilityChange(idType: String.self) { volume.tops[name] = $0.first }
            .onAppear { if let id = volume.tops[name], id != passages.first?.id { scroll.scrollTo(id, anchor: .top) } }
        }
    }
    /// Deals the slips into columns so they come out about even.
    private func dealt(_ wide: CGFloat) -> [[Commonplace.Passage]] {
        guard columns > 1 else { return [passages] }
        var out = Array(repeating: [Commonplace.Passage](), count: columns), tall = Array(repeating: 0.0, count: columns)
        for p in passages {
            let i = tall.firstIndex(of: tall.min()!)!, cut = Cut.of(p.words, alone: false)
            out[i].append(p)
            tall[i] += min(12, (Double(p.words.count) * cut.size * 0.45 / wide).rounded(.up)) * cut.line + 110 + (p.mark.thought == nil ? 0 : 60)
        }
        return out
    }
}

struct PassageSlip: View {
    @Environment(Desk.self) private var desk
    @Environment(Volume.self) private var volume
    let passage: Commonplace.Passage
    var placed = false          // in its own book, say where rather than whose
    var narrow = false
    let go: () -> Void

    var body: some View {
        Button(action: go) {
            VStack(alignment: .leading, spacing: Gap.step) {
                Quotation(words: passage.words, cut: .of(passage.words, alone: false), washed: volume.shown == passage.id, lines: 12)
                if placed { Running(passage.chapter) } else { Source(passage: passage, stacked: narrow) }
                if let thought = passage.mark.thought { Text(thought).font(.book(17, italic: true)).lineHeight(.exact(points: 23)).multilineTextAlignment(.leading).lineLimit(4) }
            }
            .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
        }
        .buttonStyle(Press()).accessibilityElement(children: .combine)
    }
}
