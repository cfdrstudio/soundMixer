import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// The mixer in an ordinary window, for when the menu bar icon is crowded out by the notch.
    private var window: NSWindow?

    private func showWindow() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: MainView(mixer: .shared)))
            w.title = "SoundMixer"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Opened by the user, as opposed to at login or by an automation URL.
    private var openedByUser: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == kAEOpenApplication else { return false }
        return event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue != keyAELaunchedAsLogInItem
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        Mixer.shared.start()
        if openedByUser { showWindow() }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        Mixer.shared.start()  // a URL can arrive before didFinishLaunching
        urls.forEach(Mixer.shared.handle)
    }

    func applicationWillTerminate(_ notification: Notification) {
        Mixer.shared.shutdown()
    }
}

@main
struct SoundMixerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra("SoundMixer", systemImage: "slider.vertical.3") {
            MainView(mixer: .shared)
        }
        .menuBarExtraStyle(.window)
    }
}
