import Foundation
import OSLog

public enum LogCategory: String, Codable, Sendable {
    case auth
    case database
    case sync
    case transfer
    case network
    case recovery
    case maintenance
}

public enum LogLevel: String, Codable, Sendable {
    case debug
    case info
    case warning
    case error
}

public struct StructuredLogEntry: Codable, Equatable, Sendable {
    public let timestamp: Date
    public let level: LogLevel
    public let category: LogCategory
    public let message: String
    public let metadata: [String: String]

    public init(
        timestamp: Date = Date(),
        level: LogLevel,
        category: LogCategory,
        message: String,
        metadata: [String: String] = [:]
    ) {
        self.timestamp = timestamp
        self.level = level
        self.category = category
        self.message = message
        self.metadata = metadata
    }
}

/// Scrubs sensitive credentials (API hashes, passwords, OTP codes, tokens) before any log is emitted or written.
public enum LogSanitizer {
    private static let sensitiveKeyFragments = ["password", "hash", "secret", "token", "otp", "code", "encryption", "key"]

    public static func redact(_ text: String) -> String {
        var result = text
        // Redact 32-char hex strings (such as Telegram API hashes or raw keys).
        if let regex = try? NSRegularExpression(pattern: "\\b[0-9a-fA-F]{32,64}\\b") {
            let range = NSRange(result.startIndex..., in: result)
            result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "[REDACTED_HEX]")
        }
        // Redact key=value patterns for sensitive fields.
        if let regex = try? NSRegularExpression(
            pattern: "(?i)(password|api_?hash|token|secret|otp|code)\\s*[:=]\\s*[^\\s,;]+"
        ) {
            let range = NSRange(result.startIndex..., in: result)
            result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "$1=[REDACTED]")
        }
        return result
    }

    public static func redactMetadata(_ metadata: [String: String]) -> [String: String] {
        var sanitized: [String: String] = [:]
        for (key, value) in metadata {
            let lowerKey = key.lowercased()
            if sensitiveKeyFragments.contains(where: { lowerKey.contains($0) }) {
                sanitized[key] = "[REDACTED]"
            } else {
                sanitized[key] = redact(value)
            }
        }
        return sanitized
    }
}

/// Structured logger writing to Apple `OSLog` and an owner-only (`0600`) rotating JSONL diagnostic log.
/// Never logs OTP codes, passwords, API hashes, auth tokens, or private file contents.
public final class StructuredLogger: @unchecked Sendable {
    public static let shared = StructuredLogger()

    private let lock = NSLock()
    private let logFileURL: URL
    private let maxFileBytes: Int64
    private let encoder: JSONEncoder
    private let osLogger = Logger(subsystem: "com.riyad.TeleDrive", category: "TeleDrive")

    public init(logFileURL: URL? = nil, maxFileBytes: Int64 = 2 * 1024 * 1024) {
        if let logFileURL {
            self.logFileURL = logFileURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            self.logFileURL = appSupport
                .appendingPathComponent("TeleDrive/Logs", isDirectory: true)
                .appendingPathComponent("teledrive.jsonl")
        }
        self.maxFileBytes = maxFileBytes
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        self.encoder = enc
    }

    public func log(
        _ level: LogLevel,
        category: LogCategory,
        _ message: String,
        metadata: [String: String] = [:]
    ) {
        let safeMessage = LogSanitizer.redact(message)
        let safeMetadata = LogSanitizer.redactMetadata(metadata)
        let entry = StructuredLogEntry(
            level: level,
            category: category,
            message: safeMessage,
            metadata: safeMetadata
        )

        switch level {
        case .debug: osLogger.debug("[\(category.rawValue, privacy: .public)] \(safeMessage, privacy: .public)")
        case .info: osLogger.info("[\(category.rawValue, privacy: .public)] \(safeMessage, privacy: .public)")
        case .warning: osLogger.warning("[\(category.rawValue, privacy: .public)] \(safeMessage, privacy: .public)")
        case .error: osLogger.error("[\(category.rawValue, privacy: .public)] \(safeMessage, privacy: .public)")
        }

        appendToFile(entry)
    }

    public func recentEntries(limit: Int = 100) -> [StructuredLogEntry] {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: logFileURL),
              let content = String(data: data, encoding: .utf8) else {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let lines = content.split(separator: "\n").suffix(limit)
        return lines.compactMap { line in
            try? decoder.decode(StructuredLogEntry.self, from: Data(line.utf8))
        }
    }

    public func currentLogDirectoryURL() -> URL {
        logFileURL.deletingLastPathComponent()
    }

    private func appendToFile(_ entry: StructuredLogEntry) {
        lock.lock()
        defer { lock.unlock() }

        let dir = logFileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(
            at: dir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        rotateIfNeededUnlocked()

        guard var data = try? encoder.encode(entry) else { return }
        data.append(0x0A) // newline

        if FileManager.default.fileExists(atPath: logFileURL.path) {
            if let handle = try? FileHandle(forWritingTo: logFileURL) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            }
        } else {
            FileManager.default.createFile(
                atPath: logFileURL.path,
                contents: data,
                attributes: [.posixPermissions: 0o600]
            )
        }
    }

    private func rotateIfNeededUnlocked() {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: logFileURL.path),
              let size = attrs[.size] as? Int64,
              size >= maxFileBytes else {
            return
        }
        let rotatedURL = logFileURL.deletingPathExtension().appendingPathExtension("prev.jsonl")
        try? FileManager.default.removeItem(at: rotatedURL)
        try? FileManager.default.moveItem(at: logFileURL, to: rotatedURL)
    }
}
