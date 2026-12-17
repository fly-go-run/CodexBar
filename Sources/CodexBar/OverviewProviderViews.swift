import CodexBarCore
import SwiftUI

extension UsageMenuCardView.Model {
    /// The quota closest to running out: the one overview row shows for its provider.
    var overviewLeadMetric: Metric? {
        let measured = self.metrics.filter { $0.statusText == nil }
        return measured.min { $0.remainingPercent < $1.remainingPercent } ?? self.metrics.first
    }
}

/// Output speed and first-token wait of the provider's busiest model, on a line that names the model.
struct OverviewSpeedLine: View {
    let row: TokenSpeedSummary.Row

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(self.row.model)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            Text(self.figures)
                .lineLimit(1)
                .layoutPriority(1)
        }
        .help(self.row.help ?? "")
    }

    private var figures: String {
        let rate = L("spend_performance_rate", self.row.rateText)
        guard let seconds = self.row.firstTokenSeconds else { return rate }
        return "\(rate) · \(L("spend_performance_first_token")) \(String(format: "%.1fs", seconds))"
    }
}

/// One provider in the overview: its name with the share left of the quota closest to running out, a thin bar
/// of that share, the quota's name with its reset time, then the busiest model's speed.
struct OverviewProviderSummaryView: View {
    let model: UsageMenuCardView.Model
    let lead: UsageMenuCardView.Model.Metric
    let width: CGFloat
    @Environment(\.menuItemHighlighted) private var isHighlighted

    var body: some View {
        let title = UsageMenuCardView.popupMetricTitle(provider: self.model.provider, metric: self.lead)
        let presentation = self.lead.cardPresentation(title: title)
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(self.model.providerName)
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 8)
                if self.lead.statusText == nil {
                    let percent = Self.percentText(self.lead.remainingPercent)
                    Text(percent)
                        .font(.body.weight(.medium))
                        .monospacedDigit()
                        .accessibilityLabel(L("%@ remaining", percent))
                }
            }
            .foregroundStyle(MenuHighlightStyle.primary(self.isHighlighted))
            VStack(alignment: .leading, spacing: 3) {
                if let statusText = self.lead.statusText {
                    Text("\(title) · \(statusText)")
                        .lineLimit(1)
                } else {
                    OverviewRemainingBar(remainingPercent: self.lead.remainingPercent)
                        .padding(.bottom, 2)
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(title)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        if let reset = presentation.resetText {
                            Text(reset)
                                .lineLimit(1)
                                .layoutPriority(1)
                        }
                    }
                    .help(presentation.helpText ?? "")
                }
                if let speed = self.model.tokenSpeed?.rows.first {
                    OverviewSpeedLine(row: speed)
                }
            }
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(MenuHighlightStyle.secondary(self.isHighlighted))
        }
        .padding(.horizontal, UsageMenuCardLayout.horizontalPadding)
        .padding(.vertical, 7)
        .frame(width: self.width, alignment: .leading)
    }

    private static func percentText(_ percent: Double) -> String {
        UsageFormatter.percentText(percent, suffix: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// What is left of a quota as a thin bar: green while there is plenty, orange when it runs low, red near empty.
struct OverviewRemainingBar: View {
    let remainingPercent: Double
    @Environment(\.menuItemHighlighted) private var isHighlighted

    static func tint(remainingPercent: Double) -> Color {
        switch remainingPercent {
        case ..<25: Color(nsColor: .systemRed)
        case ..<60: Color(nsColor: .systemOrange)
        default: Color(nsColor: .systemGreen)
        }
    }

    var body: some View {
        let fraction = min(max(self.remainingPercent / 100, 0), 1)
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.secondary.opacity(self.isHighlighted ? 0.3 : 0.18))
                Capsule()
                    .fill(Self.tint(remainingPercent: self.remainingPercent))
                    .frame(width: proxy.size.width * fraction)
            }
        }
        .frame(height: 5)
        .accessibilityElement()
        .accessibilityLabel(L("Usage remaining"))
        .accessibilityValue(UsageFormatter.percentText(self.remainingPercent, suffix: ""))
    }
}

/// The overview's spend as one line under the provider rows; hovering it opens the full summary.
struct OverviewSpendFooterView: View {
    let summary: OverviewSpendSummary
    let days: Int
    let width: CGFloat
    @Environment(\.menuItemHighlighted) private var isHighlighted

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(L("Usage & Spend"))
                .foregroundStyle(MenuHighlightStyle.secondary(self.isHighlighted))
                .lineLimit(1)
            Spacer(minLength: 8)
            Text("\(spendDashboardDayRangeText(self.days)) \(self.summary.primarySpendText)")
                .monospacedDigit()
                .foregroundStyle(MenuHighlightStyle.primary(self.isHighlighted))
                .lineLimit(1)
        }
        .font(.subheadline)
        .padding(.leading, UsageMenuCardLayout.horizontalPadding)
        .padding(.trailing, UsageMenuCardLayout.horizontalPadding + 10)
        .padding(.vertical, 6)
        .frame(width: self.width, alignment: .leading)
    }
}

/// Hover detail of an overview row: every quota of the provider, then each model's speed.
struct OverviewProviderDetailView: View {
    let model: UsageMenuCardView.Model
    let width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            UsageMenuCardHeaderAndUsageSectionView(
                model: self.model,
                layoutModel: self.model,
                bottomPadding: 10,
                width: self.width)
            // The inline cost dashboard already lists the speeds; add them only for providers without one.
            if self.model.inlineUsageDashboard?.tokenSpeed == nil, let speed = self.model.tokenSpeed {
                Divider()
                    .padding(.horizontal, UsageMenuCardLayout.horizontalPadding)
                InlineTokenSpeedRow(summary: speed)
                    .padding(.horizontal, UsageMenuCardLayout.horizontalPadding)
                    .padding(.vertical, 10)
            }
        }
        .frame(width: self.width, alignment: .leading)
    }
}
