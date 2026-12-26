import SwiftUI

/// The page number, under the page it belongs to.
struct Foot: View {
    @Environment(Desk.self) private var desk
    let reader: Reader, sheet: Sheet
    var body: some View {
        HStack(spacing: 0) { number(0); if sheet.pages == 2 { number(1) } }
            // After a jump, the way back, until you turn the page.
            .overlay(alignment: .trailing) {
                if let back = reader.back {
                    Button { reader.goBack() } label: { Text("Back to \(back.name)").font(.small).foregroundStyle(desk.look.ink.color).frame(minHeight: 44).contentShape(.rect) }.buttonStyle(Press()).padding(.trailing, sheet.left).transition(.opacity)
                }
            }
    }
    private func number(_ side: Int) -> some View {
        Text(verbatim: reader.col + side < reader.cols ? reader.number.map { "\($0 + side)" } ?? "" : "").font(.fine).foregroundStyle(desk.look.faint.color).contentTransition(.identity).frame(maxWidth: .infinity)
    }
}

/// Touch the top of the page and it steps back. What you can do is said in its place, in words, with the whole book along
/// the foot as one line.
struct PageMenu: View {
    @Environment(Desk.self) private var desk
    let reader: Reader, sheet: Sheet, size: CGSize, spread: Bool
    @Binding var panel: ReaderScreen.Panel?
    let close: () -> Void
    @State private var spot: Double?            // where on the line you're looking

    var body: some View {
        let low = size.height < 500, there = spot.map(reader.spot(at:)) ?? (reader.chapter, reader.number)
        ZStack(alignment: .bottomLeading) {
            desk.look.paper.color.opacity(0.965).contentShape(.rect).onTapGesture { withAnimation(Motion.touch) { reader.chrome = false } }
            HStack(alignment: .bottom, spacing: 0) {
                let words = low ? AnyLayout(HStackLayout(spacing: Gap.wide)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                words {
                    Say("Library", action: close)
                    Say("Contents") { panel = .contents }
                    Say("Text") { panel = .look }
                    Say("Listen") { withAnimation(Motion.touch) { reader.chrome = false }; reader.narrator.toggle() }
                    Say(reader.companion.turns.isEmpty ? "Ask" : "Talk") { reader.open() }
                }
                .opacity(spot == nil ? 1 : 0.25).padding(.leading, sheet.left).frame(maxWidth: .infinity, alignment: .leading)
                if spread { place(there).padding(.leading, sheet.left).padding(.trailing, sheet.left).padding(.bottom, 10).frame(maxWidth: .infinity, alignment: .leading) }
            }
            .padding(.bottom, 92)
            if !spread { place(there).padding(.horizontal, sheet.left).padding(.trailing, sheet.clear).padding(.top, sheet.top - 8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading) }
            Along(reader: reader, spot: $spot, now: spread ? size.width / 2 : 0, long: spread ? size.width / 2 - sheet.left : size.width - sheet.left).frame(height: 84)
        }
        .foregroundStyle(desk.look.ink.color)
    }
    private func place(_ there: (chapter: String, page: Int?)) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(there.chapter.replacing(/^([IVXLC]+|\d+)[:.]\s+/) { "\($0.1)  " }).font(.book(27)).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            let page = there.page.map { p in reader.last.map { "\(p) of \($0)" } ?? "\(p)" } ?? "\(Int((spot ?? reader.item.progress) * 100))%"
            Text(spot == nil && reader.item.kind != .pdf ? "\(page), \(reader.minutesLeft) min left\(reader.item.kind == .book ? " in this chapter" : "")" : page).font(.small).foregroundStyle(desk.look.faint.color).monospacedDigit().contentTransition(.identity)
        }
    }
}

/// The book as a line you can pull. You stay where you are, at the fold, and the book moves past you.
private struct Along: View {
    let reader: Reader
    @Binding var spot: Double?
    let now: Double, long: Double
    @State private var from: Double?
    @State private var joint = 0
    var body: some View {
        let joints = reader.joints.filter { $0 > 0.004 && $0 < 0.996 }, at = spot ?? reader.item.progress
        BookLine(progress: at, marks: reader.item.marks.map { let a = reader.along($0.section, $0.start); return a...max(a, reader.along($0.section, $0.end)) }, length: long, now: now, joints: joints.count < 60 ? joints : [], thick: spot == nil ? 4 : 8)
            .animation(Motion.touch, value: spot == nil)
            .frame(maxHeight: .infinity).contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                // Touch a place on the line and it comes to you; pull and the line follows your finger.
                if from == nil { from = at; joint = joints.filter { $0 <= at }.count }
                let to = min(1, max(0, from! - d.translation.width / long)), passed = joints.filter { $0 <= to }.count
                if abs(d.translation.width) > 3 || spot != nil { spot = to }
                if passed != joint { joint = passed; Feel.notch() }
            }.onEnded { d in
                let start = from ?? at
                from = nil
                let to = spot ?? min(1, max(0, start + (d.location.x - now) / long))
                withAnimation(Motion.settle) { spot = to }
                reader.leap { await reader.scrub(to: to); withAnimation(Motion.settle) { spot = nil } }
            })
            .accessibilityElement().accessibilityLabel("Place in book").accessibilityValue("\(Int(at * 100)) percent")
            .accessibilityAdjustableAction { d in reader.leap { await reader.scrub(to: min(1, max(0, reader.item.progress + (d == .increment ? 0.02 : -0.02)))) } }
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
