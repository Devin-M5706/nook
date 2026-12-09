import AppKit
import SwiftUI

struct SettingsView: View {
    @Bindable var settings: SettingsStore

    /// 640 pt, or less on a short screen (leaves room for the menu bar and Dock).
    static var windowHeight: CGFloat {
        let visible = NSScreen.main?.visibleFrame.height ?? 800
        return min(640, visible - 80)
    }

    var body: some View {
        Form {
            Section("Music") {
                Picker("Keep paused track in the notch", selection: $settings.hidePausedMinutes) {
                    Text("Hide right away").tag(0)
                    Text("1 minute").tag(1)
                    Text("10 minutes").tag(10)
                    Text("1 hour").tag(60)
                    Text("Always").tag(-1)
                }
            }
            Section("Devices") {
                Toggle("Show AirPods and headphone connections", isOn: $settings.showDeviceToasts)
                LabeledContent("Show for") {
                    Slider(value: $settings.toastSeconds, in: 1.5...8, step: 0.5) {
                        EmptyView()
                    }
                    Text("\(settings.toastSeconds, specifier: "%.1f")s")
                        .monospacedDigit()
                        .frame(width: 36, alignment: .trailing)
                }
            }
            Section("Claude Code") {
                Toggle("Tell me when a session finishes", isOn: $settings.claudeFinishedToasts)
                Picker("Sound when a session finishes", selection: $settings.claudeFinishedSound) {
                    Text("None").tag("")
                    ForEach(SoundPlayer.systemSounds, id: \.self) { Text($0).tag($0) }
                }
                .onChange(of: settings.claudeFinishedSound) { _, name in SoundPlayer.play(name) }
                #if APP_STORE
                HStack {
                    Text(settings.claudeFolderGranted ? "Reading your Claude folder" : "Nook needs your permission to read ~/.claude")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button(settings.claudeFolderGranted ? "Change…" : "Choose folder…") { settings.onChooseClaudeFolder?() }
                }
                #endif
            }
            Section("Timer") {
                Stepper("Focus: \(settings.pomodoroFocusMinutes) min",
                        value: $settings.pomodoroFocusMinutes, in: 1...120)
                Stepper("Short break: \(settings.pomodoroShortBreakMinutes) min",
                        value: $settings.pomodoroShortBreakMinutes, in: 1...120)
                Stepper("Long break: \(settings.pomodoroLongBreakMinutes) min",
                        value: $settings.pomodoroLongBreakMinutes, in: 1...120)
                Stepper("Long break after \(settings.pomodoroLongBreakEvery) focus sessions",
                        value: $settings.pomodoroLongBreakEvery, in: 2...8)
                Toggle("Start the next phase automatically", isOn: $settings.pomodoroAutoStart)
                Picker("Alarm sound", selection: $settings.timerSound) {
                    Text("None").tag("")
                    ForEach(SoundPlayer.systemSounds, id: \.self) { Text($0).tag($0) }
                }
                .onChange(of: settings.timerSound) { _, name in SoundPlayer.play(name) }
                Picker("Ring for", selection: $settings.timerRingSeconds) {
                    Text("5 seconds").tag(5)
                    Text("10 seconds").tag(10)
                    Text("20 seconds").tag(20)
                    Text("30 seconds").tag(30)
                    Text("1 minute").tag(60)
                }
            }
            AssistantSettingsSection(settings: settings)
            Section("Switching pages") {
                #if !APP_STORE
                Toggle("Double-tap the MacBook to switch", isOn: $settings.tapToSwitch)
                if let status = settings.tapStatus {
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
                LabeledContent("Knock strength needed") {
                    Slider(value: $settings.tapSensitivity, in: 0.5...3, step: 0.25) {
                        EmptyView()
                    } minimumValueLabel: {
                        Text("Firm").font(.caption2)
                    } maximumValueLabel: {
                        Text("Light").font(.caption2)
                    }
                }
                .disabled(!settings.tapToSwitch)
                HStack {
                    Text(settings.tapCalibration == nil ? "Using default knock settings" : "Calibrated to your knocks")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Calibrate knocks…") { settings.onCalibrate?() }
                        .disabled(!settings.tapToSwitch)
                }
                #endif
                Toggle("⌃⌥Space switches pages", isOn: $settings.hotkeyEnabled)
                Text("Three pages: Music, Claude and Timer. The Claude page has Claude, Gemini and Grok sections; pick one at its top right. Each switch moves to the next page. You can also swipe sideways with two fingers on the open island, or click the dots.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Notch") {
                LabeledContent("Hover before opening") {
                    Slider(value: $settings.hoverDelay, in: 0...0.6, step: 0.05) { EmptyView() }
                    Text("\(Int(settings.hoverDelay * 1000)) ms")
                        .monospacedDigit()
                        .frame(width: 52, alignment: .trailing)
                }
            }
            Section("General") {
                Toggle("Open Nook at login", isOn: Binding(
                    get: { settings.launchAtLogin },
                    set: { settings.setLaunchAtLogin($0) }))
                if let err = settings.launchAtLoginError {
                    Text(err).font(.caption).foregroundStyle(.secondary)
                }
                Text("Nook's menu bar icon can hide behind the notch when the menu bar is full. Right-click the notch for Nook's menu.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            #if !APP_STORE
            UpdateSettingsSection(settings: settings)
            #endif
            Section {
                Text("Nook controls Spotify through macOS Automation. If the controls don't respond, allow Nook under System Settings → Privacy & Security → Automation → Spotify.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        // A fixed height: the grouped Form scrolls. Growing to fit made the window taller
        // than a 13" screen once the Timer and Updates sections were added.
        .frame(width: 440, height: Self.windowHeight)
    }
}
