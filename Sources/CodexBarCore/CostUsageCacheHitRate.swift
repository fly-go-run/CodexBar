import Foundation

extension CostUsageTokenSnapshot {
    /// Share of prompt tokens served from the prompt cache.
    ///
    /// Logs come in two shapes. Codex counts cached input inside input, so its total is `input + output`.
    /// Claude and Antigravity record cache reads and writes beside uncached input (Antigravity also adds
    /// reasoning to the total), so prompt tokens are `input + read + write`. Where both readings fit, the
    /// cache counts are zero and they agree. Days whose counts fit neither are left out.
    public static func cacheHitRate(_ entries: some Sequence<CostUsageDailyReport.Entry>) -> Double? {
        var read = 0
        var prompt = 0
        for entry in entries {
            guard let input = entry.inputTokens, let output = entry.outputTokens else { continue }
            let entryRead = entry.cacheReadTokens ?? 0
            let inputIncludesCache = entry.totalTokens == input + output
            let entryPrompt = inputIncludesCache ? input : input + entryRead + (entry.cacheCreationTokens ?? 0)
            guard entryPrompt > 0, entryRead >= 0, entryRead <= entryPrompt else { continue }
            read += entryRead
            prompt += entryPrompt
        }
        guard prompt > 0 else { return nil }
        return Double(read) / Double(prompt)
    }

    public func cacheHitRate(forLastDays days: Int, calendar: Calendar = .current) -> Double? {
        Self.cacheHitRate(CostReportingPeriod.rolling(days: max(1, days))
            .entries(self.daily, now: self.updatedAt, calendar: calendar))
    }

    /// Daily rows are the finest grain that keeps cache counts, so a quota window takes every day it touches.
    public func cacheHitRate(from start: Date, to end: Date, calendar: Calendar = .current) -> Double? {
        let first = CostUsageLocalDay.key(from: start, calendar: calendar)
        let last = CostUsageLocalDay.key(from: min(end, self.updatedAt), calendar: calendar)
        return Self.cacheHitRate(self.daily.filter { entry in
            guard let day = Self.localDayKey(for: entry.date, calendar: calendar) else { return false }
            return day >= first && day <= last
        })
    }
}
