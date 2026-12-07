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

    @Test
    func `antigravity multi-family quotas group by model family with localized cadence labels`() {
        let metrics = [
            Self.metric("antigravity-quota-summary-gemini-5h", title: "Gemini 5-hour", percent: 100),
            Self.metric("antigravity-quota-summary-gemini-weekly", title: "Gemini weekly", percent: 100),
            Self.metric("antigravity-quota-summary-3p-5h", title: "Claude/GPT 5-hour", percent: 100),
            Self.metric("antigravity-quota-summary-3p-weekly", title: "Claude/GPT weekly", percent: 100),
        ]

        let zhLayout = CodexBarLocalizationOverride.$appLanguage.withValue("zh-Hans") {
            Model.quotaLayout(for: metrics, provider: .antigravity)
        }
        #expect(zhLayout == Model.QuotaLayout(
            leadID: nil,
            compactIDs: [],
            groups: [
                .init(title: "Gemini", items: [
                    .init(id: "antigravity-quota-summary-gemini-5h", title: "5 小时", helpTitle: "Gemini 5 小时"),
                    .init(id: "antigravity-quota-summary-gemini-weekly", title: "每周", helpTitle: "Gemini 每周"),
                ]),
                .init(title: "Claude/GPT", items: [
                    .init(id: "antigravity-quota-summary-3p-5h", title: "5 小时", helpTitle: "Claude/GPT 5 小时"),
                    .init(id: "antigravity-quota-summary-3p-weekly", title: "每周", helpTitle: "Claude/GPT 每周"),
                ]),
            ],
            fullIDs: []))

        let enLayout = CodexBarLocalizationOverride.$appLanguage.withValue("en") {
            Model.quotaLayout(for: metrics, provider: .antigravity)
        }
        #expect(enLayout.groups.map(\.title) == ["Gemini", "Claude/GPT"])
        #expect(enLayout.groups.flatMap { $0.items.map(\.title) } == ["5-hour", "Weekly", "5-hour", "Weekly"])
    }

    @Test
    func `single antigravity family keeps lead and compact layout with localized popup titles`() {
        let metrics = [
            Self.metric("antigravity-quota-summary-gemini-5h", title: "Gemini 5-hour", percent: 90),
            Self.metric("antigravity-quota-summary-gemini-weekly", title: "Gemini weekly", percent: 80),
        ]

        let layout = Model.quotaLayout(for: metrics, provider: .antigravity)
        #expect(layout == Model.QuotaLayout(
            leadID: "antigravity-quota-summary-gemini-5h",
            compactIDs: ["antigravity-quota-summary-gemini-weekly"],
            fullIDs: []))

        let zhTitles = CodexBarLocalizationOverride.$appLanguage.withValue("zh-Hans") {
            metrics.map { UsageMenuCardView.popupMetricTitle(provider: .antigravity, metric: $0) }
        }
        #expect(zhTitles == ["Gemini 5 小时", "Gemini 每周"])
    }

    private static func metric(
        _ id: String,
        title: String,
        percent: Double,
        style: Model.PercentStyle = .left,
        statusText: String? = nil,
        cardStyle: Bool = false) -> Model.Metric
    {
        Model.Metric(
            id: id,
            title: title,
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
}
