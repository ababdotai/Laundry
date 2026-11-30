import XCTest
import CryptoKit
@testable import Laundry

final class AIInstallerTests: XCTestCase {
    private func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func testCorruptComponentsAndInterruptedRetry() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: tmp) }
        let folder = tmp.appendingPathComponent("pack")
        let bin = tmp.appendingPathComponent("Runtime/bin")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try fm.createDirectory(at: bin, withIntermediateDirectories: true)
        let python = bin.appendingPathComponent("python3.13")
        try Data("fixture".utf8).write(to: python)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: python.path)
        let archive = folder.appendingPathComponent("engine.tgz")
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-czf", archive.path, "-C", tmp.path, "Runtime"]
        try tar.run()
        tar.waitUntilExit()
        XCTAssertEqual(tar.terminationStatus, 0)
        let bytes = try Data(contentsOf: archive)
        let payload = Data("model fixture".utf8)
        let part = AIManifest.Asset(name: "chunk", size: Int64(payload.count), sha256: digest(payload))
        let model = BundledModel.components.map { AIManifest.ModelFile(path: $0, sha256: part.sha256, parts: [part]) }
        let manifest = AIManifest(id: "test-v1", baseURL: nil,
                                  runtime: .init(name: "engine.tgz", size: Int64(bytes.count), sha256: digest(bytes)), model: model)
        let installer = AIInstaller(manifest: manifest, library: tmp.appendingPathComponent("support"))
        let chunk = folder.appendingPathComponent("chunk")
        try Data(repeating: 0, count: payload.count).write(to: chunk)
        XCTAssertThrowsError(try installer.install(from: folder, progress: Progress())) {
            XCTAssertEqual($0 as? AIInstallError, .integrity)
        }
        XCTAssertFalse(installer.ready)
        XCTAssertFalse(fm.fileExists(atPath: installer.destination.path))
        let paused = Progress()
        paused.cancel()
        XCTAssertThrowsError(try installer.install(from: folder, progress: paused)) {
            XCTAssertEqual($0 as? AIInstallError, .cancelled)
        }
        try payload.write(to: chunk)
        try installer.install(from: folder, progress: Progress())
        XCTAssertTrue(installer.ready)
        try fm.removeItem(at: chunk)
        let next = AIManifest(id: "test-v2", baseURL: nil, runtime: manifest.runtime, model: manifest.model)
        let upgrade = AIInstaller(manifest: next, library: installer.library)
        try upgrade.install(from: folder, previousModel: installer.destination.appendingPathComponent("Model"), progress: Progress())
        XCTAssertTrue(upgrade.ready)
        XCTAssertTrue(installer.ready)
        try fm.removeItem(at: folder)
        try installer.install(from: folder, progress: Progress())
        XCTAssertTrue(installer.ready)
    }

    func testPackagedReleaseWhenRequested() throws {
        let env = ProcessInfo.processInfo.environment
        guard let file = env["LAUNDRY_TEST_MANIFEST"], let support = env["LAUNDRY_TEST_SUPPORT"]
        else { throw XCTSkip("Set test manifest and isolated support directory for release acceptance.") }
        let manifest = try JSONDecoder().decode(AIManifest.self, from: Data(contentsOf: URL(fileURLWithPath: file)))
        let installer = AIInstaller(manifest: manifest, library: URL(fileURLWithPath: support))
        let folder = env["LAUNDRY_TEST_PACK"].map { URL(fileURLWithPath: $0) }
        try installer.install(from: folder, progress: Progress())
        XCTAssertTrue(installer.ready)
    }
}
