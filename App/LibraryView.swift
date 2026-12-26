import SwiftUI
import UniformTypeIdentifiers

/// Every book as its line. What you've read lies to the left of the fold in black, what's ahead to the right in grey, and
/// what you marked is red. Closed, the fold is the left edge, and your past is folded away behind it.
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
        let shelf = library.shelf, now = library.now, long = drawn(shelf.items, room: span.measure + span.side), empty = now == nil && shelf.arriving.isEmpty && !dropping
        let back = adding || held != nil
        ZStack(alignment: .topLeading) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if let now { row(.here(now, now.id), long, large: true) }
                    // Hold something over the library and a line begins for it.
                    if dropping { Row(book: .coming(Arrival(name: "", link: nil, note: nil)), long: long, span: span).transition(.opacity) }
                    ForEach(shelf.arriving.map(Row.Book.coming) + shelf.items.filter { $0.id != now?.id }.map { .here($0, library.place($0)) }) { book in row(book, long) }
                }
                .padding(.top, span.top - 28).padding(.bottom, 92)
            }
            .scrollIndicators(.hidden).scrollPosition($top).scrollDisabled(back).accessibilityHidden(back)
            .mask { VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 24)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 32)
                Color.clear.frame(height: 48)
            } }
            foot(empty).opacity(adding ? Self.under : back ? Self.away : 1).accessibilityHidden(back)
            if back { Color.clear.contentShape(.rect).onTapGesture(perform: rest).gesture(DragGesture(minimumDistance: 4).onChanged { _ in rest() }).accessibilityHidden(true) }
            if adding || empty {
                AddLine(span: span, bare: empty, choose: { choosing = true }, done: rest).transition(.opacity)
            }
            if let held, let line = table.lines[held.id] { HeldWords(item: held, line: line.y, span: span, drop: rest).id(held.id).transition(.opacity) }
        }
        .ignoresSafeArea().ignoresSafeArea(.keyboard)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.epub, .pdf], allowsMultipleSelection: true) { r in
            let files = (try? r.get()) ?? []
            if !files.isEmpty { rest() }
            for url in files { Task { await library.add(file: url) } }
        }
        .onDrop(of: [.epub, .pdf, .url, .plainText], isTargeted: Binding { dropping } set: { on in withAnimation(Motion.settle) { dropping = on } }) { library.take($0) }
        .over($settings) { SettingsView(close: $0) }
        // The book you're in is always first, so that's where you come back to.
        .onChange(of: table.covered) { if table.covered { top.scrollTo(edge: .top); held = nil; adding = false } }
    }

    /// How much of the library is left when it steps back, and when there's something written over it.
    private static let away = 0.1, under = 0.03
    private func rest() { withAnimation(Motion.touch) { held = nil; adding = false } }

    private func row(_ book: Row.Book, _ long: @escaping (Item) -> Double, large: Bool = false) -> some View {
        Row(book: book, long: long, span: span, large: large) { item in
            if held == nil { table.open(item) }
        } hold: { item in
            Feel.mark(); withAnimation(Motion.settle) { held = item }
        }
        .opacity(adding ? Self.under : held.map { $0.id != book.item?.id } == true ? Self.away : 1)
    }

    private func foot(_ empty: Bool) -> some View {
        HStack(spacing: 26) {
            if !commonplace.passages.isEmpty {
                Button { withAnimation(Motion.carry) { table.red = Volume() } } label: { Text("Red").font(.text).foregroundStyle(desk.look.rubric.color).frame(minHeight: 44).contentShape(.rect.inset(by: -12)) }.buttonStyle(Press())
            }
            Spacer()
            if !empty { Act("Add", font: .text) { withAnimation(Motion.settle) { adding = true } } }
            Act("Settings", font: .text) { settings = true }
        }
        .atFoot(span)
    }
}

/// A book in the library: what it's called, and its line.
private struct Row: View {
    @Environment(Library.self) private var library
    @Environment(Table.self) private var table
    @Environment(Desk.self) private var desk
    /// Something keeps the place it was given while it was on its way, so its line turns into the book's.
    enum Book: Identifiable {
        case here(Item, String), coming(Arrival)
        var id: String { switch self { case .here(_, let place): place; case .coming(let a): a.id } }
        var item: Item? { if case .here(let i, _) = self { i } else { nil } }
    }
    let book: Book, long: (Item) -> Double, span: Span
    /// The book you're in.
    var large = false
    var open: (Item) -> Void = { _ in }, hold: (Item) -> Void = { _ in }
    @State private var grown = 0.0          // how much of an arriving line has been drawn

    var body: some View {
        if case .coming(let arrival) = book, let trouble = arrival.trouble {
            VStack(alignment: .leading, spacing: 0) {
                Text(arrival.name).font(.text)
                Text(trouble).font(.text).foregroundStyle(desk.look.faint.color)
                HStack(spacing: 26) {
                    if let link = arrival.link { Act("Try again", font: .text) { Task { await library.add(link: link, note: arrival.note) } } }
                    Act("Dismiss", font: .text) { library.forget(arrival) }
                }
            }
            .padding(.leading, span.text).padding(.trailing, span.side).padding(.top, 16).padding(.bottom, 12).transition(.opacity)
        } else {
            let item = book.item, name = switch book { case .here(let i, _): i.title; case .coming(let a): a.name }
            Button { item.map(open) } label: { face(name, item).contentShape(.rect) }
                .buttonStyle(Dim()).disabled(item == nil)
                .simultaneousGesture(LongPressGesture(minimumDuration: 0.38).onEnded { _ in item.map(hold) })
                .accessibilityLabel(item.map { [$0.title, $0.writers].filter { !$0.isEmpty }.joined(separator: ", ") } ?? "Adding \(name)").accessibilityValue(item?.standing ?? "")
                .accessibilityAction(named: "Share or delete") { item.map(hold) }
                .onAppear { if item == nil { withAnimation(.timingCurve(0.1, 0.6, 0.4, 1, duration: 9)) { grown = 1 } } }
        }
    }

    private func face(_ title: String, _ item: Item?) -> some View {
        VStack(alignment: .leading, spacing: large ? 18 : 7) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                if large, span.spread {
                    // Your last words, on the side of the fold where what you've read is.
                    ZStack { if let item { LastWords(item: item, measure: span.measure) } }.frame(width: span.measure, alignment: .leading).padding(.horizontal, span.side)
                }
                Group { if large { Name(title) } else { Text(title).font(.text).lineLimit(2).multilineTextAlignment(.leading).contentTransition(.opacity) } }
                    .padding(.leading, large && span.spread ? span.side : span.text).padding(.trailing, span.side)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            line(item)
        }
        .padding(.top, 16).padding(.bottom, large ? 30 : 12)
    }

    private func line(_ item: Item?) -> some View {
        let length = item.map(long) ?? (span.measure * grown), progress = item?.progress ?? 0, marks = item?.red ?? []
        return BookLine(progress: progress, marks: marks, length: length, now: span.fold)
            // While it's on its way to the page or back, it isn't here.
            .opacity(item != nil && table.flight?.book == item?.id ? 0 : 1).animation(nil, value: table.flight?.book)
            .onGeometryChange(for: Double.self) { $0.frame(in: .global).midY } action: { y in
                if let item { table.lines[item.id] = .init(y: y, fold: span.fold, length: length, progress: progress, marks: marks) }
            }
            .onDisappear { if let item { table.lines[item.id] = nil } }
    }
}

/// A touch that dims and doesn't shrink: a line that's tied to the fold stays there.
private struct Dim: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.opacity(configuration.isPressed ? 0.5 : 1).animation(Motion.touch, value: configuration.isPressed) }
}

/// The words just before the place where you stopped, set as they were on the page. They end at the fold, and the book goes on
/// from there.
private struct LastWords: View {
    @Environment(Desk.self) private var desk
    let item: Item, measure: Double
    @State private var words = ""
    var body: some View {
        let look = desk.look
        Text(words).font(Font(look.type())).lineHeight(.exact(points: (look.size * look.lead).rounded())).foregroundStyle(look.faint.color).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            .opacity(words.isEmpty ? 0 : 1).animation(Motion.settle, value: words.isEmpty)
            .task(id: Key(book: item.id, place: item.place, type: look.type(), measure: measure)) {
                words = item.opened == nil ? "" : await Self.read(item, look.type(), measure)
            }
    }
    private struct Key: Equatable { let book: String, place: Item.Place, type: UIFont, measure: Double }

    /// Three lines of them at most, beginning with a sentence if one begins in time.
    @concurrent private nonisolated static func read(_ item: Item, _ type: UIFont, _ measure: Double) async -> String {
        guard let text = try? JSONDecoder().decode([SectionText].self, from: Data(contentsOf: item.folder.appending(path: "text.json"))) else { return "" }
        var said = ""
        for s in stride(from: min(item.place.section, text.count - 1), through: 0, by: -1) where said.count < 400 {
            let all = text[s].text.utf16, end = s == item.place.section ? all.index(all.startIndex, offsetBy: min(item.place.offset, all.count)) : all.endIndex
            let from = all.index(end, offsetBy: -1500, limitedBy: all.startIndex) ?? all.startIndex
            // Running words only. A heading isn't the last thing you read.
            let paragraphs = (String(all[from..<end]) ?? "").split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            let told = paragraphs.enumerated().filter { $1.count > 60 || $0 == paragraphs.count - 1 && $1.count > 20 || $1.last.map { ".,;:?!”’".contains($0) } == true && $1.count > 12 }.map(\.element)
            said = (told + [said]).filter { !$0.isEmpty }.joined(separator: " ")
        }
        guard !said.isEmpty else { return "" }
        func lines(_ s: Substring) -> [String] {
            let set = CTTypesetterCreateWithAttributedString(NSAttributedString(string: String(s), attributes: [.font: type])), whole = String(s) as NSString
            var at = 0, out: [String] = []
            while case let n = CTTypesetterSuggestLineBreak(set, at, measure), n > 0 { out.append(whole.substring(with: NSRange(location: at, length: n)).trimmingCharacters(in: .whitespaces)); at += n }
            return out
        }
        let tail = said.suffix(600), starts = tail.indices.filter { $0 > tail.startIndex && tail[tail.index(before: $0)] == " " && tail[$0] != " " }
        guard let first = starts.first(where: { lines(tail[$0...]).count <= 3 }) else { return lines(tail).suffix(3).joined(separator: "\n") }
        let sentence = starts.first { $0 >= first && ".?!”".contains(tail[tail.index($0, offsetBy: -2)]) && tail[$0...].count > 90 }
        return lines(tail[(sentence ?? first)...]).joined(separator: "\n")
    }
}

/// Hold a book and the rest step back. What you can do with it is said in the space that makes.
private struct HeldWords: View {
    @Environment(Library.self) private var library
    @Environment(Desk.self) private var desk
    let item: Item, line: Double, span: Span, drop: () -> Void
    @State private var sure = false
    @State private var tall = 100.0
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if sure {
                if !item.marks.isEmpty { Text("What you marked is kept.").font(.text).foregroundStyle(desk.look.faint.color).padding(.bottom, Gap.hair) }
                Say("Delete it") { drop(); withAnimation(Motion.settle) { library.remove(item) } }
                Say("Keep it", action: drop)
            } else {
                if let link = item.link { ShareLink(item: link) { Text("Share").font(.book(27)).frame(minHeight: 46).contentShape(.rect.inset(by: -6)) }.buttonStyle(Press()) }
                Say("Delete") { withAnimation(Motion.touch) { sure = true } }
            }
        }
        .onGeometryChange(for: Double.self) { $0.size.height } action: { tall = $0 }
        .padding(.leading, span.side).offset(y: line + 14 + tall < span.size.height - 24 ? line + 14 : line - 62 - tall)
        .accessibilityAction(.escape, drop)
    }
}

/// Something new begins as a line with nothing on it. Write where it comes from.
private struct AddLine: View {
    @Environment(Library.self) private var library
    @Environment(Desk.self) private var desk
    @Environment(\.scenePhase) private var phase
    let span: Span
    /// There's nothing in the library yet.
    var bare = false
    let choose: () -> Void, done: () -> Void
    @State private var words = ""
    @State private var lost = false             // what you typed isn't a link
    @State private var copied = false
    @State private var out = false
    @FocusState private var writing: Bool
    var body: some View {
        let ready = URL(typed: words) != nil
        VStack(alignment: .leading, spacing: 0) {
            if bare { Name("Nothing to read yet").padding(.leading, span.text).padding(.trailing, span.side).padding(.bottom, Gap.wide) }
            HStack(alignment: .firstTextBaseline, spacing: Gap.room) {
                TextField("", text: $words, prompt: Text("Type or paste a link").foregroundStyle(desk.look.faint.color))
                    .font(.book(27)).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.done).onSubmit { add(words) }.focused($writing).frame(minHeight: 46).accessibilityLabel("Link")
                if ready { Say("Add") { add(words) }.transition(.opacity) }
            }
            .padding(.leading, span.text).padding(.trailing, span.side).animation(Motion.touch, value: ready)
            BookLine(progress: 0, marks: [], length: out ? span.measure + span.side : 0, now: span.fold).padding(.top, 2).padding(.bottom, 14)
            VStack(alignment: .leading, spacing: 0) {
                if lost { Text("That isn’t a link.").font(.text).foregroundStyle(desk.look.faint.color).padding(.bottom, Gap.near).transition(.opacity) }
                if copied { Say("Use copied link", action: paste) }
                Say("Choose a file", action: choose)
            }
            .padding(.leading, span.text)
        }
        .padding(.top, span.top - 8).tint(desk.look.rubric.color)
        .onAppear { withAnimation(Motion.carry) { out = true } }
        .onChange(of: words) { withAnimation(Motion.touch) { lost = false } }
        .accessibilityAction(.escape, done)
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
