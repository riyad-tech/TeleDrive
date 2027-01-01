import Foundation

public enum UpdateCheckState: Equatable, Sendable {
    case idle
    case checking
    case upToDate(currentVersion: SemanticVersion)
    case updateAvailable(AppUpdateRelease)
    case downloading(release: AppUpdateRelease, progress: Double)
    case readyToInstall(release: AppUpdateRelease, verifiedFileURL: URL)
    case failed(String)
}

/// Manages Sparkle 2–compatible update checks, release notes, streaming download with progress,
/// and mandatory SHA-256 verification. Never silently installs updates or bypasses macOS security.
@MainActor
public final class UpdateService: ObservableObject {
    @Published public private(set) var state: UpdateCheckState = .idle
    @Published public var feedURLString: String

    public static let installationModeDescription = "Download-and-Verify (Manual DMG Installation)"
    public static let supportsAutomaticBundleReplacement = false

    public let currentVersion: SemanticVersion
    public let currentMacOSVersion: SemanticVersion
    private let downloadsDirectoryURL: URL
    private let allowLocalFileFeeds: Bool
    private var activeDownloadTask: Task<URL, Swift.Error>?
    private var activeDownloadRelease: AppUpdateRelease?

    public init(
        currentVersion: SemanticVersion = SemanticVersion(major: 1, minor: 0, patch: 0),
        currentMacOSVersion: SemanticVersion? = nil,
        defaultFeedURL: String = "https://github.com/riyad-tech/TeleDrive/releases/latest/download/appcast.xml",
        downloadsDirectoryURL: URL? = nil,
        allowLocalFileFeeds: Bool = true
    ) {
        self.currentVersion = currentVersion
        if let currentMacOSVersion {
            self.currentMacOSVersion = currentMacOSVersion
        } else {
            let os = ProcessInfo.processInfo.operatingSystemVersion
            self.currentMacOSVersion = SemanticVersion(
                major: os.majorVersion,
                minor: os.minorVersion,
                patch: os.patchVersion
            )
        }
        self.feedURLString = defaultFeedURL
        self.allowLocalFileFeeds = allowLocalFileFeeds
        if let downloadsDirectoryURL {
            self.downloadsDirectoryURL = downloadsDirectoryURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            self.downloadsDirectoryURL = appSupport.appendingPathComponent("TeleDrive/Updates", isDirectory: true)
        }
    }

    public func validateFeedURL(_ url: URL) throws {
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "https" {
            return
        }
        if scheme == "file" && allowLocalFileFeeds {
            try FileSecurityGuard.assertNotSymbolicLink(at: url)
            return
        }
        throw UpdateError.insecureFeedURL(url.absoluteString)
    }

    public func checkForUpdates(customFeedURL: URL? = nil) async {
        let resolvedURL: URL
        if let customFeedURL {
            resolvedURL = customFeedURL
        } else if let parsed = URL(string: feedURLString.trimmingCharacters(in: .whitespacesAndNewlines)) {
            resolvedURL = parsed
        } else {
            state = .failed(UpdateError.insecureFeedURL(feedURLString).localizedDescription)
            return
        }

        state = .checking
        do {
            try validateFeedURL(resolvedURL)
            let data: Data
            if resolvedURL.isFileURL {
                data = try Data(contentsOf: resolvedURL)
            } else {
                let (fetched, response) = try await URLSession.shared.data(from: resolvedURL)
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    throw UpdateError.downloadFailed("HTTP \(http.statusCode)")
                }
                data = fetched
            }

            let releases = try AppcastParser.parse(data: data)
            let compatible = releases.filter { release in
                guard let minOS = release.minimumMacOSVersion else { return true }
                return currentMacOSVersion >= minOS
            }

            if let newest = compatible.first, newest.version > currentVersion {
                state = .updateAvailable(newest)
                StructuredLogger.shared.log(.info, category: .network, "Update available", metadata: [
                    "version": newest.version.description
                ])
            } else {
                state = .upToDate(currentVersion: currentVersion)
            }
        } catch {
            state = .failed(error.localizedDescription)
            StructuredLogger.shared.log(.warning, category: .network, "Update check failed", metadata: [
                "error": error.localizedDescription
            ])
        }
    }

    /// Cancels any active update download, cleans up temporary `.part` files, and returns to `.updateAvailable`.
    public func cancelDownload() {
        activeDownloadTask?.cancel()
        activeDownloadTask = nil
        if let release = activeDownloadRelease {
            activeDownloadRelease = nil
            state = .updateAvailable(release)
        } else if case .downloading(let release, _) = state {
            state = .updateAvailable(release)
        }
    }

    /// Downloads an update to an owner-only local staging directory and enforces size + SHA-256 verification.
    /// Does NOT silently execute or replace the running app bundle.
    @discardableResult
    public func downloadUpdate(_ release: AppUpdateRelease) async throws -> URL {
        try validateFeedURL(release.downloadURL)

        if let minOS = release.minimumMacOSVersion, currentMacOSVersion < minOS {
            let err = UpdateError.unsupportedMacOSVersion(required: minOS.description)
            state = .failed(err.localizedDescription)
            throw err
        }

        guard let expectedSHA = release.expectedSHA256?.trimmingCharacters(in: .whitespacesAndNewlines),
              expectedSHA.count == 64 else {
            let err = UpdateError.missingChecksumOrSignature
            state = .failed(err.localizedDescription)
            throw err
        }

        try FileManager.default.createDirectory(
            at: downloadsDirectoryURL,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        let requiredBytes = max(release.expectedLength, 1024 * 1024)
        try DiskSpaceValidator.validateSpace(requiredBytes: requiredBytes, at: downloadsDirectoryURL)

        let targetURL = try FileSecurityGuard.safeChildURL(
            in: downloadsDirectoryURL,
            untrustedFileName: "TeleDrive-\(release.version).dmg"
        )
        let partURL = targetURL.appendingPathExtension("part")
        if FileManager.default.fileExists(atPath: partURL.path) {
            try? FileManager.default.removeItem(at: partURL)
        }

        activeDownloadTask?.cancel()
        activeDownloadRelease = release
        state = .downloading(release: release, progress: 0.0)

        let task = Task<URL, Swift.Error> { @MainActor in
            defer {
                if self.activeDownloadRelease?.id == release.id {
                    self.activeDownloadRelease = nil
                    self.activeDownloadTask = nil
                }
            }
            do {
                if release.downloadURL.isFileURL {
                    try Task.checkCancellation()
                    try FileSecurityGuard.assertNotSymbolicLink(at: release.downloadURL)
                    try FileManager.default.copyItem(at: release.downloadURL, to: partURL)
                    state = .downloading(release: release, progress: 1.0)
                } else {
                    let (asyncBytes, response) = try await URLSession.shared.bytes(from: release.downloadURL)
                    if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                        throw UpdateError.downloadFailed("HTTP \(http.statusCode)")
                    }
                    let expectedBytes = response.expectedContentLength > 0 ? response.expectedContentLength : release.expectedLength
                    FileManager.default.createFile(
                        atPath: partURL.path,
                        contents: nil,
                        attributes: [.posixPermissions: 0o600]
                    )
                    let handle = try FileHandle(forWritingTo: partURL)
                    defer { try? handle.close() }

                    var buffer = Data()
                    buffer.reserveCapacity(65_536)
                    var received: Int64 = 0

                    for try await byte in asyncBytes {
                        try Task.checkCancellation()
                        buffer.append(byte)
                        if buffer.count >= 65_536 {
                            try handle.write(contentsOf: buffer)
                            received += Int64(buffer.count)
                            buffer.removeAll(keepingCapacity: true)
                            if expectedBytes > 0 {
                                let progress = min(1.0, Double(received) / Double(expectedBytes))
                                state = .downloading(release: release, progress: progress)
                            }
                        }
                    }
                    if !buffer.isEmpty {
                        try handle.write(contentsOf: buffer)
                        received += Int64(buffer.count)
                    }
                }

                try Task.checkCancellation()

                // Validate downloaded byte size before SHA-256 verification.
                let actualLength = Int64((try? partURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                if actualLength <= 0 || (release.expectedLength > 0 && actualLength != release.expectedLength) {
                    try? FileManager.default.removeItem(at: partURL)
                    let err = UpdateError.fileSizeMismatch(expected: release.expectedLength, actual: actualLength)
                    state = .failed(err.localizedDescription)
                    throw err
                }

                // Mandatory SHA-256 verification before exposing installer to the user.
                let actualSHA = try FileMetadataExtractor.computeStreamingSHA256(for: partURL)
                guard actualSHA.lowercased() == expectedSHA.lowercased() else {
                    try? FileManager.default.removeItem(at: partURL)
                    let err = UpdateError.checksumMismatch(expected: expectedSHA, actual: actualSHA)
                    state = .failed(err.localizedDescription)
                    throw err
                }

                if FileManager.default.fileExists(atPath: targetURL.path) {
                    try FileManager.default.removeItem(at: targetURL)
                }
                try FileManager.default.moveItem(at: partURL, to: targetURL)
                FileSecurityGuard.enforceOwnerOnlyPermissions(at: targetURL, isDirectory: false)
                state = .readyToInstall(release: release, verifiedFileURL: targetURL)
                return targetURL
            } catch is CancellationError {
                try? FileManager.default.removeItem(at: partURL)
                state = .updateAvailable(release)
                throw UpdateError.downloadCancelled
            } catch {
                try? FileManager.default.removeItem(at: partURL)
                if case .failed = state {
                    // Keep specific error state.
                } else {
                    state = .failed(error.localizedDescription)
                }
                throw error
            }
        }

        activeDownloadTask = task
        return try await task.value
    }
}
