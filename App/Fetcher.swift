import SwiftUI
import Synchronization
import WebKit

/// What capture.js found on a page.
nonisolated struct Capture: Codable {
    var url: String
    var title, byline, site, date, lang, html: String?
    var paper, extract, partial: Bool?
    /// How many of its pictures aren't really there, from none (0) to all of them (1).
    var lost: Double?
    /// The site says there's nothing at this address.
    var missing: Bool?
    var images: [String]?
}

/// Brings in something big. iOS carries on with it when Folio isn't on the screen.
nonisolated final class Haul: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    static let shared = Haul()
    private struct Load { let done: CheckedContinuation<(URL, URLResponse), Error>, tell: (@Sendable (String) -> Void)?; var file: URL? }
    private let loads = Mutex([Int: Load]())
    private var session: URLSession!
    private override init() {
        super.init()
        let how = URLSessionConfiguration.background(withIdentifier: "folio.haul")
        how.isDiscretionary = false
        session = URLSession(configuration: how, delegate: self, delegateQueue: nil)
    }

    func fetch(_ request: URLRequest) async throws -> (URL, URLResponse) {
        // Whatever was on its way when Folio was last closed for good has nobody waiting for it.
        for old in await session.allTasks where loads.withLock({ $0[old.taskIdentifier] == nil }) { old.cancel() }
        let task = session.downloadTask(with: request), tell = Library.teller
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { done in
                loads.withLock { $0[task.taskIdentifier] = Load(done: done, tell: tell) }
                task.resume()
            }
        } onCancel: { task.cancel() }
    }
    func urlSession(_: URLSession, downloadTask task: URLSessionDownloadTask, didWriteData _: Int64, totalBytesWritten so: Int64, totalBytesExpectedToWrite all: Int64) {
        guard all > 8_000_000 else { return }
        loads.withLock { $0[task.taskIdentifier]?.tell }?("Downloading, \(so * 100 / all)% of \(all / 1_000_000) MB")
    }
    func urlSession(_: URLSession, downloadTask task: URLSessionDownloadTask, didFinishDownloadingTo file: URL) {
        let kept = URL.temporaryDirectory.appending(path: UUID().uuidString)
        guard (try? FileManager.default.moveItem(at: file, to: kept)) != nil else { return }
        loads.withLock { $0[task.taskIdentifier]?.file = kept }
    }
    func urlSession(_: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let load = loads.withLock({ $0.removeValue(forKey: task.taskIdentifier) }) else { return }
        if let file = load.file, let response = task.response { load.done.resume(returning: (file, response)) } else { load.done.resume(throwing: error ?? URLError(.cannotCreateFile)) }
    }
}

/// Turns a link into something to read.
enum Fetcher {
    struct Problem: LocalizedError { var errorDescription: String? { "There was no article to read on that page." } }

    /// What went wrong, in one plain sentence.
    static func words(for error: Error, _ link: URL?) -> String {
        let site = link?.site ?? "that address"
        guard let e = error as? URLError else { return (error as? LocalizedError)?.errorDescription ?? "Folio couldn’t read this one." }
        return switch e.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed: "You’re offline, so \(site) will have to wait."
        case .cannotFindHost, .dnsLookupFailed, .badURL, .unsupportedURL: "There’s no page at \(site)."
        case .fileDoesNotExist: "That page isn’t on \(site) any more."
        case .timedOut: "\(site) took too long to answer."
        default: "Folio couldn’t reach \(site)."
        }
    }

    nonisolated static func arxivID(_ url: URL) -> String? {
        guard let host = url.host(), host.hasSuffix("arxiv.org") else { return nil }
        return url.path().firstMatch(of: /\/(?:abs|pdf|html)\/([a-z\-.]*\/?\d[\d.]*\d(?:v\d+)?)/).map { String($0.1) }
    }

    static func item(from url: URL) async throws -> Item {
        if let id = arxivID(url) { return try await arxiv(id) }
        if let book = Finds.file(url) {
            let file = try await Finds.fetch(book)
            defer { try? FileManager.default.removeItem(at: file) }
            var item = try await Library.book(file)
            item.link = url
            return item
        }
        // A PDF can be very big. It keeps coming while you're somewhere else, and says how far it is.
        let (file, response) = url.pathExtension.lowercased() == "pdf" ? try await Haul.shared.fetch(request(url)) : try await URLSession.shared.download(for: request(url))
        if let code = (response as? HTTPURLResponse)?.statusCode, code == 404 || code == 410 { throw URLError(.fileDoesNotExist) }
        switch response.mimeType {
        case "application/pdf": return try await pdf(file, link: url, name: response.suggestedFilename)
        case "application/epub+zip": return try await Library.book(file)
        default: return try await article(await capture(url))
        }
    }

    nonisolated static func request(_ url: URL) -> URLRequest {
        var r = URLRequest(url: url)
        r.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/27.1 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        return r
    }

    private static func pdf(_ file: URL, link: URL, name: String?, title: String? = nil, author: String = "") async throws -> Item {
        // What the file is called only matters if it doesn't say its own title.
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString), named = folder.appending(path: (name ?? "Document.pdf").replacing("/", with: "-"))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.moveItem(at: file, to: named)
        return try await Library.pdf(named, title: title, author: author, link: link)
    }

    /// arXiv publishes most papers as real web text, which reflows beautifully. Older ones fall back to the PDF, and so do those
    /// that lost their figures on the way to the web.
    private static func arxiv(_ id: String) async throws -> Item {
        let abs = URL(string: "https://arxiv.org/abs/\(id)")!
        // Its title and its writers are known better there than from the page, where they come with thanks, footnotes and logos.
        async let told = card(id)
        for source in ["https://arxiv.org/html/\(id)", "https://ar5iv.labs.arxiv.org/html/\(id)"] {
            let url = URL(string: source)!
            guard let (_, r) = try? await URLSession.shared.data(for: request(url)), (r as? HTTPURLResponse)?.statusCode == 200, r.url?.path().contains("html") == true,
                  var page = try? await capture(url), page.paper == true, page.lost ?? 0 < 0.3 else { continue }
            page.url = abs.absoluteString; page.site = "arXiv"
            if let known = await told { page.title = known.title; page.byline = known.author }
            let item = try await article(page)
            await Original.complete(item)
            return item
        }
        let (file, _) = try await URLSession.shared.download(for: request(URL(string: "https://arxiv.org/pdf/\(id)")!))
        let known = await told
        return try await pdf(file, link: abs, name: "\(id).pdf", title: known?.title, author: known?.author ?? "")
    }

    /// What arXiv has on file about a paper.
    static func card(_ id: String) async -> (title: String, author: String)? {
        var ask = request(URL(string: "https://export.arxiv.org/api/query?id_list=\(id)")!)
        ask.timeoutInterval = 8
        guard let xml = try? await URLSession.shared.download(for: ask).0, let entry = Node.read(xml)?.first("entry"), let title = entry.first("title")?.words, !title.isEmpty else { return nil }
        let names = entry.all("author").map(\.words)
        return (title, names.count > 8 ? names.prefix(7).joined(separator: ", ") + " and \(names.count - 7) others" : names.joined(separator: ", "))
    }

    /// Opens the page out of sight, lets it finish, and lifts the article out. Some pages never finish, so it only waits so long.
    private static func capture(_ url: URL) async throws -> Capture {
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 420, height: 900))
        // It has to be in a window to run at full speed. This one is its own, behind the app's, so nothing in the library feels it come or go.
        final class Backstage: UIViewController { override var prefersStatusBarHidden: Bool { true }; override var prefersHomeIndicatorAutoHidden: Bool { true } }
        let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first.map { UIWindow(windowScene: $0) }
        window?.windowLevel = .normal - 1; window?.isUserInteractionEnabled = false; window?.rootViewController = Backstage()
        window?.rootViewController?.view.addSubview(web)
        window?.isHidden = false
        defer { web.stopLoading(); web.removeFromSuperview(); window?.isHidden = true }
        web.customUserAgent = request(url).value(forHTTPHeaderField: "User-Agent")
        web.load(request(url))
        return try await withCheckedThrowingContinuation { answer in
            var open = true
            func settle(_ r: Result<Capture, Error>) { if open { open = false; answer.resume(with: r) } }
            let look = Task { do { settle(.success(try await lift(from: web))) } catch { settle(.failure(error)) } }
            Task { try? await Task.sleep(for: .seconds(35)); look.cancel(); settle(.failure(URLError(.timedOut))) }
        }
    }

    private static func lift(from web: WKWebView) async throws -> Capture {
        let folder = Bundle.main.url(forResource: "Web", withExtension: nil)!
        let script = try ["Readability.js", "capture.js"].map { try String(contentsOf: folder.appending(path: $0), encoding: .utf8) }.joined(separator: "\n")
        var found: Capture?, still = 0
        // Take the first good answer, then look once more in case the page was still filling in.
        while true {
            try await Task.sleep(for: .milliseconds(500))
            guard (try? await web.evaluateJavaScript("document.readyState")) as? String != "loading", web.url != nil, web.url?.scheme != "about" else { continue }
            let json = try? await web.callAsyncJavaScript(script + "\nreturn JSON.stringify(captureArticle())", arguments: [:], in: nil, contentWorld: .defaultClient) as? String
            let page = json.flatMap { try? JSONDecoder().decode(Capture.self, from: Data($0.utf8)) }
            if let html = page?.html {
                if let last = found?.html, html.count <= last.count { return found! }
                found = page
            } else if let found { return found }
            else if !web.isLoading {
                // Finished, and nothing to read. Give it a few seconds in case it draws itself late.
                still += 1
                if page?.missing == true, still > 1 { throw URLError(.fileDoesNotExist) }
                if still > 12 { throw Problem() }
            }
        }
    }

    static func post(_ post: Capture, _ link: URL) async throws -> Item {
        var page = post
        if post.extract == true || post.html == nil {
            do { page = try await capture(link) }
            catch { if post.partial != true { throw error } }
        }
        if page.partial == true || post.partial == true {
            page.html? += "<p><em>This is a preview. The rest needs a subscription.</em></p>"
        }
        return try await article(page)
    }

    static func article(_ page: Capture) async throws -> Item {
        guard var html = page.html, let link = URL(string: page.url) else { throw Problem() }
        var item = Item(kind: page.paper == true ? .paper : .article, title: page.title ?? link.host() ?? "Untitled", link: link)
        item.author = page.byline ?? ""; item.site = page.site ?? ""; item.language = page.lang ?? "en"
        item.spine = ["index.xhtml"]
        try FileManager.default.createDirectory(at: item.files, withIntermediateDirectories: true)

        let files = item.files
        let kept = await withTaskGroup(of: (Int, String)?.self) { group in
            for (i, source) in (page.images ?? []).enumerated() {
                guard let url = URL(string: source) else { continue }
                let request = request(url)
                group.addTask {
                    guard let (data, r) = try? await URLSession.shared.data(for: request), (r as? HTTPURLResponse)?.statusCode == 200, r.mimeType?.hasPrefix("text/") != true else { return nil }
                    let ext = r.mimeType == "image/svg+xml" ? "svg" : r.mimeType?.split(separator: "/").last.map(String.init) ?? "jpg"
                    let name = "img-\(i).\(ext)"
                    return (try? data.write(to: files.appending(path: name))) == nil ? nil : (i, name)
                }
            }
            return await group.reduce(into: [Int: String]()) { if let (i, name) = $1 { $0[i] = name } }
        }
        for i in (page.images ?? []).indices { html = html.replacingOccurrences(of: "\"img-\(i)\"", with: "\"\(kept[i] ?? "missing")\"") }

        func plain(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;") }
        let when = page.date.flatMap { try? Date($0, strategy: .iso8601.year().month().day()) }?.formatted(date: .long, time: .omitted)
        let line = [item.author, item.site == item.author ? "" : item.site, when ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        try Data("""
        <?xml version="1.0" encoding="utf-8"?>
        <html xmlns="http://www.w3.org/1999/xhtml" lang="\(item.language)"><head><title>\(plain(item.title))</title></head>
        <body><h1>\(plain(item.title))</h1><p class="byline">\(plain(line))</p>\(html)</body></html>
        """.utf8).write(to: files.appending(path: "index.xhtml"))
        item.lengths = await Library.lengths(item)
        return item
    }
}
