import Foundation
import Testing
@testable import CodexBarCore

struct CodexSnapshotStoreTests {
    @Test
    func 桌面组件刷新策略保持稳定且限制重复请求() {
        let now = Date(timeIntervalSince1970: 2000)

        #expect(CodexWidgetConfiguration.kind == "CodexBarUsageWidget")
        #expect(CodexWidgetConfiguration.timelineRefreshInterval == 5 * 60)
        #expect(CodexWidgetConfiguration.minimumHostReloadInterval == 5 * 60)
        #expect(CodexWidgetConfiguration.shouldRequestHostReload(
            lastReloadAt: Date(timeIntervalSince1970: 1900),
            lastReloadBuild: "126",
            currentBuild: "126",
            now: now) == false)
        #expect(CodexWidgetConfiguration.shouldRequestHostReload(
            lastReloadAt: Date(timeIntervalSince1970: 1701),
            lastReloadBuild: "126",
            currentBuild: "126",
            now: now) == false)
        #expect(CodexWidgetConfiguration.shouldRequestHostReload(
            lastReloadAt: Date(timeIntervalSince1970: 1700),
            lastReloadBuild: "126",
            currentBuild: "126",
            now: now))
        #expect(CodexWidgetConfiguration.shouldRequestHostReload(
            lastReloadAt: Date(timeIntervalSince1970: 100),
            lastReloadBuild: "126",
            currentBuild: "126",
            now: now))
        #expect(CodexWidgetConfiguration.shouldRequestHostReload(
            lastReloadAt: now,
            lastReloadBuild: "125",
            currentBuild: "126",
            now: now))
        #expect(CodexWidgetConfiguration.shouldRequestHostReload(
            lastReloadAt: now,
            lastReloadBuild: "126",
            currentBuild: "126",
            now: now,
            force: true))
    }

    @Test
    func 快照可原子写入并完整读取() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("codex-snapshot-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("snapshot.json")
        let snapshot = CodexSnapshot(
            session: CodexSnapshot.QuotaWindow(usedPercent: 10, windowMinutes: 300, resetsAt: nil),
            weekly: CodexSnapshot.QuotaWindow(usedPercent: 40, windowMinutes: 10080, resetsAt: nil),
            creditsRemaining: 3.5,
            availableResetCount: 3,
            tokens: CodexSnapshot.TokenTotals(
                today: 10,
                last7Days: 70,
                last30Days: 300,
                lifetime: 1000,
                source: .account),
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000),
            codexState: CodexSnapshot.SourceState(
                status: .available,
                origin: .codexAppServer,
                lastSuccessAt: Date(timeIntervalSince1970: 1_700_000_000),
                lastAttemptAt: Date(timeIntervalSince1970: 1_700_000_001)))

        try CodexSnapshotStore.save(snapshot, to: url)

        #expect(try CodexSnapshotStore.load(from: url) == snapshot)
    }

    @Test
    func 旧版快照缺少新增字段时仍可读取() throws {
        let json = """
        {
          "session": null,
          "weekly": null,
          "creditsRemaining": null,
          "tokens": {
            "today": 10,
            "last7Days": 70,
            "last30Days": 300,
            "source": "Codex 账户"
          },
          "updatedAt": 0
        }
        """

        let snapshot = try JSONDecoder().decode(CodexSnapshot.self, from: Data(json.utf8))

        #expect(snapshot.tokens.lifetime == nil)
        #expect(snapshot.availableResetCount == nil)
        #expect(snapshot.schemaVersion == nil)
        #expect(snapshot.generatedAt == nil)
        #expect(snapshot.codexState == nil)
    }

    @Test
    func 多个位置存在快照时读取更新时间最新的一份() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("codex-newest-snapshot-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let oldURL = root.appendingPathComponent("old.json")
        let newURL = root.appendingPathComponent("new.json")
        let oldSnapshot = self.snapshot(remainingPercent: 42, updatedAt: Date(timeIntervalSince1970: 100))
        let newSnapshot = self.snapshot(remainingPercent: 24, updatedAt: Date(timeIntervalSince1970: 200))

        try CodexSnapshotStore.save(oldSnapshot, to: oldURL)
        try CodexSnapshotStore.save(newSnapshot, to: newURL)

        let loaded = CodexSnapshotStore.loadNewest(from: [oldURL, newURL])

        #expect(loaded == newSnapshot)
        #expect(loaded?.weekly?.remainingPercent == 24)
    }

    @Test
    func 可读取上游CodexBar快照并转换核心字段() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("codex-legacy-snapshot-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("snapshot.json")
        let json = """
        {
          "entries": [
            {
              "provider": "codex",
              "tokenUsage": {
                "todayTokens": 205507348,
                "last7DaysTokens": 775025540,
                "last30DaysTokens": 6528237591,
                "updatedAt": "2026-07-23T14:04:28Z"
              },
              "usageRows": [
                {
                  "id": "weekly",
                  "percentLeft": 42,
                  "window": {
                    "windowMinutes": 10080,
                    "usedPercent": 58,
                    "resetsAt": "2026-07-28T17:02:29Z"
                  }
                }
              ],
              "dailyUsage": [
                { "totalTokens": 205507348 },
                { "totalTokens": 775025540 }
              ],
              "creditsRemaining": 0
            }
          ],
          "generatedAt": "2026-07-23T14:04:33Z"
        }
        """
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data(json.utf8).write(to: url)

        let snapshot = try CodexSnapshotStore.load(from: url)

        #expect(snapshot.weekly?.usedPercent == 58)
        #expect(snapshot.weekly?.remainingPercent == 42)
        #expect(snapshot.weekly?.windowMinutes == 10080)
        #expect(snapshot.creditsRemaining == 0)
        #expect(snapshot.availableResetCount == nil)
        #expect(snapshot.tokens.today == 205_507_348)
        #expect(snapshot.tokens.last7Days == 775_025_540)
        #expect(snapshot.tokens.last30Days == 6_528_237_591)
        #expect(snapshot.tokens.lifetime == nil)
        #expect(snapshot.tokens.source == .account)
    }

    @Test
    func 旧版快照不会把其他服务商伪装成Codex() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("codex-legacy-other-provider-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("snapshot.json")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("""
        {
          "entries": [{
            "provider": "other-provider",
            "tokenUsage": {"last30DaysTokens": 70}
          }],
          "generatedAt": "2026-09-05T01:00:00Z"
        }
        """.utf8)
            .write(to: url)

        #expect(throws: Error.self) {
            _ = try CodexSnapshotStore.load(from: url)
        }
    }

    @Test
    func 来源时间相同时按发布版本选择快照() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("codex-snapshot-revision-time-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let firstURL = root.appendingPathComponent("first.json")
        let secondURL = root.appendingPathComponent("second.json")
        let sourceTime = Date(timeIntervalSince1970: 100)
        let first = self.snapshot(remainingPercent: 42, updatedAt: sourceTime)
            .publishing(at: Date(timeIntervalSince1970: 200))
        let second = self.snapshot(remainingPercent: 24, updatedAt: sourceTime)
            .publishing(at: Date(timeIntervalSince1970: 300))
        try CodexSnapshotStore.save(first, to: firstURL)
        try CodexSnapshotStore.save(second, to: secondURL)

        let loaded = CodexSnapshotStore.loadNewest(from: [firstURL, secondURL])

        #expect(loaded == second)
        #expect(loaded?.generatedAt == Date(timeIntervalSince1970: 300))
    }

    @Test
    func 快照保存结果区分本机与Widget发布() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("codex-snapshot-destinations-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let blocker = root.appendingPathComponent("not-a-directory")
        try Data().write(to: blocker)
        let snapshot = self.snapshot(remainingPercent: 42, updatedAt: Date(timeIntervalSince1970: 100))

        let partial = CodexSnapshotStore.save(
            snapshot,
            applicationSupportURL: root.appendingPathComponent("app/snapshot.json"),
            appGroupURL: blocker.appendingPathComponent("snapshot.json"),
            legacyWidgetContainerURL: root.appendingPathComponent("widget/snapshot.json"))
        let localOnly = CodexSnapshotStore.save(
            snapshot,
            applicationSupportURL: root.appendingPathComponent("local/snapshot.json"),
            appGroupURL: blocker.appendingPathComponent("snapshot-2.json"),
            legacyWidgetContainerURL: nil)

        #expect(partial.applicationSupportSaved)
        #expect(partial.appGroupSaved == false)
        #expect(partial.legacyWidgetContainerSaved == true)
        #expect(partial.didPublishToWidget)
        #expect(localOnly.didSaveAny)
        #expect(localOnly.didPublishToWidget == false)
    }

    @Test
    func 旧版含Kimi快照迁移后不再写出已删除字段() throws {
        let original = self.snapshot(remainingPercent: 42, updatedAt: Date(timeIntervalSince1970: 100))
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        object["kimiMembership"] = ["usedPercent": 17.9, "updatedAt": 100]
        object["kimiMembershipState"] = ["origin": "kimiMembershipStoredToken", "status": "stale"]
        let migrated = try JSONDecoder().decode(
            CodexSnapshot.self,
            from: JSONSerialization.data(withJSONObject: object))
        #expect(migrated.weekly == original.weekly)
        let encoded = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(migrated)) as? [String: Any])
        #expect(encoded.keys.contains(where: { $0.lowercased().contains("kimi") }) == false)
    }

    private func snapshot(remainingPercent: Double, updatedAt: Date) -> CodexSnapshot {
        CodexSnapshot(
            session: nil,
            weekly: CodexSnapshot.QuotaWindow(
                usedPercent: 100 - remainingPercent,
                windowMinutes: 10080,
                resetsAt: nil),
            creditsRemaining: nil,
            availableResetCount: nil,
            tokens: CodexSnapshot.TokenTotals(
                today: nil,
                last7Days: nil,
                last30Days: nil,
                lifetime: nil,
                source: .account),
            updatedAt: updatedAt)
    }
}
