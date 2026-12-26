import SwiftUI

/// After the last page: the whole book behind you, with what you marked along it.
struct EndPlate: View {
    @Environment(Desk.self) private var desk
    let reader: Reader, sheet: Sheet
    var body: some View {
        let item = reader.item, kept = item.marks.count { !$0.talk }
        GeometryReader { g in
            VStack(alignment: .leading, spacing: Gap.step) {
                Text(item.title).font(.book(35)).lineHeight(.multiple(factor: 1.02)).minimumScaleFactor(0.5).fixedSize(horizontal: false, vertical: true)
                if let begun = item.begun, let done = item.finished { Text("\(begun.formatted(date: .long, time: .omitted)) to \(done.formatted(date: .long, time: .omitted))").font(.text).foregroundStyle(desk.look.faint.color) }
                if kept > 0 { Text(kept == 1 ? "One highlight" : "\(kept) highlights").font(.text).foregroundStyle(desk.look.rubric.color) }
            }
            .padding(.horizontal, sheet.left).padding(.top, sheet.top - 12).frame(width: sheet.pages == 2 ? g.size.width / 2 : g.size.width, alignment: .leading)
            BookLine(progress: 1, marks: item.marks.filter { !$0.talk }.map { let a = reader.along($0.section, $0.start); return a...max(a, reader.along($0.section, $0.end)) }, length: g.size.width - sheet.left * 2, now: g.size.width - sheet.left).position(x: g.size.width / 2, y: g.size.height * 0.56)
        }
        .foregroundStyle(desk.look.ink.color)
    }
}
