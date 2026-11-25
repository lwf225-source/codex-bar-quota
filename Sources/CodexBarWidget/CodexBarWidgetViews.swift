import SwiftUI
import WidgetKit
#if canImport(CodexBarCore)
    import CodexBarCore
#endif

struct CodexBarUsageWidgetView: View {
    let entry: CodexBarWidgetEntry

    var body: some View {
        Group {
            if let snapshot = self.entry.snapshot {
                CodexBarWidgetContentView(snapshot: snapshot, now: self.entry.date)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("打开 Codex 额度").font(WidgetStyle.title)
                    Text("首次刷新后显示剩余额度与 Token 用量。")
                        .font(WidgetStyle.label).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .padding(WidgetStyle.horizontalInset)
            }
        }
        .containerBackground(.fill.tertiary, for: .widget)
    }
}

struct CodexBarWidgetContentView: View {
    let snapshot: CodexSnapshot
    var now = Date()

    private var primaryQuota: CodexSnapshot.QuotaWindow? {
        self.snapshot.weekly ?? self.snapshot.session
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeading(name: "Codex", status: CodexDisplayFormat.sourceStatus(
                self.snapshot.codexState, fallbackDate: self.snapshot.updatedAt, now: self.now))

            WidgetColumns {
                Text(CodexDisplayFormat.precisePercent(self.primaryQuota?.remainingPercent))
                    .font(WidgetStyle.quota).monospacedDigit()
                VStack(alignment: .leading, spacing: WidgetStyle.tight) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(self.snapshot.weekly == nil ? "本次剩余" : "本周剩余")
                        Spacer(minLength: WidgetStyle.tight)
                        Text(CodexDisplayFormat.resetTime(self.primaryQuota?.resetsAt))
                    }
                    .font(WidgetStyle.caption).foregroundStyle(.secondary)
                    QuotaProgressBar(remainingPercent: self.primaryQuota?.remainingPercent)
                }
            }
            .padding(.top, WidgetStyle.tight)

            WidgetColumns {
                TokenMetric(title: "今日 Token", value: self.snapshot.tokens.today)
                TokenMetric(title: "近7天", value: self.snapshot.tokens.last7Days)
                TokenMetric(title: "近30天", value: self.snapshot.tokens.last30Days)
                TokenMetric(title: "累计", value: self.snapshot.tokens.lifetime)
            }
            .padding(.top, WidgetStyle.gap)

            if let usage = self.snapshot.antigravity {
                Rectangle().fill(.primary.opacity(0.12)).frame(height: 1)
                    .padding(.vertical, WidgetStyle.gap)
                AntigravityWidgetSection(usage: usage, now: self.now)
            }
        }
        .lineLimit(1)
        .padding(.horizontal, WidgetStyle.horizontalInset)
        .padding(.vertical, WidgetStyle.verticalInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct SectionHeading: View {
    let name: String
    let status: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(self.name).font(WidgetStyle.title)
            Spacer(minLength: WidgetStyle.tight)
            Text(self.status).font(WidgetStyle.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct AntigravityWidgetSection: View {
    let usage: CodexSnapshot.AntigravityUsage
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: WidgetStyle.tight) {
            SectionHeading(name: "Antigravity", status: self.usage.issue ?? CodexDisplayFormat.sourceStatus(
                nil, fallbackDate: self.usage.updatedAt, now: self.now))
            if self.usage.issue == nil, CodexDisplayFormat.isCurrent(
                nil,
                fallbackDate: self.usage.updatedAt,
                now: self.now)
            {
                WidgetColumns {
                    Text("模型")
                    Text("5 小时剩余")
                    Text("每周剩余")
                }
                .font(WidgetStyle.caption).foregroundStyle(.secondary)
                ForEach(Array(self.usage.groups.prefix(2).enumerated()), id: \.offset) { _, group in
                    WidgetColumns {
                        Text(group.name).font(WidgetStyle.label)
                        self.reading(group.session)
                        self.reading(group.weekly)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func reading(_ window: CodexSnapshot.QuotaWindow?) -> some View {
        Text(CodexDisplayFormat.precisePercent(window?.remainingPercent))
            .font(WidgetStyle.metric).monospacedDigit()
    }
}

/// Quota summary: 1 + 3 tracks. Token totals: four single tracks. Model table: 2 + 1 + 1.
private struct WidgetColumns: Layout {
    private func cellWidth(_ width: CGFloat, count: Int, index: Int) -> CGFloat {
        let track = max(0, (width - 3 * WidgetStyle.gutter) / 4)
        if count == 2, index == 1 { return 3 * track + 2 * WidgetStyle.gutter }
        return count == 3 && index == 0 ? 2 * track + WidgetStyle.gutter : track
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions().width
        let height = subviews.enumerated().map { index, view in
            view.sizeThatFits(ProposedViewSize(
                width: self.cellWidth(width, count: subviews.count, index: index),
                height: nil)).height
        }.max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (index, view) in subviews.enumerated() {
            let width = self.cellWidth(bounds.width, count: subviews.count, index: index)
            view.place(
                at: CGPoint(x: x, y: bounds.midY),
                anchor: .leading,
                proposal: ProposedViewSize(width: width, height: nil))
            x += width + WidgetStyle.gutter
        }
    }
}

private struct QuotaProgressBar: View {
    let remainingPercent: Double?

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.14))
                Capsule().fill(WidgetStyle.accent)
                    .frame(width: geometry.size.width * min(1, max(0, (self.remainingPercent ?? 0) / 100)))
            }
        }
        .frame(height: 4)
        .accessibilityLabel("剩余额度")
        .accessibilityValue(CodexDisplayFormat.precisePercent(self.remainingPercent))
    }
}

private struct TokenMetric: View {
    let title: String
    let value: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: WidgetStyle.tight) {
            Text(self.title).font(WidgetStyle.caption).foregroundStyle(.secondary)
            Text(CodexDisplayFormat.detailedTokenCount(self.value))
                .font(WidgetStyle.metric).monospacedDigit()
                .minimumScaleFactor(0.8)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(self.title)
        .accessibilityValue(CodexDisplayFormat.exactTokenCount(self.value))
    }
}

private enum WidgetStyle {
    static let horizontalInset: CGFloat = 16
    static let verticalInset: CGFloat = 8
    static let tight: CGFloat = 2
    static let gap: CGFloat = 4
    static let gutter: CGFloat = 8
    static let accent = Color(red: 0.23, green: 0.65, blue: 0.69)
    static let title = Font.system(size: 12, weight: .semibold)
    static let label = Font.system(size: 11, weight: .medium)
    static let caption = Font.system(size: 9, weight: .regular)
    static let quota = Font.system(size: 22, weight: .semibold, design: .rounded)
    static let metric = Font.system(size: 12, weight: .semibold, design: .rounded)
}
