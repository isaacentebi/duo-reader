import SwiftUI
import CryptoKit

/// The one small bar: dark, flat, and next to what it's about.
private struct Bar: ViewModifier {
    @Environment(Desk.self) private var desk
    func body(content: Content) -> some View { content.foregroundStyle(desk.look.paper.color).background(desk.look.ink.color, in: .rect(cornerRadius: 22)) }
}
private struct BarWord: View {
    let words: String, pad: Double, go: () -> Void
    init(_ words: String, pad: Double = 10, go: @escaping () -> Void) { self.words = words; self.pad = pad; self.go = go }
    var body: some View { Button(action: go) { Text(words).font(.small).fixedSize().padding(.horizontal, pad).frame(minHeight: 44).contentShape(.rect) }.buttonStyle(Press()) }
}
/// The markers. Touch one and the words are highlighted.
private struct Markers: View {
    var on: Hue?
    let pick: (Hue) -> Void
    var body: some View {
        HStack(spacing: 0) {
            ForEach(Hue.allCases, id: \.self) { hue in
                Button { pick(hue) } label: {
                    Circle().fill(hue.bright.color).frame(width: 22, height: 22).overlay { if on == hue { Circle().strokeBorder(lineWidth: 2).padding(-4) } }.frame(width: 33, height: 44).contentShape(.rect)
                }.buttonStyle(Press()).accessibilityLabel("Highlight in \(hue.rawValue)").accessibilityAddTraits(on == hue ? .isSelected : [])
            }
        }
    }
}

/// The same two rows whether you've chosen words or touched a highlight: its colours and the way to take it off, and under them
/// what else you can do.
private struct Rows<Words: View>: View {
    @Environment(Desk.self) private var desk
    var on: Hue?
    let pick: (Hue) -> Void, remove: (() -> Void)?
    @ViewBuilder let words: Words
    var body: some View {
        HStack(spacing: 0) {
            Markers(on: on, pick: pick)
            Spacer(minLength: 0)
            if let remove { BarWord("Remove", go: remove) }
        }
        .padding(.leading, 13).padding(.trailing, 8)
        Rectangle().fill(desk.look.paper.color.opacity(0.16)).frame(height: 0.5)
        HStack(spacing: 0) { words }.padding(.horizontal, 8)
    }
}

/// What you can do with the words you've chosen.
struct ChoiceBar: View {
    @Environment(Desk.self) private var desk
    let reader: Reader
    @State private var definition: (word: Passage, meaning: String?)?
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let word = reader.word, Accounts.shared.brain != nil {
                Group {
                    if let definition, definition.word == word {
                        Text(definition.meaning ?? "Couldn’t get a definition.").fixedSize(horizontal: false, vertical: true)
                    } else {
                        HStack(spacing: 9) {
                            ProgressView().controlSize(.small).tint(desk.look.paper.color).accessibilityHidden(true)
                            Text("Defining “\(word.text)”…").lineLimit(1)
                        }
                    }
                }
                .font(.small).padding(.horizontal, 19).padding(.top, 14).frame(width: 290, alignment: .leading)
            }
            // Hold a name, and there's who it is.
            if let name = reader.name { WhoLines(reader: reader, name: name.text).padding(.horizontal, 19).padding(.top, 14).frame(width: 398) }
            Rows(on: reader.under.first?.shade, pick: { reader.act(.mark($0)) }, remove: reader.under.isEmpty ? nil : { reader.act(.remove) }) {
                BarWord("Explain") { reader.act(.explain) }
                if reader.item.shelf == .papers { BarWord("Check") { reader.act(.check) } }
                BarWord("Ask") { reader.act(.ask) }
                BarWord("Note") { reader.act(.note) }
                if reader.item.shelf == .papers { BarWord("Idea") { reader.act(.idea) } }
                if Painter.able { BarWord("Picture") { reader.act(.show) } }
                BarWord("Copy") { reader.act(.copy) }
                // A dictionary knows nothing of the people in a book.
                if reader.name == nil && reader.item.shelf != .papers { BarWord("Look up") { reader.act(.look) } }
            }
        }
        .fixedSize(horizontal: true, vertical: true).modifier(Bar())
        .task(id: reader.word) {
            definition = nil
            guard let word = reader.word else { return }
            let value = await reader.whisper.definition(word)
            guard !Task.isCancelled, word == reader.word else { return }
            withAnimation(Motion.touch) { definition = (word, value) }
        }
    }
}

/// Who someone is. The room for it is there from the start, so nothing moves as the words come.
private struct WhoLines: View {
    @Environment(Desk.self) private var desk
    let reader: Reader, name: String
    var ask: (() -> Void)?
    var body: some View {
        let art = reader.whisper.illustration
        HStack(spacing: 13) {
            if let art { Portrait(reader: reader, art: art).id(art.image) }
            if let ask {
                Button(action: ask) { words(art != nil).contentShape(.rect) }
                    .buttonStyle(Press()).accessibilityHint("Ask more in the conversation")
            } else { words(art != nil) }
        }
    }
    private func words(_ illustrated: Bool) -> some View {
        let said = reader.whisper.said
        return VStack(alignment: .leading, spacing: 3) {
            Text(name).font(.ui(15, .semibold)).lineLimit(1)
            let text = Text(said).font(.small).lineHeight(.exact(points: 21)).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .vertical) {
                text
                ScrollView { text }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading).frame(height: illustrated ? 105 : 63, alignment: .topLeading)
            .overlay(alignment: .topLeading) { if said.isEmpty { Dots(ink: desk.look.paper).frame(height: 21).transition(.opacity) } }
        }
    }
}

private struct Portrait: View {
    let reader: Reader, art: Illustration
    @State private var image: UIImage?
    var body: some View {
        let key = SHA256.hash(data: Data(art.image.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        let file = reader.item.folder.appending(path: "portrait-\(key)")
        GeometryReader { geometry in
            if let image {
                Button {
                    reader.picture = .init(id: file, from: geometry.frame(in: .global), credit: art.credit)
                } label: {
                    Image(uiImage: image).resizable().scaledToFill().frame(width: 88, height: 126).clipped()
                }.buttonStyle(Press()).accessibilityLabel("Enlarge picture from \(art.credit)")
            }
        }
        .frame(width: 88, height: 126).background(.primary.opacity(0.07)).clipShape(.rect(cornerRadius: 10))
        .task {
            guard let data = try? await art.fetch(to: file), let picture = UIImage(data: data) else { return }
            image = await picture.byPreparingForDisplay()
        }
    }
}

/// Touch a name and it's said beside it. Touch that to ask more.
struct WhoBar: View {
    let reader: Reader, held: Reader.Held, name: Passage
    var body: some View {
        WhoLines(reader: reader, name: name.text) { reader.act(.ask, on: held.mark.passage) }
            .padding(.horizontal, 19).padding(.vertical, 14).frame(width: 390).modifier(Bar())
    }
}

/// Touch a highlight and the same bar appears beside it, with what it was explained to mean and your note.
struct MarkBar: View {
    @Environment(Desk.self) private var desk
    let reader: Reader, held: Reader.Held
    @State private var thought = ""
    @State private var noting = false
    @FocusState private var writing: Bool

    var body: some View {
        let said = reader.companion.said(about: passage), picture = reader.companion.picture(of: passage), gist = said?.answer.map { Self.gist($0.text) } ?? "", wide = noting || !thought.isEmpty || !gist.characters.isEmpty || picture != nil || held.name != nil
        VStack(alignment: .leading, spacing: 0) {
            if let picture { Kept(url: picture).frame(height: 132).frame(maxWidth: .infinity).clipShape(.rect(topLeadingRadius: 22, topTrailingRadius: 22)) }
            if let name = held.name { WhoLines(reader: reader, name: name.text).padding(.horizontal, 19).padding(.top, 14) }
            // Said once, it's here whenever you touch the words. The rest of the conversation is a touch away.
            if !gist.characters.isEmpty {
                Button { said.map(reader.companion.show); reader.open(about: held.at, passage) } label: {
                    Text(gist).font(.small).lineHeight(.exact(points: 21)).lineLimit(picture == nil ? 9 : 4).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 19).padding(.top, 14).contentShape(.rect)
                }.buttonStyle(Press()).accessibilityHint("Opens the conversation")
            }
            if noting || !thought.isEmpty {
                TextField("", text: $thought, prompt: Text("Your note").foregroundStyle(desk.look.paper.color.opacity(0.5)), axis: .vertical)
                    .font(.small).lineLimit(1...6).focused($writing).submitLabel(.done).tint(desk.look.paper.color).padding(.horizontal, 19).padding(.top, 14).padding(.bottom, 4).writes($writing)
                    .ready($writing, if: noting && thought.isEmpty)
                    .opacity(reader.tidying == mark.id ? 0.55 : 1).animation(Motion.settle, value: reader.tidying)
                    .onChange(of: thought) { if thought.contains("\n") { thought = thought.replacing("\n", with: ""); writing = false } }
                    .onChange(of: writing) { if !writing { keep() } }
            }
            Rows(on: mark.shade, pick: { hue in drop(); reader.act(.mark(hue), on: passage) }, remove: { drop(); reader.unmark(mark.id) }) {
                BarWord("Explain") { reader.act(.explain, on: passage) }
                BarWord("Ask") { reader.act(.ask, on: passage) }
                // Astra has been over your note. What you wrote is a touch away.
                if let rough = reader.rough, rough.id == mark.id, !writing { BarWord("Undo") { withAnimation(Motion.touch) { reader.untidy() } } }
                else if !noting, thought.isEmpty { BarWord("Note") { withAnimation(Motion.touch) { noting = true } } }
                if reader.item.shelf == .papers { BarWord("Idea") { reader.act(.idea, on: passage) } }
                if Painter.able { BarWord("Picture") { reader.act(.show, on: passage) } }
                BarWord("Copy") { UIPasteboard.general.string = mark.text; Feel.keep(); drop() }
                BarWord("Share") { let mark = mark; drop(); withAnimation(Motion.carry) { reader.sharing = .init(mark: mark, item: reader.item, place: reader.item.whereabouts(.init(section: mark.section, offset: mark.start))) } }
            }
        }
        .frame(maxWidth: 418, alignment: .leading).fixedSize(horizontal: !wide, vertical: true).modifier(Bar())
        .onAppear { thought = held.mark.thought ?? ""; noting = held.noting }
        .onChange(of: mark.thought) { if !writing { thought = mark.thought ?? "" } }
        .onDisappear(perform: keep)
    }
    /// As it is now. The one you touched was a copy.
    private var mark: Item.Mark { reader.item.marks.first { $0.id == held.mark.id } ?? held.mark }
    private var passage: Passage { mark.passage }
    private func keep() {
        let words = thought.trimmingCharacters(in: .whitespacesAndNewlines)
        if words != mark.thought ?? "" { reader.think(words, on: held.mark.id) }
    }
    /// An answer as plain running words, without the lines it quotes from the page you're looking at.
    private static func gist(_ answer: String) -> AttributedString {
        let words = answer.split(separator: "\n").filter { !$0.hasPrefix(">") }.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
        return (try? AttributedString(markdown: words, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(words)
    }
    private func drop() { withAnimation(Motion.touch) { reader.held = nil } }
}

/// The system dictionary.
struct Meaning: UIViewControllerRepresentable {
    let term: String
    func makeUIViewController(context _: Context) -> UIReferenceLibraryViewController { UIReferenceLibraryViewController(term: term) }
    func updateUIViewController(_: UIReferenceLibraryViewController, context _: Context) {}
}
