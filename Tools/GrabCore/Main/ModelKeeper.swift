import Foundation
import Security

/// macOS prepares a text model for each app, then may delete it while the app runs. After that every
/// accurate read fails. This keeps a copy and puts back whatever goes missing.
public actor ModelKeeper: ModelKeeping {
    public enum Outcome: Sendable, Equatable { case intact, restored, noBackup, failed }
    private struct Manifest: Codable { var stamp: String; var files: [String: Int] }

    private let live: URL, backup: URL, stamp: String
    private var manifestURL: URL { backup.appending(path: "manifest.json") }

    public init(liveFolder: URL, backupFolder: URL, stamp: String) {
        live = liveFolder; backup = backupFolder; self.stamp = stamp
    }

    /// Does nothing if the backup is already complete. Copies to a temporary folder first, so a failed copy never replaces a good one.
    public func backUp() -> Bool {
        let fm = FileManager.default
        let before = Self.files(in: live)
        guard !before.isEmpty else { return false }
        if let manifest = currentManifest() {
            if manifest.files == before { return true }
            // macOS has started deleting the model, so the old backup is the better one.
            if manifest.files.keys.contains(where: { before[$0] == nil }) { return false }
        }
        let new = backup.deletingLastPathComponent().appending(path: "new-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: new) }
        do {
            try fm.createDirectory(at: new, withIntermediateDirectories: true)
            try fm.copyItem(at: live, to: new.appending(path: "files"))
            guard Self.files(in: live) == before, Self.files(in: new.appending(path: "files")) == before else { return false }
            try JSONEncoder().encode(Manifest(stamp: stamp, files: before)).write(to: new.appending(path: "manifest.json"))
            if fm.fileExists(atPath: backup.path) { _ = try fm.replaceItemAt(backup, withItemAt: new) } else { try fm.moveItem(at: new, to: backup) }
            return true
        } catch { return false }
    }

    public func restoreIfNeeded() -> Outcome {
        guard let manifest = currentManifest() else { return .noBackup }
        let fm = FileManager.default
        let present = Self.files(in: live)
        let missing = manifest.files.keys.filter { present[$0] == nil }
        if missing.isEmpty { return .intact }
        let saved = backup.appending(path: "files")
        guard Self.files(in: saved) == manifest.files else { return .failed }
        do {
            for path in missing {
                let target = live.appending(path: path)
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.copyItem(at: saved.appending(path: path), to: target)
            }
            return .restored
        } catch { return .failed }
    }

    private func currentManifest() -> Manifest? {
        guard let data = try? Data(contentsOf: manifestURL), let manifest = try? JSONDecoder().decode(Manifest.self, from: data) else { return nil }
        return manifest.stamp == stamp ? manifest : nil
    }

    /// Relative path and size of every file below a folder.
    private static func files(in folder: URL) -> [String: Int] {
        guard let all = FileManager.default.enumerator(atPath: folder.path) else { return [:] }
        var out: [String: Int] = [:]
        while let path = all.nextObject() as? String {
            if let a = all.fileAttributes, a[.type] as? FileAttributeType == .typeRegular { out[path] = a[.size] as? Int ?? 0 }
        }
        return out
    }

    /// Where macOS keeps this app's prepared model.
    public static var standardLiveFolder: URL {
        let app = Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appending(path: "\(app)/com.apple.e5rt.e5bundlecache")
    }

    /// The spare copy goes inside Mantel’s folder.
    public static func standard(backupFolder: URL) -> ModelKeeper {
        return ModelKeeper(liveFolder: standardLiveFolder,
                           backupFolder: backupFolder,
                           stamp: "\(ProcessInfo.processInfo.operatingSystemVersionString) \(codeHash())")
    }

    private static func codeHash() -> String {
        var code: SecCode?, still: SecStaticCode?, info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code, SecCodeCopyStaticCode(code, [], &still) == errSecSuccess, let still,
              SecCodeCopySigningInformation(still, [], &info) == errSecSuccess,
              let hash = (info as? [String: Any])?[kSecCodeInfoUnique as String] as? Data else { return "unsigned" }
        return hash.map { String(format: "%02x", $0) }.joined()
    }
}
