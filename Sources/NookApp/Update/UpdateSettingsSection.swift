#if !APP_STORE
import NookCore
import SwiftUI

/// Settings > Updates: auto-check toggle, status, Check now / Update buttons.
struct UpdateSettingsSection: View {
    @Bindable var settings: SettingsStore

    var body: some View {
        Section("Updates") {
            Toggle("Check for updates automatically", isOn: $settings.autoCheckUpdates)
            if let updater = settings.updater {
                UpdateStatusRows(updater: updater)
            }
        }
    }
}

/// The status line, buttons and release notes. A separate view so it observes the
/// controller directly (the store doesn't observe its `updater`).
private struct UpdateStatusRows: View {
    let updater: UpdateController

    var body: some View {
        LabeledContent {
            buttons
        } label: {
            Text(statusText)
                .foregroundStyle(isFailure ? Color.red : Color.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let release = availableRelease, !release.notes.isEmpty {
            DisclosureGroup("What's new") {
                ScrollView {
                    Text(release.notes)
                        .font(.caption)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 120)
            }
        }
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            if isBusy {
                ProgressView().controlSize(.small)
            }
            Button("Check now") { updater.checkNow() }
                .disabled(isBusy)
            if availableRelease != nil {
                Button("Update") { updater.installUpdate() }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    private var availableRelease: ReleaseInfo? {
        if case .available(let release) = updater.status { return release }
        return nil
    }

    private var isBusy: Bool {
        updater.status == .checking || updater.status == .installing
    }

    private var isFailure: Bool {
        if case .failed = updater.status { return true }
        return false
    }

    private var versionLine: String {
        guard let current = updater.current else { return "Nook development build (never updates)" }
        return "Nook v\(current) (current version)"
    }

    private var statusText: String {
        switch updater.status {
        case .idle: return versionLine
        case .checking: return "Checking…"
        case .upToDate: return "Up to date (\(updater.currentLabel))"
        case .available(let release): return "v\(release.version) is available"
        case .installing: return "Installing…"
        case .failed(let message): return message
        }
    }
}
#endif
