#if !APP_STORE
import SwiftUI

/// Settings > Updates: auto-check toggle, status, Check now / Update buttons.
struct UpdateSettingsSection: View {
    @Bindable var settings: SettingsStore

    var body: some View {
        Section("Updates") {
            Toggle("Check for updates automatically", isOn: $settings.autoCheckUpdates)
        }
    }
}
#endif
