import SwiftUI

/// One passage with a page to itself: the words, your note, and what it speaks to elsewhere.
struct PassagePage: View {
    @Environment(Commonplace.self) private var book
    @Environment(Table.self) private var table
    @Environment(Volume.self) private var volume
    @Environment(Desk.self) private var desk
    let passage: Commonplace.Passage, span: Span
    @State private var asked: [String] = []

    var body: some View {
        ScrollViewReader { scroll in
            Leaf(span: span) {
                VStack(alignment: .leading, spacing: 28) {
                    VStack(alignment: .leading, spacing: Gap.near) {
                        Quotation(words: passage.words, cut: .calm(passage.words, alone: true), red: !gone)
                        VStack(alignment: .leading, spacing: 0) {
                            Source(words: passage.source)
                            Source(words: [passage.chapter, passage.mark.date.formatted(.dateTime.day().month(.wide).year())].filter { !$0.isEmpty }.joined(separator: ", "))
                        }
                    }
                    .padding(.top, Gap.near)
                    if !gone {
                        Note(passage: passage) { withAnimation(Motion.settle) { scroll.scrollTo("note", anchor: .bottom) } }.id("note")
                        if !asked.isEmpty { questions }
                        if !answers.isEmpty { speaks }
                        if !threads.isEmpty { woven }
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize).scrollDismissesKeyboard(.interactively)
        }
        // Read again on the way back from the book, where you may have asked something.
        .task(id: table.reader == nil) {
            let p = passage
            asked = await Task.detached { Commonplace.asked(p) }.value
        }
    }
    private var gone: Bool { book.passage(passage.id) == nil }
    private var answers: [(Commonplace.Passage, why: String)] { book.answers(to: passage.id) }
    private var threads: [Commonplace.Thread] { book.threads(with: passage.id) }
    private func label(_ s: String) -> some View { Text(s).font(.word).foregroundStyle(desk.look.faint.color) }

    private var questions: some View {
        VStack(alignment: .leading, spacing: Gap.hair) {
            label("You asked")
            ForEach(asked, id: \.self) { Text($0).font(.word).lineHeight(.exact(points: 24)) }
        }
    }
    /// What it speaks to, with the other's words in the same red.
    private var speaks: some View {
        VStack(alignment: .leading, spacing: 28) {
            ForEach(answers, id: \.0.id) { other, why in
                Button { volume.turn(to: .passage(other.id)) } label: {
                    VStack(alignment: .leading, spacing: Gap.near) {
                        Text(why).font(.word).lineHeight(.exact(points: 24))
                        Text(other.words).font(.word).lineHeight(.exact(points: 24)).lineLimit(3).foregroundStyle(desk.look.rubric.color)
                        Source(words: other.source)
                    }
                    .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                }
                .buttonStyle(Press())
            }
        }
    }
    private var woven: some View {
        VStack(alignment: .leading, spacing: Gap.room) {
            ForEach(threads) { ThreadEntry(thread: $0) }
        }
    }
}

/// What you think of it. Writing here is writing beside the passage in the book.
private struct Note: View {
    @Environment(Commonplace.self) private var book
    @Environment(Desk.self) private var desk
    let passage: Commonplace.Passage
    /// Keeps the line being written in sight.
    let follow: () -> Void
    @State private var words = ""
    /// What was here before you touched it. Only a change of yours is written down.
    @State private var was = ""
    @FocusState private var pen: Bool
    var body: some View {
        TextField("", text: $words, prompt: Text("What do you think?").foregroundStyle(desk.look.faint.color), axis: .vertical)
            .font(.word).focused($pen).submitLabel(.done).frame(minHeight: 32)
            .onChange(of: passage.mark.thought, initial: true) { if !pen { words = passage.mark.thought ?? ""; was = words } }
            // Return puts the pen down, as it does everywhere a note is one thought long.
            .onChange(of: words) { if words.contains("\n") { words = words.replacing("\n", with: " ").trimmingCharacters(in: .whitespaces); pen = false } else if pen { follow() } }
            .onChange(of: pen) { if pen { Task { try? await Task.sleep(for: .milliseconds(350)); follow() } } else { keep() } }
            .onDisappear(perform: keep)
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in keep() }
            .accessibilityLabel("Your note")
    }
    private func keep() { if words != was { was = words; book.write(words, beside: passage) } }
}

/// What you can do with a passage, in words along the foot of its page.
struct PassageWords: View {
    @Environment(Commonplace.self) private var book
    @Environment(Library.self) private var library
    @Environment(Table.self) private var table
    @Environment(Volume.self) private var volume
    let passage: Commonplace.Passage
    /// The way back, where it shares the line.
    var back: (() -> Void)?
    @State private var copied = false
    var body: some View {
        HStack(spacing: 0) {
            if let back { Act("Back", font: .word, action: back); Spacer(minLength: 0) }
            if book.passage(passage.id) == nil {
                Act("Put back", font: .word) { withAnimation(Motion.settle) { book.putBack(passage) } }
                if back == nil { Spacer(minLength: 0) }
            } else {
                if let item = library.item(passage.item.id) {
                    Act("Open", font: .word) { table.open(item, at: passage.spot) }
                    Spacer(minLength: 0)
                    Act("Ask", font: .word) { table.open(item, at: passage.spot) { $0.act(.ask, on: .init(section: passage.mark.section, start: passage.mark.start, end: passage.mark.end, text: passage.mark.text)) } }
                    Spacer(minLength: 0)
                }
                Act(copied ? "Copied" : "Copy", font: .word) {
                    UIPasteboard.general.string = "“\(passage.plain)”\n\n\(passage.source)"
                    Feel.keep(); copied = true
                }
                .task(id: copied) { guard copied, (try? await Task.sleep(for: .seconds(1.6))) != nil else { return }; copied = false }
                Spacer(minLength: 0)
                Act("Share", font: .word) { volume.sharing = passage }
                Spacer(minLength: 0)
                Act("Remove", font: .word) { volume.remove(passage, from: book) }
            }
        }
        .frame(maxWidth: 395.5)
    }
}
