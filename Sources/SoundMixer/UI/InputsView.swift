import SwiftUI

struct InputsView: View {
    @ObservedObject var mixer: Mixer
    @ObservedObject var meter: InputMeter

    var body: some View {
        if mixer.inputs.isEmpty {
            Text("No input devices.").foregroundStyle(.secondary)
        }
        if meter.denied {
            Text("Microphone access is off for SoundMixer. Turn it on in System Settings › Privacy & Security › Microphone.")
                .font(.caption).foregroundStyle(.red)
        }
        ForEach(mixer.inputs) { device in
            let isDefault = device.uid == mixer.defaultInputUID
            let watching = meter.deviceUID == device.uid
            Card {
                HStack {
                    IconButton(symbol: isDefault ? "largecircle.fill.circle" : "circle",
                               label: isDefault ? "Default input" : "Make default input", active: isDefault) {
                        mixer.setDefault(device, .input)
                    }
                    Text(device.name).lineLimit(1)
                    Spacer()
                    Button(watching ? "Stop meter" : "Meter") { meter.toggle(device) }
                        .controlSize(.small)
                }
                DeviceVolume(mixer: mixer, device: device, direction: .input, revision: mixer.volumeRevision)
                if watching {
                    GeometryReader { geo in
                        // -60 dB…0 dB across the bar.
                        let db = 20 * log10(Double(max(meter.level, 0.000_001)))
                        let fraction = min(max((db + 60) / 60, 0), 1)
                        ZStack(alignment: .leading) {
                            Capsule().fill(.quaternary)
                            Capsule().fill(db > -3 ? .red : db > -12 ? .yellow : .green)
                                .frame(width: geo.size.width * fraction)
                        }
                    }
                    .frame(height: 6)
                    .accessibilityLabel("Input level")
                }
            }
        }
    }
}
