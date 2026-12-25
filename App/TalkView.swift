import SwiftUI

/// The conversation, set like the facing page of the book rather than a chat app.
struct TalkView: View {
    @Environment(Desk.self) private var desk
    let reader: Reader, closable: Bool
    @State private var words = ""
    @State private var settings = false
    @State private var room = 0.0             // height of the conversation on screen
    @FocusState private var typing: Bool

    private var companion: Companion { reader.companion }
    private var voice: Voice { companion.voice }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Spacer()
                if !companion.turns.isEmpty {
                    Menu { Button("Start over", systemImage: "arrow.counterclockwise", role: .destructive) { companion.forget() } } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(.rect) }.accessibilityLabel("More")
                }
                if closable { Button { withAnimation(.smooth(duration: 0.25)) { voice.stop(); reader.talking = false } } label: { Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(.rect) }.accessibilityLabel("Close") }
            }
            .font(.system(size: 15, weight: .medium)).foregroundStyle(desk.look.faint.color).buttonStyle(.plain).padding(.horizontal, 14).padding(.top, 8)

            if Accounts.shared.brain == nil { connect } else { conversation; composer }
        }
        .foregroundStyle(desk.look.ink.color)
        .sheet(isPresented: $settings) { SettingsView() }
        .alert(voice.problem ?? "", isPresented: Binding { voice.problem != nil } set: { if !$0 { voice.problem = nil } }) {}
        .onAppear { voice.said = { companion.ask($0, aloud: true) } }
    }

    private var connect: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Someone to read with").font(.book(26, .medium))
            Text("Choose a passage and ask what it means, or argue with it. Connect ChatGPT or Claude to begin.").font(.book(17)).lineSpacing(4).foregroundStyle(desk.look.faint.color)
            Button { settings = true } label: { Text("Connect").font(.book(17, .medium)).foregroundStyle(desk.look.paper.color).padding(.horizontal, 26).frame(minHeight: 48).background(desk.look.ink.color, in: .capsule) }.buttonStyle(.plain).padding(.top, 8)
        }
        .padding(.horizontal, 34).frame(maxWidth: 460, maxHeight: .infinity, alignment: .leading)
    }

    private var conversation: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    ForEach(companion.turns) { turn in
                        TurnView(turn: turn, reader: reader, waiting: companion.busy && turn.id == companion.turns.last?.id)
                            // Room under the newest question, so it can sit at the top while its answer is written below it.
                            .frame(minHeight: !turn.you && turn.id == companion.turns.last?.id ? max(0, room - 110) : 0, alignment: .top).id(turn.id)
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.horizontal, 30).padding(.top, 4).padding(.bottom, 20).frame(maxWidth: 620).frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden).scrollDismissesKeyboard(.interactively)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { room = $0; if companion.showing == nil { toQuestion(scroll) } }
            .onChange(of: companion.turns.count) { toQuestion(scroll) }
            .onChange(of: companion.showing, initial: true) { if let id = companion.showing { withAnimation(.smooth) { scroll.scrollTo(id, anchor: .top) }; companion.showing = nil } }
        }
    }

    private func toQuestion(_ scroll: ScrollViewProxy) {
        guard let q = companion.turns.last(where: \.you) else { return }
        Task { withAnimation(.smooth) { scroll.scrollTo(q.id, anchor: .top) } }
    }

    @ViewBuilder private var composer: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let p = companion.attached {
                HStack(alignment: .top) {
                    Text(p.text).font(.book(14)).italic().lineLimit(3)
                    Spacer()
                    Button { withAnimation { companion.attached = nil } } label: { Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).frame(width: 32, height: 32) }.buttonStyle(.plain).accessibilityLabel("Remove passage")
                }.foregroundStyle(desk.look.faint.color)
            }
            if companion.attached != nil || companion.turns.isEmpty, !companion.busy, voice.mode == .off {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(companion.attached == nil ? ["What is this page saying?", "What came before?"] : ["Say it more simply", "Why does this matter?", "Give me an example", "Argue against it"], id: \.self) { idea in
                            Button { companion.ask(idea) } label: { Text(idea).font(.book(15)).padding(.horizontal, 14).frame(minHeight: 38).overlay { Capsule().strokeBorder(desk.look.hair.color, lineWidth: 1) } }.buttonStyle(.plain)
                        }
                    }.padding(.horizontal, 24)
                }.scrollIndicators(.hidden).padding(.horizontal, -24)
            }
            if voice.mode != .off { VoiceBar(voice: voice) } else {
                HStack(alignment: .bottom, spacing: 6) {
                    TextField("Ask anything", text: $words, axis: .vertical).font(.book(17)).lineLimit(1...6).focused($typing).padding(.leading, 18).padding(.vertical, 12)
                        .onSubmit(send)
                    if companion.busy { round("Stop", "stop.fill", filled: true) { companion.stop() } }
                    else if words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { round("Talk", "waveform", filled: false) { typing = false; voice.start() } }
                    else { round("Send", "arrow.up", filled: true, send) }
                }
                .padding(4).background { RoundedRectangle(cornerRadius: 26).fill(desk.look.ink.color.opacity(0.05)).strokeBorder(desk.look.hair.color, lineWidth: 1) }
            }
        }
        .padding(.horizontal, 24).padding(.top, 10).padding(.bottom, 14).frame(maxWidth: 620)
    }

    private func send() {
        let s = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return }
        words = ""; typing = false
        companion.ask(s)
    }
    private func round(_ name: String, _ symbol: String, filled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(filled ? desk.look.paper.color : desk.look.ink.color).frame(width: 40, height: 40)
                .background(filled ? desk.look.ink.color : .clear, in: .circle).padding(2)
        }.buttonStyle(.plain).accessibilityLabel(name)
    }
}

private struct VoiceBar: View {
    @Environment(Desk.self) private var desk
    let voice: Voice
    var body: some View {
        HStack(spacing: 16) {
            Button { voice.interrupt() } label: {
                ZStack {
                    Circle().fill(desk.look.ink.color.opacity(0.1)).scaleEffect(1 + CGFloat(voice.level) * 0.7)
                    Circle().fill(desk.look.ink.color).frame(width: 44, height: 44)
                    Image(systemName: voice.mode == .speaking ? "speaker.wave.2.fill" : voice.mode == .thinking ? "ellipsis" : "waveform").foregroundStyle(desk.look.paper.color).contentTransition(.symbolEffect(.replace))
                }.frame(width: 56, height: 56).animation(.easeOut(duration: 0.1), value: voice.level)
            }.buttonStyle(.plain).accessibilityLabel(voice.mode == .speaking ? "Interrupt" : "Listening")
            Text(voice.heard.isEmpty ? (voice.mode == .listening ? (voice.live ? "I’m listening" : "One moment") : voice.mode == .speaking ? "Tap to interrupt" : "") : voice.heard).font(.book(17)).italic(voice.heard.isEmpty).lineLimit(3).foregroundStyle(voice.heard.isEmpty ? desk.look.faint.color : desk.look.ink.color)
            Spacer(minLength: 0)
            Button { voice.stop() } label: { Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).frame(width: 44, height: 44) }.buttonStyle(.plain).accessibilityLabel("Stop talking")
        }
    }
}

private struct TurnView: View {
    @Environment(Desk.self) private var desk
    let turn: Companion.Turn, reader: Reader, waiting: Bool

    private var size: CGFloat { desk.look.size }
    private var line: CGFloat { (desk.look.size * desk.look.lead).rounded() }

    var body: some View {
        if turn.you {
            VStack(alignment: .leading, spacing: 10) {
                if let p = turn.passage {
                    Button { Task { await reader.pages.flash(p) } } label: { quote(p.text, 5) }.buttonStyle(.plain)
                }
                Text(turn.text).font(.book(size, .semibold)).lineHeight(.exact(points: line)).textSelection(.enabled)
            }.padding(.top, 10)
        } else if turn.failed {
            VStack(alignment: .leading, spacing: 8) {
                Text(turn.text).font(.book(size)).lineHeight(.exact(points: line)).foregroundStyle(desk.look.faint.color)
                Button("Try again") { reader.companion.retry() }.font(.book(16, .medium)).underline().buttonStyle(.plain)
            }
        } else {
            VStack(alignment: .leading, spacing: line / 2) {
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                    switch block {
                    case .words(let s): Text(rich(s)).font(.book(size)).lineHeight(.exact(points: line))
                    case .title(let s): Text(rich(s)).font(.book(size, .semibold)).lineHeight(.exact(points: line))
                    case .item(let mark, let s): HStack(alignment: .firstTextBaseline, spacing: 10) { Text(mark).foregroundStyle(desk.look.faint.color); Text(rich(s)) }.font(.book(size)).lineHeight(.exact(points: line))
                    case .quote(let s):
                        Button { if let hit = reader.find(s, limit: 1).first { Task { await reader.pages.flash(hit) } } } label: { quote(s, nil) }.buttonStyle(.plain)
                    }
                }
                if waiting, turn.text.isEmpty || reader.companion.doing != nil { Thinking(words: reader.companion.doing) }
            }
            .textSelection(.enabled)
        }
    }

    private func quote(_ s: String, _ lines: Int?) -> some View {
        Text(rich(s)).font(.book(size * 0.94)).italic().lineHeight(.exact(points: line)).lineLimit(lines).multilineTextAlignment(.leading).foregroundStyle(desk.look.ink.mix(desk.look.paper, 0.25).color)
            .padding(.leading, 14).overlay(alignment: .leading) { Capsule().fill(desk.look.faint.color).frame(width: 1.5) }
    }

    private enum Block { case words(String), title(String), item(String, String), quote(String) }
    private var blocks: [Block] {
        var out: [Block] = [], run: [String] = [], quoting: [String] = []
        func flush() {
            if !run.isEmpty { out.append(.words(run.joined(separator: " "))); run = [] }
            if !quoting.isEmpty { out.append(.quote(quoting.joined(separator: " "))); quoting = [] }
        }
        for raw in turn.text.components(separatedBy: "\n") {
            let l = raw.trimmingCharacters(in: .whitespaces)
            if l.isEmpty { flush() }
            else if l.hasPrefix(">") { if !run.isEmpty { flush() }; quoting.append(l.dropFirst().trimmingCharacters(in: .whitespaces)) }
            else if l.hasPrefix("#") { flush(); out.append(.title(l.trimmingCharacters(in: CharacterSet(charactersIn: "# ")))) }
            else if let m = l.firstMatch(of: /^([-*•]|\d+[.)])\s+(.*)/) { flush(); out.append(.item(m.1.first!.isNumber ? String(m.1) : "–", String(m.2))) }
            else { if !quoting.isEmpty { flush() }; run.append(l) }
        }
        flush()
        return out
    }
    private func rich(_ s: String) -> AttributedString {
        // Printer's quotes, not typewriter ones.
        let s = s.replacing(/(\w)'/) { "\($0.1)’" }.replacing(/(^|[\s(\[—*_])"/) { "\($0.1)“" }.replacing("\"", with: "”").replacing(/(^|[\s(\[—*_“])'/) { "\($0.1)‘" }.replacing("'", with: "’")
        return (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible))) ?? AttributedString(s)
    }
}

private struct Thinking: View {
    @Environment(Desk.self) private var desk
    let words: String?
    @State private var on = false
    var body: some View {
        Text(words ?? "Thinking").font(.book(15)).italic().foregroundStyle(desk.look.faint.color).opacity(on ? 1 : 0.35)
            .onAppear { withAnimation(.easeInOut(duration: 0.9).repeatForever()) { on = true } }
    }
}
