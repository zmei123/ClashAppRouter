import Foundation

public enum ConfigStoreError: LocalizedError {
    case corruptStore(backupPath: String, underlying: String)

    public var errorDescription: String? {
        switch self {
        case .corruptStore(let backupPath, let underlying):
            return "本地规则文件损坏（已自动备份至 \(backupPath)）：\(underlying)"
        }
    }
}

public final class ConfigStore {
    public let baseDirectory: URL
    public let storeFileURL: URL
    public let backupsDirectory: URL
    public private(set) var lastLoadError: String?

    public init(baseDirectory: URL? = nil) {
        let resolvedBase = baseDirectory ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/ClashAppRouter", isDirectory: true)
        self.baseDirectory = resolvedBase
        self.storeFileURL = resolvedBase.appendingPathComponent("rules.json")
        self.backupsDirectory = resolvedBase.appendingPathComponent("backups", isDirectory: true)
    }

    public func load() -> RouterStoreData {
        lastLoadError = nil
        let fm = FileManager.default
        guard fm.fileExists(atPath: storeFileURL.path) else {
            return RouterStoreData()
        }
        do {
            let data = try Data(contentsOf: storeFileURL)
            return try JSONDecoder().decode(RouterStoreData.self, from: data)
        } catch {
            // Preserve corrupt file before any subsequent save could overwrite it
            let stamp = Int(Date().timeIntervalSince1970)
            let backupURL = backupsDirectory.appendingPathComponent("rules.json.corrupt-\(stamp)")
            try? fm.createDirectory(at: backupsDirectory, withIntermediateDirectories: true)
            try? fm.copyItem(at: storeFileURL, to: backupURL)
            lastLoadError = ConfigStoreError.corruptStore(
                backupPath: backupURL.path,
                underlying: error.localizedDescription
            ).localizedDescription
            return RouterStoreData()
        }
    }

    public func save(_ storeData: RouterStoreData) throws {
        try FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(storeData)
        try data.write(to: storeFileURL, options: .atomic)
    }

    public func ensureInitialBackup(sourceURL: URL, backupName: String) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: sourceURL.path) else { return }
        try fm.createDirectory(at: backupsDirectory, withIntermediateDirectories: true)
        let dirSlug = Self.stableSlug(for: sourceURL.deletingLastPathComponent().path)
        let scopedDir = backupsDirectory.appendingPathComponent(dirSlug, isDirectory: true)
        try fm.createDirectory(at: scopedDir, withIntermediateDirectories: true)
        let dest = scopedDir.appendingPathComponent(backupName)
        if !fm.fileExists(atPath: dest.path) {
            try fm.copyItem(at: sourceURL, to: dest)
        }
    }

    private static func stableSlug(for path: String) -> String {
        var hash: UInt64 = 5381
        for byte in path.utf8 {
            hash = ((hash << 5) &+ hash) &+ UInt64(byte)
        }
        return String(format: "%016llx", hash)
    }
}
