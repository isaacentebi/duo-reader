import SwiftUI

/// A footnote, or a word from Folio: a slip at the foot of the page. Touch anywhere and it's gone.
struct NoteView: View {
    @Environment(Desk.self) private var desk
    @Environment(\.dismiss) private var dismiss
    @Environment(Table.self) private var table
    @Environment(\.openURL) private var openURL
    let note: Reader.Note
    /// Where you touched, so the slip never covers the line you were reading.
    var at: CGPoint?
    var spread = false
    var close: (() -> Void)?
    let go: () -> Void
    @State private var height = 0.0
    @State private var pulled = 0.0

    var body: some View {
        GeometryReader { geo in
            let page = spread ? geo.size.width / 2 : geo.size.width, right = spread && (at?.x ?? geo.size.width) > page
            let wide = min(page - (spread ? 56 : 32), 560), tall = min(height, geo.size.height * 0.46)
            let foot = geo.size.height - 50, above = (at?.y ?? foot + 100) - 26
            // Usually the foot of the page. If that would hide the very line you touched, just above it instead.
            let bottom = above < foot && above > foot - tall && above - tall > 24 ? above : foot
            ZStack(alignment: .topLeading) {
                Color.clear.contentShape(.rect)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Group {
                            if note.ours { VStack(alignment: .leading, spacing: Gap.near) { ForEach(note.text.split(separator: "\n"), id: \.self) { Text($0).font(.text).lineSpacing(3) } } }
                            else { Text(note.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")).font(.book(16)).lineHeight(.exact(points: 23)) }
                        }
                        .padding(.horizontal, 22).padding(.vertical, 18).frame(maxWidth: .infinity, alignment: .leading)
                        if !note.href.isEmpty {
                            Rule().padding(.horizontal, 22)
                            HStack(spacing: Gap.wide) {
                                Act("Copy") { UIPasteboard.general.string = note.text; Feel.keep(); shut() }
                                if let paper = note.paper {
                                    if table.finding == paper { Text("Finding…").font(.ui(14)) }
                                    else if table.missed == paper { Act("Not found · Web") { openURL(paper.web) } }
                                    else { Act("Open") { table.follow(paper) } }
                                }
                                Spacer()
                                Act("All the notes", action: go)
                            }.padding(.horizontal, 22).frame(height: 48)
                        }
                    }
                    .onGeometryChange(for: Double.self) { $0.size.height } action: { height = $0 }
                }
                .scrollBounceBehavior(.basedOnSize).scrollIndicators(.hidden)
                .frame(width: wide, height: tall).clipShape(.rect(cornerRadius: 22, style: .continuous)).raised(.rect(cornerRadius: 22, style: .continuous))
                .offset(x: (right ? page : 0) + (page - wide) / 2, y: bottom - tall + max(-8, pulled))
                .opacity(height == 0 ? 0 : 1)
            }
            .contentShape(.rect)
            .onTapGesture(perform: shut)
            .gesture(Pull(moved: { pulled = $0.height }) { end in if end.height > 60 { shut() } else { withAnimation(Motion.settle) { pulled = 0 } } })
        }
        .foregroundStyle(desk.look.ink.color)
        .transition(.offset(y: 46).combined(with: .opacity))
        .accessibilityAddTraits(.isModal).accessibilityAction(.escape, shut)
    }
    private func shut() { close?() ?? dismiss() }
}
