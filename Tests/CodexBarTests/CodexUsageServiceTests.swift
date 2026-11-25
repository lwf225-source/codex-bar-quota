import Foundation
import Testing
@testable import CodexBarCore

struct CodexUsageServiceTests {
    @Test
    func 账户缺今日桶时只用本机补今日并重算窗口() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 7, day: 23, hour: 12)))
        let todayKey = CodexUsageService.dayKey(for: now, calendar: calendar)
        let service = CodexUsageService(
            fetchPayload: {
                CodexAppServerPayload(
                    rateLimits: Data(Self.rateLimitsJSON.utf8),
                    tokenUsage: Data(Self.tokenUsageWithoutTodayJSON.utf8))
            },
            scanLocalTokens: { _, historyDays in
                #expect(historyDays == 1)
                return [todayKey: 30]
            },
            fetchAvailableResetCount: {
                3
            })

        let snapshot = try await service.fetch(now: now, calendar: calendar)

        #expect(snapshot.weekly?.remainingPercent == 33)
        #expect(snapshot.session?.remainingPercent == 72)
        #expect(snapshot.creditsRemaining == 0)
        #expect(snapshot.tokens.today == 30)
        #expect(snapshot.tokens.last7Days == 100)
        #expect(snapshot.tokens.last30Days == 120)
        #expect(snapshot.tokens.lifetime == 10_960_000_000)
        #expect(snapshot.tokens.source == .accountWithLocalToday)
        #expect(snapshot.availableResetCount == 3)
    }

    @Test("账户无历史时使用本机三段汇总")
    func usesLocalTotalsWhenAccountHistoryIsMissing() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 7, day: 23, hour: 12)))
        let today = CodexUsageService.dayKey(for: now, calendar: calendar)
        let yesterdayDate = try #require(calendar.date(byAdding: .day, value: -1, to: now))
        let yesterday = CodexUsageService.dayKey(for: yesterdayDate, calendar: calendar)
        let service = CodexUsageService(
            fetchPayload: {
                CodexAppServerPayload(rateLimits: Data(Self.rateLimitsJSON.utf8), tokenUsage: nil)
            },
            scanLocalTokens: { _, historyDays in
                #expect(historyDays == 30)
                return [today: 40, yesterday: 60]
            })

        let snapshot = try await service.fetch(now: now, calendar: calendar)

        #expect(snapshot.tokens.today == 40)
        #expect(snapshot.tokens.last7Days == 100)
        #expect(snapshot.tokens.last30Days == 100)
        #expect(snapshot.tokens.lifetime == nil)
        #expect(snapshot.tokens.source == .localEstimate)
        #expect(snapshot.availableResetCount == nil)
    }

    @Test("UTC 时间戳账户桶按本地自然日归类")
    func utcTimestampBucketUsesLocalCalendarDay() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 7, day: 23, hour: 12)))
        let service = CodexUsageService(
            fetchPayload: {
                CodexAppServerPayload(
                    rateLimits: Data(Self.rateLimitsJSON.utf8),
                    tokenUsage: Data("""
                    {
                      "summary": {"lifetimeTokens": 1000},
                      "dailyUsageBuckets": [
                        {"startDate": "2026-07-22T16:00:00Z", "tokens": 90}
                      ]
                    }
                    """.utf8))
            },
            scanLocalTokens: { _, _ in
                Issue.record("账户已提供本地今天的桶，不应扫描本机记录")
                return [:]
            })

        let snapshot = try await service.fetch(now: now, calendar: calendar)

        #expect(snapshot.tokens.today == 90)
        #expect(snapshot.tokens.last7Days == 90)
        #expect(snapshot.tokens.source == .account)
    }

    @Test
    func 单个七天主额度仍按周额度展示() async throws {
        let service = CodexUsageService(
            fetchPayload: {
                CodexAppServerPayload(
                    rateLimits: Data(Self.weeklyOnlyRateLimitsJSON.utf8),
                    tokenUsage: nil)
            },
            scanLocalTokens: { _, _ in [:] })

        let snapshot = try await service.fetch()

        #expect(snapshot.session == nil)
        #expect(snapshot.weekly?.remainingPercent == 9)
        #expect(snapshot.weekly?.windowMinutes == 10080)
    }

    @Test
    func 畸形额度窗口不会覆盖可信快照() async {
        let service = CodexUsageService(
            fetchPayload: {
                CodexAppServerPayload(
                    rateLimits: Data(#"{"rateLimits":{"primary":{"usedPercent":"broken"}}}"#.utf8),
                    tokenUsage: nil)
            },
            scanLocalTokens: { _, _ in [:] })

        await #expect(throws: DecodingError.self) {
            _ = try await service.fetch()
        }

        let nonFinite = CodexUsageService(
            fetchPayload: {
                CodexAppServerPayload(
                    rateLimits: Data(#"{"rateLimits":{"primary":{"usedPercent":"NaN"}}}"#.utf8),
                    tokenUsage: nil)
            },
            scanLocalTokens: { _, _ in [:] })

        await #expect(throws: DecodingError.self) {
            _ = try await nonFinite.fetch()
        }
    }

    @Test
    func 极端Token数据不会触发整数溢出() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 7, day: 23)))
        let today = CodexUsageService.dayKey(for: now, calendar: calendar)
        let yesterdayDate = try #require(calendar.date(byAdding: .day, value: -1, to: now))
        let yesterday = CodexUsageService.dayKey(for: yesterdayDate, calendar: calendar)
        let service = CodexUsageService(
            fetchPayload: {
                CodexAppServerPayload(
                    rateLimits: Data(Self.rateLimitsJSON.utf8),
                    tokenUsage: Data("""
                    {
                      "dailyUsageBuckets": [
                        {"startDate": "2026-07-23", "tokens": \(Int64.max)},
                        {"startDate": "2026-07-23", "tokens": 1}
                      ]
                    }
                    """.utf8))
            },
            scanLocalTokens: { _, _ in [today: Int.max, yesterday: 1] })

        let snapshot = try await service.fetch(now: now, calendar: calendar)

        #expect(snapshot.tokens.source == .localEstimate)
        #expect(snapshot.tokens.today == Int.max)
        #expect(snapshot.tokens.last7Days == nil)
        #expect(snapshot.tokens.last30Days == nil)
    }

    private static let rateLimitsJSON = """
    {
      "rateLimits": {
        "primary": {
          "usedPercent": 28,
          "windowDurationMins": 300,
          "resetsAt": 1776216359
        },
        "secondary": {
          "usedPercent": 67,
          "windowDurationMins": 10080,
          "resetsAt": 1776395384
        },
        "credits": {
          "hasCredits": false,
          "unlimited": false,
          "balance": "0"
        }
      }
    }
    """

    private static let tokenUsageWithoutTodayJSON = """
    {
      "summary": {
        "lifetimeTokens": 10960000000
      },
      "dailyUsageBuckets": [
        {"startDate": "2026-07-22", "tokens": 70},
        {"startDate": "2026-07-15", "tokens": 20}
      ]
    }
    """

    private static let weeklyOnlyRateLimitsJSON = """
    {
      "rateLimits": {
        "primary": {
          "usedPercent": 91,
          "windowDurationMins": 10080,
          "resetsAt": 1785258149
        },
        "secondary": null,
        "credits": {
          "hasCredits": false,
          "unlimited": false,
          "balance": "0"
        }
      }
    }
    """
}
