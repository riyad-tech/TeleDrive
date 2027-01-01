import Combine
import Foundation

/// Connection-aware, sleep/wake-aware background synchronization scheduler with exponential backoff and jitter.
/// Avoids unnecessary Telegram API calls by only running incremental syncs when connected and awake.
@MainActor
public final class BackgroundSyncScheduler: ObservableObject {
    @Published public private(set) var isRunning = false
    @Published public private(set) var isPausedForSleep = false
    @Published public private(set) var consecutiveFailures = 0
    @Published public private(set) var lastScheduledSyncAt: Date?

    private let transport: any TelegramStorageTransport
    private let storageIndex: TelegramStorageIndex
    private let intervalSeconds: TimeInterval
    private let retryPolicy: RetryPolicy
    private let logger: StructuredLogger

    private var loopTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()

    public init(
        transport: any TelegramStorageTransport,
        storageIndex: TelegramStorageIndex,
        intervalSeconds: TimeInterval = 300,
        retryPolicy: RetryPolicy = RetryPolicy(maxAttempts: 5, baseDelaySeconds: 5, maxDelaySeconds: 300),
        logger: StructuredLogger = .shared
    ) {
        self.transport = transport
        self.storageIndex = storageIndex
        self.intervalSeconds = max(15, intervalSeconds)
        self.retryPolicy = retryPolicy
        self.logger = logger
        bindConnectionEvents()
    }

    private func bindConnectionEvents() {
        transport.storageEventPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] event in
                guard let self else { return }
                if case .connectionStateChanged(let state) = event {
                    self.logger.log(.info, category: .network, "Telegram connection state changed", metadata: [
                        "state": state.label
                    ])
                    if state == .ready && !self.isPausedForSleep && self.isRunning {
                        Task { @MainActor [weak self] in
                            await self?.syncAllDestinationsNow()
                        }
                    }
                }
            }
            .store(in: &cancellables)
    }

    public func start() {
        guard loopTask == nil else { return }
        isRunning = true
        logger.log(.info, category: .sync, "Started background sync scheduler", metadata: [
            "intervalSeconds": "\(Int(intervalSeconds))"
        ])
        loopTask = Task { @MainActor [weak self] in
            await self?.runLoop()
        }
    }

    public func stop() {
        loopTask?.cancel()
        loopTask = nil
        isRunning = false
        logger.log(.info, category: .sync, "Stopped background sync scheduler")
    }

    public func handleSystemSleep() {
        isPausedForSleep = true
        logger.log(.info, category: .sync, "Paused background sync for macOS sleep")
    }

    public func handleSystemWake() {
        isPausedForSleep = false
        logger.log(.info, category: .sync, "Resumed background sync after macOS wake")
        if isRunning && transport.isReady && transport.connectionState == .ready {
            Task { @MainActor [weak self] in
                await self?.syncAllDestinationsNow()
            }
        }
    }

    /// Runs an incremental sync across all configured destinations when online and awake.
    public func syncAllDestinationsNow() async {
        guard !isPausedForSleep, transport.isReady, transport.connectionState == .ready else { return }
        let targets = storageIndex.destinations
        guard !targets.isEmpty else {
            _ = try? await storageIndex.sync(fullReconcile: false)
            return
        }

        for dest in targets {
            if Task.isCancelled || isPausedForSleep { break }
            do {
                _ = try await storageIndex.sync(chatID: dest.chatID, fullReconcile: false)
                consecutiveFailures = 0
                lastScheduledSyncAt = Date()
            } catch {
                consecutiveFailures += 1
                let mapped = TeleDriveError.from(error)
                logger.log(.warning, category: .sync, "Background sync error for destination", metadata: [
                    "chatID": "\(dest.chatID)",
                    "attempt": "\(consecutiveFailures)",
                    "error": mapped.localizedDescription
                ])
                break
            }
        }
    }

    private func runLoop() async {
        while !Task.isCancelled {
            let sleepDuration: TimeInterval
            if consecutiveFailures > 0 {
                sleepDuration = retryPolicy.delay(forAttempt: consecutiveFailures)
            } else {
                sleepDuration = intervalSeconds
            }

            try? await Task.sleep(for: .seconds(sleepDuration))
            if Task.isCancelled { break }
            if isPausedForSleep || !transport.isReady || transport.connectionState != .ready {
                continue
            }
            await syncAllDestinationsNow()
        }
    }
}
