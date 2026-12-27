import SwiftUI

struct NotebookView: View {
    @Environment(Desk.self) private var desk
    @Environment(Table.self) private var table
    let span: Span
    private var entries: [Entry] { Notebook.shared.entries }
    private var selected: Entry? { table.selectedIdea ?? (span.spread ? entries.first : nil) }

    var body: some View {
        HStack(spacing: 0) {
            if span.spread || selected == nil {
                VStack(spacing: 0) {
                    Head("Ideas", close: span.spread && selected != nil ? nil : { table.notebook = false; table.selectedIdea = nil })
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(entries) { entry in
                                Button { table.selectedIdea = entry } label: {
                                    Line(entry: entry, selected: selected?.id == entry.id)
                                }.buttonStyle(Press())
                            }
                        }.padding(.horizontal, Gap.side).padding(.bottom, Gap.page)
                    }.scrollIndicators(.hidden)
                }.frame(width: span.page)
            }
            if let selected {
                IdeaView(entry: selected) {
                    table.selectedIdea = nil
                    if span.spread { table.notebook = false }
                }.id(selected.id).frame(width: span.page)
                    .overlay(alignment: .leading) { if span.spread { desk.look.hair.color.frame(width: 0.5) } }
            }
        }
        .padding(.top, max(0, span.top - 24)).frame(width: span.size.width, height: span.size.height)
        .background(desk.look.sheet.color).ignoresSafeArea()
    }

    private struct Line: View {
        @Environment(Desk.self) private var desk
        let entry: Entry, selected: Bool
        var body: some View {
            let idea = entry.idea
            VStack(alignment: .leading, spacing: 9) {
                Text(idea.title).font(.small).foregroundStyle(desk.look.faint.color).lineLimit(1)
                Text(idea.words).font(.ui(19, .medium)).lineSpacing(2).lineLimit(4)
                if let move = idea.moves.first {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "arrow.right")
                        Text(move).lineLimit(2)
                    }.font(.small).foregroundStyle(desk.look.faint.color)
                }
            }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .leading) { if selected { desk.look.rubric.color.frame(width: 2).offset(x: -12) } }
                .padding(.vertical, Gap.room).contentShape(.rect).overlay(alignment: .bottom) { Rule() }
        }
    }
}
