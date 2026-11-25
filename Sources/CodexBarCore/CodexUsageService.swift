import Foundation

public struct CodexUsageService: Sendable {
    private let fetchPayload: @Sendable () async throws -> CodexAppServerPayload
    private let scanLocalTokens: @Sendable (Date, Int) async throws -> [String: Int]
    private let fetchAvailableResetCount: @Sendable () async -> Int?

    public init(
        client: CodexAppServerClient = CodexAppServerClient(),
        localScanner: CodexLocalTokenScanner = CodexLocalTokenScanner(),
        resetCreditsClient: CodexResetCreditsClient = CodexResetCreditsClient())
    {
        self.fetchPayload = {
            try await client.fetch()
        }
        self.scanLocalTokens = { now, days in
            try await localScanner.scan(now: now, historyDays: days)
        }
        self.fetchAvailableResetCount = {
            try? await resetCreditsClient.fetchAvailableCount()
        }
    }

    init(
        fetchPayload: @escaping @Sendable () async throws -> CodexAppServerPayload,
        scanLocalTokens: @escaping @Sendable (Date, Int) async throws -> [String: Int],
        fetchAvailableResetCount: @escaping @Sendable () async -> Int? = { nil })
    {
        self.fetchPayload = fetchPayload
        self.scanLocalTokens = scanLocalTokens
        self.fetchAvailableResetCount = fetchAvailableResetCount
    }

    public func fetch(now: Date = Date(), calendar: Calendar = .current) async throws -> CodexSnapshot {
        let payload = try await self.fetchPayload()
        let limits = try JSONDecoder().decode(RateLimitsEnvelope.self, from: payload.rateLimits).rateLimits
        let accountUsage = payload.tokenUsage.flatMap {
            try? JSONDecoder().decode(AccountTokenUsage.self, from: $0)
        }
        var accountDaily = Self.normalizedDailyBuckets(
            accountUsage?.dailyUsageBuckets ?? [],
            calendar: calendar) ?? [:]
        let todayKey = Self.dayKey(for: now, calendar: calendar)
        let needsLocalScan = accountDaily.isEmpty || accountDaily[todayKey] == nil
        let localHistoryDays = accountDaily.isEmpty ? 30 : 1
        let localDaily = await needsLocalScan
            ? ((try? self.scanLocalTokens(now, localHistoryDays)) ?? [:])
            : [:]
        let validLocalDaily = localDaily.filter { $0.value >= 0 }

        let source: CodexSnapshot.TokenTotals.Source
        if accountDaily.isEmpty {
            accountDaily = validLocalDaily
            source = .localEstimate
        } else if accountDaily[todayKey] == nil, let localToday = validLocalDaily[todayKey] {
            accountDaily[todayKey] = localToday
            source = .accountWithLocalToday
        } else {
            source = .account
        }

        let tokens = CodexSnapshot.TokenTotals(
            today: accountDaily[todayKey],
            last7Days: Self.sum(accountDaily, endingAt: now, days: 7, calendar: calendar),
            last30Days: Self.sum(accountDaily, endingAt: now, days: 30, calendar: calendar),
            lifetime: Self.tokenCount(accountUsage?.summary?.lifetimeTokens),
            source: source)
        let availableResetCount = await self.fetchAvailableResetCount()
        let quotaWindows = Self.categorizedQuotaWindows(
            primary: limits.primary.map(Self.quotaWindow),
            secondary: limits.secondary.map(Self.quotaWindow))

        return CodexSnapshot(
            session: quotaWindows.session,
            weekly: quotaWindows.weekly,
            creditsRemaining: Self.creditsRemaining(limits.credits),
            availableResetCount: availableResetCount,
            tokens: tokens,
            updatedAt: now)
    }

    private static func categorizedQuotaWindows(
        primary: CodexSnapshot.QuotaWindow?,
        secondary: CodexSnapshot.QuotaWindow?) -> (
        session: CodexSnapshot.QuotaWindow?,
        weekly: CodexSnapshot.QuotaWindow?)
    {
        guard let secondary else {
            if let primary, (primary.windowMinutes ?? 0) >= 7 * 24 * 60 {
                return (session: nil, weekly: primary)
            }
            return (session: primary, weekly: nil)
        }
        if (primary?.windowMinutes ?? 0) > (secondary.windowMinutes ?? 0) {
            return (session: secondary, weekly: primary)
        }
        return (session: primary, weekly: secondary)
    }

    private static func quotaWindow(_ window: RateLimitWindow) -> CodexSnapshot.QuotaWindow {
        CodexSnapshot.QuotaWindow(
            usedPercent: window.usedPercent,
            windowMinutes: window.windowDurationMins,
            resetsAt: window.resetsAt.map { Date(timeIntervalSince1970: TimeInterval($0)) })
    }

    private static func creditsRemaining(_ credits: CreditsSnapshot?) -> Double? {
        guard let credits, credits.unlimited != true else { return nil }
        return credits.balance.flatMap(Double.init).flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
    }

    private static func tokenCount(_ value: Int64?) -> Int? {
        guard let value, value >= 0 else { return nil }
        return Int(exactly: value)
    }

    private static func normalizedDailyBuckets(
        _ buckets: [AccountTokenUsage.DailyBucket],
        calendar: Calendar) -> [String: Int]?
    {
        var result: [String: Int] = [:]
        for bucket in buckets {
            guard bucket.tokens >= 0,
                  let tokens = Int(exactly: bucket.tokens),
                  let date = self.parseDay(bucket.startDate, calendar: calendar)
            else {
                continue
            }
            let key = self.dayKey(for: date, calendar: calendar)
            let (sum, overflow) = result[key, default: 0].addingReportingOverflow(tokens)
            guard !overflow else { return nil }
            result[key] = sum
        }
        return result
    }

    private static func sum(
        _ daily: [String: Int],
        endingAt now: Date,
        days: Int,
        calendar: Calendar) -> Int?
    {
        var total = 0
        var found = false
        let end = calendar.startOfDay(for: now)
        for offset in 0 ..< max(1, days) {
            guard let date = calendar.date(byAdding: .day, value: -offset, to: end),
                  let value = daily[self.dayKey(for: date, calendar: calendar)]
            else {
                continue
            }
            let (sum, overflow) = total.addingReportingOverflow(value)
            guard !overflow else { return nil }
            total = sum
            found = true
        }
        return found ? total : nil
    }

    private static func parseDay(_ value: String, calendar: Calendar) -> Date? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count > 10 {
            let formatter = ISO8601DateFormatter()
            if let date = formatter.date(from: trimmed) {
                return date
            }
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = formatter.date(from: trimmed) {
                return date
            }
        }

        let parts = trimmed.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    static func dayKey(for date: Date, calendar: Calendar) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            components.year ?? 1970,
            components.month ?? 1,
            components.day ?? 1)
    }
}

private struct RateLimitsEnvelope: Decodable {
    let rateLimits: RateLimits

    private enum CodingKeys: String, CodingKey {
        case rateLimits
        case rateLimitsSnake = "rate_limits"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let value = try container.decodeIfPresent(RateLimits.self, forKey: .rateLimits) {
            self.rateLimits = value
        } else {
            self.rateLimits = try container.decode(RateLimits.self, forKey: .rateLimitsSnake)
        }
    }
}

private struct RateLimits: Decodable {
    let primary: RateLimitWindow?
    let secondary: RateLimitWindow?
    let credits: CreditsSnapshot?

    private enum CodingKeys: String, CodingKey {
        case primary
        case secondary
        case credits
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.primary = try container.decodeIfPresent(RateLimitWindow.self, forKey: .primary)
        self.secondary = try container.decodeIfPresent(RateLimitWindow.self, forKey: .secondary)
        self.credits = try container.decodeIfPresent(CreditsSnapshot.self, forKey: .credits)
    }
}

private struct RateLimitWindow: Decodable {
    let usedPercent: Double
    let windowDurationMins: Int?
    let resetsAt: Int?

    private enum CodingKeys: String, CodingKey {
        case usedPercent
        case usedPercentSnake = "used_percent"
        case windowDurationMins
        case windowDurationMinsSnake = "window_duration_mins"
        case resetsAt
        case resetsAtSnake = "resets_at"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard let usedPercent = Self.double(container, keys: [.usedPercent, .usedPercentSnake]) else {
            throw DecodingError.dataCorruptedError(
                forKey: .usedPercent,
                in: container,
                debugDescription: "Missing Codex usage percentage")
        }
        guard usedPercent.isFinite else {
            throw DecodingError.dataCorruptedError(
                forKey: .usedPercent,
                in: container,
                debugDescription: "Codex usage percentage must be finite")
        }
        self.usedPercent = usedPercent
        self.windowDurationMins = Self.integer(
            container,
            keys: [.windowDurationMins, .windowDurationMinsSnake])
        self.resetsAt = Self.integer(container, keys: [.resetsAt, .resetsAtSnake])
    }

    private static func double(
        _ container: KeyedDecodingContainer<CodingKeys>,
        keys: [CodingKeys]) -> Double?
    {
        for key in keys {
            if let value = try? container.decodeIfPresent(Double.self, forKey: key), value.isFinite {
                return value
            }
            if let value = try? container.decodeIfPresent(Int.self, forKey: key) {
                return Double(value)
            }
            if let value = try? container.decodeIfPresent(String.self, forKey: key),
               let parsed = Double(value), parsed.isFinite
            {
                return parsed
            }
        }
        return nil
    }

    private static func integer(
        _ container: KeyedDecodingContainer<CodingKeys>,
        keys: [CodingKeys]) -> Int?
    {
        for key in keys {
            if let value = try? container.decodeIfPresent(Int.self, forKey: key) {
                return value
            }
            if let value = try? container.decodeIfPresent(Double.self, forKey: key),
               value.isFinite,
               value >= Double(Int.min),
               value <= Double(Int.max)
            {
                return Int(value)
            }
            if let value = try? container.decodeIfPresent(String.self, forKey: key),
               let parsed = Int(value)
            {
                return parsed
            }
        }
        return nil
    }
}

private struct CreditsSnapshot: Decodable {
    let unlimited: Bool?
    let balance: String?
}

private struct AccountTokenUsage: Decodable {
    struct Summary: Decodable {
        let lifetimeTokens: Int64?

        private enum CodingKeys: String, CodingKey {
            case lifetimeTokens
            case lifetimeTokensSnake = "lifetime_tokens"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.lifetimeTokens =
                try container.decodeIfPresent(Int64.self, forKey: .lifetimeTokens)
                    ?? container.decodeIfPresent(Int64.self, forKey: .lifetimeTokensSnake)
        }
    }

    struct DailyBucket: Decodable {
        let startDate: String
        let tokens: Int64
    }

    let summary: Summary?
    let dailyUsageBuckets: [DailyBucket]?

    private enum CodingKeys: String, CodingKey {
        case summary
        case dailyUsageBuckets
        case dailyUsageBucketsSnake = "daily_usage_buckets"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.summary = try container.decodeIfPresent(Summary.self, forKey: .summary)
        self.dailyUsageBuckets =
            try container.decodeIfPresent([DailyBucket].self, forKey: .dailyUsageBuckets)
                ?? container.decodeIfPresent([DailyBucket].self, forKey: .dailyUsageBucketsSnake)
    }
}
