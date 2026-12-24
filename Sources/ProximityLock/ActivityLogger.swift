import AppKit
import Foundation

final class ActivityLogger {
    private let fileManager = FileManager.default
    private let maxFileBytes: UInt64 = 2 * 1024 * 1024
    private let queue = DispatchQueue(label: "com.proximitylock.logger", qos: .utility)

    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()

    let logFileURL: URL

    init() {
        let logsRoot = fileManager.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library")
        let appLogDir = logsRoot
            .appendingPathComponent("Logs", isDirectory: true)
            .appendingPathComponent("ProximityLock", isDirectory: true)
        self.logFileURL = appLogDir.appendingPathComponent("proximitylock.log", isDirectory: false)
    }

    var logFilePath: String {
        logFileURL.path
    }

    func log(_ message: String) {
        let timestamp = Self.timestampFormatter.string(from: Date())
        let line = "[\(timestamp)] \(message)\n"
        queue.async { [weak self] in
            self?.appendLineLocked(line)
        }
    }

    func openLogFile() {
        queue.sync {
            ensureFileExistsLocked()
        }
        DispatchQueue.main.async { [logFileURL] in
            NSWorkspace.shared.open(logFileURL)
        }
    }

    private func ensureDirectoryLocked() {
        let dir = logFileURL.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: dir.path) {
            try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    private func ensureFileExistsLocked() {
        ensureDirectoryLocked()
        if !fileManager.fileExists(atPath: logFileURL.path) {
            fileManager.createFile(atPath: logFileURL.path, contents: Data(), attributes: nil)
        }
    }

    private func rotateIfNeededLocked() {
        guard let attrs = try? fileManager.attributesOfItem(atPath: logFileURL.path),
              let size = attrs[.size] as? UInt64,
              size >= maxFileBytes else {
            return
        }
        let backupURL = logFileURL.deletingLastPathComponent().appendingPathComponent("proximitylock.log.1")
        try? fileManager.removeItem(at: backupURL)
        try? fileManager.moveItem(at: logFileURL, to: backupURL)
    }

    private func appendLineLocked(_ line: String) {
        ensureDirectoryLocked()
        rotateIfNeededLocked()
        ensureFileExistsLocked()

        guard let data = line.data(using: .utf8),
              let handle = try? FileHandle(forWritingTo: logFileURL) else {
            return
        }
        defer {
            try? handle.close()
        }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
    }
}
