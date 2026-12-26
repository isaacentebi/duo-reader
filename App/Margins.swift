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
                    if reader.unread { Act(reader.companion.busy ? "Answering" : "Read the answer") { reader.open(about: reader.about) } }
                    else if let back = reader.back { Act("Back to \(back.name)") { reader.goBack() } }
                }
                .padding(.trailing, sheet.left).transition(.opacity)
            }
    }
    private func number(_ side: Int) -> some View {
        Text(verbatim: reader.col + side < reader.cols ? reader.number.map { "\($0 + side)" } ?? "" : "").font(.fine).foregroundStyle(desk.look.faint.color).contentTransition(.identity).frame(maxWidth: .infinity)
    }
}

/// The menu, in the empty line above the page.
struct TopMenu: View {
    @Environment(Desk.self) private var desk
    let reader: Reader, sheet: Sheet
    @Binding var panel: ReaderScreen.Panel?
    let close: () -> Void
    var body: some View {
        HStack(spacing: sheet.pages == 2 ? 26 : 19) {
            Act("Library", font: .text, action: close)
            Act("Contents", font: .text) { panel = .contents }
            Act("Text", font: .text) { panel = .look }
            Act("Listen", font: .text) { withAnimation(Motion.touch) { reader.chrome = false }; reader.narrator.toggle() }
            Act(reader.companion.turns.isEmpty ? "Ask" : "Chat", font: .text) { reader.open() }
            Spacer(minLength: 0)
        }
        .padding(.leading, sheet.left).padding(.trailing, sheet.left).frame(maxHeight: .infinity, alignment: sheet.pages == 2 ? .center : .bottom)
    }
}

/// Below the page: how long is left, the book as a line you can run along, and the page you're on.
struct FootMenu: View {
    @Environment(Desk.self) private var desk
    let reader: Reader, sheet: Sheet
    @State private var spot: Double?
    @State private var joint = 0
    var body: some View {
        let at = spot ?? reader.item.progress, joints = reader.joints.filter { $0 > 0.004 && $0 < 0.996 }
        HStack(spacing: Gap.room) {
            if reader.item.kind != .pdf { Text("\(reader.minutesLeft) min left").fixedSize() }
            GeometryReader { g in
                let long = g.size.width
                BookLine(progress: at, marks: reader.item.marks.map { let a = reader.along($0.section, $0.start); return a...max(a, reader.along($0.section, $0.end)) }, length: long, now: at * long, joints: joints.count < 60 ? joints : [], thick: 3)
                    .frame(maxHeight: .infinity)
                    .overlay(alignment: .leading) { Circle().fill(desk.look.ink.color).frame(width: spot == nil ? 13 : 19, height: spot == nil ? 13 : 19).position(x: at * long, y: g.size.height / 2).animation(Motion.touch, value: spot == nil) }
                    .overlay(alignment: .topLeading) {
                        if let spot {
                            let there = reader.spot(at: spot)
                            VStack(spacing: 0) { Text(there.chapter).font(.small).lineLimit(1); Text(there.page.map { "\($0)" } ?? "\(Int(spot * 100))%").font(.fine).opacity(0.7) }
                                .foregroundStyle(desk.look.paper.color).padding(.horizontal, 16).padding(.vertical, 8).frame(maxWidth: 280).fixedSize().background(desk.look.ink.color, in: .rect(cornerRadius: 16))
                                .position(x: min(max(at * long, 70), long - 70), y: -30)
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
            .frame(height: 44)
            .accessibilityElement().accessibilityLabel("Place in book").accessibilityValue("\(Int(at * 100)) percent")
            .accessibilityAdjustableAction { d in reader.leap { await reader.scrub(to: min(1, max(0, reader.item.progress + (d == .increment ? 0.02 : -0.02)))) } }
            Text(verbatim: reader.number.flatMap { n in reader.last.map { "\(n) of \($0)" } } ?? "\(Int(at * 100))%").fixedSize()
        }
        .font(.fine).monospacedDigit().foregroundStyle(desk.look.faint.color).padding(.horizontal, sheet.left)
    }
}

/// Playing, pausing and pace, while the book is read to you.
struct NarratorBar: View {
    @Environment(Desk.self) private var desk
    let reader: Reader
    var body: some View {
        HStack(spacing: Gap.room) {
            Act(reader.narrator.paused ? "Go on" : "Pause", font: .text) { reader.narrator.toggle() }
            Act("\(reader.narrator.speed.formatted())×", font: .text) { reader.narrator.speed = [1: 1.25, 1.25: 1.5, 1.5: 2, 2: 0.75, 0.75: 1][reader.narrator.speed] ?? 1; Feel.notch() }.accessibilityLabel("Speed")
            Act("Stop", font: .text) { reader.narrator.stop() }
        }
    }
}
