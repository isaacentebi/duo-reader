import SwiftUI
import UniformTypeIdentifiers

/// One tap on Folio in the share sheet: the thing you saved gets its cover, and that's all.
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        // iOS brings this up on a sheet of its own, so the sheet is a page of the book.
        view.backgroundColor = UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.207, green: 0.191, blue: 0.175, alpha: 1) : UIColor(red: 0.977, green: 0.967, blue: 0.941, alpha: 1) }
        // The type lives in the app this button came with.
        let app = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        for file in ["Garamond", "Garamond-Italic"] { CTFontManagerRegisterFontsForURL(app.appending(path: "Web/\(file).ttf") as CFURL, .process, nil) }
        Task {
            let saved = await save()
            let card = UIHostingController(rootView: Card(saved: saved))
            card.view.backgroundColor = .clear
            addChild(card); card.view.frame = view.bounds; card.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]; view.addSubview(card.view); card.didMove(toParent: self)
            UIAccessibility.post(notification: .announcement, argument: saved == nil ? Card.sorry : Card.done)
            try? await Task.sleep(for: .seconds(saved == nil ? 2.2 : 1.6))
            extensionContext?.completeRequest(returningItems: nil)
        }
    }

    struct Saved {
        var author = ""
        var title: String
        var source = ""
        var paper = false
    }

    private func save() async -> Saved? {
        let given = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        // Safari hands over the page itself, which beats fetching it again.
        for p in given where p.hasItemConformingToTypeIdentifier(UTType.propertyList.identifier) {
            if let d = try? await p.loadItem(forTypeIdentifier: UTType.propertyList.identifier) as? NSDictionary,
               let page = (d[NSExtensionJavaScriptPreprocessingResultsKey] as? NSDictionary)?["page"] as? String, (try? Inbox.leave(page: page)) != nil {
                let told = (try? JSONSerialization.jsonObject(with: Data(page.utf8))) as? [String: Any] ?? [:]
                func say(_ key: String) -> String { told[key] as? String ?? "" }
                let site = say("site"), by = Jacket.names(say("byline"))
                return Saved(author: by, title: say("title").isEmpty ? name(URL(string: say("url"))) : say("title"), source: site == by ? "" : site, paper: told["paper"] as? Bool ?? false)
            }
        }
        for p in given where p.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            if let url = try? await p.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL {
                if !url.isFileURL, (try? Inbox.leave(link: url)) != nil { return Saved(title: name(url)) }
            }
        }
        for p in given where p.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            if let s = try? await p.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String,
               let url = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue).firstMatch(in: s, range: NSRange(s.startIndex..., in: s))?.url,
               (try? Inbox.leave(link: url)) != nil { return Saved(title: name(url)) }
        }
        return nil
    }
    private func name(_ url: URL?) -> String { (url?.host() ?? "").replacing(/^(www|m)\./, with: "") }
}

private struct Card: View {
    @Environment(\.colorScheme) private var scheme
    let saved: ShareViewController.Saved?
    @State private var ruled = 0.0
    @State private var gone = false
    static let done = "Saved to Folio", sorry = "There’s nothing here Folio can read."

    /// The app's paper by day and by night.
    private var night: Bool { scheme == .dark }
    private var leaf: Color { night ? Color(red: 0.207, green: 0.191, blue: 0.175) : Color(red: 0.977, green: 0.967, blue: 0.941) }
    private var ink: Color { night ? Color(red: 0.804, green: 0.769, blue: 0.718) : Color(red: 0.137, green: 0.122, blue: 0.106) }
    private var stock: Color { night ? Color(red: 0.237, green: 0.22, blue: 0.2) : Color(red: 0.866, green: 0.85, blue: 0.813) }

    var body: some View {
        VStack(spacing: 24) {
            if let saved {
                let solid = saved.paper && !night, face = solid ? leaf : ink
                Jacket(author: saved.author, title: saved.title, source: saved.source, ground: solid ? ink : stock, ink: face, line: face.opacity(0.42), ruled: ruled)
                    .overlay { Rectangle().strokeBorder(ink.opacity(0.2), lineWidth: 0.5) }.frame(width: 208)
            }
            Text(saved == nil ? Self.sorry : Self.done).font(Font(UIFont.garamond(22, italic: true))).foregroundStyle(ink).multilineTextAlignment(.center)
        }
        .padding(34).offset(y: -20).opacity(gone ? 0 : 1).frame(maxWidth: .infinity, maxHeight: .infinity).ignoresSafeArea()
        .task {
            withAnimation(.easeInOut(duration: 0.62).delay(0.2)) { ruled = 8 }
            // The last rule goes down, and you feel it.
            try? await Task.sleep(for: .seconds(0.78))
            UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.7)
            try? await Task.sleep(for: .seconds(saved == nil ? 1.2 : 0.6))
            withAnimation(.easeOut(duration: 0.18)) { gone = true }
        }
    }
}
