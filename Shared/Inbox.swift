import Foundation
import Security

/// Where the share button leaves links and pages for the app. It's a corner of the keychain both can open, which needs
/// no setup on Apple's side. (Books and PDFs don't come this way: the share sheet opens them in the app directly.)
nonisolated enum Inbox {
    struct Note { var id: String, isLink: Bool, body: String, left: Date }

    private static let base: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword, kSecAttrService: "folio-inbox",
        kSecAttrAccessGroup: Bundle.main.object(forInfoDictionaryKey: "SharedKeychain") as! String,
    ]

    static func leave(link: URL) throws { try leave(link.absoluteString, "link") }
    /// `json` is what capture.js returns.
    static func leave(page json: String) throws { try leave(json, "page") }

    private static func leave(_ body: String, _ kind: String) throws {
        let item = base.merging([kSecAttrAccount: UUID().uuidString, kSecAttrLabel: kind, kSecValueData: Data(body.utf8), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlock]) { a, _ in a }
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }

    /// Everything waiting, oldest first.
    static func all() -> [Note] {
        var found: CFTypeRef?
        let ask = base.merging([kSecMatchLimit: kSecMatchLimitAll, kSecReturnAttributes: true]) { a, _ in a }
        guard SecItemCopyMatching(ask as CFDictionary, &found) == errSecSuccess, let list = found as? [[CFString: Any]] else { return [] }
        return list.sorted { ($0[kSecAttrCreationDate] as? Date ?? .now) < ($1[kSecAttrCreationDate] as? Date ?? .now) }.compactMap { item in
            guard let id = item[kSecAttrAccount] as? String else { return nil }
            var body: CFTypeRef?
            SecItemCopyMatching(base.merging([kSecAttrAccount: id, kSecReturnData: true]) { a, _ in a } as CFDictionary, &body)
            return (body as? Data).map { Note(id: id, isLink: item[kSecAttrLabel] as? String == "link", body: String(decoding: $0, as: UTF8.self), left: item[kSecAttrCreationDate] as? Date ?? .distantPast) }
        }
    }
    /// It's on the shelf, or you don't want it any more.
    static func done(_ id: String) { SecItemDelete(base.merging([kSecAttrAccount: id]) { a, _ in a } as CFDictionary) }
}
