import SwiftUI
import SoundMixerCore

struct MainView: View {
    enum Tab: String, CaseIterable { case apps = "Apps", outputs = "Outputs", inputs = "Inputs", settings = "Settings" }

    @ObservedObject var mixer: Mixer
    @State private var tab = Tab.apps

    var body: some View {
        VStack(spacing: 10) {
            Picker("Section", selection: $tab) {
                ForEach(Tab.allCases, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if mixer.permission != .granted { PermissionBanner(mixer: mixer) }

            ScrollView {
                VStack(spacing: 8) {
                    switch tab {
                    case .apps: AppsView(mixer: mixer)
                    case .outputs: OutputsView(mixer: mixer, autoEQ: mixer.autoEQ, displays: mixer.displays)
                    case .inputs: InputsView(mixer: mixer, meter: mixer.meter)
                    case .settings: SettingsView(mixer: mixer)
                    }
                }
                .padding(.bottom, 4)
            }
            .frame(height: 440)
        }
        .padding(12)
        .frame(width: 400)
        // The menu bar window is hidden, not destroyed, when dismissed, so onDisappear isn't enough
        // to release the microphone.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            mixer.meter.stop()
        }
        .onChange(of: tab) { _, new in if new != .inputs { mixer.meter.stop() } }
    }
}

private struct PermissionBanner: View {
    @ObservedObject var mixer: Mixer

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("SoundMixer needs permission to record system audio before it can control apps.")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if mixer.permission == .unknown {
                    Button("Allow…") { mixer.requestPermission() }
                }
                Button("Open Privacy Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
    }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) { content }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}

struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct IconButton: View {
    let symbol: String
    let label: String
    var active = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: 18, height: 18)
                .foregroundStyle(active ? Color.accentColor : .primary)
        }
        .buttonStyle(.borderless)
        .help(label)
        .accessibilityLabel(label)
    }
}
