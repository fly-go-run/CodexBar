import AppKit
import CodexBarCore
import Testing
@testable import CodexBar

@MainActor
struct OverviewMenuBarIconTests {
    private func icon(_ values: [Double?], showsPercent: Bool = true) -> OverviewMenuBarIcon {
        OverviewMenuBarIcon(
            rows: values.enumerated().map { .init(name: "Provider \($0.offset)", remaining: $0.element) },
            showsPercent: showsPercent)
    }

    @Test
    func `weekly quota drives the icon even when the session has plenty left`() throws {
        let now = Date()
        let snapshot = UsageSnapshot(
            primary: RateWindow(usedPercent: 3, windowMinutes: 300, resetsAt: nil, resetDescription: nil),
            secondary: RateWindow(usedPercent: 74, windowMinutes: 10080, resetsAt: nil, resetDescription: nil),
            updatedAt: now)
        let metadata = try #require(ProviderDefaults.metadata[.claude])
        for showUsed in [true, false] {
            let model = UsageMenuCardView.Model.make(.init(
                provider: .claude,
                metadata: metadata,
                snapshot: snapshot,
                credits: nil,
                creditsError: nil,
                dashboardError: nil,
                tokenSnapshot: nil,
                tokenError: nil,
                account: AccountInfo(email: nil, plan: nil),
                isRefreshing: false,
                lastError: nil,
                usageBarsShowUsed: showUsed,
                resetTimeDisplayStyle: .countdown,
                tokenCostUsageEnabled: false,
                showOptionalCreditsAndExtraUsage: true,
                hidePersonalInfo: false,
                now: now))
            #expect(OverviewMenuBarIcon.Row(model: model).remaining == 26)
        }
    }

    @Test
    func `remaining text distinguishes exhaustion from missing data`() {
        #expect(self.icon([97, 26, 100]).title == "26%")
        #expect(self.icon([97, 0, nil]).title == "0%")
        #expect(self.icon([nil, 0.4, .nan]).title == "<1%")
        #expect(self.icon([nil, nil]).title == "—")
        #expect(self.icon([97, 26, 100], showsPercent: false).title == nil)
        #expect(self.icon([97, 26, 100]).signature != self.icon([97, 26, 90]).signature)
        #expect(self.icon([97, 26, 100]).signature != self.icon([100, 26, 97]).signature)
    }

    @Test
    func `template bars follow overview order from top to bottom`() throws {
        let icon = self.icon([100, 26, 0])
        let image = icon.image()
        #expect(image.isTemplate)
        #expect(image.size == NSSize(width: 18, height: 18))
        let data = try #require(image.tiffRepresentation)
        let bitmap = try #require(NSBitmapImageRep(data: data))
        func alpha(_ x: Int, _ y: Int) -> CGFloat {
            bitmap.colorAt(x: x * bitmap.pixelsWide / 18, y: y * bitmap.pixelsHigh / 18)?.alphaComponent ?? 0
        }
        #expect(alpha(12, 4) > 0.9)
        #expect(alpha(2, 9) > 0.9)
        #expect(alpha(12, 9) < 0.5)
        #expect(alpha(2, 14) > 0.1 && alpha(2, 14) < 0.5)
    }
}
