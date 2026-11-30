import Foundation

enum BundledModel {
    static let name = "Decider Flash v1.3 · MLX 4-bit"
    static var componentRoot: URL? {
        guard let manifest = AIManifest.current else { return Bundle.main.resourceURL }
        let installer = AIInstaller(manifest: manifest, library: AIInstaller.library)
        return installer.ready ? installer.destination : nil
    }
    static var directory: URL? { componentRoot?.appendingPathComponent("Model", isDirectory: true) }

    // Components of the pinned conversion shipped by build-app.sh. Check metadata
    // only so opening settings doesn't read the weights or start an inference job.
    static let components = [
        "config.json", "decision_config.json", "joint_config.json", "processor_config.json",
        "tokenizer.json", "tokenizer_config.json", "chat_template.jinja",
        "model-00001-of-00001.safetensors", "locate-span/locate_config.json",
        "locate-span/adapter.safetensors", "locate-span/head.safetensors"
    ]

    static func isInstalled(at directory: URL? = directory) -> Bool {
        guard let directory else { return false }
        return components.allSatisfy { name in
            let file = directory.appendingPathComponent(name)
            guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isReadableKey, .fileSizeKey])
            else { return false }
            return info.isRegularFile == true && info.isReadable == true && (info.fileSize ?? 0) > 0
        }
    }
}
