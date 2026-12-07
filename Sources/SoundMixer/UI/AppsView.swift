import SwiftUI
import UniformTypeIdentifiers
import SoundMixerCore

struct AppsView: View {
    @ObservedObject var mixer: Mixer
    @State private var systemEQOpen = false

    var body: some View {
        Card {
            HStack {
                Image(systemName: "globe").frame(width: 24)
                Text("System-wide EQ")
                Spacer()
                Text(EQPresets.matching(mixer.settings.systemEQ)?.name ?? "Custom")
                    .foregroundStyle(.secondary)
                IconButton(symbol: "slider.vertical.3", label: "Edit system EQ", active: systemEQOpen) {
                    systemEQOpen.toggle()
                }
            }
            if systemEQOpen { EQEditor(gains: $mixer.settings.systemEQ) }
        }

        let apps = mixer.visibleApps
        if apps.isEmpty {
            Text("Apps appear here once they play audio.")
                .foregroundStyle(.secondary)
                .padding(.vertical, 20)
        }
        ForEach(apps, id: \.id) { app in
            AppRow(mixer: mixer, bundleID: app.id, name: app.name, playing: app.playing)
        }

        Button("Pin an app…", systemImage: "pin") { choosePinnedApp() }
            .buttonStyle(.borderless)
            .padding(.top, 4)
    }

    private func choosePinnedApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.message = "Choose apps to pre-configure"
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK { panel.urls.forEach { mixer.pin(applicationAt: $0) } }
    }
}

struct AppRow: View {
    @ObservedObject var mixer: Mixer
    let bundleID: String
    let name: String
    let playing: Bool
    @State private var eqOpen = false

    private var settings: AppSettings { mixer.appSettings(bundleID) }

    private func binding<T>(_ path: WritableKeyPath<AppSettings, T>) -> Binding<T> {
        Binding(get: { settings[keyPath: path] },
                set: { value in mixer.update(bundleID) { $0[keyPath: path] = value } })
    }

    private var icon: NSImage {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil) ?? NSImage()
        }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    var body: some View {
        let s = settings
        Card {
            HStack(spacing: 6) {
                Image(nsImage: icon).resizable().frame(width: 24, height: 24)
                Text(name).lineLimit(1)
                if playing {
                    Image(systemName: "waveform").foregroundStyle(.green).accessibilityLabel("Playing")
                }
                Spacer()
                routeMenu
                IconButton(symbol: "slider.vertical.3", label: "Equalizer", active: eqOpen || !EQ.isFlat(s.eq)) {
                    eqOpen.toggle()
                }
                IconButton(symbol: s.pinned ? "pin.fill" : "pin", label: s.pinned ? "Unpin" : "Pin", active: s.pinned) {
                    mixer.update(bundleID) { $0.pinned.toggle(); $0.name = name }
                }
            }
            HStack(spacing: 6) {
                IconButton(symbol: s.muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                           label: s.muted ? "Unmute" : "Mute", active: s.muted) {
                    mixer.update(bundleID) { $0.muted.toggle() }
                }
                Slider(value: Binding(
                    get: { settings.volume },
                    // Snap to 100% so it is easy to get back to untouched audio.
                    set: { v in mixer.update(bundleID) { $0.volume = abs(v - 1) < 0.06 ? 1 : v } }
                ), in: 0...AppSettings.maxVolume)
                .accessibilityLabel("\(name) volume")
                Text("\(Int((s.volume * 100).rounded()))%")
                    .monospacedDigit()
                    .foregroundStyle(s.volume > 1 ? .orange : .secondary)
                    .frame(width: 42, alignment: .trailing)
            }
            if let error = mixer.errors[bundleID] {
                Text(error).font(.caption).foregroundStyle(.red)
            }
            if eqOpen { EQEditor(gains: binding(\.eq)) }
        }
        .contextMenu {
            Button("Reset to defaults") {
                mixer.update(bundleID) { s in
                    let pinned = s.pinned
                    s = AppSettings(name: s.name)
                    s.pinned = pinned
                }
            }
        }
    }

    private var routeMenu: some View {
        let chosen = settings.outputUIDs
        let connected = Set(mixer.outputs.map(\.uid))
        let label: String
        if chosen.isEmpty { label = "Default" }
        else if chosen.count > 1 { label = "\(chosen.count) devices" }
        else { label = mixer.settings.devices[chosen[0]]?.name ?? "1 device" }

        return Menu {
            Toggle("Follow system default", isOn: Binding(
                get: { chosen.isEmpty },
                set: { _ in mixer.update(bundleID) { $0.outputUIDs = [] } }))
            Divider()
            ForEach(mixer.outputs) { device in
                Toggle(device.name, isOn: Binding(
                    get: { chosen.contains(device.uid) },
                    set: { on in mixer.update(bundleID) {
                        if on { $0.outputUIDs.append(device.uid) }
                        else { $0.outputUIDs.removeAll { $0 == device.uid } }
                    } }))
            }
            // Keep disconnected choices visible so they can be removed.
            ForEach(chosen.filter { !connected.contains($0) }, id: \.self) { uid in
                Button("Remove \(mixer.settings.devices[uid]?.name ?? uid) (disconnected)") {
                    mixer.update(bundleID) { $0.outputUIDs.removeAll { $0 == uid } }
                }
            }
        } label: {
            Text(label).lineLimit(1)
        }
        .menuStyle(.borderlessButton)
        .frame(maxWidth: 120)
        .fixedSize(horizontal: true, vertical: false)
        .help("Output devices for \(name)")
    }
}

struct EQEditor: View {
    @Binding var gains: [Double]

    var body: some View {
        VStack(spacing: 6) {
            Menu(EQPresets.matching(gains)?.name ?? "Custom") {
                ForEach(EQPresets.categories, id: \.self) { category in
                    Section(category) {
                        ForEach(EQPresets.all.filter { $0.category == category }) { preset in
                            Button(preset.name) { gains = preset.gains }
                        }
                    }
                }
            }
            HStack(spacing: 0) {
                ForEach(EQ.frequencies.indices, id: \.self) { i in
                    VStack(spacing: 2) {
                        Text(gains[i] == 0 ? "0" : String(format: "%+.0f", gains[i]))
                            .font(.system(size: 9)).monospacedDigit()
                        BandSlider(value: Binding(get: { gains[i] }, set: { gains[i] = $0 }))
                            .accessibilityLabel("\(Int(EQ.frequencies[i])) hertz")
                        Text(label(EQ.frequencies[i])).font(.system(size: 9)).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func label(_ f: Double) -> String {
        f >= 1000 ? "\(Int(f / 1000))k" : "\(Int(f))"
    }
}

/// A vertical -12…+12 dB slider. Double-click resets.
private struct BandSlider: View {
    @Binding var value: Double
    private let height: CGFloat = 90

    var body: some View {
        let range = EQ.gainRange
        let fraction = (value - range.lowerBound) / (range.upperBound - range.lowerBound)
        ZStack {
            Capsule().fill(.quaternary).frame(width: 4)
            Rectangle().fill(.secondary).frame(width: 10, height: 1)
            Circle().fill(Color.accentColor).frame(width: 12, height: 12)
                .offset(y: (0.5 - fraction) * (height - 12))
        }
        .frame(width: 22, height: height)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { g in
            let f = 1 - (g.location.y - 6) / (height - 12)
            let v = range.lowerBound + min(max(f, 0), 1) * (range.upperBound - range.lowerBound)
            value = v.rounded()
        })
        .simultaneousGesture(TapGesture(count: 2).onEnded { value = 0 })
        .accessibilityElement()
        .accessibilityValue("\(Int(value)) decibels")
        .accessibilityAdjustableAction { direction in
            let step: Double = direction == .increment ? 1 : -1
            value = min(max(value + step, range.lowerBound), range.upperBound)
        }
    }
}
