import Foundation
import Testing
@testable import CodexBarCore

struct AntigravityLocalTokenScannerTests {
    private struct Fixture {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        var cache: URL {
            self.base.appendingPathComponent("cache")
        }

        var cacheFile: URL {
            self.cache.appendingPathComponent("token-usage/antigravity-v1.json")
        }

        var scanner: AntigravityLocalTokenScanner {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
            return AntigravityLocalTokenScanner(
                roots: ["a", "b"].map { self.base.appendingPathComponent($0) },
                cacheRoot: self.cache,
                calendar: calendar)
        }

        func file(_ id: String, root: String = "a", full: Bool = false) throws -> URL {
            let logs = self.base.appendingPathComponent("\(root)/\(id)/.system_generated/logs")
            try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
            return logs.appendingPathComponent(full ? "transcript_full.jsonl" : "transcript.jsonl")
        }

        func cleanup() {
            try? FileManager.default.removeItem(at: self.base)
        }
    }

    private static func row(_ index: Int, input: Int, at stamp: String = "2026-11-24T16:00:00Z") -> String {
        "{\"step_index\":\(index),\"input_tokens\":\(input),\"created_at\":\"\(stamp)\"}\n"
    }

    @Test
    func 多根目录合并并优先普通日志按本地自然日汇总() async throws {
        let f = Fixture()
        defer { f.cleanup() }
        let now = try Date.ISO8601FormatStyle().parse("2026-11-25T02:00:00Z")
        let rows = """
        {"step_index":1,"created_at":"无效","input_tokens":999}
        {"step_index":1,"created_at":"2026-11-24T16:00:00.1Z","input_tokens":7,"cache_read_tokens":8,"output_tokens":9}
        {"step_index":1,"created_at":"2026-11-24T16:00:00Z","input_tokens":999}
        {"step_index":2,"created_at":"2026-11-24T16:00:00Z","cache_read_tokens":-10,"output_tokens":2}
        {"step_index":4,"created_at":"2026-11-24T16:00:00Z"}
        """ + "\n"
        try Data(rows.utf8).write(to: f.file("one"))
        try Data(Self.row(1, input: 1000).utf8).write(to: f.file("one", full: true))
        try Data(Self.row(1, input: 2000).utf8).write(to: f.file("one", root: "b"))
        try Data(Self.row(1, input: 3000).utf8).write(to: f.file("two", full: true))
        try Data(Self.row(1, input: 5, at: "2026-11-18T16:00:00Z").utf8).write(to: f.file("two", root: "b"))
        let past = Self.row(1, input: 10, at: "2026-11-18T15:59:59Z")
            + Self.row(2, input: 20, at: "2026-10-26T16:00:00Z")
            + Self.row(3, input: 40, at: "2026-10-26T15:59:59Z")
        try Data(past.utf8).write(to: f.file("three", root: "b", full: true))
        let totals = await f.scanner.scan(now: now)
        #expect(totals == .init(today: 26, last7Days: 31, last30Days: 61, lifetime: 101, source: .localLogs))
        var utc = f.scanner
        utc.calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        #expect(await utc.scan(now: now).today == 0)
    }

    @Test
    func 缓存命中断行续读去重覆写截断和删除() async throws {
        let f = Fixture()
        defer { f.cleanup() }
        let url = try f.file("one")
        let first = Self.row(1, input: 5)
        let second = Self.row(2, input: 8)
        try Data((first + second.prefix(12)).utf8).write(to: url)
        #expect(await f.scanner.scan().lifetime == 5)
        let cache = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: f.cacheFile)) as? [String: Any])
        let files = try #require(cache["files"] as? [String: [String: Any]])
        #expect(files.count == 1)
        #expect(files.values.first?["parsedBytes"] as? Int == first.utf8.count)
        let old = Date(timeIntervalSince1970: 1000)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: f.cacheFile.path)
        #expect(await f.scanner.scan().lifetime == 5)
        let mtime = try FileManager.default.attributesOfItem(atPath: f.cacheFile.path)[.modificationDate] as? Date
        #expect(mtime == old)
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((second.dropFirst(12) + first).utf8))
        try handle.close()
        #expect(await f.scanner.scan().lifetime == 13)
        try Data(first.utf8).write(to: url)
        #expect(await f.scanner.scan().lifetime == 5)
        try Data(Self.row(1, input: 9).utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: url.path)
        #expect(await f.scanner.scan().lifetime == 9)
        try FileManager.default.removeItem(at: url)
        #expect(await f.scanner.scan().source == .unavailable)
        let empty = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: f.cacheFile)) as? [String: Any])
        #expect((empty["files"] as? [String: Any])?.isEmpty == true)
    }

    @Test
    func 无来源与溢出降级且真实零不折叠() async throws {
        let f = Fixture()
        defer { f.cleanup() }
        let missing = CodexSnapshot.TokenTotals(today: nil, last7Days: nil, last30Days: nil, source: .unavailable)
        #expect(await f.scanner.scan() == missing)
        let url = try f.file("only")
        try Data(Self.row(1, input: -3).utf8).write(to: url)
        #expect(await f.scanner.scan().lifetime == 0)
        try Data((Self.row(1, input: Int.max) + Self.row(2, input: 1)).utf8).write(to: url, options: .atomic)
        #expect(await f.scanner.scan() == missing)
    }
}
