import Foundation

/// Page turns change only this part of a book. A full save folds it back into item.json.
nonisolated struct Bookmark: Codable {
    let place: Item.Place
    let leaf: Int?
    let progress: Double
    let returnPoint: Item.ReturnPoint?
    let begun, opened, turned, finished: Date?

    init(_ item: Item) {
        place = item.place; leaf = item.leaf; progress = item.progress; returnPoint = item.returnPoint
        begun = item.begun; opened = item.opened; turned = item.turned; finished = item.finished
    }

    static func read(in folder: URL) throws -> Item {
        var item = try JSONDecoder().decode(Item.self, from: Data(contentsOf: folder.appending(path: "item.json")))
        if let b = try? JSONDecoder().decode(Self.self, from: Data(contentsOf: folder.appending(path: "bookmark.json"))) {
            item.place = b.place; item.leaf = b.leaf; item.progress = b.progress; item.returnPoint = b.returnPoint
            item.begun = b.begun; item.opened = b.opened; item.turned = b.turned; item.finished = b.finished
        }
        return item
    }

    static func save(_ item: Item) throws {
        try JSONEncoder().encode(item).write(to: item.folder.appending(path: "item.json"), options: .atomic)
        try? FileManager.default.removeItem(at: item.folder.appending(path: "bookmark.json"))
    }
}

nonisolated extension SectionText {
    static func read(in folder: URL) throws -> [Self] {
        let data: Data
        if let packed = try? Data(contentsOf: folder.appending(path: "text.lzfse")) {
            data = try (packed as NSData).decompressed(using: .lzfse) as Data
        } else {
            data = try Data(contentsOf: folder.appending(path: "text.json"))
        }
        return try JSONDecoder().decode([Self].self, from: data)
    }

    static func save(_ text: [Self], in folder: URL) throws {
        let data = try JSONEncoder().encode(text) as NSData
        try data.compressed(using: .lzfse).write(to: folder.appending(path: "text.lzfse"), options: .atomic)
        try? FileManager.default.removeItem(at: folder.appending(path: "text.json"))
    }
}

/// Cumulative UTF-16 offsets match WebKit, including blank pages and surrogate pairs.
nonisolated struct BookOffsets {
    private var starts = [0]
    var total: Int { starts.last! }

    init(_ text: [SectionText]) {
        for section in text { starts.append(total + section.text.utf16.count) }
    }
    func start(_ section: Int) -> Int { starts[min(section, starts.count - 1)] }
    func fraction(_ section: Int, _ offset: Int) -> Double {
        total > 0 ? Double(start(section) + offset) / Double(total) : 0
    }
    func locate(_ fraction: Double) -> (section: Int, offset: Int, length: Int)? {
        guard starts.count > 1 else { return nil }
        let target = Int(Double(total) * fraction)
        var low = 0, high = starts.count - 1
        while low + 1 < high {
            let mid = (low + high) / 2
            if starts[mid] <= target { low = mid } else { high = mid }
        }
        return (low, target - starts[low], starts[low + 1] - starts[low])
    }
}
