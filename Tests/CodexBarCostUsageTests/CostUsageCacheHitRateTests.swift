import Foundation
import Testing
@testable import CodexBarCore

struct CostUsageCacheHitRateTests {
    private static func entry(
        _ date: String,
        input: Int?,
        output: Int?,
        cacheRead: Int?,
        cacheCreation: Int? = nil,
        reasoning: Int? = nil,
        total: Int?) -> CostUsageDailyReport.Entry
    {
        CostUsageDailyReport.Entry(
            date: date,
            inputTokens: input,
            outputTokens: output,
            cacheReadTokens: cacheRead,
            cacheCreationTokens: cacheCreation,
            reasoningTokens: reasoning,
            totalTokens: total,
            costUSD: nil,
            modelsUsed: nil,
            modelBreakdowns: nil)
    }

    @Test
    func `claude counts cache reads and writes beside uncached input`() throws {
        // 100 uncached + 800 read + 100 written = 1000 prompt tokens.
        let rate = try #require(CostUsageTokenSnapshot.cacheHitRate([
            Self.entry("2026-12-07", input: 100, output: 50, cacheRead: 800, cacheCreation: 100, total: 1050),
        ]))
        #expect(abs(rate - 0.8) < 1e-9)
    }

    @Test
    func `antigravity adds reasoning to the total without counting it as prompt`() throws {
        let rate = try #require(CostUsageTokenSnapshot.cacheHitRate([
            Self.entry(
                "2026-12-07", input: 100, output: 50, cacheRead: 800, cacheCreation: 100, reasoning: 200, total: 1250),
        ]))
        #expect(abs(rate - 0.8) < 1e-9)
    }

    @Test
    func `codex counts cached input inside input`() throws {
        let rate = try #require(CostUsageTokenSnapshot.cacheHitRate([
            Self.entry("2026-12-07", input: 1000, output: 50, cacheRead: 900, total: 1050),
        ]))
        #expect(abs(rate - 0.9) < 1e-9)
    }

    @Test
    func `days are weighted by prompt size and malformed days are skipped`() throws {
        let rate = try #require(CostUsageTokenSnapshot.cacheHitRate([
            Self.entry("2026-12-05", input: 1000, output: 0, cacheRead: nil, total: 1000),
            Self.entry("2026-12-06", input: 3000, output: 0, cacheRead: 3000, total: 3000),
            Self.entry("2026-12-07", input: nil, output: nil, cacheRead: 10, total: 10),
            Self.entry("2026-12-07", input: 10, output: 0, cacheRead: 99, total: 10),
        ]))
        #expect(abs(rate - 0.75) < 1e-9)
    }

    @Test
    func `no prompt tokens yields no rate`() {
        #expect(CostUsageTokenSnapshot.cacheHitRate([]) == nil)
        #expect(CostUsageTokenSnapshot.cacheHitRate([
            Self.entry("2026-12-07", input: 0, output: 5, cacheRead: 0, total: 5),
        ]) == nil)
    }
}
