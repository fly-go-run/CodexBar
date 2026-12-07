import CodexBarCore
import SwiftUI

/// What the card's speed block plots: one metric at a time, chosen from its heading, so the rows keep one shape.
enum TokenSpeedMetric: String, CaseIterable {
    case speed
    case firstToken
    case cacheHit

    var title: String {
        switch self {
        case .speed: L("token_speed_heading")
        case .firstToken: L("spend_performance_first_token")
        case .cacheHit: L("Cache hit")
        }
    }

    var unit: String {
        switch self {
        case .speed: "tok/s"
        case .firstToken: "s"
        case .cacheHit: "%"
        }
    }

    /// Rounded down so a cache that missed anything never reads as a perfect 100%.
    static func percentText(_ rate: Double) -> String {
        String(Int((min(max(rate, 0), 1) * 100).rounded(.down)))
    }

    func valueText(_ row: TokenSpeedSummary.Row) -> String {
        switch self {
        case .speed: row.rateText
        case .firstToken: row.firstTokenSeconds.map { String(format: "%.1f", $0) } ?? "—"
        case .cacheHit: row.cacheHitRate.map(Self.percentText) ?? "—"
        }
    }

    /// Cache rates are drawn as percentages so the sparkline's minimum span keeps small dips visible.
    func trend(_ row: TokenSpeedSummary.Row) -> [Double] {
        switch self {
        case .speed: row.trend
        case .firstToken: row.firstTokenTrend
        case .cacheHit: row.cacheHitTrend.map { $0 * 100 }
        }
    }

    func baseline(_ row: TokenSpeedSummary.Row) -> Double? {
        switch self {
        case .speed: row.baseline
        case .firstToken: row.firstTokenBaseline
        case .cacheHit: row.cacheHitBaseline.map { $0 * 100 }
        }
    }

    /// The line under the value. Speed keeps its slowdown sentence and first-token wait; the others name the
    /// 24h figure the dashed line marks, when the value above is the last hour's.
    func subline(_ row: TokenSpeedSummary.Row) -> (leading: String?, trailing: String?) {
        let windowNote = row.detailIsWarning ? nil : row.detail
        switch self {
        case .speed:
            return (row.detail, row.firstTokenText)
        case .firstToken:
            let day = row.windowNote == nil ? row.firstTokenBaseline : nil
            return (windowNote, day.map { "\(L("token_speed_window_24h")) \(String(format: "%.1f", $0)) s" })
        case .cacheHit:
            let day = row.windowNote == nil ? row.cacheHitBaseline : nil
            return (windowNote, day.map { "\(L("token_speed_window_24h")) \(Self.percentText($0))%" })
        }
    }
}

extension SettingsStore {
    var tokenSpeedMetric: TokenSpeedMetric {
        get { self.userDefaults.string(forKey: "tokenSpeedMetric").flatMap(TokenSpeedMetric.init(rawValue:)) ?? .speed }
        set { self.userDefaults.set(newValue.rawValue, forKey: "tokenSpeedMetric") }
    }
}

/// Speed block of the inline cost dashboard: a heading that picks the metric (output speed, first-token wait,
/// prompt cache hits), then one row per model with its recent trend against the 24h figure and the headline
/// value. Every metric fills the same rows and lines, so switching never changes the card's height.
struct InlineTokenSpeedRow: View {
    let summary: TokenSpeedSummary
    @Environment(\.menuItemHighlighted) private var isHighlighted
    @Environment(\.providerMenuChartSettings) private var settings
    /// Fixes the metric for render proofs, where no click or settings store picks one.
    var pinnedMetric: TokenSpeedMetric?
    @State private var localMetric: TokenSpeedMetric?

    private var metric: TokenSpeedMetric {
        self.localMetric ?? self.pinnedMetric ?? self.settings?.tokenSpeedMetric ?? .speed
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Longer languages fill the row with the picker; the window label then gives way whole, never cut.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    self.metricPicker
                    Spacer(minLength: 8)
                    Text(self.metric == .cacheHit ? self.summary.cacheHitPeriodLabel ?? self.summary.windowLabel
                        : self.summary.windowLabel)
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(MenuHighlightStyle.secondary(self.isHighlighted))
                        .lineLimit(1)
                        .fixedSize()
                }
                HStack(spacing: 0) {
                    self.metricPicker
                    Spacer(minLength: 0)
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 1) {
                ForEach(Array(self.summary.rows.enumerated()), id: \.offset) { index, row in
                    GridRow(alignment: .center) {
                        self.modelLabel(row)
                        TokenSpeedSparkline(
                            trend: self.metric.trend(row),
                            baseline: self.metric.baseline(row),
                            isSlow: self.metric == .speed && row.slowdownPercent != nil,
                            isInverted: self.metric == .firstToken)
                            .frame(height: 18)
                            .frame(maxWidth: .infinity)
                        self.valueLabel(row)
                            .gridColumnAlignment(.trailing)
                    }
                    .padding(.top, index == 0 ? 0 : 8)
                    .help(row.help ?? "")
                    // Whether the line exists follows the speed metric alone, so every metric has the same height.
                    if row.detail != nil || row.firstTokenText != nil {
                        GridRow {
                            self.subline(row)
                                .gridCellColumns(3)
                                .help(row.help ?? "")
                        }
                    }
                }
            }
        }
        .foregroundStyle(MenuHighlightStyle.primary(self.isHighlighted))
        .accessibilityElement(children: .contain)
    }

    /// Plain SwiftUI buttons for the same reason as the chart picker: NSMenu keeps the row's highlight.
    private var metricPicker: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            ForEach(TokenSpeedMetric.allCases, id: \.self) { metric in
                let isSelected = metric == self.metric
                Button {
                    // NSMenu tracking does not drain main-actor Tasks; update view state in this event.
                    self.localMetric = metric
                    self.settings?.tokenSpeedMetric = metric
                } label: {
                    Text(metric.title)
                        .font(.body)
                        .fontWeight(isSelected ? .medium : .regular)
                        .foregroundStyle(isSelected
                            ? MenuHighlightStyle.primary(self.isHighlighted)
                            : MenuHighlightStyle.secondary(self.isHighlighted))
                        .lineLimit(1)
                        .fixedSize()
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .menuCardInteractiveControl()
    }

    private func subline(_ row: TokenSpeedSummary.Row) -> some View {
        let line = self.metric.subline(row)
        let isWarning = self.metric == .speed && row.detailIsWarning && !self.isHighlighted
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(line.leading ?? " ")
                .foregroundStyle(isWarning
                    ? Color(nsColor: .systemOrange)
                    : MenuHighlightStyle.secondary(self.isHighlighted))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            if let trailing = line.trailing {
                Text(trailing)
                    .monospacedDigit()
                    .foregroundStyle(MenuHighlightStyle.secondary(self.isHighlighted))
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .font(.caption)
    }

    /// The window of a row on its 24h rate is named in its sentence below, so the label is the model alone.
    private func modelLabel(_ row: TokenSpeedSummary.Row) -> some View {
        Text(row.model)
            .font(.subheadline)
            .lineLimit(1)
            .truncationMode(.tail)
            .fixedSize()
    }

    /// Padded to a three-digit value so the sparklines end at the same x across rows and metrics.
    private func valueLabel(_ row: TokenSpeedSummary.Row) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            ZStack(alignment: .trailing) {
                Text(verbatim: "000").hidden()
                Text(self.metric.valueText(row))
            }
            .font(.title3.weight(.semibold))
            ZStack(alignment: .leading) {
                Text(verbatim: "tok/s").hidden()
                Text(verbatim: self.metric.unit)
            }
            .font(.caption)
            .foregroundStyle(MenuHighlightStyle.secondary(self.isHighlighted))
        }
        .monospacedDigit()
        .fixedSize()
        .accessibilityLabel("\(self.metric.valueText(row)) \(self.metric.unit)")
    }
}

/// Rates of the most recent active periods with the 24h average as a dashed reference. The line keeps a fixed
/// spacing and ends at the right edge, so a short history sits on the right instead of being stretched.
/// The trailing dot is the latest period, orange when the last hour runs clearly below the average.
struct TokenSpeedSparkline: View {
    let trend: [Double]
    let baseline: Double?
    let isSlow: Bool
    /// Lower is better (first-token wait): drawn upside down so up still reads as better.
    var isInverted = false
    var slotCount = TokenOutputSpeedSnapshot.recentPeriodCount
    @Environment(\.menuItemHighlighted) private var isHighlighted

    var body: some View {
        Canvas { context, size in
            let values = self.trend + [self.baseline].compactMap(\.self)
            guard let low = values.min(), let high = values.max(), size.width > 0, !self.trend.isEmpty else { return }
            let span = max(high - low, max(high * 0.2, 1))
            let floor = max(0, low - span * 0.15)
            let ceiling = floor + span * 1.3
            let inset: CGFloat = 3
            func y(_ value: Double) -> CGFloat {
                let ratio = (value - floor) / (ceiling - floor)
                return inset + (size.height - inset * 2) * (self.isInverted ? CGFloat(ratio) : 1 - CGFloat(ratio))
            }
            let step = (size.width - inset * 2) / CGFloat(max(self.slotCount - 1, 1))
            let firstX = size.width - inset - CGFloat(self.trend.count - 1) * step
            let points = self.trend.enumerated().map { index, value in
                CGPoint(x: firstX + CGFloat(index) * step, y: y(value))
            }

            if let baseline, let first = points.first, let last = points.last {
                var line = Path()
                line.move(to: CGPoint(x: first.x, y: y(baseline)))
                line.addLine(to: CGPoint(x: last.x, y: y(baseline)))
                context.stroke(
                    line,
                    with: .color(MenuHighlightStyle.secondary(self.isHighlighted).opacity(0.45)),
                    style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
            }

            var path = Path()
            path.addLines(points)
            context.stroke(
                path,
                with: .color(MenuHighlightStyle.secondary(self.isHighlighted)),
                style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            if let last = points.last {
                let dotColor: Color = self.isHighlighted
                    ? MenuHighlightStyle.primary(true)
                    : self.isSlow ? Color(nsColor: .systemOrange) : MenuHighlightStyle.primary(false)
                context.fill(
                    Path(ellipseIn: CGRect(x: last.x - 2.5, y: last.y - 2.5, width: 5, height: 5)),
                    with: .color(dotColor))
            }
        }
        .accessibilityHidden(true)
    }
}
