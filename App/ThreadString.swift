import CoreGraphics

/// The shape of a thread: one string through the passages, in order, tying one book's line to another's. It runs through a
/// line the way a needle does, down one side and up the other, and turns round where it has to come back.
nonisolated struct ThreadString {
    struct Knot { let id: String, row: Int; var at: CGPoint }
    private(set) var knots: [Knot] = []
    private var bends: [(from: CGPoint, a: CGPoint, b: CGPoint, to: CGPoint)] = []

    /// Which order to lay the books in, so that the string goes as straight as it can. The first one it touches wins a tie.
    static func order(_ books: [String]) -> [String] {
        let all = books.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        guard (3...6).contains(all.count) else { return all }
        func cost(_ rows: [String]) -> Int {
            let r = books.map { rows.firstIndex(of: $0)! }, steps = zip(r, r.dropFirst()).map { $1 - $0 }.filter { $0 != 0 }
            return steps.reduce(0) { $0 + abs($1) } * 2 + zip(steps, steps.dropFirst()).count { $0 * $1 < 0 } + r[0]
        }
        func ways(_ rest: [String]) -> [[String]] { rest.count < 2 ? [rest] : rest.indices.flatMap { i in ways(rest.enumerated().filter { $0.offset != i }.map(\.element)).map { [rest[i]] + $0 } } }
        return ways(all).map { ($0, cost($0)) }.reduce((all, cost(all))) { $1.1 < $0.1 ? $1 : $0 }.0
    }

    /// `points` are the passages in the order they're read: which line each is on, and how far along. `lines` is how long each
    /// line is, `pitch` how far apart they lie, and `apart` how close two knots may come before they'd be one.
    init(_ points: [(id: String, row: Int, x: Double)], lines: [Double], pitch: Double, apart: Double) {
        var x = points.map(\.x)
        // Two passages a page apart in a long book are still two.
        for r in lines.indices {
            let here = points.indices.filter { points[$0].row == r }.sorted { points[$0].x < points[$1].x }
            guard here.count > 1 else { continue }
            for (a, b) in zip(here, here.dropFirst()) where x[b] < x[a] + apart { let push = x[a] + apart - x[b]; x[a] -= push / 2; x[b] += push / 2 }
            for (a, b) in zip(here, here.dropFirst()) { x[b] = max(x[b], x[a] + apart) }
            let over = max(0, x[here.last!] - max(lines[r], Double(here.count - 1) * apart)), under = min(0, x[here[0]] - over)
            for i in here { x[i] -= over + under }
        }
        knots = points.indices.map { Knot(id: points[$0].id, row: points[$0].row, at: CGPoint(x: x[$0], y: Double(points[$0].row) * pitch)) }
        guard knots.count > 1 else { return }

        // Which way it comes out of each step: down is 1, up is -1. Along one line it goes under or over, whichever lets it
        // carry on the way it was going.
        let steps = zip(knots, knots.dropFirst()).map { ($1.row - $0.row).signum() }
        let first = steps.first { $0 != 0 } ?? 1
        var heading = steps[0] == 0 && !steps.prefix(while: { $0 == 0 }).count.isMultiple(of: 2) ? -first : first
        let begun = heading, ways = steps.map { step in heading = step == 0 ? -heading : step; return heading }

        // How it lies as it passes each knot: straight through the line; round, where it turns back; or, coming up from under
        // the line with further down to go, on over the top in a curl.
        let lie = knots.indices.map { k -> CGVector in
            guard k > 0 else { return CGVector(dx: 0, dy: begun) }
            guard k < steps.count, steps[k] != 0, steps[k] != ways[k - 1] else { return CGVector(dx: 0, dy: ways[k - 1]) }
            let across = knots[k + 1].at.x - (steps[k - 1] == 0 ? knots[k].at.x : knots[k - 1].at.x), side = across < 0 ? -1.0 : 1
            return steps[k - 1] == 0 ? CGVector(dx: side * 0.45, dy: Double(ways[k - 1]) * 0.9) : CGVector(dx: side, dy: 0)
        }
        for i in steps.indices {
            let from = knots[i].at, to = knots[i + 1].at, along = abs(to.x - from.x), rise = abs(to.y - from.y)
            func reach(_ v: CGVector) -> Double {
                if rise == 0 { return min(max(apart * 1.3, along * 0.6), pitch * 0.5) }
                return v.dy == 0 ? min(max(along * 0.4, apart), pitch * 0.55) : v.dx != 0 ? apart * 2.6 : rise * 0.46
            }
            let (a, b) = (lie[i], lie[i + 1]), (out, back) = (reach(a), reach(b))
            bends.append((from, CGPoint(x: from.x + a.dx * out, y: from.y + a.dy * out), CGPoint(x: to.x - b.dx * back, y: to.y - b.dy * back), to))
        }
    }

    var path: CGPath {
        let p = CGMutablePath()
        for (i, b) in bends.enumerated() { if i == 0 { p.move(to: b.from) }; p.addCurve(to: b.to, control1: b.a, control2: b.b) }
        return p
    }
    /// How far along the string each knot is, 0 to 1.
    var reached: [Double] {
        var far = 0.0, out = [0.0]
        for b in bends {
            var last = b.from
            for k in 1...24 {
                let t = Double(k) / 24, u = 1 - t
                func mix(_ v: KeyPath<CGPoint, CGFloat>) -> Double { u * u * u * b.from[keyPath: v] + 3 * u * u * t * b.a[keyPath: v] + 3 * u * t * t * b.b[keyPath: v] + t * t * t * b.to[keyPath: v] }
                let now = CGPoint(x: mix(\.x), y: mix(\.y))
                far += hypot(now.x - last.x, now.y - last.y); last = now
            }
            out.append(far)
        }
        return out.map { far > 0 ? $0 / far : 0 }
    }
}
