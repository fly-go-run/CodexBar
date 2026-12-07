import AppKit
import CodexBarCore
import SwiftUI
import Testing
@testable import CodexBar

@MainActor
struct InlineUsageDashboardLayoutTests {
    @Test(arguments: AppLanguage.allCases.filter { $0 != .system })
    func `localized statistic headings reserve their full wrapped height`(language: AppLanguage) {
        CodexBarLocalizationOverride.$appLanguage.withValue(language.rawValue) {
            let title = L("Estimated: %@", L("%@ tokens", L("Current window")))
            let columnWidth: CGFloat = 130
            let proposal = CGSize(width: columnWidth, height: .greatestFiniteMagnitude)
            let fullTitleHeight = NSHostingController(rootView: Text(title).font(.caption2)
                .fixedSize(horizontal: false, vertical: true)).sizeThatFits(in: proposal).height
            let shortTitleHeight = NSHostingController(rootView: Text("X").font(.caption2))
                .sizeThatFits(in: proposal).height
            let dashboardProposal = CGSize(width: columnWidth * 2 + 8, height: .greatestFiniteMagnitude)
            let shortHeight = NSHostingController(rootView: InlineUsageDashboardContent(model: Self.model(title: "X")))
                .sizeThatFits(in: dashboardProposal).height
            let fullHeight = NSHostingController(rootView: InlineUsageDashboardContent(model: Self.model(title: title)))
                .sizeThatFits(in: dashboardProposal).height

            #expect(
                fullHeight - shortHeight >= fullTitleHeight - shortTitleHeight - 1,
                "\(language.rawValue): the heading must fit without truncation")
            if language == .english {
                #expect(fullTitleHeight > shortTitleHeight)
            }
        }
    }

    @Test
    func `render synthetic statistics proof when requested`() throws {
        guard let path = ProcessInfo.processInfo.environment["CODEXBAR_MENU_CARD_PROOF_DIR"] else { return }
        try CodexBarLocalizationOverride.$appLanguage.withValue("en") {
            let title = L("Estimated: %@", L("%@ tokens", L("Current window")))
            let content = VStack(alignment: .leading, spacing: 12) {
                Text("Codex statistics · synthetic").font(.headline)
                InlineUsageDashboardContent(model: Self.model(title: title))
            }
            .padding(14)
            .frame(width: 296)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, .light)
            let renderer = ImageRenderer(content: content)
            renderer.scale = 2
            let image = try #require(renderer.cgImage)
            let data = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            let directory = URL(fileURLWithPath: path, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: directory.appendingPathComponent("statistics.png"))
        }
    }

    @Test
    func `render speed card metrics proof when requested`() throws {
        guard let path = ProcessInfo.processInfo.environment["CODEXBAR_MENU_CARD_PROOF_DIR"] else { return }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var samples: [TokenOutputSpeedSample] = []
        var requests: [TokenOutputSpeedRequest] = []
        for (model, rate) in [("claude-opus-5-5", 105.0), ("claude-sonnet-5-5", 160.0)] {
            for index in 0..<36 {
                let end = now.addingTimeInterval(-Double(index) * 200 - 30)
                let tokens = Int(rate * 10 * (1 + sin(Double(index)) * 0.08))
                samples.append(.init(model: model, outputTokens: tokens, startedAt: end - 10, completedAt: end))
                let hit = index == 9 ? 600 : 970 + index % 3 * 10
                requests.append(.init(
                    model: model,
                    completedAt: end,
                    firstTokenSeconds: 1 + Double(index % 5) * 0.15 + (index == 14 ? 1.5 : 0),
                    promptTokens: 1000,
                    cacheReadTokens: hit))
            }
        }
        let snapshot = TokenOutputSpeedSnapshot(samples: samples, requests: requests, now: now)
        for language in ["zh-Hans", "en"] {
            try CodexBarLocalizationOverride.$appLanguage.withValue(language) {
                var summary = try #require(UsageMenuCardView.Model.tokenSpeedSummary(snapshot))
                summary.cacheHitPeriodLabel = "\(L("Last 30 days")) 98%"
                let content = VStack(alignment: .leading, spacing: 18) {
                    ForEach(TokenSpeedMetric.allCases, id: \.self) { metric in
                        InlineTokenSpeedRow(summary: summary, pinnedMetric: metric)
                    }
                }
                .padding(14)
                .frame(width: 310)
                .background(Color(nsColor: .windowBackgroundColor))
                .environment(\.colorScheme, .light)
                let renderer = ImageRenderer(content: content)
                renderer.scale = 2
                let image = try #require(renderer.cgImage)
                let data = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
                let directory = URL(fileURLWithPath: path, isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try data.write(to: directory.appendingPathComponent("speed-metrics-\(language).png"))
                }
        }
    }

    private static func model(title: String) -> InlineUsageDashboardModel {
        InlineUsageDashboardModel(
            accessibilityLabel: "Synthetic statistics",
            valueStyle: .tokens,
            kpis: [
                .init(title: L("Latest tokens"), value: "1K", emphasis: false),
                .init(title: title, value: "2K", emphasis: false),
            ],
            points: [],
            detailLines: [])
    }
}
