import Foundation
import Testing
@testable import CodexBarCore

struct CodexRefreshCoordinatorTests {
    @Test
    func 成功刷新只产生Codex事件并发布新数据() async {
        let now = Date(timeIntervalSince1970: 2000)
        let fresh = Self.snapshot(at: now)
        let coordinator = CodexRefreshCoordinator(fetchCodex: { _ in fresh })
        var events = 0
        for await event in coordinator.events(previous: nil, now: now) {
            events += 1
            let result = CodexRefreshReducer.applying(event, to: nil, at: now)
            #expect(event.provider == .codex)
            #expect(result.weekly == fresh.weekly)
            #expect(result.codexState?.status == .available)
            #expect(result.codexState?.origin == .codexAppServer)
            #expect(result.generatedAt == now)
        }
        #expect(events == 1)
    }

    @Test
    func 失败保留旧值但不伪造成功时间() async {
        let old = Date(timeIntervalSince1970: 1000)
        let now = Date(timeIntervalSince1970: 2000)
        let previous = Self.snapshot(at: old)
        let coordinator = CodexRefreshCoordinator(fetchCodex: { _ in throw CodexAppServerError.timedOut })
        for await event in coordinator.events(previous: previous, now: now) {
            let result = CodexRefreshReducer.applying(event, to: previous, at: now)
            #expect(result.weekly == previous.weekly)
            #expect(result.updatedAt == old)
            #expect(result.codexState?.status == .stale)
            #expect(result.codexState?.errorCode == .timedOut)
            #expect(result.codexState?.lastSuccessAt == old)
        }
    }

    @Test
    func 首次失败保持无数据状态() async {
        let coordinator = CodexRefreshCoordinator(fetchCodex: { _ in throw CodexAppServerError.codexNotFound })
        for await event in coordinator.events(previous: nil) {
            let result = CodexRefreshReducer.applying(event, to: nil)
            #expect(result.weekly == nil)
            #expect(result.tokens.today == nil)
            #expect(result.codexState?.status == .unavailable)
        }
    }

    private static func snapshot(at date: Date) -> CodexSnapshot {
        CodexSnapshot(
            session: nil,
            weekly: CodexSnapshot.QuotaWindow(usedPercent: 54, windowMinutes: 10080, resetsAt: nil),
            creditsRemaining: nil,
            tokens: CodexSnapshot.TokenTotals(today: 1, last7Days: 2, last30Days: 3, source: .account),
            updatedAt: date)
    }
}
