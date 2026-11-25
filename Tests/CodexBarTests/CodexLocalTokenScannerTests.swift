import Foundation
import Testing
@testable import CodexBarCore

// JSONL fixtures stay on one physical line to match the real rollout format.
// swiftlint:disable line_length
// swiftformat:disable swiftTestingTestCaseNames
struct CodexLocalTokenScannerTests {
    @Test("本地扫描器按累计差值计算而不重复相加")
    func cumulativeDeltasAreNotSummedTwice() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("codex-local-scan-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let sessionDirectory = root.appendingPathComponent("sessions/2030/01/01", isDirectory: true)
        try FileManager.default.createDirectory(at: sessionDirectory, withIntermediateDirectories: true)
        let session = sessionDirectory.appendingPathComponent("rollout-test.jsonl")
        try Data(Self.fixture.utf8).write(to: session)

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let now = try #require(calendar.date(from: DateComponents(year: 2030, month: 1, day: 1, hour: 20)))
        let scanner = CodexLocalTokenScanner(
            codexHome: root,
            cacheRoot: root.appendingPathComponent("cache", isDirectory: true))

        let daily = try await scanner.scan(now: now, historyDays: 1)

        #expect(daily["2030-01-01"] == 150)
    }

    @Test("同一会话的重复文件只统计一次")
    func duplicateSessionFilesAreCountedOnce() async throws {
        let fixture = Self.fixture
        let harness = try Self.makeHarness(files: [
            "rollout-a.jsonl": fixture,
            "rollout-b.jsonl": fixture,
        ])
        defer { try? FileManager.default.removeItem(at: harness.root) }

        let daily = try await harness.scanner.scan(now: harness.now, historyDays: 1)

        #expect(daily["2030-01-01"] == 150)
    }

    @Test("分叉会话只统计父会话之后的新增量")
    func forkCountsOnlyUsageAfterParentBaseline() async throws {
        let parent = """
        {"timestamp":"2030-01-01T10:00:00Z","type":"session_meta","payload":{"id":"parent-session"}}
        {"timestamp":"2030-01-01T10:00:01Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":150,"cached_input_tokens":0,"output_tokens":0},"total_token_usage":{"input_tokens":150,"cached_input_tokens":0,"output_tokens":0}}}}
        """
        let child = """
        {"timestamp":"2030-01-01T10:01:00Z","type":"session_meta","payload":{"id":"child-session","forked_from_id":"parent-session","timestamp":"2030-01-01T10:00:01Z"}}
        {"timestamp":"2030-01-01T10:01:01Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":150,"cached_input_tokens":0,"output_tokens":0},"total_token_usage":{"input_tokens":150,"cached_input_tokens":0,"output_tokens":0}}}}
        {"timestamp":"2030-01-01T10:01:02Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":30,"cached_input_tokens":0,"output_tokens":0},"total_token_usage":{"input_tokens":180,"cached_input_tokens":0,"output_tokens":0}}}}
        """
        let harness = try Self.makeHarness(files: [
            "rollout-parent.jsonl": parent,
            "rollout-child.jsonl": child,
        ])
        defer { try? FileManager.default.removeItem(at: harness.root) }

        let daily = try await harness.scanner.scan(now: harness.now, historyDays: 1)

        #expect(daily["2030-01-01"] == 180)
    }

    @Test("子任务复制父会话前缀时不会重复统计")
    func copiedSubagentPrefixIsNotCountedTwice() async throws {
        let parent = """
        {"timestamp":"2030-01-01T10:00:00Z","type":"session_meta","payload":{"id":"parent-session"}}
        {"timestamp":"2030-01-01T10:00:01Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":150,"cached_input_tokens":0,"output_tokens":0},"total_token_usage":{"input_tokens":150,"cached_input_tokens":0,"output_tokens":0}}}}
        """
        let copiedSubagent = """
        {"timestamp":"2030-01-01T10:01:00Z","type":"session_meta","payload":{"id":"child-session","source":"subagent","forked_from_id":"parent-session","timestamp":"2030-01-01T10:00:01Z"}}
        {"timestamp":"2030-01-01T10:00:00Z","type":"session_meta","payload":{"id":"parent-session"}}
        {"timestamp":"2030-01-01T10:00:01Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":150,"cached_input_tokens":0,"output_tokens":0},"total_token_usage":{"input_tokens":150,"cached_input_tokens":0,"output_tokens":0}}}}
        {"timestamp":"2030-01-01T10:01:02Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":30,"cached_input_tokens":0,"output_tokens":0},"total_token_usage":{"input_tokens":180,"cached_input_tokens":0,"output_tokens":0}}}}
        """
        let harness = try Self.makeHarness(files: [
            "rollout-parent.jsonl": parent,
            "rollout-subagent.jsonl": copiedSubagent,
        ])
        defer { try? FileManager.default.removeItem(at: harness.root) }

        let daily = try await harness.scanner.scan(now: harness.now, historyDays: 1)

        #expect(daily["2030-01-01"] == 180)
    }

    @Test("缓存发现会话文件截短后会重新计算")
    func truncatedFileInvalidatesCache() async throws {
        let harness = try Self.makeHarness(files: ["rollout-test.jsonl": Self.fixture])
        defer { try? FileManager.default.removeItem(at: harness.root) }
        let first = try await harness.scanner.scan(now: harness.now, historyDays: 1)
        #expect(first["2030-01-01"] == 150)

        let truncated = """
        {"timestamp":"2030-01-01T10:00:00Z","type":"session_meta","payload":{"id":"session-test"}}
        {"timestamp":"2030-01-01T10:00:01Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":80,"cached_input_tokens":0,"output_tokens":0},"total_token_usage":{"input_tokens":80,"cached_input_tokens":0,"output_tokens":0}}}}
        """
        try Data(truncated.utf8).write(to: harness.sessionDirectory.appendingPathComponent("rollout-test.jsonl"))
        let later = harness.now.addingTimeInterval(61)

        let second = try await harness.scanner.scan(now: later, historyDays: 1)

        #expect(second["2030-01-01"] == 80)
    }

    @Test("缓存会从完整行偏移量继续扫描新增记录")
    func appendedRecordsResumeAtCommittedOffset() async throws {
        let harness = try Self.makeHarness(files: ["rollout-test.jsonl": Self.fixture])
        defer { try? FileManager.default.removeItem(at: harness.root) }
        let first = try await harness.scanner.scan(now: harness.now, historyDays: 1)
        #expect(first["2030-01-01"] == 150)

        let session = harness.sessionDirectory.appendingPathComponent("rollout-test.jsonl")
        let handle = try FileHandle(forWritingTo: session)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("""

        {"timestamp":"2030-01-01T10:00:03Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":30,"cached_input_tokens":0,"output_tokens":0},"total_token_usage":{"input_tokens":180,"cached_input_tokens":0,"output_tokens":0}}}}
        """.utf8))
        try handle.close()

        let later = harness.now.addingTimeInterval(61)
        let second = try await harness.scanner.scan(now: later, historyDays: 1)
        let cached = try await harness.scanner.scan(now: later, historyDays: 1)

        #expect(second["2030-01-01"] == 180)
        #expect(cached["2030-01-01"] == 180)
    }

    @Test("未写完的末行不会推进缓存偏移量")
    func incompleteTailDoesNotAdvanceCacheOffset() async throws {
        let addition = """
        {"timestamp":"2030-01-01T10:00:03Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":30,"cached_input_tokens":0,"output_tokens":0},"total_token_usage":{"input_tokens":180,"cached_input_tokens":0,"output_tokens":0}}}}
        """
        let incomplete = Self.fixture + "\n" + addition.dropLast(4)
        let harness = try Self.makeHarness(files: ["rollout-test.jsonl": String(incomplete)])
        defer { try? FileManager.default.removeItem(at: harness.root) }

        let first = try await harness.scanner.scan(now: harness.now, historyDays: 1)
        #expect(first["2030-01-01"] == 150)

        let session = harness.sessionDirectory.appendingPathComponent("rollout-test.jsonl")
        let handle = try FileHandle(forWritingTo: session)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(addition.suffix(4).utf8))
        try handle.close()

        let second = try await harness.scanner.scan(
            now: harness.now.addingTimeInterval(61),
            historyDays: 1)

        #expect(second["2030-01-01"] == 180)
    }

    @Test("合法 JSON 空白不改变 Token 结果")
    func jsonWhitespaceDoesNotChangeTokenResult() async throws {
        let spaced = Self.fixture
            .replacingOccurrences(of: "\":\"", with: "\": \"")
            .replacingOccurrences(of: "\":{", with: "\": {")
            .replacingOccurrences(of: "\":100", with: "\": 100")
            .replacingOccurrences(of: "\":150", with: "\": 150")
            .replacingOccurrences(of: "\":50", with: "\": 50")
            .replacingOccurrences(of: "\":0", with: "\": 0")
        let harness = try Self.makeHarness(files: ["rollout-spaced.jsonl": spaced])
        defer { try? FileManager.default.removeItem(at: harness.root) }

        let daily = try await harness.scanner.scan(now: harness.now, historyDays: 1)

        #expect(daily["2030-01-01"] == 150)
    }

    @Test("热缓存仍会发现恢复写入的旧会话")
    func warmCacheFindsResumedOldSession() async throws {
        let harness = try Self.makeHarness(files: ["rollout-current.jsonl": Self.fixture])
        defer { try? FileManager.default.removeItem(at: harness.root) }
        let oldDirectory = harness.root.appendingPathComponent("sessions/2029/11/01", isDirectory: true)
        try FileManager.default.createDirectory(at: oldDirectory, withIntermediateDirectories: true)
        let oldSession = oldDirectory.appendingPathComponent("rollout-old.jsonl")
        try Data("""
        {"timestamp":"2029-11-01T10:00:00Z","type":"session_meta","payload":{"id":"old-session"}}
        {"timestamp":"2029-11-01T10:00:01Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":70,"cached_input_tokens":0,"output_tokens":0},"total_token_usage":{"input_tokens":70,"cached_input_tokens":0,"output_tokens":0}}}}
        """.utf8).write(to: oldSession)
        try FileManager.default.setAttributes(
            [.modificationDate: harness.now.addingTimeInterval(-90 * 86400)],
            ofItemAtPath: oldSession.path)

        let first = try await harness.scanner.scan(now: harness.now, historyDays: 1)
        #expect(first["2030-01-01"] == 150)

        let handle = try FileHandle(forWritingTo: oldSession)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("""

        {"timestamp":"2030-01-01T10:00:03Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":50,"cached_input_tokens":0,"output_tokens":0},"total_token_usage":{"input_tokens":120,"cached_input_tokens":0,"output_tokens":0}}}}
        """.utf8))
        try handle.close()
        let later = harness.now.addingTimeInterval(61)
        try FileManager.default.setAttributes([.modificationDate: later], ofItemAtPath: oldSession.path)

        let second = try await harness.scanner.scan(now: later, historyDays: 1)

        #expect(second["2030-01-01"] == 200)
    }

    @Test("缓存身份包含日历和时区")
    func cacheIdentityIncludesCalendarAndTimeZone() {
        let shanghai = CodexTokenCacheIO.producerKey(
            calendarIdentifier: "gregorian",
            timeZoneIdentifier: "Asia/Shanghai")
        let losAngeles = CodexTokenCacheIO.producerKey(
            calendarIdentifier: "gregorian",
            timeZoneIdentifier: "America/Los_Angeles")
        let buddhist = CodexTokenCacheIO.producerKey(
            calendarIdentifier: "buddhist",
            timeZoneIdentifier: "Asia/Shanghai")

        #expect(shanghai != losAngeles)
        #expect(shanghai != buddhist)
    }

    @Test("窗口向未来推进不强制全量重扫")
    func advancingWindowDoesNotRequireFullRescan() throws {
        let formatter = ISO8601DateFormatter()
        let previousSince = try #require(formatter.date(from: "2030-01-01T00:00:00Z"))
        let previousUntil = try #require(formatter.date(from: "2030-01-02T00:00:00Z"))
        let nextUntil = try #require(formatter.date(from: "2030-01-03T00:00:00Z"))
        let previous = CodexTokenScanner.CodexTokenDayRange(since: previousSince, until: previousUntil)
        let next = CodexTokenScanner.CodexTokenDayRange(since: previousSince, until: nextUntil)
        var cache = CodexTokenCache()
        cache.scanSinceKey = previous.scanSinceKey
        cache.scanUntilKey = previous.scanUntilKey

        #expect(CodexTokenScanner.requestedWindowExpandsCache(range: next, cache: cache))
        #expect(CodexTokenScanner.requestedWindowRequiresFullRescan(range: next, cache: cache) == false)
    }

    private struct Harness {
        let root: URL
        let sessionDirectory: URL
        let scanner: CodexLocalTokenScanner
        let now: Date
    }

    private static func makeHarness(files: [String: String]) throws -> Harness {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("codex-local-scan-\(UUID().uuidString)", isDirectory: true)
        let sessionDirectory = root.appendingPathComponent("sessions/2030/01/01", isDirectory: true)
        try FileManager.default.createDirectory(at: sessionDirectory, withIntermediateDirectories: true)
        for (name, contents) in files {
            try Data(contents.utf8).write(to: sessionDirectory.appendingPathComponent(name))
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let now = try #require(calendar.date(from: DateComponents(year: 2030, month: 1, day: 1, hour: 20)))
        return Harness(
            root: root,
            sessionDirectory: sessionDirectory,
            scanner: CodexLocalTokenScanner(
                codexHome: root,
                cacheRoot: root.appendingPathComponent("cache", isDirectory: true)),
            now: now)
    }

    private static let fixture = """
    {"timestamp":"2030-01-01T10:00:00Z","type":"session_meta","payload":{"id":"session-test","cwd":"/tmp"}}
    {"timestamp":"2030-01-01T10:00:01Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":100,"cached_input_tokens":0,"output_tokens":0,"total_tokens":100},"total_token_usage":{"input_tokens":100,"cached_input_tokens":0,"output_tokens":0,"total_tokens":100}}}}
    {"timestamp":"2030-01-01T10:00:02Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":50,"cached_input_tokens":0,"output_tokens":0,"total_tokens":50},"total_token_usage":{"input_tokens":150,"cached_input_tokens":0,"output_tokens":0,"total_tokens":150}}}}
    """
}

// swiftlint:enable line_length
