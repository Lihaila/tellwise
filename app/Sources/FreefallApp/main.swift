import AppKit
import Carbon
import Combine
import FreefallClient
import FreefallCore
import SwiftUI

// Tellwise: menu-bar app. The companion lives on screen; this shell is the quiet
// utility around it (popover, onboarding, settings, history).
//
//   Freefall.app                      normal launch
//   FreefallApp --shot popover|onboarding|settings|history [--theme light|dark] [--frame-file PATH]
//                                     render one window with sample data for screenshots
//                                     (no brain connection, no microphone, no prompts)

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    let state = AppState.shared
    var statusItem: NSStatusItem?
    let popover = NSPopover()
    var windows: [String: NSWindow] = [:]
    var hotkey: Hotkey?
    var talkKeyObserver: AnyCancellable?
    var labelObserver: Any?

    func applicationDidFinishLaunching(_ n: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = StatusIcon.image(running: false)
        item.button?.target = self
        item.button?.action = #selector(togglePopover)
        item.button?.setAccessibilityLabel("Tellwise")
        statusItem = item

        popover.behavior = .transient
        popover.delegate = self
        popover.contentViewController = NSHostingController(rootView: PopoverView(
            state: state, openSettings: { [weak self] in self?.show("settings") }, openHistory: { [weak self] in self?.show("history") }))

        state.overlay.model.visible = state.showBuddy
        state.overlay.model.followPointer = state.followCursor
        state.overlay.show()
        labelObserver = state.$label.sink { [weak self] s in
            self?.statusItem?.button?.image = StatusIcon.image(running: s != .idle)
            self?.statusItem?.button?.setAccessibilityLabel(s == .idle ? "Tellwise" : L("Tellwise, \(s.word)"))
        }

        talkKeyObserver = state.$talkKey.sink { [weak self] key in
            guard let self else { return }
            self.hotkey = nil  // unregister the old chord first
            self.hotkey = Hotkey(keyCode: UInt32(kVK_Space), modifiers: key.carbonModifiers,
                                 down: { [weak self] in self?.state.startListening() },
                                 up: { [weak self] in self?.state.stopListening() })
        }
        if !state.onboarded { show("onboarding") } else { state.connect() }
    }

    func applicationWillTerminate(_ n: Notification) {
        state.session?.close()
        state.brain.stop()  // only stops a brain this app started
    }

    @objc func togglePopover() {
        guard let b = statusItem?.button else { return }
        if popover.isShown { popover.performClose(nil) } else { popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY) }
    }

    func show(_ name: String) {
        popover.performClose(nil)
        if let w = windows[name] {
            w.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let w = AppWindows.make(name, state: state) { [weak self] in
            self?.windows[name]?.close()
            self?.state.connect()
        }
        w.isReleasedWhenClosed = false
        w.center()
        windows[name] = w
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

enum AppWindows {
    static func make(_ name: String, state: AppState, onboardingDone: @escaping () -> Void = {}) -> NSWindow {
        let view: AnyView
        var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable]
        var title = "Tellwise"
        switch name {
        case "onboarding":
            view = AnyView(OnboardingView(state: state, finish: onboardingDone))
            style.insert(.fullSizeContentView)
        case "settings":
            view = AnyView(SettingsView(state: state))
            title = L("Settings")
            style.insert(.fullSizeContentView)
        case "history":
            view = AnyView(HistoryView(state: state))
            title = L("History")
            style.insert(.fullSizeContentView)
        default:
            view = AnyView(PopoverView(state: state).background(.regularMaterial))
        }
        let host = NSHostingController(rootView: view)
        let w = NSWindow(contentViewController: host)
        w.styleMask = style
        w.title = title
        if name == "onboarding" {
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
        }
        if name == "settings" || name == "history" {
            // Quiet chrome like the mock: no visible title, content runs under the bar.
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
        }
        return w
    }
}

/// Menu-bar icon: Speech-bubble outline as a template image, plus a canopy dot while a task runs.
enum StatusIcon {
    /// Always a template image, so macOS tints it for a light or dark menu bar.
    /// Busy: the bubble is filled and the pointer cut out of it.
    static func image(running: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let img = NSImage(size: size, flipped: true) { _ in
            let bubble = NSBezierPath(roundedRect: NSRect(x: 1.5, y: 2.5, width: 15, height: 10.5), xRadius: 4, yRadius: 4)
            bubble.move(to: NSPoint(x: 4.2, y: 12.5))
            bubble.line(to: NSPoint(x: 3.4, y: 16.2))
            bubble.line(to: NSPoint(x: 7.6, y: 12.9))
            bubble.lineWidth = 1.3
            bubble.lineJoinStyle = .round
            let arrow = NSBezierPath()
            arrow.move(to: NSPoint(x: 8, y: 4.6))
            arrow.line(to: NSPoint(x: 8, y: 10.8))
            arrow.line(to: NSPoint(x: 9.6, y: 9.3))
            arrow.line(to: NSPoint(x: 10.7, y: 11.4))
            arrow.line(to: NSPoint(x: 11.7, y: 10.9))
            arrow.line(to: NSPoint(x: 10.7, y: 8.9))
            arrow.line(to: NSPoint(x: 12.8, y: 8.9))
            arrow.close()
            NSColor.black.set()
            if running {
                bubble.fill()
                NSGraphicsContext.current?.compositingOperation = .destinationOut
                arrow.fill()
                NSGraphicsContext.current?.compositingOperation = .sourceOver
            } else {
                bubble.stroke()
                arrow.fill()
            }
            return true
        }
        img.isTemplate = true
        return img
    }
}

/// Global hotkey with press and release (push to talk), via Carbon.
final class Hotkey {
    var ref: EventHotKeyRef?
    var handler: EventHandlerRef?
    let down: () -> Void
    let up: () -> Void

    init(keyCode: UInt32, modifiers: UInt32, down: @escaping () -> Void, up: @escaping () -> Void) {
        self.down = down
        self.up = up
        var types = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                     EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        let me = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, data in
            guard let data, let event else { return noErr }
            let hk = Unmanaged<Hotkey>.fromOpaque(data).takeUnretainedValue()
            if GetEventKind(event) == UInt32(kEventHotKeyPressed) { hk.down() } else { hk.up() }
            return noErr
        }, 2, &types, me, &handler)
        RegisterEventHotKey(keyCode, modifiers, EventHotKeyID(signature: OSType(0x4646_4C4C), id: 1), GetApplicationEventTarget(), 0, &ref)
    }

    deinit {
        if let ref { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
    }
}

// MARK: - Entry

let argv = CommandLine.arguments
let app = NSApplication.shared
if let i = argv.firstIndex(of: "--shot"), i + 1 < argv.count {
    Shots.run(name: argv[i + 1], argv: argv)
} else {
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
