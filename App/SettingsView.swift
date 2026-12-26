import AVFoundation
import SwiftUI

/// Who you read with, and whose voice reads to you.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Desk.self) private var desk
    var close: (() -> Void)?
    init(close: (() -> Void)? = nil) { self.close = close }
    @State private var accounts = Accounts.shared
    @State private var audition = Audition()
    @State private var voices: [AVSpeechSynthesisVoice] = []
    @State private var voice: String?

    private let side = Gap.wide + Gap.hair

    var body: some View {
        VStack(spacing: 0) {
        HStack { Text("Settings").font(.title); Spacer(); Act("Close", quiet: true) { close?() ?? dismiss() } }.clearOfCamera().padding(.horizontal, side).padding(.top, Gap.near)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Heading("Companion").padding(.bottom, Gap.near)
                Rule()
                if let email = accounts.chatGPTEmail {
                    account("ChatGPT", email, .chatgpt, model: $accounts.chatGPTModel, of: accounts.chatGPTModels, leave: "Sign out") { Task { await accounts.disconnectChatGPT() } }
                    Rule()
                }
                if let key = accounts.claudeKey {
                    account("Claude", "Key ending \(key.suffix(4))", .claude, model: $accounts.claudeModel, of: accounts.claudeModels, leave: "Remove key") { accounts.disconnectClaude() }
                    Rule()
                }
                Connect().padding(.top, accounts.chatGPTEmail != nil && accounts.claudeKey != nil ? 0 : Gap.room)

                Heading("Voice").padding(.top, Gap.page).padding(.bottom, Gap.near)
                Rule()
                Wrapped(spacing: Gap.room) {
                    ForEach(voices, id: \.identifier) { v in
                        Choice(words: Speakers.person(v), on: v.identifier == voice) { voice = v.identifier; Speakers.choose(v); audition.hear(v) }
                    }
                }
                .padding(.top, Gap.near)
                HStack(spacing: Gap.step) {
                    if let v = voices.first(where: { $0.identifier == voice }) { Text(about(v)).font(.small).foregroundStyle(desk.look.faint.color) }
                    if audition.speaking { InkLine(mood: .speaking, level: { audition.level }).frame(width: 72, height: 24).transition(.opacity) }
                }
                .frame(minHeight: 32).animation(Motion.settle, value: audition.speaking)
                if voices.allSatisfy({ $0.quality == .default }) {
                    Text("Finer voices are free to download in the iPhone’s Settings, under Accessibility, then Read & Speak, then Voices.").font(.small).lineHeight(.exact(points: 22)).foregroundStyle(desk.look.faint.color).padding(.top, Gap.hair)
                }
            }
            .padding(.horizontal, side).padding(.bottom, Gap.page)
        }
        .contentMargins(.top, Gap.room, for: .scrollContent).soft(top: Gap.room)
        .scrollIndicators(.hidden).scrollDismissesKeyboard(.interactively)
        }
        .frame(maxWidth: 540).frame(minWidth: 0, maxWidth: .infinity)
        .foregroundStyle(desk.look.ink.color).tint(desk.look.rubric.color)
        .presentationBackground { Ground() }.presentationDragIndicator(.visible)
        .task {
            let language = Locale.current.identifier(.bcp47)
            voices = Speakers.good(for: language); voice = Speakers.pick(for: language)?.identifier
            if let key = accounts.claudeKey { try? await accounts.loadClaudeModels(key) }
            if accounts.chatGPTEmail != nil { try? await accounts.loadChatGPTModels() }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVSpeechSynthesizer.availableVoicesDidChangeNotification)) { _ in voices = Speakers.good(for: Locale.current.identifier(.bcp47)) }
        .onDisappear { audition.hush() }
    }

    private func about(_ v: AVSpeechSynthesisVoice) -> String {
        [Locale.current.localizedString(forIdentifier: v.language), v.quality == .premium ? "premium" : v.quality == .enhanced ? "enhanced" : nil].compactMap { $0 }.joined(separator: ", ")
    }

    /// One account: whose it is, which model answers, and the way out. With two, touch a name to be answered by it.
    private func account(_ name: String, _ detail: String, _ kind: Accounts.Kind, model: Binding<String>, of models: [Accounts.Model], leave: String, _ go: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: Gap.room) {
                if accounts.chatGPTEmail != nil, accounts.claudeKey != nil { Choice(words: name, on: accounts.using == kind, font: .text) { accounts.using = kind } }
                else { Text(name).font(.text).frame(minHeight: 44) }
                Text(detail).font(.small).foregroundStyle(desk.look.faint.color).lineLimit(1).truncationMode(.middle)
            }
            HStack(spacing: Gap.room) {
                if !models.isEmpty {
                    Menu {
                        Picker("Model", selection: model) { ForEach(models) { Text($0.name).tag($0.id) } }
                    } label: {
                        HStack(spacing: 6) { Text(models.first { $0.id == model.wrappedValue }?.name ?? "Choose a model").font(.text); Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .medium)).foregroundStyle(desk.look.faint.color) }.frame(minHeight: 44).contentShape(.rect)
                    }
                    .accessibilityLabel("Model")
                }
                Spacer(minLength: 0)
                Act(leave, quiet: true, action: go)
            }
        }
        .padding(.vertical, Gap.hair)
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
                    SecureField("", text: $key, prompt: Text("Paste a Claude key").font(.book(18, italic: true)).foregroundStyle(desk.look.faint.color)).font(.text).focused($typing).submitLabel(.return).onSubmit(connect).frame(minHeight: 48)
                    if !key.isEmpty { Act("Connect", font: .text, action: connect).disabled(busy != nil).opacity(busy == .claude ? 0.5 : 1).transition(.opacity) }
                }
                .overlay(alignment: .bottom) { Rule() }.animation(Motion.touch, value: key.isEmpty)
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
    @ViewBuilder private func said(_ kind: Accounts.Kind) -> some View { if whose == kind, let problem { Text(problem).font(.book(16, italic: true)).lineSpacing(4).padding(.top, Gap.near).transition(.opacity) } }
    private func connect() { if !key.isEmpty { typing = false; run(.claude) { try await accounts.connectClaude(key); key = "" } } }
    private func run(_ kind: Accounts.Kind, _ work: @escaping () async throws -> Void) {
        busy = kind; problem = nil; whose = kind
        Task {
            do { try await work(); Feel.keep() } catch { if (error as NSError).domain != "com.apple.AuthenticationServices.WebAuthenticationSession" { problem = error.localizedDescription } }
            busy = nil
        }
    }
}
