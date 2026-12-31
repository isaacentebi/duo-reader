import SwiftUI
import UniformTypeIdentifiers

/// Everything you have to read. What you're in the middle of comes first, then books by their covers, then articles and
/// papers in a list.
struct LibraryView: View {
    @Environment(Library.self) private var library
    @Environment(Commonplace.self) private var commonplace
    @Environment(Table.self) private var table
    @Environment(Desk.self) private var desk
    let span: Span
    @State private var adding = false
    /// What you're looking for and what's been found. Kept here, so it's still there when the phone is folded.
    @State private var asked = Asked()
    @State private var settings = false
    @State private var dropping = false
    @State private var top = ScrollPosition(edge: .top)
    @State private var places = Places()

    /// Room for the controls down the side.
    private static let rail = 84.0

    var body: some View {
        @Bindable var table = table
        let shelf = library.shelf, now = library.now, rest = shelf.items.filter { $0.id != now?.id }
        let books = rest.filter { $0.shelf == .books }, papers = rest.filter { $0.shelf == .papers }, articles = rest.filter { $0.shelf == .articles }, coming = !shelf.arriving.isEmpty || dropping
        let edge = span.spread ? 40.0 : Gap.side, wide = span.size.width - edge - Self.rail
        ZStack(alignment: .topLeading) {
            desk.look.sheet.color
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("Library").font(.display).accessibilityAddTraits(.isHeader)
                        Spacer()
                        if !Notebook.shared.entries.isEmpty {
                            Button { table.notebook = true } label: { Label("Ideas", systemImage: "square.and.pencil").font(.label).frame(height: 44) }.buttonStyle(Press())
                        }
                    }.frame(width: min(wide, span.page - edge - (span.spread ? 40 : 0))).padding(.bottom, Gap.room)
                    if shelf.items.isEmpty, !coming {
                        VStack(alignment: .leading, spacing: Gap.step) {
                            Text("Nothing to read yet. Add a book, a paper or anything on the web.").font(.text).lineSpacing(4).foregroundStyle(desk.look.faint.color)
                            Act("Add something", font: .ui(17, .semibold)) { adding = true }
                        }.frame(maxWidth: 420, alignment: .leading)
                    }
                    if span.spread {
                        // Books on the left page, everything shorter on the right.
                        HStack(alignment: .top, spacing: 0) {
                            VStack(alignment: .leading, spacing: 0) { now.map { Now(item: $0, open: open).padding(.bottom, Gap.wide) }; grid(books, wide: span.page - edge - 40) }.frame(width: span.page - edge - 40, alignment: .leading)
                            Spacer(minLength: 0)
                            VStack(alignment: .leading, spacing: 0) { arriving(shelf.arriving); list("Papers", papers); list("Articles", articles) }.frame(width: span.page - 40 - Self.rail, alignment: .leading)
                        }.frame(width: wide)
                    } else {
                        now.map { Now(item: $0, open: open).padding(.bottom, Gap.wide) }
                        arriving(shelf.arriving)
                        grid(books, wide: wide)
                        list("Papers", papers)
                        list("Articles", articles)
                    }
                }
                .padding(.leading, edge).padding(.trailing, Self.rail).padding(.top, max(span.spread ? 26 : 22, span.head)).padding(.bottom, Gap.page).frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .scrollPosition($top).scrollIndicators(.hidden)
            VStack(spacing: 12) {
                Rail([("Add", "plus", { adding = true })])
                Rail([("Highlights", "highlighter", { withAnimation(Motion.carry) { table.volume = Volume() } }), ("Settings", "gearshape", { settings = true })])
            }
            .position(x: span.railAt.x, y: span.railAt.y + 78)
        }
        .frame(width: span.size.width, height: span.size.height)
        .foregroundStyle(desk.look.ink.color)
        .environment(\.places, places)
        .ignoresSafeArea()
        .onDrop(of: [.epub, .pdf, .url, .plainText], isTargeted: Binding { dropping } set: { on in withAnimation(Motion.settle) { dropping = on } }) { library.take($0) }
        .over($adding, gone: { asked = Asked() }) { _, close in VStack(spacing: 0) { Head("Add", close: close); AddForm(asked: $asked, done: close).padding(.horizontal, Gap.side) } }
        .over($table.bookChat) { reader, _, close in
            TalkView(reader: reader, beside: false, close: close)
                .onDisappear { reader.companion.voice.stop() }
        }
        .over($settings) { SettingsView(close: $1) }
        // What's first has changed: the book you've just put down, or something on its way in.
        .onChange(of: now?.id) { top.scrollTo(edge: .top) }
        .onChange(of: shelf.arriving.first?.id) { if shelf.arriving.first?.trouble == nil { withAnimation(Motion.settle) { top.scrollTo(edge: .top) } } }
    }

    private func open(_ item: Item) { table.open(item, from: places.at[item.id]) }
    private func section(_ words: String) -> some View { Text(words).font(.heading).accessibilityAddTraits(.isHeader).padding(.bottom, 14) }

    @ViewBuilder private func grid(_ books: [Item], wide: Double) -> some View {
        if !books.isEmpty {
            let gap = 18.0, one = ((wide - gap * 2) / 3).rounded(.down)
            section("Books")
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(one), spacing: gap, alignment: .top), count: 3), alignment: .leading, spacing: 22) {
                ForEach(books) { item in
                    Button { open(item) } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            Cover(item: item, width: one, height: (one * 1.5).rounded()).modifier(Stands(item: item))
                            VStack(alignment: .leading, spacing: 5) {
                                Text(item.title).font(.ui(13, .medium)).lineLimit(2).multilineTextAlignment(.leading)
                                if item.progress > 0.005 { Far(progress: item.progress).frame(width: one * 0.6) }
                            }
                        }.contentShape(.rect)
                    }
                    .buttonStyle(Press()).modifier(Held(item: item)).accessibilityLabel("\(item.title), \(item.writers)").accessibilityValue(item.standing)
                }
            }
            .padding(.bottom, Gap.wide)
        }
    }
    @ViewBuilder private func list(_ name: String, _ items: [Item]) -> some View {
        if !items.isEmpty {
            section(name)
            LazyVStack(alignment: .leading, spacing: 18) {
                ForEach(items) { item in
                    Button { open(item) } label: { Line(item: item) }.buttonStyle(Press()).modifier(Held(item: item)).accessibilityValue(item.standing)
                }
            }
            .padding(.bottom, Gap.wide)
        }
    }
    @ViewBuilder private func arriving(_ all: [Arrival]) -> some View {
        if dropping || !all.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                if dropping { Text("Drop it here").font(.ui(15, .semibold)) }
                ForEach(all) { a in
                    HStack(alignment: .top, spacing: 14) {
                        Group { if a.trouble == nil { ProgressView() } else { Image(systemName: "exclamationmark.circle").font(.system(size: 20)).foregroundStyle(desk.look.rubric.color) } }.frame(width: 24, height: 22)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(a.name).font(.ui(15, .semibold)).lineLimit(2)
                            Text(a.trouble ?? a.doing ?? "Adding").font(.fine).monospacedDigit().foregroundStyle(desk.look.faint.color)
                            if a.trouble != nil {
                                HStack(spacing: Gap.room) {
                                    if let link = a.link { Act("Try again") { Task { await library.add(link: link, note: a.note) } } }
                                    Act("Dismiss", quiet: true) { library.forget(a) }
                                }
                            }
                        }
                    }
                }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(desk.look.well.color, in: .rect(cornerRadius: 18, style: .continuous)).padding(.bottom, Gap.wide).transition(.opacity)
        }
    }
}

/// The controls down the side, the same shape and in the same place wherever you are.
struct Rail: View {
    @Environment(Desk.self) private var desk
    let buttons: [(name: String, symbol: String, go: () -> Void)]
    init(_ buttons: [(String, String, () -> Void)]) { self.buttons = buttons }
    var body: some View {
        VStack(spacing: 0) {
            ForEach(buttons, id: \.name) { b in
                Button(action: b.go) { Image(systemName: b.symbol).font(.system(size: 18, weight: .medium)).accessibilityHidden(true).frame(width: 48, height: 48).contentShape(.rect) }.buttonStyle(Press()).accessibilityLabel(b.name)
            }
        }
        .foregroundStyle(desk.look.ink.color).raised(.capsule)
    }
}

/// Where each cover stands on the screen, so its book can open out of it. Nothing is redrawn when it changes.
private final class Places { var at: [String: CGRect] = [:] }
private extension EnvironmentValues { @Entry var places: Places? }
private struct Stands: ViewModifier {
    @Environment(\.places) private var places
    let item: Item
    func body(content: Content) -> some View { content.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { places?.at[item.id] = $0 } }
}

/// How far you've got.
private struct Far: View {
    @Environment(Desk.self) private var desk
    let progress: Double
    var body: some View { Capsule().fill(desk.look.ink.color.opacity(0.14)).overlay(alignment: .leading) { GeometryReader { g in Capsule().fill(desk.look.ink.color).frame(width: max(4, g.size.width * progress)) } }.frame(height: 4).accessibilityHidden(true) }
}

/// The book you're in the middle of.
private struct Now: View {
    @Environment(Table.self) private var table
    @Environment(Desk.self) private var desk
    let item: Item, open: (Item) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { open(item) } label: {
                HStack(alignment: .top, spacing: 18) {
                    Cover(item: item, width: 100, height: 150).modifier(Stands(item: item))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.opened == nil ? "Start" : "Continue").font(.ui(13, .semibold)).foregroundStyle(desk.look.rubric.color)
                        Text(item.title).font(.ui(20, .semibold)).lineLimit(3).multilineTextAlignment(.leading)
                        Text(item.writers.isEmpty ? item.site : item.writers).font(.small).foregroundStyle(desk.look.faint.color).lineLimit(1)
                        Spacer(minLength: Gap.near)
                        if item.progress > 0.005 { Far(progress: item.progress) }
                        Text(item.standing).font(.fine).foregroundStyle(desk.look.faint.color).lineLimit(1).padding(.top, 3)
                    }.frame(height: 150)
                }
                .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(desk.look.well.color, in: .rect(cornerRadius: 22, style: .continuous)).contentShape(.rect)
            }
            .buttonStyle(Press()).modifier(Held(item: item)).accessibilityLabel("Continue \(item.title)").accessibilityValue(item.standing)
            Button { table.discuss(item) } label: {
                Label("Chat with this book", systemImage: "bubble.left.and.bubble.right").font(.label)
                    .foregroundStyle(desk.look.rubric.color).frame(maxWidth: .infinity, minHeight: 46)
                    .background(desk.look.well.color, in: .capsule)
            }.buttonStyle(Press())
        }
    }
}

/// An article or a paper.
private struct Line: View {
    @Environment(Desk.self) private var desk
    let item: Item
    var body: some View {
        let from = [item.site.isEmpty ? item.writers : item.site, item.standing].filter { !$0.isEmpty }.joined(separator: " · ")
        HStack(spacing: 14) {
            Cover(item: item, width: 54, height: 54).modifier(Stands(item: item))
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).font(.ui(16, .medium)).lineLimit(2).multilineTextAlignment(.leading)
                Text(from).font(.fine).foregroundStyle(desk.look.faint.color).lineLimit(1)
            }
            Spacer(minLength: 0)
        }.contentShape(.rect)
    }
}

/// Hold anything for what you can do with it.
private struct Held: ViewModifier {
    @Environment(Table.self) private var table
    @Environment(Library.self) private var library
    let item: Item
    func body(content: Content) -> some View {
        content.contextMenu {
            Button("Chat with this book", systemImage: "bubble.left.and.bubble.right") { table.discuss(item) }
            if item.kind == .article, let link = item.link {
                let site = item.writer ?? link.site, name = item.site.isEmpty ? site : item.site
                if library.writers[site] != nil {
                    Button("Stop following \(name)", systemImage: "minus.circle") { library.writers[site] = nil }
                } else if let home = URL(string: "/", relativeTo: link)?.absoluteURL {
                    Button("Follow \(name)", systemImage: "plus.circle") { Task { await library.followSite(home) } }
                }
            }
            if let link = item.link { ShareLink(item: link) }
            Button("Delete", systemImage: "trash", role: .destructive) { withAnimation(Motion.settle) { library.remove(item) } }
        }
    }
}

private struct Asked { var words = "", found: Finds.Found?, by = "" }

/// Adding something: a line for its name or its link, and the other ways in.
private struct AddForm: View {
    @Environment(Library.self) private var library
    @Environment(Desk.self) private var desk
    @Environment(\.scenePhase) private var phase
    @Binding var asked: Asked
    let done: () -> Void
    @State private var looking = false
    @State private var copied = false
    @FocusState private var writing: Bool
    var body: some View {
        let link = URL(typed: asked.words), words = asked.words.trimmingCharacters(in: .whitespacesAndNewlines)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Image(systemName: link == nil ? "magnifyingglass" : "link").foregroundStyle(desk.look.faint.color).frame(width: 22).padding(.trailing, 10)
                TextField("", text: $asked.words, prompt: Text("Title, author or link").foregroundStyle(desk.look.faint.color))
                    .font(.word).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search).onSubmit { if let link { add(link) } }.focused($writing).frame(minHeight: 50).accessibilityLabel("Title, author or link")
                if let link { Act("Add", font: .ui(17, .semibold)) { add(link) }.transition(.opacity) }
                else if looking { Dots().transition(.opacity) }
                else if !words.isEmpty {
                    Button { asked = Asked(); writing = true } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 17)).foregroundStyle(desk.look.faint.color).frame(width: 44, height: 44).contentShape(.rect) }
                        .buttonStyle(Press()).padding(.trailing, -12).accessibilityLabel("Clear").transition(.opacity)
                }
            }
            .padding(.horizontal, 16).background(desk.look.well.color, in: .rect(cornerRadius: 16, style: .continuous)).writes($writing).animation(Motion.touch, value: link != nil).animation(Motion.touch, value: looking)
            if words.isEmpty || link != nil {
                HStack(spacing: 10) {
                    if copied { way("Use copied link", "doc.on.clipboard", paste) }
                    way("Choose a file", "folder") { Files.shared.open() }
                }
                .padding(.top, 10)
                Text("Searches arXiv, Project Gutenberg and Standard Ebooks.").font(.small).foregroundStyle(desk.look.faint.color).padding(.top, 14)
                if words.isEmpty, !library.items.contains(where: { $0.link == Library.sampleComic }) {
                    Button { add(Library.sampleComic) } label: {
                        Label("Download sample comic · 562 MB", systemImage: "arrow.down.circle").font(.small).frame(minHeight: 44)
                    }.buttonStyle(Press())
                }
                Spacer(minLength: 0)
            } else { results }
        }
        .tint(desk.look.rubric.color)
        .onAppear {
            Files.shared.chosen = { all in done(); for file in all { Task { await library.add(file: file) } } }
            Files.shared.prepare()
        }
        // A moment after you stop typing. What was found before stays until there's something to take its place.
        .task(id: words) {
            guard words.count > 1, link == nil else { asked.found = nil; asked.by = ""; looking = false; return }
            guard asked.by != words else { return }
            looking = true
            guard (try? await Task.sleep(for: .milliseconds(450))) != nil else { return }
            let all = await Finds.search(words)
            if !Task.isCancelled { asked.found = all; asked.by = words; looking = false }
        }
        // This only asks whether there is a link. iOS keeps what it says to itself until you tap.
        .task(id: phase) { copied = ((try? await UIPasteboard.general.detectedPatterns(for: [\.probableWebURL])) ?? []).contains(\.probableWebURL) }
    }
    private var results: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let found = asked.found {
                    if found.books.isEmpty, found.papers.isEmpty { Text(found.lost ? "Couldn’t reach any of them. Are you online?" : "Nothing by that name.").font(.text).foregroundStyle(desk.look.faint.color).padding(.top, Gap.room) }
                    ForEach(found.papersFirst ? ["Papers", "Books"] : ["Books", "Papers"], id: \.self) { name in
                        let all = name == "Books" ? found.books : found.papers
                        if !all.isEmpty {
                            Heading(name).padding(.top, Gap.room).padding(.bottom, Gap.near)
                            ForEach(all) { find in Button { add(find.link) } label: { row(find) }.buttonStyle(Press()) }
                        }
                    }
                }
            }
            .padding(.bottom, Gap.page)
        }
        .scrollIndicators(.hidden).scrollDismissesKeyboard(.immediately).frame(maxHeight: .infinity)
    }
    private func row(_ find: Find) -> some View {
        HStack(alignment: .top, spacing: 14) {
            if let cover = find.cover {
                desk.look.well.color.overlay { AsyncImage(url: cover) { $0.resizable().scaledToFill() } placeholder: { Color.clear } }.frame(width: 40, height: 60).clipShape(.rect(cornerRadius: 3))
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(find.title).font(.ui(16, .medium)).lineLimit(find.cover == nil ? 3 : 2).multilineTextAlignment(.leading)
                Text([find.by, find.from].filter { !$0.isEmpty }.joined(separator: " · ")).font(.fine).foregroundStyle(desk.look.faint.color).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 9).frame(minHeight: 44).contentShape(.rect)
    }
    private func way(_ s: String, _ symbol: String, _ go: @escaping () -> Void) -> some View {
        Button(action: go) { Label(s, systemImage: symbol).font(.ui(15, .medium)).foregroundStyle(desk.look.ink.color).frame(maxWidth: .infinity).frame(height: 50).background(desk.look.well.color, in: .rect(cornerRadius: 16, style: .continuous)) }.buttonStyle(Press())
    }
    private func paste() {
        Task {
            if let s = try? await UIPasteboard.general.detectedValues(for: [\.probableWebURL]).probableWebURL, let link = URL(typed: s) { add(link) }
            else { withAnimation(Motion.touch) { copied = false }; writing = true }     // you said no, or it wasn't one after all
        }
    }
    private func add(_ link: URL) {
        done()
        Task { library.show(await library.add(link: link)) }
    }
}

/// The iPhone's own file picker. The first one takes iOS a couple of seconds to find, with nothing to show for it, so it's
/// asked for as soon as there's a button that could want it. It opens over whatever is on top, and there's one for the whole
/// app, so folding the phone while it's up loses nothing.
private final class Files: NSObject, UIDocumentPickerDelegate {
    static let shared = Files()
    var chosen: ([URL]) -> Void = { _ in }
    private var picker: UIDocumentPickerViewController?

    func prepare() {
        guard picker == nil else { return }
        let p = UIDocumentPickerViewController(forOpeningContentTypes: [.epub, .pdf])
        p.allowsMultipleSelection = true
        // Where the last one came from. Left to itself, iOS opens Folio's own folder, where there's nothing to choose.
        p.directoryURL = UserDefaults.standard.url(forKey: "files")
        p.delegate = self
        p.loadViewIfNeeded()
        picker = p
    }
    func open() {
        guard let picker, picker.presentingViewController == nil else { return }
        UIApplication.shared.top?.present(picker, animated: true)
    }
    func documentPicker(_: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        UserDefaults.standard.set(urls.first?.deletingLastPathComponent(), forKey: "files")
        picker = nil; prepare(); chosen(urls)
    }
    func documentPickerWasCancelled(_: UIDocumentPickerViewController) { picker = nil; prepare() }
}
