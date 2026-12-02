import Foundation

struct AntigravityLocalTokenScanner {
    var roots: [URL]?
    var cacheRoot: URL?
    var calendar: Calendar = .current

    private struct FileEntry: Codable, Equatable {
        var mtimeUnixMs: Int64 = 0
        var size: Int64 = 0
        var inode: UInt64 = 0
        var parsedBytes: Int64 = 0
        var seenStepIndices = Set<Int>()
        var days = [String: Int]()
    }

    private struct Cache: Codable {
        let producerKey: String
        var files: [String: FileEntry]
    }

    private struct Step: Decodable {
        let stepIndex: Int?
        let createdAt: String?
        let inputTokens: Int?
        let cacheReadTokens: Int?
        let outputTokens: Int?
    }

    private enum ScanError: Error {
        case overflow
        case oversizedRecord
    }

    func scan(now: Date = Date()) async -> CodexSnapshot.TokenTotals {
        do {
            return try await CodexTokenScanExecutor.run { check in
                try self.scanFiles(now: now, check: check)
            }
        } catch {
            return Self.unavailable
        }
    }

    private static let unavailable = CodexSnapshot.TokenTotals(
        today: nil, last7Days: nil, last30Days: nil, source: .unavailable)

    private func scanFiles(now: Date, check: @escaping () throws -> Void) throws -> CodexSnapshot.TokenTotals {
        let cacheURL = CodexTokenCacheIO.cacheFileURL(cacheRoot: self.cacheRoot).deletingLastPathComponent()
            .appendingPathComponent("antigravity-v1.json")
        let key = "v1/\(self.calendar.identifier)/\(self.calendar.timeZone.identifier)"
        let cached = (try? Data(contentsOf: cacheURL)).flatMap { try? JSONDecoder().decode(Cache.self, from: $0) }
        let previous = cached?.producerKey == key ? cached?.files : nil
        var files = [String: FileEntry]()
        var daily = [String: Int]()
        for url in try self.transcripts() {
            try check()
            let entry = try self.read(url, previous: previous?[url.path], check: check)
            files[url.path] = entry
            for (day, value) in entry.days {
                daily[day] = try Self.add(daily[day, default: 0], value)
            }
        }
        try check()
        if previous != files {
            try FileManager.default.createDirectory(
                at: cacheURL.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            try JSONEncoder().encode(Cache(producerKey: key, files: files)).write(to: cacheURL, options: .atomic)
        }
        guard !daily.isEmpty else { return Self.unavailable }
        let today = self.calendar.startOfDay(for: now)
        let values = (0 ..< 30).compactMap { self.calendar.date(byAdding: .day, value: -$0, to: today) }
            .map { daily[CodexUsageService.dayKey(for: $0, calendar: self.calendar), default: 0] }
        return try CodexSnapshot.TokenTotals(
            today: values.first, last7Days: values.prefix(7).reduce(0, Self.add),
            last30Days: values.reduce(0, Self.add), lifetime: daily.values.reduce(0, Self.add), source: .localLogs)
    }

    private func contents(_ url: URL) throws -> [URL] {
        do {
            return try FileManager.default.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: nil,
                options: .skipsHiddenFiles)
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
    }

    private func transcripts() throws -> [URL] {
        let fm = FileManager.default
        let roots: [URL]
        if let configured = self.roots {
            roots = configured
        } else {
            let home = fm.homeDirectoryForCurrentUser
            let profiles = try self.contents(home.appendingPathComponent(".t3/userdata/providers/antigravity"))
            roots = [".gemini/antigravity/brain", ".gemini/antigravity-cli/brain"]
                .map { home.appendingPathComponent($0) }
                + profiles.sorted { $0.path < $1.path }.map { $0.appendingPathComponent("antigravity-acp/brain") }
        }
        var selected = [String: URL]()
        for root in roots {
            for folder in try self.contents(root) {
                let id = folder.lastPathComponent
                if selected[id]?.lastPathComponent == "transcript.jsonl" { continue }
                let logs = folder.appendingPathComponent(".system_generated/logs")
                let primary = logs.appendingPathComponent("transcript.jsonl")
                if fm.fileExists(atPath: primary.path) {
                    selected[id] = primary
                } else if selected[id] == nil {
                    let full = logs.appendingPathComponent("transcript_full.jsonl")
                    if fm.fileExists(atPath: full.path) { selected[id] = full }
                }
            }
        }
        return Array(selected.values)
    }

    private func read(_ url: URL, previous: FileEntry?, check: @escaping () throws -> Void) throws -> FileEntry {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let size = (attributes[.size] as? NSNumber)?.int64Value,
              let modified = attributes[.modificationDate] as? Date
        else { throw CocoaError(.fileReadUnknown) }
        let mtime = Int64(modified.timeIntervalSince1970 * 1000)
        let inode = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        var entry = FileEntry()
        if let previous, previous.inode == inode {
            if previous.size == size, previous.mtimeUnixMs == mtime { return previous }
            if size > previous.parsedBytes, size >= previous.size { entry = previous }
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        var failure: Error?
        let limit = 32 * 1024 * 1024
        func checkRead() throws {
            try check()
            if let failure { throw failure }
        }
        entry.parsedBytes = try CodexJSONLScanner.scan(
            fileURL: url,
            offset: entry.parsedBytes,
            maxLineBytes: limit,
            prefixBytes: limit,
            checkCancellation: checkRead)
        { line in
            guard failure == nil else { return }
            do {
                guard !line.wasTruncated else { throw ScanError.oversizedRecord }
                let step = try decoder.decode(Step.self, from: line.bytes)
                try self.count(step, into: &entry)
            } catch {
                failure = error
            }
        }
        if let failure { throw failure }
        entry.size = size
        entry.mtimeUnixMs = mtime
        entry.inode = inode
        return entry
    }

    private func count(_ step: Step, into entry: inout FileEntry) throws {
        let fields = [step.inputTokens, step.cacheReadTokens, step.outputTokens].compactMap(\.self)
        guard !fields.isEmpty, let stamp = step.createdAt,
              let date = (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(stamp))
              ?? (try? Date.ISO8601FormatStyle().parse(stamp)) else { return }
        if let index = step.stepIndex, !entry.seenStepIndices.insert(index).inserted { return }
        let day = CodexUsageService.dayKey(for: date, calendar: self.calendar)
        entry.days[day] = try fields.reduce(entry.days[day, default: 0]) { try Self.add($0, max(0, $1)) }
    }

    private static func add(_ lhs: Int, _ rhs: Int) throws -> Int {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        guard !overflow else { throw ScanError.overflow }
        return sum
    }
}
