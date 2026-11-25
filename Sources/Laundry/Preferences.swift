import AppKit
import SwiftUI

struct PreferencesView: View {
    static let width: CGFloat = 382
    @ObservedObject var session: Session
    let height: CGFloat
    let modelInstalled: Bool
    @State var showsModel: Bool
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
                Drum(cycle: session.drumCycle, hovering: false, size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.appName).font(.title3.weight(.semibold))
                    Text(statusText).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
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
                    .disabled(!modelInstalled)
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
        disclosureCard(.model, title: tr("本机 AI 模型", "On-device AI model"), symbol: "cpu",
                       status: modelInstalled ? tr("已内置", "Included") : tr("文件不完整", "Files missing"),
                       statusSymbol: modelInstalled ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                       statusColor: modelInstalled ? .secondary : .orange, expanded: $showsModel) {
            VStack(alignment: .leading, spacing: 5) {
                Text(BundledModel.name).font(.callout.weight(.medium))
                Text(modelInstalled
                     ? tr("模型随应用安装，文件只在本机处理，无需下载模型或填写 API 密钥。点击下方「试洗示例文件」体验第一次清洗。",
                          "The model is included. Files stay on this Mac. No download or API key is needed. Choose “Try a sample file” below for your first wash.")
                     : tr("请重新安装完整的文件洗衣机应用，再打开这里检查模型状态。",
                          "Reinstall the complete Laundry app, then reopen this panel to check the model."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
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
