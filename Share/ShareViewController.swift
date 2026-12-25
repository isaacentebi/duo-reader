import SwiftUI
import UniformTypeIdentifiers

/// One tap on Folio in the share sheet: it saves, says so, and gets out of the way.
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        Task {
            let saved = await save()
            let card = UIHostingController(rootView: Card(saved: saved))
            card.view.backgroundColor = .clear
            addChild(card); card.view.frame = view.bounds; card.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]; view.addSubview(card.view); card.didMove(toParent: self)
            UINotificationFeedbackGenerator().notificationOccurred(saved ? .success : .error)
            try? await Task.sleep(for: .seconds(saved ? 0.9 : 1.8))
            extensionContext?.completeRequest(returningItems: nil)
        }
    }

    private func save() async -> Bool {
        let given = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        var saved = false
        // Safari hands over the page itself, which beats fetching it again.
        for p in given where p.hasItemConformingToTypeIdentifier(UTType.propertyList.identifier) {
            if let d = try? await p.loadItem(forTypeIdentifier: UTType.propertyList.identifier) as? NSDictionary,
               let page = (d[NSExtensionJavaScriptPreprocessingResultsKey] as? NSDictionary)?["page"] as? String, (try? Inbox.leave(page: page)) != nil { return true }
        }
        for p in given {
            for type in [UTType.epub, .pdf] where p.hasItemConformingToTypeIdentifier(type.identifier) {
                if let url = await file(p, type), (try? Inbox.leave(file: url)) != nil { saved = true }
            }
        }
        if saved { return true }
        for p in given where p.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            if let url = try? await p.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL {
                if (try? url.isFileURL ? Inbox.leave(file: url) : Inbox.leave(link: url)) != nil { return true }
            }
        }
        for p in given where p.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            if let s = try? await p.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String,
               let url = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue).firstMatch(in: s, range: NSRange(s.startIndex..., in: s))?.url,
               (try? Inbox.leave(link: url)) != nil { return true }
        }
        return false
    }

    private func file(_ p: NSItemProvider, _ type: UTType) async -> URL? {
        await withCheckedContinuation { done in
            _ = p.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, _ in
                // The file disappears when this returns, so take a copy.
                let keep = url.map { URL.temporaryDirectory.appending(path: $0.lastPathComponent) }
                if let url, let keep { try? FileManager.default.removeItem(at: keep); try? FileManager.default.copyItem(at: url, to: keep) }
                done.resume(returning: keep)
            }
        }
    }
}

private struct Card: View {
    let saved: Bool
    @State private var shown = false
    var body: some View {
        Label(saved ? "Saved to Folio" : "There's nothing here Folio can read", systemImage: saved ? "book.closed" : "exclamationmark.circle")
            .font(.system(size: 17, weight: .medium, design: .serif))
            .foregroundStyle(Color(red: 0.15, green: 0.145, blue: 0.137))
            .padding(.horizontal, 26).padding(.vertical, 18)
            .background(Color(red: 0.88, green: 0.87, blue: 0.84), in: .capsule)
            .shadow(color: .black.opacity(0.18), radius: 24, y: 8)
            .scaleEffect(shown ? 1 : 0.9).opacity(shown ? 1 : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear { withAnimation(.spring(duration: 0.3)) { shown = true } }
    }
}
