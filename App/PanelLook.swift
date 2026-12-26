import SwiftUI

/// How the page looks: the paper, the size, the light, and one leaf further on, the type.
/// On the open book it has a page to itself and shows everything at once.
struct LookPanel: View {
    @Environment(Desk.self) private var desk
    @Environment(\.dismiss) private var dismiss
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
                    HStack { Heading("Page"); Spacer(); Act("Close", quiet: true) { close?() ?? dismiss() } }.padding(.bottom, Gap.near)
                    papers.padding(.bottom, Gap.step)
                    everyday
                    Rule().padding(.top, Gap.step).padding(.bottom, Gap.room)
                    Heading("Type")
                    faces.padding(.bottom, Gap.hair)
                    finer
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 40).padding(.top, 2)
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
                .padding(.horizontal, 35).padding(.top, 20).frame(maxWidth: low ? 680 : 520).frame(minHeight: 0, maxHeight: .infinity, alignment: .top).frame(maxWidth: .infinity)
            }
        }
        .foregroundStyle(desk.look.ink.color)
    }

    private func beside(@ViewBuilder _ two: () -> some View) -> some View {
        let shape = low ? AnyLayout(HStackLayout(alignment: .top, spacing: Gap.wide)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
        return shape { two() }
    }
    private var papers: some View {
        HStack(spacing: page ? Gap.step : low ? Gap.near : 14) { ForEach(Look.Stock.allCases, id: \.self) { stock in Swatch(stock: stock) } }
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
        // One line of names, each in its own letters, that runs on under your finger.
        ScrollViewReader { scroll in
            ScrollView(.horizontal) {
                HStack(spacing: Gap.room) { ForEach(Look.Face.allCases, id: \.self) { face in Choice(words: face.rawValue, on: desk.look.face == face, font: face.sample(22)) { desk.look.face = face; withAnimation(Motion.settle) { scroll.scrollTo(face, anchor: .center) } }.id(face) } }.padding(.horizontal, page ? 40 : 35)
            }
            .scrollIndicators(.hidden).padding(.horizontal, page ? -40 : -35).onAppear { scroll.scrollTo(desk.look.face, anchor: .center) }
        }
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
    func sample(_ size: Double) -> Font { Font(font(size * scale, weight: weight(0.25, night: false))) }
}

/// A colour to read on, with a letter standing on it. The one you're on can't be told from the ground, because it is the ground.
private struct Swatch: View {
    @Environment(Desk.self) private var desk
    let stock: Look.Stock
    var body: some View {
        let there = { var l = desk.look; l.stock = stock; return l }(), on = desk.look.stock == stock
        Button { if !on { Feel.notch(); withAnimation(Motion.settle) { desk.look.stock = stock } } } label: {
            VStack(spacing: 7) {
                Text("a").font(desk.look.face.sample(26)).foregroundStyle(there.ink.color).frame(maxWidth: .infinity).frame(height: 56).background(there.paper.color)
                Text(stock.rawValue).font(.fine).foregroundStyle(on ? desk.look.ink.color : desk.look.faint.color)
            }
        }
        .buttonStyle(Press()).accessibilityLabel(stock.rawValue).accessibilityAddTraits(on ? .isSelected : [])
    }
}
