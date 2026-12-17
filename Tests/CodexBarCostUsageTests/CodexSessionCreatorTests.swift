import Foundation
import Testing
@testable import CodexBarCore
@testable import CodexBarTestSupport

struct CodexSessionCreatorTests {
    @Test
    func `two creators in one home stay separate across scans and cache reads`() async throws {
        let env = try CostUsageTestEnvironment()
        defer { env.cleanup() }
        let now = Date()
        let timestamp = env.isoString(for: now)
        for (id, amount) in [("first", 100), ("second", 200), ("", 400)] {
            let contents = try env.jsonl([
                ["type": "session_meta", "timestamp": timestamp, "payload": [
                    "id": "session-\(amount)", "creator_account_id": id, "cwd": env.root.path,
                ]],
                ["type": "turn_context", "timestamp": timestamp, "payload": ["model": "gpt-5"]],
                ["type": "event_msg", "timestamp": timestamp, "payload": [
                    "type": "token_count",
                    "info": ["last_token_usage": ["input_tokens": amount, "output_tokens": 10]],
                ]],
            ])
            _ = try env.writeCodexSessionFile(day: now, filename: "session-\(amount).jsonl", contents: contents)
        }
        let options = CostUsageScanner.Options(
            codexSessionsRoot: env.codexSessionsRoot,
            cacheRoot: env.cacheRoot,
            codexTraceDatabaseURL: env.root.appendingPathComponent("missing.sqlite"))
        let fetcher = CostUsageFetcher(scannerOptions: options)
        let first = try #require(CodexSessionCreator(accountID: " first "))
        let second = try #require(CodexSessionCreator(accountID: "second"))
        let live = try await fetcher.loadTokenSnapshot(
            provider: .codex, environment: [:], now: now, codexCreator: first, allowPricingRefresh: false)
        #expect(live.sessionTokens == 110)
        #expect(live.projects.first?.totalTokens == 110)
        #expect(live.sessions.map(\.sessionID) == ["session-100"])
        #expect(live.quotaSlices.count == 1)
        let cached = await fetcher.loadCachedCodexTokenSnapshotResult(
            now: now, codexCreator: second, environment: [:])
        #expect(cached?.snapshot.sessionTokens == 210)
        #expect(cached?.snapshot.sessions.map(\.sessionID) == ["session-200"])
        let activity = await fetcher.loadCachedCodexTokenActivity(now: now, codexCreator: second, maximumDays: 30)
        #expect(activity?.daily.first?.totalTokens == 210)
        let all = await fetcher.loadCachedCodexTokenSnapshotResult(now: now, environment: [:])
        #expect(all?.snapshot.sessionTokens == 730)
        let unknown = await fetcher.loadCachedCodexTokenSnapshotResult(
            now: now, codexCreator: CodexSessionCreator(accountID: "absent"), environment: [:])
        #expect(unknown?.snapshot.daily.isEmpty == true)
        #expect(CodexSessionCreator(accountID: "  ") == nil)
    }
}
