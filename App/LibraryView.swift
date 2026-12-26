import SwiftUI
import UniformTypeIdentifiers

/// Every book: what it's called, who wrote it, and its line. Black is what you've read, grey is what's ahead, and red is what
/// you marked. The book you're in comes first.
struct LibraryView: View {
    @Environment(Library.self) private var library
    @Environment(Commonplace.self) private var commonplace
    @Environment(Table.self) private var table
    @Environment(Desk.self) private var desk
    let span: Span
    @State private var adding = false
    @State private var settings = false
    @State private var choosing = false
    @State private var dropping = false
    @State private var held: Item?
    @State private var top = ScrollPosition(edge: .top)

    var body: some View {
        let shelf = library.shelf, now = library.now, longest = shelf.items.map(\.size).max() ?? 1, empty = now == nil && shelf.arriving.isEmpty && !dropping
        // Two columns with the fold between them, or one.
        let wide = span.size.width - span.side * 2, columns = wide > 500 ? 2 : 1, gap = span.spread ? span.side * 2 : 44, one = (wide - gap * Double(columns - 1)) / Double(columns)
        let books = (now.map { [Row.Book.here($0, library.place($0))] } ?? []) + (dropping ? [.coming(Arrival(name: "Drop it here", link: nil, note: nil))] : []) + shelf.arriving.map(Row.Book.coming) + shelf.items.filter { $0.id != now?.id }.map { .here($0, library.place($0)) }
        ZStack(alignment: .topLeading) {
            ScrollView {
                if empty {
                    VStack(alignment: .leading, spacing: Gap.step) { Name("Nothing to read yet"); AddForm(choose: { choosing = true }, done: {}) }.frame(width: one, alignment: .leading).padding(.top, 16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(one), spacing: gap, alignment: .topLeading), count: columns), alignment: .leading, spacing: 0) {
                    ForEach(books) { book in
                        Row(book: book, now: book.item?.id == now?.id, room: one, longest: longest) { item in if held == nil { table.open(item) } } hold: { hold($0) }
                            .anchorPreference(key: Spot.self, value: .bounds) { held != nil && held?.id == book.item?.id ? $0 : nil }
                    }
                }
                .padding(.bottom, 84)
            }
            .contentMargins(.horizontal, span.side, for: .scrollContent).contentMargins(.top, span.top - 16, for: .scrollContent)
            .scrollIndicators(.hidden).scrollPosition($top).fading()
            foot(empty)
            if held != nil || adding { Color.clear.contentShape(.rect).onTapGesture(perform: rest).gesture(DragGesture(minimumDistance: 4).onChanged { _ in rest() }).accessibilityHidden(true) }
        }
        .overlayPreferenceValue(Spot.self) { spot in
            GeometryReader { g in
                if let held, let spot {
                    let at = g[spot]
                    HeldBar(item: held, drop: rest).id(held.id).padding(.bottom, 6).frame(width: at.width, height: at.height, alignment: .bottomTrailing).offset(x: at.minX, y: at.minY).transition(.opacity)
                }
            }
        }
        .ignoresSafeArea().ignoresSafeArea(.keyboard)
        // A small panel at the foot, which makes room for the keyboard.
        .overlay(alignment: .bottomTrailing) {
            if adding {
                AddForm(choose: { choosing = true }, done: rest).padding(.horizontal, span.side).padding(.vertical, Gap.step).frame(width: span.page)
                    .background { desk.look.paper.mix(desk.look.ink, desk.look.night ? 0.14 : 0.08).color.contentShape(.rect).ignoresSafeArea() }
                    .transition(.unfold(.bottom)).accessibilityAction(.escape, rest)
            }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.epub, .pdf], allowsMultipleSelection: true) { r in
            let files = (try? r.get()) ?? []
            if !files.isEmpty { rest() }
            for url in files { Task { await library.add(file: url) } }
        }
        .onDrop(of: [.epub, .pdf, .url, .plainText], isTargeted: Binding { dropping } set: { on in withAnimation(Motion.settle) { dropping = on } }) { library.take($0) }
        .over($settings) { SettingsView(close: $0) }
        // What's first has changed: the book you've just put down, or something on its way in.
        .onChange(of: now?.id) { top.scrollTo(edge: .top) }
        .onChange(of: shelf.arriving.first?.id) { if shelf.arriving.first?.trouble == nil { withAnimation(Motion.settle) { top.scrollTo(edge: .top) } } }
    }

    private func hold(_ item: Item) { Feel.mark(); withAnimation(Motion.touch) { held = item } }
    private func rest() { Reader.lowerKeyboard(); withAnimation(Motion.touch) { held = nil; adding = false } }

    private func foot(_ empty: Bool) -> some View {
        ZStack(alignment: .topLeading) {
            Group {
                if !commonplace.passages.isEmpty {
                    Button { withAnimation(Motion.carry) { table.red = Volume() } } label: { Text("Red").font(.word).foregroundStyle(desk.look.rubric.color).frame(minHeight: 44).contentShape(.rect.inset(by: -12)) }
                        .buttonStyle(Press()).accessibilityHint("Everything you’ve marked")
                }
            }.frame(maxWidth: .infinity, alignment: .leading).atFoot(span)
            HStack(spacing: 26) {
                if !empty { Act("Add", font: .word) { withAnimation(Motion.settle) { adding = true } } }
                Act("Settings", font: .word) { settings = true }
            }.frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, span.side).padding(.bottom, 10).frame(width: span.size.width, height: span.size.height, alignment: .bottom)
        }
    }

    /// Where the book you're holding is.
    private struct Spot: PreferenceKey {
        static var defaultValue: Anchor<CGRect>? { nil }
        static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
    }
}

/// A book in the library.
private struct Row: View {
    @Environment(Library.self) private var library
    @Environment(Desk.self) private var desk
    /// Something keeps the place it was given while it was on its way, so its line turns into the book's.
    enum Book: Identifiable {
        case here(Item, String), coming(Arrival)
        var id: String { switch self { case .here(_, let place): place; case .coming(let a): a.id } }
        var item: Item? { if case .here(let i, _) = self { i } else { nil } }
    }
    let book: Book
    /// The book you're in.
    let now: Bool
    let room: Double, longest: Double
    let open: (Item) -> Void, hold: (Item) -> Void
    @State private var grown = 0.0          // how much of an arriving line has been drawn

    var body: some View {
        if case .coming(let arrival) = book, let trouble = arrival.trouble {
            VStack(alignment: .leading, spacing: 2) {
                Text(arrival.name).font(.word)
                Text(trouble).font(.fine).foregroundStyle(desk.look.faint.color)
                HStack(spacing: Gap.room) {
                    if let link = arrival.link { Act("Try again") { Task { await library.add(link: link, note: arrival.note) } } }
                    Act("Dismiss") { library.forget(arrival) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 16).transition(.opacity)
        } else {
            let item = book.item, name = switch book { case .here(let i, _): i.title; case .coming(let a): a.name }
            Button { item.map(open) } label: { face(name, item).contentShape(.rect) }
                .buttonStyle(Press()).disabled(item == nil)
                .simultaneousGesture(LongPressGesture(minimumDuration: 0.38).onEnded { _ in item.map(hold) })
                .accessibilityLabel(item.map { [$0.title, $0.writers].filter { !$0.isEmpty }.joined(separator: ", ") } ?? "Adding \(name)").accessibilityValue(item?.standing ?? "")
                .accessibilityAction(named: "Share or delete") { item.map(hold) }
                .onAppear { if item == nil { withAnimation(.timingCurve(0.1, 0.6, 0.4, 1, duration: 9)) { grown = 1 } } }
        }
    }

    private func face(_ title: String, _ item: Item?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(now ? .book(20) : .word).lineLimit(2).multilineTextAlignment(.leading).contentTransition(.opacity)
            if let item { let by = item.writers.isEmpty ? item.site : item.writers; if !by.isEmpty { Text(by).font(.fine).foregroundStyle(desk.look.faint.color).lineLimit(1) } }
            BookLine(progress: item?.progress ?? 0, marks: item?.red ?? [], length: item?.drawn(in: room, longest: longest) ?? room * grown, now: (item?.progress ?? 0) * (item?.drawn(in: room, longest: longest) ?? 0)).padding(.top, 6)
            if now, let item { Text(item.standing).font(.fine).foregroundStyle(desk.look.faint.color).padding(.top, 4) }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 16)
    }
}

/// Hold a book, and what you can do with it is beside it, in a few words.
private struct HeldBar: View {
    @Environment(Library.self) private var library
    @Environment(Desk.self) private var desk
    let item: Item, drop: () -> Void
    @State private var sure = false
    var body: some View {
        HStack(spacing: 0) {
            if sure {
                word("Delete it") { drop(); withAnimation(Motion.settle) { library.remove(item) } }
                word("Keep it", drop)
            } else {
                if let link = item.link { ShareLink(item: link) { face("Share") }.buttonStyle(Press()) }
                word("Delete") { withAnimation(Motion.touch) { sure = true } }
            }
        }
        .padding(.horizontal, 8).fixedSize().background(desk.look.ink.color, ignoresSafeAreaEdges: []).accessibilityAction(.escape, drop)
    }
    private func word(_ s: String, _ go: @escaping () -> Void) -> some View { Button(action: go) { face(s) }.buttonStyle(Press()) }
    private func face(_ s: String) -> some View { Text(s).font(.small).foregroundStyle(desk.look.paper.color).padding(.horizontal, 11).frame(minHeight: 44).contentShape(.rect) }
}

/// Adding something: a line to write a link on, and the other ways in.
private struct AddForm: View {
    @Environment(Library.self) private var library
    @Environment(Desk.self) private var desk
    @Environment(\.scenePhase) private var phase
    let choose: () -> Void, done: () -> Void
    @State private var words = ""
    @State private var lost = false             // what you typed isn't a link
    @State private var copied = false
    @FocusState private var writing: Bool
    var body: some View {
        let ready = URL(typed: words) != nil
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Gap.room) {
                TextField("", text: $words, prompt: Text("Type or paste a link").foregroundStyle(desk.look.faint.color))
                    .font(.word).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.done).onSubmit { add(words) }.focused($writing).frame(minHeight: 44).accessibilityLabel("Link")
                if ready { Act("Add", font: .word) { add(words) }.transition(.opacity) }
            }
            .animation(Motion.touch, value: ready)
            Rectangle().fill(desk.look.ink.color).frame(height: 1)
            if lost { Text("That isn’t a link.").font(.small).foregroundStyle(desk.look.faint.color).padding(.top, Gap.near).transition(.opacity) }
            HStack(spacing: 26) {
                if copied { Act("Use copied link", font: .word, action: paste) }
                Act("Choose a file", font: .word, action: choose)
            }
            .padding(.top, Gap.hair)
        }
        .tint(desk.look.rubric.color)
        .onChange(of: words) { withAnimation(Motion.touch) { lost = false } }
        // This only asks whether there is a link. iOS keeps what it says to itself until you tap.
        .task(id: phase) { copied = ((try? await UIPasteboard.general.detectedPatterns(for: [\.probableWebURL])) ?? []).contains(\.probableWebURL) }
    }
    private func paste() {
        Task {
            if let s = try? await UIPasteboard.general.detectedValues(for: [\.probableWebURL]).probableWebURL, !s.isEmpty { add(s) }
            else { withAnimation(Motion.touch) { copied = false }; writing = true }     // you said no, or it wasn't one after all
        }
    }
    private func add(_ s: String) {
        guard let url = URL(typed: s) else { return withAnimation(Motion.touch) { lost = !s.isEmpty } }
        words = ""; done()
        Task { await library.add(link: url) }
    }
}
