import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var accounts = Accounts.shared
    @State private var key = ""
    @State private var busy = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let email = accounts.chatGPTEmail {
                        choice("ChatGPT", email, .chatgpt)
                        if !accounts.chatGPTModels.isEmpty { Picker("Model", selection: $accounts.chatGPTModel) { ForEach(accounts.chatGPTModels) { Text($0.name).tag($0.id) } } }
                        Button("Sign out", role: .destructive) { Task { await accounts.disconnectChatGPT() } }
                    } else {
                        Button { run { try await accounts.connectChatGPT() } } label: { Text("Continue with ChatGPT").frame(maxWidth: .infinity) }.disabled(busy)
                    }
                } header: { Text("ChatGPT") } footer: { Text("Uses the ChatGPT plan you already pay for.") }

                Section {
                    if let saved = accounts.claudeKey {
                        choice("Claude", "Key ending \(saved.suffix(4))", .claude)
                        if !accounts.claudeModels.isEmpty { Picker("Model", selection: $accounts.claudeModel) { ForEach(accounts.claudeModels) { Text($0.name).tag($0.id) } } }
                        Button("Remove key", role: .destructive) { accounts.disconnectClaude() }
                    } else {
                        SecureField("Paste your Claude API key", text: $key)
                        Button("Connect") { run { try await accounts.connectClaude(key); key = "" } }.disabled(key.isEmpty || busy)
                        Link("Get a key", destination: URL(string: "https://platform.claude.com/settings/keys")!)
                    }
                } header: { Text("Claude") } footer: { Text("Claude Max comes with monthly API credit. Claim it in Claude under Settings, Billing.") }
            }
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
            .overlay { if busy { ProgressView() } }
            .alert(problem ?? "", isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }) {}
        }
        .task {
            if let saved = accounts.claudeKey { try? await accounts.loadClaudeModels(saved) }
            if accounts.chatGPTEmail != nil { try? await accounts.loadChatGPTModels() }
        }
    }

    private func choice(_ name: String, _ detail: String, _ kind: Accounts.Kind) -> some View {
        Button { accounts.using = kind } label: {
            HStack { VStack(alignment: .leading) { Text(name); Text(detail).font(.footnote).foregroundStyle(.secondary) }; Spacer(); if accounts.using == kind { Image(systemName: "checkmark") } }
        }.foregroundStyle(.primary).accessibilityAddTraits(accounts.using == kind ? .isSelected : [])
    }
    private func run(_ work: @escaping () async throws -> Void) {
        busy = true
        Task {
            do { try await work() } catch { if (error as NSError).domain != "com.apple.AuthenticationServices.WebAuthenticationSession" { problem = error.localizedDescription } }
            busy = false
        }
    }
}
