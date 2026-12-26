import SwiftUI

/// How the page looks: its colour, how large, how bright, and what it's set in.
struct LookPanel: View {
    @Environment(Desk.self) private var desk
    let close: () -> Void
    private static let start = Look()

    var body: some View {
        @Bindable var desk = desk
        VStack(spacing: 0) {
            Head("Text", close: close)
            ScrollView {
                VStack(alignment: .leading, spacing: Gap.step) {
                    HStack(spacing: 10) { ForEach(Look.Stock.allCases, id: \.self) { Swatch(stock: $0) } }
                    group {
                        HStack(spacing: Gap.step) {
                            step("Smaller", "textformat.size.smaller", -1)
                            Slider(value: $desk.look.size, in: 13...34, step: 1).accessibilityLabel("Size").accessibilityValue("\(Int(desk.look.size)) points")
                            step("Larger", "textformat.size.larger", 1)
                        }.frame(height: 48)
                        Rule()
                        HStack(spacing: Gap.step) {
                            face("sun.min")
                            Slider(value: Binding { desk.look.light ?? UIScreen.main.brightness } set: { desk.look.light = $0 }, in: 0.05...1).accessibilityLabel("Brightness")
                            face("sun.max")
                        }.frame(height: 48)
                    }
                    faces
                    group {
                        line("Warmth", desk.look.warmth, 0) { Slider(value: $desk.look.warmth, in: 0...1) }
                        Rule()
                        if desk.look.face.light != nil { line("Weight", desk.look.boldness, Self.start.boldness) { Slider(value: $desk.look.boldness, in: 0...1, step: 0.25) }; Rule() }
                        line("Line spacing", desk.look.lead, Self.start.lead) { Slider(value: $desk.look.lead, in: 1.2...1.9, step: 0.05) }
                        Rule()
                        line("Margins", desk.look.margin, Self.start.margin) { Slider(value: $desk.look.margin, in: 0.5...2.5, step: 0.25) }
                        Rule()
                        Toggle("Even right edge", isOn: $desk.look.justify).font(.text).tint(desk.look.ink.color).frame(height: 48)
                        if desk.look.light != nil { Rule(); Toggle("Follow the iPhone’s brightness", isOn: Binding { desk.look.light == nil } set: { if $0 { desk.look.light = nil } }).font(.text).tint(desk.look.ink.color).frame(height: 48) }
                    }
                }
                .padding(.horizontal, Gap.side).padding(.bottom, Gap.room)
            }
            .scrollBounceBehavior(.basedOnSize).scrollIndicators(.hidden)
        }
        .foregroundStyle(desk.look.ink.color).tint(desk.look.ink.color)
    }

    private func group(@ViewBuilder _ what: () -> some View) -> some View {
        VStack(spacing: 0) { what() }.padding(.horizontal, 16).background(desk.look.well.color, in: .rect(cornerRadius: 18, style: .continuous))
    }
    private func face(_ symbol: String) -> some View { Image(systemName: symbol).font(.system(size: 18)).foregroundStyle(desk.look.faint.color).frame(width: 30) }
    private func step(_ name: String, _ symbol: String, _ by: Double) -> some View {
        Button { let to = min(34, max(13, desk.look.size + by)); if to != desk.look.size { desk.look.size = to; Feel.notch() } } label: { face(symbol).frame(height: 44).contentShape(.rect) }.buttonStyle(Press()).accessibilityLabel(name)
    }
    private func line(_ name: String, _ value: Double, _ home: Double, @ViewBuilder _ what: () -> some View) -> some View {
        HStack(spacing: Gap.step) { Text(name).font(.text).frame(width: 106, alignment: .leading); what() }.frame(height: 48)
    }

    private var faces: some View {
        ScrollViewReader { scroll in
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(Look.Face.allCases, id: \.self) { face in
                        let on = desk.look.face == face
                        Button { if !on { Feel.notch(); desk.look.face = face }; withAnimation(Motion.settle) { scroll.scrollTo(face, anchor: .center) } } label: {
                            VStack(spacing: 3) { Text("Aa").font(face.sample(25)).frame(height: 34); Text(face.rawValue).font(.ui(12)).foregroundStyle(on ? desk.look.ink.color : desk.look.faint.color) }
                                .frame(width: 92, height: 76).background(desk.look.well.color, in: .rect(cornerRadius: 16, style: .continuous)).overlay { Ring(on: on) }
                        }
                        .buttonStyle(Press()).accessibilityLabel(face.rawValue).accessibilityAddTraits(on ? .isSelected : []).id(face)
                    }
                }.padding(.horizontal, Gap.side).padding(.vertical, 2)
            }
            .scrollIndicators(.hidden).padding(.horizontal, -Gap.side).onAppear { scroll.scrollTo(desk.look.face, anchor: .center) }
        }
    }
}

/// Goes round the one you've chosen.
private struct Ring: View {
    @Environment(Desk.self) private var desk
    let on: Bool
    var body: some View { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(on ? desk.look.ink.color : desk.look.ink.color.opacity(0.08), lineWidth: on ? 2 : 0.5).animation(Motion.touch, value: on) }
}

extension Look.Face {
    /// The face in its own letters.
    func sample(_ size: Double) -> Font {
        if let known = Self.samples["\(rawValue) \(size)"] { return known }
        let made = Font(font(size * scale, weight: weight(0.25, night: false)))
        Self.samples["\(rawValue) \(size)"] = made
        return made
    }
    private static var samples: [String: Font] = [:]
}

/// A paper to read on, with two letters standing on it.
private struct Swatch: View {
    @Environment(Desk.self) private var desk
    let stock: Look.Stock
    var body: some View {
        let there = { var l = desk.look; l.stock = stock; return l }(), on = desk.look.stock == stock
        Button { if !on { Feel.notch(); withAnimation(Motion.settle) { desk.look.stock = stock } } } label: {
            VStack(spacing: 6) {
                Text("Aa").font(desk.look.face.sample(23)).foregroundStyle(there.ink.color).frame(maxWidth: .infinity).frame(height: 54).background(there.paper.color, in: .rect(cornerRadius: 16, style: .continuous)).overlay { Ring(on: on) }
                Text(stock.rawValue).font(.ui(12)).foregroundStyle(on ? desk.look.ink.color : desk.look.faint.color)
            }
        }
        .buttonStyle(Press()).accessibilityLabel(stock.rawValue).accessibilityAddTraits(on ? .isSelected : [])
    }
}
