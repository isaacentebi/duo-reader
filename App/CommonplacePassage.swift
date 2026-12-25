import SwiftUI

/// One passage with a page to itself: the words, your note, and what it speaks to elsewhere.
struct PassagePage: View {
    @Environment(Commonplace.self) private var book
    @Environment(Volume.self) private var volume
    @Environment(Desk.self) private var desk
    let passage: Commonplace.Passage, back: Bool
    @State private var asked: [String] = []
    @State private var writing = false

    var body: some View {
        VStack(spacing: 0) {
            Head(back: back ? "Back" : nil) { volume.back() }.frame(height: 56)
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: Gap.wide) {
                        VStack(alignment: .leading, spacing: Gap.room) {
                            Quotation(words: passage.words, cut: cut, washed: true)
                            VStack(alignment: .leading, spacing: 0) {
                                Source(passage: passage, font: .small)
                                Text([passage.chapter, passage.mark.date.formatted(.dateTime.day().month(.wide).year())].filter { !$0.isEmpty }.joined(separator: " · ")).font(.fine).lineHeight(.exact(points: 21)).foregroundStyle(desk.look.faint.color)
                            }
                        }
                        // A short line starts lower on its page, as a chapter does.
                        .padding(.top, cut.size > 22 ? Gap.page * 1.5 : Gap.room)
                        Note(passage: passage, writing: $writing) { withAnimation(Motion.settle) { scroll.scrollTo("note", anchor: .bottom) } }.id("note")
                        if !asked.isEmpty { questions }
                        if !answers.isEmpty { speaks }
                        if !threads.isEmpty { woven }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, Gap.wide)
                }
                .modifier(Column()).scrollBounceBehavior(.basedOnSize).scrollDismissesKeyboard(.interactively)
            }
            if !writing { Actions(passage: passage).transition(.opacity) }
        }
        // Read again on the way back from the book, where you may have asked something.
        .task(id: volume.reader == nil) {
            let p = passage
            asked = await Task.detached { Commonplace.asked(p) }.value
        }
    }
    private var cut: Cut { .of(passage.words, alone: true) }
    private var answers: [(Commonplace.Passage, why: String)] { book.answers(to: passage.id) }
    private var threads: [Commonplace.Thread] { book.threads(with: passage.id) }

    private var questions: some View {
        VStack(alignment: .leading, spacing: Gap.near) {
            Heading("You asked")
            ForEach(asked, id: \.self) { Text($0).font(.text).lineHeight(.exact(points: 27)) }
        }
    }
    private var speaks: some View {
        VStack(alignment: .leading, spacing: 0) {
            Heading("Speaks to").padding(.bottom, Gap.near)
            ForEach(answers, id: \.0.id) { other, why in
                Rule()
                Button { volume.turn(to: .passage(other.id)) } label: {
                    VStack(alignment: .leading, spacing: Gap.step) {
                        Text(why).font(.text).lineHeight(.exact(points: 27))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(other.words).font(.small).italic().lineHeight(.exact(points: 23)).lineLimit(4).foregroundStyle(desk.look.faint.color)
                            Source(passage: other)
                        }
                    }
                    .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, Gap.room).contentShape(.rect)
                }
                .buttonStyle(Press())
            }
        }
    }
    private var woven: some View {
        VStack(alignment: .leading, spacing: 0) {
            Heading(threads.count == 1 ? "In a thread" : "In threads").padding(.bottom, Gap.near)
            ForEach(threads) { t in
                Rule()
                Button { volume.turn(to: .thread(t.id)) } label: {
                    Text(t.title).font(.heading).lineHeight(.exact(points: 29)).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, Gap.room).contentShape(.rect)
                }
                .buttonStyle(Press())
            }
        }
    }
}

/// What you think of it. Writing here is writing beside the passage in the book.
private struct Note: View {
    @Environment(Commonplace.self) private var book
    @Environment(Desk.self) private var desk
    let passage: Commonplace.Passage
    @Binding var writing: Bool
    /// Keeps the line being written in sight.
    let follow: () -> Void
    @State private var words = ""
    @FocusState private var pen: Bool
    var body: some View {
        TextField("", text: $words, prompt: Text("Write beside it").foregroundStyle(desk.look.faint.color), axis: .vertical)
            .font(.text.italic()).lineHeight(.exact(points: 27)).focused($pen).submitLabel(.done)
            .padding(.leading, Gap.step + 2).overlay(alignment: .leading) { Rectangle().fill(writing || !words.isEmpty ? desk.look.ink.color : desk.look.hair.color).frame(width: 1) }
            .frame(minHeight: 32)
            .onAppear { words = passage.mark.thought ?? "" }
            // Return puts the pen down, as it does everywhere a note is one thought long.
            .onChange(of: words) { if words.contains("\n") { words = words.replacing("\n", with: " ").trimmingCharacters(in: .whitespaces); pen = false } else if pen { follow() } }
            .onChange(of: pen) {
                withAnimation(Motion.settle) { writing = pen }
                if pen { Task { try? await Task.sleep(for: .milliseconds(350)); follow() } } else { keep() }
            }
            .onDisappear(perform: keep)
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in keep() }
            .accessibilityLabel("Your note")
    }
    private func keep() { book.write(words, beside: passage) }
}

/// What you can do with a passage, in words.
private struct Actions: View {
    @Environment(Commonplace.self) private var book
    @Environment(Library.self) private var library
    @Environment(Volume.self) private var volume
    @Environment(Desk.self) private var desk
    let passage: Commonplace.Passage
    @State private var copied = false
    var body: some View {
        VStack(spacing: 0) {
            Rule()
            HStack(spacing: 0) {
                if library.item(passage.item.id) != nil {
                    word("Open book") { volume.open(passage, in: library) }
                    Spacer(minLength: 0)
                    word("Ask") { volume.open(passage, in: library) { $0.act(.ask, on: .init(section: passage.mark.section, start: passage.mark.start, end: passage.mark.end, text: passage.mark.text)) } }
                    Spacer(minLength: 0)
                }
                word(copied ? "Copied" : "Copy") {
                    UIPasteboard.general.string = "\(passage.plain)\n\n\(passage.author)\(passage.author == passage.item.title ? "" : ", \(passage.item.title)")"
                    Feel.keep(); copied = true
                }
                .task(id: copied) { guard copied, (try? await Task.sleep(for: .seconds(1.6))) != nil else { return }; withAnimation(Motion.settle) { copied = false } }
                Spacer(minLength: 0)
                word("Share") { volume.sharing = passage }
                Spacer(minLength: 0)
                word("Remove", quiet: true) { volume.removing = passage }
            }
            .padding(.top, Gap.hair).padding(.bottom, Gap.step)
        }
    }
    private func word(_ s: String, quiet: Bool = false, _ go: @escaping () -> Void) -> some View {
        Button(action: go) { Text(s).font(.label).tracking(0.7).foregroundStyle(quiet ? desk.look.faint.color : desk.look.ink.color).contentTransition(.opacity).frame(minHeight: 44).contentShape(.rect) }.buttonStyle(Press())
    }
}
