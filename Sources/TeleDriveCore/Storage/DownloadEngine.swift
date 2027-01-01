import Combine
import Foundation

/// Manages the persistent Telegram download queue, real TDLib `downloadFile` progress, atomic save-to-disk, integrity verification, cancellation, and retry.
@MainActor
public final class DownloadEngine: ObservableObject {
    @Published public private(set) var tasks: [DownloadTaskRecord] = []

    private let transport: any TelegramStorageTransport
    private let database: StorageDatabase
    private var cancellables = Set<AnyCancellable>()
    private var activeDownloadTaskIDs: Set<UUID> = []

    public init(transport: any TelegramStorageTransport, database: StorageDatabase) {
        self.transport = transport
        self.database = database
        recoverAfterRestart()
        bindTransportEvents()
    }

    public var activeTasks: [DownloadTaskRecord] {
        tasks.filter { $0.status.isActive }
    }

    public var failedTasks: [DownloadTaskRecord] {
        tasks.filter { $0.status == .failed }
    }

    public func recoverAfterRestart() {
        var loaded = (try? database.fetchDownloadTasks()) ?? []
        var mutated = false
        for index in loaded.indices where loaded[index].status == .inProgress {
            loaded[index].status = .failed
            loaded[index].lastError = "Download was interrupted when TeleDrive closed. Tap Retry to resume."
            loaded[index].updatedAt = Date()
            try? database.upsertDownloadTask(loaded[index])
            mutated = true
        }
        tasks = mutated ? ((try? database.fetchDownloadTasks()) ?? loaded) : loaded
    }

    private func bindTransportEvents() {
        transport.storageEventPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] event in
                self?.handleEvent(event)
            }
            .store(in: &cancellables)
    }

    /// Enqueues a download to an explicit user-chosen destination URL (e.g. from `NSSavePanel` or `~/Downloads`).
    @discardableResult
    public func enqueueDownload(file: DriveFile, destinationURL: URL) async throws -> DownloadTaskRecord {
        guard transport.isReady else { throw TeleDriveError.notConnected }
        guard file.telegramFileID > 0 else {
            throw TeleDriveError.remoteFileUnavailable(file.name)
        }
        try FileSecurityGuard.validateDownloadDestination(destinationURL)

        let record = DownloadTaskRecord(
            chatID: file.chatID,
            telegramMessageID: file.telegramMessageID,
            telegramFileID: file.telegramFileID,
            fileName: file.name,
            fileSize: file.size,
            destinationPath: destinationURL.standardizedFileURL.path,
            status: .queued,
            expectedSHA256: file.sha256
        )
        try database.upsertDownloadTask(record)
        reloadTasks()
        await startDownload(taskID: record.id)
        return tasks.first(where: { $0.id == record.id }) ?? record
    }

    public func cancelDownload(id: UUID) async {
        guard var task = tasks.first(where: { $0.id == id }) else { return }
        guard task.status.isActive else { return }

        try? await transport.cancelDownloadFile(fileID: task.telegramFileID)
        activeDownloadTaskIDs.remove(id)
        task.status = .cancelled
        task.lastError = nil
        task.updatedAt = Date()
        try? database.upsertDownloadTask(task)
        try? database.recordOperation(
            OperationHistoryEntry(
                kind: .download,
                title: "Cancelled download: \(task.fileName)",
                detail: "Download cancelled by user",
                succeeded: false
            )
        )
        reloadTasks()
    }

    public func retryDownload(id: UUID) async throws {
        guard var task = tasks.first(where: { $0.id == id }) else { return }
        guard task.status == .failed || task.status == .cancelled || task.status == .pausedForNetwork else { return }

        task.status = .queued
        task.bytesDownloaded = 0
        task.lastError = nil
        task.updatedAt = Date()
        try database.upsertDownloadTask(task)
        reloadTasks()
        await startDownload(taskID: id)
    }

    public func dismissDownload(id: UUID) {
        if let task = tasks.first(where: { $0.id == id }), task.status.isTerminal {
            try? database.deleteDownloadTask(id: id)
            reloadTasks()
        }
    }

    public func clearCompletedDownloads() {
        for task in tasks where task.status == .completed {
            try? database.deleteDownloadTask(id: task.id)
        }
        reloadTasks()
    }

    public func resetLocalQueue() {
        activeDownloadTaskIDs.removeAll()
        tasks = []
    }

    // MARK: - Execution

    private func startDownload(taskID: UUID) async {
        guard var task = tasks.first(where: { $0.id == taskID }) else { return }

        task.status = .inProgress
        task.attemptCount += 1
        task.lastError = nil
        task.updatedAt = Date()
        activeDownloadTaskIDs.insert(taskID)
        try? database.upsertDownloadTask(task)
        reloadTasks()

        do {
            let snapshot = try await transport.downloadFile(fileID: task.telegramFileID, priority: 16)
            handleFileSnapshot(snapshot)
        } catch {
            let mapped = TeleDriveError.from(error)
            markFailed(taskID: taskID, error: mapped.localizedDescription)
        }
    }

    private func handleEvent(_ event: TelegramStorageEvent) {
        switch event {
        case .fileUpdated(let snapshot):
            handleFileSnapshot(snapshot)

        case .messagesDeleted(let chatID, let messageIDs, _):
            let deletedSet = Set(messageIDs)
            for task in tasks where task.chatID == chatID && deletedSet.contains(task.telegramMessageID) && task.status.isActive {
                markFailed(taskID: task.id, error: TeleDriveError.remoteFileUnavailable(task.fileName).localizedDescription)
            }

        case .connectionStateChanged(let state):
            if state == .waitingForNetwork || state == .disconnected {
                for var task in tasks where task.status == .queued {
                    task.status = .pausedForNetwork
                    task.updatedAt = Date()
                    try? database.upsertDownloadTask(task)
                }
                reloadTasks()
            } else if state == .ready {
                let toResume = tasks.filter { $0.status == .pausedForNetwork }
                for task in toResume {
                    Task { @MainActor [weak self] in
                        try? await self?.retryDownload(id: task.id)
                    }
                }
            }

        default:
            break
        }
    }

    private func handleFileSnapshot(_ snapshot: TelegramFileSnapshot) {
        let matching = tasks.filter { $0.telegramFileID == snapshot.fileID && $0.status == .inProgress }
        guard !matching.isEmpty else { return }

        for var task in matching {
            let total = task.fileSize > 0 ? task.fileSize : snapshot.effectiveSize
            if total > 0 && task.fileSize == 0 {
                task.fileSize = total
            }
            task.bytesDownloaded = min(max(task.bytesDownloaded, snapshot.downloadedSize), max(task.fileSize, snapshot.downloadedSize))
            task.updatedAt = Date()
            try? database.upsertDownloadTask(task)

            if snapshot.isDownloadingCompleted {
                finalizeDownload(task: task, tdlibLocalPath: snapshot.localPath)
            }
        }
        reloadTasks()
    }

    /// Atomically exports TDLib's downloaded file to the user destination and verifies integrity.
    /// Never marks a download complete if the TDLib path is missing or inaccessible.
    private func finalizeDownload(task: DownloadTaskRecord, tdlibLocalPath: String) {
        guard !tdlibLocalPath.isEmpty,
              FileManager.default.isReadableFile(atPath: tdlibLocalPath) else {
            markFailed(taskID: task.id, error: TeleDriveError.remoteFileUnavailable(task.fileName).localizedDescription)
            return
        }

        let sourceURL = URL(fileURLWithPath: tdlibLocalPath)
        let destinationURL = URL(fileURLWithPath: task.destinationPath)
        let parentDir = destinationURL.deletingLastPathComponent()
        let tempPartURL = parentDir.appendingPathComponent(".\(destinationURL.lastPathComponent).\(task.id.uuidString).part")

        do {
            try FileSecurityGuard.validateDownloadDestination(destinationURL)
            try FileSecurityGuard.assertNotSymbolicLink(at: sourceURL)
            try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
            if task.fileSize > 0 {
                try DiskSpaceValidator.validateSpace(requiredBytes: task.fileSize, at: parentDir)
            }
            if FileManager.default.fileExists(atPath: tempPartURL.path) {
                try FileManager.default.removeItem(at: tempPartURL)
            }
            try FileManager.default.copyItem(at: sourceURL, to: tempPartURL)
            FileSecurityGuard.enforceOwnerOnlyPermissions(at: tempPartURL, isDirectory: false)

            // Verify file size integrity when expected size is known.
            let copiedValues = try tempPartURL.resourceValues(forKeys: [.fileSizeKey])
            let copiedSize = Int64(copiedValues.fileSize ?? 0)
            if task.fileSize > 0 && copiedSize != task.fileSize {
                try? FileManager.default.removeItem(at: tempPartURL)
                throw TeleDriveError.fileIntegrityMismatch(fileName: task.fileName)
            }

            // Verify SHA-256 integrity when expected checksum is known.
            if let expectedSHA = task.expectedSHA256, !expectedSHA.isEmpty {
                let actualSHA = try FileMetadataExtractor.computeStreamingSHA256(for: tempPartURL)
                if actualSHA.lowercased() != expectedSHA.lowercased() {
                    try? FileManager.default.removeItem(at: tempPartURL)
                    throw TeleDriveError.fileIntegrityMismatch(fileName: task.fileName)
                }
            }

            if FileManager.default.fileExists(atPath: destinationURL.path) {
                try FileManager.default.removeItem(at: destinationURL)
            }
            try FileManager.default.moveItem(at: tempPartURL, to: destinationURL)

            var completed = task
            completed.status = .completed
            completed.bytesDownloaded = copiedSize
            completed.fileSize = copiedSize > 0 ? copiedSize : completed.fileSize
            completed.lastError = nil
            completed.updatedAt = Date()
            activeDownloadTaskIDs.remove(completed.id)
            try database.upsertDownloadTask(completed)
            try? database.recordOperation(
                OperationHistoryEntry(
                    kind: .download,
                    title: "Downloaded \(completed.fileName)",
                    detail: destinationURL.path,
                    succeeded: true
                )
            )
            reloadTasks()
        } catch {
            try? FileManager.default.removeItem(at: tempPartURL)
            markFailed(taskID: task.id, error: TeleDriveError.from(error).localizedDescription)
        }
    }

    private func markFailed(taskID: UUID, error: String) {
        guard var task = tasks.first(where: { $0.id == taskID }) else { return }
        activeDownloadTaskIDs.remove(taskID)
        task.status = .failed
        task.lastError = error
        task.updatedAt = Date()
        try? database.upsertDownloadTask(task)
        try? database.recordOperation(
            OperationHistoryEntry(
                kind: .download,
                title: "Download failed: \(task.fileName)",
                detail: error,
                succeeded: false
            )
        )
        reloadTasks()
    }

    private func reloadTasks() {
        tasks = (try? database.fetchDownloadTasks()) ?? tasks
    }
}
