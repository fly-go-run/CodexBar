import CodexBarCore
import Foundation

extension UsageMenuCardView.Model {
    private static let antigravityQuotaSummaryWindowIDPrefix = "antigravity-quota-summary-"

    struct AntigravityQuotaLabel: Equatable {
        let family: String
        let lane: String

        var fullTitle: String {
            "\(self.family) \(self.lane)"
        }
    }

    /// Splits a quota-summary title ("Gemini 5-hour", "Claude/GPT weekly", etc.) into its model
    /// family and localized cadence so grouped cards can keep family headings separate and avoid
    /// truncating the cadence in half-width cells.
    static func antigravityQuotaLabel(metricID: String, title: String) -> AntigravityQuotaLabel? {
        guard metricID.hasPrefix(self.antigravityQuotaSummaryWindowIDPrefix) else { return nil }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let cadenceSuffixes: [(suffix: String, localizationKey: String)] = [
            (" five hour limit", "5-hour"),
            (" weekly limit", "Weekly"),
            (" 5-hour", "5-hour"),
            (" weekly", "Weekly"),
        ]
        let lowercased = trimmed.lowercased()
        for entry in cadenceSuffixes where lowercased.hasSuffix(entry.suffix) {
            let family = String(trimmed.dropLast(entry.suffix.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !family.isEmpty else { continue }
            return AntigravityQuotaLabel(family: family, lane: L(entry.localizationKey))
        }
        return nil
    }

    static func antigravityMetrics(input: Input, snapshot: UsageSnapshot) -> [Metric] {
        let percentStyle: PercentStyle = input.usageBarsShowUsed ? .used : .left
        if Self.hasAntigravityQuotaSummaryWindows(snapshot) {
            let metrics = Self.extraRateWindowMetrics(
                snapshot: snapshot,
                input: input,
                percentStyle: percentStyle)
            guard !input.showsAllUsageLanes else { return metrics }
            let idleIDs = AntigravityQuotaFamilyVisibility.idleWindowIDs(in: snapshot)
            return idleIDs.isEmpty ? metrics : metrics.filter { !idleIDs.contains($0.id) }
        }

        var metrics: [Metric] = []
        if let primary = snapshot.primary {
            metrics.append(Self.antigravityMetric(
                id: "primary",
                title: L(input.metadata.sessionLabel),
                window: primary,
                input: input,
                percentStyle: percentStyle))
        }
        if let secondary = snapshot.secondary {
            metrics.append(Self.antigravityMetric(
                id: "secondary",
                title: L(input.metadata.weeklyLabel),
                window: secondary,
                input: input,
                percentStyle: percentStyle))
        }
        metrics.append(contentsOf: Self.extraRateWindowMetrics(
            snapshot: snapshot,
            input: input,
            percentStyle: percentStyle))
        return metrics
    }

    static func isAntigravityQuotaSummaryWindow(_ namedWindow: NamedRateWindow) -> Bool {
        namedWindow.id.hasPrefix(self.antigravityQuotaSummaryWindowIDPrefix)
    }

    /// Quota-summary buckets without a reset date carry agy's prose ("...fully refresh in 3 hours.").
    static func antigravityQuotaSummaryResetText(_ description: String?) -> String? {
        guard let description = description?.trimmingCharacters(in: .whitespacesAndNewlines),
              !description.isEmpty
        else { return nil }

        if let range = description.range(of: "fully refresh in ", options: .caseInsensitive) {
            var suffix = String(description[range.upperBound...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            while suffix.last == "." {
                suffix.removeLast()
            }
            guard !suffix.isEmpty else { return description }
            return String(format: L("Resets in %@"), suffix)
        }

        return description
    }

    private static func hasAntigravityQuotaSummaryWindows(_ snapshot: UsageSnapshot) -> Bool {
        snapshot.extraRateWindows?.contains(where: self.isAntigravityQuotaSummaryWindow) == true
    }

    private static func antigravityMetricPaceDetail(window: RateWindow, input: Input) -> PaceDetail? {
        if window.windowMinutes == nil {
            return self.sessionPaceDetail(
                provider: input.provider,
                window: window,
                now: input.now,
                showUsed: input.usageBarsShowUsed)
        }
        return self.extraRateWindowPaceDetail(provider: input.provider, window: window, input: input)
    }

    private static func antigravityMetric(
        id: String,
        title: String,
        window: RateWindow,
        input: Input,
        percentStyle: PercentStyle) -> Metric
    {
        let percent = input.usageBarsShowUsed ? window.usedPercent : window.remainingPercent
        let paceDetail = Self.antigravityMetricPaceDetail(window: window, input: input)
        return Metric(
            id: id,
            title: title,
            percent: Self.clamped(percent),
            percentStyle: percentStyle,
            resetText: Self.resetText(for: window, style: input.resetTimeDisplayStyle, now: input.now),
            detailText: nil,
            detailLeftText: paceDetail?.leftLabel,
            detailRightText: paceDetail?.rightLabel,
            pacePercent: paceDetail?.pacePercent,
            detailIsPaceDerived: paceDetail?.isPaceDerived ?? false,
            paceOnTop: paceDetail?.paceOnTop ?? true)
    }
}
