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
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveringCopy = false

    private var title: String {
        switch s.phase {
        case .idle: return s.isDropTarget ? "松手，开始检查" : "把文件拖进来"
        case .scanning: return "正在检查文件"
        case .review: return s.counts.isEmpty ? "请复核原文" : "选择要清洗的信息"
        case .washing: return "正在清洗副本"
        case .ready: return "副本已就绪"
        case .failed: return "未能完成处理"
        }
    }

    private var caption: String {
        switch s.phase {
        case .idle: return "TXT、MD、CSV、JSON、文字 PDF"
        case .scanning: return s.message
        case .washing: return "正在重建并核对文件内容…"
        case .ready:
            if s.counts.isEmpty && s.uncertain.isEmpty { return "本次未检出敏感信息" }
            if s.selected.isEmpty { return "已按你的选择保留内容" }
            return "已处理 \(s.selected.count) 类信息"
        case .review, .failed:
            guard let first = s.inputNames.first else { return "" }
            return s.inputNames.count == 1 ? first : "\(first) 等 \(s.inputNames.count) 个文件"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 13) {
                Drum(phase: s.phase, hovering: s.isDropTarget)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Laundry").font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(ink)
                    Text(title).font(.system(size: 19, weight: .semibold))
                    if !caption.isEmpty {
                        Text(caption).font(.caption).foregroundStyle(ink).lineLimit(2)
                    }
                }
                Spacer(minLength: 12)
            }
            .padding(.trailing, 8)
            if s.phase == .review { review }
            if s.phase == .ready { ready }
            if s.phase == .failed {
                Text(s.message).font(.callout).fixedSize(horizontal: false, vertical: true)
                Button("重新放入文件") { s.reset(); s.showPanel?() }
                    .buttonStyle(.glass).controlSize(.large)
            }
        }
        .padding(18)
        .frame(width: Self.width, alignment: .leading)
        .overlay(alignment: .topTrailing) {
            Button { s.closePanel?() } label: {
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                    .foregroundStyle(ink)
                    .frame(width: 22, height: 22).background(.primary.opacity(0.07), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(s.phase == .scanning || s.phase == .washing ? "取消处理" : "关闭")
            .help(s.phase == .scanning || s.phase == .washing ? "取消本次处理" : "关闭浮窗")
            .padding(8)
        }
        .background {
            RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
                .fill(reduceTransparency ? Color(nsColor: .windowBackgroundColor)
                      : (scheme == .dark ? .black.opacity(0.29) : .white.opacity(0.38)))
        }
        .sensoryFeedback(.success, trigger: s.phase) { _, next in next == .ready }
        .onChange(of: s.phase) { hoveringCopy = false }
    }

    @ViewBuilder private var review: some View {
        if !s.uncertain.isEmpty {
            notice("可能还有未定位的" + s.uncertain.compactMap { labels[$0] }.joined(separator: "、") + "，请核对原文。")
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
                            Text(labels[k] ?? k).font(.system(size: 13, weight: .medium))
                            Spacer()
                            Text("\(s.counts[k] ?? 0) 处").font(.caption.monospacedDigit()).foregroundStyle(ink)
                        }
                        .frame(maxWidth: .infinity).padding(.horizontal, 10).frame(height: 33)
                        .background(.primary.opacity(checked ? 0.068 : 0.027), in: RoundedRectangle(cornerRadius: 10))
                        .contentShape(Rectangle())
                    }
                    .toggleStyle(.button).buttonStyle(.plain)
                    .accessibilityLabel("\(labels[k] ?? k)，\(s.counts[k] ?? 0) 处")
                }
            }
            VStack(alignment: .leading, spacing: 7) {
                Button {
                    s.detail.toggle()
                    s.onResize?()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: s.detail ? "eye.slash" : "eye")
                        Text(s.detail ? "收起命中片段" : "查看命中片段")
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
                                Text((labels[k] ?? k) + " · " + (s.samples[k] ?? []).joined(separator: "、"))
                                    .font(.caption).frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }.padding(.vertical, 4)
                    }.frame(height: 67)
                }
            }
        }
        if s.isPDF { pdfNote }
        VStack(spacing: 9) {
            if !s.selected.isEmpty {
                Toggle("下次自动清洗所选类别", isOn: $s.remember)
                    .toggleStyle(.switch).controlSize(.mini).font(.caption)
                    .accessibilityLabel("下次自动清洗所选类别")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button { s.wash() } label: {
                Label(s.selected.isEmpty ? "保留内容并生成副本" : "清洗 \(s.selected.count) 类信息",
                      systemImage: s.selected.isEmpty ? "doc.on.doc" : "drop.fill")
                    .font(.system(size: 13, weight: .semibold)).frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent).tint(Color(red: 0.045, green: 0.46, blue: 0.44)).controlSize(.large)
            .accessibilityIdentifier("wash-selection")
            .keyboardShortcut(.defaultAction)
        }
    }

    @ViewBuilder private var ready: some View {
        if !s.uncertain.isEmpty || s.selected.count < s.counts.count { notice("副本含未处理或待复核的内容。") }
        if s.isPDF { pdfNote }
        if let first = s.files.first {
            HStack(spacing: 10) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: first.path))
                    .resizable().aspectRatio(contentMode: .fit).frame(width: 34, height: 38)
                    .rotationEffect(.degrees(hoveringCopy && !reduceMotion ? -5 : 0))
                VStack(alignment: .leading, spacing: 2) {
                    Text("拖出 \(s.files.count) 个副本").font(.headline)
                    Text(s.files.count == 1 ? first.lastPathComponent : "\(first.lastPathComponent) 等 \(s.files.count) 份")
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
            Button { NSWorkspace.shared.activateFileViewerSelecting(s.files) } label: {
                Label("在 Finder 中查看", systemImage: "folder")
            }.buttonStyle(.plain).foregroundStyle(ink).font(.caption)
        }
    }

    private var pdfNote: some View {
        Label("PDF 副本仅保留文字，图片、批注与原排版会移除。", systemImage: "doc.plaintext")
            .font(.caption).foregroundStyle(ink).fixedSize(horizontal: false, vertical: true)
    }
    private func notice(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.circle")
            .font(.callout).fixedSize(horizontal: false, vertical: true)
            .padding(8).frame(maxWidth: .infinity, alignment: .leading)
            .background(.orange.opacity(0.13), in: RoundedRectangle(cornerRadius: 9))
    }
}
