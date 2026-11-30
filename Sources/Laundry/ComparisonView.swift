import SwiftUI

struct ComparisonView: View {
    @ObservedObject var session: Session
    let names: [String]
    let texts: [ComparisonText]
    let close: () -> Void
    @State private var file = 0
    private var tr: (String, String) -> String { session.tr }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "doc.text").foregroundStyle(.secondary)
                if names.count == 1 {
                    Text(names[file]).font(.headline).lineLimit(1).truncationMode(.middle)
                } else {
                    Picker(tr("选择文件", "Choose a file"), selection: $file) {
                        ForEach(names.indices, id: \.self) { i in
                            Text("\(i + 1). \(names[i])").tag(i)
                        }
                    }.labelsHidden().fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("compare-picker")
                }
                Spacer()
                Button(tr("返回副本", "Back to copies"), action: close)
                    .keyboardShortcut("w", modifiers: .command)
                    .accessibilityIdentifier("close-comparison")
            }.padding(.horizontal, 16).padding(.vertical, 10)
            Divider()
            ComparisonPage(text: texts[file], isPDF: names[file].lowercased().hasSuffix(".pdf"), tr: tr)
                .id(file)
        }
        .environment(\.locale, session.locale)
        .onExitCommand(perform: close)
    }
}

private struct ComparisonPage: View {
    let text: ComparisonText
    let isPDF: Bool
    let tr: (String, String) -> String
    @State private var diff: FileDiff?
    @State private var position = 0

    var body: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    if let diff {
                        Text(diff.hunks.isEmpty ? tr("文字相同", "Identical text") :
                                tr("第 \(position + 1) / \(diff.hunks.count) 处改动", "Change \(position + 1) of \(diff.hunks.count)"))
                            .monospacedDigit().accessibilityIdentifier("change-count")
                        if !diff.hunks.isEmpty {
                            Button { position -= 1 } label: { Image(systemName: "chevron.up") }
                                .disabled(position == 0).accessibilityLabel(tr("上一处改动", "Previous change"))
                                .accessibilityIdentifier("previous-change")
                            Button { position += 1 } label: { Image(systemName: "chevron.down") }
                                .disabled(position + 1 == diff.hunks.count).accessibilityLabel(tr("下一处改动", "Next change"))
                                .accessibilityIdentifier("next-change")
                        }
                    }
                    Spacer()
                    if isPDF { Text(tr("PDF 提取文字", "Extracted PDF text")).foregroundStyle(.secondary) }
                }.font(.callout).controlSize(.small).padding(.horizontal, 16).frame(height: 36)
                Divider()
                HStack(spacing: 0) {
                    heading(tr("原文", "Original"), symbol: "minus.circle", tint: .red)
                    Divider()
                    heading(tr("脱敏副本", "Redacted copy"), symbol: "plus.circle", tint: .green)
                }.frame(height: 32).background(.bar)
                Divider()
                if let diff {
                    List {
                        ForEach(diff.rows) { row in
                            HStack(alignment: .top, spacing: 0) {
                                cell(row.left, changed: row.changed, left: true)
                                Divider()
                                cell(row.right, changed: row.changed, left: false)
                            }
                            .listRowSeparator(.hidden).listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                        }
                    }
                    .listStyle(.plain).environment(\.defaultMinListRowHeight, 20)
                    .onAppear { if let first = diff.hunks.first { proxy.scrollTo(first, anchor: .center) } }
                    .onChange(of: position) { _, index in proxy.scrollTo(diff.hunks[index], anchor: .center) }
                } else {
                    ProgressView(tr("正在对齐文字…", "Comparing text…")).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .task {
            let job = Task.detached(priority: .userInitiated) { try FileDiff(text) }
            let result = await withTaskCancellationHandler { try? await job.value } onCancel: { job.cancel() }
            if !Task.isCancelled { diff = result }
        }
    }

    private func heading(_ title: String, symbol: String, tint: Color) -> some View {
        HStack {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(title).font(.callout.weight(.semibold))
        }.padding(.leading, 14).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func cell(_ cell: DiffCell?, changed: Bool, left: Bool) -> some View {
        let tint: Color = left ? .red : .green
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(cell?.number.map(String.init) ?? "").foregroundStyle(.secondary)
                .frame(width: 44, alignment: .trailing).accessibilityHidden(true)
            Text(changed && cell != nil ? (left ? "−" : "+") : " ")
                .foregroundStyle(tint).accessibilityHidden(true)
            if let cell {
                Text(highlight(cell, tint: tint)).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 12, design: .monospaced))
        .padding(.vertical, 3).padding(.trailing, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(changed && cell != nil ? tint.opacity(0.09) : Color.clear)
    }

    private func highlight(_ cell: DiffCell, tint: Color) -> AttributedString {
        var result = AttributedString(cell.text)
        for mark in cell.emphasis {
            if let range = Range(mark, in: result) { result[range].backgroundColor = tint.opacity(0.26) }
        }
        return result
    }
}
