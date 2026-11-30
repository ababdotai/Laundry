import AppKit
import SwiftUI
import ImageIO

struct SettingsLogo: NSViewRepresentable {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let url = Bundle.main.url(forResource: "wash-cycle", withExtension: "gif")
    private static let still: NSImage? = {
        guard let url, let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let frame = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return NSImage(systemSymbolName: "washer", accessibilityDescription: nil)
        }
        return NSImage(cgImage: frame, size: .zero)
    }()

    func makeNSView(context: Context) -> NSImageView {
        let view = NSImageView()
        view.imageScaling = .scaleProportionallyUpOrDown
        return view
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSImageView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 42, height: 42))
    }

    func updateNSView(_ view: NSImageView, context: Context) {
        let animate = !reduceMotion && Self.url != nil
        guard view.image == nil || view.animates != animate else { return }
        view.image = animate ? Self.url.flatMap(NSImage.init(contentsOf:)) : Self.still
        view.animates = animate
    }

    static func dismantleNSView(_ view: NSImageView, coordinator: ()) { view.animates = false }
}

struct AppUpdateButton: View {
    @ObservedObject var updates: AppUpdates
    let tr: (String, String) -> String
    @FocusState private var focused: Bool
    @Environment(\.openURL) private var openURL

    private var caption: String {
        switch updates.status {
        case .idle: return tr("检查更新", "Check updates")
        case .checking: return tr("检查中", "Checking…")
        case .current: return tr("已是最新", "Up to date")
        case .unpublished: return tr("暂无发布", "No releases")
        case .failed: return tr("点击重试", "Try again")
        case .available(let tag): return tag.hasPrefix("v") ? tag : "v" + tag
        }
    }

    var body: some View {
        let url = updates.status.releasePage
        let hint = url == nil ? tr("从 GitHub 检查更新", "Check GitHub for updates") : tr("查看新版本", "View release")
        Button {
            if let url { openURL(url) }
            else { Task { await updates.check(force: true) } }
        } label: {
            VStack(spacing: 3) {
                Group {
                    if updates.status == .checking { ProgressView().controlSize(.small) }
                    else { Image(systemName: url == nil ? "arrow.triangle.2.circlepath" : "arrow.down.circle.fill")
                            .font(.system(size: 17, weight: .semibold)) }
                }.frame(height: 22)
                Text(caption).font(.caption2.weight(.medium)).monospacedDigit()
            }
            .foregroundStyle(url == nil ? Color.secondary : Color.accentColor)
            .frame(minWidth: 58, minHeight: 40).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($focused).focusEffectDisabled()
        .background { if focused { RoundedRectangle(cornerRadius: 8).fill(.quaternary) } }
        .disabled(updates.status == .checking)
        .help(hint).accessibilityLabel(hint).accessibilityValue(caption).accessibilityIdentifier("app-updates")
    }
}
