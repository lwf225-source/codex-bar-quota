import SwiftUI
import WidgetKit
#if canImport(CodexBarCore)
    import CodexBarCore
#endif

struct CodexBarUsageWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: CodexBarWidgetEntry

    var body: some View {
        Group {
            if let snapshot = self.entry.snapshot {
                CodexBarWidgetContentView(snapshot: snapshot, now: self.entry.date, family: self.family)
            } else {
                CodexBarEmptyWidgetView(family: self.family)
            }
        }
        .containerBackground(.fill.tertiary, for: .widget)
    }
}

struct CodexBarEmptyWidgetView: View {
    let family: WidgetFamily

    var body: some View {
        if self.family == .systemLarge {
            LargeEmptyWidgetView()
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("打开 Codex 额度")
                    .font(WidgetStyle.title)
                Text("首次刷新后显示剩余额度与 Token 用量。")
                    .font(WidgetStyle.label).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(WidgetStyle.horizontalInset)
        }
    }
}

struct CodexBarWidgetContentView: View {
    let snapshot: CodexSnapshot
    var now = Date()
    var family: WidgetFamily = .systemMedium

    var body: some View {
        if self.family == .systemLarge {
            LargeWidgetContentView(snapshot: self.snapshot, now: self.now)
        } else {
            MediumWidgetContentView(snapshot: self.snapshot, now: self.now)
        }
    }
}

private struct MediumWidgetContentView: View {
    let snapshot: CodexSnapshot
    let now: Date

    private var primaryQuota: CodexSnapshot.QuotaWindow? {
        self.snapshot.weekly ?? self.snapshot.session
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeading(name: "Codex", status: CodexDisplayFormat.sourceStatus(
                self.snapshot.codexState, fallbackDate: self.snapshot.updatedAt, now: self.now))

            WidgetColumns(gutter: WidgetStyle.gutter) {
                Text(CodexDisplayFormat.precisePercent(self.primaryQuota?.remainingPercent))
                    .font(WidgetStyle.quota).monospacedDigit()
                VStack(alignment: .leading, spacing: WidgetStyle.tight) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(self.snapshot.weekly == nil ? "本次剩余" : "本周剩余")
                        Spacer(minLength: WidgetStyle.tight)
                        if let date = self.primaryQuota?.resetsAt,
                           let remaining = CodexDisplayFormat.resetCountdown(date, now: self.now, compact: true)
                        {
                            ResetCountdown(
                                remaining: remaining,
                                moment: CodexDisplayFormat.compactResetMoment(date, now: self.now))
                        } else {
                            Text(CodexDisplayFormat.resetTime(self.primaryQuota?.resetsAt))
                        }
                    }
                    .font(WidgetStyle.caption)
                    .foregroundStyle(.secondary)
                    QuotaProgressBar(
                        remainingPercent: self.primaryQuota?.remainingPercent,
                        height: 3.5)
                }
            }
            .padding(.top, WidgetStyle.tight)

            TokenRow(tokens: self.snapshot.tokens, lifetimeTitle: "累计")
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
            Text(self.status).font(WidgetStyle.caption)
                .foregroundStyle(.secondary)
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
                ForEach(Array(self.usage.groups.prefix(2).enumerated()), id: \.offset) { _, group in
                    WidgetColumns {
                        Text(group.name == "Claude / GPT" ? "Claude/GPT" : group.name)
                            .font(WidgetStyle.label).minimumScaleFactor(0.85)
                        self.reading(group.session, label: "5h")
                        self.reading(group.weekly, label: "周")
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            if let tokens = self.usage.tokens, tokens.source != .unavailable {
                TokenRow(tokens: tokens, lifetimeTitle: "本机累计")
                    .padding(.top, WidgetStyle.gap - WidgetStyle.tight)
            }
        }
    }

    private func reading(_ window: CodexSnapshot.QuotaWindow?, label: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text(label).accessibilityLabel(label == "5h" ? "5小时剩余" : "每周剩余")
            Text(CodexDisplayFormat.precisePercent(window?.remainingPercent))
                .font(WidgetStyle.metric).foregroundStyle(.primary)
            if let remaining = CodexDisplayFormat.resetCountdown(window?.resetsAt, now: self.now) {
                ResetCountdown(remaining: remaining)
            }
        }
        .font(WidgetStyle.caption).foregroundStyle(.secondary).monospacedDigit()
        .minimumScaleFactor(0.85)
    }
}

private struct ResetCountdown: View {
    let remaining: String
    var moment: String?

    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: "arrow.clockwise")
            Text(self.remaining + (self.moment.map { " · \($0)" } ?? ""))
        }
        .monospacedDigit()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("距重置还有" + (self.remaining == "<1分" ? "不到1分钟" : self.remaining)
            + (self.moment.map { "，重置于\($0)" } ?? ""))
    }
}

private struct TokenRow: View {
    let tokens: CodexSnapshot.TokenTotals
    let lifetimeTitle: String

    var body: some View {
        WidgetColumns(gutter: WidgetStyle.gutter) {
            TokenMetric(title: "今日", value: self.tokens.today)
            TokenMetric(title: "近7天", value: self.tokens.last7Days)
            TokenMetric(title: "近30天", value: self.tokens.last30Days)
            TokenMetric(title: self.lifetimeTitle, value: self.tokens.lifetime)
        }
    }
}

private struct WidgetColumns: Layout {
    var gutter = WidgetStyle.gutter

    private func cellWidth(_ width: CGFloat, count: Int, index: Int) -> CGFloat {
        let track = max(0, (width - 3 * self.gutter) / 4)
        if count == 2, index == 1 { return 3 * track + 2 * self.gutter }
        if count == 3 { return index == 0 ? 68 : max(0, (width - 68 - 2 * self.gutter) / 2) }
        return track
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
            x += width + self.gutter
        }
    }
}

private struct QuotaProgressBar: View {
    let remainingPercent: Double?
    var height: CGFloat = 3.5

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.14))
                Capsule().fill(WidgetStyle.accent)
                    .frame(width: geometry.size.width * min(1, max(0, (self.remainingPercent ?? 0) / 100)))
            }
        }
        .frame(height: self.height)
        .accessibilityLabel("剩余额度")
        .accessibilityValue(CodexDisplayFormat.precisePercent(self.remainingPercent))
    }
}

private struct TokenMetric: View {
    let title: String
    let value: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: WidgetStyle.tight) {
            Text(self.title).font(WidgetStyle.caption)
                .foregroundStyle(.secondary)
            Text(CodexDisplayFormat.detailedTokenCount(self.value))
                .font(WidgetStyle.metric).monospacedDigit()
                .minimumScaleFactor(0.8)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(self.title.contains("Token") ? self.title : self.title + " Token")
        .accessibilityValue(CodexDisplayFormat.exactTokenCount(self.value))
    }
}

private enum WidgetStyle {
    static let horizontalInset: CGFloat = 14
    static let verticalInset: CGFloat = 6
    static let tight: CGFloat = 1.5
    static let gap: CGFloat = 3
    static let gutter: CGFloat = 6
    static let accent = Color(red: 0.23, green: 0.65, blue: 0.69)
    static let title = Font.system(size: 11, weight: .semibold)
    static let label = Font.system(size: 10.5, weight: .medium)
    static let caption = Font.system(size: 8.5, weight: .regular)
    static let quota = Font.system(size: 19, weight: .semibold, design: .rounded)
    static let metric = Font.system(size: 11, weight: .semibold, design: .rounded)
}

private enum QuotaPalette {
    case codex, gemini, claude

    init(group: String, index: Int) {
        let name = group.lowercased()
        if name.contains("gemini") {
            self = .gemini
        } else if name.contains("claude") || name.contains("gpt") {
            self = .claude
        } else {
            self = index.isMultiple(of: 2) ? .gemini : .claude
        }
    }

    func accent(_ scheme: ColorScheme) -> Color {
        switch (self, scheme == .dark) {
        case (.codex, true): Color(red: 0.24, green: 0.82, blue: 0.66)
        case (.codex, false): Color(red: 0.08, green: 0.65, blue: 0.50)
        case (.gemini, true): Color(red: 0.54, green: 0.58, blue: 0.99)
        case (.gemini, false): Color(red: 0.38, green: 0.42, blue: 0.92)
        case (.claude, true): Color(red: 0.95, green: 0.62, blue: 0.40)
        case (.claude, false): Color(red: 0.85, green: 0.47, blue: 0.24)
        }
    }

    func colors(_ scheme: ColorScheme, remaining: Double?) -> [Color] {
        if let remaining, remaining <= 15 {
            return scheme == .dark
                ? [Color(red: 0.95, green: 0.38, blue: 0.35), Color(red: 1.00, green: 0.54, blue: 0.48)]
                : [Color(red: 0.88, green: 0.28, blue: 0.26), Color(red: 0.94, green: 0.39, blue: 0.37)]
        }
        switch (self, scheme == .dark) {
        case (.codex, true):
            return [Color(red: 0.16, green: 0.72, blue: 0.60), Color(red: 0.34, green: 0.87, blue: 0.70)]
        case (.codex, false):
            return [Color(red: 0.10, green: 0.66, blue: 0.53), Color(red: 0.22, green: 0.78, blue: 0.63)]
        case (.gemini, true):
            return [Color(red: 0.43, green: 0.47, blue: 0.95), Color(red: 0.63, green: 0.61, blue: 0.99)]
        case (.gemini, false):
            return [Color(red: 0.44, green: 0.47, blue: 0.92), Color(red: 0.59, green: 0.57, blue: 0.97)]
        case (.claude, true):
            return [Color(red: 0.88, green: 0.50, blue: 0.32), Color(red: 0.96, green: 0.68, blue: 0.42)]
        case (.claude, false):
            return [Color(red: 0.86, green: 0.48, blue: 0.27), Color(red: 0.94, green: 0.63, blue: 0.37)]
        }
    }

    func track(_ scheme: ColorScheme) -> Color {
        self.accent(scheme).opacity(scheme == .dark ? (self == .codex ? 0.13 : 0.14) : 0.10)
    }

    func hatch(_ scheme: ColorScheme) -> Color {
        let opacity = self == .codex ? (0.22, 0.18) : (0.24, 0.19)
        return self.accent(scheme).opacity(scheme == .dark ? opacity.0 : opacity.1)
    }
}

private struct BentoSurface: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let edges = self.scheme == .dark ? [Color.white.opacity(0.14), .white.opacity(0.04)] : [.black.opacity(0.07)]
        content
            .background(.white.opacity(self.scheme == .dark ? 0.055 : 0.76), in: shape)
            .overlay(shape.strokeBorder(
                LinearGradient(colors: edges, startPoint: .top, endPoint: .bottom), lineWidth: 0.5))
    }
}

private struct BentoDivider: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Rectangle().fill(self.scheme == .dark ? .white.opacity(0.08) : .black.opacity(0.07)).frame(height: 0.5)
    }
}

private let bentoCaption = Font.system(size: 9.5, weight: .medium)

private func amber(_ scheme: ColorScheme) -> Color {
    scheme == .dark ? Color(red: 1, green: 179 / 255, blue: 64 / 255) : Color(red: 184 / 255, green: 107 / 255, blue: 0)
}

private struct LargeEmptyWidgetView: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "gauge.with.dots.needle.67percent").font(.system(size: 22))
                .foregroundStyle(QuotaPalette.codex.accent(self.scheme)).accessibilityHidden(true)
            Text("打开 Codex 额度").font(.system(size: 14, weight: .semibold))
            Text("首次刷新后显示剩余额度与 Token 用量。").font(.system(size: 11.5)).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(BentoSurface()).padding(10)
    }
}

private struct LargeWidgetContentView: View {
    let snapshot: CodexSnapshot
    let now: Date

    var body: some View {
        VStack(spacing: 8) {
            LargeCodexCard(snapshot: self.snapshot, now: self.now)
            LargeAntigravityCard(usage: self.snapshot.antigravity, now: self.now)
        }
        .lineLimit(1).padding(10)
    }
}

private struct BentoHeading: View {
    @Environment(\.colorScheme) private var scheme
    let codex: Bool
    let status: String
    let warning: Bool

    var body: some View {
        let colors = self.codex ? [QuotaPalette.codex.accent(self.scheme)] :
            [QuotaPalette.gemini.accent(self.scheme), QuotaPalette.claude.accent(self.scheme)]
        HStack(spacing: 5) {
            Capsule().fill(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom))
                .frame(width: 2.5, height: 11)
            Text(self.codex ? "Codex" : "Antigravity").font(.system(size: 12.5, weight: .semibold))
            Spacer(minLength: 4)
            if self.warning { Circle().fill(amber(self.scheme)).frame(width: 4.5, height: 4.5) }
            Text(self.status).font(bentoCaption).foregroundStyle(.primary.opacity(self.warning ? 0.75 : 0.48))
        }
        .accessibilityElement(children: .combine)
    }
}

private struct LargePercent: View {
    @Environment(\.colorScheme) private var scheme
    let value: Double?
    let palette: QuotaPalette

    var body: some View {
        let colors = if let value, value <= 15 { self.palette.colors(self.scheme, remaining: value) } else {
            [Color.primary]
        }
        Text(CodexDisplayFormat.precisePercent(self.value))
            .font(.system(size: self.palette == .codex ? 26 : 13, weight: .bold, design: .rounded)).monospacedDigit()
            .foregroundStyle(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
    }
}

private struct LargeCodexCard: View {
    let snapshot: CodexSnapshot
    let now: Date

    var body: some View {
        let window = self.snapshot.weekly ?? self.snapshot.session
        let current = CodexDisplayFormat.isCurrent(
            self.snapshot.codexState, fallbackDate: self.snapshot.updatedAt, now: self.now)
        let status = CodexDisplayFormat.sourceStatus(
            self.snapshot.codexState, fallbackDate: self.snapshot.updatedAt, now: self.now)
        VStack(spacing: 5) {
            BentoHeading(
                codex: true,
                status: current && window == nil ? "未获取额度" : status,
                warning: !current || window == nil)
            HStack(alignment: .bottom, spacing: 10) {
                LargePercent(value: window?.remainingPercent, palette: .codex)
                VStack(spacing: 4) {
                    HStack {
                        Text(self.snapshot.weekly == nil ? "本次剩余" : "本周剩余")
                        Spacer(minLength: 3)
                        Text(window?.resetsAt.map { CodexDisplayFormat.compactResetMoment($0, now: self.now) }
                            ?? "重置时间未知")
                    }.font(bentoCaption).foregroundStyle(.secondary)
                    HatchedQuotaBar(window: window, now: self.now, palette: .codex, stale: !current)
                }
            }
            BentoDivider()
            LargeTokenStrip(tokens: self.snapshot.tokens, lifetimeTitle: "累计")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .frame(height: 112).modifier(BentoSurface())
    }
}

private struct LargeAntigravityCard: View {
    @Environment(\.colorScheme) private var scheme
    let usage: CodexSnapshot.AntigravityUsage?
    let now: Date

    var body: some View {
        let groups = self.usage?.groups ?? []
        let current = CodexDisplayFormat.isCurrent(nil, fallbackDate: self.usage?.updatedAt, now: self.now)
        let ready = current && self.usage?.issue == nil && !groups.isEmpty
        let stale = self.usage?.issue == nil && !current && self.usage?.updatedAt != nil
        let tokens = self.usage?.tokens.flatMap { $0.source == .unavailable ? nil : $0 }
        let partial = groups.prefix(2).contains { $0.session == nil || $0.weekly == nil }
        let status: String = if let issue = self.usage?.issue {
            issue
        } else if current, groups.isEmpty {
            "未获取额度"
        } else if ready, partial {
            "部分额度缺失"
        } else {
            CodexDisplayFormat.sourceStatus(nil, fallbackDate: self.usage?.updatedAt, now: self.now)
        }
        VStack(alignment: .leading, spacing: 0) {
            BentoHeading(codex: false, status: status, warning: !ready || partial)
                .padding(.bottom, 5)
            if ready {
                ForEach(Array(groups.prefix(2).enumerated()), id: \.offset) { index, group in
                    if index > 0 { BentoDivider().padding(.vertical, 4.5) }
                    LargeModelGroup(group: group, palette: .init(group: group.name, index: index), now: self.now)
                }
            } else {
                let message = if stale {
                    "模型额度已过期，等待下次刷新"
                } else if tokens == nil {
                    "暂未获取模型额度，等待下次刷新"
                } else {
                    "暂未获取模型额度，本机用量统计不受影响"
                }
                Spacer(minLength: 4)
                HStack(spacing: 5) {
                    Image(systemName: stale ? "clock.badge.exclamationmark" : "exclamationmark.triangle.fill")
                        .foregroundStyle(amber(self.scheme))
                    Text(message).foregroundStyle(.secondary)
                }
                .font(.system(size: 10)).padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                if tokens == nil { Spacer(minLength: 4) }
            }
            if let tokens {
                Spacer(minLength: 4)
                BentoDivider().padding(.bottom, 4)
                LargeTokenStrip(tokens: tokens, lifetimeTitle: "本机累计")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 12).padding(.vertical, 8).modifier(BentoSurface())
    }
}

private struct LargeModelGroup: View {
    @Environment(\.colorScheme) private var scheme
    let group: CodexSnapshot.AntigravityUsage.Group
    let palette: QuotaPalette
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Circle().fill(self.palette.accent(self.scheme)).frame(width: 6, height: 6)
                Text(self.group.name).font(.system(size: 11, weight: .semibold))
            }
            HStack(spacing: 10) {
                self.reading(self.group.session, label: "5小时剩余")
                self.reading(self.group.weekly, label: "每周剩余")
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func reading(_ window: CodexSnapshot.QuotaWindow?, label: String) -> some View {
        VStack(spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(label).font(bentoCaption).foregroundStyle(.secondary)
                Spacer(minLength: 2)
                LargePercent(value: window?.remainingPercent, palette: self.palette)
            }
            HatchedQuotaBar(window: window, now: self.now, palette: self.palette)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct LargeTokenStrip: View {
    let tokens: CodexSnapshot.TokenTotals
    let lifetimeTitle: String

    var body: some View {
        WidgetColumns(gutter: 8) {
            self.metric("今日 Token", self.tokens.today)
            self.metric("近7天", self.tokens.last7Days)
            self.metric("近30天", self.tokens.last30Days)
            self.metric(self.lifetimeTitle, self.tokens.lifetime)
        }
    }

    private func metric(_ title: String, _ value: Int?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(bentoCaption).foregroundStyle(.secondary)
            Text(CodexDisplayFormat.compactWidgetTokenCount(value))
                .font(.system(size: 11.5, weight: .semibold, design: .rounded)).monospacedDigit()
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title.contains("Token") ? title : title + " Token")
        .accessibilityValue(CodexDisplayFormat.exactTokenCount(value))
    }
}

private struct DiagonalHatchShape: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            for x in stride(from: rect.minX - rect.height, through: rect.maxX, by: 6) {
                path.move(to: CGPoint(x: x, y: rect.maxY))
                path.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
            }
        }
    }
}

private struct HatchedQuotaBar: View {
    @Environment(\.colorScheme) private var scheme
    let window: CodexSnapshot.QuotaWindow?
    let now: Date
    let palette: QuotaPalette
    var stale = false

    var body: some View {
        let hero = self.palette == .codex
        let height: CGFloat = hero ? 19 : 16.5
        let radius: CGFloat = hero ? 6 : 5.5
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        GeometryReader { geometry in
            let percent = self.window?.remainingPercent
            let resetPassed = self.window?.resetsAt.map { $0 <= self.now } ?? false
            ZStack(alignment: .leading) {
                shape.fill(self.window == nil ? Color.primary.opacity(0.07) : self.palette.track(self.scheme))
                DiagonalHatchShape()
                    .stroke(
                        self.window == nil ? Color.primary.opacity(0.10) : self.palette.hatch(self.scheme),
                        lineWidth: 1.5)
                if let percent, percent > 0 {
                    let width = geometry.size.width
                    shape.fill(LinearGradient(
                        colors: self.palette.colors(self.scheme, remaining: percent),
                        startPoint: .leading,
                        endPoint: .trailing))
                        .overlay(shape.fill(LinearGradient(
                            colors: [.white.opacity(0.20), .clear],
                            startPoint: .top,
                            endPoint: .bottom)))
                        .frame(width: min(width, max(height * 0.55, width * percent / 100)))
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(
                self.scheme == .dark ? .white.opacity(0.08) : .black.opacity(0.06),
                lineWidth: 0.5))
            .opacity((self.stale || resetPassed) && self.window != nil ? 0.38 : 1)
            .overlay(alignment: .trailing) {
                if let window {
                    CountdownPill(window: window, now: self.now, hero: hero)
                        .padding(.trailing, 2.5)
                }
            }
        }
        .frame(height: height)
    }
}

private struct CountdownPill: View {
    @Environment(\.colorScheme) private var scheme
    let window: CodexSnapshot.QuotaWindow
    let now: Date
    let hero: Bool

    var body: some View {
        let dark = self.scheme == .dark
        let shape = RoundedRectangle(cornerRadius: self.hero ? 4 : 3.5, style: .continuous)
        let remaining = CodexDisplayFormat.resetCountdown(self.window.resetsAt, now: self.now, compact: false)
        HStack(spacing: 2) {
            if remaining != nil {
                Image(systemName: "arrow.clockwise").font(.system(size: 7.5, weight: .semibold))
                    .accessibilityHidden(true)
            }
            Text(remaining ?? self.window.resetsAt.map { CodexDisplayFormat.shortResetTime($0, now: self.now) }
                ?? "重置未知")
                .font(.system(size: self.hero ? 9.5 : 8.5, weight: .medium)).monospacedDigit()
        }
        .foregroundStyle(dark ? .white.opacity(0.94) : .black.opacity(0.84))
        .padding(.horizontal, self.hero ? 5 : 4.5)
        .frame(height: self.hero ? 15 : 12.5)
        .background(dark ? Color(white: 0.08).opacity(0.76) : .white.opacity(0.90), in: shape)
        .overlay(shape.strokeBorder(dark ? .white.opacity(0.18) : .black.opacity(0.08), lineWidth: 0.5))
        .accessibilityLabel(remaining.map { "距重置还有" + ($0 == "<1分" ? "不到1分钟" : $0) }
            ?? CodexDisplayFormat.shortResetTime(self.window.resetsAt, now: self.now))
    }
}
