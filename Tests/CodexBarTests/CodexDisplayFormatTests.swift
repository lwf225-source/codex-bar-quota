import Foundation
import Testing
@testable import CodexBarCore

struct CodexDisplayFormatTests {
    @Test
    func 大号Token在各分档边界保留指定精度() {
        let cases: [(Int?, String)] = [
            (nil, "—"), (0, "0"), (9999, "9,999"), (10000, "1.00万"), (12345, "1.23万"),
            (999_999, "100.00万"), (1_000_000, "100.0万"), (52_144_000, "5214.4万"),
            (99_999_999, "10000.0万"), (100_000_000, "1.00亿"), (137_000_000, "1.37亿"),
            (9_999_999_999, "100.00亿"), (10_000_000_000, "100.0亿"), (53_700_000_000, "537.0亿"),
            (99_999_999_999, "1000.0亿"), (100_000_000_000, "1000亿"), (123_400_000_000, "1234亿"),
        ]
        for (value, expected) in cases {
            #expect(CodexDisplayFormat.compactWidgetTokenCount(value) == expected)
        }
    }

    @Test
    func 详细Token支持两位小数和完整整数() {
        #expect(CodexDisplayFormat.detailedTokenCount(2_855_115_991) == "28.55亿")
        #expect(CodexDisplayFormat.detailedTokenCount(12345) == "1.23万")
        #expect(CodexDisplayFormat.detailedTokenCount(11_240_011) == "1124.00万")
        #expect(CodexDisplayFormat.detailedTokenCount(nil) == "—")
        #expect(CodexDisplayFormat.exactTokenCount(2_855_115_991) == "2,855,115,991")
    }

    @Test
    func `Token 使用中文万亿单位`() {
        #expect(CodexDisplayFormat.tokenCount(9999) == "9,999")
        #expect(CodexDisplayFormat.tokenCount(10000) == "1万")
        #expect(CodexDisplayFormat.tokenCount(57_000_000) == "5700万")
        #expect(CodexDisplayFormat.tokenCount(570_000_000) == "5.7亿")
        #expect(CodexDisplayFormat.tokenCount(6_300_000_000) == "63亿")
        #expect(CodexDisplayFormat.tokenCount(nil) == "—")
    }

    @Test("百分比和剩余额度保持简洁")
    func formatsPercentageAndCredits() {
        #expect(CodexDisplayFormat.percent(33.4) == "33%")
        #expect(CodexDisplayFormat.percent(33.6) == "34%")
        #expect(CodexDisplayFormat.percent(100) == "100%")
        #expect(CodexDisplayFormat.precisePercent(99.4) == "99.4%")
        #expect(CodexDisplayFormat.precisePercent(100) == "100%")
        #expect(CodexDisplayFormat.credits(0) == "0")
        #expect(CodexDisplayFormat.credits(12.5) == "12.5")
        #expect(CodexDisplayFormat.resetCount(3) == "3 次")
        #expect(CodexDisplayFormat.resetCount(nil) == "—")
    }

    @Test
    func 菜单栏优先显示本周剩余额度并支持单次额度回退() {
        let tokens = CodexSnapshot.TokenTotals(
            today: nil,
            last7Days: nil,
            last30Days: nil,
            source: .account)
        let session = CodexSnapshot.QuotaWindow(
            usedPercent: 20,
            windowMinutes: 300,
            resetsAt: nil)
        let weekly = CodexSnapshot.QuotaWindow(
            usedPercent: 66.6,
            windowMinutes: 10080,
            resetsAt: nil)
        let weeklySnapshot = CodexSnapshot(
            session: session,
            weekly: weekly,
            creditsRemaining: nil,
            tokens: tokens,
            updatedAt: .distantPast)
        let sessionSnapshot = CodexSnapshot(
            session: session,
            weekly: nil,
            creditsRemaining: nil,
            tokens: tokens,
            updatedAt: .distantPast)

        #expect(CodexDisplayFormat.menuBarQuota(weeklySnapshot) == "33%")
        #expect(CodexDisplayFormat.menuBarQuota(sessionSnapshot) == "80%")
        #expect(CodexDisplayFormat.menuBarQuota(nil) == "—")
    }

    @Test
    func 菜单栏Gemini使用共享池且忽略过期读数() {
        let now = Date(timeIntervalSince1970: 1000)
        let weekly = CodexSnapshot.QuotaWindow(
            usedPercent: 26,
            windowMinutes: 10080,
            resetsAt: now.addingTimeInterval(60))
        let session = CodexSnapshot.QuotaWindow(
            usedPercent: 49,
            windowMinutes: 300,
            resetsAt: now.addingTimeInterval(120))
        let usage = CodexSnapshot.AntigravityUsage(
            groups: [
                .init(
                    name: "Gemini 4 Argon",
                    weekly: .init(usedPercent: 0, windowMinutes: 10080, resetsAt: nil),
                    session: nil),
                .init(name: "Gemini", weekly: weekly, session: session),
            ],
            updatedAt: now,
            issue: nil)

        let both = CodexDisplayFormat.menuBarGeminiWindows(usage, now: now)
        #expect(both.weekly == weekly)
        #expect(both.session == session)
        let weeklyExpired = CodexDisplayFormat.menuBarGeminiWindows(usage, now: now.addingTimeInterval(60))
        #expect(weeklyExpired.weekly == nil)
        #expect(weeklyExpired.session == session)
        let bothExpired = CodexDisplayFormat.menuBarGeminiWindows(usage, now: now.addingTimeInterval(120))
        #expect(bothExpired.weekly == nil)
        #expect(bothExpired.session == nil)
    }

    @Test
    func 更新时间使用明确的二十四小时制() throws {
        let timeZone = try #require(TimeZone(secondsFromGMT: 0))
        let date = Date(timeIntervalSince1970: 3660)

        #expect(CodexDisplayFormat.updateTime(date, timeZone: timeZone) == "更新于 01:01")
    }

    @Test
    func 数据状态区分新鲜跨日过期和未来时间() throws {
        let timeZone = try #require(TimeZone(secondsFromGMT: 0))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let now = try #require(calendar.date(from: DateComponents(
            year: 2026,
            month: 9,
            day: 5,
            hour: 12)))

        #expect(CodexDisplayFormat.dataStatus(
            now.addingTimeInterval(-5 * 60),
            now: now,
            calendar: calendar,
            timeZone: timeZone) == "更新于 11:55")
        #expect(CodexDisplayFormat.dataStatus(
            now.addingTimeInterval(-30 * 60),
            now: now,
            calendar: calendar,
            timeZone: timeZone) == "已过期 11:30")
        #expect(CodexDisplayFormat.dataStatus(
            now.addingTimeInterval(-24 * 3600),
            now: now,
            calendar: calendar,
            timeZone: timeZone) == "已过期 9/4 12:00")
        #expect(CodexDisplayFormat.dataStatus(
            now.addingTimeInterval(11 * 60),
            now: now,
            calendar: calendar,
            timeZone: timeZone) == "时间异常")
    }

    @Test
    func 持久化来源状态优先于时间推断() {
        let success = Date(timeIntervalSince1970: 1000)
        let now = Date(timeIntervalSince1970: 2000)
        let stale = CodexSnapshot.SourceState(
            status: .stale,
            origin: .codexAppServer,
            lastSuccessAt: success,
            lastAttemptAt: now,
            errorCode: .timedOut)
        let missing = CodexSnapshot.SourceState(
            status: .notConfigured,
            origin: nil,
            lastSuccessAt: nil,
            lastAttemptAt: now,
            errorCode: .notConfigured)

        #expect(CodexDisplayFormat.sourceStatus(stale, fallbackDate: nil, now: now).hasPrefix("已过期"))
        #expect(CodexDisplayFormat.sourceStatus(missing, fallbackDate: success, now: now) == "未配置")
    }

    @Test
    func 过期来源不再允许展示额度数值() {
        let now = Date(timeIntervalSince1970: 2000.0)
        let recent = now.addingTimeInterval(-60)
        let old = now.addingTimeInterval(-16 * 60)
        let available = CodexSnapshot.SourceState(
            status: .available,
            origin: .codexAppServer,
            lastSuccessAt: recent,
            lastAttemptAt: recent)
        let stale = CodexSnapshot.SourceState(
            status: .stale,
            origin: .codexAppServer,
            lastSuccessAt: recent,
            lastAttemptAt: now,
            errorCode: .serviceUnavailable)

        #expect(CodexDisplayFormat.isCurrent(available, fallbackDate: nil, now: now))
        #expect(!CodexDisplayFormat.isCurrent(available, fallbackDate: old, now: now.addingTimeInterval(16 * 60)))
        #expect(!CodexDisplayFormat.isCurrent(stale, fallbackDate: recent, now: now))
        #expect(!CodexDisplayFormat.isCurrent(nil, fallbackDate: old, now: now))
    }

    @Test
    func 重置时间包含日期和二十四小时制() throws {
        let timeZone = try #require(TimeZone(secondsFromGMT: 0))
        let date = Date(timeIntervalSince1970: 3660)
        let longestDate = Date(timeIntervalSince1970: 1_798_761_540)

        #expect(CodexDisplayFormat.resetTime(date, timeZone: timeZone) == "重置于 1月1日 01:01")
        #expect(CodexDisplayFormat.resetTime(longestDate, timeZone: timeZone) == "重置于 12月31日 23:59")
        #expect(CodexDisplayFormat.resetTime(nil, timeZone: timeZone) == "重置时间未知")
    }

    @Test
    func 紧凑重置时间当天只显示时分() throws {
        let timeZone = try #require(TimeZone(secondsFromGMT: 0))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let now = try #require(calendar.date(from: DateComponents(
            year: 2026,
            month: 1,
            day: 2,
            hour: 1)))
        let sameDayReset = try #require(calendar.date(from: DateComponents(
            year: 2026,
            month: 1,
            day: 2,
            hour: 20,
            minute: 13)))
        let laterReset = try #require(calendar.date(from: DateComponents(
            year: 2026,
            month: 1,
            day: 3,
            hour: 14,
            minute: 13)))

        #expect(CodexDisplayFormat.shortResetTime(
            sameDayReset,
            now: now,
            calendar: calendar,
            timeZone: timeZone) == "重置 20:13")
        #expect(CodexDisplayFormat.shortResetTime(
            laterReset,
            now: now,
            calendar: calendar,
            timeZone: timeZone) == "重置 1/3 14:13")
    }
}

extension CodexDisplayFormatTests {
    @Test
    func 倒计时边界() {
        let now = Date()
        #expect(CodexDisplayFormat.resetCountdown(nil, now: now) == nil)
        let cases: [(TimeInterval, String?)] = [
            (-1, nil), (0, nil), (0.1, "<1分"), (59.9, "<1分"), (60, "1分"), (2700, "45分"),
            (3599, "59分"), (3600, "1时"), (3659, "1时"), (11760, "3时16分"), (86399, "23时59分"),
            (86400, "1天"), (89999, "1天"), (388_800, "4天12时"), (489_600, "5天16时"),
        ]
        for (offset, expected) in cases {
            #expect(CodexDisplayFormat.resetCountdown(now.addingTimeInterval(offset), now: now) == expected)
        }
    }

    @Test
    func 大号倒计时边界() {
        let now = Date(timeIntervalSince1970: 0)
        #expect(CodexDisplayFormat.resetCountdown(nil, now: now, compact: false) == nil)
        let cases: [(TimeInterval, String?)] = [
            (-1, nil), (0, nil), (.infinity, nil), (0.1, "<1分"), (59.9, "<1分"), (60, "1分"),
            (3599, "59分"), (3600, "1小时"), (10739, "2小时58分"), (10800, "3小时"),
            (86399, "23小时59分"), (86400, "1天"), (89999, "1天"), (90000, "1天1小时"),
            (489_600, "5天16小时"),
        ]
        for (offset, expected) in cases {
            #expect(CodexDisplayFormat
                .resetCountdown(now.addingTimeInterval(offset), now: now, compact: false) == expected)
        }
    }

    @Test
    func 紧凑时刻按指定时区处理跨年零点() throws {
        let now = try Date.ISO8601FormatStyle().parse("2026-12-31T15:00:00Z")
        let reset = now.addingTimeInterval(3600)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        let east = try #require(TimeZone(secondsFromGMT: 8 * 3600))
        #expect(CodexDisplayFormat.compactResetMoment(reset, now: now, calendar: utc, timeZone: east) == "1/1 00:00")
        #expect(CodexDisplayFormat
            .compactResetMoment(reset, now: now, calendar: utc, timeZone: utc.timeZone) == "16:00")
    }
}
