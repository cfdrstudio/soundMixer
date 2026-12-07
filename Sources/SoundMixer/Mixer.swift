import AppKit
import Combine
import CoreAudio
import SoundMixerCore

/// Owns the settings and keeps the audio graph matching them.
@MainActor
final class Mixer: ObservableObject {
    static let shared = Mixer()

    /// How long a tap is kept after an app goes quiet, to ride over gaps between tracks.
    private static let idleGrace: TimeInterval = 20

    @Published var settings: Settings {
        didSet {
            guard settings != oldValue else { return }
            scheduleSave()
            reconcile()
        }
    }
    @Published private(set) var devices: [AudioDevice] = []
    @Published private(set) var defaultOutputUID: String?
    @Published private(set) var defaultInputUID: String?
    @Published private(set) var apps: [String: AudioApp] = [:]
    @Published private(set) var permission = AudioCapturePermission.status
    @Published private(set) var errors: [String: String] = [:]  // by bundle ID
    /// Bumped when a hardware volume or mute changes, so sliders re-read it.
    @Published private(set) var volumeRevision = 0

    let autoEQ = AutoEQStore()
    let displays = DisplaySpeakers()
    let meter = InputMeter()

    private var taps: [String: AppTap] = [:]
    private var lastPlayed: [String: Date] = [:]
    private var systemListeners: [PropertyListener] = []
    private var deviceListeners: [PropertyListener] = []
    private var processListeners: [AudioID: PropertyListener] = [:]
    private var restoring: Set<String> = []  // device UIDs whose saved volume is being re-applied
    private var saveWork: DispatchWorkItem?
    private var timer: Timer?
    private var started = false

    private init() { settings = Storage.load() }

    func start() {
        guard !started else { return }
        started = true
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice,
                         kAudioHardwarePropertyDefaultInputDevice] {
            systemListeners.append(PropertyListener(.system, AudioID.address(selector)) { [weak self] in
                MainActor.assumeIsolated { self?.refreshDevices() }
            })
        }
        systemListeners.append(PropertyListener(.system, AudioID.address(kAudioHardwarePropertyProcessObjectList)) { [weak self] in
            MainActor.assumeIsolated { self?.refreshProcesses() }
        })
        refreshDevices(initial: true)
        refreshProcesses()
        displays.refresh()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.displays.refresh() }
        }
        // Catches permission granted in System Settings and expires idle taps.
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        if permission == .unknown { requestPermission() }
    }

    func shutdown() {
        taps.values.forEach { $0.stop() }
        taps.removeAll()
        meter.stop()
        saveWork?.cancel()
        Storage.save(settings)
    }

    func requestPermission() {
        AudioCapturePermission.request { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private func tick() {
        let status = AudioCapturePermission.status
        if status != permission { permission = status }
        refreshProcesses()
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { if let self { Storage.save(self.settings) } }
        }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    // MARK: - Devices

    var outputs: [AudioDevice] { devices.filter(\.hasOutput) }
    var inputs: [AudioDevice] { devices.filter(\.hasInput) }
    var defaultOutput: AudioDevice? { outputs.first { $0.uid == defaultOutputUID } }

    private func refreshDevices(initial: Bool = false) {
        let previous = Set(devices.map(\.uid))
        let now = AudioDevice.all()
        let connected = Set(now.map(\.uid))
        let added = connected.subtracting(previous)
        let changed = connected != previous
        if now != devices { devices = now }
        let out = AudioDevice.defaultID(.output), inp = AudioDevice.defaultID(.input)
        defaultOutputUID = now.first { $0.id == out }?.uid
        defaultInputUID = now.first { $0.id == inp }?.uid

        var updated = settings
        for d in now where d.hasOutput {
            if updated.devices[d.uid] == nil { updated.devices[d.uid] = DeviceSettings(name: d.name) }
            updated.devices[d.uid]?.name = d.name
            if !updated.outputPriority.contains(d.uid) { updated.outputPriority.append(d.uid) }
        }

        for d in now where d.hasOutput && added.contains(d.uid) {
            if initial { rememberVolume(of: d, in: &updated) } else { restoreVolume(of: d) }
        }
        settings = updated

        if changed {
            observeVolumes()
            if let uid = meter.deviceUID, !connected.contains(uid) { meter.stop() }
            if settings.autoSwitchOutput { applyPriority() }
        }
        reconcile()
    }

    func applyPriority() {
        let connected = Set(outputs.map(\.uid))
        guard let uid = Routing.preferredOutput(priority: settings.outputPriority, connected: connected),
              let device = outputs.first(where: { $0.uid == uid }),
              AudioDevice.defaultID(.output) != device.id else { return }
        device.makeDefault(.output)
    }

    private func observeVolumes() {
        deviceListeners = devices.flatMap { d -> [PropertyListener] in
            let output = d.volumeAddresses(.output) + d.muteAddresses(.output)
            let input = d.volumeAddresses(.input) + d.muteAddresses(.input)
            return output.map { address in
                PropertyListener(d.id, address) { [weak self] in
                    MainActor.assumeIsolated { self?.hardwareVolumeChanged(d) }
                }
            } + input.map { address in
                PropertyListener(d.id, address) { [weak self] in
                    MainActor.assumeIsolated { self?.volumeRevision += 1 }
                }
            }
        }
    }

    private func hardwareVolumeChanged(_ device: AudioDevice) {
        volumeRevision += 1
        guard !restoring.contains(device.uid) else { return }
        var updated = settings
        rememberVolume(of: device, in: &updated)
        settings = updated
    }

    private func rememberVolume(of d: AudioDevice, in s: inout Settings) {
        if let v = d.volume(.output) { s.devices[d.uid]?.volume = v }
        if let m = d.isMuted(.output) { s.devices[d.uid]?.muted = m }
    }

    /// macOS applies its own volume shortly after a device appears, so wait before restoring ours.
    private func restoreVolume(of device: AudioDevice) {
        guard let saved = settings.devices[device.uid] else { return }
        restoring.insert(device.uid)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            MainActor.assumeIsolated {
                if let v = saved.volume { device.setVolume(v, .output) }
                if let m = saved.muted { device.setMuted(m, .output) }
                self?.restoring.remove(device.uid)
                self?.volumeRevision += 1
            }
        }
    }

    func setDeviceVolume(_ v: Double, _ device: AudioDevice, _ direction: Direction) {
        device.setVolume(v, direction)
        volumeRevision += 1
    }

    func setDeviceMuted(_ m: Bool, _ device: AudioDevice, _ direction: Direction) {
        device.setMuted(m, direction)
        volumeRevision += 1
    }

    func setDefault(_ device: AudioDevice, _ direction: Direction) {
        device.makeDefault(direction)
    }

    func movePriority(_ uid: String, by offset: Int) {
        guard let i = settings.outputPriority.firstIndex(of: uid) else { return }
        let j = min(max(i + offset, 0), settings.outputPriority.count - 1)
        settings.outputPriority.swapAt(i, j)
        if settings.autoSwitchOutput { applyPriority() }
    }

    func forgetDevice(_ uid: String) {
        settings.devices[uid] = nil
        settings.outputPriority.removeAll { $0 == uid }
    }

    // MARK: - Apps

    private func refreshProcesses() {
        let ids = Set(AudioProcesses.objectIDs())
        processListeners = processListeners.filter { ids.contains($0.key) }
        for id in ids where processListeners[id] == nil {
            processListeners[id] = PropertyListener(id, AudioID.address(kAudioProcessPropertyIsRunningOutput)) { [weak self] in
                MainActor.assumeIsolated { self?.refreshProcesses() }
            }
        }
        let snapshot = AudioProcesses.snapshot()
        for (key, app) in snapshot where app.isPlaying { lastPlayed[key] = Date() }
        lastPlayed = lastPlayed.filter { snapshot[$0.key] != nil }
        if snapshot != apps { apps = snapshot }
        reconcile()
    }

    /// Apps to show: anything that has played this session, plus anything configured.
    var visibleApps: [(id: String, name: String, playing: Bool)] {
        var ids = Set(lastPlayed.keys)
        for (id, s) in settings.apps where s.pinned || !s.isPassthrough { ids.insert(id) }
        return ids.map { id in
            (id, apps[id]?.name ?? settings.apps[id]?.name ?? id, apps[id]?.isPlaying ?? false)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func appSettings(_ bundleID: String) -> AppSettings {
        settings.apps[bundleID] ?? AppSettings(name: apps[bundleID]?.name ?? bundleID)
    }

    func update(_ bundleID: String, _ change: (inout AppSettings) -> Void) {
        var s = appSettings(bundleID)
        change(&s)
        // Unpinned apps at their defaults need no entry.
        settings.apps[bundleID] = (s.isPassthrough && !s.pinned) ? nil : s
    }

    func pin(applicationAt url: URL) {
        guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { return }
        let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        update(id) { $0.pinned = true; $0.name = name }
    }

    // MARK: - Audio graph

    private func reconcile() {
        guard started else { return }
        var wanted: Set<String> = []
        let outputs = outputs
        let connected = Set(outputs.map(\.uid))
        let systemFlat = EQ.isFlat(settings.systemEQ)
        var newErrors: [String: String] = [:]

        if permission == .granted {
            for (bundleID, app) in apps {
                let s = appSettings(bundleID)
                let targets = Routing.targets(chosen: s.outputUIDs, connected: connected, defaultUID: defaultOutputUID)
                let devices = targets.compactMap { uid in outputs.first { $0.uid == uid } }
                guard !devices.isEmpty else { continue }
                let corrected = devices.contains { settings.devices[$0.uid]?.activeCorrection != nil }
                let needed = !s.isPassthrough || !systemFlat || corrected
                let recent = lastPlayed[bundleID].map { Date().timeIntervalSince($0) < Self.idleGrace } ?? false
                // Keep an existing tap even at default settings, so dragging a slider doesn't click.
                guard app.isPlaying || recent, needed || taps[bundleID] != nil else { continue }
                wanted.insert(bundleID)

                let signature = AppTap.Signature(processIDs: app.processIDs, outputUIDs: devices.map(\.uid),
                                                 sampleRates: devices.map(\.sampleRate))
                if let tap = taps[bundleID], tap.signature == signature {
                    configure(tap, s)
                    continue
                }
                taps.removeValue(forKey: bundleID)?.stop()
                do {
                    let tap = try AppTap(name: app.name, signature: signature, outputs: devices)
                    configure(tap, s)
                    try tap.run()
                    taps[bundleID] = tap
                    log.info("Tapping \(bundleID, privacy: .public) → \(signature.outputUIDs.joined(separator: ", "), privacy: .public)")
                } catch {
                    newErrors[bundleID] = error.localizedDescription
                    log.error("\(bundleID, privacy: .public): \(error.localizedDescription, privacy: .public)")
                }
            }
        }

        for key in taps.keys where !wanted.contains(key) {
            taps.removeValue(forKey: key)?.stop()
            log.info("Released \(key, privacy: .public)")
        }
        if newErrors != errors { errors = newErrors }
    }

    private func configure(_ tap: AppTap, _ app: AppSettings) {
        let rate = tap.sampleRate
        let shared = EQ.filters(for: app.eq) + EQ.filters(for: settings.systemEQ)
        for (uid, dsp) in tap.processors {
            let correction = settings.devices[uid]?.activeCorrection
            let preamp = pow(10, (correction?.preampDB ?? 0) / 20)
            let gain = app.muted ? 0 : app.volume * preamp
            let filters = (shared + (correction?.filters ?? [])).map { Biquad($0, sampleRate: rate) }
            dsp.update(gain: Float(gain), filters: filters)
        }
    }

    // MARK: - Automation

    func handle(_ url: URL) {
        guard settings.allowAutomation else { return log.notice("Automation is turned off; ignoring URL") }
        guard let command = URLCommand(url: url) else { return log.notice("Unrecognised URL command") }

        func appID(_ query: String) -> String? {
            let known = apps.map { ($0.key, $0.value.name) } + settings.apps.map { ($0.key, $0.value.name) }
            if let hit = known.first(where: { $0.0.caseInsensitiveCompare(query) == .orderedSame
                    || $0.1.caseInsensitiveCompare(query) == .orderedSame }) { return hit.0 }
            // A bundle ID can be configured before the app has ever played.
            return query.contains(".") ? query : nil
        }
        func device(_ query: String?, _ list: [AudioDevice], _ fallback: String?) -> AudioDevice? {
            guard let query else { return list.first { $0.uid == fallback } }
            return list.first { $0.uid == query || $0.name.caseInsensitiveCompare(query) == .orderedSame }
        }

        switch command {
        case let .setVolume(a, percent):
            if let id = appID(a) { update(id) { $0.volume = percent / 100 } }
        case let .stepVolume(a, delta):
            if let id = appID(a) { update(id) { $0.volume = min(max($0.volume + delta / 100, 0), AppSettings.maxVolume) } }
        case let .mute(a, action):
            if let id = appID(a) { update(id) { $0.muted = action == .toggle ? !$0.muted : action == .mute } }
        case let .setEQ(a, preset):
            guard let p = EQPresets.named(preset) else { return }
            if let a { if let id = appID(a) { update(id) { $0.eq = p.gains } } }
            else { settings.systemEQ = p.gains }
        case let .route(a, names):
            let uids = names.compactMap { device($0, outputs, nil)?.uid }
            // Don't silently fall back to the default because of a typo.
            guard uids.count == names.count, let id = appID(a) else { return }
            update(id) { $0.outputUIDs = uids }
        case let .reset(a):
            if let id = appID(a) { update(id) { s in
                let pinned = s.pinned
                s = AppSettings(name: s.name)
                s.pinned = pinned
            } }
        case let .setOutput(d):
            if let d = device(d, outputs, nil) { setDefault(d, .output) }
        case let .setDeviceVolume(d, percent):
            if let d = device(d, outputs, defaultOutputUID) { setDeviceVolume(percent / 100, d, .output) }
        case let .setInput(d):
            if let d = device(d, inputs, nil) { setDefault(d, .input) }
        case let .setInputGain(d, percent):
            if let d = device(d, inputs, defaultInputUID) { setDeviceVolume(percent / 100, d, .input) }
        case let .setDisplayVolume(percent):
            for d in displays.displays { displays.setVolume(percent / 100, display: d.id) }
        }
    }
}
