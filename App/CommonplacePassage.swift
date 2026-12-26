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
            PageHead(back: back ? "Back" : nil) { volume.back() } trail: { Running(passage.chapter) }
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 40) {
                        VStack(alignment: .leading, spacing: Gap.room) {
                            Quotation(words: passage.words, cut: cut, red: !gone)
                            VStack(alignment: .leading, spacing: 0) {
                                Source(passage: passage, size: 17)
                                Text(passage.mark.date.formatted(.dateTime.day().month(.wide).year())).font(.fine).lineHeight(.exact(points: 21)).foregroundStyle(desk.look.faint.color)
                            }
                        }
                        // A short line starts lower on its page, as a chapter does.
                        .padding(.top, cut.size > 25 ? 76 : Gap.wide)
                        if !gone { Note(passage: passage, writing: $writing) { withAnimation(Motion.settle) { scroll.scrollTo("note", anchor: .bottom) } }.id("note") }
                        if !gone, !asked.isEmpty { questions }
                        if !gone, !answers.isEmpty { speaks }
                        if !gone, !threads.isEmpty { woven }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, Gap.page)
                }
                .modifier(Column()).scrollBounceBehavior(.basedOnSize).scrollDismissesKeyboard(.interactively)
            }
            if gone {
                HStack {
                    Text("Removed").font(.book(17, italic: true)).foregroundStyle(desk.look.faint.color)
                    Spacer()
                    Button { withAnimation(Motion.settle) { book.putBack(passage) } } label: { Text("Put back").font(.book(17)).frame(minHeight: 44).contentShape(.rect) }.buttonStyle(Press())
                }
                .padding(.bottom, Gap.room).transition(.opacity)
            } else if !writing { Actions(passage: passage).transition(.opacity) }
        }
        // Read again on the way back from the book, where you may have asked something.
        .task(id: volume.reader == nil) {
            let p = passage
            asked = await Task.detached { Commonplace.asked(p) }.value
        }
    }
    private var gone: Bool { book.passage(passage.id) == nil }
    private var cut: Cut { .of(passage.words, alone: true) }
    private var answers: [(Commonplace.Passage, why: String)] { book.answers(to: passage.id) }
    private var threads: [Commonplace.Thread] { book.threads(with: passage.id) }

    private var questions: some View {
        VStack(alignment: .leading, spacing: Gap.near) {
            Running("You asked")
            ForEach(asked, id: \.self) { Text($0).font(.book(19)).lineHeight(.exact(points: 27)) }
        }
    }
    private var speaks: some View {
        VStack(alignment: .leading, spacing: Gap.wide) {
            ForEach(Array(answers.enumerated()), id: \.element.0.id) { i, answer in
                let (other, why) = answer
                Button { volume.turn(to: .passage(other.id)) } label: {
                    VStack(alignment: .leading, spacing: Gap.near) {
                        if i == 0 { Running("Speaks to") }
                        Even(least: 0.7) { Text(why).font(.book(19)).lineHeight(.exact(points: 27)) }
                        Text(other.words).font(.book(16)).lineHeight(.exact(points: 22)).lineLimit(3).foregroundStyle(desk.look.faint.color).padding(.top, 2)
                        Source(passage: other)
                    }
                    .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                }
                .buttonStyle(Press())
            }
        }
    }
    private var woven: some View {
        VStack(alignment: .leading, spacing: Gap.near) {
            Running(threads.count == 1 ? "In a thread" : "In threads")
            ForEach(threads) { t in
                Button { volume.turn(to: .thread(t.id)) } label: {
                    Even(least: 0.6) { Text(t.title).font(.book(23)).lineHeight(.exact(points: 29)).multilineTextAlignment(.leading) }.frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, Gap.near).contentShape(.rect)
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
    /// What was here before you touched it. Only a change of yours is written down.
    @State private var was = ""
    @FocusState private var pen: Bool
    var body: some View {
        TextField("", text: $words, prompt: Text("Write a note").foregroundStyle(desk.look.faint.color), axis: .vertical)
            .font(.book(20, italic: true)).tint(desk.look.rubric.color).focused($pen).submitLabel(.done).frame(minHeight: 32)
            .onChange(of: passage.mark.thought, initial: true) { if !pen { words = passage.mark.thought ?? ""; was = words } }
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
    private func keep() { if words != was { was = words; book.write(words, beside: passage) } }
}

/// What you can do with a passage, in words.
private struct Actions: View {
    @Environment(Commonplace.self) private var book
    @Environment(Library.self) private var library
    @Environment(Volume.self) private var volume
    let passage: Commonplace.Passage
    @State private var copied = false
    var body: some View {
        HStack(spacing: 0) {
            if library.item(passage.item.id) != nil {
                word("Open book") { volume.open(passage, from: book) }
                Spacer(minLength: 0)
                word("Ask") { volume.open(passage, from: book) { $0.act(.ask, on: .init(section: passage.mark.section, start: passage.mark.start, end: passage.mark.end, text: passage.mark.text)) } }
                Spacer(minLength: 0)
            }
            word(copied ? "Copied" : "Copy") {
                UIPasteboard.general.string = "“\(passage.plain)”\n\n\(passage.author)\(passage.author == passage.item.title ? "" : ", \(passage.item.title)")"
                Feel.keep(); copied = true
            }
            .task(id: copied) { guard copied, (try? await Task.sleep(for: .seconds(1.6))) != nil else { return }; withAnimation(Motion.settle) { copied = false } }
            Spacer(minLength: 0)
            word("Share") { volume.sharing = passage }
            Spacer(minLength: 0)
            word("Remove") { volume.remove(passage, from: book) }
        }
        .padding(.bottom, Gap.room)
    }
    private func word(_ s: String, _ go: @escaping () -> Void) -> some View {
        Button(action: go) { Text(s).font(.book(17)).contentTransition(.opacity).frame(minHeight: 44).contentShape(.rect) }.buttonStyle(Press())
    }
}
