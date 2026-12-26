import SwiftUI

/// The ideas that keep coming back, the last written first.
struct ThreadList: View {
    @Environment(Commonplace.self) private var book
    @Environment(Volume.self) private var volume
    @Environment(Desk.self) private var desk
    let span: Span

    var body: some View {
        // Open, they take both sides of the fold.
        let threads = book.threads, columns = span.spread ? 2 : 1, wide = min(span.measure, 440)
        Leaf(span: span) {
            VStack(alignment: .leading, spacing: 0) {
                Ways().padding(.bottom, Gap.wide)
                if book.weaving { Reading().padding(.bottom, Gap.wide) }
                else if let trouble = book.trouble {
                    Text("Nothing new this time. \(trouble)").font(.text).foregroundStyle(desk.look.faint.color).frame(maxWidth: wide, alignment: .leading)
                    Act("Try again", font: .text) { Task { await book.weave() } }.padding(.bottom, Gap.room)
                }
                if threads.isEmpty { if !book.weaving { empty.frame(maxWidth: wide, alignment: .leading) } }
                else {
                    ForEach(Array(stride(from: 0, to: threads.count, by: columns)), id: \.self) { i in
                        HStack(alignment: .top, spacing: span.side * 2) { ForEach(threads[i..<min(i + columns, threads.count)]) { ThreadEntry(thread: $0).frame(width: wide, alignment: .leading) } }.padding(.bottom, Gap.page)
                    }
                    if Accounts.shared.brain == nil { Act("Connect ChatGPT or Claude to keep these going", quiet: true, font: .text) { volume.settings = true } }
                }
            }
        }
        .animation(Motion.settle, value: threads).animation(Motion.settle, value: book.weaving)
        .task { book.weaveIfNeeded() }
    }

    @ViewBuilder private var empty: some View {
        VStack(alignment: .leading, spacing: Gap.step) {
            if Accounts.shared.brain == nil {
                Text("With ChatGPT or Claude connected, Folio reads what you’ve marked and writes here about what your books say to each other.").font(.text).lineHeight(.exact(points: 26))
                Say("Connect") { volume.settings = true }
            } else {
                Text(book.unwoven.isEmpty && book.passages.count > 1 ? "Nothing you’ve marked speaks to anything else yet. That changes with reading." : "Mark a few passages in different books. When two of them speak to each other, you’ll read about it here.").font(.text).lineHeight(.exact(points: 26))
            }
        }
    }
}

/// A thread in a list: what it says, and its string.
struct ThreadEntry: View {
    @Environment(Commonplace.self) private var book
    @Environment(Volume.self) private var volume
    let thread: Commonplace.Thread
    var body: some View {
        Button { volume.turn(to: .thread(thread.id)) } label: {
            VStack(alignment: .leading, spacing: Gap.near) {
                Even(least: 0.5) { Text(thread.title).font(.book(22)).lineHeight(.exact(points: 28)).multilineTextAlignment(.leading) }
                Strung(passages: book.passages(of: thread), wide: 230, small: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
        }
        .buttonStyle(Press()).accessibilityElement().accessibilityLabel(thread.title).accessibilityAddTraits(.isButton)
    }
}

/// Shown while the threads are being written.
private struct Reading: View {
    @Environment(Desk.self) private var desk
    @State private var on = false
    var body: some View {
        Text("Reading what you’ve marked").font(.text).foregroundStyle(desk.look.faint.color).opacity(on ? 1 : 0.4)
            .onAppear { withAnimation(.easeInOut(duration: 1.1).repeatForever()) { on = true } }
    }
}

/// A thread: what it says, and the books it ties together. Closed, the essay follows underneath.
struct ThreadPage: View {
    @Environment(Commonplace.self) private var book
    @Environment(Volume.self) private var volume
    let thread: Commonplace.Thread, span: Span
    var whole = false
    var body: some View {
        let wide = min(span.measure, 440)
        Leaf(span: span) {
            VStack(alignment: .leading, spacing: 0) {
                Name(thread.title).frame(maxWidth: wide, alignment: .leading).padding(.top, Gap.hair)
                Strung(passages: book.passages(of: thread), wide: wide, held: volume.held) { volume.take($0) }.padding(.top, Gap.page)
                if whole { Essay(note: thread.note, passages: book.passages(of: thread)) { volume.take($0) }.environment(\.measure, wide).padding(.top, 52) }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

/// On the spread the essay has the right-hand page.
struct ThreadEssay: View {
    @Environment(Commonplace.self) private var book
    @Environment(Volume.self) private var volume
    let thread: Commonplace.Thread, span: Span
    var body: some View {
        Leaf(span: span) { Essay(note: thread.note, passages: book.passages(of: thread)) { volume.take($0) }.padding(.top, Gap.step) }.scrollBounceBehavior(.basedOnSize)
    }
}

/// The books a thread touches, each as its line, and one red string through the passages in the order they're read. Touch a
/// point on it to go to those words.
struct Strung: View {
    @Environment(Desk.self) private var desk
    @Environment(\.accessibilityReduceMotion) private var calm
    let passages: [Commonplace.Passage], wide: Double
    /// Just the drawing, for a list.
    var small = false
    var held: String?
    var go: ((String) -> Void)?
    @State private var pulled = false

    var body: some View {
        let rows = ThreadString.order(passages.map(\.item.id)), books = rows.map { id in passages.first { $0.item.id == id }!.item }
        // Names keep to a column of their own, where the string never goes.
        let names = small ? 0 : 138.0, gap = small ? 0 : 20.0, room = wide - names - gap - (small ? 3 : 6), pitch = small ? 24.0 : min(84, max(58, 380 / Double(rows.count))), apart = small ? 10.0 : 18.0
        // A short book that holds several of them is drawn long enough to tell them apart.
        let most = books.map { sqrt($0.size) }.max() ?? 1, lines = books.map { item in max(apart * (1 + 1.6 * Double(passages.count { $0.item.id == item.id })), room * sqrt(item.size) / most) }
        let string = ThreadString(passages.map { p in
            let row = rows.firstIndex(of: p.item.id)!, item = books[row]
            return (p.id, row, lines[row] * (item.along(p.mark.section, p.mark.start) + item.along(p.mark.section, p.mark.end)) / 2)
        }, lines: lines, pitch: pitch, apart: apart)
        // Room for the string to go over the first line and under the last.
        let air = small ? 13.0 : 28.0, tall = Double(rows.count - 1) * pitch + air * 2
        ZStack(alignment: .topLeading) {
            if !small {
                ForEach(Array(books.enumerated()), id: \.element.id) { i, item in
                    Text(item.title).font(.small).lineHeight(.exact(points: 21)).lineLimit(2).multilineTextAlignment(.leading).foregroundStyle(desk.look.faint.color)
                        .frame(width: names, height: 44, alignment: .leading).offset(y: air + Double(i) * pitch - 22)
                }
            }
            Drawing(string: string, reached: string.reached, lines: lines, pitch: pitch, air: air, held: held, small: small, far: pulled || calm || small ? 1 : 0,
                    line: desk.look.hair.mix(desk.look.ink, 0.1).color, red: desk.look.rubric.color)
                .frame(width: room + 40, height: tall).offset(x: names + gap - 20)
        }
        .frame(width: wide, height: tall, alignment: .topLeading).contentShape(.rect)
        .onTapGesture { at in
            guard let go, let near = string.knots.min(by: { away($0, at, names + gap, air) < away($1, at, names + gap, air) }), away(near, at, names + gap, air) < 34 else { return }
            go(near.id)
        }
        .allowsHitTesting(go != nil)
        .onAppear { withAnimation(.easeInOut(duration: 0.6)) { pulled = true } }
        .accessibilityElement(children: .ignore)
        .accessibilityChildren { if let go { ForEach(passages) { p in Button("\(p.item.title): \(p.plain)") { go(p.id) } } } }
    }
    private func away(_ k: ThreadString.Knot, _ at: CGPoint, _ x: Double, _ y: Double) -> Double { hypot(k.at.x + x - at.x, k.at.y + y - at.y) }

    private struct Drawing: View, Animatable {
        let string: ThreadString, reached: [Double], lines: [Double], pitch: Double, air: Double, held: String?, small: Bool
        var far: Double
        let line: Color, red: Color
        var animatableData: Double { get { far } set { far = newValue } }
        var body: some View {
            Canvas { c, _ in
                let thick = small ? 2.5 : 4.0, knot = small ? 3.0 : 5.0
                c.translateBy(x: 20, y: air)
                for (i, long) in lines.enumerated() { c.fill(Path(CGRect(x: 0, y: Double(i) * pitch - thick / 2, width: long, height: thick)), with: .color(line)) }
                c.stroke(Path(string.path).trimmedPath(from: 0, to: far), with: .color(red), style: .init(lineWidth: small ? 1.5 : 2, lineCap: .round))
                for (k, at) in zip(string.knots, reached) where far > 0 && far >= at - 0.001 {
                    let r = (k.id == held ? 1.7 : 1) * knot * (at == 0 ? 1 : min(1, (far - at) / 0.06 + (at > 0.94 ? 1 : 0)))
                    c.fill(Path(ellipseIn: CGRect(x: k.at.x - r, y: k.at.y - r, width: r * 2, height: r * 2)), with: .color(red))
                }
            }
            .animation(Motion.touch, value: held)
        }
    }
}
