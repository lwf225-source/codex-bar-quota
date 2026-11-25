import Foundation
import OSLog

@MainActor
public final class CodexRefreshController {
    private static let logger = Logger(subsystem: "com.steipete.codexbar", category: "refresh")

    private let coordinator: CodexRefreshCoordinator
    private let saveSnapshot: @Sendable (CodexSnapshot) -> CodexSnapshotSaveResult
    private var refreshTask: Task<Void, Never>?
    private var refreshGeneration = 0
    private var refreshPending = false
    private var pendingForceWidgetReload = false

    public private(set) var snapshot: CodexSnapshot?
    public private(set) var lastCodexError: String?
    public private(set) var isRefreshing = false

    public var onChange: (() -> Void)?
    public var onSnapshotPublished: ((_ forceWidgetReload: Bool) -> Void)?

    public init(
        snapshot: CodexSnapshot?,
        coordinator: CodexRefreshCoordinator = CodexRefreshCoordinator(),
        saveSnapshot: @escaping @Sendable (CodexSnapshot) -> CodexSnapshotSaveResult = {
            CodexSnapshotStore.save($0)
        })
    {
        self.snapshot = snapshot
        self.coordinator = coordinator
        self.saveSnapshot = saveSnapshot
    }

    public func refresh(forceWidgetReload: Bool = false) {
        guard !self.isRefreshing else {
            self.refreshPending = true
            self.pendingForceWidgetReload = self.pendingForceWidgetReload || forceWidgetReload
            return
        }

        self.isRefreshing = true
        self.refreshGeneration &+= 1
        let generation = self.refreshGeneration
        let previousSnapshot = self.snapshot
        self.lastCodexError = nil
        Self.logger.info("开始刷新 Codex 数据")
        self.onChange?()

        self.refreshTask = Task { [weak self] in
            guard let self else { return }
            await self.performRefresh(
                generation: generation,
                previousSnapshot: previousSnapshot,
                forceWidgetReload: forceWidgetReload)
        }
    }

    public func restartAfterConfigurationChange() {
        self.refreshGeneration &+= 1
        self.refreshTask?.cancel()
        if self.isRefreshing {
            self.refreshPending = true
            self.pendingForceWidgetReload = true
        } else {
            self.refresh(forceWidgetReload: true)
        }
    }

    public func cancel() {
        self.refreshTask?.cancel()
        self.refreshTask = nil
    }

    func waitUntilIdle() async {
        while let task = refreshTask {
            await task.value
        }
    }

    private func performRefresh(
        generation: Int,
        previousSnapshot: CodexSnapshot?,
        forceWidgetReload: Bool) async
    {
        let now = Date()
        var updated: CodexSnapshot?
        for await event in self.coordinator.events(previous: previousSnapshot, now: now) {
            guard generation == self.refreshGeneration, !Task.isCancelled else { break }
            self.record(event)
            updated = CodexRefreshReducer.applying(event, to: updated ?? previousSnapshot, at: Date())
        }
        if let updated, generation == self.refreshGeneration, !Task.isCancelled {
            self.publish(updated, forceWidgetReload: forceWidgetReload)
        }
        self.completeRefresh(generation: generation)
    }

    private func record(_ event: CodexRefreshEvent) {
        if event.provider == .codex { self.lastCodexError = event.message }
        if let message = event.message {
            Self.logger.error("\(event.provider.logName, privacy: .public) 刷新失败：\(message, privacy: .public)")
        }
    }

    private func publish(_ snapshot: CodexSnapshot, forceWidgetReload: Bool) {
        self.snapshot = snapshot
        let saved = self.saveSnapshot(snapshot)
        Self.logger.info("本机快照保存：\(saved.applicationSupportSaved, privacy: .public)")
        Self.logger.info("Widget 快照发布：\(saved.didPublishToWidget, privacy: .public)")
        let groupStatus = String(describing: saved.appGroupSaved)
        let legacyStatus = String(describing: saved.legacyWidgetContainerSaved)
        Self.logger.info("Widget 保存位置：App Group=\(groupStatus, privacy: .public)，旧容器=\(legacyStatus, privacy: .public)")
        if saved.didPublishToWidget {
            self.onSnapshotPublished?(forceWidgetReload)
        }
        self.onChange?()
    }

    private func completeRefresh(generation: Int) {
        guard self.isRefreshing else { return }
        if generation == self.refreshGeneration {
            self.refreshTask = nil
        }
        self.isRefreshing = false
        self.onChange?()

        guard self.refreshPending else { return }
        let forceWidgetReload = self.pendingForceWidgetReload
        self.refreshPending = false
        self.pendingForceWidgetReload = false
        self.refresh(forceWidgetReload: forceWidgetReload)
    }
}
