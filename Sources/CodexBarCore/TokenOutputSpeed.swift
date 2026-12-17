import Foundation

/// One model API request reconstructed from local session logs.
///
/// `startedAt` is when the response's first output began streaming and `completedAt` is when its last
/// content block was written, so the derived rate is generation speed: the wait for the first token
/// (queueing, prompt processing) and tool runs between requests are left out.
public struct TokenOutputSpeedSample: Sendable, Equatable {
    public let model: String
    public let outputTokens: Int
    public let startedAt: Date
    public let completedAt: Date

    public init(model: String, outputTokens: Int, startedAt: Date, completedAt: Date) {
        self.model = model
        self.outputTokens = outputTokens
        self.startedAt = startedAt
        self.completedAt = completedAt
    }

    public var durationSeconds: TimeInterval {
        self.completedAt.timeIntervalSince(self.startedAt)
    }

    /// Tiny responses are dominated by latency and stalled requests by retries; neither says
    /// anything useful about generation speed.
    var isMeasurable: Bool {
        self.outputTokens >= TokenOutputSpeedSnapshot.minimumOutputTokens
            && self.durationSeconds >= 0.2
            && self.durationSeconds <= 600
    }
}

/// One model API request seen in the session logs, whether or not its output could be timed.
public struct TokenOutputSpeedRequest: Sendable, Equatable {
    public let model: String
    public let completedAt: Date
    /// Wait from sending the request to its first streamed token (time to first token); nil when the log
    /// does not date both ends.
    public let firstTokenSeconds: TimeInterval?
    /// Every prompt token the request sent, cached or not; nil when the log does not report it.
    public let promptTokens: Int?
    /// Prompt tokens served from the prompt cache.
    public let cacheReadTokens: Int?

    public init(
        model: String,
        completedAt: Date,
        firstTokenSeconds: TimeInterval? = nil,
        promptTokens: Int? = nil,
        cacheReadTokens: Int? = nil)
    {
        self.model = model
        self.completedAt = completedAt
        self.firstTokenSeconds = firstTokenSeconds
        self.promptTokens = promptTokens
        self.cacheReadTokens = cacheReadTokens
    }

    /// A wait past ten minutes is a stalled or retried request rather than latency.
    var measurableFirstTokenSeconds: TimeInterval? {
        self.firstTokenSeconds.flatMap { $0 > 0 && $0 <= 600 ? $0 : nil }
    }

    /// Cache reads and prompt size, when both are known and consistent.
    var measurableCache: (read: Int, prompt: Int)? {
        guard let prompt = self.promptTokens, let read = self.cacheReadTokens,
              prompt > 0, read >= 0, read <= prompt
        else { return nil }
        return (read, prompt)
    }
}

public struct TokenOutputSpeedSnapshot: Sendable, Equatable {
    public struct Bucket: Sendable, Equatable {
        public let model: String?
        /// Timed requests behind the rate.
        public let requestCount: Int
        /// Every request in the window, including the ones whose first token is unknown and the tiny ones.
        public let totalRequestCount: Int
        public let outputTokens: Int
        public let seconds: TimeInterval
        /// Median of the per-request rates: one stalled or unusually quick response does not move it.
        public let medianTokensPerSecond: Double
        /// Median wait for the first token over the same window's requests, timed or not; nil when none
        /// recorded it.
        public var medianFirstTokenSeconds: Double?
        /// Requests behind `medianFirstTokenSeconds`.
        public var firstTokenRequestCount = 0
        /// Prompt cache reads and prompt tokens over the window's requests that reported both.
        public var cacheReadTokens = 0
        public var cachePromptTokens = 0

        /// Share of prompt tokens served from the cache; nil when no request reported it.
        public var cacheHitRate: Double? {
            self.cachePromptTokens > 0 ? Double(self.cacheReadTokens) / Double(self.cachePromptTokens) : nil
        }

        /// Duration-weighted, so long responses count proportionally to the time they took.
        public var tokensPerSecond: Double {
            self.seconds > 0 ? Double(self.outputTokens) / self.seconds : 0
        }
    }

    static let minimumOutputTokens = 20
    public static let recentPeriodSeconds: TimeInterval = 10 * 60
    public static let recentPeriodCount = 12

    public let windowSeconds: TimeInterval
    /// Per-model buckets over the whole window, largest output first.
    public let models: [Bucket]
    /// All models over the trailing hour; nil when there were no measurable requests.
    public let lastHour: Bucket?
    /// Per-model buckets over the trailing hour, largest output first.
    public let lastHourModels: [Bucket]
    /// Per-model rate in the most recent ten-minute periods that had requests, oldest first, at most
    /// `recentPeriodCount` of them. Idle periods are skipped, so bursty use still reads as one continuous trend.
    public let recentRates: [String: [Double]]
    /// Per-model median wait for the first token over the same kind of periods, oldest first.
    public let recentFirstTokens: [String: [Double]]
    /// Per-model prompt cache hit rate (0...1) over the same kind of periods, oldest first.
    public let recentCacheHitRates: [String: [Double]]
    /// Every request in the window across all models, timed or not.
    public let requestCount: Int
    /// Every request in the trailing hour across all models, timed or not.
    public let lastHourRequestCount: Int
    public let updatedAt: Date

    /// `requests` lists every request, timed or not; nil counts only the samples.
    public init(
        samples: [TokenOutputSpeedSample],
        requests: [TokenOutputSpeedRequest]? = nil,
        now: Date,
        windowSeconds: TimeInterval = 24 * 60 * 60)
    {
        func inWindow(_ completedAt: Date, _ seconds: TimeInterval) -> Bool {
            completedAt <= now && now.timeIntervalSince(completedAt) <= seconds
        }
        let measurable = samples.filter { $0.isMeasurable && inWindow($0.completedAt, windowSeconds) }
        let requests = requests ?? samples.map { TokenOutputSpeedRequest(model: $0.model, completedAt: $0.completedAt) }
        let allRequests = requests.filter { inWindow($0.completedAt, windowSeconds) }
        let recentRequests = allRequests.filter { inWindow($0.completedAt, 60 * 60) }
        self.windowSeconds = windowSeconds
        self.updatedAt = now
        self.requestCount = allRequests.count
        self.lastHourRequestCount = recentRequests.count
        self.models = Self.modelBuckets(measurable, requests: allRequests)
        let recent = measurable.filter { inWindow($0.completedAt, 60 * 60) }
        self.lastHour = recent.isEmpty
            ? nil
            : Self.bucket(model: nil, samples: recent, requests: recentRequests)
        self.lastHourModels = Self.modelBuckets(recent, requests: recentRequests)
        self.recentRates = Self.recentSeries(measurable, model: \.model, completedAt: \.completedAt, now: now) {
            let seconds = $0.reduce(0) { $0 + $1.durationSeconds }
            return seconds > 0 ? Double($0.reduce(0) { $0 + $1.outputTokens }) / seconds : nil
        }
        self.recentFirstTokens = Self.recentSeries(
            allRequests.filter { $0.measurableFirstTokenSeconds != nil },
            model: \.model,
            completedAt: \.completedAt,
            now: now)
        { Self.median($0.compactMap(\.measurableFirstTokenSeconds)) }
        self.recentCacheHitRates = Self.recentSeries(
            allRequests.filter { $0.measurableCache != nil },
            model: \.model,
            completedAt: \.completedAt,
            now: now)
        { Self.cacheHitRate($0) }
    }

    public var isEmpty: Bool {
        self.models.isEmpty
    }

    private static func modelBuckets(_ samples: [TokenOutputSpeedSample], requests: [TokenOutputSpeedRequest])
        -> [Bucket]
    {
        let requestsByModel = Dictionary(grouping: requests, by: \.model)
        return Dictionary(grouping: samples, by: \.model)
            .map { Self.bucket(model: $0.key, samples: $0.value, requests: requestsByModel[$0.key] ?? []) }
            .sorted { lhs, rhs in
                lhs.outputTokens != rhs.outputTokens ? lhs.outputTokens > rhs.outputTokens : lhs.model! < rhs.model!
            }
    }

    private static func bucket(
        model: String?,
        samples: [TokenOutputSpeedSample],
        requests: [TokenOutputSpeedRequest]) -> Bucket
    {
        let firstTokens = requests.compactMap(\.measurableFirstTokenSeconds)
        let caches = requests.compactMap(\.measurableCache)
        return Bucket(
            model: model,
            requestCount: samples.count,
            totalRequestCount: max(requests.count, samples.count),
            outputTokens: samples.reduce(0) { $0 + $1.outputTokens },
            seconds: samples.reduce(0) { $0 + $1.durationSeconds },
            medianTokensPerSecond: self.median(samples.map { Double($0.outputTokens) / $0.durationSeconds }) ?? 0,
            medianFirstTokenSeconds: self.median(firstTokens),
            firstTokenRequestCount: firstTokens.count,
            cacheReadTokens: caches.reduce(0) { $0 + $1.read },
            cachePromptTokens: caches.reduce(0) { $0 + $1.prompt })
    }

    private static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }

    /// Token-weighted, so a long prompt counts for its size.
    private static func cacheHitRate(_ requests: [TokenOutputSpeedRequest]) -> Double? {
        let caches = requests.compactMap(\.measurableCache)
        let prompt = caches.reduce(0) { $0 + $1.prompt }
        return prompt > 0 ? Double(caches.reduce(0) { $0 + $1.read }) / Double(prompt) : nil
    }

    /// One value per model and ten-minute period, for the most recent `recentPeriodCount` periods that had items.
    private static func recentSeries<Item>(
        _ items: [Item],
        model: KeyPath<Item, String>,
        completedAt: KeyPath<Item, Date>,
        now: Date,
        value: ([Item]) -> Double?) -> [String: [Double]]
    {
        Dictionary(grouping: items) { $0[keyPath: model] }.mapValues { modelItems in
            let periods = Dictionary(grouping: modelItems) {
                Int(now.timeIntervalSince($0[keyPath: completedAt]) / Self.recentPeriodSeconds)
            }
            return periods.keys.sorted().prefix(Self.recentPeriodCount).reversed()
                .compactMap { periods[$0].flatMap(value) }
        }
    }
}

/// Scans recent Claude Code / Codex session logs for per-request output speed.
///
/// Only files modified inside the window are read. Each file keeps its parser state and the byte
/// offset it has been parsed up to, so a refresh only parses what was appended to the sessions being
/// written (a shrunk, replaced or rewritten file is parsed again from the start).
public final class TokenOutputSpeedScanner: @unchecked Sendable {
    public static let shared = TokenOutputSpeedScanner()

    /// Only the parser for the file's provider is ever used; the other stays empty.
    private struct ParserState {
        var claude = ClaudeSessionParser()
        var codex = CodexSessionParser()

        func samples(for provider: UsageProvider) -> [TokenOutputSpeedSample] {
            provider == .codex ? self.codex.samples : self.claude.samples
        }

        func requests(for provider: UsageProvider) -> [TokenOutputSpeedRequest] {
            provider == .codex ? self.codex.allRequests : self.claude.allRequests
        }
    }

    private struct CachedFile {
        let fileID: String
        let size: Int
        let modifiedAt: Date
        /// End of the last complete line that was parsed; a half-written tail is retried next time.
        let committedOffset: Int64
        /// The last bytes before `committedOffset`: proof, before resuming, that what was parsed is still there.
        let tailFingerprint: Data
        let parser: ParserState
    }

    private struct SessionFile {
        let url: URL
        let size: Int
        let modifiedAt: Date
        let fileID: String
    }

    /// Lines past these caps are skipped, like the cost scanner does. Claude lines carry base64 images
    /// and tool output of a few MB; Codex lines only need the fields at the start of the line.
    static let defaultClaudeMaxLineBytes = 8 * 1024 * 1024
    static let defaultCodexMaxLineBytes = 1024 * 1024

    private let claudeMaxLineBytes: Int
    private let codexMaxLineBytes: Int
    private let lock = NSLock()
    private var caches: [UsageProvider: [String: CachedFile]] = [:]
    private var bytesParsed: Int64 = 0

    public init() {
        self.claudeMaxLineBytes = Self.defaultClaudeMaxLineBytes
        self.codexMaxLineBytes = Self.defaultCodexMaxLineBytes
    }

    init(claudeMaxLineBytes: Int, codexMaxLineBytes: Int) {
        self.claudeMaxLineBytes = claudeMaxLineBytes
        self.codexMaxLineBytes = codexMaxLineBytes
    }

    /// Throws `CancellationError` when the surrounding task is cancelled; a file that was being
    /// parsed at that moment is dropped from the cache rather than left half-updated.
    public func snapshot(
        provider: UsageProvider,
        codexHomePath: String? = nil,
        codexCreator: CodexSessionCreator? = nil,
        claudeProjectsRoots: [URL]? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        now: Date = Date(),
        windowSeconds: TimeInterval = 24 * 60 * 60) throws -> TokenOutputSpeedSnapshot?
    {
        let roots: [URL]
        switch provider {
        case .claude:
            roots = claudeProjectsRoots ?? ClaudeConfigPaths.costProjectsRoots(environment: environment)
        case .codex:
            roots = Self.codexSessionsRoots(codexHomePath: codexHomePath, environment: environment)
        case .antigravity:
            // Antigravity keeps requests in SQLite conversation stores rather than JSONL session logs.
            let records = try AntigravityLocalReader.speedRecords(
                context: .init(environment: environment),
                since: now.addingTimeInterval(-windowSeconds),
                checkCancellation: { try Task.checkCancellation() })
            let snapshot = TokenOutputSpeedSnapshot(
                samples: records.samples,
                requests: records.requests,
                now: now,
                windowSeconds: windowSeconds)
            return snapshot.isEmpty ? nil : snapshot
        }

        let cutoff = now.addingTimeInterval(-windowSeconds)
        let files = try Self.recentJSONLFiles(roots: roots, modifiedSince: cutoff)
        self.evictFiles(for: provider, keeping: Set(files.map(\.url.path)))
        var samples: [TokenOutputSpeedSample] = []
        var requests: [TokenOutputSpeedRequest] = []
        for file in files {
            try Task.checkCancellation()
            let parser = try self.parsed(file, provider: provider)
            if provider == .codex, let codexCreator, parser.codex.creator != codexCreator { continue }
            samples.append(contentsOf: parser.samples(for: provider))
            requests.append(contentsOf: parser.requests(for: provider))
        }
        let snapshot = TokenOutputSpeedSnapshot(
            samples: samples,
            requests: requests,
            now: now,
            windowSeconds: windowSeconds)
        return snapshot.isEmpty ? nil : snapshot
    }

    /// Number of session files with retained parser state (for tests).
    func cachedFileCount(for provider: UsageProvider) -> Int {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.caches[provider]?.count ?? 0
    }

    /// Total bytes handed to the parsers since creation (for tests).
    var totalBytesParsed: Int64 {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.bytesParsed
    }

    private func evictFiles(for provider: UsageProvider, keeping paths: Set<String>) {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard let cache = self.caches[provider] else { return }
        self.caches[provider] = cache.filter { paths.contains($0.key) }
    }

    /// The file's parser state after reading what was appended since the last scan; an empty state when the
    /// file cannot be read.
    private func parsed(_ file: SessionFile, provider: UsageProvider) throws -> ParserState {
        let key = file.url.path
        // Taken out of the cache while it is mutated so the parser state is not copied.
        self.lock.lock()
        let cached = self.caches[provider]?.removeValue(forKey: key)
        self.lock.unlock()

        if let cached, cached.fileID == file.fileID, cached.size == file.size, cached.modifiedAt == file.modifiedAt {
            self.store(cached, provider: provider, key: key)
            return cached.parser
        }

        var parser: ParserState
        var offset: Int64 = 0
        if let cached, cached.fileID == file.fileID, file.size > cached.size, cached.committedOffset <= file.size,
           Self.tailFingerprint(of: file.url, endingAt: cached.committedOffset) == cached.tailFingerprint
        {
            parser = cached.parser
            offset = cached.committedOffset
        } else {
            parser = ParserState()
        }

        let isCodex = provider == .codex
        let maxLineBytes = isCodex ? self.codexMaxLineBytes : self.claudeMaxLineBytes
        let committed: Int64
        do {
            committed = try CostUsageJsonl.scan(
                fileURL: file.url,
                offset: offset,
                maxLineBytes: maxLineBytes,
                prefixBytes: maxLineBytes,
                checkCancellation: { try Task.checkCancellation() },
                onLine: { line in
                    guard !line.bytes.isEmpty else { return }
                    if isCodex {
                        parser.codex.consume(line: line.bytes, truncated: line.wasTruncated)
                    } else {
                        parser.claude.consume(line: line.bytes, truncated: line.wasTruncated)
                    }
                })
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return ParserState()
        }

        self.lock.lock()
        self.bytesParsed += max(0, committed - offset)
        self.lock.unlock()
        self.store(
            CachedFile(
                fileID: file.fileID,
                size: file.size,
                modifiedAt: file.modifiedAt,
                committedOffset: committed,
                tailFingerprint: Self.tailFingerprint(of: file.url, endingAt: committed) ?? Data(),
                parser: parser),
            provider: provider,
            key: key)
        return parser
    }

    private func store(_ file: CachedFile, provider: UsageProvider, key: String) {
        self.lock.lock()
        self.caches[provider, default: [:]][key] = file
        self.lock.unlock()
    }

    // MARK: - Roots

    static func codexSessionsRoots(codexHomePath: String?, environment: [String: String]) -> [URL] {
        let home = CodexHomeScope.normalizedHomePath(codexHomePath).map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? CodexHomeScope.ambientHomeURL(env: environment)
        var options = CostUsageScanner.Options()
        options.codexSessionsRoot = CodexHomeScope.sessionsRoot(home: home)
        return CostUsageScanner.codexSessionsRoots(options: options)
    }

    private static func recentJSONLFiles(roots: [URL], modifiedSince cutoff: Date) throws -> [SessionFile] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]
        var files: [SessionFile] = []
        var seen: Set<String> = []
        for root in roots {
            guard let enumerator = FileManager.default.enumerator(
                at: root,
                includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles])
            else { continue }
            for case let url as URL in enumerator where url.pathExtension == "jsonl" {
                try Task.checkCancellation()
                guard let values = try? url.resourceValues(forKeys: Set(keys)),
                      values.isRegularFile == true,
                      let modifiedAt = values.contentModificationDate,
                      modifiedAt >= cutoff,
                      seen.insert(url.resolvingSymlinksInPath().path).inserted
                else { continue }
                files.append(SessionFile(
                    url: url,
                    size: values.fileSize ?? 0,
                    modifiedAt: modifiedAt,
                    fileID: Self.fileID(of: url)))
            }
        }
        return files
    }

    static let tailFingerprintLength = 256

    /// Up to 256 bytes ending at `offset`; nil when they cannot be read (the file shrank or vanished).
    /// A same-inode file that grew can still have been truncated and rewritten, which this exposes.
    private static func tailFingerprint(of url: URL, endingAt offset: Int64) -> Data? {
        guard offset > 0 else { return Data() }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let length = min(Int64(Self.tailFingerprintLength), offset)
        do {
            try handle.seek(toOffset: UInt64(offset - length))
            let data = try handle.read(upToCount: Int(length)) ?? Data()
            return data.count == Int(length) ? data : nil
        } catch {
            return nil
        }
    }

    /// Device + inode, so a log that was replaced by another file at the same path starts over.
    private static func fileID(of url: URL) -> String {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return "" }
        return "\(info.st_dev):\(info.st_ino)"
    }

    // MARK: - Whole-file parsing

    /// Parses a complete log held in memory; the incremental scanner feeds the same parsers line by line.
    static func parseClaudeSession(_ data: Data) -> [TokenOutputSpeedSample] {
        var parser = ClaudeSessionParser()
        self.forEachLine(in: data) { parser.consume(line: $0, truncated: false) }
        return parser.samples
    }

    static func parseCodexSession(_ data: Data) -> [TokenOutputSpeedSample] {
        var parser = CodexSessionParser()
        self.forEachLine(in: data) { parser.consume(line: $0, truncated: false) }
        return parser.samples
    }

    private static func forEachLine(in data: Data, _ body: (Data) -> Void) {
        data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            guard let base = buffer.baseAddress else { return }
            var lineStart = 0
            let count = buffer.count
            while lineStart < count {
                let remaining = count - lineStart
                let lineEnd: Int = if let newline = memchr(base + lineStart, 0x0A, remaining) {
                    base.distance(to: UnsafeRawPointer(newline))
                } else {
                    count
                }
                if lineEnd > lineStart {
                    body(Data(
                        bytesNoCopy: UnsafeMutableRawPointer(mutating: base + lineStart),
                        count: lineEnd - lineStart,
                        deallocator: .none))
                }
                lineStart = lineEnd + 1
            }
        }
    }
}
