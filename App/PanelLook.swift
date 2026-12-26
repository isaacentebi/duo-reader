import SwiftUI

/// How the page looks: the paper, the size, the light, and one leaf further on, the type.
/// On the open book it has a page to itself and shows everything at once.
struct LookPanel: View {
    @Environment(Desk.self) private var desk
    @Environment(\.dismiss) private var dismiss
    /// The words the little pages are set with. Yours, if there's a book open.
    var words = "The Will to Truth, which is to tempt us to many a hazardous enterprise, the famous Truthfulness of which all philosophers have hitherto spoken with respect, what questions has this Will to Truth not laid before us! What strange, perplexing, questionable questions! It is already a long story; yet it seems as if it were hardly commenced."
    /// True when it lies on a whole page of the open book.
    var page = false
    /// True when there isn't much height: the closed phone on its side. Things stand beside each other instead.
    var low = false
    var close: (() -> Void)?
    @State private var deeper = false

    private static let start = Look()

    var body: some View {
        Group {
            if page {
                VStack(alignment: .leading, spacing: 0) {
                    HStack { Heading("Paper"); Spacer(); Act("Close", quiet: true) { close?() ?? dismiss() } }.padding(.bottom, Gap.near)
                    papers.padding(.bottom, Gap.step)
                    everyday
                    Rule().padding(.top, Gap.step).padding(.bottom, Gap.room)
                    Heading("Type")
                    faces.padding(.bottom, Gap.hair)
                    finer
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Gap.page).padding(.top, 2)
            } else {
                ZStack(alignment: .top) {
                    if deeper {
                        beside {
                            faces.padding(.top, low ? 0 : 2).padding(.bottom, low ? 18 : 24).frame(maxWidth: low ? 258 : .infinity, alignment: .leading).overlay(alignment: .bottomTrailing) { if low { back } }
                            VStack(alignment: .leading, spacing: 0) { finer }
                        }.transition(.offset(x: 60).combined(with: .opacity))
                    } else {
                        beside {
                            VStack(alignment: .leading, spacing: 0) { papers.padding(.bottom, Gap.step); if low { more } }.frame(maxWidth: low ? 258 : .infinity)
                            VStack(alignment: .leading, spacing: 0) { everyday; if !low { more } }
                        }.transition(.offset(x: -60).combined(with: .opacity))
                    }
                }
                .padding(.horizontal, 28).padding(.top, 24).frame(maxWidth: low ? 680 : 520).frame(minHeight: 0, maxHeight: .infinity, alignment: .top).frame(maxWidth: .infinity)
                .presentationDetents([.height(low ? 204 : 314)]).presentationDragIndicator(.visible).presentationBackground { Ground() }.presentationBackgroundInteraction(.enabled)
            }
        }
        .foregroundStyle(desk.look.ink.color)
    }

    private func beside(@ViewBuilder _ two: () -> some View) -> some View {
        let shape = low ? AnyLayout(HStackLayout(alignment: .top, spacing: Gap.wide)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
        return shape { two() }
    }
    private var papers: some View {
        HStack(spacing: page ? Gap.step : low ? Gap.near : 14) { ForEach(Look.Stock.allCases, id: \.self) { stock in LittlePage(stock: stock, words: words, height: page ? 92 : low ? 66 : 74) } }
    }
    private var more: some View {
        line("Type") {
            Button { withAnimation(Motion.settle) { deeper = true } } label: {
                HStack { Text(desk.look.face.rawValue).font(desk.look.face.sample(18)); Spacer(); Text("More").font(.small).foregroundStyle(desk.look.faint.color) }.frame(minHeight: 44).contentShape(.rect)
            }.buttonStyle(Press()).accessibilityLabel("Type: \(desk.look.face.rawValue)")
        }
    }

    @ViewBuilder private var everyday: some View {
        @Bindable var desk = desk
        line("Size", "\(Int(desk.look.size))", home: desk.look.size == Self.start.size ? nil : { desk.look.size = Self.start.size }) {
            // The mark is a letter at the size you're choosing.
            Scale(name: "Size", reading: "\(Int(desk.look.size)) points", value: $desk.look.size, range: 13...34, step: 1, home: Self.start.size, clear: 13) {
                Text("a").font(desk.look.face.sample(desk.look.size)).fixedSize().offset(y: -desk.look.size * 0.08)
            }
        }
        line("Light", desk.look.light.map { "\(Int(($0 * 100).rounded()))%" } ?? "Auto", home: desk.look.light == nil ? nil : { desk.look.light = nil }) {
            Scale("Light", reading: desk.look.light.map { "\(Int(($0 * 100).rounded()))%" } ?? "Follows the iPhone", value: Binding { desk.look.light ?? UIScreen.main.brightness } set: { desk.look.light = $0 }, in: 0.05...1, step: 0.05)
                .opacity(desk.look.light == nil ? 0.55 : 1)
        }
        line("Warmth", desk.look.warmth < 0.01 ? "None" : "\(Int((desk.look.warmth * 100).rounded()))%", home: desk.look.warmth < 0.01 ? nil : { desk.look.warmth = 0 }) {
            Scale("Warmth", reading: "\(Int((desk.look.warmth * 100).rounded()))%", value: $desk.look.warmth, in: 0...1, step: 0.1, home: 0)
        }
    }

    private var faces: some View {
        Wrapped(spacing: Gap.room) { ForEach(Look.Face.allCases, id: \.self) { face in Choice(words: face.rawValue, on: desk.look.face == face, font: face.sample(18)) { desk.look.face = face } } }
    }
    @ViewBuilder private var finer: some View {
        @Bindable var desk = desk
        let start = Self.start
        line("Weight", Self.weights[Int((desk.look.boldness * 4).rounded())], home: abs(desk.look.boldness - start.boldness) < 0.01 ? nil : { desk.look.boldness = start.boldness }) {
            Scale("Weight", reading: Self.weights[Int((desk.look.boldness * 4).rounded())], value: $desk.look.boldness, in: 0...1, step: 0.25, home: start.boldness)
        }
        line("Spacing", desk.look.lead.formatted(.number.precision(.fractionLength(2))), home: abs(desk.look.lead - start.lead) < 0.01 ? nil : { desk.look.lead = start.lead }) {
            Scale("Space between lines", reading: desk.look.lead.formatted(.number.precision(.fractionLength(2))), value: $desk.look.lead, in: 1.2...1.9, step: 0.05, home: start.lead)
        }
        line("Margins", "\(Int((desk.look.margin * 100).rounded()))%", home: abs(desk.look.margin - start.margin) < 0.01 ? nil : { desk.look.margin = start.margin }) {
            Scale("Margins", reading: "\(Int((desk.look.margin * 100).rounded()))%", value: $desk.look.margin, in: 0.5...2.5, step: 0.25, home: start.margin)
        }
        line("Lines") {
            HStack(spacing: Gap.room) {
                Choice(words: "Justified", on: desk.look.justify) { desk.look.justify = true }
                Choice(words: "Natural", on: !desk.look.justify) { desk.look.justify = false }
                Spacer(minLength: 0)
                // Just where "More" was, so going in and out again is one spot under the thumb.
                if deeper, !low { back }
            }
        }
    }
    private var back: some View { Act("Back", quiet: true) { withAnimation(Motion.settle) { deeper = false } } }
    private static let weights = ["Light", "Regular", "Medium", "Strong", "Heavy"]

    /// A label, what it's about, and how it reads. Touch the reading to go back to where it started.
    private func line(_ name: String, _ reading: String? = nil, home: (() -> Void)? = nil, @ViewBuilder _ what: () -> some View) -> some View {
        HStack(alignment: .top, spacing: Gap.step) {
            Heading(name).fixedSize().frame(width: 80, height: 44, alignment: .leading)
            what()
            if let reading {
                Button { home?(); Feel.mark() } label: {
                    HStack(spacing: 5) {
                        Text(reading).contentTransition(.numericText()).foregroundStyle(home == nil ? desk.look.faint.color : desk.look.ink.color)
                        if home != nil { Image(systemName: "arrow.uturn.backward").font(.system(size: 11, weight: .medium)).foregroundStyle(desk.look.faint.color).transition(.opacity) }
                    }
                    .font(.small).monospacedDigit().lineLimit(1).fixedSize().frame(width: 72, height: 44, alignment: .leading).contentShape(.rect)
                }
                .buttonStyle(Press()).disabled(home == nil).animation(Motion.touch, value: home == nil).accessibilityLabel(home == nil ? "\(name): \(reading)" : "\(name): \(reading). Go back to the original")
            }
        }
    }
}

extension Look.Face {
    /// The face in its own letters.
    func sample(_ size: Double) -> Font { self == .newYork ? .system(size: size * scale, design: .serif) : .custom(name, size: size * scale) }
}

/// A paper to choose, shown as a page of your book printed on it.
private struct LittlePage: View {
    @Environment(Desk.self) private var desk
    let stock: Look.Stock, words: String, height: Double
    var body: some View {
        let there = { var l = desk.look; l.stock = stock; return l }(), on = desk.look.stock == stock
        Button { if !on { Feel.notch(); withAnimation(Motion.settle) { desk.look.stock = stock } } } label: {
            VStack(spacing: 6) {
                Canvas { ctx, size in
                    let how = NSMutableParagraphStyle()
                    let line = 6.0
                    var small = there
                    small.size = 4.5
                    how.hyphenationFactor = 1; how.minimumLineHeight = line; how.maximumLineHeight = line
                    let set = NSAttributedString(string: words, attributes: [.font: small.type(), .foregroundColor: UIColor(there.ink.color), .paragraphStyle: how])
                    // Whole lines only, with a page's margins: a little more at the foot than at the head.
                    let page = CGRect(x: 8, y: 9, width: size.width - 15, height: ((size.height - 20) / line).rounded(.down) * line)
                    ctx.clip(to: Path(page.insetBy(dx: -2, dy: 0)))
                    ctx.withCGContext { cg in
                        UIGraphicsPushContext(cg)
                        set.draw(with: CGRect(x: page.minX, y: page.minY, width: page.width, height: 1000), options: .usesLineFragmentOrigin, context: nil)
                        UIGraphicsPopContext()
                    }
                }
                .frame(height: height)
                .background(there.paper.color, ignoresSafeAreaEdges: [])
                .overlay { Rectangle().strokeBorder(on ? desk.look.ink.color : desk.look.hair.mix(desk.look.ink, 0.12).color, lineWidth: on ? 1.5 : 0.5) }
                Text(stock.rawValue).font(.fine).foregroundStyle(on ? desk.look.ink.color : desk.look.faint.color)
            }
        }
        .buttonStyle(Press()).accessibilityLabel("\(stock.rawValue) paper").accessibilityAddTraits(on ? .isSelected : [])
    }
}
