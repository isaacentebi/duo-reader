import Foundation

/// Where the share button leaves things for the app to pick up.
nonisolated enum Inbox {
    static let shared = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.isaacentebi.folio")
        ?? URL.applicationSupportDirectory
    static var folder: URL {
        let url = shared.appending(path: "Inbox")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func leave(link: URL) throws {
        try Data(link.absoluteString.utf8).write(to: folder.appending(path: "\(UUID().uuidString).link"), options: .atomic)
    }

    /// `json` is what capture.js returns.
    static func leave(page json: String) throws {
        try Data(json.utf8).write(to: folder.appending(path: "\(UUID().uuidString).page"), options: .atomic)
    }

    static func leave(file: URL) throws {
        let stage = shared.appending(path: UUID().uuidString)
        try FileManager.default.copyItem(at: file, to: stage)
        try FileManager.default.moveItem(at: stage, to: folder.appending(path: "\(UUID().uuidString.prefix(8))-\(file.lastPathComponent)"))
    }
}
