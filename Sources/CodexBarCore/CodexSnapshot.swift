import Foundation

public struct CodexSnapshot: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 5

    public enum Provider: String, Codable, Equatable, Sendable {
        case codex
        case antigravity

        var logName: String {
            switch self {
            case .codex:
                "Codex"
            case .antigravity:
                "Antigravity"
            }
        }
    }

    public struct SourceState: Codable, Equatable, Sendable {
        public enum Status: String, Codable, Equatable, Sendable {
            case available
            case stale
            case unavailable
            case notConfigured
        }

        public enum Origin: String, Codable, Equatable, Sendable {
            case codexAppServer

            public var displayName: String {
                switch self {
                case .codexAppServer:
                    "Codex 账户"
                }
            }
        }

        public enum ErrorCode: String, Codable, Equatable, Sendable {
            case timedOut
            case notSignedIn
            case invalidCredential
            case permissionDenied
            case invalidResponse
            case serviceUnavailable
            case credentialEncrypted
            case notConfigured
            case unknown
        }

        public let status: Status
        public let origin: Origin?
        public let lastSuccessAt: Date?
        public let lastAttemptAt: Date
        public let errorCode: ErrorCode?

        public init(
            status: Status,
            origin: Origin?,
            lastSuccessAt: Date?,
            lastAttemptAt: Date,
            errorCode: ErrorCode? = nil)
        {
            self.status = status
            self.origin = origin
            self.lastSuccessAt = lastSuccessAt
            self.lastAttemptAt = lastAttemptAt
            self.errorCode = errorCode
        }
    }

    public struct QuotaWindow: Codable, Equatable, Sendable {
        public let usedPercent: Double
        public let windowMinutes: Int?
        public let resetsAt: Date?

        public init(usedPercent: Double, windowMinutes: Int?, resetsAt: Date?) {
            self.usedPercent = min(100, max(0, usedPercent))
            self.windowMinutes = windowMinutes
            self.resetsAt = resetsAt
        }

        public var remainingPercent: Double {
            max(0, 100 - self.usedPercent)
        }
    }

    public struct TokenTotals: Codable, Equatable, Sendable {
        public enum Source: String, Codable, Sendable {
            case account = "Codex 账户"
            case accountWithLocalToday = "账户 + 本机今日"
            case localEstimate = "本机估算"
            case localLogs = "本机日志"
            case unavailable = "暂无数据"
        }

        public let today: Int?
        public let last7Days: Int?
        public let last30Days: Int?
        public let lifetime: Int?
        public let source: Source

        public init(
            today: Int?,
            last7Days: Int?,
            last30Days: Int?,
            lifetime: Int? = nil,
            source: Source)
        {
            self.today = today
            self.last7Days = last7Days
            self.last30Days = last30Days
            self.lifetime = lifetime
            self.source = source
        }
    }

    public struct AntigravityUsage: Codable, Equatable, Sendable {
        public struct Group: Codable, Equatable, Sendable {
            public let name: String
            public let weekly: QuotaWindow?
            public let session: QuotaWindow?

            public init(name: String, weekly: QuotaWindow?, session: QuotaWindow?) {
                self.name = name
                self.weekly = weekly
                self.session = session
            }
        }

        public let groups: [Group]
        public let updatedAt: Date?
        public let issue: String?
        public let tokens: TokenTotals?

        public init(groups: [Group], updatedAt: Date?, issue: String?, tokens: TokenTotals? = nil) {
            self.groups = groups
            self.updatedAt = updatedAt
            self.issue = issue
            self.tokens = tokens
        }
    }

    public let session: QuotaWindow?
    public let weekly: QuotaWindow?
    public let creditsRemaining: Double?
    public let availableResetCount: Int?
    public let tokens: TokenTotals
    public let updatedAt: Date
    public let schemaVersion: Int?
    public let generatedAt: Date?
    public let codexState: SourceState?
    public var antigravity: AntigravityUsage?

    public init(
        session: QuotaWindow?,
        weekly: QuotaWindow?,
        creditsRemaining: Double?,
        availableResetCount: Int? = nil,
        tokens: TokenTotals,
        updatedAt: Date,
        schemaVersion: Int? = Self.currentSchemaVersion,
        generatedAt: Date? = nil,
        codexState: SourceState? = nil,
        antigravity: AntigravityUsage? = nil)
    {
        self.session = session
        self.weekly = weekly
        self.creditsRemaining = creditsRemaining
        self.availableResetCount = availableResetCount
        self.tokens = tokens
        self.updatedAt = updatedAt
        self.schemaVersion = schemaVersion
        self.generatedAt = generatedAt
        self.codexState = codexState
        self.antigravity = antigravity
    }

    public func replacingSourceState(_ state: SourceState, for provider: Provider) -> CodexSnapshot {
        CodexSnapshot(
            session: self.session,
            weekly: self.weekly,
            creditsRemaining: self.creditsRemaining,
            availableResetCount: self.availableResetCount,
            tokens: self.tokens,
            updatedAt: self.updatedAt,
            schemaVersion: self.schemaVersion,
            generatedAt: self.generatedAt,
            codexState: state,
            antigravity: self.antigravity)
    }

    public func publishing(at date: Date) -> CodexSnapshot {
        CodexSnapshot(
            session: self.session,
            weekly: self.weekly,
            creditsRemaining: self.creditsRemaining,
            availableResetCount: self.availableResetCount,
            tokens: self.tokens,
            updatedAt: self.updatedAt,
            schemaVersion: Self.currentSchemaVersion,
            generatedAt: date,
            codexState: self.codexState,
            antigravity: self.antigravity)
    }
}

public enum CodexDisplayFormat {
    public static func tokenCount(_ value: Int?) -> String {
        guard let value else { return "—" }
        let magnitude = abs(Double(value))
        if magnitude >= 100_000_000 {
            return "\(self.compactDecimal(Double(value) / 100_000_000))亿"
        }
        if magnitude >= 10000 {
            return "\(self.compactDecimal(Double(value) / 10000))万"
        }
        return value.formatted(.number.locale(Locale(identifier: "zh_Hans_CN")).grouping(.automatic))
    }

    public static func detailedTokenCount(_ value: Int?) -> String {
        guard let value else { return "—" }
        let magnitude = abs(Double(value))
        if magnitude >= 100_000_000 {
            return String(format: "%.2f亿", locale: Locale(identifier: "en_US_POSIX"), Double(value) / 100_000_000)
        }
        if magnitude >= 10000 {
            return String(format: "%.2f万", locale: Locale(identifier: "en_US_POSIX"), Double(value) / 10000)
        }
        return self.exactTokenCount(value)
    }

    public static func compactWidgetTokenCount(_ value: Int?) -> String {
        guard let value else { return "—" }
        let locale = Locale(identifier: "en_US_POSIX")
        switch value {
        case 100_000_000_000...:
            return String(format: "%.0f亿", locale: locale, Double(value) / 100_000_000)
        case 10_000_000_000...:
            return String(format: "%.1f亿", locale: locale, Double(value) / 100_000_000)
        case 100_000_000...:
            return String(format: "%.2f亿", locale: locale, Double(value) / 100_000_000)
        case 1_000_000...:
            return String(format: "%.1f万", locale: locale, Double(value) / 10000)
        case 10000...:
            return String(format: "%.2f万", locale: locale, Double(value) / 10000)
        default:
            return self.exactTokenCount(value)
        }
    }

    public static func exactTokenCount(_ value: Int?) -> String {
        guard let value else { return "暂无数据" }
        return value.formatted(.number.locale(Locale(identifier: "zh_Hans_CN")).grouping(.automatic))
    }

    public static func percent(_ value: Double?) -> String {
        guard let value else { return "—" }
        return "\(Int(value.rounded()))%"
    }

    public static func precisePercent(_ value: Double?) -> String {
        guard let value else { return "—" }
        return "\(self.compactDecimal(value))%"
    }

    public static func menuBarQuota(_ snapshot: CodexSnapshot?) -> String {
        let quota = snapshot?.weekly ?? snapshot?.session
        return self.percent(quota?.remainingPercent)
    }

    public static func menuBarGeminiWindows(
        _ usage: CodexSnapshot.AntigravityUsage?, now: Date = Date())
        -> (weekly: CodexSnapshot.QuotaWindow?, session: CodexSnapshot.QuotaWindow?)
    {
        guard let usage, usage.issue == nil, self.isCurrent(nil, fallbackDate: usage.updatedAt, now: now),
              let gemini = usage.groups.first(where: { $0.name == "Gemini" })
        else { return (nil, nil) }
        func active(_ window: CodexSnapshot.QuotaWindow?) -> CodexSnapshot.QuotaWindow? {
            if let reset = window?.resetsAt, reset <= now { return nil }
            return window
        }
        return (active(gemini.weekly), active(gemini.session))
    }

    public static func credits(_ value: Double?) -> String {
        guard let value else { return "—" }
        if value.rounded() == value {
            return String(Int(value))
        }
        return self.compactDecimal(value)
    }

    public static func resetCount(_ value: Int?) -> String {
        guard let value, value >= 0 else { return "—" }
        return "\(value) 次"
    }

    public static func updateTime(_ date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.timeZone = timeZone
        formatter.dateFormat = "HH:mm"
        return "更新于 \(formatter.string(from: date))"
    }

    public static func dataStatus(
        _ date: Date,
        now: Date = Date(),
        staleAfter: TimeInterval = 15 * 60,
        calendar: Calendar = .current,
        timeZone: TimeZone = .current) -> String
    {
        let age = now.timeIntervalSince(date)
        if age < -10 * 60 {
            return "时间异常"
        }
        guard age >= staleAfter else {
            return self.updateTime(date, timeZone: timeZone)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.timeZone = timeZone
        formatter.dateFormat = calendar.isDate(date, inSameDayAs: now) ? "HH:mm" : "M/d HH:mm"
        return "已过期 \(formatter.string(from: date))"
    }

    public static func sourceStatus(
        _ state: CodexSnapshot.SourceState?,
        fallbackDate: Date?,
        now: Date = Date()) -> String
    {
        guard let state else {
            return fallbackDate.map { self.dataStatus($0, now: now) } ?? "未获取"
        }
        switch state.status {
        case .available:
            return (state.lastSuccessAt ?? fallbackDate).map {
                self.dataStatus($0, now: now)
            } ?? "已更新"
        case .stale:
            return (state.lastSuccessAt ?? fallbackDate).map {
                self.dataStatus($0, now: now, staleAfter: 0)
            } ?? "已过期"
        case .unavailable:
            return "未获取"
        case .notConfigured:
            return "未配置"
        }
    }

    public static func isCurrent(
        _ state: CodexSnapshot.SourceState?,
        fallbackDate: Date?,
        now: Date = Date(),
        staleAfter: TimeInterval = 15 * 60) -> Bool
    {
        guard state?.status != .stale,
              state?.status != .unavailable,
              state?.status != .notConfigured,
              let date = state?.lastSuccessAt ?? fallbackDate
        else {
            return false
        }
        let age = now.timeIntervalSince(date)
        return age >= -10 * 60 && age < staleAfter
    }

    public static func resetTime(_ date: Date?, timeZone: TimeZone = .current) -> String {
        guard let date else { return "重置时间未知" }
        return "重置于 \(self.fullResetMoment(date, timeZone: timeZone))"
    }

    public static func menuResetTime(_ date: Date?, now: Date = Date()) -> String {
        guard let date, let countdown = self.resetCountdown(date, now: now) else { return self.resetTime(date) }
        return "\(countdown)后重置（\(self.fullResetMoment(date, timeZone: .current))）"
    }

    private static func fullResetMoment(_ date: Date, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.timeZone = timeZone
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter.string(from: date)
    }

    public static func shortResetTime(
        _ date: Date?,
        now: Date = Date(),
        calendar: Calendar = .current,
        timeZone: TimeZone = .current) -> String
    {
        guard let date else { return "重置未知" }
        return "重置 \(self.compactResetMoment(date, now: now, calendar: calendar, timeZone: timeZone))"
    }

    public static func resetCountdown(
        _ date: Date?,
        now: Date = Date(),
        compact: Bool = true) -> String?
    {
        guard let interval = date?.timeIntervalSince(now), interval.isFinite, interval > 0 else { return nil }
        guard interval >= 60 else { return "<1分" }
        guard let minutes = Int(exactly: (interval / 60).rounded(.down)) else { return nil }
        if minutes < 60 { return "\(minutes)分" }
        let hours = minutes / 60
        let hourUnit = compact ? "时" : "小时"
        if hours < 24 {
            return minutes % 60 == 0 ? "\(hours)\(hourUnit)" : "\(hours)\(hourUnit)\(minutes % 60)分"
        }
        let days = hours / 24
        return hours % 24 == 0 ? "\(days)天" : "\(days)天\(hours % 24)\(hourUnit)"
    }

    public static func compactResetMoment(
        _ date: Date, now: Date = Date(), calendar: Calendar = .current, timeZone: TimeZone = .current) -> String
    {
        var local = calendar
        local.timeZone = timeZone
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = local
        formatter.timeZone = timeZone
        formatter.dateFormat = local.isDate(date, inSameDayAs: now) ? "HH:mm" : "M/d HH:mm"
        return formatter.string(from: date)
    }

    private static func compactDecimal(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        if rounded.rounded() == rounded {
            return String(Int(rounded))
        }
        return String(format: "%.1f", locale: Locale(identifier: "zh_Hans_CN"), rounded)
    }
}
