import SwiftUI

/// The one small bar: dark, flat, and next to what it's about.
private struct Bar: ViewModifier {
    @Environment(Desk.self) private var desk
    func body(content: Content) -> some View { content.foregroundStyle(desk.look.paper.color).background(desk.look.ink.color, in: .rect(cornerRadius: 22)) }
}
private struct BarWord: View {
    @Environment(Desk.self) private var desk
    let words: String, red: Bool, go: () -> Void
    init(_ words: String, red: Bool = false, go: @escaping () -> Void) { self.words = words; self.red = red; self.go = go }
    var body: some View { Button(action: go) { Text(words).font(.small).foregroundStyle(red ? desk.look.lit.color : desk.look.paper.color).fixedSize().padding(.horizontal, 11).frame(minHeight: 44).contentShape(.rect) }.buttonStyle(Press()) }
}

/// What you can do with the words you've chosen.
struct ChoiceBar: View {
    let reader: Reader
    var body: some View {
        HStack(spacing: 0) {
            BarWord("Highlight", red: true) { reader.act(.mark) }
            BarWord("Explain") { reader.act(.explain) }
            BarWord("Ask") { reader.act(.ask) }
            BarWord("Copy") { reader.act(.copy) }
            BarWord("Look up") { reader.act(.look) }
        }
        .padding(.horizontal, 8).modifier(Bar())
    }
}

/// Touch a highlight and the same bar appears beside it, with your note and what the passage speaks to in other books.
struct MarkBar: View {
    @Environment(Desk.self) private var desk
    @Environment(Commonplace.self) private var commonplace
    let reader: Reader, held: Reader.Held
    @State private var thought = ""
    @State private var noting = false
    @FocusState private var writing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(commonplace.answers(to: held.mark.id).prefix(2), id: \.0.id) { passage, why in
                Text("\(Text(passage.item.title).foregroundStyle(desk.look.lit.color))  \(why)").font(.small).lineHeight(.exact(points: 21)).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 19).padding(.top, 12)
            }
            if noting || !thought.isEmpty {
                TextField("", text: $thought, prompt: Text("Your note").foregroundStyle(desk.look.paper.color.opacity(0.5)), axis: .vertical)
                    .font(.small).lineLimit(1...6).focused($writing).submitLabel(.done).tint(desk.look.lit.color).padding(.horizontal, 19).padding(.top, 12)
                    .onChange(of: thought) { if thought.contains("\n") { thought = thought.replacing("\n", with: ""); writing = false } }
            }
            HStack(spacing: 0) {
                BarWord("Explain") { reader.act(.explain, on: passage) }
                BarWord("Ask") { reader.act(.ask, on: passage) }
                if !noting, thought.isEmpty { BarWord("Note") { withAnimation(Motion.touch) { noting = true }; writing = true } }
                BarWord("Copy") { UIPasteboard.general.string = held.mark.text; Feel.keep(); drop() }
                BarWord("Share") { let mark = held.mark; drop(); withAnimation(Motion.carry) { reader.sharing = .init(mark: mark, item: reader.item, place: reader.item.whereabouts(.init(section: mark.section, offset: mark.start))) } }
                BarWord("Remove") { let id = held.mark.id; drop(); reader.unmark(id) }
            }
            .padding(.horizontal, 8)
        }
        .frame(maxWidth: 418, alignment: .leading).fixedSize(horizontal: !noting && thought.isEmpty && commonplace.answers(to: held.mark.id).isEmpty, vertical: true).modifier(Bar())
        .onAppear { thought = held.mark.thought ?? "" }
        .onDisappear { if thought != held.mark.thought ?? "" { reader.think(thought.trimmingCharacters(in: .whitespacesAndNewlines), on: held.mark.id) } }
    }
    private var passage: Passage { .init(section: held.mark.section, start: held.mark.start, end: held.mark.end, text: held.mark.text) }
    private func drop() { withAnimation(Motion.touch) { reader.held = nil } }
}

/// The system dictionary.
struct Meaning: UIViewControllerRepresentable {
    let term: String
    func makeUIViewController(context _: Context) -> UIReferenceLibraryViewController { UIReferenceLibraryViewController(term: term) }
    func updateUIViewController(_: UIReferenceLibraryViewController, context _: Context) {}
}
