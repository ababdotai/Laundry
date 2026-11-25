import SwiftUI

struct ActivityEntry: Identifiable {
    let id = UUID()
    let elapsed: TimeInterval
    let event: EngineEvent

    func presentation(in s: Session) -> (symbol: String, title: String, detail: String) {
        let e = event
        let tr = s.tr
        let name = e.index.flatMap { s.inputNames.indices.contains($0 - 1) ? s.inputNames[$0 - 1] : nil } ?? ""
        let total = s.inputNames.count
        switch e.stage ?? e.type {
        case "start":
            return ("tray.and.arrow.down", tr("已接收文件", "Files received"), tr("本批共 \(total) 个文件", "Batch size · \(total)"))
        case "reading":
            return ("doc", tr("读取源文件", "Reading source file"), name)
        case "parsed":
            let n = e.characters ?? 0
            return ("text.alignleft", tr("已提取文字", "Text extracted"), name + tr(" · \(n) 字符", " · \(n) characters"))
        case "loading":
            return ("cpu", tr("载入本机 AI 模型", "Loading on-device AI"), "Decider Flash · MLX")
        case "loaded":
            return ("checkmark.circle", tr("AI 模型已就绪", "AI model ready"), "Decider Flash · MLX")
        case "scanning":
            return ("text.magnifyingglass", tr("检查第 \(e.index ?? 0) / \(total) 个文件", "Inspecting file \(e.index ?? 0) of \(total)"), name)
        case "detected":
            let model = e.modelSpans ?? 0, rule = e.ruleSpans ?? 0
            let classify = e.classifications ?? 0, locate = e.localizations ?? 0
            let passes = tr("类别判断 Noul × \(classify) · 原文定位 Locate × \(locate)",
                            "Classification (Noul) × \(classify) · Span extraction (Locate) × \(locate)")
            var summary = tr("AI 定位 \(model) 个片段，规则匹配 \(rule) 个片段", "\(model) AI spans · \(rule) rule matches")
            if let keys = e.uncertain, !keys.isEmpty { summary += tr("。待人工复核：", ". Check manually: ") + s.categories(keys) }
            return ("sparkles", tr("AI 与规则检测完成", "AI and rule checks complete"), name + "\n" + passes + "\n" + summary)
        case "matched":
            let counts = e.counts ?? [:]
            let items = categoryOrder.compactMap { key in counts[key].map { "\(s.category(key)) × \($0)" } }
            var summary = items.isEmpty ? tr("未定位到敏感片段", "No sensitive spans located") : items.joined(separator: " · ")
            if let n = e.repeats, n > 0 { summary += tr("（含补定位的 \(n) 处重复项）", " (includes \(n) additional repeated matches)") }
            return ("list.bullet", tr("已汇总文件命中", "File findings combined"), name + "\n" + summary)
        case "review":
            return ("checklist", tr("检查完成", "Inspection complete"), tr("已汇总本批文件，准备确认处理类别。", "Batch findings are ready for category selection."))
        case "wash":
            let keys = e.selection ?? []
            let method = e.method == "remove" ? tr("删除原文", "Remove text") : tr("占位符替换", "Replace with placeholders")
            return ("drop", tr("开始生成副本", "Creating copies"), keys.isEmpty ? tr("保留所有内容", "Keep all content") : method + " · " + s.categories(keys))
        case "verified":
            return ("checkmark.seal", tr("副本已通过回读校验", "Copy verified from disk"), name + " → " + (e.outputName ?? ""))
        case "ready":
            return ("tray.and.arrow.up", tr("整批副本已就绪", "Batch ready to drag"), tr("已生成 \(s.files.count) 个副本", "Copies created · \(s.files.count)"))
        default:
            return ("exclamationmark.circle", tr("处理停止", "Processing stopped"), s.errorText(e.message ?? "检查未完成。"))
        }
    }
}

struct ActivityView: View {
    @ObservedObject var s: Session
    @State private var followsLatest = true
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(s.tr("处理详情", "Processing details"), systemImage: "list.bullet.rectangle")
                .font(.title3.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(WindowDragArea(hint: s.tr("拖动浮窗", "Drag to move the window")).accessibilityHidden(true))
            Divider()
            if s.activity.isEmpty {
                ContentUnavailableView(s.tr("等待文件", "Waiting for files"), systemImage: "tray",
                    description: Text(s.tr("放入文件后，可在这里查看每个文件的 AI 定位数、规则命中数和副本校验结果。",
                                           "Drop files to see AI and rule match counts for each file and how its copy was verified.")))
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            ForEach(s.activity) { entry in
                                let row = entry.presentation(in: s)
                                HStack(alignment: .top, spacing: 10) {
                                    Image(systemName: row.symbol)
                                        .foregroundStyle(entry.event.type == "error" ? Color.orange : Color.teal)
                                        .frame(width: 19, height: 17)
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(alignment: .firstTextBaseline) {
                                            Text(row.title).font(.callout.weight(.semibold))
                                            Spacer(minLength: 4)
                                            Text("+\(entry.elapsed, specifier: "%.1f") s")
                                                .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                                        }
                                        Text(row.detail).font(.caption).foregroundStyle(.secondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }.id(entry.id)
                            }
                        }.padding(.vertical, 2).padding(.trailing, 5)
                    }
                    .onScrollPhaseChange { _, phase, context in
                        if phase == .interacting { followsLatest = false }
                        if phase == .idle {
                            followsLatest = context.geometry.visibleRect.maxY >= context.geometry.contentSize.height - 12
                        }
                    }
                    .onChange(of: s.activity.last?.id, initial: true) { _, id in
                        if followsLatest, let id { proxy.scrollTo(id, anchor: .bottom) }
                    }
                }
            }
        }
        .padding(18).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.primary.opacity(0.035))
    }
}
