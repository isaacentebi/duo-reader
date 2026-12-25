import SwiftUI

struct LookPanel: View {
    @Environment(Desk.self) private var desk
    var body: some View {
        @Bindable var desk = desk
        ScrollView {
            VStack(spacing: 24) {
                HStack(spacing: 12) {
                    ForEach(Look.Stock.allCases, id: \.self) { stock in
                        let there = { var l = desk.look; l.stock = stock; return l }()
                        Button { withAnimation { desk.look.stock = stock } } label: {
                            Text(stock.rawValue).font(.book(16)).foregroundStyle(there.ink.color).frame(maxWidth: .infinity, minHeight: 58)
                                .background(there.paper.color, in: .rect(cornerRadius: 14))
                                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(desk.look.ink.color.opacity(desk.look.stock == stock ? 0.9 : 0.18), lineWidth: desk.look.stock == stock ? 1.5 : 0.5) }
                        }.buttonStyle(.plain)
                    }
                }
                VStack(spacing: 16) {
                    HStack(spacing: 14) {
                        Image(systemName: "sun.min").frame(width: 26).foregroundStyle(desk.look.faint.color)
                        Slider(value: Binding { desk.look.light ?? UIScreen.main.brightness } set: { desk.look.light = $0 }, in: 0.02...1).accessibilityLabel("Light")
                        Button { desk.look.light = nil } label: { Image(systemName: desk.look.light == nil ? "a.circle.fill" : "a.circle").frame(width: 26, height: 44).contentShape(.rect) }.buttonStyle(.plain).accessibilityLabel("Follow iPhone brightness")
                    }
                    row("Warmth", "lightbulb", "lightbulb.fill", $desk.look.warmth, 0...1, 0.05)
                }
                VStack(spacing: 16) {
                    row("Size", "textformat.size.smaller", "textformat.size.larger", $desk.look.size, 13...34, 1)
                    row("Boldness", "a", "bold", $desk.look.boldness, 0...1, 0.1)
                    row("Spacing", "text.justify", "arrow.up.and.down.text.horizontal", $desk.look.lead, 1.2...1.9, 0.05)
                    row("Margins", "rectangle.portrait", "rectangle.portrait.inset.filled", $desk.look.margin, 0.5...2.4, 0.1)
                }
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(Look.Face.allCases, id: \.self) { face in
                            Button { desk.look.face = face } label: {
                                Text(face.rawValue).font(face == .newYork ? .system(size: 17, design: .serif) : .custom(face.name, size: 17)).padding(.horizontal, 16).frame(minHeight: 44)
                                    .overlay { Capsule().strokeBorder(desk.look.ink.color.opacity(desk.look.face == face ? 0.9 : 0.18), lineWidth: desk.look.face == face ? 1.5 : 0.5) }
                            }.buttonStyle(.plain)
                        }
                    }.padding(.horizontal, 24)
                }.scrollIndicators(.hidden).padding(.horizontal, -24)
                VStack(spacing: 10) {
                    Toggle("Justified lines", isOn: $desk.look.justify)
                    Toggle("Sliding page turns", isOn: $desk.look.glide)
                }.font(.book(16))
            }
            .padding(24).padding(.top, 8)
        }
        .foregroundStyle(desk.look.ink.color).tint(desk.look.ink.color)
        .presentationBackground { Leaf() }.presentationDragIndicator(.visible)
    }
    private func row(_ name: String, _ less: String, _ more: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ step: Double) -> some View {
        HStack(spacing: 14) {
            Image(systemName: less).frame(width: 26).foregroundStyle(desk.look.faint.color)
            Slider(value: Binding { value.wrappedValue } set: { v in let s = (v / step).rounded() * step; if s != value.wrappedValue { value.wrappedValue = s } }, in: range).accessibilityLabel(name)
            Image(systemName: more).frame(width: 26).foregroundStyle(desk.look.faint.color)
        }
    }
}

struct ContentsPanel: View {
    @Environment(Desk.self) private var desk
    @Environment(\.dismiss) private var dismiss
    let reader: Reader
    @State private var words = ""
    private enum Tab: String, CaseIterable { case contents = "Contents", highlights = "Highlights" }
    @State private var tab = Tab.contents

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroll in
                List {
                    if !words.isEmpty {
                        ForEach(reader.find(words), id: \.self) { hit in
                            line { Text(reader.around(hit, 70)).font(.book(15)).lineLimit(3) } go: { await reader.pages.flash(hit) }
                        }
                    } else if tab == .contents {
                        let here = reader.item.headings(at: reader.item.place).last
                        ForEach(reader.item.contents, id: \.self) { h in
                            line { Text(h.title).font(.book(17, h == here ? .bold : .regular)).padding(.leading, CGFloat(h.depth) * 18) } go: { await reader.pages.go(h) }.id(h)
                        }.onAppear { scroll.scrollTo(here, anchor: .center) }
                    } else {
                        if reader.item.marks.isEmpty { Text("Hold a word, then drag to choose a passage.").font(.book(16)).italic().foregroundStyle(desk.look.faint.color).listRowBackground(Color.clear).listRowSeparator(.hidden) }
                        ForEach(reader.item.marks.sorted { ($0.section, $0.start) < ($1.section, $1.start) }) { m in
                            line {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(m.text).font(.book(16)).lineLimit(6)
                                    Text(reader.item.whereabouts(.init(section: m.section, offset: m.start)) + (m.talk ? " · Asked about" : "")).font(.book(13)).foregroundStyle(desk.look.faint.color)
                                }
                            } go: { await reader.pages.flash(.init(section: m.section, start: m.start, end: m.end, text: m.text)) }
                            .swipeActions { Button("Remove", role: .destructive) { reader.unmark(m.id) } }
                        }
                    }
                }
                .listStyle(.plain).scrollContentBackground(.hidden)
            }
            .background { Leaf() }
            .searchable(text: $words, prompt: "Search this book")
            .toolbar {
                ToolbarItem(placement: .principal) { Picker("", selection: $tab) { ForEach(Tab.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented).fixedSize() }
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .foregroundStyle(desk.look.ink.color)
    }

    private func line(@ViewBuilder _ label: () -> some View, go: @escaping () async -> Void) -> some View {
        Button { dismiss(); withAnimation { reader.chrome = false }; Task { await go() } } label: { label().frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect) }
            .buttonStyle(.plain).listRowBackground(Color.clear).listRowSeparatorTint(desk.look.hair.color).padding(.vertical, 4)
    }
}

struct NoteView: View {
    @Environment(Desk.self) private var desk
    let note: Reader.Note, go: () -> Void
    @State private var height = 160.0
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(note.text).font(.book(17)).lineSpacing(5).textSelection(.enabled)
                if !note.href.isEmpty { Button("Go to note", action: go).font(.book(15)).italic().foregroundStyle(desk.look.faint.color) }
            }
            .padding(26).padding(.top, 8).frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .foregroundStyle(desk.look.ink.color)
        .presentationDetents([.height(min(height + 20, 520)), .large]).presentationBackground { Leaf() }
    }
}

/// Pictures in full colour, with pinch to zoom.
struct PictureView: View {
    @Environment(\.dismiss) private var dismiss
    let url: URL
    @State private var zoom = 1.0
    @State private var base = 1.0
    @State private var at = CGSize.zero
    @State private var from = CGSize.zero
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let image = UIImage(contentsOfFile: url.path(percentEncoded: false)) {
                Image(uiImage: image).resizable().scaledToFit().background(.white).scaleEffect(zoom).offset(at)
                    .gesture(MagnifyGesture().onChanged { zoom = max(1, base * $0.magnification) }.onEnded { _ in base = zoom; if zoom == 1 { withAnimation { at = .zero; from = .zero } } })
                    .simultaneousGesture(DragGesture().onChanged { if zoom > 1 { at = CGSize(width: from.width + $0.translation.width, height: from.height + $0.translation.height) } }.onEnded { d in
                        if zoom > 1 { from = at } else if abs(d.translation.height) > 80 { dismiss() }
                    })
            }
        }
        .onTapGesture { dismiss() }
    }
}
