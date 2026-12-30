import AuthenticationServices
import CryptoKit
import Network
import SwiftUI

/// Server-sent events, one decoded JSON object at a time.
private func events(_ request: URLRequest) async throws -> AsyncThrowingStream<JSON, Error> {
    let (bytes, response) = try await URLSession.shared.bytes(for: request)
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard status == 200 else {
        var body = Data()
        for try await b in bytes { body.append(b) }
        let json = try? JSONSerialization.jsonObject(with: body) as? JSON
        let said = (json?["error"] as? JSON)?["message"] as? String ?? json?["detail"] as? String ?? String(decoding: body.prefix(300), as: UTF8.self)
        throw BrainError(status == 401 ? "That sign-in isn't working any more. Connect again in Settings." : said.isEmpty ? "The server answered with error \(status)." : said, about: (json?["error"] as? JSON)?["param"] as? String)
    }
    return AsyncThrowingStream { out in
        let task = Task {
            do {
                for try await line in bytes.lines where line.hasPrefix("data:") {
                    if let e = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8)) as? JSON { out.yield(e) }
                }
                out.finish()
            } catch { out.finish(throwing: error) }
        }
        out.onTermination = { _ in task.cancel() }
    }
}

private func post(_ url: String, _ headers: [String: String], _ body: JSON) throws -> URLRequest {
    var r = URLRequest(url: URL(string: url)!, timeoutInterval: 600)
    r.httpMethod = "POST"
    r.setValue("application/json", forHTTPHeaderField: "Content-Type")
    headers.forEach { r.setValue($1, forHTTPHeaderField: $0) }
    r.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes])
    return r
}

// MARK: Claude

struct Claude: Brain {
    static var host: String { UserDefaults.standard.string(forKey: "claudeHost") ?? "https://api.anthropic.com" }
    let key: String, model: String
    var effort = "low"
    var id: String { "claude" }
    func you(_ text: String, seeing picture: Data?) -> JSON {
        ["role": "user", "content": (picture.map { [["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": $0.base64EncodedString()]] as JSON] } ?? []) + [["type": "text", "text": text]]]
    }
    func them(_ text: String) -> JSON { ["role": "assistant", "content": [["type": "text", "text": text]]] }

    static func headers(_ key: String) -> [String: String] { ["x-api-key": key, "anthropic-version": "2026-10-21", "anthropic-beta": "compact-2026-01-12,thinking-binding-controls-2026-08-01"] }

    func answer(_ messages: inout [JSON], system: String, tools: [Tool], book: String, say: (String) -> Void, doing: (String) -> Void) async throws {
        while true {
            let request = try post("\(Self.host)/v1/messages", Self.headers(key), [
                "model": model, "max_tokens": 32000, "stream": true,
                "system": [["type": "text", "text": system, "cache_control": ["type": "ephemeral"]]],
                "cache_control": ["type": "ephemeral"],
                // What Claude thought earlier only counts while its instructions are word for word the same. When a new version
                // of Folio changes them, those thoughts are let go and the conversation carries on.
                "thinking": ["type": "adaptive", "block_binding": ["prefix_mismatch_behavior": "drop_block"]], "output_config": ["effort": effort],
                "context_management": ["edits": [["type": "compact_20260112"]]],
                "messages": messages,
            ].merging(tools.isEmpty ? [:] : ["tools": tools.map { ["name": $0.name, "description": $0.description, "input_schema": $0.schema] }]) { $1 })
            var blocks: [Int: JSON] = [:], inputs: [Int: String] = [:], stop = "", finished = false
            for try await e in try await events(request) {
                let i = e["index"] as? Int ?? 0
                switch e["type"] as? String {
                case "content_block_start":
                    blocks[i] = e["content_block"] as? JSON
                case "content_block_delta":
                    guard let d = e["delta"] as? JSON else { continue }
                    func grow(_ field: String, _ from: String) {
                        let so = blocks[i]?[field] as? String ?? ""
                        blocks[i]?[field] = so + (d[from] as? String ?? "")
                    }
                    switch d["type"] as? String {
                    case "text_delta": grow("text", "text"); say(d["text"] as? String ?? "")
                    case "thinking_delta": grow("thinking", "thinking")
                    case "signature_delta": grow("signature", "signature")
                    case "compaction_delta": grow("content", "content")
                    case "input_json_delta": inputs[i, default: ""] += d["partial_json"] as? String ?? ""
                    default: break
                    }
                case "message_delta": stop = (e["delta"] as? JSON)?["stop_reason"] as? String ?? stop
                case "message_stop": finished = true
                case "error": throw BrainError((e["error"] as? JSON)?["message"] as? String ?? "Claude stopped unexpectedly.")
                default: break
                }
            }
            try Task.checkCancellation()
            guard finished else { throw BrainError("The connection dropped.") }
            if stop == "refusal" { throw BrainError("Claude declined to answer that one.") }
            for (i, json) in inputs { blocks[i]?["input"] = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) ?? JSON() }
            let content = blocks.sorted { $0.key < $1.key }.map(\.value)
            messages.append(["role": "assistant", "content": content])
            guard stop == "tool_use" else { return }
            var results = [JSON]()
            for use in content where use["type"] as? String == "tool_use" {
                let name = use["name"] as? String ?? "", input = use["input"] as? JSON ?? [:]
                doing(Companion.describe(name, input))
                let result = await tools.first { $0.name == name }?.run(input) ?? "No such tool."
                results.append(["type": "tool_result", "tool_use_id": use["id"] ?? "", "content": result])
            }
            messages.append(["role": "user", "content": results])
        }
    }
}

// MARK: ChatGPT, on your own plan

struct ChatGPT: Brain {
    static let api = "https://api.openai.com/v1"
    let model: String
    var effort = "low"
    private static var unhurried: Set<String> = []      // models your plan won't put in the fast lane
    var id: String { "chatgpt" }
    func you(_ text: String, seeing picture: Data?) -> JSON {
        ["type": "message", "role": "user", "content": (picture.map { [["type": "input_image", "image_url": "data:image/jpeg;base64,\($0.base64EncodedString())"] as JSON] } ?? []) + [["type": "input_text", "text": text]]]
    }
    func them(_ text: String) -> JSON { ["type": "message", "role": "assistant", "content": [["type": "output_text", "text": text]]] }

    func answer(_ messages: inout [JSON], system: String, tools: [Tool], book: String, say: (String) -> Void, doing: (String) -> Void) async throws {
        while true {
            var body: JSON = [
                "model": model, "instructions": system, "input": messages, "store": false, "stream": true,
                "include": ["reasoning.encrypted_content"], "reasoning": ["effort": effort], "prompt_cache_key": book,
                "context_management": [["type": "compaction", "compact_threshold": 200_000]],
            ]
            if !tools.isEmpty { body["tools"] = [["type": "namespace", "name": "book", "description": "Look things up in the book being read.",
                                                  "tools": tools.map { ["type": "function", "name": $0.name, "description": $0.description, "parameters": $0.schema] }] as JSON] }
            // The fast lane: the same answer in about half the time.
            if !Self.unhurried.contains(model) { body["service_tier"] = "priority" }
            let request = try post("\(Self.api)/responses", ["Authorization": "Bearer \(try await Accounts.shared.chatGPTToken())"], body), stream: AsyncThrowingStream<JSON, Error>
            do { stream = try await events(request) }
            catch let e as BrainError where e.about == "service_tier" && Self.unhurried.insert(model).inserted { continue }
            var output: [JSON] = [], finished = false
            for try await e in stream {
                switch e["type"] as? String {
                case "response.output_text.delta": say(e["delta"] as? String ?? "")
                case "response.output_item.done": (e["item"] as? JSON).map { output.append($0) }
                case "response.completed": finished = true
                case "response.failed", "response.incomplete", "error":
                    let error = (e["response"] as? JSON)?["error"] as? JSON ?? e["error"] as? JSON ?? e
                    throw BrainError((error["code"] as? String)?.contains("usage_limit") == true ? "You've used up this app's share of your ChatGPT plan for now." : error["message"] as? String ?? "ChatGPT stopped unexpectedly.")
                default: break
                }
            }
            try Task.checkCancellation()
            guard finished else { throw BrainError("The connection dropped.") }
            messages += output
            let calls = output.filter { $0["type"] as? String == "function_call" }
            guard !calls.isEmpty else { return }
            for call in calls {
                let name = call["name"] as? String ?? "", input = (try? JSONSerialization.jsonObject(with: Data((call["arguments"] as? String ?? "{}").utf8)) as? JSON) ?? [:]
                doing(Companion.describe(name, input))
                let result = await tools.first { $0.name == name }?.run(input) ?? "No such tool."
                messages.append(["type": "function_call_output", "call_id": call["call_id"] ?? "", "output": result])
            }
        }
    }
}

// MARK: OpenAI, with a key. Only for pictures.

enum OpenAI {
    /// Sends something, or with nothing to send only looks whether the key is good.
    @discardableResult static func ask(_ path: String, _ key: String, _ body: JSON? = nil) async throws -> JSON {
        let url = "\(ChatGPT.api)/\(path)", pass = ["Authorization": "Bearer \(key)"]
        var request = URLRequest(url: URL(string: url)!)
        if let body { request = try post(url, pass, body) } else { pass.forEach { request.setValue($1, forHTTPHeaderField: $0) } }
        let (data, response) = try await URLSession.shared.data(for: request), status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data) as? JSON) ?? [:]
        if status == 401 { throw BrainError("OpenAI didn’t accept that key.") }
        // A key that's only allowed to make pictures can't look at anything else, and is still a good key.
        guard status == 200 || body == nil && status == 403 else { throw BrainError((json["error"] as? JSON)?["message"] as? String ?? "OpenAI answered with error \(status).") }
        return json
    }
}

// MARK: Accounts

@Observable final class Accounts: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = Accounts()
    enum Kind: String { case claude, chatgpt }
    struct Model: Codable, Hashable, Identifiable { var id, name: String }
    private struct Pass: Codable { var client, access, refresh, id: String, email: String, until: Date }

    private(set) var claudeKey = Vault.read("claude")
    private(set) var openAIKey = Vault.read("openai")
    private var pass = Vault.read("chatgpt").flatMap { try? JSONDecoder().decode(Pass.self, from: Data($0.utf8)) } {
        didSet { Vault.write("chatgpt", pass.flatMap { try? JSONEncoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) }) }
    }
    var using = Kind(rawValue: UserDefaults.standard.string(forKey: "using") ?? "") { didSet { UserDefaults.standard.set(using?.rawValue, forKey: "using") } }
    var claudeModel = UserDefaults.standard.string(forKey: "claudeModel") ?? "claude-opus-5-6" { didSet { UserDefaults.standard.set(claudeModel, forKey: "claudeModel") } }
    var chatGPTModel = UserDefaults.standard.string(forKey: "chatGPTModel") ?? "" { didSet { UserDefaults.standard.set(chatGPTModel, forKey: "chatGPTModel") } }
    private(set) var claudeModels: [Model] = []
    private(set) var chatGPTModels: [Model] = []
    private var refreshing: Task<String, Error>?
    private var session: ASWebAuthenticationSession?

    var chatGPTEmail: String? { pass?.email }
    var brain: (any Brain)? { conversation(deeper: false) }
    func conversation(deeper: Bool) -> (any Brain)? {
        let effort = deeper ? "medium" : "low"
        return switch using {
        case .claude: claudeKey.map { Claude(key: $0, model: claudeModel, effort: effort) }
        case .chatgpt: pass == nil ? nil : ChatGPT(model: chatGPTModel, effort: effort)
        case nil: nil
        }
    }

    // Only the small, independent lookups switch models. Never change the book's conversation.
    private let lookupModel = "gpt-6.2-sol"
    func prepareLookups() async {
        if using == .chatgpt, chatGPTModel.hasSuffix("-astra"), chatGPTModels.isEmpty {
            try? await loadChatGPTModels(selectDefault: false)
        }
    }
    func lookup(_ prompt: String, system: String, book: String, say: (String) -> Void) async throws {
        guard let selected = brain else { throw BrainError("Connect ChatGPT or Claude in Settings.") }
        func answer(_ model: any Brain) async throws {
            var messages = [model.you(prompt)]
            try await model.answer(&messages, system: system, tools: [], book: book, say: say, doing: { _ in })
        }
        if using == .chatgpt, chatGPTModel.hasSuffix("-astra"), chatGPTModels.contains(where: { $0.id == lookupModel }) {
            do { return try await answer(ChatGPT(model: lookupModel)) }
            catch let error as BrainError where error.about == "model" { try Task.checkCancellation() }
        }
        try await answer(selected)
    }

    // Claude

    func connectClaude(_ key: String) async throws {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        try await loadClaudeModels(key)
        Vault.write("claude", key); claudeKey = key; using = .claude
    }
    func loadClaudeModels(_ key: String) async throws {
        var r = URLRequest(url: URL(string: "\(Claude.host)/v1/models?limit=100")!)
        Claude.headers(key).forEach { r.setValue($1, forHTTPHeaderField: $0) }
        let (data, response) = try await URLSession.shared.data(for: r)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw BrainError("Claude didn't accept that key.") }
        let list = (try JSONSerialization.jsonObject(with: data) as? JSON)?["data"] as? [JSON] ?? []
        claudeModels = list.map { Model(id: $0["id"] as? String ?? "", name: $0["display_name"] as? String ?? "") }
    }
    func disconnectClaude() { Vault.write("claude", nil); claudeKey = nil; using = pass == nil ? nil : .chatgpt }

    // OpenAI, for pictures

    func connectOpenAI(_ key: String) async throws {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        try await OpenAI.ask("models", key)
        Vault.write("openai", key); openAIKey = key
    }
    func disconnectOpenAI() { Vault.write("openai", nil); openAIKey = nil }

    // ChatGPT. The browser hands the result to a tiny listener on this phone, which passes it straight back to the app.

    func connectChatGPT() async throws {
        func random() -> String { Data((0..<32).map { _ in UInt8.random(in: 0...255) }).base64URL }
        let state = random(), nonce = random(), verifier = random()
        let host = UserDefaults.standard.string(forKey: "host") ?? "urn:uuid:\(UUID().uuidString.lowercased())"
        UserDefaults.standard.set(host, forKey: "host")
        let known = UserDefaults.standard.string(forKey: "chatgptClient")
        let listener = try await Loopback.start()
        defer { listener.stop() }

        var url = URLComponents(string: "https://auth.openai.com/api/accounts/authorize")!
        url.queryItems = [
            "client_id": known ?? "dynamic_agent_client", "agent_name_hint": known == nil ? "Folio" : nil, "ext_agent_host_id": host, "response_type": "code",
            "redirect_uri": listener.address, "scope": "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct", "resource": ChatGPT.api,
            // If you said no to using your plan last time, you're asked again.
            "prompt": UserDefaults.standard.bool(forKey: "chatgptAsk") ? "consent" : nil,
            "state": state, "nonce": nonce, "code_challenge_method": "S256", "code_challenge": Data(SHA256.hash(data: Data(verifier.utf8))).base64URL,
        ].compactMap { k, v in v.map { URLQueryItem(name: k, value: $0) } }

        let back: URL = try await withCheckedThrowingContinuation { done in
            let s = ASWebAuthenticationSession(url: url.url!, callback: .customScheme("folio")) { url, error in
                if let url { done.resume(returning: url) } else { done.resume(throwing: error ?? CancellationError()) }
            }
            s.presentationContextProvider = self
            session = s
            s.start()
        }
        let answer = Dictionary((URLComponents(url: back, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        guard answer["state"] == state else { throw BrainError("That sign-in didn't match. Try again.") }
        guard let code = answer["code"], let client = answer["client_id"] ?? known else { throw BrainError("ChatGPT didn't give permission.") }
        let made = try await exchange(["grant_type": "authorization_code", "client_id": client, "code": code, "code_verifier": verifier, "redirect_uri": listener.address], client: client, old: nil)
        guard made.claims["nonce"] as? String == nonce else { throw BrainError("That sign-in didn't match. Try again.") }
        UserDefaults.standard.set(client, forKey: "chatgptClient")
        UserDefaults.standard.set(!made.scope.contains("chatgpt.tokens.use.direct"), forKey: "chatgptAsk")
        guard made.scope.contains("chatgpt.tokens.use.direct") else { throw BrainError("You're signed in, but ChatGPT needs the “use your plan” permission too.") }
        pass = made.pass
        try await loadChatGPTModels()
        using = .chatgpt
    }

    private func exchange(_ form: [String: String], client: String, old: Pass?) async throws -> (pass: Pass, scope: String, claims: JSON) {
        var r = URLRequest(url: URL(string: "https://auth.openai.com/api/accounts/oauth/token")!)
        r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let safe = CharacterSet.alphanumerics.union(.init(charactersIn: "-._~"))
        r.httpBody = Data(form.merging(["resource": ChatGPT.api]) { a, _ in a }.map { "\($0)=\($1.addingPercentEncoding(withAllowedCharacters: safe)!)" }.joined(separator: "&").utf8)
        let (data, response) = try await URLSession.shared.data(for: r)
        let json = try JSONSerialization.jsonObject(with: data) as? JSON ?? [:]
        guard (response as? HTTPURLResponse)?.statusCode == 200, let access = json["access_token"] as? String else {
            let code = json["error"] as? String ?? (json["error"] as? JSON)?["code"] as? String ?? ""
            if old != nil, ["invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token_expired", "refresh_token_invalidated", "refresh_token_reused"].contains(code) { pass = nil }
            throw BrainError("ChatGPT needs you to sign in again.")
        }
        let id = json["id_token"] as? String ?? old?.id ?? ""
        let claims = id.split(separator: ".").dropFirst().first.flatMap { Data(base64URL: String($0)) }.flatMap { try? JSONSerialization.jsonObject(with: $0) as? JSON } ?? [:]
        let made = Pass(client: client, access: access, refresh: json["refresh_token"] as? String ?? old?.refresh ?? "", id: id, email: claims["email"] as? String ?? old?.email ?? "ChatGPT",
                        until: .now.addingTimeInterval((json["expires_in"] as? NSNumber)?.doubleValue ?? 3600))
        return (made, json["scope"] as? String ?? "", claims)
    }

    func chatGPTToken() async throws -> String {
        guard let pass else { throw BrainError("Connect ChatGPT first.") }
        if pass.until > .now.addingTimeInterval(120) { return pass.access }
        if let refreshing { return try await refreshing.value }
        let task = Task { () throws -> String in
            defer { refreshing = nil }
            let made = try await exchange(["grant_type": "refresh_token", "client_id": pass.client, "refresh_token": pass.refresh], client: pass.client, old: pass)
            self.pass = made.pass
            return made.pass.access
        }
        refreshing = task
        return try await task.value
    }

    func loadChatGPTModels(selectDefault: Bool = true) async throws {
        var r = URLRequest(url: URL(string: "\(ChatGPT.api)/models")!)
        r.setValue("Bearer \(try await chatGPTToken())", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: r)
        let list = (try? JSONSerialization.jsonObject(with: data) as? JSON)?["models"] as? [JSON] ?? []
        let found = list.filter { $0["visibility"] as? String == "list" }.map { Model(id: $0["slug"] as? String ?? "", name: $0["display_name"] as? String ?? "") }
        guard (response as? HTTPURLResponse)?.statusCode == 200, !found.isEmpty else { throw BrainError("ChatGPT isn’t answering just now. Try again in a minute.") }
        chatGPTModels = found
        if selectDefault, !chatGPTModels.contains(where: { $0.id == chatGPTModel }) { chatGPTModel = chatGPTModels.first?.id ?? "" }
    }

    func disconnectChatGPT() async {
        if let pass {
            var r = URLRequest(url: URL(string: "https://auth.openai.com/api/accounts/oauth/revoke")!)
            if let (data, _) = try? await URLSession.shared.data(from: URL(string: "https://auth.openai.com/.well-known/openid-configuration")!),
               let found = (try? JSONSerialization.jsonObject(with: data) as? JSON)?["revocation_endpoint"] as? String, let url = URL(string: found) { r.url = url }
            r.httpMethod = "POST"
            r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            r.httpBody = Data("token=\(pass.refresh)&token_type_hint=refresh_token&client_id=\(pass.client)".utf8)
            _ = try? await URLSession.shared.data(for: r)
        }
        pass = nil
        using = claudeKey == nil ? nil : .claude
    }

    func presentationAnchor(for _: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
    }
}

/// Answers one request on 127.0.0.1 by sending the browser on to folio://, which closes the sign-in sheet.
private final class Loopback {
    private var listener: NWListener?
    private let port: NWEndpoint.Port
    private var back: (any NSObjectProtocol)?
    var address: String { "http://127.0.0.1:\(port)/auth/callback" }

    private init(_ port: NWEndpoint.Port) { self.port = port }

    static func start() async throws -> Loopback {
        var problem: Error?
        for port: UInt16 in [1455, 14551, 24551, 34551] {
            let l = Loopback(NWEndpoint.Port(rawValue: port)!)
            do { try await l.listen() } catch { problem = error; continue }
            // iOS closes the door when you leave to fetch a code from your mail. It's opened again when you're back.
            l.back = NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak l] _ in Task { @MainActor in try? await l?.listen() } }
            return l
        }
        throw problem ?? BrainError("Couldn't start sign-in.")
    }

    private func listen() async throws {
        listener?.cancel()
        let how = NWParameters.tcp
        how.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: port)
        how.allowLocalEndpointReuse = true
        let new = try NWListener(using: how)
        listener = new
        new.newConnectionHandler = { @Sendable c in
            c.start(queue: .global())
            c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                let path = data.map { String(decoding: $0, as: UTF8.self) }?.split(separator: " ").dropFirst().first.map(String.init) ?? ""
                let reply = path.hasPrefix("/auth/callback") ? "HTTP/1.1 302 Found\r\nLocation: folio://signed-in\(path.dropFirst("/auth/callback".count))\r\n" : "HTTP/1.1 404 Not Found\r\n"
                c.send(content: Data("\(reply)Content-Length: 0\r\nConnection: close\r\n\r\n".utf8), completion: .contentProcessed { _ in c.cancel() })
            }
        }
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            nonisolated(unsafe) var told = false
            new.stateUpdateHandler = { @Sendable state in
                guard !told else { return }
                switch state {
                case .ready: told = true; done.resume()
                case .failed(let e), .waiting(let e): told = true; new.cancel(); done.resume(throwing: e)
                case .cancelled: told = true; done.resume(throwing: CancellationError())
                default: break
                }
            }
            new.start(queue: .main)
        }
    }
    func stop() { listener?.cancel(); back.map(NotificationCenter.default.removeObserver) }
}

nonisolated extension Data {
    var base64URL: String { base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
    init?(base64URL s: String) {
        let t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        self.init(base64Encoded: t + String(repeating: "=", count: (4 - t.count % 4) % 4))
    }
}

/// Keys live in the keychain.
enum Vault {
    private static func query(_ name: String) -> [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: "folio", kSecAttrAccount: name] }
    static func read(_ name: String) -> String? {
        var out: CFTypeRef?
        SecItemCopyMatching(query(name).merging([kSecReturnData: true]) { a, _ in a } as CFDictionary, &out)
        return (out as? Data).map { String(decoding: $0, as: UTF8.self) }
    }
    static func write(_ name: String, _ value: String?) {
        SecItemDelete(query(name) as CFDictionary)
        guard let value else { return }
        SecItemAdd(query(name).merging([kSecValueData: Data(value.utf8), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlock]) { a, _ in a } as CFDictionary, nil)
    }
}
