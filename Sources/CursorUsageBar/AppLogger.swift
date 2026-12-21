import AppKit
import Foundation

/// Lightweight file logger for troubleshooting errors.
/// Writes to `~/Library/Logs/CursorUsageBar/error.log`.
/// Opens and closes the file on each write so deleting the file or folder while
/// the app is running never breaks subsequent writes.
enum AppLogger {
    private static let queue = DispatchQueue(label: "com.cursorusagebar.logger", qos: .utility)
    private static let maxFileSizeBytes: UInt64 = 10 * 1024 * 1024 // 10 MB

    private static let logDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss zzz"
        return formatter
    }()

    private static let rotationDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()

    static var logsDirectoryURL: URL {
        let base = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library", isDirectory: true)
        return base
            .appendingPathComponent("Logs", isDirectory: true)
            .appendingPathComponent("CursorUsageBar", isDirectory: true)
    }

    static var logFileURL: URL {
        logsDirectoryURL.appendingPathComponent("error.log", isDirectory: false)
    }

    static var displayPath: String {
        "~/Library/Logs/CursorUsageBar/error.log"
    }

    static func error(_ category: String, _ message: String) {
        log(level: "ERROR", category: category, message: message)
    }

    static func info(_ category: String, _ message: String) {
        log(level: "INFO", category: category, message: message)
    }

    private static func log(level: String, category: String, message: String) {
        let now = Date()
        let sanitized = message.replacingOccurrences(of: "\n", with: "\\n")

        queue.async {
            logDateFormatter.timeZone = .current
            let timestamp = logDateFormatter.string(from: now)
            let line = "[\(timestamp)] [\(level)] [\(category)] \(sanitized)\n"
            writeLine(line)
        }
    }

    private static func writeLine(_ line: String) {
        let fm = FileManager.default
        let dir = logsDirectoryURL
        let file = logFileURL

        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)

            if fm.fileExists(atPath: file.path),
               let attrs = try? fm.attributesOfItem(atPath: file.path),
               let size = attrs[.size] as? UInt64,
               size > maxFileSizeBytes {
                let stamp = rotationDateFormatter.string(from: Date())
                var rotated = dir.appendingPathComponent("error-\(stamp).log", isDirectory: false)
                var suffix = 1
                while fm.fileExists(atPath: rotated.path) {
                    rotated = dir.appendingPathComponent("error-\(stamp)-\(suffix).log", isDirectory: false)
                    suffix += 1
                }
                try? fm.moveItem(at: file, to: rotated)
            }

            if !fm.fileExists(atPath: file.path) {
                fm.createFile(atPath: file.path, contents: nil)
            }

            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            if let data = line.data(using: .utf8) {
                try handle.write(contentsOf: data)
            }
        } catch {
            // Never crash the app if logging fails
        }
    }

    @MainActor
    static func openLogFile() {
        queue.sync {
            let fm = FileManager.default
            try? fm.createDirectory(at: logsDirectoryURL, withIntermediateDirectories: true)
            if !fm.fileExists(atPath: logFileURL.path) {
                fm.createFile(atPath: logFileURL.path, contents: nil)
            }
        }
        NSWorkspace.shared.open(logFileURL)
    }

    @MainActor
    static func showLogsInFinder() {
        let fileExists: Bool = queue.sync {
            let fm = FileManager.default
            try? fm.createDirectory(at: logsDirectoryURL, withIntermediateDirectories: true)
            return fm.fileExists(atPath: logFileURL.path)
        }
        if fileExists {
            NSWorkspace.shared.activateFileViewerSelecting([logFileURL])
        } else {
            NSWorkspace.shared.open(logsDirectoryURL)
        }
    }
}
