import AppKit
import NookCore
import SwiftUI

/// Settings > Assistant: provider, Gemini sign-in, Grok API key, model ids, the talk
/// shortcut and spoken answers. Keys and tokens go to the keychain, never UserDefaults.
struct AssistantSettingsSection: View {
    @Bindable var settings: SettingsStore

    var body: some View {
        Section("Assistant") {
            Picker("Answer with", selection: $settings.assistantProvider) {
                ForEach(AssistantProvider.allCases, id: \.self) { p in
                    Text(p.displayName).tag(p.rawValue)
                }
            }
            if let assistant = settings.assistant {
                AssistantAccountRows(assistant: assistant)
            }
            TextField("Gemini model", text: $settings.assistantGeminiModel,
                      prompt: Text(GeminiClient.defaultModel))
            TextField("Grok model", text: $settings.assistantGrokModel,
                      prompt: Text(GrokClient.defaultModel))
            Toggle("Hold \(HotKey.talkDisplay) to talk", isOn: $settings.assistantTalkHotkeyEnabled)
            if let problem = settings.assistantHotkeyProblem, settings.assistantTalkHotkeyEnabled {
                HStack(alignment: .firstTextBaseline) {
                    Text(problem).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Open Keyboard Shortcuts…") { TalkShortcut.openKeyboardSettings() }
                }
            }
            Toggle("Speak answers", isOn: $settings.assistantSpeakAnswers)
        }
    }
}

/// Sign-in and API-key rows. Observes the assistant model directly (the store doesn't
/// observe it).
private struct AssistantAccountRows: View {
    let assistant: AssistantModel

    @State private var grokKey = ""

    var body: some View {
        LabeledContent("Gemini") {
            geminiControls
        }
        if let error = assistant.signInError {
            Text(error).font(.caption).foregroundStyle(.red)
        }
        // The field gets its own full-width line: squeezed beside three buttons it showed
        // only "xai-…", too narrow to see whether a paste landed.
        VStack(alignment: .leading, spacing: 6) {
            Text("Grok API key")
            SecureField("", text: $grokKey,
                        prompt: Text(assistant.grokKeySaved == true ? "Saved in Keychain" : "Paste your key (starts with xai-)"))
                .textContentType(.oneTimeCode) // not a login password: keeps macOS's Passwords pop-up away
                .frame(maxWidth: .infinity)
            HStack(spacing: 6) {
                Spacer()
                Button("Save") {
                    // Save, then check it straight away, so nobody has to know a Test
                    // button exists to find out a pasted key was wrong.
                    let key = grokKey
                    assistant.saveGrokKey(key)
                    assistant.testGrok(key: key)
                    grokKey = ""
                }
                .disabled(grokKey.trimmingCharacters(in: .whitespaces).isEmpty)
                if assistant.grokKeySaved == true {
                    Button("Remove") { assistant.removeGrokKey() }
                }
                Button("Test") { assistant.testGrok(key: grokKey) }
                    .disabled((grokKey.isEmpty && assistant.grokKeySaved != true) || assistant.grokTest == .running)
            }
        }
        if assistant.grokKeySaved != true {
            // Grok has no "sign in" for other apps, so walk people through getting a key
            // instead of assuming they know what an API key is.
            VStack(alignment: .leading, spacing: 6) {
                Text("No Grok key yet? It takes about a minute: sign in to xAI with your X account, choose API Keys → Create API key, copy it, and paste it above.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Get a Grok key…") {
                    if let url = URL(string: "https://console.x.ai") { NSWorkspace.shared.open(url) }
                }
            }
        }
        if let line = grokStatus {
            Text(line.text).font(.caption).foregroundStyle(line.failed ? Color.red : Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        Text("Questions go to the provider you choose. Nothing is sent until you ask.")
            .font(.caption).foregroundStyle(.secondary)
            .onAppear { assistant.refreshConnection() }
    }

    @ViewBuilder
    private var geminiControls: some View {
        if !assistant.googleSignInConfigured {
            Text("Sign-in not configured in this build").foregroundStyle(.secondary)
        } else if assistant.signingIn {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Finish in your browser…").foregroundStyle(.secondary)
                Button("Cancel") { assistant.cancelGoogleSignIn() }
            }
        } else if assistant.geminiSignedIn == true {
            HStack(spacing: 8) {
                Text(assistant.geminiEmail ?? "Signed in").foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                Button("Sign out") { assistant.signOutOfGoogle() }
            }
        } else {
            Button("Sign in with Google") { assistant.signInToGoogle() }
        }
    }

    private var grokStatus: (text: String, failed: Bool)? {
        if let error = assistant.grokKeyError { return (error, true) }
        switch assistant.grokTest {
        case .idle: return nil
        case .running: return ("Testing…", false)
        case .ok: return ("OK: Grok answered.", false)
        case .failed(let message): return (message, true)
        }
    }
}
