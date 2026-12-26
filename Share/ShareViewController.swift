import SwiftUI
import UniformTypeIdentifiers

/// One tap on Folio in the share sheet: the thing you saved gets its line, and that's all.
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        // iOS brings this up on a sheet of its own.
        view.backgroundColor = UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.153, green: 0.141, blue: 0.129, alpha: 1) : UIColor(red: 0.965, green: 0.949, blue: 0.910, alpha: 1) }
        // The type lives in the app this button came with.
        let app = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        CTFontManagerRegisterFontsForURL(app.appending(path: "Web/Garamond.ttf") as CFURL, .process, nil)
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
        var title: String
        var author = ""
    }

    private func save() async -> Saved? {
        let given = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        // Safari hands over the page itself, which beats fetching it again.
        for p in given where p.hasItemConformingToTypeIdentifier(UTType.propertyList.identifier) {
            if let d = try? await p.loadItem(forTypeIdentifier: UTType.propertyList.identifier) as? NSDictionary,
               let page = (d[NSExtensionJavaScriptPreprocessingResultsKey] as? NSDictionary)?["page"] as? String, (try? Inbox.leave(page: page)) != nil {
                let told = (try? JSONSerialization.jsonObject(with: Data(page.utf8))) as? [String: Any] ?? [:]
                func say(_ key: String) -> String { told[key] as? String ?? "" }
                let by = say("byline").writers
                return Saved(title: say("title").isEmpty ? name(URL(string: say("url"))) : say("title"), author: by.isEmpty ? say("site") : by)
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
    @State private var drawn = 0.0
    @State private var gone = false
    static let done = "Saved to Folio", sorry = "There’s nothing here Folio can read."

    /// The app's ink by day and by night.
    private var ink: Color { scheme == .dark ? Color(red: 0.804, green: 0.769, blue: 0.718) : Color(red: 0.137, green: 0.122, blue: 0.106) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let saved {
                Text(saved.title).font(Font(UIFont.garamond(20))).lineLimit(3)
                if !saved.author.isEmpty { Text(saved.author).font(Font(UIFont.garamond(14))).opacity(0.7).lineLimit(1) }
                Rectangle().fill(ink.opacity(0.25)).frame(height: 4).scaleEffect(x: drawn, anchor: .leading).padding(.top, 8).padding(.bottom, 14)
            }
            Text(saved == nil ? Self.sorry : Self.done).font(Font(UIFont.garamond(17)))
        }
        .foregroundStyle(ink).frame(maxWidth: 320, alignment: .leading).padding(40).opacity(gone ? 0 : 1).frame(maxWidth: .infinity, maxHeight: .infinity).ignoresSafeArea()
        .task {
            withAnimation(.easeInOut(duration: 0.55).delay(0.15)) { drawn = 1 }
            // The line reaches its end, and you feel it.
            try? await Task.sleep(for: .seconds(0.7))
            UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.7)
            try? await Task.sleep(for: .seconds(saved == nil ? 1.2 : 0.6))
            withAnimation(.easeOut(duration: 0.18)) { gone = true }
        }
    }
}
