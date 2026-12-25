import SwiftUI

/// The ideas that keep coming back, in the order they were last written.
struct ThreadList: View {
    @Environment(Commonplace.self) private var book
    @Environment(Volume.self) private var volume
    @Environment(Desk.self) private var desk
    let columns: Int
    var margin = Gap.page

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: Gap.hair) {
                    Text("Threads").font(.display)
                    if book.weaving { Reading() }
                    else if let trouble = book.trouble {
                        Text("Nothing new this time. \(trouble)").font(.small).italic().foregroundStyle(desk.look.faint.color)
                        Button("Try again") { Task { await book.weave() } }.font(.small).underline().buttonStyle(Press()).frame(minHeight: 44)
                    } else if !book.threads.isEmpty { Text("What your books say to each other").font(.small).italic().lineHeight(.exact(points: 27)).foregroundStyle(desk.look.faint.color) }
                }
                .padding(.top, Gap.room).padding(.bottom, Gap.wide)
                if book.threads.isEmpty { if !book.weaving { empty } }
                else if columns == 1 { VStack(alignment: .leading, spacing: 0) { ForEach(book.threads) { entry($0) } } }
                else {
                    let threads = book.threads
                    ForEach(Array(stride(from: 0, to: threads.count, by: 2)), id: \.self) { i in
                        HStack(alignment: .top, spacing: Gap.wide * 2) { entry(threads[i]); if i + 1 < threads.count { entry(threads[i + 1]) } else { Color.clear.frame(maxWidth: .infinity, maxHeight: 1) } }
                    }
                }
                if !book.threads.isEmpty, Accounts.shared.brain == nil {
                    Button("Connect ChatGPT or Claude to keep these going") { volume.settings = true }.font(.small).italic().foregroundStyle(desk.look.faint.color).buttonStyle(Press()).frame(minHeight: 44).padding(.top, Gap.room)
                }
            }
            .padding(.horizontal, margin).padding(.bottom, Gap.page).frame(maxWidth: .infinity, alignment: .leading)
        }
        .modifier(Column()).scrollBounceBehavior(.basedOnSize)
        .animation(Motion.settle, value: book.threads).animation(Motion.settle, value: book.weaving)
        .task { book.weaveIfNeeded() }
    }

    private func entry(_ t: Commonplace.Thread) -> some View {
        Button { volume.turn(to: .thread(t.id)) } label: {
            VStack(alignment: .leading, spacing: Gap.near) {
                Even(least: 0.6) { Text(t.title).font(.title).lineHeight(.multiple(factor: 1.16)).multilineTextAlignment(.leading) }
                Text(Self.voices(book.passages(of: t))).font(.fine.lowercaseSmallCaps()).tracking(0.7).lineHeight(.exact(points: 21)).multilineTextAlignment(.leading).foregroundStyle(desk.look.faint.color)
                if !t.seen { Text("New").font(.small).italic() }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, Gap.room + 4).contentShape(.rect)
        }
        .buttonStyle(Press()).overlay(alignment: .top) { Rule() }
    }
    /// Everyone who speaks in it, once each.
    static func voices(_ p: [Commonplace.Passage]) -> String { p.map(\.author).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: ", ") }

    private var empty: some View {
        VStack(alignment: .leading, spacing: Gap.room) {
            if Accounts.shared.brain == nil {
                Text("With ChatGPT or Claude connected, Folio reads what you’ve marked and writes here about what your books say to each other. As you read on, it rewrites.").font(.text).lineHeight(.exact(points: 28))
                InkButton("Connect") { volume.settings = true }
            } else {
                Text(book.unwoven.isEmpty && book.passages.count > 1 ? "Nothing you’ve marked speaks to anything else yet. That changes with reading." : "Mark a few passages in different books. When two of them speak to each other, you’ll read about it here.").font(.text).lineHeight(.exact(points: 28))
            }
        }
        .frame(maxWidth: 400, alignment: .leading)
    }
}

/// Shown while the threads are being written.
private struct Reading: View {
    @Environment(Desk.self) private var desk
    @State private var on = false
    var body: some View {
        Text("Reading your passages").font(.small).italic().lineHeight(.exact(points: 27)).foregroundStyle(desk.look.faint.color).opacity(on ? 1 : 0.4)
            .onAppear { withAnimation(.easeInOut(duration: 1.1).repeatForever()) { on = true } }
    }
}

/// The title and the essay. On the spread this is the left page.
struct ThreadNote: View {
    @Environment(Commonplace.self) private var book
    let thread: Commonplace.Thread
    var body: some View { ScrollView { ThreadWords(thread: thread).padding(.bottom, Gap.page) }.modifier(Column()).scrollBounceBehavior(.basedOnSize) }
}

private struct ThreadWords: View {
    @Environment(Commonplace.self) private var book
    @Environment(Volume.self) private var volume
    @Environment(Desk.self) private var desk
    let thread: Commonplace.Thread
    var body: some View {
        VStack(alignment: .leading, spacing: Gap.room + Gap.hair) {
            Even { Text(thread.title).font(.display).lineHeight(.multiple(factor: 1.12)) }
            Essay(note: thread.note, passages: book.passages(of: thread)) { volume.take($0) }
            Text("Written \(thread.updated.formatted(.relative(presentation: .named)))").font(.fine).foregroundStyle(desk.look.faint.color)
        }
        .padding(.top, Gap.room).frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { book.see(thread) }
    }
}

/// The passages, one after another, with what each says to the next. On the spread this is the right page.
struct ThreadVoices: View {
    let thread: Commonplace.Thread
    var body: some View { ScrollView { Voices(thread: thread).padding(.top, 56 + Gap.room).padding(.bottom, Gap.page) }.modifier(Column()) }
}

private struct Voices: View {
    @Environment(Commonplace.self) private var book
    @Environment(Volume.self) private var volume
    @Environment(Desk.self) private var desk
    let thread: Commonplace.Thread
    var body: some View {
        let passages = book.passages(of: thread)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(passages.enumerated()), id: \.element.id) { i, p in
                if i > 0 {
                    Rule()
                    if let why = book.why(passages[i - 1].id, p.id) { Text(why).font(.small).italic().lineHeight(.exact(points: 23)).foregroundStyle(desk.look.faint.color).padding(.top, Gap.room) }
                }
                Button { volume.take(p.id) } label: {
                    VStack(alignment: .leading, spacing: Gap.step) {
                        Quotation(words: p.words, cut: .of(p.words, alone: false))
                        Source(passage: p)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, i == 0 ? 0 : Gap.room).padding(.bottom, Gap.room + 4).contentShape(.rect)
                }
                .buttonStyle(Press())
            }
        }
    }
}

/// Closed, a thread is one long page.
struct ThreadPage: View {
    let thread: Commonplace.Thread
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Gap.wide) { ThreadWords(thread: thread); Rule(); Voices(thread: thread) }.padding(.bottom, Gap.page)
        }
        .modifier(Column())
    }
}
