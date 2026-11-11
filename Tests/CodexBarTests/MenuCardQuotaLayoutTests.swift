import Testing
@testable import CodexBar

struct MenuCardQuotaLayoutTests {
    private typealias Model = UsageMenuCardView.Model

    private static func metric(
        _ id: String,
        percent: Double,
        style: Model.PercentStyle = .left,
        statusText: String? = nil,
        cardStyle: Bool = false) -> Model.Metric
    {
        Model.Metric(
            id: id,
            title: id,
            percent: percent,
            percentStyle: style,
            statusText: statusText,
            resetText: nil,
            detailText: nil,
            detailLeftText: nil,
            detailRightText: nil,
            pacePercent: nil,
            paceOnTop: true,
            cardStyle: cardStyle)
    }

    @Test
    func `the session quota leads even when another quota has less left`() {
        let layout = Model.quotaLayout(for: [
            Self.metric("primary", percent: 88),
            Self.metric("secondary", percent: 89),
            Self.metric("tertiary", percent: 12),
        ])
        #expect(layout == Model.QuotaLayout(
            leadID: "primary",
            compactIDs: ["secondary", "tertiary"],
            fullIDs: []))
    }

    @Test
    func `status or card rows stay full width and never lead`() {
        let layout = Model.quotaLayout(for: [
            Self.metric("review", percent: 0, statusText: "Unavailable"),
            Self.metric("primary", percent: 50),
            Self.metric("extra", percent: 10, cardStyle: true),
            Self.metric("secondary", percent: 20),
        ])
        #expect(layout == Model.QuotaLayout(
            leadID: "primary",
            compactIDs: ["secondary"],
            fullIDs: ["review", "extra"]))
    }

    @Test
    func `a single plain quota keeps the ordinary rows`() {
        let metrics = [
            Self.metric("primary", percent: 40),
            Self.metric("extra", percent: 10, cardStyle: true),
        ]
        let layout = Model.quotaLayout(for: metrics)
        #expect(layout.leadID == nil)
        #expect(layout.compactIDs.isEmpty)
        #expect(layout.fullIDs == ["primary", "extra"])
    }
}
