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
        .description("查看 Codex 和 Antigravity 的剩余额度、重置倒计时与 Token 用量。")
        .supportedFamilies([.systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}
