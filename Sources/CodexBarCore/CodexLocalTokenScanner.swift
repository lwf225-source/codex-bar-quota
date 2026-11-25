import Foundation

public struct CodexLocalTokenScanner: Sendable {
    private let codexHome: URL?
    private let cacheRoot: URL?

    public init(codexHome: URL? = nil, cacheRoot: URL? = nil) {
        self.codexHome = codexHome
        self.cacheRoot = cacheRoot
    }

    public func scan(now: Date = Date(), historyDays: Int = 30) async throws -> [String: Int] {
        let days = max(1, min(90, historyDays))
        let since = Calendar.current.date(byAdding: .day, value: -(days - 1), to: now) ?? now
        var options = CodexTokenScanner.Options(
            codexSessionsRoot: self.codexHome?.appendingPathComponent("sessions", isDirectory: true),
            cacheRoot: self.cacheRoot)
        options.refreshMinIntervalSeconds = 60
        let scanOptions = options

        let report = try await CodexTokenScanExecutor.run { checkCancellation in
            try CodexTokenScanner.loadDailyReportCancellable(
                since: since,
                until: now,
                now: now,
                options: scanOptions,
                checkCancellation: checkCancellation)
        }

        return Dictionary(uniqueKeysWithValues: report.data.map { entry in
            (entry.date, max(0, entry.totalTokens))
        })
    }
}
