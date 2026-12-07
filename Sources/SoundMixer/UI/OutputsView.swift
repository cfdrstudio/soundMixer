import SwiftUI
import UniformTypeIdentifiers
import SoundMixerCore

struct OutputsView: View {
    @ObservedObject var mixer: Mixer
    @ObservedObject var autoEQ: AutoEQStore
    @ObservedObject var displays: DisplaySpeakers
    @State private var correcting: String?  // device UID with the headphone search open

    var body: some View {
        Toggle("Switch to the highest device in this list when devices change", isOn: Binding(
            get: { mixer.settings.autoSwitchOutput },
            set: { on in
                mixer.settings.autoSwitchOutput = on
                if on { mixer.applyPriority() }
            }))
            .font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading)

        ForEach(mixer.settings.outputPriority, id: \.self) { uid in
            row(uid)
        }

        SectionTitle("DISPLAY SPEAKERS")
        if displays.displays.isEmpty {
            Card {
                HStack {
                    Text("No external display found.").foregroundStyle(.secondary)
                    Spacer()
                    Button("Rescan") { displays.refresh() }
                }
            }
        }
        ForEach(displays.displays) { display in
            Card {
                Text(display.name)
                HStack {
                    Image(systemName: "display")
                    Slider(value: Binding(get: { display.volume },
                                          set: { displays.setVolume($0, display: display.id) }), in: 0...1)
                        .accessibilityLabel("\(display.name) speaker volume")
                    Text("\(Int((display.volume * 100).rounded()))%").monospacedDigit().frame(width: 42, alignment: .trailing)
                }
                if !display.readable {
                    Text("This display didn't report its volume; check that DDC/CI is on in its menu.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ uid: String) -> some View {
        let device = mixer.outputs.first { $0.uid == uid }
        let stored = mixer.settings.devices[uid]
        let isDefault = uid == mixer.defaultOutputUID
        Card {
            HStack(spacing: 4) {
                IconButton(symbol: isDefault ? "largecircle.fill.circle" : "circle",
                           label: isDefault ? "Default output" : "Make default output", active: isDefault) {
                    if let device { mixer.setDefault(device, .output) }
                }
                .disabled(device == nil)
                Text(device?.name ?? stored?.name ?? uid).lineLimit(1)
                    .foregroundStyle(device == nil ? .secondary : .primary)
                if device == nil { Text("disconnected").font(.caption).foregroundStyle(.secondary) }
                Spacer()
                if device == nil {
                    IconButton(symbol: "trash", label: "Forget device") { mixer.forgetDevice(uid) }
                }
                IconButton(symbol: "chevron.up", label: "Raise priority") { mixer.movePriority(uid, by: -1) }
                IconButton(symbol: "chevron.down", label: "Lower priority") { mixer.movePriority(uid, by: 1) }
            }
            if let device {
                DeviceVolume(mixer: mixer, device: device, direction: .output, revision: mixer.volumeRevision)
                correctionControls(uid)
            }
        }
    }

    @ViewBuilder
    private func correctionControls(_ uid: String) -> some View {
        let stored = mixer.settings.devices[uid]
        HStack {
            Image(systemName: "headphones").foregroundStyle(.secondary)
            if let profile = stored?.correction {
                Toggle(profile.name, isOn: Binding(
                    get: { mixer.settings.devices[uid]?.correctionEnabled ?? false },
                    set: { mixer.settings.devices[uid]?.correctionEnabled = $0 }))
                    .lineLimit(1)
                Spacer()
                IconButton(symbol: "xmark.circle", label: "Remove correction") {
                    mixer.settings.devices[uid]?.correction = nil
                }
            } else {
                Text("No headphone correction").foregroundStyle(.secondary)
                Spacer()
            }
            Button(correcting == uid ? "Done" : "AutoEQ…") {
                correcting = correcting == uid ? nil : uid
            }
        }
        .font(.callout)
        if correcting == uid {
            HeadphoneSearch(autoEQ: autoEQ) { profile in
                mixer.settings.devices[uid]?.correction = profile
                mixer.settings.devices[uid]?.correctionEnabled = true
                correcting = nil
            }
        }
    }
}

private struct HeadphoneSearch: View {
    @ObservedObject var autoEQ: AutoEQStore
    let onPick: (CorrectionProfile) -> Void
    @State private var query = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField("Search headphone model", text: $query)
                .textFieldStyle(.roundedBorder)
            if autoEQ.loading { ProgressView().controlSize(.small) }
            if let error = autoEQ.error {
                Text(error).font(.caption).foregroundStyle(.red)
            }
            ForEach(AutoEQIndex.search(autoEQ.entries, query: query, limit: 8)) { entry in
                Button {
                    Task { if let p = await autoEQ.profile(for: entry) { onPick(p) } }
                } label: {
                    VStack(alignment: .leading) {
                        Text(entry.name)
                        Text(entry.source).font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            HStack {
                Text("\(autoEQ.entries.count) measurements from AutoEq")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Refresh") { Task { await autoEQ.load(refresh: true) } }
                Button("Import file…") { importFile() }
            }
            .controlSize(.small)
        }
        .task { await autoEQ.load() }
    }

    private func importFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText]
        panel.message = "Choose a ParametricEQ.txt file"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let name = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: " ParametricEQ", with: "")
        if let text = try? String(contentsOf: url, encoding: .utf8),
           let profile = CorrectionProfile.parse(text, name: name) {
            onPick(profile)
        } else {
            autoEQ.error = "That file has no parametric EQ filters."
        }
    }
}

/// Volume slider and mute button for a hardware device.
/// `revision` forces a re-read when the hardware value changes.
struct DeviceVolume: View {
    let mixer: Mixer
    let device: AudioDevice
    let direction: Direction
    let revision: Int

    var body: some View {
        let volume = device.volume(direction)
        let muted = device.isMuted(direction)
        HStack(spacing: 6) {
            if let muted {
                let symbol = direction == .output
                    ? (muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    : (muted ? "mic.slash.fill" : "mic.fill")
                IconButton(symbol: symbol, label: muted ? "Unmute" : "Mute", active: muted) {
                    mixer.setDeviceMuted(!muted, device, direction)
                }
            }
            if let volume {
                Slider(value: Binding(get: { volume }, set: { mixer.setDeviceVolume($0, device, direction) }), in: 0...1)
                    .accessibilityLabel("\(device.name) \(direction == .output ? "volume" : "input gain")")
                Text("\(Int((volume * 100).rounded()))%").monospacedDigit().foregroundStyle(.secondary)
                    .frame(width: 42, alignment: .trailing)
            } else {
                Text(direction == .output ? "No software volume on this device" : "No adjustable gain on this device")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
