import Foundation
import Testing
@testable import CodexBarCore

struct AntigravityQuotaTitleCollisionTests {
    @Test
    func `two gemini groups keep their own names instead of sharing one title`() throws {
        let json = """
        {
          "response": {
            "groups": [
              {
                "displayName": "Gemini Alpha Models",
                "buckets": [
                  { "bucketId": "gemini-5h", "displayName": "Five Hour Limit",
                    "remaining": { "remainingFraction": 0.91 } },
                  { "bucketId": "gemini-weekly", "displayName": "Weekly Limit",
                    "remaining": { "remainingFraction": 0.97 } }
                ]
              },
              {
                "displayName": "Gemini Beta Models",
                "buckets": [
                  { "bucketId": "gemini-beta-weekly", "displayName": "Weekly Limit",
                    "remaining": { "remainingFraction": 1 } }
                ]
              }
            ]
          }
        }
        """
        let usage = try AntigravityStatusProbe.parseQuotaSummaryResponse(Data(json.utf8)).toUsageSnapshot()
        let titles = try #require(usage.extraRateWindows).map(\.title)

        #expect(titles == [
            "Gemini Alpha Models 5-hour",
            "Gemini Alpha Models weekly",
            "Gemini Beta Models weekly",
        ])
    }

    @Test
    func `two weekly buckets in one group fall back to the bucket names`() throws {
        let json = """
        {
          "response": {
            "groups": [
              {
                "displayName": "Gemini Models",
                "buckets": [
                  { "bucketId": "gemini-weekly", "displayName": "Weekly Limit",
                    "remaining": { "remainingFraction": 0.5 } },
                  { "bucketId": "gemini-extra-weekly", "displayName": "Extra Weekly Limit",
                    "remaining": { "remainingFraction": 0.8 } }
                ]
              }
            ]
          }
        }
        """
        let usage = try AntigravityStatusProbe.parseQuotaSummaryResponse(Data(json.utf8)).toUsageSnapshot()
        let titles = try #require(usage.extraRateWindows).map(\.title)

        #expect(titles == ["Gemini Models Weekly Limit", "Gemini Models Extra Weekly Limit"])
        #expect(Set(titles).count == titles.count)
    }

    @Test
    func `distinct families keep the short titles`() throws {
        let usage = try AntigravityStatusProbe.parseQuotaSummaryResponse(
            Data(antigravityQuotaSummaryJSON().utf8)).toUsageSnapshot()
        let titles = try #require(usage.extraRateWindows).map(\.title)

        #expect(titles == ["Gemini 5-hour", "Gemini weekly", "Claude/GPT 5-hour", "Claude/GPT weekly"])
    }
}
