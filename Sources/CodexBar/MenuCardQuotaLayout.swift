import CodexBarCore
import SwiftUI

extension UsageMenuCardView.Model {
    /// How the card arranges its quota rows: the provider's first plain quota (the session window) leads at
    /// full size, the other plain quotas sit in a compact two-column grid below it in provider order, and rows
    /// with their own layout (status text, card style) keep their full row after that. Multi-family Antigravity
    /// quota summaries group by model family into balanced two-column pairs so no lone row trails and half-width
    /// titles stay legible.
    struct QuotaGroup: Equatable {
        struct Item: Equatable {
            let id: String
            let title: String
            let helpTitle: String
        }

        let title: String
        let items: [Item]
    }

    struct QuotaLayout: Equatable {
        let leadID: String?
        let compactIDs: [String]
        let groups: [QuotaGroup]
        let fullIDs: [String]

        init(
            leadID: String?,
            compactIDs: [String],
            groups: [QuotaGroup] = [],
            fullIDs: [String])
        {
            self.leadID = leadID
            self.compactIDs = compactIDs
            self.groups = groups
            self.fullIDs = fullIDs
        }

        var heightFingerprint: String {
            let groupsFingerprint = self.groups
                .map { group in
                    "\(group.title):\(group.items.map(\.id).joined(separator: ","))"
                }
                .joined(separator: "|")
            return [
                "lead=\(self.leadID ?? "-")",
                "compact=\(self.compactIDs.joined(separator: ","))",
                "groups=\(groupsFingerprint)",
            ].joined(separator: ";")
        }
    }

    /// The order is fixed rather than ranked by what is left, so a rarely used model quota never pushes
    /// the session window out of the lead. With a single plain quota the card keeps its ordinary rows.
    static func quotaLayout(for metrics: [Metric], provider: UsageProvider? = nil) -> QuotaLayout {
        let plain = metrics.filter { $0.statusText == nil && !$0.cardStyle }
        let plainIDs = Set(plain.map(\.id))
        let fullIDs = metrics.map(\.id).filter { !plainIDs.contains($0) }

        if provider == .antigravity, let groups = Self.antigravityQuotaGroups(for: plain) {
            return QuotaLayout(
                leadID: nil,
                compactIDs: [],
                groups: groups,
                fullIDs: fullIDs)
        }

        guard plain.count >= 2, let lead = plain.first else {
            return QuotaLayout(leadID: nil, compactIDs: [], fullIDs: metrics.map(\.id))
        }
        return QuotaLayout(
            leadID: lead.id,
            compactIDs: plain.map(\.id).filter { $0 != lead.id },
            fullIDs: fullIDs)
    }

    private static func antigravityQuotaGroups(for plainMetrics: [Metric]) -> [QuotaGroup]? {
        guard plainMetrics.count >= 3 else { return nil }
        var order: [String] = []
        var itemsByFamily: [String: [QuotaGroup.Item]] = [:]
        for metric in plainMetrics {
            guard let label = Self.antigravityQuotaLabel(metricID: metric.id, title: metric.title) else {
                return nil
            }
            if itemsByFamily[label.family] == nil {
                order.append(label.family)
            }
            itemsByFamily[label.family, default: []].append(
                QuotaGroup.Item(id: metric.id, title: label.lane, helpTitle: label.fullTitle))
        }
        guard order.count >= 2 else { return nil }
        return order.compactMap { family in
            guard let items = itemsByFamily[family], !items.isEmpty else { return nil }
            return QuotaGroup(title: family, items: items)
        }
    }

    var quotaLayout: QuotaLayout {
        Self.quotaLayout(for: self.metrics, provider: self.provider)
    }
}

extension UsageMenuCardView.Model.Metric {
    /// Below this the lead quota's percentage turns orange.
    static let lowRemainingPercent = 20.0

    var remainingPercent: Double {
        self.percentStyle == .left ? self.percent : 100 - self.percent
    }
}

/// A secondary quota in the compact grid: title and percentage on one line, the bar, then the reset time.
/// Pace and other commentary move to the hover help.
struct CompactMetricCell: View {
    let metric: UsageMenuCardView.Model.Metric
    let title: String
    var helpTitle: String?
    let progressColor: Color
    var emphasizeLowRemaining = false
    @Environment(\.menuItemHighlighted) private var isHighlighted

    var body: some View {
        let presentation = self.metric.cardPresentation(title: self.title)
        let helpPresentation = self.helpTitle.map { self.metric.cardPresentation(title: $0) } ?? presentation
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(presentation.title)
                    .font(.subheadline)
                    .foregroundStyle(MenuHighlightStyle.secondary(self.isHighlighted))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                Text(presentation.percentText)
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(self.percentColor)
                    .lineLimit(1)
                    .fixedSize()
            }
            UsageProgressBar(
                percent: self.metric.percent,
                tint: self.progressColor,
                accessibilityLabel: self.metric.percentStyle.accessibilityLabel,
                pacePercent: self.metric.pacePercent,
                paceOnTop: self.metric.paceOnTop)
            Text(presentation.resetText ?? " ")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(MenuHighlightStyle.secondary(self.isHighlighted))
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .help(self.help(helpPresentation))
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(helpPresentation.title)
    }

    private var percentColor: Color {
        guard self.emphasizeLowRemaining, !self.isHighlighted,
              self.metric.remainingPercent < UsageMenuCardView.Model.Metric.lowRemainingPercent
        else { return MenuHighlightStyle.primary(self.isHighlighted) }
        return Color(nsColor: .systemOrange)
    }

    private func help(_ presentation: UsageMenuCardView.Model.Metric.CardPresentation) -> String {
        [
            "\(presentation.title) \(presentation.percentText) \(presentation.percentSuffix)",
            presentation.resetText,
            presentation.footnoteText,
            presentation.helpText,
        ]
            .compactMap { $0?.isEmpty == false ? $0 : nil }
            .joined(separator: "\n")
    }
}
