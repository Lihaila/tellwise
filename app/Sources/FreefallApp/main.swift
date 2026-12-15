import AppKit
import Carbon
import Combine
import FreefallClient
import FreefallCore
import SwiftUI

// Tellwise: menu-bar app. The companion lives on screen; this shell is the quiet
// utility around it (popover, onboarding, settings, history).
//
//   Tellwise.app                      normal launch
//   FreefallApp --shot popover|onboarding|settings|history [--theme light|dark] [--live] [--icon PATH] [--frame-file PATH]
//                                     render one window with sample data for screenshots
//                                     (no brain connection, no microphone, no prompts)

final class MenuBarPanel: NSPanel {
    var onEscape: (() -> Void)?

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 320),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        level = .statusBar
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}

private struct PopoverHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 { value = next }
    }
}

private struct MenuBarPopoverContainer: View {
    @ObservedObject var state: AppState
    var openSettings: () -> Void
    var openHistory: () -> Void
    var maxHeight: CGFloat
    var onHeightChange: (CGFloat) -> Void

    var body: some View {
        let solid = Theme.Accessibility.reduceTransparency || Theme.Accessibility.increaseContrast
        ScrollView(.vertical, showsIndicators: false) {
            PopoverView(state: state, openSettings: openSettings, openHistory: openHistory)
                .fixedSize(horizontal: false, vertical: true)
                .background(GeometryReader { g in
                    Color.clear.preference(key: PopoverHeightKey.self, value: g.size.height)
                })
        }
        .frame(width: 360)
        .frame(maxHeight: maxHeight)
        .background {
            if solid {
                RoundedRectangle(cornerRadius: Theme.Radius.popover, style: .continuous).fill(P.surface)
            } else {
                RoundedRectangle(cornerRadius: Theme.Radius.popover, style: .continuous).fill(.regularMaterial)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.popover, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.popover, style: .continuous)
                .stroke(P.hairline, lineWidth: 0.75)
        )
        .onPreferenceChange(PopoverHeightKey.self) { h in
            if h > 0 { onHeightChange(h) }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let state = AppState.shared
    var statusItem: NSStatusItem?
    let panel = MenuBarPanel()
    private var panelHost: NSHostingController<MenuBarPopoverContainer>?
    var pinnedTopY: CGFloat = 0
    var panelMaxHeight: CGFloat = 680
    var lastMeasuredHeight: CGFloat = 340
    var outsideClickMonitor: Any?
    var windows: [String: NSWindow] = [:]
    var talkMonitor: TalkHotkeyMonitor?
    var talkKeyObserver: AnyCancellable?
    var labelObserver: AnyCancellable?
    var captureVisibilityObserver: AnyCancellable?

    func applicationDidFinishLaunching(_ n: Notification) {
        installMainMenu()
        Apps.trackExternalApps()

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = StatusIcon.image(running: false)
        item.button?.target = self
        item.button?.action = #selector(togglePopover)
        item.button?.setAccessibilityLabel("Tellwise")
        statusItem = item

        panel.delegate = self
        panel.onEscape = { [weak self] in self?.closePopover() }
        panel.sharingType = state.letModelSeeFreefall ? .readOnly : .none
        captureVisibilityObserver = state.$letModelSeeFreefall.sink { [weak self] visible in
            self?.panel.sharingType = visible ? .readOnly : .none
        }

        state.onTaskSubmitted = { [weak self] in
            guard let self else { return }
            self.closePopover()
            let hasVisibleWindow = self.windows.values.contains { $0.isVisible }
            if !hasVisibleWindow {
                NSApp.hide(nil)
            }
        }
        state.onOpenSettings = { [weak self] pane in
            guard let self else { return }
            self.state.settingsPane = pane
            self.show("settings")
        }

        state.overlay.model.visible = state.showBuddy
        state.overlay.model.followPointer = state.followCursor
        state.overlay.model.onStop = { [weak self] in self?.state.stop() }
        state.overlay.show()
        labelObserver = state.$label.sink { [weak self] s in
            self?.statusItem?.button?.image = StatusIcon.image(running: s != .idle)
            self?.statusItem?.button?.setAccessibilityLabel(s == .idle ? "Tellwise" : L("Tellwise, \(s.word)"))
        }

        talkKeyObserver = Publishers.CombineLatest4(state.$talkKey, state.$customTalkKeyCode, state.$customTalkModifiers, state.$talkMode)
            .sink { [weak self] key, code, mods, mode in
                guard let self else { return }
                self.talkMonitor = nil  // unregister old shortcut first
                let mon = TalkHotkeyMonitor(
                    key: key, customCode: code, customMods: mods, toggleMode: mode == "toggle",
                    down: { [weak self] in self?.state.startListening() },
                    up: { [weak self] in self?.state.stopListening() },
                    onToggle: { [weak self] in
                        guard let self else { return }
                        self.state.setLive(!self.state.live)
                    }
                )
                self.talkMonitor = mon
                self.state.hotkeyConflict = mon.conflict
            }
        if !state.onboarded {
            show("onboarding")
        } else {
            state.connect()
            if UserDefaults.standard.bool(forKey: "reopenToSettings") {
                UserDefaults.standard.removeObject(forKey: "reopenToSettings")
                show("settings")
            }
        }
    }

    func applicationWillTerminate(_ n: Notification) {
        removeOutsideClickMonitor()
        state.session?.close()
        state.brain.stop()  // only stops a brain this app started
    }

    func windowDidResignKey(_ notification: Notification) {
        guard (notification.object as? NSWindow) === panel, panel.isVisible else { return }
        if let btnWin = statusItem?.button?.window, btnWin.frame.contains(NSEvent.mouseLocation) {
            return  // togglePopover() is handling this click
        }
        closePopover()
    }

    private func installOutsideClickMonitor() {
        removeOutsideClickMonitor()
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, self.panel.isVisible else { return }
            let loc = NSEvent.mouseLocation
            if self.panel.frame.contains(loc) { return }
            if let btnWin = self.statusItem?.button?.window, btnWin.frame.contains(loc) { return }
            self.closePopover()
        }
    }

    private func removeOutsideClickMonitor() {
        if let mon = outsideClickMonitor {
            NSEvent.removeMonitor(mon)
            outsideClickMonitor = nil
        }
    }

    private func closePopover() {
        removeOutsideClickMonitor()
        panel.orderOut(nil)
    }

    private func layoutPanel(height rawHeight: CGFloat, repositionX: Bool) {
        let clampedH = min(max(rawHeight, 180), panelMaxHeight)
        lastMeasuredHeight = clampedH
        let width: CGFloat = 360
        let screen = statusItem?.button?.window?.screen ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var x = panel.frame.origin.x
        if repositionX {
            let btnFrame = statusItem?.button?.window?.frame
            let anchorMidX = btnFrame?.midX ?? (visible.maxX - width / 2 - 12)
            x = min(max(anchorMidX - width / 2, visible.minX + 8), visible.maxX - width - 8)
        }
        // Pin the top edge directly under the menu bar so dynamic height changes
        // expand downward and never creep upward above the menu bar.
        let topY = min(pinnedTopY, visible.maxY - 4)
        let y = max(visible.minY + 8, topY - clampedH)
        let finalH = min(clampedH, max(160, topY - y))
        let target = NSRect(x: x.rounded(), y: y.rounded(), width: width, height: finalH.rounded())
        if abs(panel.frame.origin.x - target.origin.x) > 0.5
            || abs(panel.frame.origin.y - target.origin.y) > 0.5
            || abs(panel.frame.height - target.height) > 0.5
            || abs(panel.frame.width - target.width) > 0.5
        {
            panel.setFrame(target, display: true)
        }
    }

    /// Standard App, Edit and Window menus so Cmd+V/C/X/A/Z/W/Q work in every
    /// TextField and SecureField (accessory apps have no default main menu).
    private func installMainMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "Tellwise")
        let settingsItem = NSMenuItem(title: L("Settings"), action: #selector(openSettingsMenu), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L("Quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: L("Edit"))
        editMenu.addItem(withTitle: L("Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        let redo = NSMenuItem(title: L("Redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redo)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: L("Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: L("Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: L("Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: L("Delete"), action: #selector(NSText.delete(_:)), keyEquivalent: "")
        editMenu.addItem(withTitle: L("Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: L("Window"))
        windowMenu.addItem(withTitle: L("Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: L("Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowItem.submenu = windowMenu
        mainMenu.addItem(windowItem)

        NSApp.mainMenu = mainMenu
    }

    @objc func openSettingsMenu() {
        show("settings")
    }

    @objc func togglePopover() {
        guard let b = statusItem?.button else { return }
        if panel.isVisible {
            closePopover()
            return
        }
        let screen = b.window?.screen ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let btnMinY = b.window?.frame.minY ?? visible.maxY
        pinnedTopY = min(btnMinY - 6, visible.maxY - 4)
        panelMaxHeight = max(300, pinnedTopY - visible.minY - 12)

        let root = MenuBarPopoverContainer(
            state: state,
            openSettings: { [weak self] in self?.show("settings") },
            openHistory: { [weak self] in self?.show("history") },
            maxHeight: panelMaxHeight,
            onHeightChange: { [weak self] h in
                DispatchQueue.main.async {
                    guard let self, self.panel.isVisible else { return }
                    self.layoutPanel(height: h, repositionX: false)
                }
            }
        )
        let host = NSHostingController(rootView: root)
        panelHost = host
        panel.contentViewController = host
        host.view.layoutSubtreeIfNeeded()
        let measured = host.view.fittingSize.height
        layoutPanel(height: measured > 100 ? measured : lastMeasuredHeight, repositionX: true)

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        installOutsideClickMonitor()
    }

    func show(_ name: String) {
        closePopover()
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

/// The hidden title bar strip: drag moves the window, double-click zooms it
/// (when it can be resized), like a normal title bar.
struct WindowDragStrip: NSViewRepresentable {
    final class Strip: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            if event.clickCount == 2, window.styleMask.contains(.resizable) {
                window.zoom(nil)
            } else {
                window.performDrag(with: event)
            }
        }
    }

    func makeNSView(context: Context) -> NSView { Strip() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

enum AppWindows {
    static func make(_ name: String, state: AppState, onboardingDone: @escaping () -> Void = {}) -> NSWindow {
        let view: AnyView
        var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable]
        var title = "Tellwise"
        var initialSize: NSSize?
        switch name {
        case "onboarding":
            view = AnyView(OnboardingView(state: state, finish: onboardingDone))
            style.insert(.fullSizeContentView)
        case "settings":
            view = AnyView(SettingsView(state: state))
            title = L("Settings")
            style.formUnion([.fullSizeContentView, .resizable])
            initialSize = NSSize(width: 700, height: 540)
        case "history":
            view = AnyView(HistoryView(state: state))
            title = L("History")
            style.formUnion([.fullSizeContentView, .resizable])
            initialSize = NSSize(width: 780, height: 520)
        default:
            view = AnyView(PopoverView(state: state).background(.regularMaterial))
        }
        let hidesTitleBar = style.contains(.fullSizeContentView)
        let root = hidesTitleBar
            ? AnyView(view.overlay(alignment: .top) {
                // Content runs under the hidden title bar, and a list there
                // swallows the drag: this strip gives it back to the window.
                WindowDragStrip().frame(height: 28).ignoresSafeArea()
            })
            : view
        let host = NSHostingController(rootView: root)
        // Resizable windows follow the view's minimum size, not its ideal size.
        if style.contains(.resizable) { host.sizingOptions = [.minSize] }
        let w = NSWindow(contentViewController: host)
        w.styleMask = style
        w.title = title
        w.isMovableByWindowBackground = true
        if let initialSize { w.setContentSize(initialSize) }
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

/// Menu-bar icon: Speech-bubble outline as a template image, filled when busy.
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
    var registerStatus: OSStatus = noErr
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
        registerStatus = RegisterEventHotKey(keyCode, modifiers, EventHotKeyID(signature: OSType(0x4646_4C4C), id: 1),
                                             GetApplicationEventTarget(), 0, &ref)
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
