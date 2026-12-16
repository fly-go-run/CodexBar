import CodexBarCore
import SwiftUI

extension UsageMenuCardView.Model {
    /// The quota closest to running out: the one overview row shows for its provider.
    var overviewLeadMetric: Metric? {
        let measured = self.metrics.filter { $0.statusText == nil }
        return measured.min { $0.remainingPercent < $1.remainingPercent } ?? self.metrics.first
    }
}

/// Output speed and first-token wait of the provider's busiest model, as two gray chips beside its name.
struct OverviewSpeedChips: View {
    let row: TokenSpeedSummary.Row
    @Environment(\.menuItemHighlighted) private var isHighlighted

    var body: some View {
        HStack(spacing: 4) {
            self.chip(symbol: "bolt", text: self.row.rateText, help: "\(L("token_speed_heading")) · \(self.row.model)")
            if let seconds = self.row.firstTokenSeconds {
                self.chip(
                    symbol: "clock",
                    text: String(format: "%.1fs", seconds),
                    help: "\(L("spend_performance_first_token")) · \(self.row.model)")
            }
        }
    }

    private func chip(symbol: String, text: String, help: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol)
                .font(.caption2)
            Text(text)
                .font(.caption)
                .monospacedDigit()
        }
        .foregroundStyle(MenuHighlightStyle.secondary(self.isHighlighted))
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(
            RoundedRectangle(cornerRadius: 5)
                .fill(Color.secondary.opacity(self.isHighlighted ? 0.2 : 0.1)))
        .help(help)
    }
}

/// One provider in the overview: its name with the speed chips, then the quota closest to running out.
struct OverviewProviderSummaryView: View {
    let model: UsageMenuCardView.Model
    let lead: UsageMenuCardView.Model.Metric
    let width: CGFloat
    @Environment(\.menuItemHighlighted) private var isHighlighted

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                Text(self.model.providerName)
                    .font(.headline)
                    .foregroundStyle(MenuHighlightStyle.primary(self.isHighlighted))
                    .lineLimit(1)
                Spacer(minLength: 8)
                if let speed = self.model.tokenSpeed?.rows.first {
                    OverviewSpeedChips(row: speed)
                }
            }
            MetricRow(
                metric: self.lead,
                layoutMetric: self.lead,
                title: UsageMenuCardView.popupMetricTitle(provider: self.model.provider, metric: self.lead),
                progressColor: self.model.progressColor,
                emphasized: true)
        }
        .padding(.horizontal, UsageMenuCardLayout.horizontalPadding)
        .padding(.vertical, 10)
        .frame(width: self.width, alignment: .leading)
    }
}

/// Hover detail of an overview row: every quota of the provider, then each model's speed. The usage section
/// already lists the speeds when the provider has an inline cost dashboard; only providers without one get
/// them added here.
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
