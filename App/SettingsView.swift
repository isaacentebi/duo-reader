import SwiftUI

/// Who you read with.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Desk.self) private var desk
    var close: (() -> Void)?
    init(close: (() -> Void)? = nil) { self.close = close }
    @AppStorage("answerLength") private var length = AnswerLength.brief
    @State private var accounts = Accounts.shared

    var body: some View {
        VStack(spacing: 0) {
            Head("Settings", close: { close?() ?? dismiss() })
            ScrollView {
                VStack(alignment: .leading, spacing: Gap.step) {
                    Heading("Who answers you").padding(.leading, 4)
                    if let email = accounts.chatGPTEmail {
                        account("ChatGPT", email, .chatgpt, model: $accounts.chatGPTModel, of: accounts.chatGPTModels, leave: "Sign out") { Task { await accounts.disconnectChatGPT() } }
                    }
                    if let key = accounts.claudeKey {
                        account("Claude", "Key ending \(key.suffix(4))", .claude, model: $accounts.claudeModel, of: accounts.claudeModels, leave: "Remove key") { accounts.disconnectClaude() }
                    }
                    Connect()
                    Heading("Answer length").padding(.leading, 4).padding(.top, Gap.room)
                    Picker("Answer length", selection: $length) {
                        ForEach(AnswerLength.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                    Text("Go deeper always gives you a fuller reading.").font(.fine).foregroundStyle(desk.look.faint.color).padding(.leading, 4)
                    Heading("Who draws the pictures").padding(.leading, 4).padding(.top, Gap.room)
                    Easel()
                }
                .padding(.horizontal, Gap.side).padding(.bottom, Gap.page)
            }
            .contentMargins(.top, Gap.near, for: .scrollContent).scrollIndicators(.hidden).scrollDismissesKeyboard(.immediately)
        }
        .foregroundStyle(desk.look.ink.color).tint(desk.look.rubric.color)
        .task {
            if let key = accounts.claudeKey { try? await accounts.loadClaudeModels(key) }
            if accounts.chatGPTEmail != nil { try? await accounts.loadChatGPTModels() }
        }
    }

    /// One account: whose it is, which model answers, and the way out. With two, touch a name to be answered by it.
    private func account(_ name: String, _ detail: String, _ kind: Accounts.Kind, model: Binding<String>, of models: [Accounts.Model], leave: String, _ go: @escaping () -> Void) -> some View {
        let both = accounts.chatGPTEmail != nil && accounts.claudeKey != nil
        return VStack(spacing: 0) {
            Button { accounts.using = kind } label: {
                HStack(spacing: Gap.step) {
                    VStack(alignment: .leading, spacing: 1) { Text(name).font(.text); Text(detail).font(.fine).foregroundStyle(desk.look.faint.color).lineLimit(1).truncationMode(.middle) }
                    Spacer(minLength: 0)
                    if both, accounts.using == kind { Image(systemName: "checkmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(desk.look.rubric.color) }
                }.frame(minHeight: 56).contentShape(.rect)
            }.buttonStyle(Press()).disabled(!both)
            Rule()
            HStack(spacing: Gap.step) {
                if !models.isEmpty {
                    Menu {
                        Picker("Model", selection: model) { ForEach(models) { Text($0.name).tag($0.id) } }
                    } label: {
                        HStack(spacing: 6) { Text(models.first { $0.id == model.wrappedValue }?.name ?? "Choose a model").font(.text); Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .medium)).foregroundStyle(desk.look.faint.color) }.frame(minHeight: 48).contentShape(.rect)
                    }
                    .accessibilityLabel("Model")
                }
                Spacer(minLength: 0)
                Act(leave, quiet: true, action: go)
            }
        }
        .padding(.horizontal, 16).background(desk.look.well.color, in: .rect(cornerRadius: 18, style: .continuous))
    }
}

/// The key pictures are drawn with.
private struct Easel: View {
    @Environment(Desk.self) private var desk
    @State private var accounts = Accounts.shared
    @State private var key = ""
    @State private var busy = false
    @State private var problem: String?
    @FocusState private var typing: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Gap.step) {
                if let key = accounts.openAIKey {
                    VStack(alignment: .leading, spacing: 1) { Text("OpenAI").font(.text); Text("Key ending \(key.suffix(4))").font(.fine).foregroundStyle(desk.look.faint.color) }
                    Spacer(minLength: 0)
                    Act("Remove key", quiet: true) { accounts.disconnectOpenAI() }
                } else {
                    SecureField("", text: $key, prompt: Text("Paste an OpenAI key").foregroundStyle(desk.look.faint.color)).font(.text).focused($typing).submitLabel(.return).onSubmit(connect)
                    if !key.isEmpty { Act("Connect", font: .text, action: connect).disabled(busy).opacity(busy ? 0.5 : 1).transition(.opacity) }
                }
            }
            .frame(minHeight: accounts.openAIKey == nil ? 48 : 56).padding(.horizontal, 16).background(desk.look.well.color, in: .rect(cornerRadius: 16, style: .continuous)).writes($typing).animation(Motion.touch, value: key.isEmpty)
            if accounts.openAIKey == nil {
                Text("OpenAI draws them, for a few cents each. Without a key it’s left to the iPhone.").font(.small).lineHeight(.exact(points: 22)).foregroundStyle(desk.look.faint.color).padding(.top, Gap.step)
                Link(destination: URL(string: "https://platform.openai.com/api-keys")!) { Text("Get a key").font(.small).frame(minHeight: 44).contentShape(.rect) }.buttonStyle(Press())
            }
            if let problem { Text(problem).font(.small).lineSpacing(4).padding(.top, Gap.near).transition(.opacity) }
        }
        .animation(Motion.settle, value: problem).animation(Motion.settle, value: accounts.openAIKey)
    }
    private func connect() {
        guard !key.isEmpty, !busy else { return }
        typing = false; busy = true; problem = nil
        Task { do { try await accounts.connectOpenAI(key); key = ""; Feel.keep() } catch { problem = error.localizedDescription }; busy = false }
    }
}

/// Ways to connect someone to read with: whichever of the two aren't connected yet.
struct Connect: View {
    @Environment(Desk.self) private var desk
    /// Shows only the quick way, with the other one a touch away.
    var quick = false
    var more: () -> Void = {}
    @State private var accounts = Accounts.shared
    @State private var key = ""
    @State private var busy: Accounts.Kind?
    @State private var problem: String?
    @FocusState private var typing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if accounts.chatGPTEmail == nil {
                InkButton("Continue with ChatGPT") { run(.chatgpt) { try await accounts.connectChatGPT() } }.disabled(busy != nil).opacity(busy == .chatgpt ? 0.5 : 1)
                note("On the plan you already have.").padding(.top, Gap.step)
                if quick { Act("Use Claude instead", font: .text, action: more).padding(.top, Gap.near) }
                said(.chatgpt)
            }
            if accounts.claudeKey == nil, !quick {
                HStack(spacing: Gap.step) {
                    SecureField("", text: $key, prompt: Text("Paste a Claude key").foregroundStyle(desk.look.faint.color)).font(.text).focused($typing).submitLabel(.return).onSubmit(connect).frame(minHeight: 48)
                    if !key.isEmpty { Act("Connect", font: .text, action: connect).disabled(busy != nil).opacity(busy == .claude ? 0.5 : 1).transition(.opacity) }
                }
                .padding(.horizontal, 16).background(desk.look.well.color, in: .rect(cornerRadius: 16, style: .continuous)).writes($typing).animation(Motion.touch, value: key.isEmpty)
                .padding(.top, accounts.chatGPTEmail == nil ? Gap.room : 0)
                VStack(alignment: .leading, spacing: 0) {
                    note("Claude Max includes a monthly credit for this. Claim it in Claude, under Settings, then Billing.")
                    Link(destination: URL(string: "https://platform.claude.com/settings/keys")!) { Text("Get a key").font(.small).frame(minHeight: 44).contentShape(.rect) }.buttonStyle(Press())
                }.padding(.top, Gap.step)
                said(.claude)
            }
        }
        .animation(Motion.settle, value: problem)
    }
    private func note(_ s: String) -> some View { Text(s).font(.small).lineHeight(.exact(points: 22)).foregroundStyle(desk.look.faint.color) }
    @State private var whose: Accounts.Kind?
    @ViewBuilder private func said(_ kind: Accounts.Kind) -> some View { if whose == kind, let problem { Text(problem).font(.small).lineSpacing(4).padding(.top, Gap.near).transition(.opacity) } }
    private func connect() { if !key.isEmpty { typing = false; run(.claude) { try await accounts.connectClaude(key); key = "" } } }
    private func run(_ kind: Accounts.Kind, _ work: @escaping () async throws -> Void) {
        busy = kind; problem = nil; whose = kind
        Task {
            do { try await work(); Feel.keep() } catch { if (error as NSError).domain != "com.apple.AuthenticationServices.WebAuthenticationSession" { problem = error.localizedDescription } }
            busy = nil
        }
    }
}
