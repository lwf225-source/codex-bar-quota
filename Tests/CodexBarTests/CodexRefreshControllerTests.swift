import Foundation
import Testing
@testable import CodexBarCore

struct CodexRefreshControllerTests {
    @Test
    @MainActor
    func 配置变化后旧请求结果不能覆盖新一轮数据() async {
        let old = Date(timeIntervalSince1970: 1000)
        let fresh = Date(timeIntervalSince1970: 2000)
        let counter = FetchCounter()
        let recorder = SnapshotRecorder()
        let coordinator = CodexRefreshCoordinator(
            fetchCodex: { _ in
                let invocation = await counter.next()
                if invocation == 1 {
                    try? await Task.sleep(for: .milliseconds(100))
                    return Self.codexSnapshot(at: old)
                }
                return Self.codexSnapshot(at: fresh)
            })
        let controller = CodexRefreshController(
            snapshot: nil,
            coordinator: coordinator,
            saveSnapshot: { snapshot in
                recorder.append(snapshot)
                return CodexSnapshotSaveResult(
                    applicationSupportSaved: true,
                    appGroupSaved: true,
                    legacyWidgetContainerSaved: nil)
            })

        controller.refresh()
        try? await Task.sleep(for: .milliseconds(20))
        controller.restartAfterConfigurationChange()
        await controller.waitUntilIdle()

        let invocationCount = await counter.value
        #expect(invocationCount == 2)
        #expect(controller.snapshot?.weekly?.usedPercent == 25)
        #expect(controller.snapshot?.updatedAt == fresh)
        #expect(recorder.values.contains(where: { $0.updatedAt == old }) == false)
    }

    private static func codexSnapshot(at date: Date) -> CodexSnapshot {
        CodexSnapshot(
            session: nil,
            weekly: CodexSnapshot.QuotaWindow(
                usedPercent: 25,
                windowMinutes: 10080,
                resetsAt: nil),
            creditsRemaining: nil,
            tokens: CodexSnapshot.TokenTotals(
                today: 1,
                last7Days: 2,
                last30Days: 3,
                source: .account),
            updatedAt: date)
    }
}

private actor FetchCounter {
    private(set) var value = 0

    func next() -> Int {
        self.value += 1
        return self.value
    }
}

private final class SnapshotRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var snapshots: [CodexSnapshot] = []

    var values: [CodexSnapshot] {
        self.lock.withLock { self.snapshots }
    }

    func append(_ snapshot: CodexSnapshot) {
        self.lock.withLock { self.snapshots.append(snapshot) }
    }
}
