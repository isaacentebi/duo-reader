import SwiftUI

/// The contents of the book, what you've marked in it, and a way to find anything.
struct ContentsPanel: View {
    @Environment(Desk.self) private var desk
    let reader: Reader, close: () -> Void
    @State private var search: Search
    @FocusState private var typing: Bool

    init(reader: Reader, search: Search? = nil, close: @escaping () -> Void) {
        self.reader = reader; self.close = close
        let search = search ?? Search(reader)
        search.come()
        _search = State(initialValue: search)
    }

    private func shut() { search.leave(); typing = false; close() }
    private func go(_ there: @escaping () async -> Void) { shut(); reader.leap(there) }

    var body: some View {
        VStack(spacing: 0) {
            Head("Contents", close: shut)
            Picker("Show", selection: Binding { search.tab } set: { search.tab = $0; typing = $0 == .find }) { ForEach(Search.Tab.allCases.filter { $0 != .route || reader.guide.available }, id: \.self) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).labelsHidden().padding(.horizontal, side).padding(.bottom, Gap.step)
            if search.tab == .find {
                HStack(spacing: Gap.near) {
                    Image(systemName: "magnifyingglass").foregroundStyle(desk.look.faint.color)
                    TextField("", text: $search.words, prompt: Text("A word or a phrase").foregroundStyle(desk.look.faint.color))
                        .focused($typing).submitLabel(.search).autocorrectionDisabled().textInputAutocapitalization(.never).frame(minHeight: 44)
                    if search.asking {
                        if search.answered == search.words { Text("\(search.found.count.formatted())").font(.small).monospacedDigit().foregroundStyle(desk.look.faint.color).contentTransition(.numericText()).transition(.opacity) }
                        Button { search.words = ""; typing = true } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(desk.look.faint.color).frame(width: 36, height: 44).contentShape(.rect) }.buttonStyle(Press()).accessibilityLabel("Clear")
                    }
                }
                .font(.text).padding(.leading, 14).background(desk.look.well.color, in: .rect(cornerRadius: 14, style: .continuous)).writes($typing)
                .animation(Motion.touch, value: search.answered)
                .padding(.horizontal, side).padding(.bottom, Gap.near).transition(.opacity)
            }
            ZStack {
                switch search.tab {
                case .route where reader.guide.available: Itinerary(reader: reader, close: shut)
                case .route, .contents: Printed(reader: reader, side: side) { h in go { await reader.pages.go(h) } }.transition(.opacity)
                case .highlights: Marked(reader: reader, side: side, go: go).transition(.opacity)
                case .find: Places(search: search, side: side) { hit in go { await reader.pages.flash(hit) } }.transition(.opacity)
                }
            }
            .frame(maxHeight: .infinity)
        }
        .onChange(of: reader.guide.available) { if !$1 && search.tab == .route { search.tab = .contents } }
        .animation(Motion.touch, value: search.tab)
        .foregroundStyle(desk.look.ink.color).tint(desk.look.rubric.color)
    }
    private var side: Double { Gap.side }
}

// MARK: The contents page

/// Set as a printer would: the entry, then its page one em after it. Chapters that are only numbers run on as a block.
private struct Printed: View {
    @Environment(Desk.self) private var desk
    let reader: Reader, side: Double, go: (Item.Heading) -> Void
    @State private var rows: [Row]
    private let here: Int                   // where you are
    private let opening: Int?               // where the front matter ends and the book begins

    struct Entry: Identifiable { let id: Int, heading: Item.Heading, number: String?, title: String, depth: Int, page: Int?, after: Int
        var column = 0.0                    // how much room chapter numbers take beside it
        var holds: Bool { after > id + 1 }
    }
    enum Row: Identifiable {
        case entry(Entry), numbers([Entry], width: Double, indent: Double)
        var id: Int { switch self { case .entry(let e): e.id; case .numbers(let e, _, _): e[0].id } }
        func has(_ i: Int) -> Bool { switch self { case .entry(let e): e.id == i; case .numbers(let e, _, _): e[0].id <= i && i <= e[e.count - 1].id } }
    }

    init(reader: Reader, side: Double, go: @escaping (Item.Heading) -> Void) {
        self.reader = reader; self.side = side; self.go = go
        _rows = State(initialValue: Self.set(reader))
        let place = reader.item.place, all = reader.item.contents
        opening = all.firstIndex { $0.title == reader.item.title }.flatMap { $0 > 0 && $0 + 1 < all.count && all[$0 + 1].depth > all[$0].depth ? $0 + 1 : nil }
        // The last heading you've passed; or, at the top of a chapter, the one just below it.
        let passed = all.lastIndex { ($0.section, $0.offset) <= (place.section, place.offset) } ?? -1, next = passed + 1
        here = all.indices.contains(next) && all[next].section == place.section && all[next].offset <= place.offset + 60 && (passed < 0 || all[passed].section < place.section || all[passed].depth < all[next].depth) ? next : passed
    }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { row in
                        if row.id == opening { Color.clear.frame(height: Gap.room) }
                        switch row {
                        case .entry(let e): line(e)
                        case .numbers(let all, let width, let indent):
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: width, maximum: width + 14), spacing: 6, alignment: .leading)], alignment: .leading, spacing: 0) { ForEach(all) { number($0).id("chapter-\($0.id)") } }
                                .padding(.leading, indent).padding(.bottom, Gap.step)
                        }
                    }
                    if rows.isEmpty { Text("This one has no chapters.").font(.text).foregroundStyle(desk.look.faint.color).frame(maxWidth: .infinity) }
                }
                .padding(.horizontal, side).padding(.bottom, Gap.page)
            }
            .contentMargins(.top, Gap.step, for: .scrollContent).soft(top: Gap.step).scrollIndicators(.hidden)
            // A fold changes how many numbers fit on each line. Find the chapter, not the middle of its grid.
            // Only its width: drawn up taller, it stays wherever you've scrolled to.
            .onGeometryChange(for: Double.self) { $0.size.width } action: { _ in
                guard let k = rows.firstIndex(where: { $0.has(here) }) else { return }
                let row = rows[k]
                if k > 6 { scroll.scrollTo(row.id, anchor: .center) }
                Task {
                    await Task.yield()
                    switch row {
                    case .numbers: scroll.scrollTo("chapter-\(here)", anchor: .center)
                    case .entry: if k > 6 { scroll.scrollTo(row.id, anchor: .center) }
                    }
                }
            }
            .onChange(of: reader.numbers?.shape) { rows = Self.set(reader) }
        }
    }

    private func line(_ e: Entry) -> some View {
        let now = e.id == here, read = e.after <= here
        return Button { go(e.heading) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                if let n = e.number { Text(n).font(.text).foregroundStyle(desk.look.faint.color).fixedSize().frame(width: e.column, alignment: .trailing).padding(.trailing, Gap.step) }
                let name = Text(e.title)
                name.font(now ? .ui(17, .semibold) : .text).multilineTextAlignment(.leading)
                Spacer(minLength: Gap.step)
                Text(e.page.map { "\($0)" } ?? "").font(.small).monospacedDigit().foregroundStyle(desk.look.faint.color).contentTransition(.opacity)
            }
            .foregroundStyle(desk.look.ink.color)
            .padding(.leading, Double(e.depth) * Gap.room).padding(.vertical, 11)
            // Where you are.
            .background { if now { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(desk.look.well.color).padding(.horizontal, -12) } }
            .padding(.top, e.holds && e.id > 0 && e.id != opening ? Gap.room : 0)
            .contentShape(.rect)
        }
        .buttonStyle(Press()).accessibilityValue(now ? "You are here" : read ? "Read" : "")
    }

    private func number(_ e: Entry) -> some View {
        let now = e.id == here, read = e.after <= here
        return Button { go(e.heading) } label: {
            Text(e.title).font(now ? .ui(15, .semibold) : .small).monospacedDigit().foregroundStyle(now ? desk.look.sheet.color : desk.look.ink.color).fixedSize()
                .padding(.horizontal, 8).frame(minWidth: 32, minHeight: 32).background(now ? desk.look.ink.color : desk.look.well.color, in: .rect(cornerRadius: 10, style: .continuous))
                .frame(minHeight: 40).contentShape(.rect)
        }
        .buttonStyle(Press()).accessibilityValue(now ? "You are here" : read ? "Read" : "")
    }

    private static let plain = UIFont.systemFont(ofSize: 17)
    private static func width(_ s: String) -> Double { (s as NSString).size(withAttributes: [.font: plain]).width.rounded(.up) }

    /// Turns a flat list of headings into a page.
    static func set(_ reader: Reader) -> [Row] {
        let item = reader.item, all = item.contents
        // Which page each one is on, once they've been counted.
        var pages: [Int?] = Array(repeating: nil, count: all.count)
        if item.kind == .pdf || reader.original { pages = all.map(reader.number(of:)) }
        else if let numbers = reader.numbers {
            var before = [0], seen: [Int: Int] = [:]
            for c in numbers.cols { before.append(before.last! + c) }
            for (i, h) in all.enumerated() {
                let k = seen[h.section, default: 0]
                seen[h.section] = k + 1
                if numbers.places.indices.contains(h.section), numbers.places[h.section].indices.contains(k) { pages[i] = before[h.section] + max(0, numbers.places[h.section][k]) + 1 }
            }
        }
        // An entry is over when the next one at its level, or above, begins.
        var after = Array(repeating: all.count, count: all.count), open: [Int] = []
        for (i, h) in all.enumerated() { while let last = open.last, all[last].depth >= h.depth { after[last] = i; open.removeLast() }; open.append(i) }
        var entries: [Entry] = [], lift = 0, until = 0
        for (i, h) in all.enumerated() {
            if i >= until { lift = 0 }
            // A heading that only repeats the book's name says nothing; what's under it moves up.
            if h.title == item.title, after[i] > i + 1 { lift = 1; until = after[i]; continue }
            let named = h.title.firstMatch(of: /^([IVXLC]+|\d+(?:\.\d+)*)[.:]\s+(\S.*)$/)
            entries.append(.init(id: i, heading: h, number: named.map { String($0.1) }, title: named.map { String($0.2) } ?? h.title, depth: h.depth - lift, page: pages[i], after: after[i]))
        }
        // Chapter numbers hang to the left of their titles, in a column as wide as the widest beside them.
        func column(_ from: Int) -> Double {
            var k = from, widest = 0.0
            while k < entries.count, entries[k].depth >= entries[from].depth { if entries[k].depth == entries[from].depth, let n = entries[k].number { widest = max(widest, width(n)) }; k += 1 }
            return widest
        }
        var rows: [Row] = [], run: [Entry] = [], columns: [Int: Double] = [:]
        func flush() {
            guard !run.isEmpty else { return }
            // A numbered proposition with others under it begins its own block.
            var blocks: [[Entry]] = []
            let top = run.map(\.depth).min()!, nested = run.contains { $0.depth > top }
            for e in run { if blocks.isEmpty || nested && e.depth == top { blocks.append([e]) } else { blocks[blocks.count - 1].append(e) } }
            let cell = (run.map { width($0.title) }.max() ?? 20) + 18
            // They stand under the title above them, not under its number.
            var indent = Double(run[0].depth) * Gap.room
            if case .entry(let e) = rows.last, e.number != nil { indent = Double(e.depth) * Gap.room + e.column + Gap.step }
            rows += blocks.map { .numbers($0, width: max(38, cell), indent: indent) }
            run = []
        }
        for (k, e) in entries.enumerated() {
            if e.heading.isNumeral { run.append(e); continue }
            flush()
            columns = columns.filter { $0.key <= e.depth }
            var e = e
            if e.number != nil { let wide = columns[e.depth] ?? column(k); columns[e.depth] = wide; e.column = wide }
            rows.append(.entry(e))
        }
        flush()
        return rows
    }
}

// MARK: What you've marked

private struct Marked: View {
    @Environment(Desk.self) private var desk
    let reader: Reader, side: Double, go: (@escaping () async -> Void) -> Void
    var body: some View {
        let marks = reader.item.marks.filter { !$0.talk }.sorted { ($0.section, $0.start) < ($1.section, $1.start) }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if marks.isEmpty {
                    Text("Hold a word in the book, then drag to choose a passage. What you highlight is kept here.").font(.text).lineSpacing(4).foregroundStyle(desk.look.faint.color).padding(.top, Gap.room)
                }
                ForEach(marks) { m in
                    Button { go { await reader.pages.flash(m.passage) } } label: { entry(m) }
                        .buttonStyle(Press())
                        .swipeActions { Button("Remove", role: .destructive) { withAnimation(Motion.settle) { reader.unmark(m.id) } } }
                        .contextMenu {
                            Button("Copy") { UIPasteboard.general.string = m.text }
                            Button("Remove", role: .destructive) { withAnimation(Motion.settle) { reader.unmark(m.id) } }
                        }
                }
            }
            .padding(.horizontal, marks.isEmpty ? side : 0).padding(.bottom, Gap.page)
        }
        .swipeActionsContainer().contentMargins(.top, Gap.step, for: .scrollContent).soft(top: Gap.step).scrollIndicators(.hidden)
    }

    private func entry(_ m: Item.Mark) -> some View {
        let asked = m.asked == true ? reader.companion.turns.first { $0.passage?.section == m.section && $0.passage?.start == m.start && $0.text != Companion.explain }?.text : nil
        return VStack(alignment: .leading, spacing: Gap.hair) {
            Whence(reader.item.cited(.init(section: m.section, offset: m.start))).padding(.bottom, Gap.hair)
            Quoted(m.text, hue: m.shade, lines: 14)
            if let words = m.thought.flatMap({ $0.isEmpty ? nil : $0 }) ?? asked { Text(words).font(.text).lineHeight(.exact(points: 24)).multilineTextAlignment(.leading).padding(.top, Gap.hair) }
        }
        .padding(.horizontal, side).padding(.vertical, 14).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
    }
}

// MARK: What you were looking for

private struct Places: View {
    @Environment(Desk.self) private var desk
    let search: Search, side: Double, go: (Passage) -> Void
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(search.found.chapters) { chapter in
                    Whence(chapter.title).padding(.top, Gap.room)
                    ForEach(chapter.hits) { hit in
                        Button { go(hit.passage) } label: {
                            Text("\(Text(hit.before))\(Text(hit.words).font(.book(17, .bold)))\(Text(hit.after))").font(.book(17)).lineHeight(.exact(points: 25)).multilineTextAlignment(.leading)
                                .padding(.vertical, Gap.near).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                        }.buttonStyle(Press())
                    }
                }
                if search.asking, search.answered == search.words {
                    let shown = search.found.chapters.reduce(0) { $0 + $1.hits.count }
                    if shown == 0 { note("Not in this book.") }
                    else if shown < search.found.count { note("And \((search.found.count - shown).formatted()) more. Another word will narrow it down.") }
                }
            }
            .padding(.horizontal, side).padding(.bottom, Gap.page)
        }
        .scrollIndicators(.hidden).scrollDismissesKeyboard(.immediately)
        .id(search.answered.first)
    }
    private func note(_ s: String) -> some View { Text(s).font(.text).foregroundStyle(desk.look.faint.color).padding(.top, Gap.room) }
}
