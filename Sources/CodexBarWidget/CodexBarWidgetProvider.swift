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
        let entry = CodexBarWidgetEntry(date: now, snapshot: CodexSnapshotStore.load())
        let nextRefresh = now.addingTimeInterval(CodexWidgetConfiguration.timelineRefreshInterval)
        completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
    }

    static let previewSnapshot = CodexSnapshot(
        session: CodexSnapshot.QuotaWindow(
            usedPercent: 28,
            windowMinutes: 300,
            resetsAt: Date().addingTimeInterval(2 * 3600)),
        weekly: CodexSnapshot.QuotaWindow(
            usedPercent: 33,
            windowMinutes: 10080,
            resetsAt: Date().addingTimeInterval(4 * 86400)),
        creditsRemaining: nil,
        availableResetCount: nil,
        tokens: CodexSnapshot.TokenTotals(
            today: 57_000_000,
            last7Days: 570_000_000,
            last30Days: 6_300_000_000,
            lifetime: 10_960_000_000,
            source: .account),
        updatedAt: Date().addingTimeInterval(-57))
}
