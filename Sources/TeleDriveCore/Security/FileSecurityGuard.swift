import Darwin
import Foundation

/// Centralized filesystem security guard enforcing path traversal prevention,
/// symlink rejection (via `lstat`), restrictive POSIX permissions (`0600`/`0700`),
/// and safe download/restore destination validation.
public enum FileSecurityGuard {
    private static let forbiddenSystemPrefixes = [
        "/System",
        "/usr",
        "/bin",
        "/sbin",
        "/etc",
        "/private/etc",
        "/Library/System"
    ]

    /// Sanitizes an untrusted filename (e.g. from Telegram message metadata) against path traversal,
    /// control characters, NUL bytes, hidden dotfiles, and excessive length.
    public static func sanitizeFilename(_ raw: String, fallback: String = "TeleDrive-File") -> String {
        // Strip NUL bytes and control characters.
        let strippedScalars = raw.unicodeScalars.filter { scalar in
            scalar.value >= 0x20 && scalar.value != 0x7F
        }
        var cleaned = String(String.UnicodeScalarView(strippedScalars))
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "\\", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .replacingOccurrences(of: "..", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip leading dots so untrusted names cannot create hidden dotfiles or `.` / `..`.
        while cleaned.hasPrefix(".") {
            cleaned.removeFirst()
        }
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)

        if cleaned.isEmpty || cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "._")).isEmpty {
            return fallback
        }

        // Cap length to 200 UTF-8 bytes while preserving extension.
        if cleaned.utf8.count > 200 {
            let url = URL(fileURLWithPath: cleaned)
            let ext = url.pathExtension
            let base = url.deletingPathExtension().lastPathComponent
            let maxBase = max(16, 195 - ext.utf8.count)
            let truncatedBase = String(base.prefix(maxBase))
            return ext.isEmpty ? truncatedBase : "\(truncatedBase).\(ext)"
        }

        return cleaned
    }

    /// Constructs a child URL strictly contained inside `baseDirectory`, throwing if path traversal is attempted.
    public static func safeChildURL(in baseDirectory: URL, untrustedFileName: String) throws -> URL {
        let safeName = sanitizeFilename(untrustedFileName)
        let resolvedBase = baseDirectory.standardizedFileURL.resolvingSymlinksInPath()
        let candidate = resolvedBase.appendingPathComponent(safeName, isDirectory: false).standardizedFileURL

        let basePrefix = resolvedBase.path.hasSuffix("/") ? resolvedBase.path : resolvedBase.path + "/"
        guard candidate.path.hasPrefix(basePrefix),
              candidate.deletingLastPathComponent().path == resolvedBase.path else {
            throw TeleDriveError.unsafeFilePath(untrustedFileName)
        }
        return candidate
    }

    /// Rejects symbolic links using POSIX `lstat` (which inspects the link itself without following it).
    public static func assertNotSymbolicLink(at url: URL) throws {
        var st = stat()
        if lstat(url.path, &st) == 0 {
            if (st.st_mode & S_IFMT) == S_IFLNK {
                throw TeleDriveError.symlinkNotAllowed(url.lastPathComponent)
            }
        }
    }

    /// Enforces owner-only POSIX permissions (`0700` for directories, `0600` for regular files).
    public static func enforceOwnerOnlyPermissions(at url: URL, isDirectory: Bool = false) {
        let mode = isDirectory ? 0o700 : 0o600
        try? FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
    }

    /// Reads POSIX permission bits (lower 9 bits, e.g. `0o600`) for verification and tests.
    public static func posixPermissions(at url: URL) -> Int? {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return nil }
        return Int(st.st_mode & 0o777)
    }

    /// Validates that a user download destination is a safe regular file path and not a symlink or system directory.
    public static func validateDownloadDestination(_ url: URL) throws {
        guard url.isFileURL else {
            throw TeleDriveError.unsafeFilePath(url.absoluteString)
        }
        let standardized = url.standardizedFileURL
        let path = standardized.path
        guard !path.contains("\0") else {
            throw TeleDriveError.unsafeFilePath(url.lastPathComponent)
        }
        for prefix in forbiddenSystemPrefixes {
            if path == prefix || path.hasPrefix(prefix + "/") {
                throw TeleDriveError.unsafeFilePath(path)
            }
        }
        try assertNotSymbolicLink(at: standardized)
        try assertNotSymbolicLink(at: standardized.deletingLastPathComponent())
    }

    /// Validates backup source and restore target paths against symlinks, self-overwrite, and unsafe locations.
    public static func validateRestorePaths(backupURL: URL, liveDatabaseURL: URL) throws {
        guard backupURL.isFileURL, liveDatabaseURL.isFileURL else {
            throw TeleDriveError.unsafeFilePath("Restore paths must be local file URLs.")
        }
        let cleanBackup = backupURL.standardizedFileURL
        let cleanLive = liveDatabaseURL.standardizedFileURL
        guard cleanBackup.path != cleanLive.path else {
            throw TeleDriveError.unsafeFilePath("Cannot restore a database over itself.")
        }
        try assertNotSymbolicLink(at: cleanBackup)
        try assertNotSymbolicLink(at: cleanLive)
        try assertNotSymbolicLink(at: cleanLive.deletingLastPathComponent())
    }
}
