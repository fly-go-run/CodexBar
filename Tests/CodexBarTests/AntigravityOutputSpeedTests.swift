import Foundation
import Testing
@testable import CodexBar
@testable import CodexBarCore

struct AntigravityOutputSpeedTests {
    @Test
    func `timed turns become output speed samples that count reasoning as output`() throws {
        let fixture = try AntigravityLocalFixture()
        try fixture.database(blobs: [
            AntigravityLocalFixture.blob(
                model: "fixture-model-a",
                output: 3000,
                reasoning: 1000,
                response: "r1",
                seconds: 1_787_831_000,
                firstTokenSeconds: 6.5,
                generationSeconds: 40),
            // Untimed turns still count as requests.
            AntigravityLocalFixture.blob(model: "fixture-model-a", response: "r2", seconds: 1_787_831_100),
            // Outside the window.
            AntigravityLocalFixture.blob(
                model: "fixture-model-a",
                response: "r3",
                seconds: 1_787_700_000,
                firstTokenSeconds: 1,
                generationSeconds: 10),
        ])

        let records = try AntigravityLocalReader.speedRecords(
            context: fixture.context,
            since: AntigravityLocalFixture.now.addingTimeInterval(-24 * 60 * 60))

        #expect(records.requests.count == 2)
        // The recorded wait for the first token stays on the request, timed or not.
        #expect(records.requests.map(\.firstTokenSeconds) == [6.5, nil])
        let sample = try #require(records.samples.first)
        #expect(records.samples.count == 1)
        #expect(sample.model == "fixture-model-a")
        #expect(sample.outputTokens == 4000)
        #expect(abs(sample.durationSeconds - 40) < 0.001)
        #expect(abs(sample.startedAt.timeIntervalSince1970 - (1_787_831_000.25 + 6.5)) < 0.001)

        let snapshot = TokenOutputSpeedSnapshot(
            samples: records.samples,
            requests: records.requests,
            now: AntigravityLocalFixture.now)
        let bucket = try #require(snapshot.models.first)
        #expect(abs(bucket.tokensPerSecond - 100) < 0.001)
        #expect(bucket.totalRequestCount == 2)
        #expect(bucket.medianFirstTokenSeconds == 6.5)
        #expect(bucket.firstTokenRequestCount == 1)
    }

    @Test
    func `a repeated response is one request`() throws {
        let fixture = try AntigravityLocalFixture()
        let blob = AntigravityLocalFixture.blob(
            output: 500, reasoning: 0, response: "same", seconds: 1_787_831_000, generationSeconds: 5)
        try fixture.database("session-a", blobs: [blob, blob])

        let records = try AntigravityLocalReader.speedRecords(
            context: fixture.context,
            since: AntigravityLocalFixture.now.addingTimeInterval(-3600))

        #expect(records.requests.count == 1)
        #expect(records.samples.count == 1)
    }

    @Test
    func `scanner publishes antigravity speed from the local stores`() throws {
        let fixture = try AntigravityLocalFixture()
        try fixture.database(blobs: [
            AntigravityLocalFixture.blob(
                output: 900, reasoning: 100, response: "r1", seconds: 1_787_831_500, generationSeconds: 10),
        ])

        let snapshot = try #require(try TokenOutputSpeedScanner().snapshot(
            provider: .antigravity,
            environment: fixture.environment,
            now: AntigravityLocalFixture.now))

        #expect(abs((snapshot.models.first?.tokensPerSecond ?? 0) - 100) < 0.001)
        #expect(snapshot.lastHour != nil)
    }

    @Test
    func `gemini model names keep the version before the variant`() {
        #expect(UsageMenuCardView.Model.tokenSpeedModelName("gemini-3-pro") == "Gemini 3 Pro")
        #expect(UsageMenuCardView.Model.tokenSpeedModelName("gemini-2-5-flash") == "Gemini 2.5 Flash")
        #expect(UsageMenuCardView.Model.tokenSpeedModelName("claude-opus-4-1") == "Opus 4.1")
    }
}
