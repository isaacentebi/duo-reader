import SwiftUI

/// Talking about the book. It lies over the page on its own card and in its own type: what you ask stands on the right, the
/// answer is written on the left, and the book's own words are the only ones in the book's own letters.
struct TalkView: View {
    @Environment(Desk.self) private var desk
    let reader: Reader
    /// The page can be seen beside it.
    let beside: Bool
    /// Puts it away. Nothing, when it lies below the fold with the page standing above it.
    let close: (() -> Void)?
    @State private var settings = false
    @State private var finder: Finder?
    @State private var position: ScrollPosition
    @FocusState private var typing: Bool

    init(reader: Reader, beside: Bool, close: (() -> Void)? = nil) {
        self.reader = reader
        self.beside = beside
        self.close = close
        let id = reader.companion.turns.last(where: \.you)?.id
        _position = State(initialValue: id.map { ScrollPosition(id: $0, anchor: .top) } ?? ScrollPosition(idType: String.self))
    }

    private var companion: Companion { reader.companion }
    private var voice: Voice { companion.voice }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                Head("Chat", close: close) {
                    if !companion.turns.isEmpty {
                        Menu { Button("Start over", systemImage: "arrow.counterclockwise", role: .destructive) { withAnimation(Motion.settle) { companion.forget() } } } label: { RoundFace(symbol: "ellipsis") }.accessibilityLabel("More")
                    }
                }
                let alone = Accounts.shared.brain == nil
                // What's been said can always be read again, whoever is connected.
                if alone, !companion.turns.contains(where: { !$0.you }) { invitation } else {
                    if companion.turns.isEmpty { openings.transition(.opacity) } else { conversation.transition(.opacity) }
                    if alone { reconnect } else { composer }
                }
            }
            .accessibilityElement(children: .contain).accessibilityHidden(settings)
            if settings { SettingsView { withAnimation(Motion.settle) { settings = false } }.background(desk.look.sheet.color).transition(.opacity) }
        }
        .foregroundStyle(desk.look.ink.color).tint(desk.look.rubric.color)
        .onChange(of: settings) { if !settings { Reader.lowerKeyboard() } }
        .onAppear { voice.said = { [weak reader] in reader?.companion.ask($0, aloud: true) } }
        .task(id: reader.text.isEmpty) { finder = await companion.finder() }
        .onChange(of: Accounts.shared.brain == nil) { _, alone in
            // Whatever you asked before there was anyone to ask is answered now.
            if !alone { withAnimation(Motion.settle) { settings = false }; if companion.turns.last?.you == true { companion.retry() } }
        }
    }

    private func jump(_ passage: Passage) { reader.leap { await reader.pages.flash(passage) } }

    // MARK: Before anything is said

    private var invitation: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 0)
            Text("Someone to read with").font(.title).padding(.bottom, Gap.near)
            Text(companion.turns.isEmpty ? "Choose a passage and ask what it means, what it answers, or whether it’s true." : "Your question is waiting. Connect, and it’s answered.").font(.text).lineSpacing(4).foregroundStyle(desk.look.faint.color).padding(.bottom, Gap.room)
            Connect(quick: true) { withAnimation(Motion.settle) { settings = true } }
            Spacer(minLength: 0)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Gap.side).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var reconnect: some View {
        HStack { Text("Nobody is connected.").font(.small).foregroundStyle(desk.look.faint.color); Spacer(); Act("Connect") { withAnimation(Motion.settle) { settings = true } } }
            .padding(.horizontal, Gap.side).padding(.bottom, Gap.near)
    }

    private var openings: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Gap.near) {
                if companion.attached == nil { Text("Ask about this book, or start here.").font(.small).foregroundStyle(desk.look.faint.color).padding(.bottom, Gap.hair) }
                ForEach(ideas, id: \.self) { idea in
                    Button { ask(idea) } label: {
                        Text(idea).font(.text).multilineTextAlignment(.leading).padding(.horizontal, 16).padding(.vertical, 13).frame(maxWidth: .infinity, alignment: .leading).background(desk.look.well.color, in: .rect(cornerRadius: 16, style: .continuous))
                    }.buttonStyle(Press())
                }
            }
            .padding(.horizontal, Gap.side).padding(.vertical, Gap.near)
        }
        .scrollBounceBehavior(.basedOnSize).scrollIndicators(.hidden).scrollDismissesKeyboard(.immediately)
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
                        ExchangeView(exchange: e, last: last, reader: reader, finder: finder, settings: { withAnimation(Motion.settle) { settings = true } }, jump: jump, ask: ask)
                            .padding(.bottom, last ? Gap.near : Gap.wide)
                    }
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, Gap.side)
        }
        .scrollPosition($position, anchor: .top)
        .contentMargins(.vertical, Self.fade, for: .scrollContent)
        .scrollIndicators(.hidden).scrollDismissesKeyboard(.immediately)
        .soft(top: Self.fade, bottom: Self.fade)
        // It opens, or makes room for the keyboard, with your last question at the top.
        .onGeometryChange(for: Double.self) { $0.size.height } action: { _ in if let id = all.last?.id { position.scrollTo(id: id, anchor: .top) } }
        // The question stays put while its answer grows. Never aim at the moving bottom of the answer.
        .onChange(of: companion.asked) {
            if let id = all.last?.id { withAnimation(Motion.carry) { position.scrollTo(id: id, anchor: .top) } }
        }
        .onChange(of: companion.showing, initial: true) {
            guard let turn = companion.showing, let id = all.first(where: { $0.id == turn || $0.answer?.id == turn })?.id else { return }
            companion.showing = nil
            position.scrollTo(id: id, anchor: .top)
        }
    }
    private static let fade = 10.0

    private func ask(_ words: String) { typing = false; companion.asking = ""; withAnimation(Motion.settle) { companion.ask(words) } }

    // MARK: Asking

    private var composer: some View {
        @Bindable var companion = companion
        return VStack(alignment: .leading, spacing: Gap.near) {
            if let problem = voice.problem {
                HStack(spacing: Gap.room) {
                    Text(problem).font(.small).foregroundStyle(desk.look.faint.color).frame(maxWidth: .infinity, alignment: .leading)
                    Act("Dismiss", quiet: true) { voice.problem = nil }
                }
            }
            if voice.mode != .off { VoiceStrip(voice: voice).transition(.opacity) } else {
                VStack(alignment: .leading, spacing: 0) {
                    if let p = companion.attached {
                        HStack(alignment: .top, spacing: 0) {
                            Quoted(p.text, lines: 3).padding(.vertical, 14).frame(maxWidth: .infinity, alignment: .leading)
                            RoundButton("Remove the passage", "xmark") { withAnimation(Motion.settle) { companion.attached = nil } }
                        }
                        .padding(.leading, 16)
                    }
                    HStack(alignment: .bottom, spacing: 0) {
                        TextField("", text: $companion.asking, prompt: Text(companion.attached == nil ? "Ask anything" : "Ask about this passage").foregroundStyle(desk.look.faint.color), axis: .vertical)
                            .font(.text).lineLimit(1...6).focused($typing).submitLabel(.send).padding(.vertical, 13).padding(.leading, 18)
                            .onSubmit(send)
                            // Return sends. A box that grows would rather start a new line.
                            .onChange(of: companion.asking) { old, new in if new == old + "\n" { companion.asking = old; send() } }
                        Group {
                            if companion.busy { round("Stop", "stop.fill", desk.look.ink, desk.look.sheet) { companion.stop() } }
                            else if blank { round("Speak", "mic", nil, desk.look.faint) { typing = false; voice.start() } }
                            else { round("Ask", "arrow.up", desk.look.rubric, desk.look.sheet, action: send) }
                        }
                        .transition(.opacity)
                    }
                    .animation(Motion.touch, value: blank).animation(Motion.touch, value: companion.busy)
                }
                .background(desk.look.well.color, in: .rect(cornerRadius: 24, style: .continuous)).writes($typing)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, beside || close == nil ? 14 : 0)
        .animation(Motion.settle, value: voice.mode == .off).animation(Motion.settle, value: companion.attached).animation(Motion.settle, value: voice.problem)
        // You chose the words to ask about them, so the pen is already in your hand.
        .onChange(of: companion.attached, initial: true) { if companion.attached != nil { typing = true } }
    }
    private func round(_ name: String, _ symbol: String, _ ground: Look.RGB?, _ ink: Look.RGB, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: ground == nil ? 18 : 15, weight: ground == nil ? .regular : .bold)).foregroundStyle(ink.color).frame(width: 34, height: 34).background(ground?.color ?? .clear, in: .circle).frame(width: 48, height: 48).contentShape(.rect)
        }.buttonStyle(Press()).accessibilityLabel(name)
    }
    private var blank: Bool { companion.asking.allSatisfy(\.isWhitespace) }
    private func send() {
        let s = companion.asking.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.isEmpty, !companion.busy { ask(s) }
    }
}

/// Something you could say next, ready to be said.
private struct Aside: View {
    @Environment(Desk.self) private var desk
    let words: String, action: () -> Void
    var body: some View {
        Button(action: action) { Text(words).font(.ui(15, .medium)).foregroundStyle(desk.look.ink.color).padding(.horizontal, 14).frame(height: 34).background(desk.look.well.color, in: .capsule).frame(minHeight: 44).contentShape(.rect) }.buttonStyle(Press())
    }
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

/// A question and its answer.
private struct ExchangeView: View {
    @Environment(Desk.self) private var desk
    let exchange: Companion.Exchange, last: Bool, reader: Reader, finder: Finder?
    let settings: () -> Void, jump: (Passage) -> Void, ask: (String) -> Void

    private var companion: Companion { reader.companion }

    var body: some View {
        let q = exchange.question, a = exchange.answer, live = last && companion.busy
        VStack(alignment: .leading, spacing: 0) {
            // What you said, in one shape: the words you chose, and what you asked of them.
            VStack(alignment: .leading, spacing: Gap.near) {
                if let p = q.passage { Button { jump(p) } label: { Quoted(p.text, lines: 4).contentShape(.rect) }.buttonStyle(Press()).accessibilityHint("Goes to this place in the book") }
                if q.text != Companion.explain || q.passage == nil { Text(q.text).font(.text).textSelection(.enabled) }
            }
            .padding(.horizontal, 16).padding(.vertical, 12).background(desk.look.well.color, in: .rect(cornerRadius: 20, style: .continuous))
            .padding(.leading, 44).frame(maxWidth: .infinity, alignment: .trailing).padding(.bottom, 18)
            if live || a?.text.isEmpty == false { Answer(text: a?.text ?? "", live: live, companion: companion, finder: finder, jump: jump) }
            if !live {
                if a == nil, Accounts.shared.brain == nil {
                    Text("This is answered as soon as you connect.").font(.text).foregroundStyle(desk.look.faint.color)
                } else if a == nil || a?.failed == true {
                    // Older answers that failed kept the reason where the words should be.
                    let why = a?.problem ?? (a == nil ? "No answer yet." : "")
                    VStack(alignment: .leading, spacing: Gap.hair) {
                        if !why.isEmpty { Text(why).font(.text).foregroundStyle(desk.look.faint.color) }
                        HStack(spacing: Gap.near) {
                            if last { Aside(words: "Try again") { companion.retry() } }
                            if why.contains("Settings") { Aside(words: "Settings", action: settings) }
                        }
                    }.padding(.top, a?.text.isEmpty == false ? Gap.step : 0)
                } else if last, Accounts.shared.brain != nil {
                    Wrapped(spacing: Gap.near) { ForEach(["Simpler", "An example", "Go deeper"].filter { $0 != q.text }, id: \.self) { idea in Aside(words: idea) { ask(idea) } } }
                        .padding(.top, Gap.step).transition(.opacity.animation(Motion.settle.delay(0.4)))
                }
            }
        }
    }
}

/// An answer. While it's being written it alone watches the pen; once it's finished it's never read again.
private struct Answer: View {
    @Environment(Desk.self) private var desk
    let text: String, live: Bool, companion: Companion, finder: Finder?, jump: (Passage) -> Void
    private final class Copy { var prose = Prose(), text = "", live = false
        /// Answers that are finished, as they were read the first time.
        private static var done: [String: [Prose.Piece]] = [:]
        func read(_ new: String, _ more: Bool) -> [Prose.Piece] {
            if !more, let known = Self.done[new] { return known }
            if new != text || more != live { prose.take(new, more: more); text = new; live = more }
            if !more { Self.done[new] = prose.pieces }
            return prose.pieces
        }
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
                    if !aloud { Dots() }
                    if let doing { Text(doing).font(.small).foregroundStyle(desk.look.faint.color).lineLimit(1).id(doing).transition(.opacity) }
                }
                .frame(height: 25).geometryGroup().padding(.top, pieces.isEmpty ? 0 : Gap.step)
                // Gone before the first words are dry.
                .transition(.asymmetric(insertion: .opacity, removal: .opacity.animation(.easeOut(duration: 0.08))))
                .accessibilityElement().accessibilityLabel(doing ?? "Thinking")
            }
        }
        .animation(Motion.settle, value: doing).animation(Motion.settle, value: pieces.isEmpty)
    }
}

/// Three dots, taking turns.
private struct Dots: View {
    @Environment(Desk.self) private var desk
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { time in
            let t = time.date.timeIntervalSinceReferenceDate
            HStack(spacing: 5) { ForEach(0..<3, id: \.self) { i in Circle().fill(desk.look.faint.color).frame(width: 7, height: 7).opacity(0.3 + 0.7 * pow(max(0, sin(t * 4.2 - Double(i) * 0.75)), 2)) } }
        }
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
                    if voice.mode == .listening { Text(voice.heard).font(.text).lineHeight(.exact(points: 25)).lineLimit(4).truncationMode(.head).frame(maxWidth: .infinity, alignment: .leading).transition(.opacity) }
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
