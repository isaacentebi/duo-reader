import SwiftUI

/// Touch a highlight and this rises beside it: your note, what the passage speaks to in other books, and what you can do.
struct MarkSlip: View {
    @Environment(Desk.self) private var desk
    @Environment(Commonplace.self) private var commonplace
    let reader: Reader, held: Reader.Held
    @State private var thought = ""
    @FocusState private var writing: Bool

    var body: some View {
        let answers = commonplace.answers(to: held.mark.id)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(answers.prefix(2), id: \.0.id) { passage, why in
                VStack(alignment: .leading, spacing: 4) {
                    Text(passage.item.title).font(.book(14).smallCaps()).tracking(1).foregroundStyle(desk.look.faint.color)
                    Text(why).font(.small).lineSpacing(1).fixedSize(horizontal: false, vertical: true)
                }.padding(.horizontal, 20).padding(.vertical, 12)
                Rule().padding(.horizontal, 20)
            }
            TextField("", text: $thought, prompt: Text("Write a note").foregroundStyle(desk.look.faint.color), axis: .vertical)
                .font(.book(17, italic: true)).lineLimit(1...6).focused($writing).padding(.horizontal, 20).padding(.top, 15).padding(.bottom, 13)
                .submitLabel(.done).onSubmit { writing = false }
            Rule().padding(.horizontal, 20)
            HStack(spacing: 0) {
                act("Ask") { reader.act(.ask, on: passage) }
                Spacer()
                act("Copy") { UIPasteboard.general.string = held.mark.text; Feel.keep(); drop() }
                Spacer()
                act("Share") {
                    let mark = held.mark
                    drop()
                    withAnimation(Motion.settle) { reader.sharing = .init(mark: mark, item: reader.item, place: reader.item.whereabouts(.init(section: mark.section, offset: mark.start))) }
                }
                Spacer()
                act("Remove") { let id = held.mark.id; drop(); reader.unmark(id) }
            }.padding(.horizontal, 10)
        }
        .foregroundStyle(desk.look.ink.color).tint(desk.look.rubric.color).frame(width: 316)
        .background {
            RoundedRectangle(cornerRadius: 12).fill(desk.look.leaf.color)
                .shadow(color: .black.opacity(desk.look.night ? 0.4 : 0.05), radius: 2, y: 1).shadow(color: .black.opacity(desk.look.night ? 0.5 : 0.1), radius: 30, y: 14)
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(desk.look.hair.color.opacity(0.7), lineWidth: 0.5) }
        }
        .onAppear { thought = held.mark.thought ?? "" }
        .onDisappear { if thought != held.mark.thought ?? "" { reader.think(thought.trimmingCharacters(in: .whitespacesAndNewlines), on: held.mark.id) } }
    }

    private var passage: Passage { .init(section: held.mark.section, start: held.mark.start, end: held.mark.end, text: held.mark.text) }
    private func drop() { withAnimation(Motion.touch) { reader.held = nil } }
    private func act(_ name: String, _ go: @escaping () -> Void) -> some View { Button(action: go) { face(name) }.buttonStyle(Press()) }
    private func face(_ name: String) -> some View { Text(name).font(.small).padding(.horizontal, 10).frame(minHeight: 48).contentShape(.rect) }
}

/// What you can do with the words you've chosen. It keeps off them, and off the lines around them where it can.
struct ChoiceBar: View {
    @Environment(Desk.self) private var desk
    let reader: Reader
    var body: some View {
        HStack(spacing: 0) {
            word("Highlight", .mark); bar; word("Explain", .explain); bar; word("Ask", .ask); bar; word("Copy", .copy); bar; word("Look up", .look)
        }
        .padding(.horizontal, 4).fixedSize()
        .background { Capsule().fill(desk.look.ink.color).shadow(color: .black.opacity(0.16), radius: 18, y: 7) }
    }
    private var bar: some View { Rectangle().fill(desk.look.paper.color.opacity(0.2)).frame(width: 0.5, height: 18) }
    private func word(_ s: String, _ ask: Reader.Ask) -> some View {
        Button { reader.act(ask) } label: { Text(s).font(.small).foregroundStyle(ask == .mark ? desk.look.lit.color : desk.look.paper.color).padding(.horizontal, 13).frame(minHeight: 44).contentShape(.rect) }.buttonStyle(Press())
    }
}

/// The system dictionary.
struct Meaning: UIViewControllerRepresentable {
    let term: String
    func makeUIViewController(context _: Context) -> UIReferenceLibraryViewController { UIReferenceLibraryViewController(term: term) }
    func updateUIViewController(_: UIReferenceLibraryViewController, context _: Context) {}
}
