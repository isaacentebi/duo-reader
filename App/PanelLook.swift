import SwiftUI

/// How the page looks: its colour, how large, how bright, and what it's set in.
struct LookPanel: View {
    @Environment(Desk.self) private var desk
    /// The pages are the authors' own. How they're set isn't yours to change, only the paper they're on and the light.
    let original: Bool
    let close: () -> Void

    var body: some View {
        @Bindable var desk = desk
        VStack(spacing: 0) {
            Head(original ? "Page" : "Text", close: close)
            ScrollView {
                VStack(alignment: .leading, spacing: Gap.step) {
                    HStack(spacing: 10) { ForEach(Look.Stock.allCases, id: \.self) { Swatch(stock: $0) } }
                    // The shape of the page, all in one place, and in sight on the closed phone too.
                    if !original { group {
                        HStack(spacing: Gap.step) {
                            step("Smaller", "textformat.size.smaller", -1)
                            Slider(value: $desk.look.size, in: 13...34, step: 1).accessibilityLabel("Size").accessibilityValue("\(Int(desk.readingLook.size)) points")
                            step("Larger", "textformat.size.larger", 1)
                        }.frame(height: 48)
                        Rule()
                        Steps(name: "Line spacing", steps: Look.leads, at: $desk.look.lead) { Lines(gap: 2.2 + Double($0) * 1.15) }
                        Rule()
                        Steps(name: "Margins", steps: Look.margins, at: $desk.look.margin) { Page(side: 2.5 + Double($0) * 2.6) }
                    }
                    faces }
                    group {
                        HStack(spacing: Gap.step) {
                            face("sun.min")
                            Slider(value: Binding { desk.look.light ?? UIScreen.main.brightness } set: { desk.look.light = $0 }, in: 0.05...1).accessibilityLabel("Brightness")
                            face("sun.max")
                        }.frame(height: 48)
                        Rule()
                        line("Warmth") { Slider(value: $desk.look.warmth, in: 0...1) }
                        if !original { Rule()
                        if desk.look.face.light != nil { line("Weight") { Slider(value: $desk.look.boldness, in: 0...1, step: 0.25) }; Rule() }
                        Toggle("Even right edge", isOn: $desk.look.justify).font(.text).tint(desk.look.ink.color).frame(height: 48) }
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
    private func line(_ name: String, @ViewBuilder _ what: () -> some View) -> some View {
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

/// A few ways to set something, each drawn as it will look. The one with a point under it is best for most eyes.
private struct Steps<Drawing: View>: View {
    @Environment(Desk.self) private var desk
    let name: String, steps: [Double]
    @Binding var at: Double
    @ViewBuilder let drawing: (Int) -> Drawing
    var body: some View {
        let now = steps.indices.min { abs(steps[$0] - at) < abs(steps[$1] - at) }
        HStack(spacing: 0) {
            Text(name).font(.text).frame(width: 106, alignment: .leading)
            ForEach(steps.indices, id: \.self) { n in
                Button { if now != n { Feel.notch(); at = steps[n] } } label: {
                    drawing(n).foregroundStyle(now == n ? desk.look.ink.color : desk.look.faint.color.opacity(0.75)).frame(maxWidth: .infinity).frame(height: 36)
                        .background { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(desk.look.sheet.color).shadow(color: .black.opacity(0.12), radius: 3, y: 1).opacity(now == n ? 1 : 0) }
                        .overlay(alignment: .bottom) { Circle().fill(desk.look.ink.color).frame(width: 3.5, height: 3.5).offset(y: 5.5).opacity(n == steps.count / 2 ? 0.55 : 0) }
                        .frame(height: 52).contentShape(.rect)
                }
                .buttonStyle(Press()).accessibilityLabel("\(name), \(n + 1) of \(steps.count)\(n == steps.count / 2 ? ", best for most" : "")").accessibilityAddTraits(now == n ? .isSelected : [])
            }
        }
        .animation(Motion.touch, value: now)
    }
}
private struct Lines: View {
    let gap: Double
    var body: some View { VStack(spacing: gap) { ForEach(0..<4, id: \.self) { _ in Capsule().frame(width: 20, height: 1.5) } } }
}
private struct Page: View {
    let side: Double
    var body: some View { VStack(spacing: 2.5) { ForEach(0..<4, id: \.self) { _ in Capsule().frame(height: 1.5) } }.padding(.horizontal, side).frame(width: 20, height: 25).overlay { RoundedRectangle(cornerRadius: 3).strokeBorder(lineWidth: 1.2) } }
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
