import AppKit
import SwiftUI
import Testing
import WidgetKit
@testable import CodexBarCore
@testable import CodexBarWidget

struct CodexBarWidgetLayoutTests {
    @Test(arguments: ["weekly", "dual", "missing", "stale", "antigravity", "quota-failed", "quota-stale"], [329, 342])
    @MainActor
    func 中号组件不同数据状态均不溢出(_ scenario: String, width: CGFloat) throws {
        try self.checkLayout(scenario, width: width, family: .systemMedium, maxHeight: 164)
    }

    @Test(arguments: [
        "weekly", "dual", "missing", "stale", "antigravity", "quota-failed", "quota-stale", "no-local-tokens",
        "empty", "partial-windows", "quota-failed-no-local-tokens", "quota-boundaries",
    ], [329, 342])
    @MainActor
    func 大号组件不同数据状态均不溢出(_ scenario: String, width: CGFloat) throws {
        try self.checkLayout(scenario, width: width, family: .systemLarge, maxHeight: 342)
    }

    private func snapshot(for scenario: String, now: Date) throws -> CodexSnapshot? {
        guard scenario != "empty" else { return nil }
        let missing = scenario == "missing"
        var snapshot = CodexSnapshot(
            session: ["dual", "antigravity"].contains(scenario) ? CodexSnapshot.QuotaWindow(
                usedPercent: 27, windowMinutes: 300, resetsAt: now.addingTimeInterval(7200)) : nil,
            weekly: missing ? nil : CodexSnapshot.QuotaWindow(
                usedPercent: 54, windowMinutes: 10080, resetsAt: now.addingTimeInterval(6 * 86400)),
            creditsRemaining: nil,
            availableResetCount: missing ? nil : 3,
            tokens: CodexSnapshot.TokenTotals(
                today: missing || scenario == "weekly" ? nil : 57_348_123,
                last7Days: missing ? nil : 2_855_115_991,
                last30Days: missing ? nil : 8_536_240_361,
                lifetime: missing ? nil : 38_651_032_075,
                source: missing ? .unavailable : .account),
            updatedAt: now,
            codexState: CodexSnapshot.SourceState(
                status: scenario == "stale" ? .stale : .available,
                origin: .codexAppServer, lastSuccessAt: now, lastAttemptAt: now),
            antigravity: nil)
        if [
            "antigravity",
            "quota-failed",
            "quota-stale",
            "no-local-tokens",
            "partial-windows",
            "quota-failed-no-local-tokens",
            "quota-boundaries",
        ].contains(scenario) {
            snapshot = CodexBarTimelineProvider.previewSnapshot(at: now)
            let usage = try #require(snapshot.antigravity)
            if scenario.hasPrefix("quota-failed") {
                snapshot.antigravity = .init(
                    groups: [], updatedAt: nil, issue: "额度刷新超时",
                    tokens: scenario == "quota-failed" ? usage.tokens : nil)
            } else if scenario == "quota-stale" {
                snapshot.antigravity = .init(
                    groups: usage.groups,
                    updatedAt: now.addingTimeInterval(-900),
                    issue: nil,
                    tokens: usage.tokens)
            } else if scenario == "no-local-tokens" {
                snapshot.antigravity = .init(
                    groups: usage.groups, updatedAt: now, issue: nil,
                    tokens: .init(today: nil, last7Days: nil, last30Days: nil, source: .unavailable))
            } else if scenario == "quota-boundaries" {
                func window(used: Double) -> CodexSnapshot.QuotaWindow {
                    .init(usedPercent: used, windowMinutes: nil, resetsAt: now.addingTimeInterval(8220))
                }
                snapshot.antigravity = .init(groups: [
                    .init(name: "gPt", weekly: window(used: 85), session: window(used: 100)),
                    .init(name: "GEMINI", weekly: window(used: 50), session: window(used: 99.9)),
                ], updatedAt: now, issue: nil, tokens: usage.tokens)
            } else if scenario == "partial-windows" {
                snapshot.antigravity = .init(groups: [
                    .init(name: "Gemini", weekly: nil, session: .init(
                        usedPercent: 0, windowMinutes: 300, resetsAt: nil)),
                    .init(name: "Claude / GPT", weekly: .init(
                        usedPercent: 21, windowMinutes: 10080, resetsAt: now.addingTimeInterval(-60)), session: nil),
                ], updatedAt: now, issue: nil, tokens: usage.tokens)
            }
        }
        return snapshot
    }

    @MainActor
    private func checkLayout(
        _ scenario: String, width: CGFloat, family: WidgetFamily, maxHeight: CGFloat) throws
    {
        let now = Date(timeIntervalSince1970: 1_795_276_800)
        let snapshot = try self.snapshot(for: scenario, now: now)
        let content = Group {
            if let snapshot {
                CodexBarWidgetContentView(snapshot: snapshot, now: now, family: family)
            } else {
                CodexBarEmptyWidgetView(family: family)
            }
        }
        let host = NSHostingView(rootView: content.frame(width: width, alignment: .topLeading))
        host.layoutSubtreeIfNeeded()
        let height = host.fittingSize.height
        #expect(height <= maxHeight, "组件需要 \(height) 点高度")

        if let directory = ProcessInfo.processInfo.environment["CODEXBAR_PREVIEW_DIR"] {
            print("组件布局 \(family == .systemLarge ? "大号" : "中号") \(scenario) \(Int(width)) 点宽，内容高 \(height) 点")
            let prefix = family == .systemLarge ? "large-" : ""
            for dark in [false, true] {
                let renderer = ImageRenderer(content: content
                    .frame(width: width, height: maxHeight)
                    .background(dark ? Color(white: 0.10) : Color(white: 0.96))
                    .environment(\.colorScheme, dark ? .dark : .light))
                renderer.scale = 2
                let cgImage = try #require(renderer.cgImage)
                #expect(cgImage.width == Int(width * 2))
                #expect(cgImage.height == Int(maxHeight * 2))
                let data = try #require(NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:]))
                let folder = URL(fileURLWithPath: directory, isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try data
                    .write(to: folder
                        .appendingPathComponent("\(prefix)\(scenario)-\(Int(width))-\(dark ? "dark" : "light").png"))
            }
        }
    }
}

extension CodexBarWidgetLayoutTests {
    @Test
    func 时间线逐分钟且合并窗口重置时刻() {
        let now = Date(timeIntervalSince1970: 2000)
        let empty = CodexBarTimelineProvider.timelineEntries(snapshot: nil, now: now)
        #expect(empty.map(\.date) == [now])
        #expect(empty.first?.snapshot == nil)
        func window(_ offset: Double) -> CodexSnapshot.QuotaWindow {
            .init(usedPercent: 9, windowMinutes: nil, resetsAt: now.addingTimeInterval(offset))
        }
        let snapshot = CodexSnapshot(
            session: window(5), weekly: window(60), creditsRemaining: nil,
            tokens: .init(today: nil, last7Days: nil, last30Days: nil, source: .unavailable), updatedAt: now,
            antigravity: .init(groups: [
                .init(name: "Gemini", weekly: window(899.5), session: window(5)),
                .init(name: "Claude/GPT", weekly: window(901), session: window(900)),
                .init(name: "其他", weekly: window(-5), session: window(0)),
            ], updatedAt: now, issue: nil))
        let entries = CodexBarTimelineProvider.timelineEntries(snapshot: snapshot, now: now)
        let offsets = (0 ... 15).map { Double($0 * 60) } + [5, 899.5]
        #expect(entries.map { $0.date.timeIntervalSince(now) } == offsets.sorted())
        #expect(entries.allSatisfy { $0.snapshot == snapshot })
        #expect(CodexWidgetConfiguration.timelineRefreshInterval == 300)
    }
}
