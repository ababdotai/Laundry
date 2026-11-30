import Foundation
import CryptoKit
import Darwin

struct AIManifest: Decodable {
    struct Asset: Decodable { let name: String; let size: Int64; let sha256: String }
    struct ModelFile: Decodable { let path: String; let sha256: String; let parts: [Asset] }
    let id: String
    let baseURL: URL?
    let runtime: Asset
    let model: [ModelFile]
    var size: Int64 { model.flatMap(\.parts).reduce(runtime.size) { $0 + $1.size } }

    static let current: AIManifest? = {
        guard let file = Bundle.main.url(forResource: "AIComponents", withExtension: "json"),
              let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(AIManifest.self, from: data)
    }()
}

enum AIInstallError: Error { case integrity, source, transfer, unpack, busy, cancelled }

// The app pins the manifest. A component folder or web server supplies only the named bytes.
struct AIInstaller {
    let manifest: AIManifest
    let library: URL
    let fm = FileManager.default
    static let library = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Laundry/AI", isDirectory: true)
    var destination: URL { library.appendingPathComponent(manifest.id, isDirectory: true) }
    var ready: Bool {
        fm.isExecutableFile(atPath: destination.appendingPathComponent("Runtime/bin/python3.13").path)
            && BundledModel.isInstalled(at: destination.appendingPathComponent("Model"))
            && (try? String(contentsOf: destination.appendingPathComponent(".installed"), encoding: .utf8)) == manifest.id
    }

    func install(from folder: URL?, previousModel: URL? = nil, progress: Progress) throws {
        try fm.createDirectory(at: library, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let lock = open(library.appendingPathComponent("install.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard lock >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        defer { close(lock) }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw AIInstallError.busy }
        if ready { return }

        let cache = library.appendingPathComponent(".parts-" + manifest.id)
        // Only one installer holds the lock, so an interrupted extraction can be rebuilt safely.
        let stage = library.appendingPathComponent(".install-" + manifest.id)
        if fm.fileExists(atPath: stage.path) { try fm.removeItem(at: stage) }
        try fm.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: stage) }
        try fm.createDirectory(at: cache, withIntermediateDirectories: true)
        progress.totalUnitCount = manifest.size + 1
        var completed: Int64 = 0

        func check() throws { if progress.isCancelled { throw AIInstallError.cancelled } }
        func stream(_ url: URL, into output: FileHandle, size: Int64, expected: String) throws {
            let input = try FileHandle(forReadingFrom: url)
            defer { try? input.close() }
            var digest = SHA256(), count: Int64 = 0
            while let block = try input.read(upToCount: 1 << 20), !block.isEmpty {
                try check()
                count += Int64(block.count)
                guard count <= size else { throw AIInstallError.integrity }
                digest.update(data: block)
                try output.write(contentsOf: block)
                progress.completedUnitCount = max(progress.completedUnitCount, completed + count)
            }
            guard count == size, digest.finalize().map({ String(format: "%02x", $0) }).joined() == expected
            else { throw AIInstallError.integrity }
            completed += count
        }
        func append(_ asset: AIManifest.Asset, to output: FileHandle) throws {
            try check()
            let file: URL
            if let folder {
                file = folder.appendingPathComponent(asset.name)
                guard fm.isReadableFile(atPath: file.path) else { throw AIInstallError.source }
            } else {
                guard let base = manifest.baseURL else { throw AIInstallError.source }
                file = cache.appendingPathComponent(asset.name)
                if fileSize(file) != asset.size {
                    try fetchAsset(asset, base: base, file: file) { bytes in
                        progress.completedUnitCount = max(progress.completedUnitCount, completed + bytes)
                        try check()
                    }
                }
            }
            do { try stream(file, into: output, size: asset.size, expected: asset.sha256) }
            catch AIInstallError.integrity {
                if folder == nil { try? fm.removeItem(at: file) }
                throw AIInstallError.integrity
            }
        }
        func write(_ url: URL, _ fill: (FileHandle) throws -> Void) throws {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard fm.createFile(atPath: url.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
            let out = try FileHandle(forWritingTo: url)
            defer { try? out.close() }
            try fill(out)
            try out.close()
        }

        let archive = stage.appendingPathComponent("engine.tar.gz")
        try write(archive) { try append(manifest.runtime, to: $0) }
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-xzf", archive.path, "-C", stage.path]
        try run(tar, polling: check)
        guard tar.terminationStatus == 0 else { throw AIInstallError.unpack }
        try fm.removeItem(at: archive)

        for item in manifest.model {
            try check()
            let target = stage.appendingPathComponent("Model/" + item.path)
            let bytes = item.parts.reduce(Int64(0)) { $0 + $1.size }
            if let old = previousModel?.appendingPathComponent(item.path), fileSize(old) == bytes {
                do {
                    try write(target) { try stream(old, into: $0, size: bytes, expected: item.sha256) }
                    continue
                } catch AIInstallError.integrity { try fm.removeItem(at: target) }
            }
            try write(target) { out in for part in item.parts { try append(part, to: out) } }
        }
        try check()
        guard fm.isExecutableFile(atPath: stage.appendingPathComponent("Runtime/bin/python3.13").path),
              BundledModel.isInstalled(at: stage.appendingPathComponent("Model")) else { throw AIInstallError.unpack }
        try manifest.id.write(to: stage.appendingPathComponent(".installed"), atomically: true, encoding: .utf8)
        if fm.fileExists(atPath: destination.path) {
            _ = try fm.replaceItemAt(destination, withItemAt: stage)
        } else { try fm.moveItem(at: stage, to: destination) }
        try? fm.removeItem(at: cache)
        progress.completedUnitCount = progress.totalUnitCount
    }

    // The same pinned artifact may be mirrored as smaller files on slow release hosts.
    // Only its verified bytes are ever handed to the extractor or model directory.
    private func fetchAsset(_ asset: AIManifest.Asset, base: URL, file: URL, report: (Int64) throws -> Void) throws {
        let blockSize: Int64 = 8 * 1024 * 1024
        do {
            try AIAssetDownload(url: base.appendingPathComponent(asset.name), file: file, size: asset.size).fetch(report: report)
            return
        } catch AIAssetSourceError.unavailable {
            guard asset.size > blockSize else { throw AIInstallError.transfer }
        }
        if !fm.fileExists(atPath: file.path) {
            guard fm.createFile(atPath: file.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        }
        let merged = try FileHandle(forWritingTo: file)
        defer { try? merged.close() }
        // A quit during the short copy below can leave a partially appended block.
        var completed = min(fileSize(file), asset.size) / blockSize * blockSize
        try merged.truncate(atOffset: UInt64(completed))
        try merged.seek(toOffset: UInt64(completed))
        while completed < asset.size {
            let length = min(blockSize, asset.size - completed)
            let name = asset.name + String(format: ".p%03d", Int(completed / blockSize))
            let part = file.deletingLastPathComponent().appendingPathComponent(name)
            if fileSize(part) != length {
                do {
                    try AIAssetDownload(url: base.appendingPathComponent(name), file: part, size: length).fetch {
                        try report(completed + $0)
                    }
                } catch AIAssetSourceError.unavailable { throw AIInstallError.transfer }
            }
            try report(completed)
            let block = try Data(contentsOf: part)
            guard block.count == length else { throw AIInstallError.integrity }
            try merged.write(contentsOf: block)
            completed += length
            try fm.removeItem(at: part)
        }
        try merged.close()
    }

    private func fileSize(_ url: URL) -> Int64 {
        (try? fm.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? -1
    }

    private func run(_ process: Process, polling: () throws -> Void) throws {
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        do {
            while process.isRunning {
                try polling()
                Thread.sleep(forTimeInterval: 0.12)
            }
        } catch {
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
            throw error
        }
        process.waitUntilExit()
    }

}
