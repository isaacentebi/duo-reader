import AppIntents
import SwiftUI

@main struct FolioApp: App {
    @State private var desk = Desk()
    @State private var library: Library
    @State private var commonplace: Commonplace
    @State private var table: Table
    init() {
        // Give WebKit the time it takes to bring the shelf on screen.
        if UserDefaults.standard.string(forKey: "reading") != nil { WebPages.warm() }
        let l = Library(), c = Commonplace(l)
        _library = State(initialValue: l)
        _commonplace = State(initialValue: c)
        _table = State(initialValue: Table(l, c))
    }
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Folio()
                .environment(desk).environment(library).environment(commonplace).environment(table)
                .tint(desk.look.ink.color)
                .preferredColorScheme(desk.look.night ? .dark : .light)
                .onOpenURL { url in
                    guard url.isFileURL else { return }
                    // A copy another app handed over is ours to clear away. A file opened where it lies belongs to the reader.
                    let file = url.resolvingSymlinksInPath(), ours = file.path.hasPrefix(URL.homeDirectory.resolvingSymlinksInPath().path) && file.deletingLastPathComponent().lastPathComponent.hasSuffix("Inbox")
                    Task { library.arrived = await library.add(file: url); if ours { try? FileManager.default.removeItem(at: url) } }
                }
                #if DEBUG
                // -seed "path or link, path or link" fills the library, for working on the design. -marks 1 marks passages in it.
                .task {
                    for s in (UserDefaults.standard.string(forKey: "seed") ?? "").split(separator: ",").map(String.init) {
                        if s.hasPrefix("/") { await library.add(file: URL(filePath: s)) } else if let url = URL(string: s) { await library.add(link: url) }
                    }
                    let marks = UserDefaults.standard.integer(forKey: "marks")
                    if marks > 0 { await CommonplaceSample.fill(library, commonplace, upTo: marks) }
                }
                #endif
                .onChange(of: phase, initial: true) { if phase == .active { Task { await library.collect() } } else if phase == .background { commonplace.weaveIfNeeded() } }
        }
    }
}

/// "Save to Folio" for Shortcuts, Siri and the Action button.
struct SaveToFolio: AppIntent {
    static let title: LocalizedStringResource = "Save to Folio"
    static let description = IntentDescription("Keeps an article, paper or PDF to read in Folio.")
    @Parameter(title: "Link") var link: URL
    static var parameterSummary: some ParameterSummary { Summary("Save \(\.$link) to Folio") }
    func perform() async throws -> some IntentResult & ProvidesDialog {
        try Inbox.leave(link: link)
        return .result(dialog: "Saved to Folio")
    }
}
