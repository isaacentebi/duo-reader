import SwiftUI

/// One search across the book and what the reader has made of it.
struct BookChat: View {
    @Environment(Desk.self) private var desk
    let reader: Reader
    let revisit: (Companion.Exchange) -> Void
    let select: (Passage) -> Void
    let ask: (String) -> Void
    @State private var words = ""
    @State private var found = Finder.Found()
    @State private var pending = false
    private var companion: Companion { reader.companion }
    private var query: String { words.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func matches(_ fields: String?...) -> Bool {
        query.isEmpty || fields.contains { $0?.localizedStandardContains(query) == true }
    }

    var body: some View {
        let chats = companion.exchanges.reversed().filter { matches($0.question.text, $0.question.passage?.text, $0.answer?.text) }
        let threads = companion.threads.filter { matches($0.title, $0.note) }
        let marks = reader.item.marks.reversed().filter { ($0.shade != nil || $0.thought != nil) && matches($0.text, $0.thought) }
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                TextField("Search book, chats and notes", text: $words).autocorrectionDisabled().textInputAutocapitalization(.never).foregroundStyle(desk.look.ink.color)
                if !words.isEmpty { RoundButton("Clear search", "xmark.circle.fill") { words = "" } }
            }.font(.small).foregroundStyle(desk.look.faint.color).padding(.leading, 14).frame(height: 46)
                .background(desk.look.well.color, in: .rect(cornerRadius: 14)).padding(.horizontal, Gap.side)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if let topic = companion.thread, query.isEmpty {
                        section(topic.title)
                        Text(.init(topic.note)).font(.text).lineSpacing(4).textSelection(.enabled)
                    }
                    if query.isEmpty && companion.thread == nil && Accounts.shared.brain != nil && !companion.busy {
                        section("Ask about the book")
                        if !chats.isEmpty { suggestion("What keeps coming up in my questions?") }
                        else { suggestion("What’s the central idea of this book?") }
                        if !marks.isEmpty { suggestion("What connects my highlights?") }
                        else if reader.item.progress > 0 { suggestion("Remind me where I left off.") }
                        else { suggestion("What should I know before I start?") }
                    }
                    if !threads.isEmpty && (companion.thread == nil || !query.isEmpty) {
                        section("Threads")
                        ForEach(threads) { t in
                            row(t.title, detail: t.note, symbol: "point.3.connected.trianglepath.dotted") {
                                words = ""; companion.thread = t; companion.attached = nil; companion.continuing = nil
                                Reader.lowerKeyboard()
                            }
                        }
                    }
                    if !chats.isEmpty {
                        section("Conversations")
                        ForEach(chats) { e in
                            row(e.question.text == Companion.explain ? e.question.passage?.text ?? e.question.text : e.question.text,
                                detail: e.answer?.text ?? e.question.passage?.text ?? "", symbol: "bubble.left") { revisit(e) }
                        }
                    }
                    if !marks.isEmpty {
                        section("Highlights & notes")
                        ForEach(marks) { m in
                            row(m.thought ?? m.text, detail: m.thought == nil ? reader.item.cited(.init(section: m.section, offset: m.start)) : m.text, symbol: "highlighter") { select(m.passage) }
                        }
                    }
                    if !query.isEmpty {
                        if reader.preparing || pending { ProgressView("Searching the book…").padding(.top, 20) }
                        else if reader.text.isEmpty { Text("Book text unavailable.").padding(.top, 20) }
                        else if found.count == 0 && marks.isEmpty && chats.isEmpty && threads.isEmpty {
                            Text("No matches in this book.").font(.text).foregroundStyle(desk.look.faint.color).padding(.top, 20)
                        }
                        if found.count > 0 {
                            section("In the book · \(found.count)")
                            ForEach(found.chapters) { chapter in
                                Text(chapter.title).font(.label).foregroundStyle(desk.look.rubric.color).padding(.vertical, 10)
                                ForEach(chapter.hits) { h in
                                    Button {
                                        let text = reader.text[h.passage.section].text as NSString
                                        let range = text.rangeOfComposedCharacterSequences(for: NSRange(h.excerpt))
                                        select(.init(section: h.passage.section, start: range.location, end: range.upperBound, text: text.substring(with: range)))
                                    } label: {
                                        Text("\(Text(h.before))\(Text(h.words).bold().foregroundStyle(desk.look.rubric.color))\(Text(h.after))")
                                            .font(.book(19)).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12).contentShape(.rect)
                                    }.buttonStyle(Press())
                                    Rule()
                                }
                            }
                        }
                    }
                }.padding(.horizontal, Gap.side).padding(.bottom, Gap.room)
            }.scrollDismissesKeyboard(.immediately).scrollIndicators(.hidden).id(query + (companion.thread?.id ?? ""))
        }
        .task(id: query) {
            found = .init(); pending = !query.isEmpty
            guard pending else { return }
            await reader.known()
            let result = try? await companion.finder()?.search(query)
            guard !Task.isCancelled else { return }
            found = result ?? .init(); pending = false
        }
    }

    private func section(_ title: String) -> some View {
        Text(title).font(.book(24, .semibold)).padding(.top, 22).padding(.bottom, 6).accessibilityAddTraits(.isHeader)
    }
    private func suggestion(_ text: String) -> some View {
        Button { ask(text) } label: {
            HStack { Text(text).multilineTextAlignment(.leading); Spacer(); Image(systemName: "arrow.up.right") }
                .font(.small).foregroundStyle(desk.look.rubric.color).frame(minHeight: 44).contentShape(.rect)
        }.buttonStyle(Press())
    }
    @ViewBuilder private func row(_ title: String, detail: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol).font(.small).frame(width: 20).foregroundStyle(desk.look.rubric.color)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.ui(16, .medium)).lineLimit(2)
                    if !detail.isEmpty { Text(detail).font(.small).lineLimit(2).foregroundStyle(desk.look.faint.color) }
                }.multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.fine).foregroundStyle(desk.look.faint.color)
            }.padding(.vertical, 14).contentShape(.rect)
        }.buttonStyle(Press())
        Rule()
    }
}
