import Foundation

public enum CodexCachedValueUpdate<Value: Sendable>: Sendable {
    case keep
    case replace(Value)
    case clear
}

public enum CodexRefreshEvent: Sendable {
    case codex(
        update: CodexCachedValueUpdate<CodexSnapshot>,
        state: CodexSnapshot.SourceState,
        message: String?)
    case antigravity(CodexSnapshot.AntigravityUsage)

    public var provider: CodexSnapshot.Provider {
        switch self {
        case .codex: .codex
        case .antigravity: .antigravity
        }
    }

    public var message: String? {
        switch self {
        case let .codex(_, _, message): message
        case let .antigravity(usage): usage.issue
        }
    }
}

public struct CodexRefreshCoordinator: Sendable {
    typealias CodexFetcher = @Sendable (Date) async throws -> CodexSnapshot
    private let fetchCodex: CodexFetcher
    private let fetchAntigravity: (@Sendable () async -> CodexSnapshot.AntigravityUsage)?

    public init(codexService: CodexUsageService = CodexUsageService()) {
        self.fetchCodex = { now in try await codexService.fetch(now: now) }
        self.fetchAntigravity = { await AntigravityQuotaClient.fetch() }
    }

    init(fetchCodex: @escaping CodexFetcher) {
        self.fetchCodex = fetchCodex
        self.fetchAntigravity = nil
    }

    public func events(previous: CodexSnapshot?, now: Date = Date()) -> AsyncStream<CodexRefreshEvent> {
        AsyncStream { continuation in
            let task = Task {
                async let antigravity = self.fetchAntigravity?()
                let event = await self.codexEvent(previous: previous, now: now)
                if !Task.isCancelled { continuation.yield(event) }
                if let usage = await antigravity, !Task.isCancelled {
                    continuation.yield(.antigravity(usage))
                }
                continuation.finish()
            }
            continuation.onTermination = { @Sendable _ in task.cancel() }
        }
    }

    private func codexEvent(previous: CodexSnapshot?, now: Date) async -> CodexRefreshEvent {
        do {
            let snapshot = try await self.fetchCodex(now)
            return .codex(
                update: .replace(snapshot),
                state: CodexSnapshot.SourceState(
                    status: .available,
                    origin: .codexAppServer,
                    lastSuccessAt: snapshot.updatedAt,
                    lastAttemptAt: now),
                message: nil)
        } catch {
            let hasPreviousValue = previous.map {
                $0.tokens.source != .unavailable || $0.session != nil || $0.weekly != nil
            } == true
            let lastSuccess = previous?.codexState?.lastSuccessAt ?? (hasPreviousValue ? previous?.updatedAt : nil)
            return .codex(
                update: .keep,
                state: CodexSnapshot.SourceState(
                    status: lastSuccess == nil ? .unavailable : .stale,
                    origin: .codexAppServer,
                    lastSuccessAt: lastSuccess,
                    lastAttemptAt: now,
                    errorCode: Self.codexErrorCode(error)),
                message: (error as? CodexAppServerError)?.localizedDescription ?? "刷新失败，请确认 Codex 已登录")
        }
    }

    private static func codexErrorCode(_ error: Error) -> CodexSnapshot.SourceState.ErrorCode {
        guard let error = error as? CodexAppServerError else { return .unknown }
        return switch error {
        case .timedOut: .timedOut
        case .malformedResponse: .invalidResponse
        case .codexNotFound, .launchFailed: .serviceUnavailable
        case .requestFailed: .notSignedIn
        }
    }
}

public enum CodexRefreshReducer {
    public static func applying(
        _ event: CodexRefreshEvent,
        to previous: CodexSnapshot?,
        at date: Date = Date()) -> CodexSnapshot
    {
        let snapshot: CodexSnapshot
        let state: CodexSnapshot.SourceState
        switch event {
        case let .antigravity(usage):
            var updated = previous ?? self.emptySnapshot(at: date)
            updated.antigravity = usage
            return updated.publishing(at: date)
        case let .codex(update, eventState, _):
            state = eventState
            switch update {
            case .keep: snapshot = previous ?? self.emptySnapshot(at: date)
            case let .replace(fresh):
                var updated = fresh
                updated.antigravity = previous?.antigravity
                snapshot = updated
            case .clear: snapshot = self.emptySnapshot(at: date)
            }
        }
        return snapshot.replacingSourceState(state, for: .codex).publishing(at: date)
    }

    private static func emptySnapshot(at date: Date) -> CodexSnapshot {
        CodexSnapshot(
            session: nil, weekly: nil, creditsRemaining: nil,
            tokens: CodexSnapshot.TokenTotals(today: nil, last7Days: nil, last30Days: nil, source: .unavailable),
            updatedAt: date)
    }
}
