import AppKit
import SwiftUI

final class AISetup: ObservableObject {
    @Published private(set) var installed = BundledModel.isInstalled()
    @Published private(set) var busy = false
    @Published private(set) var fraction = 0.0
    @Published private(set) var error: AIInstallError?
    @Published private(set) var systemError: String?
    @Published private(set) var nearby: URL?
    private var work: Progress?
    private var timer: Timer?
    private var afterStopping: (() -> Void)?
    let manifest = AIManifest.current

    func refresh() {
        installed = BundledModel.isInstalled()
        let fm = FileManager.default
        let volumes = (fm.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("Laundry") }
        nearby = ([Bundle.main.bundleURL.deletingLastPathComponent()] + volumes)
            .map { $0.appendingPathComponent("Laundry-AI.laundryai") }
            .first { dir in manifest.map { fm.isReadableFile(atPath: dir.appendingPathComponent($0.runtime.name).path) } ?? false }
    }

    func start(folder: URL?) {
        guard let manifest, !busy else { return }
        let installer = AIInstaller(manifest: manifest, library: AIInstaller.library)
        let progress = Progress(totalUnitCount: manifest.size + 1)
        work = progress
        busy = true
        fraction = 0
        error = nil
        systemError = nil
        let fm = FileManager.default
        let previousInstalls = (try? fm.contentsOfDirectory(at: AIInstaller.library, includingPropertiesForKeys: nil,
                                                            options: [.skipsHiddenFiles])) ?? []
        let installedModels = previousInstalls.filter {
            $0 != installer.destination && fm.fileExists(atPath: $0.appendingPathComponent(".installed").path)
        }.map { $0.appendingPathComponent("Model") }
        let oldApps = (fm.urls(for: .applicationDirectory, in: .localDomainMask)
                       + fm.urls(for: .applicationDirectory, in: .userDomainMask))
            .map { $0.appendingPathComponent("Laundry.app/Contents/Resources/Model") }
        let oldModel = (installedModels + oldApps).first { BundledModel.isInstalled(at: $0) }
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.fraction = progress.fractionCompleted
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try installer.install(from: folder, previousModel: oldModel, progress: progress) }
            DispatchQueue.main.async {
                self.timer?.invalidate()
                self.timer = nil
                self.busy = false
                self.work = nil
                self.refresh()
                if case .failure(let failure) = result {
                    if let known = failure as? AIInstallError { self.error = known }
                    else { self.systemError = failure.localizedDescription }
                }
                self.afterStopping?()
                self.afterStopping = nil
            }
        }
    }

    func pause() { work?.cancel() }

    func stopBeforeQuitting(_ completion: @escaping () -> Void) -> Bool {
        guard busy else { return false }
        afterStopping = completion
        pause()
        return true
    }
}
