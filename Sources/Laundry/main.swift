import AppKit
import SwiftUI

if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--pdf" {
    exit(LocalPDF.command(CommandLine.arguments[2]))
}

final class WashPanel: NSPanel {
    var acceptsKeyboard = false
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { acceptsKeyboard }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
    override var canBecomeMain: Bool { false }
}

final class LaundryApp: NSObject, NSApplicationDelegate {
    let state = Session()
    let monitor = DragMonitor()
    var status: NSStatusItem!
    var panel: WashPanel!
    var host: NSHostingView<PanelView>!
    var preferences: NSWindow?
    var manual = false
    var hoverSince: TimeInterval?
    var awaySince: TimeInterval?
    var pruneTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        signal(SIGPIPE, SIG_IGN)
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = NSImage(systemSymbolName: "washer", accessibilityDescription: "Laundry")
        status.button?.toolTip = "Laundry · 本地文件清洗"
        let menu = NSMenu()
        for (name, icon, key, action) in [("打开清洗浮窗", "washer", "", #selector(openPanel)),
                                             ("试洗示例文件", "doc.text", "", #selector(demo)),
                                             ("设置…", "gearshape", ",", #selector(settings)),
                                             ("退出 Laundry", "power", "q", #selector(quit))] {
            if action == #selector(settings) { menu.addItem(.separator()) }
            let entry = menu.addItem(withTitle: name, action: action, keyEquivalent: key)
            entry.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
            entry.target = self
        }
        status.menu = menu
        state.showPanel = { [weak self] in self?.show(nearPointer: false) }
        state.closePanel = { [weak self] in self?.dismiss() }
        state.onResize = { [weak self] in DispatchQueue.main.async { self?.resize() } }
        state.onInternalDrag = { [weak self] active in self?.monitor.internalDrag = active }
        state.onDelivered = { [weak self] in
            if let directory = self?.state.files.first?.deletingLastPathComponent() {
                try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: directory.path)
            }
            DispatchQueue.main.async { self?.dismiss() }
        }
        monitor.onHover = { [weak self] bundle in self?.hover(bundle) }
        monitor.onEnd = { [weak self] in
            guard let self else { return }
            self.hoverSince = nil
            self.awaySince = nil
            if self.state.phase == .idle && !self.manual { self.panel?.orderOut(nil) }
        }
        monitor.start()
        EngineJob.prune()
        pruneTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            // A currently displayed result may still be picked up by a destination.
            EngineJob.prune(keeping: self?.state.files.first?.deletingLastPathComponent())
        }
    }

    func preparePanel() {
        guard panel == nil else { return }
        panel = WashPanel(contentRect: NSRect(x: 0, y: 0, width: PanelView.width, height: 120),
                          styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "Laundry"
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.hasShadow = true
        panel.backgroundColor = .clear
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        host = PanelHost(rootView: PanelView(s: state))
        host.registerForDraggedTypes([.fileURL])
        panel.onCancel = { [weak self] in self?.dismiss() }
        let glass = NSGlassEffectView()
        glass.style = .regular
        if #available(macOS 27.0, *) { glass.effectIsInteractive = true }
        glass.cornerRadius = PanelView.radius
        glass.wantsLayer = true
        glass.layer?.cornerRadius = PanelView.radius
        glass.layer?.cornerCurve = .continuous
        glass.layer?.masksToBounds = true
        glass.contentView = host
        panel.contentView = glass
        host.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: glass.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: glass.trailingAnchor),
            host.topAnchor.constraint(equalTo: glass.topAnchor),
            host.bottomAnchor.constraint(equalTo: glass.bottomAnchor)
        ])
    }

    func hover(_ bundle: String?) {
        guard state.phase == .idle, !manual else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let overPanel = panel?.isVisible == true && panel.frame.contains(NSEvent.mouseLocation)
        if overPanel || bundle.map(state.targets.contains) == true {
            awaySince = nil
            if hoverSince == nil { hoverSince = now }
            if panel?.isVisible != true && now - (hoverSince ?? now) >= 0.13 { show(nearPointer: true) }
        } else {
            hoverSince = nil
            if awaySince == nil { awaySince = now }
            if now - (awaySince ?? now) >= 0.32 { panel?.orderOut(nil) }
        }
    }

    func fit(_ frame: NSRect, in visible: NSRect) -> NSRect {
        var r = frame
        r.origin.x = max(visible.minX, min(r.minX, visible.maxX-r.width))
        r.origin.y = max(visible.minY, min(r.minY, visible.maxY-r.height))
        return r
    }

    func resize() {
        guard panel?.isVisible == true else { return }
        host.layoutSubtreeIfNeeded()
        panel.acceptsKeyboard = manual || state.phase != .idle
        let height = ceil(host.fittingSize.height)
        let before = panel.frame
        let visible = (panel.screen ?? NSScreen.main)?.visibleFrame ?? before
        panel.setFrame(fit(NSRect(x: before.minX, y: before.maxY-height, width: PanelView.width, height: height), in: visible), display: true)
        panel.invalidateShadow()
    }

    func show(nearPointer: Bool) {
        preparePanel()
        let p = NSEvent.mouseLocation
        let visible = (NSScreen.screens.first { $0.frame.contains(p) } ?? NSScreen.main)?.visibleFrame ?? .zero
        if !panel.isVisible {
            let sz = CGSize(width: PanelView.width, height: ceil(host.fittingSize.height))
            let x = nearPointer ? (p.x + 22 + sz.width <= visible.maxX ? p.x + 22 : p.x - sz.width - 22)
                                : visible.maxX - sz.width - 24
            let y = nearPointer ? p.y - sz.height / 2 : visible.maxY - sz.height - 16
            panel.setFrame(fit(NSRect(origin: .init(x: x, y: y), size: sz), in: visible), display: false)
        }
        panel.acceptsKeyboard = manual || state.phase != .idle
        panel.orderFrontRegardless()
        // First click and keyboard access belong to the shelf once a file is explicitly dropped.
        if state.phase == .scanning { panel.makeKey(); panel.makeFirstResponder(nil) }
        DispatchQueue.main.async { [weak self] in self?.resize() }
    }

    @objc func openPanel() { manual = true; show(nearPointer: false); panel.makeKey() }
    @objc func demo() {
        if state.phase == .idle || state.phase == .failed || state.phase == .ready,
           let url = Bundle.main.url(forResource: "试洗样例", withExtension: "txt") {
            manual = true
            state.scan([url])
        } else { openPanel() }
    }
    @objc func settings() {
        if preferences == nil {
            let view = NSHostingController(rootView: PreferencesView(session: state))
            preferences = NSWindow(contentViewController: view)
            preferences?.title = "Laundry 设置"
            preferences?.styleMask = [.titled, .closable]
            preferences?.isReleasedWhenClosed = false
            preferences?.center()
        }
        NSApp.activate(ignoringOtherApps: true)
        preferences?.makeKeyAndOrderFront(nil)
    }
    func dismiss() { state.reset(); manual = false; panel?.orderOut(nil); hoverSince = nil; awaySince = nil }
    @objc func quit() { state.reset(); NSApp.terminate(nil) }
    func applicationWillTerminate(_ notification: Notification) { state.reset() }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openPanel()
        return true
    }
}

let app = NSApplication.shared
let delegate = LaundryApp()
app.delegate = delegate
app.run()
