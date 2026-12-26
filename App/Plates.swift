import SwiftUI

/// The title page, seen once, the first time a book is opened.
struct TitlePlate: View {
    @Environment(Desk.self) private var desk
    let item: Item, spread: Bool
    var body: some View {
        HStack(spacing: 0) {
            // A book without a cover opens on a blank page, as books do.
            if spread { ZStack { if item.printed { Cover(item: item).frame(maxWidth: 270, maxHeight: 405) } }.frame(maxWidth: .infinity, maxHeight: .infinity) }
            VStack(spacing: 0) {
                Spacer().frame(maxHeight: 150)
                Text(item.author).font(.book(18, italic: true))
                Text(item.title).font(.display).multilineTextAlignment(.center).lineSpacing(2).minimumScaleFactor(0.6).padding(.top, 18)
                Text("⁂").font(.book(18)).foregroundStyle(desk.look.faint.color).padding(.top, 30)
                Spacer()
                Text(item.added.formatted(.dateTime.year())).font(.fine).foregroundStyle(desk.look.faint.color).opacity(0)
            }
            .padding(.horizontal, 48).padding(.vertical, 60).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .foregroundStyle(desk.look.ink.color)
    }
}

/// The last page. It lets the ending land.
struct EndPlate: View {
    @Environment(Desk.self) private var desk
    let item: Item, spread: Bool
    var body: some View {
        HStack(spacing: 0) {
        if spread { Color.clear }
        VStack(spacing: 7) {
            Text("⁂").font(.book(20)).padding(.bottom, 22)
            Text(item.title).font(.heading).multilineTextAlignment(.center)
            if !item.byline.isEmpty { Text(item.byline).font(.book(18, italic: true)) }
            VStack(spacing: 4) {
                if let begun = item.begun { Text("Begun \(begun.formatted(date: .long, time: .omitted))") }
                if let done = item.finished { Text("Finished \(done.formatted(date: .long, time: .omitted))") }
                let kept = item.marks.count
                if kept > 0 { Text(kept == 1 ? "One passage kept" : "\(kept) passages kept") }
            }
            .font(.fine).foregroundStyle(desk.look.faint.color).padding(.top, 26)
        }
        .foregroundStyle(desk.look.ink.color).padding(48).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
