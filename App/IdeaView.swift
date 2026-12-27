import SwiftUI

struct IdeaView: View {
    @Environment(Desk.self) private var desk
    @Environment(Library.self) private var library
    @Environment(Table.self) private var table
    let entry: Entry
    var start = false
    let close: () -> Void
    @FocusState private var pen: Bool
    @State private var full = false
    @State private var at = ScrollPosition(edge: .top)
    @State private var copied = false
    @State private var related: Entry?
    private var idea: Idea { entry.idea }
    private var notebook: Notebook { .shared }

    var body: some View {
        if let related {
            AnyView(IdeaView(entry: related, close: { self.related = nil }).id(related.id))
        } else {
            VStack(spacing: 0) {
                if let move = entry.move {
                    Head("Plan", close: { entry.move = nil }) {
                        Button(copied ? "Copied" : "Copy brief") {
                            UIPasteboard.general.string = "\(idea.source)\n\n\(idea.words)\n\n\(move)\n\n\(idea.plans[move] ?? "")"
                            Feel.keep(); copied = true
                        }.font(.label).disabled(idea.plans[move] == nil).padding(.trailing, 8)
                    }
                    page { plan(move) }.id(move)
                } else {
                    Head("Idea", close: {
                        if !entry.failed && !start { entry.think(in: library) }
                        close()
                    })
                    page {
                        source
                        HStack(alignment: .top, spacing: 8) {
                            TextField("What if…", text: Binding { idea.words } set: { entry.write($0) }, axis: .vertical)
                                .font(.ui(20, .medium)).lineSpacing(3).focused($pen).writes($pen).padding(.top, 8)
                                .task {
                                    // A figure flying back to its page can hold the keyboard off for a moment. It's asked for until it's there.
                                    guard start, idea.empty else { return }
                                    for _ in 0..<12 where !pen { pen = true; try? await Task.sleep(for: .milliseconds(80)) }
                                }
                            if idea.moves.isEmpty && !entry.writing && !entry.failed {
                                Button(action: send) {
                                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 32)).frame(width: 44, height: 44)
                                }.disabled(idea.empty).opacity(idea.empty ? 0.25 : 1).accessibilityLabel("Think it through")
                            } else { Color.clear.frame(width: 44, height: 44) }
                        }
                        Rule()
                        answer
                    }
                }
            }
            .foregroundStyle(desk.look.ink.color).tint(desk.look.ink.color)
        }
    }

    private func page(@ViewBuilder _ content: () -> some View) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) { content() }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Gap.side).padding(.bottom, pen ? Gap.near : Gap.page)
        }.scrollDismissesKeyboard(.interactively).scrollIndicators(.hidden).scrollPosition($at)
            // The line you're writing stays above the keyboard, however tall what you're writing about is. It's the last thing there.
            .onChange(of: idea.words) { if pen { at.scrollTo(edge: .bottom) } }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in if pen { withAnimation(Motion.touch) { at.scrollTo(edge: .bottom) } } }
    }

    private var source: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                if let paper = library.item(idea.paper) {
                    pen = false
                    table.open(paper, at: idea.place)
                }
            } label: {
                HStack(spacing: 6) {
                    Text(idea.title).lineLimit(1)
                    if table.reader == nil && library.item(idea.paper) != nil { Image(systemName: "arrow.up.right") }
                }.font(.label).foregroundStyle(desk.look.faint.color)
            }.disabled(table.reader != nil || library.item(idea.paper) == nil)
            if let image = idea.image, let file = Shelf.file(for: image) { Figure(file: file, cut: idea.formula) }
            if !idea.formula { Text(idea.passage.text.split(whereSeparator: \.isWhitespace).joined(separator: " "))
                .font(.book(21)).lineSpacing(2).lineLimit(full ? nil : 2).fixedSize(horizontal: false, vertical: true)
                .onTapGesture { full.toggle() } }
        }
    }

    private func send() { pen = false; entry.think(in: library) }

    @ViewBuilder private var answer: some View {
        let live = entry.writing && entry.planning == nil
        let reply = live ? Entry.Answer(entry.draft) : nil
        let words = reply?.insight ?? idea.insight, moves = reply?.moves ?? idea.moves
        if !words.isEmpty { Text(words).font(.text).lineSpacing(4) }
        if live && words.isEmpty { Dots(ink: desk.look.ink) }
        ForEach(Array(moves.enumerated()), id: \.offset) { _, move in
            Button {
                pen = false; copied = false; entry.move = move; entry.think(in: library, plan: move)
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Image(systemName: "arrow.right").foregroundStyle(desk.look.rubric.color)
                    Text(move).font(.ui(17, .medium)).lineSpacing(4).multilineTextAlignment(.leading)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
            }.buttonStyle(Press()).disabled(entry.writing)
        }
        if entry.failed && entry.planning == nil { Button("Try again", action: send).font(.label) }
        if let date = idea.reminder { Label(date.formatted(date: .abbreviated, time: .shortened), systemImage: "bell").font(.small) }
        if !idea.insight.isEmpty {
            ForEach(notebook.entries.filter { idea.ties[$0.id] != nil || $0.idea.ties[idea.id] != nil }) { other in
                Button { pen = false; related = other } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(other.idea.title, systemImage: "link").font(.label).foregroundStyle(desk.look.faint.color)
                        Text(idea.ties[other.id] ?? other.idea.ties[idea.id] ?? "").font(.text).lineSpacing(3)
                    }.multilineTextAlignment(.leading)
                }.buttonStyle(Press())
            }
        }
    }

    @ViewBuilder private func plan(_ move: String) -> some View {
        Text(move).font(.ui(17, .medium)).lineSpacing(3)
        Rule()
        if let text = idea.plans[move] ?? (entry.writing ? entry.draft : nil) {
            Answer(text: text, live: entry.writing, companion: nil, finder: nil, jump: { _ in })
        } else { Button("Try again") { entry.think(in: library, plan: move) } }
    }
}

private struct Figure: View {
    let file: URL, cut: Bool
    @State private var image: UIImage?
    var body: some View {
        Color.clear.frame(height: 110)
            .overlay(alignment: cut ? .leading : .center) { if let image { Image(uiImage: image).resizable().scaledToFit().clipShape(.rect(cornerRadius: cut ? 8 : 0)) } }
            .task(id: file) { image = await UIImage(contentsOfFile: file.path(percentEncoded: false))?.byPreparingForDisplay() }
    }
}
