import SwiftUI

/// Every passage you've marked, set as slips.
struct Wall: View {
    @Environment(Commonplace.self) private var book
    @Environment(Desk.self) private var desk
    var columns = 1
    var body: some View {
        Slips(name: "newest", passages: book.passages, columns: columns) {
            VStack(alignment: .leading, spacing: Gap.hair) {
                Text("Commonplace").font(.display)
                Text(book.passages.isEmpty ? "Hold a word in any book, drag across a passage and choose Highlight. It will be here, beside everything else you’ve marked." : book.count)
                    .font(book.passages.isEmpty ? .text : .small).italic().lineHeight(.exact(points: 27)).foregroundStyle(desk.look.faint.color)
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
            VStack(alignment: .leading, spacing: 0) {
                Text("Books").font(.display).padding(.top, Gap.room).padding(.bottom, Gap.room)
                ForEach(book.books, id: \.item.id) { item, passages in
                    Button { volume.turn(to: .book(item.id)) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(alignment: .lastTextBaseline, spacing: Gap.near) {
                                Text(item.title).font(.heading).lineHeight(.exact(points: 29)).lineLimit(2).multilineTextAlignment(.leading).layoutPriority(1)
                                Leader()
                                Text("\(passages.count)").font(.text).monospacedDigit()
                            }
                            if !item.byline.isEmpty { Text(item.byline).font(.small).italic().foregroundStyle(desk.look.faint.color).lineLimit(1) }
                        }
                        .padding(.vertical, Gap.step).contentShape(.rect)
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
                VStack(alignment: .leading, spacing: Gap.hair) {
                    Text(item.title).font(.display).lineHeight(.multiple(factor: 1.1))
                    if !item.byline.isEmpty { Text(item.byline).font(.small).italic().foregroundStyle(desk.look.faint.color) }
                    if item.gone == true { Text("No longer on your shelf. What you marked is kept.").font(.fine).foregroundStyle(desk.look.faint.color).padding(.top, Gap.hair) }
                }
            }
        }
    }
}

/// A run of slips, only as many made at a time as can be seen.
private struct Slips<Title: View>: View {
    @Environment(Volume.self) private var volume
    let name: String, passages: [Commonplace.Passage], columns: Int
    var placed = false
    @ViewBuilder let title: Title

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    title.padding(.top, Gap.room).padding(.bottom, Gap.wide)
                    HStack(alignment: .top, spacing: Gap.page) {
                        ForEach(Array(dealt.enumerated()), id: \.offset) { _, column in
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(column) { p in Slip(passage: p, placed: placed, narrow: columns > 1) { volume.take(p.id) }.id(p.id) }
                            }
                            .scrollTargetLayout()
                        }
                    }
                }
                .padding(.bottom, Gap.page)
            }
            .modifier(Column())
            .onScrollTargetVisibilityChange(idType: String.self) { volume.tops[name] = $0.first }
            .onAppear { if let id = volume.tops[name], id != passages.first?.id { scroll.scrollTo(id, anchor: .top) } }
        }
    }
    /// Deals the slips into columns so they come out about even.
    private var dealt: [[Commonplace.Passage]] {
        guard columns > 1 else { return [passages] }
        var out = Array(repeating: [Commonplace.Passage](), count: columns), tall = Array(repeating: 0.0, count: columns)
        for p in passages {
            let i = tall.firstIndex(of: tall.min()!)!, cut = Cut.of(p.words, alone: false)
            out[i].append(p)
            tall[i] += min(9, (Double(p.words.count) * cut.size * 0.5 / 270).rounded(.up)) * cut.line + 90 + (p.mark.thought == nil ? 0 : 50)
        }
        return out
    }
}

struct Slip: View {
    @Environment(Desk.self) private var desk
    @Environment(Volume.self) private var volume
    let passage: Commonplace.Passage
    var placed = false          // in its own book, say where rather than whose
    var narrow = false
    let go: () -> Void

    var body: some View {
        Button(action: go) {
            VStack(alignment: .leading, spacing: Gap.step) {
                Quotation(words: passage.words, cut: .of(passage.words, alone: false), washed: volume.shown == passage.id, lines: 9)
                if placed { Text(passage.chapter).font(.fine).italic().foregroundStyle(desk.look.faint.color).lineLimit(1) } else { Source(passage: passage, stacked: narrow) }
                if let thought = passage.mark.thought { Aside(words: thought).lineLimit(3) }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 26).contentShape(.rect)
        }
        .buttonStyle(Press())
        .overlay(alignment: .top) { Rule() }
        .accessibilityElement(children: .combine)
    }
}

/// Something you wrote yourself, set in the margin.
struct Aside: View {
    @Environment(Desk.self) private var desk
    let words: String
    var body: some View {
        Text(words).font(.small).italic().lineHeight(.exact(points: 23)).multilineTextAlignment(.leading)
            .padding(.leading, Gap.step).overlay(alignment: .leading) { Rectangle().fill(desk.look.faint.color).frame(width: 1) }
    }
}
