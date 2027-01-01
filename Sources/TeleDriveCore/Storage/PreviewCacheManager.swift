import Combine
import Foundation

/// Categorizes file formats for TeleDrive's Universal Preview pipeline.
public enum PreviewFormatKind: String, Equatable, Sendable {
    case image = "Image"
    case pdf = "PDF Document"
    case textDocument = "Document"
    case officeDocument = "Office Document"
    case video = "Video"
    case audio = "Audio"
    case other = "Other"

    public var supportsNativeQuickLook: Bool {
        switch self {
        case .image, .pdf, .textDocument, .officeDocument, .video, .audio:
            return true
        case .other:
            return false
        }
    }

    public static func classify(fileName: String, mimeType: String) -> PreviewFormatKind {
        let ext = URL(fileURLWithPath: fileName).pathExtension.lowercased()
        switch ext {
        case "png", "jpg", "jpeg", "heic", "heif", "gif", "tiff", "tif", "webp", "bmp":
            return .image
        case "pdf":
            return .pdf
        case "txt", "rtf", "rtfd", "md", "markdown", "json", "xml", "csv", "log", "html", "htm", "swift", "py", "js", "ts", "yml", "yaml":
            return .textDocument
        case "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key":
            return .officeDocument
        case "mp4", "mov", "m4v", "webm":
            return .video
        case "mp3", "wav", "aac", "m4a", "flac", "aiff":
            return .audio
        default:
            let lowerMime = mimeType.lowercased()
            if lowerMime.hasPrefix("image/") { return .image }
            if lowerMime == "application/pdf" { return .pdf }
            if lowerMime.hasPrefix("text/") { return .textDocument }
            if lowerMime.hasPrefix("video/") { return .video }
            if lowerMime.hasPrefix("audio/") { return .audio }
            return .other
        }
    }
}

/// Managed local preview cache for Quick Look and thumbnails with progress tracking,
/// disk-space checks, corrupt-file validation, size guardrails, cancellation, and LRU eviction.
@MainActor
public final class PreviewCacheManager: ObservableObject {
    @Published public private(set) var isPreparingPreview = false
    @Published public private(set) var activePreviewFileID: Int?
    @Published public private(set) var downloadProgress: Double = 0.0
    @Published public private(set) var lastPreviewError: String?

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
                guard let self else { return }
                if case .fileUpdated(let snapshot) = event {
                    if self.activePreviewFileID == snapshot.fileID {
                        let expected = max(1, snapshot.expectedSize > 0 ? snapshot.expectedSize : snapshot.size)
                        self.downloadProgress = min(1.0, max(0.0, Double(snapshot.downloadedSize) / Double(expected)))
                    }
                    if snapshot.isDownloadingCompleted {
                        self.resumeWaiters(for: snapshot.fileID, result: .success(snapshot))
                    }
                }
            }
            .store(in: &cancellables)
    }

    /// Returns a cached preview URL if already present and valid on disk (without any network download).
    /// Never exposes TDLib's internal cache paths directly.
    public func existingCachedURL(for file: DriveFile) -> URL? {
        let candidate = cacheURL(for: file)
        if FileManager.default.isReadableFile(atPath: candidate.path) {
            if let size = (try? candidate.resourceValues(forKeys: [.fileSizeKey]).fileSize), size > 0 {
                touchFile(at: candidate)
                return candidate
            }
        }
        if let local = file.localURL,
           FileManager.default.isReadableFile(atPath: local.path),
           !local.path.contains("/TeleDrive/TDLib/") {
            if let size = (try? local.resourceValues(forKeys: [.fileSizeKey]).fileSize), size > 0 {
                return local
            }
        }
        return nil
    }

    /// Cancels any currently in-flight preview download (e.g. when switching files or closing preview).
    public func cancelActivePreview() {
        guard let fileID = activePreviewFileID else { return }
        activePreviewFileID = nil
        isPreparingPreview = false
        downloadProgress = 0.0
        resumeWaiters(for: fileID, result: .failure(CancellationError()))
        Task {
            try? await transport.cancelDownloadFile(fileID: fileID)
        }
    }

    /// Prepares a managed local file URL suitable for native macOS Quick Look and inline previews.
    public func preparePreviewURL(for file: DriveFile, allowLargeFile: Bool = false) async throws -> URL {
        lastPreviewError = nil

        if let existing = existingCachedURL(for: file) {
            downloadProgress = 1.0
            return existing
        }

        if !allowLargeFile && file.size > maxAutoPreviewBytes {
            let err = TeleDriveError.previewFileTooLarge(
                fileName: file.effectiveName,
                size: file.size,
                limit: maxAutoPreviewBytes
            )
            lastPreviewError = err.localizedDescription
            throw err
        }

        guard transport.isReady else {
            lastPreviewError = TeleDriveError.notConnected.localizedDescription
            throw TeleDriveError.notConnected
        }
        guard file.telegramFileID > 0 else {
            let err = TeleDriveError.remoteFileUnavailable(file.effectiveName)
            lastPreviewError = err.localizedDescription
            throw err
        }

        // Cancel any previous preview download when switching files.
        if let previousID = activePreviewFileID, previousID != file.telegramFileID {
            cancelActivePreview()
        }

        try ensureCacheDirectory()
        try DiskSpaceValidator.validateSpace(requiredBytes: max(file.size, 1024 * 1024), at: cacheDirectoryURL)

        isPreparingPreview = true
        activePreviewFileID = file.telegramFileID
        downloadProgress = 0.0
        defer {
            if activePreviewFileID == file.telegramFileID {
                isPreparingPreview = false
                activePreviewFileID = nil
            }
        }

        let initial = try await transport.downloadFile(fileID: file.telegramFileID, priority: 32)
        let completed: TelegramFileSnapshot
        if initial.isDownloadingCompleted && !initial.localPath.isEmpty {
            completed = initial
        } else {
            completed = try await waitForDownloadCompletion(fileID: file.telegramFileID)
        }

        try Task.checkCancellation()

        guard !completed.localPath.isEmpty,
              FileManager.default.isReadableFile(atPath: completed.localPath) else {
            let err = TeleDriveError.remoteFileUnavailable(file.effectiveName)
            lastPreviewError = err.localizedDescription
            throw err
        }

        let sourceURL = URL(fileURLWithPath: completed.localPath)
        try FileSecurityGuard.assertNotSymbolicLink(at: sourceURL)

        // Validate downloaded file is non-empty and not corrupt (basic integrity check).
        let downloadedSize = Int64((try? sourceURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        guard downloadedSize > 0 else {
            let err = TeleDriveError.fileIntegrityMismatch(fileName: file.effectiveName)
            lastPreviewError = err.localizedDescription
            throw err
        }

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
        try FileManager.default.copyItem(at: sourceURL, to: dest)
        FileSecurityGuard.enforceOwnerOnlyPermissions(at: dest, isDirectory: false)
        downloadProgress = 1.0
        enforceCacheSizeLimit()
        return dest
    }

    public func cacheSizeBytes() -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: cacheDirectoryURL,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]
        ) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
               values.isRegularFile == true {
                total += Int64(values.fileSize ?? 0)
            }
        }
        return total
    }

    public func clearCache() {
        cancelActivePreview()
        if FileManager.default.fileExists(atPath: cacheDirectoryURL.path) {
            try? FileManager.default.removeItem(at: cacheDirectoryURL)
        }
    }

    private func waitForDownloadCompletion(fileID: Int) async throws -> TelegramFileSnapshot {
        let timeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(45))
            self?.resumeWaiters(for: fileID, result: .failure(TeleDriveError.remoteFileUnavailable("Preview download timed out")))
        }
        defer { timeoutTask.cancel() }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                waitingContinuations[fileID, default: []].append(continuation)
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.resumeWaiters(for: fileID, result: .failure(CancellationError()))
            }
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

    public func enforceCacheSizeLimit() {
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
