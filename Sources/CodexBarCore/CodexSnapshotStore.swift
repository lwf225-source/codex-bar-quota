import Foundation
import OSLog

public enum CodexWidgetConfiguration {
    public static let kind = "CodexBarUsageWidget"
    public static let timelineRefreshInterval: TimeInterval = 5 * 60
    public static let minimumHostReloadInterval: TimeInterval = 5 * 60

    public static func shouldRequestHostReload(
        lastReloadAt: Date?,
        lastReloadBuild: String?,
        currentBuild: String,
        now: Date = Date(),
        force: Bool = false) -> Bool
    {
        if force || lastReloadBuild != currentBuild {
            return true
        }
        guard let lastReloadAt else { return true }
        return now.timeIntervalSince(lastReloadAt) >= self.minimumHostReloadInterval
    }
}

public struct CodexSnapshotSaveResult: Equatable, Sendable {
    public let applicationSupportSaved: Bool
    public let appGroupSaved: Bool?
    public let legacyWidgetContainerSaved: Bool?

    public var didSaveAny: Bool {
        self.applicationSupportSaved || self.appGroupSaved == true || self.legacyWidgetContainerSaved == true
    }

    public var didPublishToWidget: Bool {
        self.appGroupSaved == true || self.legacyWidgetContainerSaved == true
    }
}

public enum CodexSnapshotStore {
    public static let filename = "widget-snapshot.json"
    private static let logger = Logger(subsystem: "com.steipete.codexbar", category: "snapshot")

    public static func load(
        bundle: Bundle = .main,
        fileManager: FileManager = .default,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> CodexSnapshot?
    {
        self.loadNewest(
            from: self.snapshotURLs(
                bundle: bundle,
                fileManager: fileManager,
                homeDirectory: homeDirectory))
    }

    static func loadNewest(from urls: [URL]) -> CodexSnapshot? {
        var newest: CodexSnapshot?
        for url in urls {
            guard let data = try? Data(contentsOf: url),
                  let snapshot = try? self.decode(data)
            else {
                continue
            }
            if let newestSnapshot = newest {
                if self.latestObservedAt(in: snapshot) > self.latestObservedAt(in: newestSnapshot) {
                    newest = snapshot
                }
            } else {
                newest = snapshot
            }
        }
        return newest
    }

    private static func latestObservedAt(in snapshot: CodexSnapshot) -> Date {
        [
            snapshot.generatedAt,
            snapshot.updatedAt,
        ]
        .compactMap(\.self)
        .max() ?? snapshot.updatedAt
    }

    @discardableResult
    public static func save(
        _ snapshot: CodexSnapshot,
        bundle: Bundle = .main,
        fileManager: FileManager = .default,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> CodexSnapshotSaveResult
    {
        let applicationURL = self.applicationSupportURL(fileManager: fileManager)
        let appGroupURL = self.appGroupContainerURL(bundle: bundle, fileManager: fileManager)
        let legacyWidgetURL = self.isHostApplication(bundle: bundle)
            ? self.widgetContainerURL(bundle: bundle, homeDirectory: homeDirectory)
            : nil
        return self.save(
            snapshot,
            applicationSupportURL: applicationURL,
            appGroupURL: appGroupURL,
            legacyWidgetContainerURL: legacyWidgetURL,
            fileManager: fileManager)
    }

    static func save(
        _ snapshot: CodexSnapshot,
        applicationSupportURL: URL?,
        appGroupURL: URL?,
        legacyWidgetContainerURL: URL?,
        fileManager: FileManager = .default) -> CodexSnapshotSaveResult
    {
        guard let data = try? self.encoder.encode(snapshot) else {
            return CodexSnapshotSaveResult(
                applicationSupportSaved: false,
                appGroupSaved: appGroupURL.map { _ in false },
                legacyWidgetContainerSaved: legacyWidgetContainerURL.map { _ in false })
        }
        return CodexSnapshotSaveResult(
            applicationSupportSaved: self.write(data, to: applicationSupportURL, fileManager: fileManager),
            appGroupSaved: appGroupURL.map { self.write(data, to: $0, fileManager: fileManager) },
            legacyWidgetContainerSaved: legacyWidgetContainerURL.map {
                self.write(data, to: $0, fileManager: fileManager)
            })
    }

    static func save(_ snapshot: CodexSnapshot, to url: URL, fileManager: FileManager = .default) throws {
        let data = try self.encoder.encode(snapshot)
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    static func load(from url: URL) throws -> CodexSnapshot {
        try self.decode(Data(contentsOf: url))
    }

    private static func snapshotURLs(
        bundle: Bundle,
        fileManager: FileManager,
        homeDirectory: URL) -> [URL]
    {
        var urls = [
            self.applicationSupportURL(fileManager: fileManager),
            self.appGroupContainerURL(bundle: bundle, fileManager: fileManager),
        ]
        if self.isHostApplication(bundle: bundle) {
            urls.append(self.widgetContainerURL(bundle: bundle, homeDirectory: homeDirectory))
        }
        return self.uniqueURLs(urls)
    }

    private static func applicationSupportURL(fileManager: FileManager) -> URL? {
        fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("CodexBar", isDirectory: true)
            .appendingPathComponent(self.filename, isDirectory: false)
    }

    private static func appGroupContainerURL(bundle: Bundle, fileManager: FileManager) -> URL? {
        let teamID = bundle.object(forInfoDictionaryKey: "CodexBarTeamID") as? String ?? "Y5PE65HELJ"
        return fileManager.containerURL(
            forSecurityApplicationGroupIdentifier: "\(teamID).com.steipete.codexbar")?
            .appendingPathComponent("Library/Application Support/CodexBar", isDirectory: true)
            .appendingPathComponent(self.filename, isDirectory: false)
    }

    private static func write(_ data: Data, to url: URL?, fileManager: FileManager) -> Bool {
        guard let url else { return false }
        do {
            try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            self.logger.error("快照写入失败：\(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    private static func widgetContainerURL(bundle: Bundle, homeDirectory: URL) -> URL {
        homeDirectory
            .appendingPathComponent("Library/Containers", isDirectory: true)
            .appendingPathComponent(self.widgetBundleID(bundle: bundle), isDirectory: true)
            .appendingPathComponent("Data/Library/Application Support/CodexBar", isDirectory: true)
            .appendingPathComponent(self.filename, isDirectory: false)
    }

    private static func widgetBundleID(bundle: Bundle) -> String {
        "\(self.hostBundleID(bundle: bundle)).widget"
    }

    private static func hostBundleID(bundle: Bundle) -> String {
        let identifier = bundle.bundleIdentifier ?? "com.steipete.codexbar"
        return identifier.hasSuffix(".widget") ? String(identifier.dropLast(".widget".count)) : identifier
    }

    private static func isHostApplication(bundle: Bundle) -> Bool {
        (bundle.object(forInfoDictionaryKey: "CFBundlePackageType") as? String) == "APPL"
    }

    private static func uniqueURLs(_ candidates: [URL?]) -> [URL] {
        var paths = Set<String>()
        return candidates.compactMap { candidate in
            guard let candidate else { return nil }
            let standardized = candidate.standardizedFileURL
            guard paths.insert(standardized.path).inserted else { return nil }
            return standardized
        }
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private static func decode(_ data: Data) throws -> CodexSnapshot {
        do {
            return try self.decoder.decode(CodexSnapshot.self, from: data)
        } catch {
            guard let legacy = try? self.decoder.decode(LegacySnapshot.self, from: data),
                  let snapshot = legacy.codexSnapshot
            else {
                throw error
            }
            return snapshot
        }
    }

    private struct LegacySnapshot: Decodable {
        let entries: [LegacyEntry]
        let generatedAt: Date?

        var codexSnapshot: CodexSnapshot? {
            let entry = self.entries.first { $0.provider?.lowercased() == "codex" }
            return entry?.codexSnapshot(fallbackDate: self.generatedAt)
        }
    }

    private struct LegacyEntry: Decodable {
        let provider: String?
        let tokenUsage: LegacyTokenUsage?
        let usageRows: [LegacyUsageRow]?
        let dailyUsage: [LegacyDailyUsage]?
        let updatedAt: Date?
        let primary: LegacyWindow?
        let secondary: LegacyWindow?
        let creditsRemaining: Double?

        func codexSnapshot(fallbackDate: Date?) -> CodexSnapshot {
            let rows = self.usageRows ?? []
            let sessionRow = rows.first {
                let identifier = $0.id.lowercased()
                return identifier.contains("session") || identifier.contains("primary")
            }
            let weeklyRow = rows.first { $0.id.lowercased().contains("weekly") }

            return CodexSnapshot(
                session: sessionRow?.quotaWindow ?? self.primary?.quotaWindow,
                weekly: weeklyRow?.quotaWindow ?? self.secondary?.quotaWindow,
                creditsRemaining: self.creditsRemaining,
                availableResetCount: nil,
                tokens: CodexSnapshot.TokenTotals(
                    today: self.tokenUsage?.todayTokens,
                    last7Days: self.tokenUsage?.last7DaysTokens,
                    last30Days: self.tokenUsage?.last30DaysTokens,
                    lifetime: self.tokenUsage?.lifetimeTokens,
                    source: .account),
                updatedAt: self.tokenUsage?.updatedAt
                    ?? self.updatedAt
                    ?? fallbackDate
                    ?? Date(timeIntervalSince1970: 0))
        }
    }

    private struct LegacyTokenUsage: Decodable {
        let todayTokens: Int?
        let last7DaysTokens: Int?
        let last30DaysTokens: Int?
        let lifetimeTokens: Int?
        let updatedAt: Date?
    }

    private struct LegacyDailyUsage: Decodable {
        let totalTokens: Int
    }

    private struct LegacyUsageRow: Decodable {
        let id: String
        let percentLeft: Double?
        let window: LegacyWindow?

        var quotaWindow: CodexSnapshot.QuotaWindow? {
            if let quotaWindow = self.window?.quotaWindow {
                return quotaWindow
            }
            guard let percentLeft else { return nil }
            return CodexSnapshot.QuotaWindow(
                usedPercent: 100 - percentLeft,
                windowMinutes: nil,
                resetsAt: nil)
        }
    }

    private struct LegacyWindow: Decodable {
        let usedPercent: Double?
        let windowMinutes: Int?
        let resetsAt: Date?

        var quotaWindow: CodexSnapshot.QuotaWindow? {
            guard let usedPercent else { return nil }
            return CodexSnapshot.QuotaWindow(
                usedPercent: usedPercent,
                windowMinutes: self.windowMinutes,
                resetsAt: self.resetsAt)
        }
    }
}
