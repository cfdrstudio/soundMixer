import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @ObservedObject var mixer: Mixer
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        Card {
            Toggle("Launch at login", isOn: Binding(get: { launchAtLogin }, set: { on in
                do {
                    if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    loginError = nil
                } catch {
                    loginError = error.localizedDescription
                }
                launchAtLogin = SMAppService.mainApp.status == .enabled
            }))
            if let loginError { Text(loginError).font(.caption).foregroundStyle(.red) }
        }
        Card {
            Toggle("Allow automation (soundmixer:// links)", isOn: $mixer.settings.allowAutomation)
            Text("Example: soundmixer://set-volume?app=Spotify&volume=50")
                .font(.caption).foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        Button("Quit SoundMixer") { NSApp.terminate(nil) }
    }
}
