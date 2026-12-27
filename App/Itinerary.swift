import SwiftUI

extension ReadingGuide {
    var available: Bool { route != nil || writing }
}

extension Reader {
    /// To the page it's on, and for a moment the place itself stands out.
    func visit(_ stop: Guide.Stop) {
        let p = stop.point
        leap { await self.pages.flash(.init(section: p.section, start: p.offset, end: min(p.end, p.offset + (p.heading ? p.title.utf16.count : 160)), text: p.title)) }
    }
}

extension Guide {
    @MainActor private func here(_ reader: Reader) -> Int? {
        let place = reader.item.place
        return stops.lastIndex {
            $0.pace != .skip && $0.point.section == place.section &&
            place.offset < $0.point.end && $0.point.end <= reader.end
        }
    }

    @MainActor func next(in reader: Reader) -> Stop? {
        guard let i = here(reader), let next = stops.dropFirst(i + 1).first(where: { $0.pace != .skip }),
              next.point.section != reader.item.place.section || next.point.offset >= reader.end || next.point.offset < reader.item.place.offset else { return nil }
        return next
    }

    @MainActor func finished(in reader: Reader) -> Bool {
        guard let i = here(reader) else { return false }
        return i == stops.lastIndex { $0.pace != .skip }
    }
}

struct Itinerary: View {
    @Environment(Desk.self) private var desk
    let reader: Reader, close: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Gap.step) {
                Text(reader.guide.route?.claim ?? reader.guide.opening).font(.book(24)).fixedSize(horizontal: false, vertical: true)
                if let route = reader.guide.route {
                    Text(reader.routeTime ?? "").font(.small).foregroundStyle(desk.look.faint.color)
                    ForEach(route.stops) { stop in
                        Button { close(); reader.visit(stop) } label: {
                            HStack(alignment: .firstTextBaseline, spacing: Gap.near) {
                                Text(stop.pace.rawValue.capitalized).font(.ui(14, .medium)).frame(width: 46, alignment: .leading)
                                    .foregroundStyle(stop.pace == .read ? desk.look.rubric.color : desk.look.faint.color)
                                VStack(alignment: .leading, spacing: 3) {
                                    // Why you'd go there, and then where it is.
                                    Text(stop.why).font(.book(20))
                                    Text(stop.point.title + (reader.page(of: stop.point).map { ", page \($0)" } ?? "")).font(.small).foregroundStyle(desk.look.faint.color).lineLimit(1)
                                }
                            }
                            .opacity(stop.pace == .read ? 1 : stop.pace == .skim ? 0.88 : 0.75)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(.rect)
                        }.buttonStyle(Press())
                    }
                    Divider()
                    Text(route.caveat).font(.book(22))
                    Button {
                        close()
                        reader.pageIdea(route.experiment)
                    } label: {
                        VStack(alignment: .leading, spacing: Gap.near) {
                            Text(route.experiment).font(.text)
                            Label("Start an idea", systemImage: "lightbulb").font(.label).foregroundStyle(desk.look.rubric.color)
                        }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }.buttonStyle(Press()).accessibilityHint("Open Ideas")
                } else { Dots() }
            }
            .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Gap.side).padding(.vertical, Gap.step)
        }.defaultScrollAnchor(reader.guide.route?.finished(in: reader) == true ? .bottom : .top, for: .initialOffset)
    }
}
