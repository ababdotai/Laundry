import AppKit
import SwiftUI

struct PanelView: View {
    static let width: CGFloat = 336
    static let radius: CGFloat = 24
    private let ink = Color(nsColor: NSColor(name: nil) { look in
        look.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 0.91, alpha: 1) : NSColor(white: 0.22, alpha: 1)
    })
    private let lagoon = Color(nsColor: NSColor(name: nil) { look in
        look.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.39, green: 0.86, blue: 0.81, alpha: 1)
            : NSColor(srgbRed: 0.035, green: 0.43, blue: 0.42, alpha: 1)
    })
    @ObservedObject var s: Session
    private var tr: (String, String) -> String { s.tr }
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveringCopy = false

    private var modelIsScanning: Bool {
        s.phase == .scanning && s.activity.last?.event.stage == "scanning"
    }

    private var compactRefusal: Bool { s.phase == .idle && s.dropIssue?.isUnsupportedType == true }

    private var title: String {
        switch s.phase {
        case .idle:
            if s.dropIssue != nil && !compactRefusal { return tr("无法接收文件", "Can’t accept this drop") }
            return s.isDropTarget
                ? tr("松手，让 AI 查隐私", "Release to start the AI scan")
                : tr("拖进文件，洗掉隐私", "Drop files to redact")
        case .scanning:
            return modelIsScanning ? tr("AI 正在识别隐私", "AI is finding private details") : tr("正在检查文件", "Inspecting files")
        case .review: return s.counts.isEmpty ? tr("请复核原文", "Review the original") : tr("选择要清洗的信息", "Review findings")
        case .washing: return tr("正在清洗副本", "Redacting copies")
        case .ready: return tr("副本已就绪", "Copies are ready")
        case .failed: return tr("未能完成处理", "Processing stopped")
        }
    }

    private var caption: String {
        switch s.phase {
        case .idle:
            if let issue = s.dropIssue, !compactRefusal { return issue.text(in: s) }
            return tr("AI 根据上下文查找姓名、住址等信息，再生成脱敏副本。",
                      "AI looks for names and addresses in context. You get a redacted copy.")
        case .scanning: return s.activity.last?.presentation(in: s).title ?? tr("正在读取文件…", "Reading files…")
        case .washing: return tr("正在重建并核对文件内容…", "Rebuilding and verifying files…")
        case .ready:
            if s.counts.isEmpty && s.uncertain.isEmpty { return tr("本次未检出敏感信息", "No sensitive content detected") }
            if s.selected.isEmpty { return tr("已按你的选择保留内容", "Original content kept as selected") }
            return tr("已处理 \(s.selected.count) 类信息", "Categories redacted · \(s.selected.count)")
        case .review, .failed:
            guard let first = s.inputNames.first else { return "" }
            return s.inputNames.count == 1 ? first : tr("\(first) 等 \(s.inputNames.count) 个文件", "\(first) and \(s.inputNames.count - 1) more")
        }
    }

    private var activityHeight: CGFloat {
        min(s.activity.isEmpty ? 154 : 266, s.availablePanelHeight * 0.4)
    }

    var body: some View {
        VStack(spacing: 0) {
            let summaryLimit = s.availablePanelHeight - (s.expanded ? activityHeight + 1 : 0)
            ViewThatFits(in: .vertical) {
                summary.fixedSize(horizontal: false, vertical: true)
                ScrollView { summary }.frame(height: summaryLimit)
            }
            .frame(maxHeight: summaryLimit, alignment: .top)
            .overlay(alignment: .topTrailing) { closeButton }
            if s.expanded {
                Divider()
                ActivityView(s: s).frame(height: activityHeight)
            }
        }
        .frame(width: Self.width)
        .fixedSize(horizontal: false, vertical: true)
        .background {
            RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
                .fill(reduceTransparency ? Color(nsColor: .windowBackgroundColor)
                      : (scheme == .dark ? .black.opacity(0.29) : .white.opacity(0.38)))
        }
        .environment(\.locale, s.locale)
        .sensoryFeedback(.success, trigger: s.phase) { _, next in next == .ready }
        .onChange(of: s.phase) { hoveringCopy = false }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            workflow
            Button { s.expanded.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "list.bullet.rectangle")
                    Text(s.expanded ? tr("收起详情", "Hide details") : tr("展开详情", "Show details"))
                    Spacer()
                    Image(systemName: s.expanded ? "chevron.up" : "chevron.down").font(.caption2)
                }
                .frame(minHeight: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain).font(.callout).foregroundStyle(ink)
            .accessibilityValue(s.expanded ? tr("已展开", "Expanded") : tr("已收起", "Collapsed"))
            .accessibilityIdentifier("toggle-process")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Keep the drag destination under the pointer when the two-line hint appears.
        .opacity(compactRefusal ? 0 : 1)
        .allowsHitTesting(!compactRefusal)
        .accessibilityHidden(compactRefusal)
        .overlay(alignment: .leading) {
            if compactRefusal {
                typeRefusal
                    .overlay(WindowDragArea(hint: nil).accessibilityHidden(true))
            }
        }
        .padding(18)
    }

    private var typeRefusal: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(DropIssue.typeTitle(in: s))
                .font(.system(size: 18, weight: .semibold))
            Text(DropIssue.supportedLine(in: s))
                .font(.system(size: 12))
                .lineLimit(1).minimumScaleFactor(0.85)
        }
        .foregroundStyle(Color.red.mix(with: .primary, by: 0.22))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("unsupported-file-type")
    }

    private var header: some View {
        HStack(spacing: 13) {
            Drum(cycle: s.drumCycle, hovering: s.isDropTarget)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(s.appName).font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(ink)
                    HStack(spacing: 4) {
                        Image(systemName: "sparkles")
                            .accessibilityHidden(true)
                            .symbolEffect(.pulse, options: .repeating, isActive: modelIsScanning && !reduceMotion)
                        Text(tr("本机 AI", "On-device AI"))
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(lagoon)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(lagoon.opacity(0.12), in: Capsule())
                    .fixedSize()
                }
                Text(title).font(.system(size: 19, weight: .semibold))
                if !caption.isEmpty {
                    Text(caption).font(.caption).foregroundStyle(ink)
                        .lineLimit(s.phase == .idle ? nil : 2).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
        }
        .padding(.trailing, 8)
        .overlay(WindowDragArea(hint: s.dropIssue == nil ? tr("拖动浮窗", "Drag to move the window") : nil).accessibilityHidden(true))
    }

    private var workflow: some View {
        VStack(alignment: .leading, spacing: 12) {
            if s.phase == .idle {
                Text(tr("支持 DOCX、XLSX、PPTX、TXT、MD、CSV、JSON 和文字版 PDF", "Supports DOCX, XLSX, PPTX, TXT, MD, CSV, JSON and text-based PDF"))
                    .font(.caption).foregroundStyle(ink)
            }
            if s.phase != .idle, let issue = s.dropIssue {
                if issue.isUnsupportedType { typeRefusal } else { notice(issue.text(in: s)) }
            }
            if s.phase == .review { review }
            if s.phase == .ready { ready }
            if s.phase == .failed {
                Text(s.errorText(s.message)).font(.callout).fixedSize(horizontal: false, vertical: true)
                Button(tr("重新放入文件", "Choose new files")) { s.reset(); s.showPanel?() }
                    .buttonStyle(.glass).controlSize(.large)
            }
        }
    }

    private var closeButton: some View {
        Button { s.closePanel?() } label: {
            Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                .foregroundStyle(ink)
                .frame(width: 22, height: 22).background(.primary.opacity(0.07), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(s.phase == .scanning || s.phase == .washing ? tr("取消处理", "Cancel processing") : tr("关闭", "Close"))
        .help(s.phase == .scanning || s.phase == .washing ? tr("取消本次处理", "Cancel this job") : tr("关闭浮窗", "Close window"))
        .padding(8)
    }

    private var sourceSummary: String? {
        let detections = s.activity.map(\.event).filter { $0.stage == "detected" }
        guard !detections.isEmpty else { return nil }
        let ai = detections.compactMap(\.modelSpans).reduce(0, +)
        let rules = detections.compactMap(\.ruleSpans).reduce(0, +)
        return tr("AI 定位 \(ai) 个片段 · 规则匹配 \(rules) 次", "\(ai) AI spans · \(rules) rule matches")
    }

    @ViewBuilder private var review: some View {
        if let sourceSummary {
            Label(sourceSummary, systemImage: "scope").font(.callout).foregroundStyle(ink)
                .help(tr("同一段文字可能被多次识别。下方类别已合并重复命中。",
                         "A passage can match more than once. Category counts below combine duplicate matches."))
        }
        if !s.uncertain.isEmpty {
            notice(tr("请核对原文，可能还有未定位的", "Check the original for possible unlocated items: ") + s.categories(s.uncertain))
        }
        if !s.counts.isEmpty {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                ForEach(categoryOrder.filter { s.counts[$0] != nil }, id: \.self) { k in
                    let checked = s.selected.contains(k)
                    Toggle(isOn: Binding(get: { s.selected.contains(k) }, set: { enabled in
                        if enabled { s.selected.insert(k) } else { s.selected.remove(k) }
                    })) {
                        HStack(spacing: 7) {
                            Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(checked ? lagoon : ink)
                            Text(s.category(k)).font(.system(size: 13, weight: .medium))
                            Spacer()
                            Text(tr("\(s.counts[k] ?? 0) 处", "\(s.counts[k] ?? 0)")).font(.caption.monospacedDigit()).foregroundStyle(ink)
                        }
                        .frame(maxWidth: .infinity).padding(.horizontal, 10).frame(height: 33)
                        .background(.primary.opacity(checked ? 0.068 : 0.027), in: RoundedRectangle(cornerRadius: 10))
                        .contentShape(Rectangle())
                    }
                    .toggleStyle(.button).buttonStyle(.plain)
                    .accessibilityLabel("\(s.category(k)) · \(s.counts[k] ?? 0)")
                    .accessibilityIdentifier("category-\(k)")
                }
            }
            VStack(alignment: .leading, spacing: 7) {
                Button {
                    s.detail.toggle()
                    s.onResize?()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: s.detail ? "eye.slash" : "eye")
                        Text(s.detail ? tr("收起命中片段", "Hide matched text") : tr("查看命中片段", "Show matched text"))
                        Spacer()
                        Image(systemName: s.detail ? "chevron.up" : "chevron.down")
                            .font(.caption2)
                    }.frame(minHeight: 22).contentShape(Rectangle())
                }
                .buttonStyle(.plain).font(.callout).foregroundStyle(ink)
                .accessibilityIdentifier("toggle-samples")
                if s.detail {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(categoryOrder.filter { s.samples[$0] != nil }, id: \.self) { k in
                                Text(s.category(k) + " · " + (s.samples[k] ?? []).joined(separator: tr("、", ", ")))
                                    .font(.caption).frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }.padding(.vertical, 4)
                    }.frame(height: 67)
                }
            }
        }
        if s.isPDF { pdfNote }
        if s.hasOffice { officeNote }
        VStack(spacing: 9) {
            if !s.selected.isEmpty {
                Toggle(tr("下次自动清洗所选类别", "Auto-redact these categories next time"), isOn: $s.remember)
                    .toggleStyle(.switch).controlSize(.mini).font(.caption)
                    .accessibilityLabel(tr("下次自动清洗所选类别", "Auto-redact these categories next time"))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button { s.wash() } label: {
                Label(s.selected.isEmpty ? tr("保留内容并生成副本", "Keep content and create copies") : tr("清洗 \(s.selected.count) 类信息", "Redact selected categories (\(s.selected.count))"),
                      systemImage: s.selected.isEmpty ? "doc.on.doc" : "drop.fill")
                    .font(.system(size: 13, weight: .semibold)).frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent).tint(Color(red: 0.045, green: 0.46, blue: 0.44)).controlSize(.large)
            .accessibilityIdentifier("wash-selection")
            .keyboardShortcut(.defaultAction)
        }
    }

    @ViewBuilder private var ready: some View {
        if !s.uncertain.isEmpty || s.selected.count < s.counts.count { notice(tr("副本含未处理或待复核的内容。", "The copies contain items left unchanged or requiring review.")) }
        if s.isPDF { pdfNote }
        if s.hasOffice { officeNote }
        if let first = s.files.first {
            HStack(spacing: 10) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: first.path))
                    .resizable().aspectRatio(contentMode: .fit).frame(width: 34, height: 38)
                    .rotationEffect(.degrees(hoveringCopy && !reduceMotion ? -5 : 0))
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("拖出 \(s.files.count) 个副本", "Drag out copies (\(s.files.count))")).font(.headline)
                    Text(s.files.count == 1 ? first.lastPathComponent : tr("\(first.lastPathComponent) 等 \(s.files.count) 份", "\(first.lastPathComponent) and \(s.files.count-1) more"))
                        .font(.caption).lineLimit(1).foregroundStyle(ink)
                }
                Spacer()
                Image(systemName: "arrow.up.right").font(.system(size: 15, weight: .semibold)).foregroundStyle(ink)
            }
            .padding(11)
            .background(.primary.opacity(hoveringCopy ? 0.11 : 0.065), in: RoundedRectangle(cornerRadius: 13))
            .overlay(DragSurface(session: s))
            .onHover { hoveringCopy = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hoveringCopy)
            HStack(spacing: 16) {
                if !s.comparisons.isEmpty {
                    Button { s.openComparison?() } label: {
                        Label(tr("对比原文", "Compare files"), systemImage: "rectangle.split.2x1")
                    }
                    .accessibilityIdentifier("compare-files")
                }
                Button { NSWorkspace.shared.activateFileViewerSelecting(s.files) } label: {
                    Label(tr("在 Finder 中查看", "Show in Finder"), systemImage: "folder")
                }
            }.buttonStyle(.plain).foregroundStyle(ink).font(.callout)
        }
    }

    private var officeNote: some View {
        let kinds = Set(s.inputNames.map { ($0 as NSString).pathExtension.lowercased() })
        var notes = [String]()
        if kinds.contains("docx") { notes.append(tr("Word 仅保留正文段落和表格，移除页眉页脚、图片与批注。", "Word keeps body paragraphs and tables. Headers, footers, images and comments are removed.")) }
        if kinds.contains("xlsx") { notes.append(tr("Excel 保留可见单元格，公式转为已保存的值，工作表重新编号。", "Excel keeps visible cells, uses saved formula values and numbers the sheets.")) }
        if kinds.contains("pptx") { notes.append(tr("幻灯片按可见页文字重排，移除图片、图表和备注。", "Slides are rebuilt from visible text. Images, charts and notes are removed.")) }
        return Label(notes.joined(separator: "\n"), systemImage: "doc.text")
            .font(.caption).foregroundStyle(ink).fixedSize(horizontal: false, vertical: true)
    }

    private var pdfNote: some View {
        Label(tr("PDF 副本仅保留文字，图片、批注与原排版会移除。", "PDF copies retain text only. Images, annotations, and original layout are removed."), systemImage: "doc.plaintext")
            .font(.caption).foregroundStyle(ink).fixedSize(horizontal: false, vertical: true)
    }
    private func notice(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.circle")
            .font(.callout).fixedSize(horizontal: false, vertical: true)
            .padding(8).frame(maxWidth: .infinity, alignment: .leading)
            .background(.orange.opacity(0.13), in: RoundedRectangle(cornerRadius: 9))
    }
}
