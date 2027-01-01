import Combine
import Foundation

/// Manages the persistent Telegram upload queue, staging, real TDLib progress tracking, cancellation, retry, and recovery.
@MainActor
public final class UploadEngine: ObservableObject {
    @Published public private(set) var tasks: [UploadTaskRecord] = []
    @Published public private(set) var isProcessing = false

    private let transport: any TelegramStorageTransport
    private let database: StorageDatabase
    private let stagingDirectoryURL: URL
    private let maxRateLimitRetries: Int
    private var cancellables = Set<AnyCancellable>()
    private var activeTaskID: UUID?
    private var processingTask: Task<Void, Never>?

    public init(
        transport: any TelegramStorageTransport,
        database: StorageDatabase,
        stagingDirectoryURL: URL? = nil,
        maxRateLimitRetries: Int = 3
    ) {
        self.transport = transport
        self.database = database
        self.maxRateLimitRetries = maxRateLimitRetries
        if let stagingDirectoryURL {
            self.stagingDirectoryURL = stagingDirectoryURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            self.stagingDirectoryURL = appSupport.appendingPathComponent("TeleDrive/Staging", isDirectory: true)
        }
        recoverAfterRestart()
        bindTransportEvents()
    }

    public var activeTasks: [UploadTaskRecord] {
        tasks.filter { $0.status.isActive }
    }

    public var failedTasks: [UploadTaskRecord] {
        tasks.filter { $0.status == .failed }
    }

    public var overallProgress: Double {
        let active = activeTasks
        guard !active.isEmpty else { return 0 }
        let totalBytes = active.reduce(Int64(0)) { $0 + $1.fileSize }
        guard totalBytes > 0 else { return 0 }
        let uploadedBytes = active.reduce(Int64(0)) { $0 + $1.bytesUploaded }
        return min(1.0, max(0.0, Double(uploadedBytes) / Double(totalBytes)))
    }

    /// Recovers queue state after an app restart: marks previously in-progress uploads as failed for explicit retry.
    public func recoverAfterRestart() {
        var loaded = (try? database.fetchUploadTasks()) ?? []
        var mutated = false
        for index in loaded.indices {
            if loaded[index].status == .inProgress {
                loaded[index].status = .failed
                loaded[index].lastError = "Upload was interrupted when TeleDrive closed. Tap Retry to resume."
                loaded[index].updatedAt = Date()
                try? database.upsertUploadTask(loaded[index])
                mutated = true
            }
        }
        tasks = mutated ? ((try? database.fetchUploadTasks()) ?? loaded) : loaded
    }

    private func bindTransportEvents() {
        transport.storageEventPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] event in
                self?.handleEvent(event)
            }
            .store(in: &cancellables)
    }

    /// Validates, stages (without loading into RAM), and enqueues local files for upload to `chatID`.
    @discardableResult
    public func enqueue(
        urls: [URL],
        chatID: Int64,
        targetFolderID: UUID? = nil,
        batchID: UUID? = nil,
        batchTitle: String? = nil,
        relativePaths: [URL: String] = [:],
        displayNameOverrides: [URL: String] = [:]
    ) throws -> [UploadTaskRecord] {
        guard !urls.isEmpty else { return [] }
        try ensureStagingDirectory()

        let isPremium = transport.currentUser?.isPremium ?? false
        var created: [UploadTaskRecord] = []

        for url in urls {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }

            let metadata = try FileMetadataExtractor.extract(from: url, isPremium: isPremium, computeChecksum: true)
            try DiskSpaceValidator.validateSpace(requiredBytes: metadata.fileSize, at: stagingDirectoryURL)
            let taskID = UUID()
            let effectiveFileName = displayNameOverrides[url] ?? metadata.fileName
            let stagedURL = try stageFile(from: url, taskID: taskID, fileName: effectiveFileName)

            let record = UploadTaskRecord(
                id: taskID,
                chatID: chatID,
                sourcePath: url.standardizedFileURL.path,
                stagedPath: stagedURL.path,
                fileName: effectiveFileName,
                fileSize: metadata.fileSize,
                mimeType: metadata.mimeType,
                sha256: metadata.sha256,
                status: .queued,
                targetFolderID: targetFolderID,
                batchID: batchID,
                batchTitle: batchTitle,
                relativePath: relativePaths[url]
            )
            try database.upsertUploadTask(record)
            created.append(record)
        }

        reloadTasks()
        scheduleQueueProcessing()
        return created
    }

    /// Active or partially failed folder upload batches grouped by `batchID`.
    public var folderUploadBatches: [FolderUploadBatchSummary] {
        let grouped = Dictionary(grouping: tasks.filter { $0.batchID != nil }, by: { $0.batchID! })
        return grouped.compactMap { batchID, items in
            guard let first = items.first else { return nil }
            let completed = items.filter { $0.status == .completed }.count
            let failed = items.filter { $0.status == .failed }.count
            let active = items.filter { $0.status.isActive }.count
            let cancelled = items.filter { $0.status == .cancelled }.count
            let totalBytes = items.reduce(Int64(0)) { $0 + $1.fileSize }
            let uploadedBytes = items.reduce(Int64(0)) { $0 + ($1.status == .completed ? $1.fileSize : $1.bytesUploaded) }
            let progress = totalBytes > 0 ? min(1.0, max(0.0, Double(uploadedBytes) / Double(totalBytes))) : (completed == items.count ? 1.0 : 0.0)
            return FolderUploadBatchSummary(
                batchID: batchID,
                title: first.batchTitle ?? "Folder Upload",
                totalFiles: items.count,
                completedFiles: completed,
                failedFiles: failed,
                activeFiles: active,
                cancelledFiles: cancelled,
                totalBytes: totalBytes,
                uploadedBytes: uploadedBytes,
                progress: progress,
                createdAt: items.map(\.createdAt).min() ?? first.createdAt
            )
        }
        .sorted { $0.createdAt > $1.createdAt }
    }

    public func cancelBatch(batchID: UUID) async {
        let matching = tasks.filter { $0.batchID == batchID && $0.status.isActive }
        for item in matching {
            await cancelUpload(id: item.id)
        }
    }

    @discardableResult
    public func retryFailedInBatch(batchID: UUID) -> Int {
        let failed = tasks.filter {
            $0.batchID == batchID && ($0.status == .failed || $0.status == .cancelled || $0.status == .pausedForNetwork)
        }
        var retried = 0
        for item in failed {
            if (try? retryUpload(id: item.id)) != nil {
                retried += 1
            }
        }
        return retried
    }

    public func cancelUpload(id: UUID) async {
        guard var task = tasks.first(where: { $0.id == id }) else { return }
        guard task.status.isActive else { return }

        if let tempMsgID = task.telegramTemporaryMessageID {
            try? await transport.cancelMessageSend(chatID: task.chatID, temporaryMessageID: tempMsgID)
        }

        cleanupStagedFile(task.stagedPath)
        task.status = .cancelled
        task.lastError = nil
        task.updatedAt = Date()
        try? database.upsertUploadTask(task)

        if activeTaskID == id {
            activeTaskID = nil
        }

        try? database.recordOperation(
            OperationHistoryEntry(
                kind: .upload,
                title: "Cancelled \(task.fileName)",
                detail: "Upload cancelled by user",
                succeeded: false
            )
        )
        reloadTasks()
        scheduleQueueProcessing()
    }

    public func retryUpload(id: UUID) throws {
        guard var task = tasks.first(where: { $0.id == id }) else { return }
        guard task.status == .failed || task.status == .cancelled || task.status == .pausedForNetwork else { return }

        try ensureStagingDirectory()
        // Re-stage from source file if staged copy was cleaned up.
        if let staged = task.stagedPath, FileManager.default.fileExists(atPath: staged) {
            // Keep existing staged file.
        } else {
            let sourceURL = URL(fileURLWithPath: task.sourcePath)
            guard FileManager.default.fileExists(atPath: sourceURL.path) else {
                throw TeleDriveError.fileNotFound(task.fileName)
            }
            let newStaged = try stageFile(from: sourceURL, taskID: task.id, fileName: task.fileName)
            task.stagedPath = newStaged.path
        }

        task.status = .queued
        task.bytesUploaded = 0
        task.telegramTemporaryMessageID = nil
        task.telegramFileID = nil
        task.lastError = nil
        task.updatedAt = Date()
        try database.upsertUploadTask(task)
        reloadTasks()
        scheduleQueueProcessing()
    }

    public func dismissUpload(id: UUID) {
        if let task = tasks.first(where: { $0.id == id }), task.status.isTerminal {
            cleanupStagedFile(task.stagedPath)
            try? database.deleteUploadTask(id: id)
            reloadTasks()
        }
    }

    public func clearCompletedUploads() {
        for task in tasks where task.status == .completed {
            cleanupStagedFile(task.stagedPath)
            try? database.deleteUploadTask(id: task.id)
        }
        reloadTasks()
    }

    public func resetLocalQueue() {
        processingTask?.cancel()
        processingTask = nil
        activeTaskID = nil
        isProcessing = false
        for task in tasks {
            cleanupStagedFile(task.stagedPath)
        }
        tasks = []
    }

    // MARK: - Queue Processing

    public func scheduleQueueProcessing() {
        guard activeTaskID == nil else { return }
        guard transport.isReady else { return }
        guard transport.connectionState != .waitingForNetwork && transport.connectionState != .disconnected else {
            pauseQueuedForNetwork()
            return
        }
        guard let next = tasks.reversed().first(where: { $0.status == .queued }) else {
            isProcessing = false
            return
        }

        activeTaskID = next.id
        isProcessing = true
        processingTask = Task { @MainActor [weak self] in
            await self?.startUpload(taskID: next.id)
        }
    }

    private func startUpload(taskID: UUID) async {
        guard var task = tasks.first(where: { $0.id == taskID }) else {
            activeTaskID = nil
            scheduleQueueProcessing()
            return
        }

        let uploadPath = task.stagedPath ?? task.sourcePath
        let fileURL = URL(fileURLWithPath: uploadPath)
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            markFailed(taskID: taskID, error: TeleDriveError.fileNotFound(task.fileName).localizedDescription)
            return
        }

        task.status = .inProgress
        task.attemptCount += 1
        task.lastError = nil
        task.updatedAt = Date()
        try? database.upsertUploadTask(task)
        reloadTasks()

        do {
            let handle = try await transport.sendDocument(chatID: task.chatID, localFileURL: fileURL, caption: nil)
            if var updated = tasks.first(where: { $0.id == taskID }), updated.status == .inProgress {
                updated.telegramTemporaryMessageID = handle.temporaryMessageID
                updated.telegramFileID = handle.fileID
                updated.updatedAt = Date()
                try? database.upsertUploadTask(updated)
                reloadTasks()
            }
            // Do NOT mark completed here: wait strictly for Telegram's `updateMessageSendSucceeded`.
        } catch {
            let mapped = TeleDriveError.from(error)
            let classification = TransferErrorClassifier.classify(mapped)
            let policy = RetryPolicy(maxAttempts: maxRateLimitRetries)

            switch classification {
            case .rateLimited(let waitSeconds) where policy.canRetry(attempt: task.attemptCount):
                let delay = policy.delay(forAttempt: task.attemptCount, rateLimitSeconds: waitSeconds)
                StructuredLogger.shared.log(.warning, category: .transfer, "Upload rate limited; backing off", metadata: [
                    "file": task.fileName,
                    "delaySeconds": "\(Int(delay))"
                ])
                if var retrying = tasks.first(where: { $0.id == taskID }) {
                    retrying.status = .queued
                    retrying.lastError = TeleDriveError.rateLimited(retryAfterSeconds: Int(delay)).localizedDescription
                    retrying.updatedAt = Date()
                    try? database.upsertUploadTask(retrying)
                    reloadTasks()
                }
                activeTaskID = nil
                try? await Task.sleep(for: .seconds(delay))
                scheduleQueueProcessing()

            case .recoverable where policy.canRetry(attempt: task.attemptCount):
                let delay = policy.delay(forAttempt: task.attemptCount)
                StructuredLogger.shared.log(.warning, category: .transfer, "Transient upload error; retrying with backoff", metadata: [
                    "file": task.fileName,
                    "attempt": "\(task.attemptCount)",
                    "delaySeconds": "\(Int(delay))"
                ])
                if var retrying = tasks.first(where: { $0.id == taskID }) {
                    retrying.status = .queued
                    retrying.lastError = mapped.localizedDescription
                    retrying.updatedAt = Date()
                    try? database.upsertUploadTask(retrying)
                    reloadTasks()
                }
                activeTaskID = nil
                try? await Task.sleep(for: .seconds(delay))
                scheduleQueueProcessing()

            default:
                StructuredLogger.shared.log(.error, category: .transfer, "Upload failed permanently or retry limit reached", metadata: [
                    "file": task.fileName,
                    "error": mapped.localizedDescription
                ])
                markFailed(taskID: taskID, error: mapped.localizedDescription)
            }
        }
    }

    private func handleEvent(_ event: TelegramStorageEvent) {
        switch event {
        case .fileUpdated(let file):
            guard let index = tasks.firstIndex(where: { $0.telegramFileID == file.fileID && $0.status == .inProgress }) else {
                return
            }
            var task = tasks[index]
            let uploaded = max(task.bytesUploaded, file.uploadedSize)
            if uploaded != task.bytesUploaded {
                task.bytesUploaded = min(uploaded, task.fileSize)
                task.updatedAt = Date()
                tasks[index] = task
                try? database.upsertUploadTask(task)
            }

        case .messageSendSucceeded(let oldMessageID, let message):
            guard let task = tasks.first(where: { $0.telegramTemporaryMessageID == oldMessageID }) else {
                return
            }
            var completed = task
            completed.status = .completed
            completed.bytesUploaded = completed.fileSize
            completed.telegramMessageID = message.messageID
            completed.telegramFileID = message.file.fileID
            completed.remoteUniqueID = message.file.remoteUniqueID
            completed.lastError = nil
            completed.updatedAt = Date()
            cleanupStagedFile(completed.stagedPath)
            completed.stagedPath = nil
            try? database.upsertUploadTask(completed)

            // Persist SHA-256 and virtual folder mapping alongside the confirmed Telegram file record.
            var driveFile = message.toDriveFile(existingSHA256: completed.sha256)
            driveFile.folderID = completed.targetFolderID
            if completed.fileName != driveFile.name {
                driveFile.displayName = completed.fileName
            }
            try? database.upsertFiles([driveFile])
            if let folderID = completed.targetFolderID {
                try? database.moveFiles(chatID: completed.chatID, messageIDs: [message.messageID], toFolderID: folderID)
            }
            try? database.recordOperation(
                OperationHistoryEntry(
                    kind: .upload,
                    title: "Uploaded \(completed.fileName)",
                    detail: ByteCountFormatter.string(fromByteCount: completed.fileSize, countStyle: .file),
                    succeeded: true
                )
            )

            if activeTaskID == completed.id {
                activeTaskID = nil
            }
            reloadTasks()
            scheduleQueueProcessing()

        case .messageSendFailed(let oldMessageID, let errorCode, let errorMessage):
            guard let task = tasks.first(where: { $0.telegramTemporaryMessageID == oldMessageID }) else {
                return
            }
            let readable = TeleDriveError.humanReadableTDLibMessage(code: errorCode, message: errorMessage)
            markFailed(taskID: task.id, error: readable)

        case .connectionStateChanged(let state):
            if state == .waitingForNetwork || state == .disconnected {
                pauseQueuedForNetwork()
            } else if state == .ready {
                resumePausedForNetwork()
            }

        default:
            break
        }
    }

    private func markFailed(taskID: UUID, error: String) {
        guard var task = tasks.first(where: { $0.id == taskID }) else { return }
        task.status = .failed
        task.lastError = error
        task.updatedAt = Date()
        try? database.upsertUploadTask(task)
        try? database.recordOperation(
            OperationHistoryEntry(
                kind: .upload,
                title: "Upload failed: \(task.fileName)",
                detail: error,
                succeeded: false
            )
        )
        if activeTaskID == taskID {
            activeTaskID = nil
        }
        reloadTasks()
        scheduleQueueProcessing()
    }

    private func pauseQueuedForNetwork() {
        var changed = false
        for var task in tasks where task.status == .queued {
            task.status = .pausedForNetwork
            task.updatedAt = Date()
            try? database.upsertUploadTask(task)
            changed = true
        }
        if changed { reloadTasks() }
    }

    private func resumePausedForNetwork() {
        var changed = false
        for var task in tasks where task.status == .pausedForNetwork {
            task.status = .queued
            task.updatedAt = Date()
            try? database.upsertUploadTask(task)
            changed = true
        }
        if changed { reloadTasks() }
        scheduleQueueProcessing()
    }

    private func ensureStagingDirectory() throws {
        try FileManager.default.createDirectory(
            at: stagingDirectoryURL,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
    }

    /// Copies the source file into an isolated staging folder with original filename preserved for TDLib.
    private func stageFile(from sourceURL: URL, taskID: UUID, fileName: String) throws -> URL {
        let taskDir = stagingDirectoryURL.appendingPathComponent(taskID.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: taskDir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let destination = try FileSecurityGuard.safeChildURL(in: taskDir, untrustedFileName: fileName)
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.copyItem(at: sourceURL, to: destination)
        FileSecurityGuard.enforceOwnerOnlyPermissions(at: destination, isDirectory: false)
        return destination
    }

    private func cleanupStagedFile(_ stagedPath: String?) {
        guard let stagedPath else { return }
        let fileURL = URL(fileURLWithPath: stagedPath)
        let taskDir = fileURL.deletingLastPathComponent()
        if taskDir.deletingLastPathComponent().standardizedFileURL == stagingDirectoryURL.standardizedFileURL {
            try? FileManager.default.removeItem(at: taskDir)
        } else {
            try? FileManager.default.removeItem(at: fileURL)
        }
    }

    private func reloadTasks() {
        tasks = (try? database.fetchUploadTasks()) ?? tasks
        isProcessing = activeTaskID != nil
    }
}
