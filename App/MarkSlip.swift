import SwiftUI

/// Touch a highlight, or finish drawing one, and the rest of the page steps back. What you can do with it is said in the
/// space that makes: across the fold when the phone is open, beside the words when it's closed.
struct MarkWords: View {
    @Environment(Desk.self) private var desk
    @Environment(Commonplace.self) private var commonplace
    let reader: Reader, held: Reader.Held, size: CGSize, sheet: Sheet, spread: Bool
    var keyboard = 0.0
    @State private var thought = ""
    @State private var noting = false
    @State private var tall = 200.0
    @FocusState private var writing: Bool

    private var across: Bool { spread && held.at.minX < size.width / 2 && held.at.maxX > size.width / 2 }

    var body: some View {
        let half = size.width / 2, right = spread && held.at.midX < half
        // Closed, the words stand just under the passage, or just over it when it's near the foot.
        let under = held.at.maxY + 6, over = held.at.minY - 6 - tall, room = size.height - keyboard
        let top = under + tall < room - 12 ? under : over > 12 ? over : max(12, room - tall - 12)
        ZStack(alignment: .topLeading) {
            if across {
                words.padding(.horizontal, sheet.left).padding(.vertical, Gap.near)
                    .frame(width: half, alignment: .leading).background(desk.look.paper.color)
                    .offset(y: sheet.top - Gap.near)
            } else if spread {
                desk.look.paper.color.opacity(0.94).frame(width: half).contentShape(.rect).onTapGesture(perform: drop).offset(x: right ? half : 0)
                words.padding(.horizontal, sheet.left).frame(width: half, alignment: .leading).frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, max(sheet.top - 8, min(held.at.minY - 8, room - tall - 24))).offset(x: right ? half : 0)
            } else {
                words.padding(.horizontal, sheet.left).padding(.vertical, Gap.near).frame(width: size.width, alignment: .leading).background(desk.look.paper.color).offset(y: top)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .foregroundStyle(desk.look.ink.color).tint(desk.look.rubric.color)
        .onAppear { thought = held.mark.thought ?? "" }
        .onDisappear { if thought != held.mark.thought ?? "" { reader.think(thought.trimmingCharacters(in: .whitespacesAndNewlines), on: held.mark.id) } }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: Gap.near) {
            if !noting {
                ForEach(commonplace.answers(to: held.mark.id).prefix(2), id: \.0.id) { passage, why in
                    Text("\(Text(passage.item.title).foregroundStyle(desk.look.rubric.color))  \(why)").font(.text).lineHeight(.exact(points: 25)).fixedSize(horizontal: false, vertical: true).padding(.bottom, Gap.near)
                }
            }
            if noting || !thought.isEmpty {
                TextField("", text: $thought, prompt: Text("What do you think?").foregroundStyle(desk.look.faint.color), axis: .vertical)
                    .font(.book(22)).lineLimit(1...8).focused($writing).submitLabel(.done).padding(.bottom, Gap.near)
                    .onChange(of: thought) { if thought.contains("\n") { thought = thought.replacing("\n", with: ""); writing = false } }
                    .onChange(of: writing) { withAnimation(Motion.touch) { noting = writing } }
            }
            if !noting {
                let lay = spread && !across ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(Wrapped(spacing: 26))
                lay {
                    Say("Explain") { reader.act(.explain, on: passage) }
                    Say("Ask") { reader.act(.ask, on: passage) }
                    if thought.isEmpty { Say("Note") { withAnimation(Motion.touch) { noting = true }; writing = true } }
                    Say("Share") { let mark = held.mark; drop(); withAnimation(Motion.carry) { reader.sharing = .init(mark: mark, item: reader.item, place: reader.item.whereabouts(.init(section: mark.section, offset: mark.start))) } }
                    Say("Copy") { UIPasteboard.general.string = held.mark.text; Feel.keep(); drop() }
                    if held.mark.text.split(separator: " ").count < 4 { Say("Look up") { let words = held.mark.text; drop(); reader.term = .init(id: words) } }
                    Say(held.new ? "Undo" : "Remove") { let id = held.mark.id; drop(); reader.unmark(id) }
                }
            }
        }
        .onGeometryChange(for: Double.self) { $0.size.height } action: { tall = $0 }
    }
    private var passage: Passage { .init(section: held.mark.section, start: held.mark.start, end: held.mark.end, text: held.mark.text) }
    private func drop() { withAnimation(Motion.settle) { reader.held = nil } }
}

/// What you can do with words you've chosen in a PDF, where choosing is the system's.
struct ChoiceBar: View {
    @Environment(Desk.self) private var desk
    let reader: Reader
    var body: some View {
        HStack(spacing: 0) { word("Highlight", .mark); word("Explain", .explain); word("Ask", .ask); word("Copy", .copy); word("Look up", .look) }
            .padding(.horizontal, 8).fixedSize().background(desk.look.ink.color)
    }
    private func word(_ s: String, _ ask: Reader.Ask) -> some View {
        Button { reader.act(ask) } label: { Text(s).font(.small).foregroundStyle(ask == .mark ? desk.look.lit.color : desk.look.paper.color).padding(.horizontal, 11).frame(minHeight: 44).contentShape(.rect) }.buttonStyle(Press())
    }
}

/// The system dictionary.
struct Meaning: UIViewControllerRepresentable {
    let term: String
    func makeUIViewController(context _: Context) -> UIReferenceLibraryViewController { UIReferenceLibraryViewController(term: term) }
    func updateUIViewController(_: UIReferenceLibraryViewController, context _: Context) {}
}
