import Foundation
import Security

/// Where the share button leaves links and pages for the app. It's a corner of the keychain both can open, which needs
/// no setup on Apple's side. (Books and PDFs don't come this way: the share sheet opens them in the app directly.)
nonisolated enum Inbox {
    struct Note { var id: String, isLink: Bool, body: String }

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

    /// Takes everything out, oldest first.
    static func empty() -> [Note] {
        var found: CFTypeRef?
        let ask = base.merging([kSecMatchLimit: kSecMatchLimitAll, kSecReturnAttributes: true]) { a, _ in a }
        guard SecItemCopyMatching(ask as CFDictionary, &found) == errSecSuccess, let list = found as? [[CFString: Any]] else { return [] }
        return list.sorted { ($0[kSecAttrCreationDate] as? Date ?? .now) < ($1[kSecAttrCreationDate] as? Date ?? .now) }.compactMap { item in
            guard let id = item[kSecAttrAccount] as? String else { return nil }
            let one = base.merging([kSecAttrAccount: id]) { a, _ in a }
            var body: CFTypeRef?
            SecItemCopyMatching(one.merging([kSecReturnData: true]) { a, _ in a } as CFDictionary, &body)
            // Taking it out before it's brought in means coming back twice can't add it twice.
            guard SecItemDelete(one as CFDictionary) == errSecSuccess, let data = body as? Data else { return nil }
            return Note(id: id, isLink: item[kSecAttrLabel] as? String == "link", body: String(decoding: data, as: UTF8.self))
        }
    }
}
