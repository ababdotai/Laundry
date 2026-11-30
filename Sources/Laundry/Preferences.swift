import AppKit
import SwiftUI

struct PreferencesView: View {
    static let width: CGFloat = 382
    @ObservedObject var session: Session
    let height: CGFloat
    @ObservedObject var setup: AISetup
    let updates: AppUpdates
    @State var showsModel: Bool
    let importComponents: () -> Void
    let openPanel: () -> Void
    let demo: () -> Void
    let addTarget: () -> Void
    let quit: () -> Void

    @State private var showsTargets = false
    private enum Header: String { case model = "model-guide", targets = "target-apps" }
    @FocusState private var focusedHeader: Header?
    @Environment(\.accessibilityReduceTransparency) private var solid
    private var tr: (String, String) -> String { session.tr }

    private var statusText: String {
        switch session.phase {
        case .idle: return tr("本机 AI · 等待文件", "On-device AI · Waiting for files")
        case .scanning: return tr("正在本机检查文件", "Inspecting files on this Mac")
        case .review: return tr("等待确认清洗范围", "Waiting for your review")
        case .washing: return tr("正在清洗副本", "Redacting copies")
        case .ready: return tr("副本已就绪", "Copies are ready")
        case .failed: return tr("检查未完成", "Inspection stopped")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                SettingsLogo().frame(width: 42, height: 42).clipped().accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(session.appName).font(.title3.weight(.semibold))
                        Text(updates.installed == "dev" ? "dev" : "v" + updates.installed)
                            .font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(.secondary)
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(.quaternary.opacity(0.5), in: Capsule())
                            .accessibilityIdentifier("app-version")
                    }
                    Text(statusText).font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                AppUpdateButton(updates: updates, tr: tr)
            }
            .padding(.horizontal, 17).padding(.top, 14).padding(.bottom, 10)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    modelCard
                    card(tr("清洗副本", "Redaction"), symbol: "washer") {
                        Picker(tr("处理方式", "Method"), selection: $session.method) {
                            Text(tr("用占位符替换", "Use placeholders")).tag("replace")
                            Text(tr("删除原文", "Remove text")).tag("remove")
                        }.labelsHidden().pickerStyle(.segmented)
                        Divider()
                        automaticCategoryHeader
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: session.chinese ? 67 : 91))], spacing: 5) {
                            ForEach(categoryOrder, id: \.self) { key in
                                let selected = session.automatic.contains(key)
                                Toggle(isOn: Binding(get: { session.automatic.contains(key) }, set: { yes in
                                    if yes { session.automatic.insert(key) } else { session.automatic.remove(key) }
                                })) {
                                    HStack(spacing: 4) {
                                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                        Text(session.category(key)).lineLimit(1)
                                    }
                                    .font(.caption.weight(.medium)).frame(maxWidth: .infinity).frame(height: 25)
                                    .foregroundStyle(selected ? Color.accentColor : .secondary)
                                    .background(selected ? Color.accentColor.opacity(0.13) : Color.primary.opacity(0.05), in: Capsule())
                                    .contentShape(Capsule())
                                }.toggleStyle(.button).buttonStyle(.plain)
                                .accessibilityLabel(session.category(key)).accessibilityIdentifier("auto-" + key)
                            }
                        }
                        Text(tr("仅当全部命中都在所选类别内才自动清洗。有待复核内容时会先询问。",
                                "Auto-redact when all matches fall within your selection. Unresolved findings always prompt for review."))
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    targetsCard
                    card(tr("界面语言", "Language"), symbol: "globe") {
                        Picker(tr("界面语言", "Language"), selection: $session.language) {
                            Text(tr("跟随系统", "System default")).tag(AppLanguage.system)
                            Text("简体中文").tag(AppLanguage.chinese)
                            Text("English").tag(AppLanguage.english)
                        }.labelsHidden().pickerStyle(.segmented).accessibilityIdentifier("app-language")
                    }
                }.padding(.horizontal, 13).padding(.vertical, 3)
            }
            .scrollBounceBehavior(.basedOnSize)
            HStack(spacing: 8) {
                Button(tr("打开浮窗", "Open window"), action: openPanel).buttonStyle(.glassProminent)
                    .accessibilityIdentifier("open-wash-panel")
                Button(tr("试洗示例文件", "Try a sample file"), action: demo).buttonStyle(.glass)
                    .disabled(!setup.installed)
                    .accessibilityIdentifier("demo")
                Spacer()
                Button(tr("退出", "Quit"), action: quit).buttonStyle(.borderless)
                    .accessibilityLabel(tr("退出", "Quit ") + session.appName)
                    .keyboardShortcut("q")
            }.padding(.horizontal, 17).padding(.vertical, 11)
        }
        .frame(width: Self.width, height: height)
        .environment(\.locale, session.locale)
    }

    private var automaticCategoryHeader: some View {
        let allSelected = session.automatic.isSuperset(of: categoryOrder)
        return HStack {
            Text(tr("自动清洗的类别", "Categories to redact automatically"))
                .font(.callout.weight(.medium))
            Spacer()
            Button(allSelected ? tr("取消全选", "Deselect all") : tr("全选", "Select all")) {
                if allSelected { session.automatic.subtract(categoryOrder) }
                else { session.automatic.formUnion(categoryOrder) }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize()
            .accessibilityIdentifier("auto-select-all")
        }
    }

    private var modelCard: some View {
        let sidecar = setup.manifest != nil
        let status: String
        if setup.installed { status = sidecar ? tr("已安装", "Installed") : tr("已内置", "Included") }
        else if setup.busy { status = tr("正在安装", "Installing") }
        else { status = tr("待安装", "Setup needed") }
        return disclosureCard(.model, title: tr("本机 AI 模型", "On-device AI model"), symbol: "cpu",
                       status: status, statusSymbol: setup.installed ? "checkmark.circle.fill" : "arrow.down.circle",
                       expanded: $showsModel) {
            VStack(alignment: .leading, spacing: 7) {
                Text(BundledModel.name).font(.callout.weight(.medium))
                if setup.installed {
                    Text(tr("已可离线使用。点击下方「试洗示例文件」体验第一次清洗。",
                            "Ready to work offline. Choose “Try a sample file” below for your first wash."))
                } else if let manifest = setup.manifest {
                    let size = ByteCountFormatter.string(fromByteCount: manifest.size, countStyle: .decimal)
                    Text(tr("首次启用会安装推理引擎和模型（约 \(size)）。之后文件只在本机处理。",
                            "Install the engine and model once (about \(size)). Your files are processed on this Mac."))
                    if setup.busy {
                        ProgressView(value: setup.fraction)
                        HStack {
                            Text(setup.fraction, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                            Button(tr("暂停", "Pause")) { setup.pause() }
                        }
                    } else {
                        if let message = setupMessage { Text(message).foregroundStyle(.primary) }
                        HStack {
                            if setup.nearby != nil || manifest.baseURL != nil {
                                Button(setup.nearby != nil ? tr("从本地安装", "Install from disk") : tr("下载并启用 AI", "Download and enable AI")) {
                                    setup.start(folder: setup.nearby)
                                }.buttonStyle(.borderedProminent).accessibilityIdentifier("install-ai")
                            }
                            Button(tr("选择组件包…", "Choose offline pack…"), action: importComponents)
                                .accessibilityIdentifier("import-ai")
                        }
                    }
                } else { Text(tr("请重新安装完整的应用。", "Reinstall the complete app.")) }
            }
            .font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var setupMessage: String? {
        if let systemError = setup.systemError { return systemError }
        switch setup.error {
        case .integrity: return tr("文件校验失败。请重试下载或重新获取组件包。", "Verification failed. Retry the download or obtain a fresh offline pack.")
        case .source: return tr("请选择此版本的 Laundry-AI.laundryai 文件夹。", "Choose the Laundry-AI.laundryai folder for this version.")
        case .transfer: return tr("下载中断。检查网络后再点下载即可续传。", "Download interrupted. Check your connection and click download to resume.")
        case .unpack: return tr("组件解包失败。请检查可用空间并重试。", "Could not unpack components. Check available disk space and retry.")
        case .busy: return tr("另一个安装进程正在运行。", "Another installation is in progress.")
        case .cancelled: return tr("已暂停，下载进度已保留。", "Paused. Downloaded data is saved.")
        case nil: return nil
        }
    }

    private var targetsCard: some View {
        let count = session.targets.count
        return disclosureCard(.targets, title: tr("触发应用", "Target applications"), symbol: "macwindow.on.rectangle",
                              status: tr("\(count) 个应用", count == 1 ? "1 app" : "\(count) apps"), expanded: $showsTargets) {
            Text(tr("拖动文件到这些应用的窗口上时，显示清洗浮窗。",
                    "Show the drop window when you drag files over these apps."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(session.targets, id: \.self) { id in
                HStack(spacing: 6) {
                    let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
                    if let url {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 16, height: 16)
                    }
                    Text(url?.deletingPathExtension().lastPathComponent ?? id).lineLimit(1)
                    Spacer()
                    Button { session.targets.removeAll { $0 == id } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless).accessibilityLabel(tr("移除 ", "Remove ") + id)
                }.padding(.vertical, 2)
            }
            Button(action: addTarget) { Label(tr("添加应用…", "Add application…"), systemImage: "plus") }
                .accessibilityIdentifier("add-target")
        }
    }

    private func disclosureCard<Content: View>(_ header: Header, title: String, symbol: String, status: String,
                                                statusSymbol: String? = nil, statusColor: Color = .secondary,
                                                expanded: Binding<Bool>, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { expanded.wrappedValue.toggle() } label: {
                HStack(spacing: 8) {
                    Image(systemName: symbol).frame(width: 18)
                    Text(title)
                    Spacer()
                    HStack(spacing: 4) {
                        if let statusSymbol { Image(systemName: statusSymbol) }
                        Text(status)
                    }
                    .font(.caption.weight(.medium)).foregroundStyle(statusColor)
                    Image(systemName: expanded.wrappedValue ? "chevron.down.circle.fill" : "chevron.right.circle.fill")
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 16, height: 16)
                        .background {
                            if focusedHeader == header {
                                Circle().stroke(Color.accentColor.opacity(0.5), lineWidth: 1)
                            }
                        }
                }
                .font(.headline)
                .frame(minHeight: 22)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focused($focusedHeader, equals: header)
            .focusEffectDisabled()
            .onKeyPress(.leftArrow) { expanded.wrappedValue = false; return .handled }
            .onKeyPress(.rightArrow) { expanded.wrappedValue = true; return .handled }
            .accessibilityLabel("\(title) · \(status)")
            .accessibilityValue(expanded.wrappedValue ? tr("已展开", "Expanded") : tr("已收起", "Collapsed"))
            .accessibilityIdentifier(header.rawValue)

            if expanded.wrappedValue { content() }
        }
        .modifier(SettingsCardSurface(solid: solid))
    }

    private func card<Content: View>(_ title: String, symbol: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbol).font(.headline)
            content()
        }
        .modifier(SettingsCardSurface(solid: solid))
    }
}

private struct SettingsCardSurface: ViewModifier {
    let solid: Bool

    func body(content: Content) -> some View {
        content.padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background { if solid { RoundedRectangle(cornerRadius: 17).fill(Color(nsColor: .controlBackgroundColor)) } }
            .glassEffect(.regular, in: .rect(cornerRadius: 17))
    }
}
