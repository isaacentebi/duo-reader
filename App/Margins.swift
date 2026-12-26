import SwiftUI

// What lives in the margins. While you read: the running head and the page number, as in any book. Touch the top of the
// page and they give way to the controls, in the same places. Nothing ever lies over the words.

/// The line above the text.
struct Head: View {
    @Environment(Desk.self) private var desk
    let reader: Reader, sheet: Sheet
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: sheet.gap) {
            if sheet.pages == 2 {
                words(reader.item.title).opacity(reader.opens ? 0 : 1).frame(width: sheet.width, alignment: .leading)
                words(reader.chapter).opacity(reader.col + 1 < reader.cols ? 1 : 0).frame(width: sheet.width, alignment: .trailing)     // a blank page is blank
            } else {
                words(reader.chapter).opacity(reader.opens ? 0 : 1).frame(width: sheet.width - sheet.clear, alignment: .leading)
            }
        }
        .padding(.leading, sheet.left).frame(maxWidth: .infinity, alignment: .leading)
    }
    private func words(_ s: String) -> some View {
        // "I: Prejudices" is how a file says it. A page would put a point between them.
        Text(s.replacing(/^([IVXLC]+|\d+)[:.]\s+/) { "\($0.1) · " }).font(.book(14).smallCaps()).tracking(1.1).lineLimit(1).truncationMode(.tail).foregroundStyle(desk.look.faint.color)
    }
}

/// The page numbers, at the outer corners.
struct Foot: View {
    @Environment(Desk.self) private var desk
    let reader: Reader, sheet: Sheet
    var body: some View {
        HStack(spacing: sheet.gap) {
            if sheet.pages == 2 {
                number(0).frame(width: sheet.width, alignment: .leading)
                number(1).frame(width: sheet.width, alignment: .trailing)
            } else { number(0).frame(width: sheet.width) }
        }
        // Under the page you're reading: in the middle of the right-hand one, or beside the number when there's only one.
        .overlay(alignment: sheet.pages == 2 ? .center : .leading) {
            if let back = reader.back {
                Button { reader.goBack() } label: { Text("Back to \(back.name)").font(.book(14)).foregroundStyle(desk.look.ink.color).frame(minHeight: 44).contentShape(.rect) }.buttonStyle(Press())
                    .offset(x: sheet.pages == 2 ? (sheet.width + sheet.gap) / 2 : 0).transition(.opacity)
            }
        }
        .padding(.leading, sheet.left).frame(maxWidth: .infinity, alignment: .leading)
    }
    @ViewBuilder private func number(_ side: Int) -> some View {
        if reader.col + side < reader.cols, let n = reader.number { Text(verbatim: "\(n + side)").font(.book(14)).foregroundStyle(desk.look.faint.color).contentTransition(.identity) } else { Color.clear.frame(height: 1) }
    }
}

/// The controls that take the running head's place.
struct TopControls: View {
    let reader: Reader, sheet: Sheet
    @Binding var panel: ReaderScreen.Panel?
    let close: () -> Void
    var body: some View {
        HStack(spacing: 0) {
            IconButton("Library", "chevron.backward", action: close).padding(.leading, -16)
            Spacer()
            HStack(spacing: 2) {
                IconButton("Contents", "list.bullet") { panel = .contents }
                IconButton("Text", "textformat.size") { panel = .look; withAnimation(Motion.touch) { reader.chrome = false } }
                IconButton("Read aloud", "headphones") { reader.narrator.toggle(); withAnimation(Motion.touch) { reader.chrome = false } }
                IconButton("Talk", "text.bubble") { reader.open() }
            }.padding(.trailing, -11)
        }
        .frame(width: Double(sheet.pages) * sheet.width + Double(sheet.pages - 1) * sheet.gap - (sheet.pages == 1 ? sheet.clear : 0))
        .padding(.leading, sheet.left).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The controls that take the page number's place: how long is left, a rule you can run along, and the page.
struct BottomControls: View {
    @Environment(Desk.self) private var desk
    let reader: Reader, sheet: Sheet
    var body: some View {
        HStack(spacing: Gap.room) {
            Text(reader.item.kind == .pdf ? "" : "\(reader.minutesLeft) min left\(reader.item.kind == .book ? " in chapter" : "")").fixedSize()
            Scrubber(reader: reader)
            Group { if let n = reader.number, let last = reader.last { Text(verbatim: "\(n) of \(last)") } else { Text("\(Int(reader.item.progress * 100))%") } }.fixedSize()
        }
        .font(.book(14)).monospacedDigit().foregroundStyle(desk.look.faint.color)
        .frame(width: Double(sheet.pages) * sheet.width + Double(sheet.pages - 1) * sheet.gap)
        .padding(.leading, sheet.left).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A printed rule the length of the book, broken where chapters begin.
private struct Scrubber: View {
    @Environment(Desk.self) private var desk
    let reader: Reader
    @State private var spot: Double?
    @State private var joint = 0

    var body: some View {
        let joints = reader.joints.filter { $0 > 0.004 && $0 < 0.996 }, at = spot ?? reader.item.progress
        GeometryReader { g in
            let w = g.size.width
            ZStack(alignment: .leading) {
                Canvas { c, size in
                    let y = size.height / 2, x = at * size.width
                    c.fill(Path(CGRect(x: 0, y: y - 0.75, width: size.width, height: 1.5)), with: .color(desk.look.hair.color))
                    c.fill(Path(CGRect(x: 0, y: y - 0.75, width: x, height: 1.5)), with: .color(desk.look.ink.color))
                    c.blendMode = .destinationOut
                    for j in joints where joints.count < 60 { c.fill(Path(CGRect(x: j * size.width - 1.25, y: y - 2, width: 2.5, height: 4)), with: .color(.black)) }
                }
                Circle().fill(desk.look.ink.color).frame(width: spot == nil ? 11 : 17, height: spot == nil ? 11 : 17).position(x: at * w, y: g.size.height / 2)
                if let spot {
                    let there = reader.spot(at: spot)
                    VStack(spacing: 1) {
                        Text(there.chapter).font(.book(16, .medium)).foregroundStyle(desk.look.ink.color).lineLimit(1)
                        Text(there.page.map { "page \($0)" } ?? "\(Int(spot * 100))%").font(.fine)
                    }
                    .padding(.horizontal, 18).padding(.vertical, 10).frame(maxWidth: 300).fixedSize()
                    .background { RoundedRectangle(cornerRadius: 14).fill(desk.look.leaf.color).stroke(desk.look.hair.color, lineWidth: 0.5).shadow(color: .black.opacity(0.1), radius: 16, y: 6) }
                    .position(x: min(max(spot * w, 60), w - 60), y: -30).transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .bottom)))
                }
            }
            .contentShape(.rect.inset(by: -10))
            .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                let to = min(1, max(0, d.location.x / w)), passed = joints.filter { $0 <= to }.count
                if spot == nil { joint = passed; withAnimation(Motion.touch) { spot = to } } else { spot = to }
                if passed != joint { joint = passed; Feel.notch() }
            }.onEnded { _ in
                guard let to = spot else { return }
                reader.leap { await reader.scrub(to: to); withAnimation(Motion.settle) { spot = nil } }
            })
        }
        .frame(height: 44)
        .accessibilityElement().accessibilityLabel("Place in book").accessibilityValue("\(Int(at * 100)) percent")
        .accessibilityAdjustableAction { d in reader.leap { await reader.scrub(to: min(1, max(0, reader.item.progress + (d == .increment ? 0.02 : -0.02)))) } }
    }
}

/// Playing, pausing and pace, while the book is read to you.
struct NarratorBar: View {
    @Environment(Desk.self) private var desk
    let reader: Reader
    var body: some View {
        HStack(spacing: 2) {
            IconButton(reader.narrator.paused ? "Play" : "Pause", reader.narrator.paused ? "play.fill" : "pause.fill") { reader.narrator.toggle() }
            Button("\(reader.narrator.speed.formatted())×") { reader.narrator.speed = [1: 1.25, 1.25: 1.5, 1.5: 2, 2: 0.75, 0.75: 1][reader.narrator.speed] ?? 1; Feel.notch() }
                .font(.small).monospacedDigit().frame(minWidth: 52, minHeight: 44).buttonStyle(Press()).accessibilityLabel("Speed")
            IconButton("Stop", "xmark") { reader.narrator.stop() }
        }
    }
}
