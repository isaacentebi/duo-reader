import SwiftUI

/// The ideas that keep coming back, the last written first.
struct ThreadList: View {
    @Environment(Commonplace.self) private var book
    @Environment(Volume.self) private var volume
    @Environment(Desk.self) private var desk
    /// Across both pages of the open book.
    var spread = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: Gap.room) {
                    Text("Threads").font(.book(44)).lineHeight(.exact(points: 48))
                    if book.weaving { Reading() }
                    else if let trouble = book.trouble {
                        Text("Nothing new this time. \(trouble)").font(.book(17, italic: true)).foregroundStyle(desk.look.faint.color)
                        Button("Try again") { Task { await book.weave() } }.font(.book(17)).buttonStyle(Press()).frame(minHeight: 44)
                    } else if !book.threads.isEmpty { Text("What your books say to each other").font(.book(17, italic: true)).foregroundStyle(desk.look.faint.color) }
                }
                .padding(.top, Gap.wide).padding(.bottom, Gap.page)
                if book.threads.isEmpty { if !book.weaving { empty } }
                else if spread {
                    let threads = book.threads
                    ForEach(Array(stride(from: 0, to: threads.count, by: 2)), id: \.self) { i in
                        HStack(alignment: .top, spacing: 59) { entry(threads[i]); if i + 1 < threads.count { entry(threads[i + 1]) } else { Color.clear.frame(maxWidth: .infinity, maxHeight: 1) } }
                    }
                } else { VStack(alignment: .leading, spacing: 0) { ForEach(book.threads) { entry($0) } } }
                if !book.threads.isEmpty, Accounts.shared.brain == nil {
                    Button("Connect ChatGPT or Claude to keep these going") { volume.settings = true }.font(.book(17, italic: true)).foregroundStyle(desk.look.faint.color).buttonStyle(Press()).frame(minHeight: 44)
                }
            }
            .padding(.bottom, Gap.page).frame(maxWidth: .infinity, alignment: .leading)
        }
        .modifier(Column()).scrollBounceBehavior(.basedOnSize)
        .animation(Motion.settle, value: book.threads).animation(Motion.settle, value: book.weaving)
        .task { book.weaveIfNeeded() }
    }

    private func entry(_ t: Commonplace.Thread) -> some View {
        Button { volume.turn(to: .thread(t.id)) } label: {
            VStack(alignment: .leading, spacing: 10) {
                Even(least: 0.6) { Text(t.title).font(.book(29)).lineHeight(.exact(points: 35)).multilineTextAlignment(.leading) }
                Text(Self.voices(book.passages(of: t))).font(.book(14).smallCaps()).tracking(1.1).lineHeight(.exact(points: 21)).multilineTextAlignment(.leading).foregroundStyle(desk.look.faint.color)
            }
            // A point in the margin, as beside a passage in a book: there's something here you haven't read.
            .overlay(alignment: .topLeading) { if !t.seen { Circle().fill(desk.look.rubric.color).frame(width: 5, height: 5).offset(x: -17, y: 17).accessibilityLabel("New") } }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, Gap.page).contentShape(.rect)
        }
        .buttonStyle(Press())
    }
    /// Everyone who speaks in it, once each.
    static func voices(_ p: [Commonplace.Passage]) -> String { p.map(\.author).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: ", ") }

    private var empty: some View {
        VStack(alignment: .leading, spacing: Gap.wide) {
            if Accounts.shared.brain == nil {
                Text("With ChatGPT or Claude connected, Folio reads what you’ve marked and writes here about what your books say to each other. As you read on, it rewrites.").font(.book(19)).lineHeight(.exact(points: 28))
                InkButton("Connect") { volume.settings = true }
            } else {
                Text(book.unwoven.isEmpty && book.passages.count > 1 ? "Nothing you’ve marked speaks to anything else yet. That changes with reading." : "Mark a few passages in different books. When two of them speak to each other, you’ll read about it here.").font(.book(19)).lineHeight(.exact(points: 28))
            }
        }
        .frame(maxWidth: 396, alignment: .leading)
    }
}

/// Shown while the threads are being written.
private struct Reading: View {
    @Environment(Desk.self) private var desk
    @State private var on = false
    var body: some View {
        Text("Reading your passages").font(.book(17, italic: true)).foregroundStyle(desk.look.faint.color).opacity(on ? 1 : 0.4)
            .onAppear { withAnimation(.easeInOut(duration: 1.1).repeatForever()) { on = true } }
    }
}

/// The essay, opening like a chapter. On the spread this is the left page.
struct ThreadNote: View {
    let thread: Commonplace.Thread
    var body: some View { ScrollView { Opening(thread: thread).padding(.bottom, Gap.page) }.modifier(Column()).scrollBounceBehavior(.basedOnSize) }
}

private struct Opening: View {
    @Environment(Commonplace.self) private var book
    @Environment(Volume.self) private var volume
    @Environment(Desk.self) private var desk
    let thread: Commonplace.Thread
    var body: some View {
        VStack(spacing: 0) {
            Even { Text(thread.title).font(.book(31)).lineHeight(.exact(points: 37)).multilineTextAlignment(.center) }.frame(maxWidth: .infinity).padding(.top, 52).padding(.bottom, 40)
            Essay(note: thread.note, passages: book.passages(of: thread)) { volume.take($0) }
            Text("⁂").font(.book(18)).foregroundStyle(desk.look.faint.color).padding(.top, Gap.room)
        }
        .onAppear { book.see(thread) }
    }
}

/// The passages, one after another, with what each says to the next. On the spread this is the right page.
struct ThreadVoices: View {
    @Environment(Commonplace.self) private var book
    let thread: Commonplace.Thread
    private static let spell: NumberFormatter = { let f = NumberFormatter(); f.numberStyle = .spellOut; return f }()
    var body: some View {
        VStack(spacing: 0) {
            PageHead(back: nil) {} trail: { Running("\(Self.spell.string(from: book.passages(of: thread).count as NSNumber) ?? "") passages") }
            ScrollView { Voices(thread: thread).padding(.top, 52).padding(.bottom, Gap.page) }.modifier(Column()).scrollBounceBehavior(.basedOnSize)
        }
    }
}

private struct Voices: View {
    @Environment(Commonplace.self) private var book
    @Environment(Volume.self) private var volume
    @Environment(Desk.self) private var desk
    let thread: Commonplace.Thread
    var body: some View {
        let passages = book.passages(of: thread)
        VStack(alignment: .leading, spacing: 40) {
            ForEach(Array(passages.enumerated()), id: \.element.id) { i, p in
                if i > 0, let why = book.why(passages[i - 1].id, p.id) {
                    Even(least: 0.7) { Text(why).font(.book(17, italic: true)).lineHeight(.exact(points: 24)) }.foregroundStyle(desk.look.faint.color)
                }
                Button { volume.take(p.id) } label: {
                    VStack(alignment: .leading, spacing: Gap.step) {
                        Quotation(words: p.words, cut: .of(p.words, alone: false))
                        Source(passage: p)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                }
                .buttonStyle(Press())
            }
        }
    }
}

/// Closed, a thread is one long page.
struct ThreadPage: View {
    let thread: Commonplace.Thread
    var body: some View { ScrollView { VStack(alignment: .leading, spacing: 52) { Opening(thread: thread); Voices(thread: thread) }.padding(.bottom, Gap.page) }.modifier(Column()) }
}
