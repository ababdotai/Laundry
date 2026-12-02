import AppKit
import SwiftUI

if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--pdf" {
    exit(LocalPDF.command(CommandLine.arguments[2]))
}

final class WashPanel: NSPanel {
    private var shakeTimer: Timer?

    func rejectDrop(_ message: String) {
        NSAccessibility.post(element: self, notification: .announcementRequested,
            userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        guard isVisible, shakeTimer == nil,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let visible = screen?.visibleFrame else { return }
        let anchorX = frame.minX
        let maxX = visible.maxX - frame.width
        let direction: CGFloat = maxX - anchorX >= anchorX - visible.minX ? 1 : -1
        var lastX = anchorX
        let started = ProcessInfo.processInfo.systemUptime
        let duration = 0.56
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            guard let self, self.isVisible, abs(self.frame.minX - lastX) < 1 else {
                timer.invalidate()
                self?.shakeTimer = nil
                return
            }
            let t = min(1, (ProcessInfo.processInfo.systemUptime - started) / duration)
            let offset = direction * 20 * (1 - t) * sin(t * 5 * .pi)
            let x = t == 1 ? anchorX : min(max(anchorX + offset, visible.minX), maxX)
            // A status change can resize the panel vertically during a drag.
            self.setFrameOrigin(NSPoint(x: t == 1 ? anchorX : x.rounded(), y: self.frame.minY))
            lastX = self.frame.minX
            if t == 1 {
                timer.invalidate()
                self.shakeTimer = nil
            }
        }
        shakeTimer = timer
        RunLoop.main.add(timer, forMode: .common)
        RunLoop.main.add(timer, forMode: .eventTracking)
    }

    var acceptsKeyboard = false
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { acceptsKeyboard }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
    override var canBecomeMain: Bool { false }
}

final class LaundryApp: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    let state = Session()
    let aiSetup = AISetup()
    let updates = AppUpdates()
    let monitor = DragMonitor()
    var status: NSStatusItem!
    var panel: WashPanel!
    var host: NSHostingView<PanelView>!
    private var comparisonWindow: NSWindow?
    let preferences = NSPopover()
    private let modelGuideKey = AIManifest.current == nil ? "hasSeenBundledModelGuide" : "hasSeenAIComponentGuide"
    private var needsModelGuide: Bool { !UserDefaults.standard.bool(forKey: modelGuideKey) }
    private var popoverMonitors: [Any] = []
    var manual = false
    private var compactTopOffset: CGFloat = 0
    var hoverSince: TimeInterval?
    var awaySince: TimeInterval?
    var pruneTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        signal(SIGPIPE, SIG_IGN)
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.target = self
        status.button?.action = #selector(settings)
        status.button?.image = StatusIcon.image
        status.button?.imageScaling = .scaleNone
        status.button?.setAccessibilityIdentifier("laundry-status")
        preferences.delegate = self
        preferences.behavior = .applicationDefined
        preferences.animates = false
        updateLanguage()
        state.languageChanged = { [weak self] in self?.updateLanguage() }
        NotificationCenter.default.addObserver(self, selector: #selector(systemLocaleChanged),
            name: NSLocale.currentLocaleDidChangeNotification, object: nil)
        state.onReject = { [weak self] message in self?.panel?.rejectDrop(message) }
        state.onDropHintEnded = { [weak self] in
            guard let self, !self.manual, !self.monitor.active, self.state.phase == .idle else { return }
            self.panel?.orderOut(nil)
        }
        state.showPanel = { [weak self] in self?.show(nearPointer: false) }
        state.showAISetup = { [weak self] in self?.showSettings() }
        state.openComparison = { [weak self] in self?.showComparison() }
        state.closeComparison = { [weak self] in self?.comparisonWindow?.close() }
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
            self.state.endDropHover()
            if self.state.phase == .idle && !self.manual && self.state.dropIssue == nil { self.panel?.orderOut(nil) }
        }
        monitor.start()
        EngineJob.prune()
        pruneTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            // A currently displayed result may still be picked up by a destination.
            EngineJob.prune(keeping: self?.state.files.first?.deletingLastPathComponent())
        }
        if needsModelGuide {
            DispatchQueue.main.async { [weak self] in self?.showSettings() }
        }
    }

    @objc func systemLocaleChanged() {
        if state.language == .system { state.refreshLanguage() }
    }

    func updateLanguage() {
        let name = state.appName
        status.button?.setAccessibilityLabel(name)
        status.button?.toolTip = name + state.tr(" · 用本机 AI 查找文件中的隐私信息", " · Find private details with on-device AI")
        comparisonWindow?.title = state.tr("脱敏前后对比", "Redaction comparison")
        panel?.title = name
        let commands = NSMenu(title: name)
        commands.addItem(withTitle: state.tr("设置…", "Settings…"), action: #selector(showSettings), keyEquivalent: ",").target = self
        commands.addItem(.separator())
        commands.addItem(withTitle: state.tr("退出", "Quit ") + name, action: #selector(quit), keyEquivalent: "q").target = self
        let menu = NSMenu()
        menu.addItem(withTitle: name, action: nil, keyEquivalent: "").submenu = commands
        NSApp.mainMenu = menu
        preferences.contentViewController?.view.window?.title = state.settingsTitle
    }

    func preparePanel() {
        guard panel == nil else { return }
        panel = WashPanel(contentRect: NSRect(x: 0, y: 0, width: PanelView.width, height: 120),
                          styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.delegate = self
        panel.title = state.appName
        panel.isMovable = true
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
            if now - (awaySince ?? now) >= 0.32 && state.dropIssue == nil { panel?.orderOut(nil) }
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
        panel.acceptsKeyboard = manual || state.phase != .idle
        let before = panel.frame
        let visible = (panel.screen ?? NSScreen.main)?.visibleFrame ?? before
        let size = panelSize(in: visible)
        // Hold the original top edge unless the drawer would extend below the display.
        let top = before.maxY + compactTopOffset
        let y = max(visible.minY, min(top - size.height, visible.maxY - size.height))
        let frame = NSRect(origin: CGPoint(x: before.minX, y: y), size: size)
        compactTopOffset = state.expanded ? top - frame.maxY : 0
        if before != frame { panel.setFrame(frame, display: true) }
        panel.invalidateShadow()
    }

    func panelSize(in visible: NSRect) -> CGSize {
        if state.availablePanelHeight != visible.height { state.availablePanelHeight = visible.height }
        host.layoutSubtreeIfNeeded()
        return CGSize(width: PanelView.width, height: min(visible.height, ceil(host.fittingSize.height)))
    }

    func windowWillMove(_ notification: Notification) {
        if notification.object as? NSWindow === panel { compactTopOffset = 0 }
    }

    func windowDidChangeScreen(_ notification: Notification) {
        if notification.object as? NSWindow === panel {
            DispatchQueue.main.async { [weak self] in self?.resize() }
        }
    }

    func show(nearPointer: Bool) {
        preparePanel()
        let p = NSEvent.mouseLocation
        let visible = (NSScreen.screens.first { $0.frame.contains(p) } ?? NSScreen.main)?.visibleFrame ?? .zero
        if !panel.isVisible {
            let sz = panelSize(in: visible)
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

    private func showComparison() {
        guard state.phase == .ready, !state.comparisons.isEmpty else { return }
        if let comparisonWindow { comparisonWindow.makeKeyAndOrderFront(nil); return }
        let screen = panel.screen ?? NSScreen.main
        let size = screen?.visibleFrame.size ?? CGSize(width: 940, height: 620)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: min(size.width, 940), height: min(size.height, 620)),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.minSize = NSSize(width: min(size.width, 560), height: min(size.height, 320))
        window.title = state.tr("脱敏前后对比", "Redaction comparison")
        window.contentView = NSHostingView(rootView: ComparisonView(session: state, names: state.inputNames, texts: state.comparisons,
            close: { [weak window] in window?.close() }))
        window.delegate = self
        comparisonWindow = window
        if let frame = screen?.visibleFrame {
            window.setFrameOrigin(NSPoint(x: frame.midX - window.frame.width / 2, y: frame.midY - window.frame.height / 2))
        }
        panel.level = .normal
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === comparisonWindow else { return }
        comparisonWindow = nil
        panel.level = .floating
        if state.phase == .ready { panel.makeKeyAndOrderFront(nil) }
    }

    @objc func openPanel() { preferences.performClose(nil); manual = true; show(nearPointer: false); panel.makeKey() }
    @objc func demo() {
        preferences.performClose(nil)
        if state.phase == .idle || state.phase == .failed || state.phase == .ready,
           let url = Bundle.main.url(forResource: state.tr("试洗样例", "Sample Brief"), withExtension: "txt") {
            manual = true
            state.scan([url])
        } else { openPanel() }
    }
    @objc func settings() {
        if preferences.isShown { preferences.performClose(nil) }
        else { showSettings() }
    }

    @objc private func showSettings() {
        guard !preferences.isShown, let button = status.button else { return }
        let available = button.window?.screen?.visibleFrame.height ?? 600
        let height = min(545, available - 18)
        aiSetup.refresh()
        let installed = aiSetup.installed
        let view = PreferencesView(session: state, height: height, setup: aiSetup, updates: updates,
            showsModel: needsModelGuide || !installed,
            importComponents: { [weak self] in self?.chooseComponents() },
            openPanel: { [weak self] in self?.openPanel() }, demo: { [weak self] in self?.demo() },
            addTarget: { [weak self] in self?.chooseTarget() }, quit: { [weak self] in self?.quit() })
        preferences.contentViewController = NSHostingController(rootView: view)
        preferences.contentSize = NSSize(width: PreferencesView.width, height: height)
        NSApp.activate(ignoringOtherApps: true)
        preferences.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        preferences.contentViewController?.view.window?.title = state.settingsTitle
        Task { await updates.check() }
    }

    func popoverWillShow(_ notification: Notification) {
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        let outside = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] event in
            self?.closeSettingsIfOutside(event)
        }
        let local = NSEvent.addLocalMonitorForEvents(matching: [clicks, .keyDown]) { [weak self] event in
            if event.type == .keyDown {
                if event.keyCode == 53 { self?.preferences.performClose(nil); return nil }
            } else {
                self?.closeSettingsIfOutside(event)
            }
            return event
        }
        popoverMonitors = [outside, local].compactMap { $0 }
    }

    func popoverDidShow(_ notification: Notification) {
        if needsModelGuide { UserDefaults.standard.set(true, forKey: modelGuideKey) }
    }

    func popoverDidClose(_ notification: Notification) {
        popoverMonitors.forEach(NSEvent.removeMonitor)
        popoverMonitors.removeAll()
    }

    private func closeSettingsIfOutside(_ event: NSEvent) {
        guard preferences.isShown, let button = status.button else { return }
        let point = event.window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
        if preferences.contentViewController?.view.window?.frame.contains(point) == true { return }
        let anchor = button.window?.convertToScreen(button.convert(button.bounds, to: nil))
        if anchor?.contains(point) == true { return }
        preferences.performClose(nil)
    }

    private func chooseComponents() {
        preferences.performClose(nil)
        let picker = NSOpenPanel()
        picker.title = state.tr("选择 Laundry-AI.laundryai 组件文件夹", "Choose the Laundry-AI.laundryai component folder")
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.treatsFilePackagesAsDirectories = true
        picker.begin { [weak self] response in
            guard let self else { return }
            if response == .OK, let folder = picker.url { self.aiSetup.start(folder: folder) }
            self.showSettings()
        }
    }

    private func chooseTarget() {
        preferences.performClose(nil)
        let picker = NSOpenPanel()
        picker.title = state.tr("添加触发应用", "Add a target application")
        picker.prompt = state.tr("添加", "Add")
        picker.allowedContentTypes = [.applicationBundle]
        picker.directoryURL = URL(fileURLWithPath: "/Applications")
        picker.begin { [weak self] result in
            guard let self else { return }
            if result == .OK, let url = picker.url, let id = Bundle(url: url)?.bundleIdentifier,
               !self.state.targets.contains(id) { self.state.targets.append(id) }
            self.showSettings()
        }
    }

    func dismiss() {
        state.expanded = false
        state.reset()
        manual = false
        compactTopOffset = 0
        panel?.orderOut(nil)
        hoverSince = nil
        awaySince = nil
    }
    @objc func quit() { state.reset(); NSApp.terminate(nil) }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        aiSetup.stopBeforeQuitting { sender.reply(toApplicationShouldTerminate: true) } ? .terminateLater : .terminateNow
    }
    func applicationWillTerminate(_ notification: Notification) { state.reset() }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if needsModelGuide { showSettings() }
        else if !preferences.isShown { openPanel() }
        return true
    }
}

let app = NSApplication.shared
let delegate = LaundryApp()
app.delegate = delegate
app.run()
