import WidgetKit
#if canImport(CodexBarCore)
    import CodexBarCore
#endif

struct CodexBarWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: CodexSnapshot?
}

struct CodexBarTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> CodexBarWidgetEntry {
        _ = context
        return CodexBarWidgetEntry(date: Date(), snapshot: Self.previewSnapshot)
    }

    func getSnapshot(
        in context: Context,
        completion: @escaping (CodexBarWidgetEntry) -> Void)
    {
        let snapshot = context.isPreview ? Self.previewSnapshot : CodexSnapshotStore.load()
        completion(CodexBarWidgetEntry(date: Date(), snapshot: snapshot))
    }

    func getTimeline(
        in context: Context,
        completion: @escaping (Timeline<CodexBarWidgetEntry>) -> Void)
    {
        _ = context
        let now = Date()
        let entries = Self.timelineEntries(snapshot: CodexSnapshotStore.load(), now: now)
        let nextRefresh = now.addingTimeInterval(CodexWidgetConfiguration.timelineRefreshInterval)
        completion(Timeline(entries: entries, policy: .after(nextRefresh)))
    }

    static func timelineEntries(snapshot: CodexSnapshot?, now: Date) -> [CodexBarWidgetEntry] {
        guard let snapshot else { return [CodexBarWidgetEntry(date: now, snapshot: nil)] }
        let end = now.addingTimeInterval(15 * 60)
        var dates = Set((0 ... 15).map { now.addingTimeInterval(Double($0 * 60)) })
        let windows = [snapshot.session, snapshot.weekly] + (snapshot.antigravity?.groups ?? [])
            .flatMap { [$0.session, $0.weekly] }
        for reset in windows.compactMap({ $0?.resetsAt }) where reset > now && reset <= end {
            dates.insert(reset)
        }
        return dates.sorted().map { CodexBarWidgetEntry(date: $0, snapshot: snapshot) }
    }

    static var previewSnapshot: CodexSnapshot {
        self.previewSnapshot(at: Date())
    }

    static func previewSnapshot(at now: Date) -> CodexSnapshot {
        let session = CodexSnapshot.QuotaWindow(
            usedPercent: 9, windowMinutes: 300, resetsAt: now.addingTimeInterval(3 * 3600 + 14 * 60))
        let week = CodexSnapshot.QuotaWindow(
            usedPercent: 21, windowMinutes: 10080, resetsAt: now.addingTimeInterval(5 * 86400 + 16 * 3600))
        return CodexSnapshot(
            session: session,
            weekly: .init(
                usedPercent: 20,
                windowMinutes: 10080,
                resetsAt: now.addingTimeInterval(4 * 86400 + 12 * 3600)),
            creditsRemaining: nil,
            tokens: .init(
                today: 57_000_000,
                last7Days: 570_000_000,
                last30Days: 6_300_000_000,
                lifetime: 10_960_000_000,
                source: .account),
            updatedAt: now,
            antigravity: .init(groups: [
                .init(name: "Gemini", weekly: week, session: session),
                .init(name: "Claude / GPT", weekly: week, session: session),
            ], updatedAt: now, issue: nil, tokens: .init(
                today: 980_000, last7Days: 6_870_000, last30Days: 150_930_000, lifetime: 389_510_000,
                source: .localLogs)))
    }
}
