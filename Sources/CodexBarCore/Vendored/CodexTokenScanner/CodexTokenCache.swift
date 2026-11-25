import Foundation

enum CodexTokenCacheIO {
    private static let artifactVersion = 1

    private static func defaultCacheRoot() -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CodexBar", isDirectory: true)
    }

    static func cacheFileURL(cacheRoot: URL? = nil) -> URL {
        (cacheRoot ?? self.defaultCacheRoot())
            .appendingPathComponent("token-usage", isDirectory: true)
            .appendingPathComponent("codex-v\(self.artifactVersion).json")
    }

    static func load(cacheRoot: URL? = nil) -> CodexTokenCache {
        let url = self.cacheFileURL(cacheRoot: cacheRoot)
        guard let data = try? Data(contentsOf: url),
              let cache = try? JSONDecoder().decode(CodexTokenCache.self, from: data),
              cache.version == 1,
              cache.producerKey == self.currentProducerKey
        else {
            return CodexTokenCache()
        }
        return cache
    }

    static func save(cache: CodexTokenCache, cacheRoot: URL? = nil) {
        let url = self.cacheFileURL(cacheRoot: cacheRoot)
        let directory = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        var cache = cache
        cache.producerKey = self.currentProducerKey
        guard let data = try? JSONEncoder().encode(cache) else { return }
        let temporaryURL = directory.appendingPathComponent(".tmp-\(UUID().uuidString).json")
        do {
            try data.write(to: temporaryURL, options: .atomic)
            if FileManager.default.fileExists(atPath: url.path) {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: temporaryURL)
            } else {
                try FileManager.default.moveItem(at: temporaryURL, to: url)
            }
        } catch {
            try? FileManager.default.removeItem(at: temporaryURL)
        }
    }

    private static var currentProducerKey: String {
        self.producerKey(
            calendarIdentifier: String(describing: Calendar.current.identifier),
            timeZoneIdentifier: TimeZone.current.identifier)
    }

    static func producerKey(calendarIdentifier: String, timeZoneIdentifier: String) -> String {
        "codex:tokens:p\(CodexParserHash.value):cal=\(calendarIdentifier):tz=\(timeZoneIdentifier)"
    }
}

struct CodexTokenCache: Codable {
    var version = 1
    var producerKey: String?
    var lastScanUnixMs: Int64 = 0
    var scanSinceKey: String?
    var scanUntilKey: String?
    var files: [String: CodexTokenFileUsage] = [:]
    var days: [String: [String: [Int]]] = [:]
    var roots: [String: Int64]?
}

struct CodexTokenFileUsage: Codable {
    var mtimeUnixMs: Int64
    var size: Int64
    var days: [String: [String: [Int]]]
    var parsedBytes: Int64?
    var lastModel: String?
    var lastTotals: CodexTokenTotals?
    var lastCountedTotals: CodexTokenTotals?
    var lastRawTotalsBaseline: CodexTokenTotals?
    var lastRawTotalsWatermark: CodexTokenTotals?
    var seenRawTotals: [CodexTokenTotals]?
    var hasDivergentTotals: Bool?
    var hasInterleavedTotals: Bool?
    var lastCodexTurnID: String?
    var sessionId: String?
    var forkedFromId: String?
    var forkBaselineDependencyKey: String?
    var codexRows: [CodexTokenScanner.CodexUsageRow]?
}

struct CodexTokenTotals: Codable, Equatable {
    var input: Int
    var cached: Int
    var output: Int
}
