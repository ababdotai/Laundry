import AppKit
import SwiftUI

let labels = ["person": "姓名", "address": "住址", "phone": "电话", "email": "邮箱",
              "identity": "证件", "account": "账号", "credential": "凭证"]
let categoryOrder = ["person", "address", "phone", "email", "identity", "account", "credential"]
let defaultTargets = ["com.google.Chrome", "com.openai.codex"]

struct EngineEvent: Decodable {
    var type: String
    var unsupported: Bool?
    var message: String?
    var stage: String?
    var index: Int?
    var characters: Int?
    var classifications: Int?
    var localizations: Int?
    var modelSpans: Int?
    var ruleSpans: Int?
    var repeats: Int?
    var outputName: String?
    var method: String?
    var selection: [String]?
    var counts: [String: Int]?
    var samples: [String: [String]]?
    var uncertain: [String]?
    var files: [String]?
    var comparisons: [ComparisonText]?
}

final class EngineJob {
    let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    static let outputRoot = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Laundry/Washes", isDirectory: true)

    static func prune(before date: Date = Date().addingTimeInterval(-86400), keeping active: URL? = nil) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: outputRoot, includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey, .isSymbolicLinkKey], options: []) else { return }
        for item in entries where (item.lastPathComponent.hasPrefix("wash-") || item.lastPathComponent.hasPrefix(".pending-")) && item.standardizedFileURL != active?.standardizedFileURL {
            if let info = try? item.resourceValues(forKeys: [.contentModificationDateKey, .isDirectoryKey, .isSymbolicLinkKey]),
               info.isDirectory == true, info.isSymbolicLink != true, let made = info.contentModificationDate, made < date {
                try? fm.removeItem(at: item)
            }
        }
    }

    func start(paths: [URL], event: @escaping (EngineEvent) -> Void, ended: @escaping () -> Void) throws {
        guard let root = Bundle.main.resourceURL, let exe = Bundle.main.executableURL,
              let components = BundledModel.componentRoot else { throw CocoaError(.fileNoSuchFile) }
        process.executableURL = components.appendingPathComponent("Runtime/bin/python3.13")
        process.arguments = ["-s", "-B", "-u", root.appendingPathComponent("Engine/worker.py").path]
        process.environment = ["PATH": "/usr/bin:/bin", "HOME": NSHomeDirectory(), "LANG": "en_US.UTF-8",
                               "TMPDIR": NSTemporaryDirectory(), "PYTHONNOUSERSITE": "1",
                               "LAUNDRY_MODEL": components.appendingPathComponent("Model").path, "LAUNDRY_PDF_TOOL": exe.path,
                               "LAUNDRY_OUTPUT": Self.outputRoot.path]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        try send(["paths": paths.map(\.path), "includeComparison": true])
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            var pending = Data()
            while true {
                let bytes = output.fileHandleForReading.availableData
                if bytes.isEmpty { break }
                var start = bytes.startIndex
                while let end = bytes[start...].firstIndex(of: 10) {
                    pending.append(bytes[start..<end])
                    if let update = try? JSONDecoder().decode(EngineEvent.self, from: pending) {
                        DispatchQueue.main.async { event(update) }
                    }
                    pending.removeAll(keepingCapacity: true)
                    start = bytes.index(after: end)
                }
                pending.append(bytes[start...])
            }
            DispatchQueue.main.async { ended() }
        }
    }

    func send(_ value: [String: Any]) throws {
        var bytes = try JSONSerialization.data(withJSONObject: value)
        bytes.append(10)
        try input.fileHandleForWriting.write(contentsOf: bytes)
    }

    func stop() {
        try? input.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
    }
}

enum Phase { case idle, scanning, review, washing, ready, failed }

final class Session: ObservableObject {
    @Published var isDropTarget = false
    @Published private(set) var dropIssue: DropIssue?
    var onReject: ((String) -> Void)?
    var onDropHintEnded: (() -> Void)?
    private var dropExpiry: DispatchWorkItem?
    var hasOffice: Bool { inputNames.contains { Landing.office.contains(($0 as NSString).pathExtension.lowercased()) } }

    func rejectDrop(_ issue: DropIssue, shake: Bool) {
        dropExpiry?.cancel()
        dropExpiry = nil
        if isDropTarget { isDropTarget = false }
        if dropIssue != issue {
            dropIssue = issue
            onResize?()
        }
        if shake { onReject?(issue.text(in: self)) }
    }

    func endDropHover() {
        if isDropTarget { isDropTarget = false }
        guard dropIssue != nil, dropExpiry == nil else { return }
        let expiry = DispatchWorkItem { [weak self] in
            self?.clearDropIssue()
            self?.onDropHintEnded?()
        }
        dropExpiry = expiry
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: expiry)
    }

    func clearDropIssue() {
        dropExpiry?.cancel()
        dropExpiry = nil
        if dropIssue != nil { dropIssue = nil; onResize?() }
    }
    private(set) var drumCycle = DrumCycle()
    @Published var phase = Phase.idle {
        didSet { drumCycle.transition(to: phase, at: Date()) }
    }
    @Published var message = ""
    @Published var counts = [String: Int]()
    @Published var samples = [String: [String]]()
    @Published var uncertain = [String]()
    @Published var selected = Set<String>()
    @Published var files = [URL]()
    @Published var inputNames = [String]()
    @Published var remember = false
    @Published var detail = false
    @Published var availablePanelHeight: CGFloat = 800
    @Published var expanded = false { didSet { onResize?() } }
    @Published var activity = [ActivityEntry]()
    private static var savedLanguage: AppLanguage {
        AppLanguage(rawValue: UserDefaults.standard.string(forKey: "language") ?? "") ?? .system
    }
    @Published var language = Session.savedLanguage {
        didSet {
            UserDefaults.standard.set(language.rawValue, forKey: "language")
            refreshLanguage()
        }
    }
    @Published private(set) var chinese = Session.savedLanguage.usesChinese()
    var languageChanged: (() -> Void)?
    private var started = ProcessInfo.processInfo.systemUptime

    func refreshLanguage() {
        chinese = language.usesChinese()
        languageChanged?()
        onResize?()
    }

    private func record(_ event: EngineEvent) {
        activity.append(ActivityEntry(elapsed: ProcessInfo.processInfo.systemUptime - started, event: event))
    }

    @Published var targets = UserDefaults.standard.stringArray(forKey: "targets") ?? defaultTargets {
        didSet { UserDefaults.standard.set(targets, forKey: "targets") }
    }
    @Published var automatic = Set(UserDefaults.standard.stringArray(forKey: "automatic") ?? []) {
        didSet { UserDefaults.standard.set(Array(automatic), forKey: "automatic") }
    }
    @Published var method = UserDefaults.standard.string(forKey: "method") ?? "replace" {
        didSet { UserDefaults.standard.set(method, forKey: "method") }
    }
    var onResize: (() -> Void)?
    var showPanel: (() -> Void)?
    var closePanel: (() -> Void)?
    private(set) var comparisons = [ComparisonText]()
    var openComparison: (() -> Void)?
    var closeComparison: (() -> Void)?
    var showAISetup: (() -> Void)?
    var onInternalDrag: ((Bool) -> Void)?
    var onDelivered: (() -> Void)?
    private var job: EngineJob?
    private var generation = UUID()
    private var deadline: Timer?
    var isPDF: Bool { inputNames.contains { $0.lowercased().hasSuffix(".pdf") } }

    func reset() {
        clearDropIssue()
        generation = UUID()
        deadline?.invalidate()
        job?.stop()
        job = nil
        isDropTarget = false
        phase = .idle
        closeComparison?()
        comparisons = []
        files = []
        counts = [:]
        samples = [:]
        uncertain = []
        inputNames = []
        remember = false
        detail = false
        selected = []
        activity = []
        message = ""
    }

    @discardableResult func scan(_ urls: [URL], shakeOnRejection: Bool = true) -> Bool {
        if let issue = Landing.issue(for: urls) {
            rejectDrop(issue, shake: shakeOnRejection)
            return false
        }
        reset()
        phase = .scanning
        inputNames = urls.map(\.lastPathComponent)
        started = ProcessInfo.processInfo.systemUptime
        record(EngineEvent(type: "start"))
        showPanel?()
        guard BundledModel.isInstalled() else {
            if AIManifest.current != nil {
                fail("请先在设置中启用本机 AI，再重新拖入文件。")
                showAISetup?()
            } else { fail("应用内的模型文件不完整，请重新安装完整的应用。") }
            return true
        }
        let current = generation
        let worker = EngineJob()
        job = worker
        do {
            try worker.start(paths: urls, event: { [weak self] update in
                guard let self, self.generation == current else { return }
                self.receive(update)
            }, ended: { [weak self] in
                guard let self, self.generation == current else { return }
                self.deadline?.invalidate()
                if [.scanning, .washing, .review].contains(self.phase) {
                    self.fail("本地引擎提前退出，请重试。")
                }
                self.job = nil
            })
            scheduleDeadline()
        } catch { fail("本地引擎无法启动，请重新打开完整的应用。") }
        return true
    }

    private func scheduleDeadline() {
        deadline?.invalidate()
        deadline = Timer.scheduledTimer(withTimeInterval: 600, repeats: false) { [weak self] _ in
            self?.fail("本次处理超时。请缩小文件后重试。")
        }
    }

    private func receive(_ update: EngineEvent) {
        switch update.type {
        case "progress":
            record(update)
            scheduleDeadline()
        case "review":
            deadline?.invalidate()
            counts = update.counts ?? [:]
            samples = update.samples ?? [:]
            uncertain = update.uncertain ?? []
            selected = Set(counts.keys)
            record(EngineEvent(type: "review", counts: counts, uncertain: uncertain))
            phase = .review
            onResize?()
            if uncertain.isEmpty && selected.isSubset(of: automatic) { wash() }
        case "ready":
            deadline?.invalidate()
            files = (update.files ?? []).map { URL(fileURLWithPath: $0) }
            guard !files.isEmpty else { fail("未能生成副本。"); return }
            if let texts = update.comparisons, texts.count == files.count, files.count == inputNames.count {
                comparisons = texts
            }
            if remember { automatic.formUnion(selected) }
            record(EngineEvent(type: "ready"))
            phase = .ready
            onResize?()
        case "error":
            let reason = update.message ?? "检查未完成。"
            if update.unsupported == true && phase == .scanning {
                reset()
                rejectDrop(.contents(reason), shake: true)
                endDropHover()
            } else { fail(reason) }
        default: fail("引擎返回未知状态。")
        }
    }

    func wash() {
        guard phase == .review else { return }
        record(EngineEvent(type: "wash", method: method, selection: categoryOrder.filter(selected.contains)))
        phase = .washing
        onResize?()
        scheduleDeadline()
        do { try job?.send(["selected": Array(selected), "method": method, "language": chinese ? "zh" : "en"]) }
        catch { fail("清洗请求未完成，请重试。") }
    }

    func fail(_ reason: String) {
        deadline?.invalidate()
        job?.stop()
        phase = .failed
        record(EngineEvent(type: "error", message: reason))
        message = reason
        onResize?()
    }
}
