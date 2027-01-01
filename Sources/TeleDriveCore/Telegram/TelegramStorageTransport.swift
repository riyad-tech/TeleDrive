import Combine
import Foundation
import TDLibKit

/// Sendable snapshot of a TDLib `File` object's upload and download state.
public struct TelegramFileSnapshot: Equatable, Sendable {
    public let fileID: Int
    public let size: Int64
    public let expectedSize: Int64
    public let localPath: String
    public let isDownloadingActive: Bool
    public let isDownloadingCompleted: Bool
    public let downloadedSize: Int64
    public let remoteID: String
    public let remoteUniqueID: String
    public let isUploadingActive: Bool
    public let isUploadingCompleted: Bool
    public let uploadedSize: Int64

    public var effectiveSize: Int64 {
        size > 0 ? size : expectedSize
    }

    public init(
        fileID: Int,
        size: Int64,
        expectedSize: Int64,
        localPath: String,
        isDownloadingActive: Bool,
        isDownloadingCompleted: Bool,
        downloadedSize: Int64,
        remoteID: String,
        remoteUniqueID: String,
        isUploadingActive: Bool,
        isUploadingCompleted: Bool,
        uploadedSize: Int64
    ) {
        self.fileID = fileID
        self.size = size
        self.expectedSize = expectedSize
        self.localPath = localPath
        self.isDownloadingActive = isDownloadingActive
        self.isDownloadingCompleted = isDownloadingCompleted
        self.downloadedSize = downloadedSize
        self.remoteID = remoteID
        self.remoteUniqueID = remoteUniqueID
        self.isUploadingActive = isUploadingActive
        self.isUploadingCompleted = isUploadingCompleted
        self.uploadedSize = uploadedSize
    }

    public init(tdFile: File) {
        self.fileID = tdFile.id
        self.size = tdFile.size
        self.expectedSize = tdFile.expectedSize
        self.localPath = tdFile.local.path
        self.isDownloadingActive = tdFile.local.isDownloadingActive
        self.isDownloadingCompleted = tdFile.local.isDownloadingCompleted
        self.downloadedSize = tdFile.local.downloadedSize
        self.remoteID = tdFile.remote.id
        self.remoteUniqueID = tdFile.remote.uniqueId
        self.isUploadingActive = tdFile.remote.isUploadingActive
        self.isUploadingCompleted = tdFile.remote.isUploadingCompleted
        self.uploadedSize = tdFile.remote.uploadedSize
    }
}

/// Sendable representation of a file-bearing Telegram message parsed from TDLib.
public struct TelegramStorageMessage: Equatable, Sendable {
    public let messageID: Int64
    public let chatID: Int64
    public let date: Foundation.Date
    public let fileName: String
    public let mimeType: String
    public let file: TelegramFileSnapshot

    public init(
        messageID: Int64,
        chatID: Int64,
        date: Foundation.Date,
        fileName: String,
        mimeType: String,
        file: TelegramFileSnapshot
    ) {
        self.messageID = messageID
        self.chatID = chatID
        self.date = date
        self.fileName = fileName
        self.mimeType = mimeType
        self.file = file
    }

    public func toDriveFile(existingSHA256: String? = nil) -> DriveFile {
        DriveFile(
            id: messageID,
            chatID: chatID,
            telegramMessageID: messageID,
            telegramFileID: file.fileID,
            remoteFileID: file.remoteID,
            remoteUniqueID: file.remoteUniqueID,
            name: fileName,
            size: file.effectiveSize,
            mimeType: mimeType,
            modifiedAt: date,
            localURL: file.isDownloadingCompleted && !file.localPath.isEmpty
                ? URL(fileURLWithPath: file.localPath)
                : nil,
            sha256: existingSHA256,
            isDuplicate: false
        )
    }
}

public struct TelegramSentMessageHandle: Equatable, Sendable {
    public let temporaryMessageID: Int64
    public let chatID: Int64
    public let fileID: Int

    public init(temporaryMessageID: Int64, chatID: Int64, fileID: Int) {
        self.temporaryMessageID = temporaryMessageID
        self.chatID = chatID
        self.fileID = fileID
    }
}

public enum TelegramStorageEvent: Equatable, Sendable {
    case fileUpdated(TelegramFileSnapshot)
    case messageSendSucceeded(oldMessageID: Int64, message: TelegramStorageMessage)
    case messageSendFailed(oldMessageID: Int64, errorCode: Int, errorMessage: String)
    case messagesDeleted(chatID: Int64, messageIDs: [Int64], isPermanent: Bool)
    case newMessage(TelegramStorageMessage)
    case connectionStateChanged(TelegramConnectionState)
}

/// Converts TDLib `Message` objects containing files (documents, videos, audio, photos) into `TelegramStorageMessage`.
public enum TelegramMessageParser {
    public static func parse(_ message: Message) -> TelegramStorageMessage? {
        let timestamp = Foundation.Date(timeIntervalSince1970: TimeInterval(message.date))
        switch message.content {
        case .messageDocument(let content):
            let doc = content.document
            let name = doc.fileName.isEmpty ? "Document-\(message.id)" : doc.fileName
            let mime = doc.mimeType.isEmpty ? "application/octet-stream" : doc.mimeType
            return TelegramStorageMessage(
                messageID: message.id,
                chatID: message.chatId,
                date: timestamp,
                fileName: name,
                mimeType: mime,
                file: TelegramFileSnapshot(tdFile: doc.document)
            )
        case .messageVideo(let content):
            let video = content.video
            let name = video.fileName.isEmpty ? "Video-\(message.id).mp4" : video.fileName
            let mime = video.mimeType.isEmpty ? "video/mp4" : video.mimeType
            return TelegramStorageMessage(
                messageID: message.id,
                chatID: message.chatId,
                date: timestamp,
                fileName: name,
                mimeType: mime,
                file: TelegramFileSnapshot(tdFile: video.video)
            )
        case .messageAudio(let content):
            let audio = content.audio
            let name = audio.fileName.isEmpty
                ? (audio.title.isEmpty ? "Audio-\(message.id).mp3" : "\(audio.title).mp3")
                : audio.fileName
            let mime = audio.mimeType.isEmpty ? "audio/mpeg" : audio.mimeType
            return TelegramStorageMessage(
                messageID: message.id,
                chatID: message.chatId,
                date: timestamp,
                fileName: name,
                mimeType: mime,
                file: TelegramFileSnapshot(tdFile: audio.audio)
            )
        case .messagePhoto(let content):
            guard let largest = content.photo.sizes.max(by: { ($0.width * $0.height) < ($1.width * $1.height) }) else {
                return nil
            }
            return TelegramStorageMessage(
                messageID: message.id,
                chatID: message.chatId,
                date: timestamp,
                fileName: "Photo-\(message.id).jpg",
                mimeType: "image/jpeg",
                file: TelegramFileSnapshot(tdFile: largest.photo)
            )
        default:
            return nil
        }
    }
}

/// Testable abstraction over TDLib storage and file transfer operations.
/// Production uses `TelegramService` backed by real `TDLibKit`.
@MainActor
public protocol TelegramStorageTransport: AnyObject {
    var isReady: Bool { get }
    var currentUser: TelegramUserProfile? { get }
    var connectionState: TelegramConnectionState { get }
    var storageEventPublisher: AnyPublisher<TelegramStorageEvent, Never> { get }

    func resolveSavedMessagesChat() async throws -> StorageDestination
    func listPrivateChannels() async throws -> [StorageDestination]
    func createPrivateStorageChannel(title: String, description: String) async throws -> StorageDestination
    func getChatHistory(chatID: Int64, fromMessageID: Int64, limit: Int) async throws -> (messages: [TelegramStorageMessage], oldestRawMessageID: Int64?, rawCount: Int)
    func sendDocument(chatID: Int64, localFileURL: URL, caption: String?) async throws -> TelegramSentMessageHandle
    func cancelMessageSend(chatID: Int64, temporaryMessageID: Int64) async throws
    func deleteRemoteMessages(chatID: Int64, messageIDs: [Int64]) async throws
    func downloadFile(fileID: Int, priority: Int) async throws -> TelegramFileSnapshot
    func cancelDownloadFile(fileID: Int) async throws
    func getFile(fileID: Int) async throws -> TelegramFileSnapshot
}
