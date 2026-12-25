import SwiftUI

/// An answer, broken into the pieces a printer would set. Finished pieces are never read twice; as words arrive only the
/// last one is.
nonisolated struct Prose {
    struct Piece: Identifiable, Equatable {
        enum Kind: Equatable { case words, title, item(String), quote, code, rule }
        let id: Int, kind: Kind, depth: Int, words: AttributedString
    }
    private(set) var pieces: [Piece] = []
    private var dry: [Piece] = []           // finished
    private var read = 0                    // how much of the text those came from

    init(_ text: String = "", more: Bool = false) { take(text, more: more) }

    /// `more` means the answer is still being written.
    mutating func take(_ text: String, more: Bool) {
        if text.utf8.count < read { dry = []; read = 0 }
        var rest = String(text.utf8.dropFirst(read)) ?? ""
        // Everything up to the last blank line is finished, unless it falls inside a piece of code.
        var fenced = false, at = 0, edge = 0
        for line in rest.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.trimmingPrefix(while: { $0 == " " }).hasPrefix("```") { fenced.toggle() }
            at += line.utf8.count + 1
            if !fenced, line.allSatisfy(\.isWhitespace), at <= rest.utf8.count { edge = at }
        }
        if edge > 0 {
            dry += Self.set(String(rest.utf8.prefix(edge)) ?? "", from: dry.count)
            read += edge
            rest = String(rest.utf8.dropFirst(edge)) ?? ""
        }
        // The word being written waits until it's whole, so it never jumps to the next line half said.
        if more { rest = Self.mended(rest.lastIndex(where: \.isWhitespace).map { String(rest[..<$0]) } ?? "") }
        pieces = dry + Self.set(rest, from: dry.count)
    }

    /// Closes emphasis that hasn't been closed yet, so you never see the marks.
    private static func mended(_ s: String) -> String {
        guard let start = s.range(of: "\n", options: .backwards)?.upperBound ?? Optional(s.startIndex) else { return s }
        var last = String(s[start...])
        // A bullet or a number with nothing after it yet isn't worth showing.
        if last.wholeMatch(of: /\s*([-*•+#>|]+|\d{1,3}[.)]?)\s*/) != nil { return String(s[..<start]) }
        if let open = last.lastIndex(of: "["), !last[open...].contains(")"), !last[open...].contains("] ") { last = String(last[..<open]) }
        for mark in ["`", "**", "*"] {
            let bare = mark == "*" ? last.replacing("**", with: "").replacing(/^\s*\*\s/, with: "") : last
            if bare.components(separatedBy: mark).count % 2 == 0 { last = last.hasSuffix(mark) ? String(last.dropLast(mark.count)) : last.trimmingCharacters(in: .whitespaces) + mark }
        }
        return s[..<start] + last
    }

    private static func set(_ text: String, from: Int) -> [Piece] {
        var out: [Piece] = [], run: [String] = [], runDepth = 0, quote: [String] = [], code: [String]?, table: [[String]] = []
        func add(_ kind: Piece.Kind, _ words: AttributedString, _ depth: Int = 0) { out.append(.init(id: from + out.count, kind: kind, depth: depth, words: words)) }
        func flush() {
            if !run.isEmpty { add(.words, inline(run.joined(separator: " ")), runDepth); run = [] }
            if !quote.isEmpty { add(.quote, inline(quote.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: "\"“” ")))); quote = [] }
            if !table.isEmpty { rows(table).forEach { add(.item(""), inline($0)) }; table = [] }
        }
        for raw in text.components(separatedBy: "\n") {
            let l = raw.trimmingCharacters(in: .whitespaces), lead = raw.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            if l.hasPrefix("```") {
                if let done = code { add(.code, AttributedString(done.joined(separator: "\n"))); code = nil } else { flush(); code = [] }
            } else if code != nil { code!.append(raw) }
            else if l.isEmpty { flush() }
            else if l.hasPrefix(">") { if !run.isEmpty || !table.isEmpty { flush() }; quote.append(l.drop { $0 == ">" || $0 == " " }.description) }
            else if l.hasPrefix("|") { if !run.isEmpty || !quote.isEmpty { flush() }; table.append(l.trimmingCharacters(in: CharacterSet(charactersIn: "| ")).components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }) }
            else if l.wholeMatch(of: /([-*_])(\s*\1){2,}/) != nil { flush(); add(.rule, "") }
            else if let m = l.wholeMatch(of: /#{1,6}\s+(.*?)[#\s]*/) { flush(); add(.title, inline(String(m.1).replacing("**", with: ""))) }
            else if let m = l.wholeMatch(of: /([-*•+]|\d{1,3}[.)])\s+(.*)/) { flush(); add(.item(m.1.first!.isNumber ? String(m.1.dropLast()) + "." : "–"), inline(String(m.2)), min(3, lead / 2)) }
            else {
                if !quote.isEmpty || !table.isEmpty { flush() }
                // A line that carries on from the point above it belongs to that point.
                if run.isEmpty, lead >= 2, case .item = out.last?.kind, let last = out.last { runDepth = last.depth + 1 } else if run.isEmpty { runDepth = 0 }
                run.append(l)
            }
        }
        if let open = code { add(.code, AttributedString(open.joined(separator: "\n"))) }
        flush()
        return out
    }

    /// A table read out as a careful person would: what the row is about, then each thing said of it.
    private static func rows(_ t: [[String]]) -> [String] {
        let body = t.filter { !$0.allSatisfy { $0.wholeMatch(of: /:?-{2,}:?/) != nil } }
        guard body.count > 1, let head = body.first else { return body.map { $0.joined(separator: ", ") } }
        return body.dropFirst().map { row in
            let name = (row.first ?? "").replacing("**", with: "")
            let rest = row.enumerated().dropFirst().filter { !$0.element.isEmpty }.map { i, cell in head.count > 2 && head.indices.contains(i) && !head[i].isEmpty ? "*\(head[i].replacing("*", with: "")):* \(cell)" : cell }
            return "**\(name).** " + rest.joined(separator: "; ") + "."
        }
    }

    static func inline(_ s: String) -> AttributedString {
        // Printer's quotes, not typewriter ones, except in code.
        var parts = maths(s).components(separatedBy: "`")
        for i in stride(from: 0, to: parts.count, by: 2) {
            parts[i] = parts[i].replacing(/(\w)'/) { "\($0.1)’" }.replacing(/(^|[\s(\[—*_])"/) { "\($0.1)“" }.replacing("\"", with: "”").replacing(/(^|[\s(\[—*_“])'/) { "\($0.1)‘" }.replacing("'", with: "’").replacing(" -- ", with: "—")
        }
        let s = parts.joined(separator: "`")
        return (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible))) ?? AttributedString(s)
    }

    /// Formulas come written for a typesetting machine. This says them in ordinary letters.
    private static func maths(_ s: String) -> String {
        guard s.contains("\\") || s.contains("$") else { return s }
        let names = ["alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ε", "varepsilon": "ε", "theta": "θ", "lambda": "λ", "mu": "μ", "pi": "π", "rho": "ρ", "sigma": "σ", "tau": "τ", "phi": "φ", "varphi": "φ", "omega": "ω", "Delta": "Δ", "Sigma": "Σ", "Omega": "Ω",
                     "times": "×", "cdot": "·", "sum": "∑", "prod": "∏", "int": "∫", "infty": "∞", "approx": "≈", "neq": "≠", "ne": "≠", "leq": "≤", "le": "≤", "geq": "≥", "ge": "≥", "in": "∈", "to": "→", "rightarrow": "→", "Rightarrow": "⇒", "partial": "∂", "nabla": "∇", "forall": "∀", "exists": "∃", "neg": "¬", "land": "∧", "lor": "∨", "ldots": "…", "dots": "…", "cdots": "…", "pm": "±", "sim": "∼", "propto": "∝", "top": "ᵀ", "quad": " ", "left": "", "right": ""]
        let up = Dictionary(uniqueKeysWithValues: zip("0123456789+-=()niTxk", "⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁼⁽⁾ⁿⁱᵀˣᵏ")), down = Dictionary(uniqueKeysWithValues: zip("0123456789+-=()aeoxhklmnpstijruv", "₀₁₂₃₄₅₆₇₈₉₊₋₌₍₎ₐₑₒₓₕₖₗₘₙₚₛₜᵢⱼᵣᵤᵥ"))
        func shift(_ s: Substring, _ table: [Character: Character], _ mark: String) -> String { let t = s.compactMap { table[$0] }; return t.count == s.count ? String(t) : s.count == 1 || mark == "_" ? " " + s : "\(mark)(\(s))" }
        func plain(_ s: Substring) -> String {
            var t = String(s).replacing(/\\(?:text|mathrm|mathbf|mathit|mathcal|mathbb|operatorname)\{([^{}]*)\}/) { String($0.1) }
            for _ in 0..<3 {
                t = t.replacing(/\\sqrt\{([^{}]*)\}/) { $0.1.count > 3 ? "√(\($0.1))" : "√\($0.1)" }
                    .replacing(/\\d?frac\{([^{}]*)\}\{([^{}]*)\}/) { m in let part = { (x: Substring) in x.contains { " +-".contains($0) } ? "(\(x))" : String(x) }; return "\(part(m.1)) / \(part(m.2))" }
                    .replacing(/\^\{([^{}\\]*)\}/) { shift($0.1, up, "^") }.replacing(/_\{([^{}\\]*)\}/) { shift($0.1, down, "_") }
            }
            t = t.replacing(/\\([A-Za-z]+)/) { names[String($0.1)] ?? String($0.1) }.replacing(/\^(\w)/) { shift($0.1, up, "^") }.replacing(/_(\w)/) { shift($0.1, down, "_") }
            return t.replacing(/\\[,;:! ]/, with: " ").replacing(/[{}]/, with: "").replacing("*", with: "∗").trimmingCharacters(in: .whitespaces)
        }
        return s.replacing(/\\\((.+?)\\\)|\\\[(.+?)\\\]|\$\$(.+?)\$\$/) { plain($0.1 ?? $0.2 ?? $0.3 ?? "") }.replacing(/\$([^$\s](?:[^$]*[^$\s])?)\$/) { m in m.1.contains { "\\^_=".contains($0) } || m.1.count == 1 ? plain(m.1) : String(m.0) }
    }
}

/// One piece of an answer, in the reader's own type and on the reader's own lines.
struct PieceView: View {
    @Environment(Desk.self) private var desk
    @Environment(\.accessibilityReduceMotion) private var still
    /// `wet` while this is the piece being written; `live` while any of the answer is.
    let piece: Prose.Piece, before: Prose.Piece.Kind?, wet: Bool, finder: Finder?, jump: (Passage) -> Void
    @State private var front = 0.0
    @State private var base = 0
    @State private var shift = 0.0
    @State private var paused = false               // nothing new for a moment, so what's there is drying
    @State private var dry: Bool
    @State private var place: (passage: Passage, words: String)?

    init(piece: Prose.Piece, before: Prose.Piece.Kind?, wet: Bool, live: Bool, finder: Finder?, jump: @escaping (Passage) -> Void) {
        self.piece = piece; self.before = before; self.wet = wet; self.finder = finder; self.jump = jump
        _dry = State(initialValue: !live)
    }

    private var size: Double { desk.look.size }
    private var line: Double { (desk.look.size * desk.look.lead).rounded() }

    var body: some View {
        laid.padding(.top, gap)
            .onChange(of: piece.words, initial: true) { old, new in
                guard !dry else { return }
                let had = old == new ? 0 : old.characters.count, now = new.characters.count
                if had > now || !String(new.characters).hasPrefix(String(old.characters)) { base = 0; shift = front }           // it turned out to be something else
                else if paused { base = had; shift = front - Double(had) }                                                   // fresh ink begins after what has dried
                paused = false
                withAnimation(.spring(duration: 0.55, bounce: 0)) { front = max(front, Double(now) + shift) }
            }
            .task(id: piece.words) {
                guard !dry, (try? await Task.sleep(for: .milliseconds(160))) != nil else { return }
                paused = true
                withAnimation(.spring(duration: 0.8, bounce: 0)) { front = Double(piece.words.characters.count) + shift + Inked.soft + 2 }
            }
            .task(id: wet) { if !wet, !dry, (try? await Task.sleep(for: .seconds(1.4))) != nil { dry = true } }
    }

    /// Paragraphs run on, indented, as they do in the book. Anything else stands clear by a whole line, so what follows is
    /// always back on the grid.
    private var gap: Double {
        switch (before, piece.kind) {
        case (nil, _): 0
        case (.words, .words): 0
        case (.item, .item): 0
        case (.item, .words) where piece.depth > 0: 0
        case (.title, .words), (.title, .item), (.title, .title): 0
        default: line
        }
    }
    private var indented: Bool { piece.kind == .words && before == .words && piece.depth == 0 }

    @ViewBuilder private var laid: some View {
        switch piece.kind {
        case .words: ink(piece.words, indent: indented).padding(.leading, Double(piece.depth) * size * 1.5)
        case .title: ink(piece.words, title: true)
        case .item(let mark):
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                if !mark.isEmpty { Text(mark).font(Font(desk.look.type())).lineHeight(.exact(points: line)).foregroundStyle(desk.look.faint.color).opacity(dry || still || front > shift ? 1 : 0).frame(width: size * 1.4, alignment: .leading) }
                ink(piece.words)
            }.padding(.leading, Double(piece.depth) * size * 1.4)
        case .quote:
            // The book's own words, under the highlighter. Touch them to go there.
            Button { if let place { jump(place.passage) } } label: {
                VStack(alignment: .leading, spacing: 0) {
                    ink(piece.words, amber: true)
                    if let place { Whence(place.words).lineHeight(.exact(points: line)).transition(.opacity) }
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
            }
            .buttonStyle(Press()).disabled(place == nil).accessibilityHint(place == nil ? "" : "Goes to this place in the book")
            .animation(Motion.settle, value: place?.words)
            .task(id: wet || finder == nil ? nil : piece.words) {
                guard !wet, place == nil else { return }
                let found = await finder?.place(of: String(piece.words.characters))
                if !Task.isCancelled { place = found }
            }
        case .code: ink(piece.words, code: true).padding(.leading, size * 1.4)
        case .rule: Text("⁂").font(Font(desk.look.type())).foregroundStyle(desk.look.faint.color).frame(maxWidth: .infinity).frame(height: line)
        }
    }

    @ViewBuilder private func ink(_ words: AttributedString, title: Bool = false, code: Bool = false, indent: Bool = false, amber: Bool = false) -> some View {
        let caps = title && desk.look.face.complete, plain = desk.look.type(bold: title && !caps)
        let set = Text(indent ? "\u{2003}" + dressed(words) : dressed(words))
        let text = (amber ? set.customAttribute(Amber()) : set)
            .font(code ? .system(size: size * 0.8, design: .monospaced) : caps ? Font(plain).smallCaps() : Font(plain)).tracking(caps ? 1.1 : 0).lineHeight(.exact(points: line))
        if (dry || still) && !amber { text.textSelection(.enabled).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true) }
        else { text.textRenderer(Inked(desk.look, font: plain, line: line, front: still || dry ? 1e6 : front, base: base, shift: shift)).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true) }
    }

    /// Emphasis in the real italic and the real bold of the reader's face.
    private func dressed(_ words: AttributedString) -> AttributedString {
        var words = words
        for run in words.runs {
            if let how = run.inlinePresentationIntent {
                words[run.range].font = how.contains(.code) ? .system(size: size * 0.84, design: .monospaced) : Font(desk.look.type(bold: how.contains(.stronglyEmphasized), italic: how.contains(.emphasized)))
                words[run.range].inlinePresentationIntent = nil
            }
            if run.link != nil { words[run.range].foregroundColor = desk.look.ink.color; words[run.range].underlineStyle = .init(pattern: .solid, color: desk.look.faint.color) }
        }
        return words
    }
}

/// Words from the book, under the highlighter, in the reader's type.
struct Quoted: View {
    @Environment(Desk.self) private var desk
    let words: String
    var lines: Int?
    init(_ words: String, lines: Int? = nil) { self.words = words; self.lines = lines }
    var body: some View {
        let line = (desk.look.size * desk.look.lead).rounded(), font = desk.look.type()
        Text(words.split(whereSeparator: \.isWhitespace).joined(separator: " ")).customAttribute(Amber()).font(Font(font)).lineHeight(.exact(points: line)).lineLimit(lines).multilineTextAlignment(.leading)
            .textRenderer(Inked(desk.look, font: font, line: line))
    }
}

/// Where some words are from, as small as a running head.
struct Whence: View {
    @Environment(Desk.self) private var desk
    let words: String
    init(_ words: String) { self.words = words }
    var body: some View {
        // Figures stay figures: among small capitals an old 1 is hard to tell from an I.
        let cut = words.firstMatch(of: /,? [\d.]+$/).map { $0.range.lowerBound } ?? words.endIndex
        Text("\(Text(words[..<cut]).font(.book(14).smallCaps()).tracking(1.1))\(Text(words[cut...]).font(.book(15)))").foregroundStyle(desk.look.faint.color).lineLimit(1)
    }
}
