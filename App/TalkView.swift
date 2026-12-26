import SwiftUI

/// The conversation, set as the facing page of the book: the same face, the same size, the same measure, the same lines.
struct TalkView: View {
    @Environment(Desk.self) private var desk
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.scenePhase) private var phase
    let reader: Reader, closable: Bool
    /// The page of the book opposite, when there is one, so the lines on both run level.
    var sheet: Sheet?
    @State private var settings = false
    @State private var leaving = false              // asked to start over, and not yet sure
    @State private var across = 0.0
    @State private var pulled = 0.0
    @State private var finder: Finder?
    @State private var position = ScrollPosition(idType: String.self)
    @FocusState private var typing: Bool

    private var companion: Companion { reader.companion }
    private var voice: Voice { companion.voice }
    private var line: Double { (desk.look.size * desk.look.lead).rounded() }
    private var facing: Bool { width == .regular && across < 560 }
    /// The same margins as the page of the book: narrow at the fold, wide at the edge.
    private var margins: (Double, Double) {
        let spare = max(0, across - desk.look.size * 34) / 2
        if facing { return (max(29.5 * desk.look.margin, 24, spare), max(50 * desk.look.margin, spare)) }
        let both = max((width == .regular ? 50 : 35.25) * desk.look.margin, spare)
        return (both, both)
    }
    /// Where the first line begins. Beside the book, it's level with the book's own first line, to the point: the page hangs
    /// its letters from the full height of the typeface, SwiftUI from their size.
    private var head: Double {
        guard let sheet else { return 56 }
        let face = desk.look.type(), up = face.ascender.rounded(), down = (-face.descender).rounded()
        return sheet.top + ((sheet.height - (sheet.height / line).rounded(.down) * line) / 2).rounded() + max(0, line - up - down) / 2 + up - face.pointSize + 0.67
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                let alone = Accounts.shared.brain == nil
                // What's been said can always be read again, whoever is connected.
                if alone, !companion.turns.contains(where: { !$0.you }) { invitation } else {
                    // What you might ask is gone before what you did ask arrives.
                    if companion.turns.isEmpty { openings.transition(.opacity.animation(.linear(duration: 0.08))) } else { conversation.transition(.opacity.animation(.easeOut(duration: 0.25).delay(0.1))) }
                    if alone { reconnect } else { composer }
                }
            }
            .overlay(alignment: .top) { top }.offset(x: settings ? 0 : pulled).opacity(settings ? 1 : 1 - min(0.8, pulled / 260)).accessibilityElement(children: .contain).accessibilityHidden(settings)
            if settings {
                SettingsView { withAnimation(Motion.settle) { settings = false } }.background { if facing { LeafOnPage() } else { Leaf() } }
                    .offset(x: pulled)
                    .transition(facing ? .move(edge: .trailing) : .move(edge: .bottom))
            }
        }
        .clipped()
        .contentShape(.rect)
        // Swipe it off to the side, as you would the sheet on the closed phone.
        .gesture(Pull(on: width == .regular, moved: { if settings || closable { pulled = max(0, $0.width) } }) { end in
            if end.width > across / 3 { withAnimation(Motion.settle) { if settings { settings = false } else if closable { voice.stop(); reader.talking = false } } }
            withAnimation(Motion.settle) { pulled = 0 }
        })
        .foregroundStyle(desk.look.ink.color).tint(desk.look.rubric.color)
        .onGeometryChange(for: Double.self) { $0.size.width } action: { across = $0 }
        .onChange(of: settings) { if !settings { Reader.lowerKeyboard() } }
        .onAppear { voice.said = { [weak companion] in companion?.ask($0, aloud: true) } }
        .task(id: reader.text.isEmpty) { finder = await companion.finder() }
        .onChange(of: Accounts.shared.brain == nil) { _, alone in
            // Whatever you asked before there was anyone to ask is answered now.
            if !alone { withAnimation(Motion.settle) { settings = false }; if companion.turns.last?.you == true { companion.retry() } }
        }
    }

    private func jump(_ passage: Passage) {
        if width != .regular { withAnimation(Motion.settle) { reader.talking = false } }
        reader.leap { await reader.pages.flash(passage) }
    }

    /// The top margin, where the running head would be.
    private var top: some View {
        HStack(spacing: Gap.room) {
            if leaving {
                Text("Clear all of this?").font(.small).foregroundStyle(desk.look.faint.color)
                Act("Clear") { withAnimation(Motion.settle) { leaving = false; companion.forget() } }
                Act("Keep") { withAnimation(Motion.settle) { leaving = false } }
                Spacer()
            } else {
                if !companion.turns.isEmpty { Act("Start over", quiet: true) { withAnimation(Motion.settle) { leaving = true } } }
                Spacer()
                if closable { Act("Close", quiet: true) { withAnimation(Motion.settle) { voice.stop(); reader.talking = false } } }
            }
        }
        .clearOfCamera().padding(.leading, margins.0).padding(.trailing, margins.1).frame(height: 44).padding(.top, sheet == nil ? 10 : 2)
    }

    // MARK: Before anything is said

    private var invitation: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: head)
            Text("Someone to read with").font(.title).padding(.bottom, Gap.step)
            Text(companion.turns.isEmpty ? "Choose a passage and ask what it means, what it answers, or whether it’s true." : "Your question is waiting. Connect, and it’s answered.").font(.text).lineHeight(.exact(points: 25)).padding(.bottom, Gap.wide)
            Connect(quick: true) { withAnimation(Motion.settle) { settings = true } }
            Spacer(minLength: Gap.room)
            Spacer(minLength: 0)
        }
        .padding(.leading, margins.0).padding(.trailing, margins.1).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var reconnect: some View {
        VStack(spacing: 0) {
            Rule()
            HStack { Text("Nobody is connected.").font(.book(18, italic: true)).foregroundStyle(desk.look.faint.color); Spacer(); Act("Connect", font: .text) { withAnimation(Motion.settle) { settings = true } } }
        }
        .padding(.leading, margins.0).padding(.trailing, margins.1).padding(.bottom, foot)
    }

    private var openings: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let p = companion.attached { Quoted(p.text, lines: 9).padding(.bottom, line) }
                ForEach(ideas, id: \.self) { idea in
                    Button { ask(idea) } label: {
                        Text(idea).font(Font(desk.look.type(italic: true))).lineHeight(.exact(points: line)).multilineTextAlignment(.leading).padding(.bottom, max(line / 2, 44 - line)).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                    }.buttonStyle(Press())
                }
            }
            .padding(.leading, margins.0).padding(.trailing, margins.1)
        }
        .contentMargins(.top, head, for: .scrollContent).scrollBounceBehavior(.basedOnSize).scrollIndicators(.hidden).scrollDismissesKeyboard(.interactively)
    }

    /// Ways in, worth asking of what's open.
    private var ideas: [String] {
        if companion.attached != nil { return ["Say it simply", "Why does this matter?", "Give an example", "Argue against it"] }
        let kept = reader.item.marks.count { !$0.talk } > 2 ? ["What do my highlights have in common?"] : []
        return switch reader.item.kind {
        case .book: ["What is this page really saying?"] + (reader.item.progress > 0.03 ? ["Remind me how we got here."] : ["What should I know before I start?"]) + ["Who is the author answering?"] + (kept.isEmpty ? ["What should I be watching for?"] : kept)
        case .article: ["What is the claim, in a sentence?", "What would someone say against it?", "What does the writer take for granted?"] + kept
        case .paper, .pdf: ["What did they find, in plain words?", "How would I know if it’s true?", "Where is it weakest?"] + kept
        }
    }

    // MARK: The conversation

    private var conversation: some View {
        let all = companion.exchanges
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(all) { e in
                    let last = e.id == all.last?.id
                    ZStack(alignment: .top) {
                        // Room under the newest question, so it can sit at the top while its answer is written below it.
                        if last { Color.clear.containerRelativeFrame(.vertical) }
                        ExchangeView(exchange: e, last: last, reader: reader, finder: finder, line: line, settings: { withAnimation(Motion.settle) { settings = true } }, jump: jump, ask: ask)
                            .padding(.bottom, last ? line : line * 2)
                    }
                }
            }
            .scrollTargetLayout()
            .padding(.leading, margins.0).padding(.trailing, margins.1)
        }
        .scrollPosition($position, anchor: .top)
        .contentMargins(.vertical, Self.fade, for: .scrollContent)
        .scrollIndicators(.hidden).scrollDismissesKeyboard(.interactively)
        .soft(top: Self.fade, bottom: Self.fade)
        .padding(.top, head - Self.fade)
        .task { if companion.showing == nil, let id = all.last?.id { await go(to: id) } }
        // While you're away the system photographs the app at other sizes, which loses the place.
        .onChange(of: phase) { if phase == .active, let id = all.last?.id { Task { await go(to: id) } } }
        // The page moves when you ask something, and never otherwise. The newest question has a whole page to itself, so its
        // top is where the conversation ends.
        .onChange(of: companion.asked) {
            Task {
                // Aim, and aim again once everything has been measured. It's one movement: a spring only bends towards a new end.
                for wait in [20, 100, 200] { try? await Task.sleep(for: .milliseconds(wait)); withAnimation(Motion.carry) { position.scrollTo(edge: .bottom) } }
                // Then hold on to the question, not to the end, or the page would run after the answer as it grows.
                try? await Task.sleep(for: .milliseconds(400))
                if !position.isPositionedByUser, let id = companion.exchanges.last?.id { position.scrollTo(id: id, anchor: .top) }
            }
        }
        .onChange(of: companion.showing, initial: true) {
            guard let turn = companion.showing, let id = companion.exchanges.first(where: { $0.id == turn || $0.answer?.id == turn })?.id else { return }
            companion.showing = nil
            Task { await go(to: id) }
        }
    }
    /// Places far away are only guessed at until they're drawn, and a sheet is still rising, so look again until it's still.
    private func go(to id: String) async {
        for wait in [0, 30, 100, 300] {
            try? await Task.sleep(for: .milliseconds(wait))
            if Task.isCancelled || position.isPositionedByUser { return }
            position.scrollTo(id: id, anchor: .top)
        }
    }
    private static let fade = 14.0

    private func ask(_ words: String) { typing = false; companion.asking = ""; withAnimation(Motion.settle) { leaving = false; companion.ask(words) } }

    // MARK: Asking

    private var composer: some View {
        @Bindable var companion = companion
        return VStack(alignment: .leading, spacing: 0) {
            if voice.mode != .off { VoiceStrip(voice: voice).transition(.opacity) } else {
                Rule()
                VStack(alignment: .leading, spacing: 0) {
                    if let p = companion.attached, !companion.turns.isEmpty {
                        HStack(alignment: .firstTextBaseline, spacing: Gap.room) {
                            Quoted(p.text, lines: 2).padding(.top, Gap.step).frame(maxWidth: .infinity, alignment: .leading)
                            Act("Remove", quiet: true) { withAnimation(Motion.settle) { companion.attached = nil } }
                        }
                        if companion.asking.isEmpty { Wrapped(spacing: Gap.room) { ForEach(["Say it simply", "Give an example", "Argue against it"], id: \.self) { idea in Aside(words: idea) { ask(idea) } } } }
                    }
                    if let problem = voice.problem {
                        HStack(spacing: Gap.room) {
                            Text(problem).font(.small).foregroundStyle(desk.look.faint.color).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, Gap.step)
                            Act("Dismiss", quiet: true) { voice.problem = nil }
                        }
                    }
                    HStack(alignment: .bottom, spacing: Gap.room) {
                        TextField("", text: $companion.asking, prompt: Text(companion.attached == nil ? "Ask anything" : "Ask about this passage").font(.book(18, italic: true)).foregroundStyle(desk.look.faint.color), axis: .vertical)
                            .font(.book(18, italic: true)).lineLimit(1...6).focused($typing).submitLabel(.return).padding(.vertical, 9)
                            .onSubmit(send)
                            // Return sends. A box that grows would rather start a new line.
                            .onChange(of: companion.asking) { old, new in if new == old + "\n" { companion.asking = old; send() } }
                        Group {
                            if companion.busy { Act("Stop", font: .text) { companion.stop() } }
                            else if blank { Act("Speak", quiet: true, font: .text) { typing = false; voice.start() } }
                            else { Act("Ask", font: .text, action: send) }
                        }.transition(.opacity)
                    }
                    .animation(Motion.touch, value: blank).animation(Motion.touch, value: companion.busy)
                }
                .transition(.opacity)
            }
        }
        .padding(.leading, margins.0).padding(.trailing, margins.1)
        .padding(.bottom, foot)
        .animation(Motion.settle, value: voice.mode == .off).animation(Motion.settle, value: companion.attached).animation(Motion.settle, value: voice.problem)
    }
    /// Puts the last line level with the page number opposite.
    private var foot: Double { sheet.map { max(Gap.near, $0.bottom / 2 - 22) } ?? (width == .regular ? Gap.near : 0) }
    private var blank: Bool { companion.asking.allSatisfy(\.isWhitespace) }
    private func send() {
        let s = companion.asking.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.isEmpty, !companion.busy { ask(s) }
    }
}

/// A quiet thing you could say next. What you say is always in italic.
private struct Aside: View {
    let words: String, action: () -> Void
    var body: some View { Act(words, quiet: true, font: .book(16, italic: true), action: action) }
}

/// Things set one after another, running on to the next line when they need to.
struct Wrapped: Layout {
    var spacing = Gap.room
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ends = place(proposal.width ?? .infinity, subviews) { _, _, _ in }
        return CGSize(width: proposal.width ?? ends.width, height: ends.height)
    }
    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        _ = place(bounds.width, subviews) { v, x, y in v.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), proposal: .unspecified) }
    }
    private func place(_ width: Double, _ all: Subviews, _ put: (LayoutSubview, Double, Double) -> Void) -> CGSize {
        var x = 0.0, y = 0.0, tall = 0.0, wide = 0.0
        for v in all {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width { x = 0; y += tall; tall = 0 }
            put(v, x, y)
            x += s.width + spacing; tall = max(tall, s.height); wide = max(wide, x - spacing)
        }
        return CGSize(width: wide, height: y + tall)
    }
}

/// A question, the passage it's about, and the answer. You speak in italic; the book speaks in red.
private struct ExchangeView: View {
    @Environment(Desk.self) private var desk
    let exchange: Companion.Exchange, last: Bool, reader: Reader, finder: Finder?, line: Double
    let settings: () -> Void, jump: (Passage) -> Void, ask: (String) -> Void

    private var companion: Companion { reader.companion }

    var body: some View {
        let q = exchange.question, a = exchange.answer, live = last && companion.busy
        VStack(alignment: .leading, spacing: 0) {
            if let p = q.passage {
                Button { jump(p) } label: { Quoted(p.text, lines: 6).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect) }
                    .buttonStyle(Press()).accessibilityHint("Goes to this place in the book").padding(.bottom, line)
            }
            Text(q.text).font(Font(desk.look.type(italic: true))).lineHeight(.exact(points: line)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, line)
            if live || a?.text.isEmpty == false { Answer(text: a?.text ?? "", live: live, companion: companion, finder: finder, line: line, jump: jump) }
            if !live {
                if a == nil, Accounts.shared.brain == nil {
                    Text("This is answered as soon as you connect.").font(.text).foregroundStyle(desk.look.faint.color).lineHeight(.exact(points: line))
                } else if a == nil || a?.failed == true {
                    // Older answers that failed kept the reason where the words should be.
                    let why = a?.problem ?? (a == nil ? "No answer yet." : "")
                    Wrapped(spacing: Gap.room) {
                        if !why.isEmpty { Text(why).font(.text).foregroundStyle(desk.look.faint.color).frame(minHeight: 44) }
                        if last { Act("Try again", font: .text) { companion.retry() } }
                        if why.contains("Settings") { Act("Settings", font: .text, action: settings) }
                    }.padding(.top, a?.text.isEmpty == false ? line / 2 : -10)
                } else if last, Accounts.shared.brain != nil {
                    Wrapped(spacing: Gap.room) { ForEach(["Say it simply", "Give an example", "Argue against it", "Go deeper"].filter { $0 != q.text }.prefix(3), id: \.self) { idea in Aside(words: idea) { ask(idea) } } }
                        .padding(.top, line / 2).transition(.opacity.animation(Motion.settle.delay(0.6)))
                }
            }
        }
    }
}

/// An answer. While it's being written it alone watches the pen; once it's finished it's never read again.
private struct Answer: View {
    @Environment(Desk.self) private var desk
    let text: String, live: Bool, companion: Companion, finder: Finder?, line: Double, jump: (Passage) -> Void
    private final class Copy { var prose = Prose(), text = "", live = false
        func read(_ new: String, _ more: Bool) -> [Prose.Piece] { if new != text || more != live { prose.take(new, more: more); text = new; live = more }; return prose.pieces }
    }
    @State private var copy = Copy()
    var body: some View {
        let pieces = copy.read(live ? companion.writing : text, live), doing = live ? companion.doing : nil, aloud = companion.voice.mode != .off
        VStack(alignment: .leading, spacing: 0) {
            ForEach(pieces) { p in
                PieceView(piece: p, before: p.id > 0 ? pieces[p.id - 1].kind : nil, wet: live && p.id == pieces.count - 1, live: live, finder: finder, jump: jump)
            }
            // While you're talking out loud, the line you're talking to does the thinking.
            if live, doing != nil || pieces.isEmpty && !aloud {
                HStack(spacing: Gap.step) {
                    if !aloud { InkLine(mood: .thinking).frame(width: 64, height: line) }
                    if let doing { Text(doing).font(.small).foregroundStyle(desk.look.faint.color).lineLimit(1).id(doing).transition(.opacity) }
                }
                .frame(height: line).geometryGroup().padding(.top, pieces.isEmpty ? 0 : line)
                // Gone before the first words are dry.
                .transition(.asymmetric(insertion: .opacity, removal: .opacity.animation(.easeOut(duration: 0.08))))
                .accessibilityElement().accessibilityLabel(doing ?? "Thinking")
            }
        }
        .animation(Motion.settle, value: doing).animation(Motion.settle, value: pieces.isEmpty)
    }
}

/// Talking out loud. The rule at the head of the composer wakes up and moves with whoever is speaking.
private struct VoiceStrip: View {
    @Environment(Desk.self) private var desk
    let voice: Voice
    private var hint: String {
        switch voice.mode {
        case .off, .thinking: ""
        case .listening: voice.live ? (voice.heard.isEmpty ? "Listening" : "") : "One moment"
        case .speaking: "Touch to interrupt"
        }
    }
    var body: some View {
        Button { voice.interrupt() } label: {
            VStack(alignment: .leading, spacing: 0) {
                InkLine(mood: voice.mode == .speaking ? .speaking : voice.mode == .thinking ? .thinking : voice.live ? .listening : .still, level: { voice.level }).frame(height: 60)
                ZStack(alignment: .topLeading) {
                    // Your words, until they're the question on the page.
                    if voice.mode == .listening { Text(voice.heard).font(.book(18, italic: true)).lineHeight(.exact(points: 25)).lineLimit(4).truncationMode(.head).frame(maxWidth: .infinity, alignment: .leading).transition(.opacity) }
                    Text(hint).font(.text).lineHeight(.exact(points: 25)).foregroundStyle(desk.look.faint.color).id(hint).transition(.opacity)
                }
                .padding(.trailing, 56).padding(.bottom, Gap.near).frame(maxWidth: .infinity, minHeight: 48, alignment: .topLeading)
            }.contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityLabel(voice.mode == .speaking ? "Interrupt" : voice.mode == .thinking ? "Thinking" : "Listening")
        .overlay(alignment: .bottomTrailing) { Act("Done", font: .text) { voice.stop() }.padding(.bottom, 13) }
        .animation(Motion.settle, value: hint).animation(Motion.settle, value: voice.mode)
    }
}
