import SwiftUI

/// The page number, under the page it belongs to.
struct Foot: View {
    @Environment(Desk.self) private var desk
    let reader: Reader, sheet: Sheet
    var body: some View {
        HStack(spacing: 0) { number(0); if sheet.pages == 2 { number(1) } }
            // After a jump, the way back, until you turn the page. Or an answer that finished while you were reading on.
            .overlay(alignment: .trailing) {
                Group {
                    if reader.unread { word(reader.companion.busy ? "Answering" : "Read the answer", "bubble.left") { reader.open(about: reader.about) } }
                    else if let back = reader.back { word("Back to \(back.name)", "arrow.uturn.backward") { reader.goBack() } }
                }
                .padding(.trailing, 14).transition(.opacity)
            }
    }
    private func number(_ side: Int) -> some View {
        Text(verbatim: reader.col + side < reader.cols ? reader.number.map { "\($0 + side)" } ?? "" : "").font(.book(14)).foregroundStyle(desk.look.faint.color).contentTransition(.identity).frame(maxWidth: .infinity)
    }
    private func word(_ s: String, _ symbol: String, _ go: @escaping () -> Void) -> some View {
        Button(action: go) { Label(s, systemImage: symbol).font(.ui(14, .medium)).padding(.horizontal, 14).frame(height: 34).raised(.capsule).frame(minHeight: 44).contentShape(.rect) }.buttonStyle(.plain)
    }
}

/// The controls, down the side of the phone where the iPhone keeps them: under the camera on the closed one, and in the
/// same place on the open one.
struct Tools: View {
    let reader: Reader
    @Binding var panel: ReaderScreen.Panel?
    let close: () -> Void
    var body: some View {
        VStack(spacing: 12) {
            Rail([("Library", "chevron.left", close)])
            Rail([("Contents", "list.bullet", { panel = .contents }), ("Text", "textformat.size", { panel = .look }),
                  ("Listen", "headphones", { withAnimation(Motion.touch) { reader.chrome = false }; reader.narrator.toggle() }), ("Chat", "bubble.left", { reader.open() })])
        }
    }
}

/// Above the page while the controls are out: which book this is, and which part of it.
struct Title: View {
    @Environment(Desk.self) private var desk
    let reader: Reader
    let oneLine: Bool
    var body: some View {
        let name = reader.item.title, part = reader.chapter
        Group {
            if oneLine { HStack(spacing: Gap.near) { Text(name).layoutPriority(1); if part != name { Text(part).fontWeight(.regular).foregroundStyle(desk.look.faint.color) } } }
            else { VStack(alignment: .leading, spacing: 1) { Text(name); if part != name { Text(part).font(.fine).fontWeight(.regular).foregroundStyle(desk.look.faint.color) } } }
        }
        .font(.ui(15, .semibold)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Below the page: how long is left, the book as a line you can run along, and the page you're on.
struct FootMenu: View {
    @Environment(Desk.self) private var desk
    let reader: Reader
    @State private var spot: Double?
    @State private var joint = 0
    var body: some View {
        let at = spot ?? reader.item.progress, joints = reader.joints.filter { $0 > 0.004 && $0 < 0.996 }
        HStack(spacing: Gap.step) {
            if reader.item.kind != .pdf { Text("\(reader.minutesLeft) min left").fixedSize() }
            GeometryReader { g in
                let long = g.size.width
                BookLine(progress: at, marks: reader.item.marks.filter { !$0.talk }.map { let a = reader.along($0.section, $0.start); return a...max(a, reader.along($0.section, $0.end)) }, length: long, now: at * long, joints: joints.count < 60 ? joints : [], thick: 4)
                    .clipShape(.capsule).frame(maxHeight: .infinity)
                    .overlay(alignment: .leading) { Circle().fill(desk.look.ink.color).frame(width: spot == nil ? 14 : 20, height: spot == nil ? 14 : 20).position(x: at * long, y: g.size.height / 2).animation(Motion.touch, value: spot == nil) }
                    .overlay(alignment: .topLeading) {
                        if let spot {
                            let there = reader.spot(at: spot)
                            VStack(spacing: 0) { Text(there.chapter).font(.ui(15, .semibold)).lineLimit(1); Text(there.page.map { "Page \($0)" } ?? "\(Int(spot * 100))%").font(.fine).opacity(0.7) }
                                .foregroundStyle(desk.look.paper.color).padding(.horizontal, 16).padding(.vertical, 8).frame(maxWidth: 280).fixedSize().background(desk.look.ink.color, in: .rect(cornerRadius: 16))
                                .position(x: min(max(at * long, 70), long - 70), y: -34)
                        }
                    }
                    .contentShape(.rect.inset(by: -10))
                    .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                        let to = min(1, max(0, d.location.x / long)), passed = joints.filter { $0 <= to }.count
                        if spot != nil, passed != joint { Feel.notch() }
                        joint = passed; spot = to
                    }.onEnded { _ in
                        guard let to = spot else { return }
                        reader.leap { await reader.scrub(to: to); spot = nil }
                    })
            }
            .frame(height: 48)
            .accessibilityElement().accessibilityLabel("Place in book").accessibilityValue("\(Int(at * 100)) percent")
            .accessibilityAdjustableAction { d in reader.leap { await reader.scrub(to: min(1, max(0, reader.item.progress + (d == .increment ? 0.02 : -0.02)))) } }
            Text(verbatim: reader.number.flatMap { n in reader.last.map { "\(n) of \($0)" } } ?? "\(Int(at * 100))%").fixedSize()
        }
        .font(.ui(13, .medium)).monospacedDigit().foregroundStyle(desk.look.ink.color).padding(.horizontal, 18).raised(.capsule)
    }
}

/// Playing, pausing and pace, while the book is read to you.
struct NarratorBar: View {
    @Environment(Desk.self) private var desk
    let reader: Reader
    var body: some View {
        HStack(spacing: 4) {
            Button { reader.narrator.toggle() } label: { Image(systemName: reader.narrator.paused ? "play.fill" : "pause.fill").contentTransition(.symbolEffect(.replace)).frame(width: 52, height: 48).contentShape(.rect) }.accessibilityLabel(reader.narrator.paused ? "Go on" : "Pause")
            Button { reader.narrator.speed = [1: 1.25, 1.25: 1.5, 1.5: 2, 2: 0.75, 0.75: 1][reader.narrator.speed] ?? 1; Feel.notch() } label: { Text("\(reader.narrator.speed.formatted())×").monospacedDigit().contentTransition(.numericText()).frame(width: 60, height: 48).contentShape(.rect) }.accessibilityLabel("Speed")
            Button { reader.narrator.stop() } label: { Image(systemName: "xmark").frame(width: 52, height: 48).contentShape(.rect) }.accessibilityLabel("Stop")
        }
        .font(.ui(17, .semibold)).foregroundStyle(desk.look.ink.color).buttonStyle(Press()).padding(.horizontal, 6).raised(.capsule)
    }
}

extension View {
    /// Stands on the page, on the same white as everything else that isn't the book.
    func raised(_ shape: some Shape) -> some View { modifier(Raised(shape: shape)) }
}
private struct Raised<S: Shape>: ViewModifier {
    @Environment(Desk.self) private var desk
    let shape: S
    func body(content: Content) -> some View {
        content.background { shape.fill(desk.look.sheet.color).shadow(color: .black.opacity(desk.look.night ? 0.5 : 0.16), radius: 12, y: 3) }.overlay { shape.stroke(desk.look.ink.color.opacity(desk.look.night ? 0.14 : 0.06), lineWidth: 0.5).allowsHitTesting(false) }
    }
}
