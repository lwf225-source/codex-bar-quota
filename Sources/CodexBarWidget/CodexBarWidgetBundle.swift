import SwiftUI
import WidgetKit
#if canImport(CodexBarCore)
    import CodexBarCore
#endif

@main
struct CodexBarWidgetBundle: WidgetBundle {
    var body: some Widget {
        CodexBarUsageWidget()
    }
}

struct CodexBarUsageWidget: Widget {
    static let kind = CodexWidgetConfiguration.kind

    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: Self.kind,
            provider: CodexBarTimelineProvider())
        { entry in
            CodexBarUsageWidgetView(entry: entry)
        }
        .configurationDisplayName("Codex 额度")
        .description("显示 Codex 剩余额度、重置时间及今日、近7天、近30天和累计 Token 用量。")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}
