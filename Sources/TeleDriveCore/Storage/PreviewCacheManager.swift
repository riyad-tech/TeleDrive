import Combine
import Foundation

/// Managed local preview cache for Quick Look and thumbnails with size guardrails and LRU eviction.
/// Never silently downloads multi-hundred-megabyte files just for previewing.
@MainActor
public final class PreviewCacheManager: ObservableObject {
    @Published public private(set) var isPreparingPreview = false
    @Published public private(set) var activePreviewFileID: Int?

    private let transport: any TelegramStorageTransport
    private let cacheDirectoryURL: URL
    public let maxAutoPreviewBytes: Int64
    public let maxCacheBytes: Int64

    private var cancellables = Set<AnyCancellable>()
    private var waitingContinuations: [Int: [CheckedContinuation<TelegramFileSnapshot, Swift.Error>]] = [:]

    public init(
        transport: any TelegramStorageTransport,
        cacheDirectoryURL: URL? = nil,
        maxAutoPreviewBytes: Int64 = 50 * 1024 * 1024,
        maxCacheBytes: Int64 = 250 * 1024 * 1024
    ) {
        self.transport = transport
        self.maxAutoPreviewBytes = maxAutoPreviewBytes
        self.maxCacheBytes = maxCacheBytes
        if let cacheDirectoryURL {
            self.cacheDirectoryURL = cacheDirectoryURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            self.cacheDirectoryURL = appSupport.appendingPathComponent("TeleDrive/PreviewCache", isDirectory: true)
        }
        bindEvents()
    }

    private func bindEvents() {
        transport.storageEventPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] event in
                if case .fileUpdated(let snapshot) = event, snapshot.isDownloadingCompleted {
                    self?.resumeWaiters(for: snapshot.fileID, result: .success(snapshot))
                }
            }
            .store(in: &cancellables)
    }

    /// Returns a cached preview URL if already present on disk (without any network download).
    public func existingCachedURL(for file: DriveFile) -> URL? {
        if let local = file.localURL, FileManager.default.isReadableFile(atPath: local.path) {
            return local
        }
        let candidate = cacheURL(for: file)
        if FileManager.default.isReadableFile(atPath: candidate.path) {
            touchFile(at: candidate)
            return candidate
        }
        return nil
    }

    /// Prepares a local file URL suitable for native macOS Quick Look preview.
    public func preparePreviewURL(for file: DriveFile) async throws -> URL {
        if let existing = existingCachedURL(for: file) {
            return existing
        }

        guard file.size <= maxAutoPreviewBytes else {
            throw TeleDriveError.previewFileTooLarge(
                fileName: file.effectiveName,
                size: file.size,
                limit: maxAutoPreviewBytes
            )
        }

        guard transport.isReady else { throw TeleDriveError.notConnected }
        guard file.telegramFileID > 0 else {
            throw TeleDriveError.remoteFileUnavailable(file.effectiveName)
        }

        isPreparingPreview = true
        activePreviewFileID = file.telegramFileID
        defer {
            isPreparingPreview = false
            activePreviewFileID = nil
        }

        let initial = try await transport.downloadFile(fileID: file.telegramFileID, priority: 32)
        let completed: TelegramFileSnapshot
        if initial.isDownloadingCompleted && !initial.localPath.isEmpty {
            completed = initial
        } else {
            completed = try await waitForDownloadCompletion(fileID: file.telegramFileID)
        }

        guard !completed.localPath.isEmpty,
              FileManager.default.isReadableFile(atPath: completed.localPath) else {
            throw TeleDriveError.remoteFileUnavailable(file.effectiveName)
        }

        try ensureCacheDirectory()
        try FileSecurityGuard.assertNotSymbolicLink(at: URL(fileURLWithPath: completed.localPath))
        let dest = cacheURL(for: file)
        let destDir = dest.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: destDir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        if FileManager.default.fileExists(atPath: dest.path) {
            try FileManager.default.removeItem(at: dest)
        }
        try FileManager.default.copyItem(at: URL(fileURLWithPath: completed.localPath), to: dest)
        FileSecurityGuard.enforceOwnerOnlyPermissions(at: dest, isDirectory: false)
        enforceCacheSizeLimit()
        return dest
    }

    public func clearCache() {
        if FileManager.default.fileExists(atPath: cacheDirectoryURL.path) {
            try? FileManager.default.removeItem(at: cacheDirectoryURL)
        }
    }

    private func waitForDownloadCompletion(fileID: Int) async throws -> TelegramFileSnapshot {
        let timeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(45))
            self?.resumeWaiters(for: fileID, result: .failure(TeleDriveError.remoteFileUnavailable("Preview timed out")))
        }
        defer { timeoutTask.cancel() }

        return try await withCheckedThrowingContinuation { continuation in
            waitingContinuations[fileID, default: []].append(continuation)
        }
    }

    private func resumeWaiters(for fileID: Int, result: Result<TelegramFileSnapshot, Swift.Error>) {
        guard let continuations = waitingContinuations.removeValue(forKey: fileID) else { return }
        for continuation in continuations {
            continuation.resume(with: result)
        }
    }

    private func cacheURL(for file: DriveFile) -> URL {
        let safeName = FileSecurityGuard.sanitizeFilename(
            file.effectiveName,
            fallback: "preview-\(file.telegramMessageID)"
        )
        return cacheDirectoryURL
            .appendingPathComponent("\(file.chatID)_\(file.telegramMessageID)", isDirectory: true)
            .appendingPathComponent(safeName)
    }

    private func ensureCacheDirectory() throws {
        try FileManager.default.createDirectory(
            at: cacheDirectoryURL,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
    }

    private func touchFile(at url: URL) {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
    }

    private func enforceCacheSizeLimit() {
        guard let enumerator = FileManager.default.enumerator(
            at: cacheDirectoryURL,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        ) else { return }

        var entries: [(url: URL, size: Int64, modified: Date)] = []
        var totalSize: Int64 = 0

        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
                  values.isRegularFile == true else { continue }
            let size = Int64(values.fileSize ?? 0)
            let modified = values.contentModificationDate ?? .distantPast
            entries.append((fileURL, size, modified))
            totalSize += size
        }

        guard totalSize > maxCacheBytes else { return }
        entries.sort { $0.modified < $1.modified }
        for entry in entries {
            guard totalSize > maxCacheBytes else { break }
            try? FileManager.default.removeItem(at: entry.url.deletingLastPathComponent())
            totalSize -= entry.size
        }
    }
}
