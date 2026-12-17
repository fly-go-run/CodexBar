import AppKit
import CodexBarCore
import SwiftUI
import Testing
@testable import CodexBar
@testable import CodexBarTestSupport

@MainActor
struct CodexCostScopeTests {
    @Test
    func `changing the live account in the same home invalidates the previous report`() {
        let fixture = MenuCardCodexAmbientCostTests.makeFixture(seedAmbientCost: false)
        let settings = fixture.settings
        let store = fixture.store
        settings.codexActiveSource = .liveSystem
        settings.costSummaryDisplayStyle = .both
        func select(_ id: String) {
            settings._test_liveSystemCodexAccount = ObservedSystemCodexAccount(
                email: "same@example.com",
                codexHomePath: "/tmp/shared-home",
                observedAt: Date(),
                identity: .providerAccount(id: id))
        }
        defer { settings._test_liveSystemCodexAccount = nil }
        select("first-creator")
        let first = store.tokenCostScope(for: .codex)
        #expect(first.displayScope == .creator)
        #expect(!first.signature.contains("first-creator"))
        store.installCachedTokenSnapshot(Self.snapshot(now: Date()), for: .codex)
        #expect(store.tokenSnapshot(for: .codex) != nil)
        select("second-creator")
        let second = store.tokenCostScope(for: .codex)
        #expect(first.codexHomePath == second.codexHomePath)
        #expect(first.signature != second.signature)
        #expect(store.tokenSnapshot(for: .codex) == nil)
        store.installCachedTokenSnapshot(Self.snapshot(now: Date()), for: .codex)
        settings.codexLocalSessionCostLedgerEnabled = true
        #expect(store.codexCostScope(for: .codex) == .allLocal)
        #expect(store.tokenSnapshot(for: .codex) == nil)
    }

    @Test
    func `menu labels distinguish account and profile scope while keeping attribution available`() {
        CodexBarLocalizationOverride.$appLanguage.withValue("zh-Hans") {
            #expect(CodexCostScope.creator.menuLabel == "当前账号")
            #expect(CodexCostScope.directory.menuLabel == "当前配置")
            #expect(CodexCostScope.allLocal.menuLabel == "本机全部账号")
            #expect(CodexCostScope.creator.title.contains("创建"))
            #expect(CodexCostScope.creator.explanation.contains("原账号"))
        }
    }

    private static func snapshot(now: Date) -> CostUsageTokenSnapshot {
        let daily = (0..<8).map { offset -> CostUsageDailyReport.Entry in
            let day = Calendar.current.date(byAdding: .day, value: offset - 7, to: now) ?? now
            let value = [2, 7, 4, 10, 6, 3, 8, 12][offset]
            return .init(
                date: day.formatted(.iso8601.year().month().day()),
                inputTokens: nil,
                outputTokens: nil,
                totalTokens: value * 1_000_000,
                costUSD: Double(value),
                modelsUsed: ["gpt-5", "codex-auto-review"],
                modelBreakdowns: [
                    .init(modelName: "gpt-5", costUSD: Double(value), totalTokens: value * 900_000),
                    .init(modelName: "codex-auto-review", costUSD: 0, totalTokens: value * 100_000),
                ])
        }
        return CostUsageTokenSnapshot(
            sessionTokens: 12_000_000,
            sessionCostUSD: 12,
            last30DaysTokens: 52_000_000,
            last30DaysCostUSD: 52,
            historyDays: 30,
            daily: daily,
            updatedAt: now)
    }

    @Test
    func `scope and compact estimates appear beside quota without repeating speed or a zero credit scale`() throws {
        let now = Date()
        let snapshot = Self.snapshot(now: now)
        let speed = TokenOutputSpeedSnapshot(samples: [
            .init(model: "gpt-5", outputTokens: 450, startedAt: now - 12, completedAt: now - 2),
        ], now: now)
        try CodexBarLocalizationOverride.$appLanguage.withValue("zh-Hans") {
            let directory = ProcessInfo.processInfo.environment["CODEXBAR_MENU_CARD_PROOF_DIR"]
            if directory != nil { configureUsageFormatterLocalizationProvider() }
            defer {
                if directory != nil {
                    UsageFormatter.clearLocalizationProvider()
                    UsageFormatter.clearLocaleProvider()
                }
            }
            let model = try UsageMenuCardView.Model.make(.init(
                provider: .codex,
                metadata: #require(ProviderDefaults.metadata[.codex]),
                snapshot: UsageSnapshot(
                    primary: RateWindow(
                        usedPercent: 18,
                        windowMinutes: 300,
                        resetsAt: now + 7200,
                        resetDescription: nil),
                    secondary: RateWindow(
                        usedPercent: 35, windowMinutes: 10080, resetsAt: now + 259_200, resetDescription: nil),
                    updatedAt: now),
                credits: CreditsSnapshot(remaining: 0, events: [], updatedAt: now),
                creditsError: nil,
                dashboardError: nil,
                tokenSnapshot: snapshot,
                tokenError: nil,
                tokenOutputSpeed: speed,
                account: AccountInfo(email: "demo@example.com", plan: "Pro"),
                isRefreshing: false,
                lastError: nil,
                usageBarsShowUsed: false,
                resetTimeDisplayStyle: .countdown,
                tokenCostUsageEnabled: true,
                codexCostScope: .creator,
                showOptionalCreditsAndExtraUsage: true,
                hidePersonalInfo: false,
                now: now))
            let dashboard = try #require(model.inlineUsageDashboard)
            #expect(dashboard.codexScope == .creator)
            #expect(dashboard.costStrip?.first?.detail?.contains("12M") == true)
            #expect(dashboard.tokenSpeed == nil)
            #expect(!model.creditsShowProgress)
            guard let directory else { return }
            let output = URL(fileURLWithPath: directory, isDirectory: true)
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            let card = UsageMenuCardView(model: model, width: 310)
            let chart = CostHistoryChartMenuView(
                provider: .codex,
                daily: snapshot.daily,
                totalCostUSD: snapshot.last30DaysCostUSD,
                projects: [.init(
                    name: "Demo",
                    path: nil,
                    totalTokens: snapshot.last30DaysTokens,
                    totalCostUSD: snapshot.last30DaysCostUSD,
                    daily: snapshot.daily,
                    modelBreakdowns: nil)],
                sessions: [.init(
                    sessionID: "demo",
                    lastActivity: now,
                    inputTokens: nil,
                    cachedInputTokens: nil,
                    outputTokens: nil,
                    totalTokens: snapshot.last30DaysTokens,
                    requestCount: nil,
                    costUSD: snapshot.last30DaysCostUSD,
                    modelBreakdowns: [])],
                tokenSpeed: UsageMenuCardView.Model.tokenSpeedAllModelsSummary(speed),
                codexScope: .creator,
                hidePersonalInfo: true,
                width: 310)
            for scheme in [ColorScheme.dark, .light] {
                let theme = scheme == .dark ? "dark" : "light"
                let preview = HStack(alignment: .top, spacing: 12) {
                    Self.panel(card, scheme: scheme)
                    Self.panel(chart, scheme: scheme)
                }
                .padding(16)
                .background(Color(white: scheme == .dark ? 0.09 : 0.91))
                .environment(\.colorScheme, scheme)
                let url = output.appendingPathComponent("codex-overview-\(theme).png")
                try Self.render(preview, scheme: scheme, to: url)
            }
        }
    }

    @Test
    func `scope summaries keep a stable height with long totals and a full month of cost bars`() throws {
        try CodexBarLocalizationOverride.$appLanguage.withValue("en") {
            let items: [InlineUsageDashboardModel.KPI] = [
                .init(title: "Today", value: "$123.45", emphasis: true, detail: "168M tokens"),
                .init(title: "Current window", value: "≥ $987.65", emphasis: true, detail: "≥ 990M tokens"),
                .init(title: "Last 30 days", value: "$1,234.56", emphasis: false, detail: "1.2B tokens"),
            ]
            let scopes: [CodexCostScope] = [.creator, .allLocal, .directory]
            let summaries = scopes.enumerated().map { index, scope in
                CostSummaryView(items: index == 0 ? items : [items[0], items[2]], scope: scope, tint: .blue)
                    .frame(width: 270)
            }
            let sizes = summaries.map { NSHostingView(rootView: $0).fittingSize }
            #expect(sizes.allSatisfy { $0.width == 270 && $0.height == sizes.first?.height && $0.height > 0 })
            let daily = (1...30).map { day in
                CostUsageDailyReport.Entry(
                    date: String(format: "2026-09-%02d", day),
                    inputTokens: nil,
                    outputTokens: nil,
                    totalTokens: nil,
                    costUSD: Double(day),
                    modelsUsed: ["gpt-5"],
                    modelBreakdowns: nil)
            }
            let chart = CostHistoryChartMenuView(
                provider: .codex,
                daily: daily,
                totalCostUSD: 465,
                codexScope: .allLocal,
                hidePersonalInfo: true,
                width: 310)
            let chartSize = NSHostingView(rootView: chart.frame(width: 310)).fittingSize
            #expect(chartSize.height > 130 && chartSize.height < 400)
            guard let directory = ProcessInfo.processInfo.environment["CODEXBAR_MENU_CARD_PROOF_DIR"] else { return }
            let output = URL(fileURLWithPath: directory, isDirectory: true)
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            let preview = HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 12) {
                    ForEach(summaries.indices, id: \.self) { index in summaries[index] }
                }
                .padding(20)
                Self.panel(chart, scheme: .dark)
            }
            .background(Color(white: 0.16))
            .environment(\.colorScheme, .dark)
            try Self.render(preview, scheme: .dark, to: output.appendingPathComponent("codex-overview-month.png"))
        }
    }

    private static func panel(_ view: some View, scheme: ColorScheme) -> some View {
        view.frame(width: 310).padding(.vertical, 6)
            .background(
                Color(white: scheme == .dark ? 0.16 : 0.98),
                in: RoundedRectangle(cornerRadius: 14))
    }

    private static func render(_ content: some View, scheme: ColorScheme, to url: URL) throws {
        let hosting = NSHostingView(rootView: content.codexBarLocalized())
        hosting.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        let png = try #require(MenuRenderTestSupport.pngDataWithWindow(hosting: hosting))
        try png.write(to: url)
    }
}
