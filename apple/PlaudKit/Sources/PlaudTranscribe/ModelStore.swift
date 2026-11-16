import Foundation
import WhisperKit

/// Downloaded models live in <root>/<model id>/ (Core ML files + tokenizer), one folder each, so deleting a model
/// is removing its folder. A model only counts as installed once `ready.json` exists, which is written after the
/// first successful load: that load fetches the tokenizer and lets Core ML compile the model for this chip.
public final class ModelStore: @unchecked Sendable {
    public let root: URL

    public init(root: URL) {
        self.root = root
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var r = root
        var v = URLResourceValues()
        v.isExcludedFromBackup = true      // re-downloadable, keep it out of iCloud backups
        try? r.setResourceValues(v)
    }

    /// ~/Library/Application Support/NotePinSync/Models (Mac) or the app's Application Support/Models (iOS).
    public static func defaultRoot() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        #if os(macOS)
        return base.appendingPathComponent("NotePinSync/Models", isDirectory: true)
        #else
        return base.appendingPathComponent("Models", isDirectory: true)
        #endif
    }

    private struct Ready: Codable { let folder: String }

    func base(_ id: String) -> URL { root.appendingPathComponent(id, isDirectory: true) }
    private func marker(_ id: String) -> URL { base(id).appendingPathComponent("ready.json") }

    public func isInstalled(_ id: String) -> Bool { modelFolder(id) != nil }

    public func modelFolder(_ id: String) -> URL? {
        guard let d = try? Data(contentsOf: marker(id)), let r = try? JSONDecoder().decode(Ready.self, from: d) else { return nil }
        let u = base(id).appendingPathComponent(r.folder, isDirectory: true)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    public func bytes(_ id: String) -> Int64 { Self.size(of: base(id)) }
    public var totalBytes: Int64 { Self.size(of: root) }

    public func delete(_ id: String) throws {
        let b = base(id)
        if FileManager.default.fileExists(atPath: b.path) { try FileManager.default.removeItem(at: b) }
    }

    /// Download, then load once. `downloaded(fraction)` reports the download; `preparing()` fires when it switches
    /// to the one-time Core ML compile, which can take a few minutes for the large model on a phone.
    public func install(_ id: String,
                        downloaded: @escaping @Sendable (Double) -> Void,
                        preparing: @escaping @Sendable () -> Void) async throws {
        let b = base(id)
        try? FileManager.default.removeItem(at: marker(id))
        try FileManager.default.createDirectory(at: b, withIntermediateDirectories: true)
        let folder = try await WhisperKit.download(variant: id, downloadBase: b, from: ModelCatalog.repo) { p in
            downloaded(p.fractionCompleted)
        }
        try Task.checkCancellation()
        preparing()
        let kit = try await WhisperKit(WhisperKitConfig(
            model: id, downloadBase: b, modelFolder: folder.path, tokenizerFolder: b,
            verbose: false, logLevel: .none, prewarm: true, load: true, download: false))
        await kit.unloadModels()
        try Task.checkCancellation()
        let rel = folder.path.replacingOccurrences(of: b.path + "/", with: "")
        try JSONEncoder().encode(Ready(folder: rel)).write(to: marker(id), options: .atomic)
    }

    static func size(of dir: URL) -> Int64 {
        guard let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) else { return 0 }
        var n: Int64 = 0
        for case let u as URL in e {
            n += Int64((try? u.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0)
        }
        return n
    }
}
