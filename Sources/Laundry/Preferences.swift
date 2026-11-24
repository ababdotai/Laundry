import AppKit
import SwiftUI

struct PreferencesView: View {
    @ObservedObject var session: Session

    var body: some View {
        TabView {
            Form {
                Section("拖动文件时提示的应用") {
                    ForEach(session.targets, id: \.self) { id in
                        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
                        HStack(spacing: 8) {
                            if let url {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 24, height: 24)
                            }
                            Text(url?.deletingPathExtension().lastPathComponent ?? id).lineLimit(1)
                            Spacer()
                            Button { session.targets.removeAll { $0 == id } } label: { Image(systemName: "minus.circle") }
                                .accessibilityLabel("移除 " + id).buttonStyle(.borderless)
                        }
                    }
                    Button(action: addTarget) { Label("添加应用…", systemImage: "plus") }
                }
            }
            .tabItem { Label("触发应用", systemImage: "macwindow.on.rectangle") }

            Form {
                Section("清洗副本时") {
                    Picker("处理方式", selection: $session.method) {
                        Text("用占位符替换").tag("replace")
                        Text("删除原文").tag("remove")
                    }
                }
                Section {
                    ForEach(categoryOrder, id: \.self) { k in
                        Toggle(labels[k] ?? k, isOn: Binding(get: { session.automatic.contains(k) }, set: { yes in
                            if yes { session.automatic.insert(k) } else { session.automatic.remove(k) }
                        })).accessibilityLabel(labels[k] ?? k)
                    }
                } header: { Text("自动清洗") } footer: {
                    Text("当命中类别全部在所选范围内时自动清洗。遇到待复核内容会先询问。")
                }
            }
            .tabItem { Label("清洗偏好", systemImage: "slider.horizontal.3") }
        }
        .formStyle(.grouped)
        .frame(width: 404, height: 425)
    }

    private func addTarget() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.applicationBundle]
        picker.directoryURL = URL(fileURLWithPath: "/Applications")
        if picker.runModal() == .OK, let url = picker.url, let id = Bundle(url: url)?.bundleIdentifier,
           !session.targets.contains(id) { session.targets.append(id) }
    }
}
