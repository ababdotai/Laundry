import XCTest
@testable import Laundry

final class BundledModelTests: XCTestCase {
    func testInstallationRequiresReadableNonemptyModelAndLocateFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("locate-span"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for component in BundledModel.components {
            try Data([0x01]).write(to: root.appendingPathComponent(component))
        }
        XCTAssertTrue(BundledModel.isInstalled(at: root))
        let head = root.appendingPathComponent("locate-span/head.safetensors")
        try Data().write(to: head)
        XCTAssertFalse(BundledModel.isInstalled(at: root))
        try FileManager.default.removeItem(at: head)
        XCTAssertFalse(BundledModel.isInstalled(at: root))
        try FileManager.default.createDirectory(at: head, withIntermediateDirectories: false)
        XCTAssertFalse(BundledModel.isInstalled(at: root))
        XCTAssertFalse(BundledModel.isInstalled(at: nil))
    }
}
