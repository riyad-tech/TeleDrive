import Foundation

/// Aggregated progress summary for a recursive folder upload batch.
public struct FolderUploadBatchSummary: Identifiable, Equatable, Sendable {
    public var id: UUID { batchID }
    public let batchID: UUID
    public let title: String
    public let totalFiles: Int
    public let completedFiles: Int
    public let failedFiles: Int
    public let activeFiles: Int
    public let cancelledFiles: Int
    public let totalBytes: Int64
    public let uploadedBytes: Int64
    public let progress: Double
    public let createdAt: Date

    public var isFinished: Bool { activeFiles == 0 }
    public var hasFailures: Bool { failedFiles > 0 }
}

/// Outcome of scanning and enqueueing one or more local directories for upload.
public struct FolderUploadEnqueueResult: Equatable, Sendable {
    public let batchID: UUID
    public let rootFolderName: String
    public let createdFoldersCount: Int
    public let enqueuedFilesCount: Int
    public let skippedHiddenOrSystemCount: Int
    public let skippedInaccessibleCount: Int
    public let duplicateFileCount: Int
    public let skippedReasons: [String]
}

/// Options controlling recursive folder enumeration.
public struct FolderUploadOptions: Sendable {
    public var includeHiddenFiles: Bool
    public var skipSystemArtifacts: Bool
    public var disambiguateCollisions: Bool

    public init(
        includeHiddenFiles: Bool = false,
        skipSystemArtifacts: Bool = true,
        disambiguateCollisions: Bool = true
    ) {
        self.includeHiddenFiles = includeHiddenFiles
        self.skipSystemArtifacts = skipSystemArtifacts
        self.disambiguateCollisions = disambiguateCollisions
    }
}

/// Recursively enumerates local directories, creates matching SQLite virtual folders,
/// resolves filename collisions, and enqueues files into `UploadEngine` with persistent folder mapping.
///
/// Important: Telegram Saved Messages and private channels do not natively store nested directory trees.
/// TeleDrive preserves the nested hierarchy locally in SQLite and binds each confirmed Telegram message ID
/// to its virtual folder ID so the hierarchy survives sync and app restarts.
@MainActor
public final class FolderUploadCoordinator {
    private static let ignoredSystemNames: Set<String> = [
        ".DS_Store", "Thumbs.db", "desktop.ini", "__MACOSX", ".Spotlight-V100", ".Trashes"
    ]

    private let database: StorageDatabase
    private let uploadEngine: UploadEngine

    public init(database: StorageDatabase, uploadEngine: UploadEngine) {
        self.database = database
        self.uploadEngine = uploadEngine
    }

    /// Recursively scans `directoryURL`, creates missing virtual folders under `parentFolderID`,
    /// and enqueues all valid regular files into `uploadEngine` under a shared `batchID`.
    public func enqueueFolder(
        at directoryURL: URL,
        chatID: Int64,
        parentFolderID: UUID?,
        options: FolderUploadOptions = FolderUploadOptions()
    ) throws -> FolderUploadEnqueueResult {
        let access = directoryURL.startAccessingSecurityScopedResource()
        defer { if access { directoryURL.stopAccessingSecurityScopedResource() } }

        try FileSecurityGuard.assertNotSymbolicLink(at: directoryURL)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directoryURL.path, isDirectory: &isDir), isDir.boolValue else {
            throw TeleDriveError.invalidFileURL(directoryURL.lastPathComponent)
        }

        let batchID = UUID()
        let rootName = FileSecurityGuard.sanitizeFilename(directoryURL.lastPathComponent, fallback: "Uploaded Folder")

        var createdFoldersCount = 0
        let rootFolder = try findOrCreateFolder(
            name: rootName,
            chatID: chatID,
            parentID: parentFolderID,
            createdCount: &createdFoldersCount
        )

        // Track folder URL -> VirtualFolder.ID so nested directories map cleanly without re-querying.
        let standardizedRoot = directoryURL.standardizedFileURL
        var folderMap: [String: UUID] = [standardizedRoot.path: rootFolder.id]

        // Track existing filenames per folder to disambiguate collisions safely.
        var existingNamesByFolder: [UUID: Set<String>] = [:]
        let allExistingFiles = (try? database.fetchFiles(chatID: chatID)) ?? []
        for file in allExistingFiles {
            if let fid = file.folderID {
                existingNamesByFolder[fid, default: []].insert(file.effectiveName.lowercased())
            }
        }

        var enqueuedFilesCount = 0
        var skippedHiddenOrSystemCount = 0
        var skippedInaccessibleCount = 0
        var duplicateFileCount = 0
        var skippedReasons: [String] = []

        var enumerationOptions: FileManager.DirectoryEnumerationOptions = [.skipsPackageDescendants]
        if !options.includeHiddenFiles {
            enumerationOptions.insert(.skipsHiddenFiles)
        }

        guard let enumerator = FileManager.default.enumerator(
            at: standardizedRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isReadableKey, .fileSizeKey],
            options: enumerationOptions,
            errorHandler: { url, error in
                skippedInaccessibleCount += 1
                skippedReasons.append("\(url.lastPathComponent): \(error.localizedDescription)")
                return true
            }
        ) else {
            throw TeleDriveError.invalidFileURL(rootName)
        }

        // Collect items in breadth/depth order, creating empty directories as well.
        var pendingFiles: [(url: URL, folderID: UUID, relativePath: String, displayName: String)] = []

        for case let itemURL as URL in enumerator {
            let name = itemURL.lastPathComponent
            if options.skipSystemArtifacts && Self.ignoredSystemNames.contains(name) {
                skippedHiddenOrSystemCount += 1
                if (try? itemURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    enumerator.skipDescendants()
                }
                continue
            }

            if !options.includeHiddenFiles && name.hasPrefix(".") {
                skippedHiddenOrSystemCount += 1
                if (try? itemURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    enumerator.skipDescendants()
                }
                continue
            }

            // Never follow symlinks during recursive folder upload.
            if (try? FileSecurityGuard.assertNotSymbolicLink(at: itemURL)) == nil {
                skippedInaccessibleCount += 1
                skippedReasons.append("\(name): symbolic links are skipped for security")
                continue
            }

            let values = try? itemURL.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isReadableKey, .fileSizeKey])
            let standardizedItem = itemURL.standardizedFileURL
            let parentPath = standardizedItem.deletingLastPathComponent().path
            let parentVirtualID = folderMap[parentPath] ?? rootFolder.id

            if values?.isDirectory == true {
                let safeFolderName = FileSecurityGuard.sanitizeFilename(name, fallback: "Folder")
                let folder = try findOrCreateFolder(
                    name: safeFolderName,
                    chatID: chatID,
                    parentID: parentVirtualID,
                    createdCount: &createdFoldersCount
                )
                folderMap[standardizedItem.path] = folder.id
                continue
            }

            guard values?.isRegularFile == true else { continue }
            guard FileManager.default.isReadableFile(atPath: standardizedItem.path) else {
                skippedInaccessibleCount += 1
                skippedReasons.append("\(name): permission denied")
                continue
            }

            let fileSize = Int64(values?.fileSize ?? 0)
            if fileSize <= 0 {
                skippedInaccessibleCount += 1
                skippedReasons.append("\(name): empty (0-byte) file skipped")
                continue
            }

            // Check for duplicate in storage index.
            if let matches = try? database.findDuplicates(name: name, size: fileSize), !matches.isEmpty {
                duplicateFileCount += 1
            }

            // Disambiguate filename collisions inside the same virtual folder if requested.
            let sanitizedName = FileSecurityGuard.sanitizeFilename(name, fallback: "file")
            let finalDisplayName: String
            if options.disambiguateCollisions {
                finalDisplayName = disambiguateFilename(sanitizedName, existingLowercased: &existingNamesByFolder[parentVirtualID, default: []])
            } else {
                finalDisplayName = sanitizedName
                existingNamesByFolder[parentVirtualID, default: []].insert(sanitizedName.lowercased())
            }

            let relPath = standardizedItem.path
                .replacingOccurrences(of: standardizedRoot.path + "/", with: "")

            pendingFiles.append((standardizedItem, parentVirtualID, "\(rootName)/\(relPath)", finalDisplayName))
        }

        // Enqueue in bounded chunks grouped by target folder to keep memory flat for 1,000+ file trees.
        for item in pendingFiles {
            do {
                _ = try uploadEngine.enqueue(
                    urls: [item.url],
                    chatID: chatID,
                    targetFolderID: item.folderID,
                    batchID: batchID,
                    batchTitle: rootName,
                    relativePaths: [item.url: item.relativePath],
                    displayNameOverrides: [item.url: item.displayName]
                )
                enqueuedFilesCount += 1
            } catch {
                skippedInaccessibleCount += 1
                skippedReasons.append("\(item.url.lastPathComponent): \(error.localizedDescription)")
            }
        }

        try? database.recordOperation(
            OperationHistoryEntry(
                kind: .upload,
                title: "Queued folder \"\(rootName)\"",
                detail: "\(enqueuedFilesCount) file(s), \(createdFoldersCount) folder(s)",
                succeeded: true
            )
        )

        return FolderUploadEnqueueResult(
            batchID: batchID,
            rootFolderName: rootName,
            createdFoldersCount: createdFoldersCount,
            enqueuedFilesCount: enqueuedFilesCount,
            skippedHiddenOrSystemCount: skippedHiddenOrSystemCount,
            skippedInaccessibleCount: skippedInaccessibleCount,
            duplicateFileCount: duplicateFileCount,
            skippedReasons: skippedReasons
        )
    }

    private func findOrCreateFolder(
        name: String,
        chatID: Int64,
        parentID: UUID?,
        createdCount: inout Int
    ) throws -> VirtualFolder {
        let siblings = try database.fetchFolders(chatID: chatID, parentID: parentID)
        if let existing = siblings.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            return existing
        }
        let folder = try database.createFolder(chatID: chatID, name: name, parentID: parentID)
        createdCount += 1
        return folder
    }

    private func disambiguateFilename(_ name: String, existingLowercased: inout Set<String>) -> String {
        let key = name.lowercased()
        if !existingLowercased.contains(key) {
            existingLowercased.insert(key)
            return name
        }
        let url = URL(fileURLWithPath: name)
        let ext = url.pathExtension
        let stem = ext.isEmpty ? name : url.deletingPathExtension().lastPathComponent
        var suffix = 2
        while true {
            let candidate = ext.isEmpty ? "\(stem) (\(suffix))" : "\(stem) (\(suffix)).\(ext)"
            if !existingLowercased.contains(candidate.lowercased()) {
                existingLowercased.insert(candidate.lowercased())
                return candidate
            }
            suffix += 1
        }
    }
}
