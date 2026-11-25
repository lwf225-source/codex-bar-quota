import AppKit
import SwiftUI
import Testing
@testable import CodexBarCore
@testable import CodexBarWidget

struct CodexBarWidgetLayoutTests {
    @Test(arguments: ["weekly", "dual", "missing", "stale", "antigravity"])
    @MainActor
    func 中号组件不同数据状态均不溢出(_ scenario: String) throws {
        let now = Date(timeIntervalSince1970: 1_795_276_800)
        let missing = scenario == "missing"
        let snapshot = try CodexSnapshot(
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
            antigravity: scenario == "antigravity" ? CodexSnapshot.AntigravityUsage(
                groups: AntigravityQuotaClient.decodeGroups(AntigravityQuotaClientTests.summary),
                updatedAt: now, issue: nil) : nil)
        let host = NSHostingView(rootView: CodexBarWidgetContentView(snapshot: snapshot, now: now)
            .frame(width: 342, alignment: .topLeading))
        host.layoutSubtreeIfNeeded()
        let height = host.fittingSize.height
        #expect(height <= 164, "组件需要 \(height) 点高度")

        if let directory = ProcessInfo.processInfo.environment["CODEXBAR_PREVIEW_DIR"] {
            for dark in [false, true] {
                let renderer = ImageRenderer(content: CodexBarWidgetContentView(snapshot: snapshot, now: now)
                    .frame(width: 342, height: 164)
                    .background(dark ? Color(white: 0.10) : Color(white: 0.96))
                    .environment(\.colorScheme, dark ? .dark : .light))
                renderer.scale = 2
                let cgImage = try #require(renderer.cgImage)
                let data = try #require(NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:]))
                let folder = URL(fileURLWithPath: directory, isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try data.write(to: folder.appendingPathComponent("\(scenario)-\(dark ? "dark" : "light").png"))
            }
        }
    }
}
