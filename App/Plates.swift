import SwiftUI

/// Before the first page: what it's called, and how long it is.
struct TitlePlate: View {
    @Environment(Desk.self) private var desk
    let item: Item, sheet: Sheet
    var body: some View {
        let spread = sheet.pages == 2
        GeometryReader { g in
            let now = spread ? g.size.width / 2 : 0
            VStack(alignment: .leading, spacing: Gap.step) {
                Text(item.title).font(.book(52)).tracking(-0.6).lineHeight(.multiple(factor: 1.02)).minimumScaleFactor(0.5).fixedSize(horizontal: false, vertical: true)
                if !item.byline.isEmpty { Text(item.byline).font(.book(22)).foregroundStyle(desk.look.faint.color) }
                Text(item.standing).font(.book(22)).foregroundStyle(desk.look.faint.color)
            }
            .padding(.leading, now + sheet.left).padding(.trailing, sheet.left).padding(.top, sheet.top - 12)
            BookLine(progress: 0, marks: [], length: g.size.width - now - sheet.left, now: now).position(x: g.size.width / 2, y: g.size.height * 0.56)
        }
        .foregroundStyle(desk.look.ink.color)
    }
}

/// After the last: the whole line behind you, with what you marked along it.
struct EndPlate: View {
    @Environment(Desk.self) private var desk
    let reader: Reader, sheet: Sheet
    var body: some View {
        let item = reader.item, kept = item.marks.count
        GeometryReader { g in
            VStack(alignment: .leading, spacing: Gap.step) {
                Text(item.title).font(.book(52)).tracking(-0.6).lineHeight(.multiple(factor: 1.02)).minimumScaleFactor(0.5).fixedSize(horizontal: false, vertical: true)
                if let begun = item.begun, let done = item.finished { Text("\(begun.formatted(date: .long, time: .omitted)) to \(done.formatted(date: .long, time: .omitted))").font(.book(22)).foregroundStyle(desk.look.faint.color) }
                if kept > 0 { Text(kept == 1 ? "One passage in red" : "\(kept) passages in red").font(.book(22)).foregroundStyle(desk.look.rubric.color) }
            }
            .padding(.horizontal, sheet.left).padding(.top, sheet.top - 12).frame(width: sheet.pages == 2 ? g.size.width / 2 : g.size.width, alignment: .leading)
            BookLine(progress: 1, marks: item.marks.map { let a = reader.along($0.section, $0.start); return a...max(a, reader.along($0.section, $0.end)) }, length: g.size.width - sheet.left * 2, now: g.size.width - sheet.left).position(x: g.size.width / 2, y: g.size.height * 0.56)
        }
        .foregroundStyle(desk.look.ink.color)
    }
}
