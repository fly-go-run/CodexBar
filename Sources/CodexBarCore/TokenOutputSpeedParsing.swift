import Foundation

/// The few fields the speed parsers need from a session log line, read without decoding the line.
struct TokenSpeedLineFields {
    var type: String?
    var timestamp: String?
    /// Claude Code's line identity and the line it follows, which link a response to the prompt that sent it.
    var uuid: String?
    var parentUUID: String?
    var hasPayloadObject = false
    var payloadType: String?
    var payloadRole: String?
    var payloadModel: String?
}

/// Single-pass, allocation-free reader for the top-level `type` / `timestamp` / `uuid` / `parentUuid` strings and the
/// `payload.type` / `payload.role` / `payload.model` strings of one JSON object line. Session logs hold
/// huge tool outputs and base64 images that the speed parsers never look at, so skipping the generic
/// JSON decode for them is most of the scan cost.
enum TokenSpeedLineExtractor {
    /// Returns nil when the line cannot be read this way (not an object, unbalanced, or a field of
    /// interest contains escapes or invalid UTF-8); callers then fall back to a full decode so results
    /// stay identical. With `allowIncomplete` a line cut off at the byte cap still yields the fields
    /// seen before the cut.
    static func extract(_ bytes: UnsafeBufferPointer<UInt8>, allowIncomplete: Bool) -> TokenSpeedLineFields? {
        var reader = Reader(bytes: bytes)
        return reader.run(allowIncomplete: allowIncomplete)
    }

    private struct Reader {
        enum TopKey {
            case type, timestamp, payload, uuid, parentUUID, other

            var bit: UInt8 {
                switch self {
                case .type: 0
                case .timestamp: 2
                case .payload: 3
                case .uuid: 4
                case .parentUUID: 5
                case .other: 7
                }
            }
        }

        enum PayloadKey {
            case type, role, model, other

            var bit: UInt8 {
                switch self {
                case .type: 0
                case .role: 1
                case .model: 2
                case .other: 7
                }
            }
        }

        enum StringResult { case read, unterminated, unreadable }

        let bytes: UnsafeBufferPointer<UInt8>
        var index = 0
        var depth = 0
        var expectTopKey = true
        var topKey = TopKey.other
        var inPayload = false
        var expectPayloadKey = false
        var payloadKey = PayloadKey.other
        /// Bit sets of recognized keys already seen at this level. JSONSerialization keeps the last of
        /// duplicate keys, so a repeat sends the line to the full decoder instead of guessing.
        var seenTopKeys: UInt8 = 0
        var seenPayloadKeys: UInt8 = 0
        var fields = TokenSpeedLineFields()

        init(bytes: UnsafeBufferPointer<UInt8>) {
            self.bytes = bytes
        }

        mutating func run(allowIncomplete: Bool) -> TokenSpeedLineFields? {
            let count = self.bytes.count
            while self.index < count, Self.isWhitespace(self.bytes[self.index]) {
                self.index += 1
            }
            guard self.index < count, self.bytes[self.index] == 0x7B else { return nil }
            self.index += 1
            self.depth = 1

            while self.index < count {
                let byte = self.bytes[self.index]
                switch byte {
                case 0x22:
                    switch self.readString() {
                    case .read: break
                    case .unterminated: return allowIncomplete ? self.fields : nil
                    case .unreadable: return nil
                    }
                    continue
                case 0x7B, 0x5B:
                    self.open(isObject: byte == 0x7B)
                case 0x7D, 0x5D:
                    self.depth -= 1
                    if self.depth == 1 { self.inPayload = false }
                    if self.depth == 0 { return self.fields }
                case 0x2C:
                    self.comma()
                default:
                    break
                }
                self.index += 1
            }
            return allowIncomplete ? self.fields : nil
        }

        private mutating func open(isObject: Bool) {
            self.depth += 1
            if self.depth == 2, isObject, self.topKey == .payload, !self.expectTopKey {
                self.inPayload = true
                self.expectPayloadKey = true
                self.payloadKey = .other
                self.seenPayloadKeys = 0
                self.fields.hasPayloadObject = true
            }
        }

        private mutating func comma() {
            if self.depth == 1 {
                self.expectTopKey = true
                self.topKey = .other
            } else if self.depth == 2, self.inPayload {
                self.expectPayloadKey = true
                self.payloadKey = .other
            }
        }

        /// Consumes the string starting at `index` and leaves `index` just past its closing quote.
        private mutating func readString() -> StringResult {
            let count = self.bytes.count
            var end = self.index + 1
            var hasEscape = false
            while end < count {
                let current = self.bytes[end]
                if current == 0x5C {
                    hasEscape = true
                    end += 2
                    continue
                }
                if current == 0x22 { break }
                end += 1
            }
            guard end < count else { return .unterminated }
            let range = (self.index + 1)..<end
            let readable = if self.depth == 1 {
                self.topString(range, hasEscape: hasEscape)
            } else if self.depth == 2, self.inPayload {
                self.payloadString(range, hasEscape: hasEscape)
            } else {
                true
            }
            guard readable else { return .unreadable }
            self.index = end + 1
            return .read
        }

        private mutating func topString(_ range: Range<Int>, hasEscape: Bool) -> Bool {
            if self.expectTopKey {
                guard !hasEscape else { return false }
                self.topKey = self.classifyTop(range)
                self.expectTopKey = false
                guard self.topKey != .other else { return true }
                let bit = UInt8(1) << self.topKey.bit
                defer { self.seenTopKeys |= bit }
                return self.seenTopKeys & bit == 0
            }
            guard self.topKey != .other, self.topKey != .payload else { return true }
            guard !hasEscape, let value = self.string(range) else { return false }
            switch self.topKey {
            case .type: self.fields.type = value
            case .timestamp: self.fields.timestamp = value
            case .uuid: self.fields.uuid = value
            case .parentUUID: self.fields.parentUUID = value
            case .payload, .other: break
            }
            return true
        }

        private mutating func payloadString(_ range: Range<Int>, hasEscape: Bool) -> Bool {
            if self.expectPayloadKey {
                guard !hasEscape else { return false }
                self.payloadKey = self.classifyPayload(range)
                self.expectPayloadKey = false
                guard self.payloadKey != .other else { return true }
                let bit = UInt8(1) << self.payloadKey.bit
                defer { self.seenPayloadKeys |= bit }
                return self.seenPayloadKeys & bit == 0
            }
            guard self.payloadKey != .other else { return true }
            guard !hasEscape, let value = self.string(range) else { return false }
            switch self.payloadKey {
            case .type: self.fields.payloadType = value
            case .role: self.fields.payloadRole = value
            case .model: self.fields.payloadModel = value
            case .other: break
            }
            return true
        }

        private func string(_ range: Range<Int>) -> String? {
            String(bytes: UnsafeBufferPointer(rebasing: self.bytes[range]), encoding: .utf8)
        }

        private func matches(_ range: Range<Int>, _ literal: StaticString) -> Bool {
            guard range.count == literal.utf8CodeUnitCount, let base = self.bytes.baseAddress else { return false }
            return memcmp(base + range.lowerBound, literal.utf8Start, range.count) == 0
        }

        private func classifyTop(_ range: Range<Int>) -> TopKey {
            if self.matches(range, "type") { return .type }
            if self.matches(range, "timestamp") { return .timestamp }
            if self.matches(range, "payload") { return .payload }
            if self.matches(range, "uuid") { return .uuid }
            if self.matches(range, "parentUuid") { return .parentUUID }
            return .other
        }

        private func classifyPayload(_ range: Range<Int>) -> PayloadKey {
            if self.matches(range, "type") { return .type }
            if self.matches(range, "role") { return .role }
            if self.matches(range, "model") { return .model }
            return .other
        }

        private static func isWhitespace(_ byte: UInt8) -> Bool {
            byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D
        }
    }
}

/// Claude Code writes one line per content block; lines of one response share `message.id`
/// and carry the final `usage.output_tokens`. A response that opens with a thinking block logs how long
/// that block streamed (`thinkingDurationMs`), which dates its first token. Timing runs from there to the
/// last block, so the wait for the first token (queueing, prompt processing) never counts as generation;
/// a response without that first-token time is counted as a request but not timed rather than timed from
/// its prompt.
///
/// The same first token dates the wait before it: a response's `parentUuid` names the prompt or tool result
/// that sent it, possibly through attachment lines (hook output, file snapshots) written in between, and that
/// line's timestamp is when the request went out.
///
/// The parser is incremental: it keeps the requests seen so far, so feeding it only the bytes appended
/// to a log gives the same result as parsing the whole file again.
struct ClaudeSessionParser: Sendable {
    private struct Request {
        let model: String
        /// Nil when the response did not open with a thinking block: it still counts as a request, but its
        /// first token is unknown, so it is never timed.
        let startedAt: Date?
        /// Wait from the prompt line to the first token; nil when either end is unknown.
        let firstTokenSeconds: TimeInterval?
        var completedAt: Date
        var outputTokens: Int
        var cache: ClaudePromptCache?
    }

    private var requests: [String: Request] = [:]
    private var order: [String] = []
    /// Send time of each prompt or tool-result line not yet answered, keyed by line `uuid`; attachment lines
    /// inherit their parent's. An entry is dropped once a response or attachment takes it over.
    private var sentAt: [String: Date] = [:]

    var samples: [TokenOutputSpeedSample] {
        self.order.compactMap { id in
            guard let request = self.requests[id], let startedAt = request.startedAt else { return nil }
            return TokenOutputSpeedSample(
                model: request.model,
                outputTokens: request.outputTokens,
                startedAt: startedAt,
                completedAt: request.completedAt)
        }
    }

    /// Every response, timed or not.
    var allRequests: [TokenOutputSpeedRequest] {
        self.order.compactMap { id in
            self.requests[id].map {
                TokenOutputSpeedRequest(
                    model: $0.model,
                    completedAt: $0.completedAt,
                    firstTokenSeconds: $0.firstTokenSeconds,
                    promptTokens: $0.cache?.promptTokens,
                    cacheReadTokens: $0.cache?.read)
            }
        }
    }

    /// Responses are fully decoded since their usage sits at the tail, so a line cut off at the byte
    /// cap is unusable. Prompt and attachment lines only need the identity and time the extractor reads;
    /// every other entry is dropped without decoding the (often huge) tool output or image payload.
    mutating func consume(line: Data, truncated: Bool) {
        guard !truncated else { return }
        let fields = line.withUnsafeBytes { raw -> TokenSpeedLineFields? in
            TokenSpeedLineExtractor.extract(raw.bindMemory(to: UInt8.self), allowIncomplete: false)
        }
        if let fields, fields.type != "assistant" {
            self.observePromptLine(
                type: fields.type,
                uuid: fields.uuid,
                parentUUID: fields.parentUUID,
                timestamp: fields.timestamp)
            return
        }
        if let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] {
            self.consume(object: object)
        }
    }

    mutating func consume(object: [String: Any]) {
        guard object["type"] as? String == "assistant" else {
            self.observePromptLine(
                type: object["type"] as? String,
                uuid: object["uuid"] as? String,
                parentUUID: object["parentUuid"] as? String,
                timestamp: object["timestamp"] as? String)
            return
        }
        guard let timestamp = (object["timestamp"] as? String).flatMap(Self.parseTimestamp),
              let message = object["message"] as? [String: Any],
              let id = message["id"] as? String,
              let model = message["model"] as? String,
              model != "<synthetic>"
        else { return }
        let usage = message["usage"] as? [String: Any]
        let output = (usage?["output_tokens"] as? NSNumber)?.intValue
        let cache = usage.flatMap(ClaudePromptCache.init(usage:))

        if var request = self.requests[id] {
            request.completedAt = max(request.completedAt, timestamp)
            if let output { request.outputTokens = max(request.outputTokens, output) }
            if let cache { request.cache = cache }
            self.requests[id] = request
            return
        }
        self.order.append(id)
        // Only the response's first line can date its first token.
        let thinkingMilliseconds = ((object["thinkingDurationMs"] as? NSNumber)?.doubleValue)
            .flatMap { $0 >= 0 ? $0 : nil }
        let firstTokenAt = thinkingMilliseconds.map { timestamp.addingTimeInterval(-$0 / 1000) }
        let sentAt = (object["parentUuid"] as? String).flatMap { self.sentAt.removeValue(forKey: $0) }
        var firstTokenSeconds: TimeInterval?
        if let firstTokenAt, let sentAt, firstTokenAt >= sentAt {
            firstTokenSeconds = firstTokenAt.timeIntervalSince(sentAt)
        }
        self.requests[id] = Request(
            model: model,
            startedAt: firstTokenAt,
            firstTokenSeconds: firstTokenSeconds,
            completedAt: timestamp,
            outputTokens: output ?? 0,
            cache: cache)
    }

    /// A prompt or tool result marks when the next request went out; an attachment written after it passes
    /// that time on, since the response then hangs off the attachment.
    private mutating func observePromptLine(type: String?, uuid: String?, parentUUID: String?, timestamp: String?) {
        guard let uuid else { return }
        switch type {
        case "user":
            if let sent = timestamp.flatMap(Self.parseTimestamp) { self.sentAt[uuid] = sent }
        case "attachment":
            if let parentUUID, let sent = self.sentAt.removeValue(forKey: parentUUID) { self.sentAt[uuid] = sent }
        default:
            break
        }
    }

    private static func parseTimestamp(_ raw: String) -> Date? {
        CostUsageScanner.dateFromTimestamp(raw)
    }
}

/// Claude reports uncached input beside cache reads and writes, so the prompt is their sum.
struct ClaudePromptCache: Sendable {
    let input: Int
    let read: Int
    let write: Int

    init?(usage: [String: Any]) {
        guard let input = (usage["input_tokens"] as? NSNumber)?.intValue else { return nil }
        self.input = input
        self.read = (usage["cache_read_input_tokens"] as? NSNumber)?.intValue ?? 0
        self.write = (usage["cache_creation_input_tokens"] as? NSNumber)?.intValue ?? 0
    }

    var promptTokens: Int {
        self.input + self.read + self.write
    }
}

/// Codex rollouts: a request starts at the user message or tool output that precedes it,
/// ends at the last model output item, and `token_count.info.last_token_usage` reports its
/// output tokens (reasoning included). `token_count` is often logged after the tool output
/// that already belongs to the next request, so that input is held until the count lands.
///
/// Timing runs from the first output item, dated by the `item_completed` event of its reasoning or message
/// (`started_at_ms`), so the wait for the first token never counts as generation. A request whose first
/// output has no such start (it opens with a tool call, or the log predates the field) is counted but not
/// timed.
///
/// Incremental like `ClaudeSessionParser`: model, startedAt, outputStartedAt, completedAt and nextStartedAt
/// carry across appended chunks.
struct CodexSessionParser: Sendable {
    private(set) var creator: CodexSessionCreator?
    private var sawSessionHeader = false
    private(set) var samples: [TokenOutputSpeedSample] = []
    /// Every request that reported its tokens, timed or not.
    private(set) var allRequests: [TokenOutputSpeedRequest] = []
    private var model: String?
    private var startedAt: Date?
    private var outputStartedAt: Date?
    private var completedAt: Date?
    private var nextStartedAt: Date?

    private static let outputItemTypes: Set<String> = ["Reasoning", "AgentMessage"]

    /// Between a request's input and its first output item, where that item's start is still unknown.
    private var awaitsOutputStart: Bool {
        self.startedAt != nil && self.completedAt == nil && self.outputStartedAt == nil
    }

    mutating func consume(line: Data, truncated: Bool) {
        let fields = line.withUnsafeBytes { raw -> TokenSpeedLineFields? in
            TokenSpeedLineExtractor.extract(raw.bindMemory(to: UInt8.self), allowIncomplete: truncated)
        }
        guard let fields else {
            if let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] {
                self.consume(object: object)
            }
            return
        }
        guard fields.hasPayloadObject, let type = fields.type else { return }
        switch type {
        case "session_meta":
            // Only the first (leaf) header owns the file. A fork may replay parent headers.
            guard !self.sawSessionHeader else { return }
            self.sawSessionHeader = true
            guard !truncated, let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let payload = object["payload"] as? [String: Any] else { return }
            self.creator = CodexSessionCreator(accountID: payload["creator_account_id"] as? String)
            return
        case "turn_context", "response_item":
            break
        case "event_msg":
            // Only token counts and the completion of a request's first output item matter; decode those for
            // their nested fields. Later items (tool runs with large output) are never decoded.
            let wanted = switch fields.payloadType {
            case "token_count": true
            case "item_completed": self.awaitsOutputStart
            default: false
            }
            guard wanted, !truncated,
                  let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any]
            else { return }
            self.consume(object: object)
            return
        default:
            return
        }
        guard let timestamp = fields.timestamp.flatMap(Self.parseTimestamp) else { return }
        self.apply(
            Line(
                type: type,
                payloadType: fields.payloadType,
                role: fields.payloadRole,
                payloadModel: fields.payloadModel,
                outputTokens: nil,
                promptTokens: nil,
                cacheReadTokens: nil,
                outputStartedAt: nil),
            at: timestamp)
    }

    mutating func consume(object: [String: Any]) {
        guard let timestamp = (object["timestamp"] as? String).flatMap(Self.parseTimestamp),
              let payload = object["payload"] as? [String: Any]
        else { return }
        let info = payload["info"] as? [String: Any]
        let last = info?["last_token_usage"] as? [String: Any]
        var outputStartedAt: Date?
        if let itemType = (payload["item"] as? [String: Any])?["type"] as? String,
           Self.outputItemTypes.contains(itemType),
           let milliseconds = (payload["started_at_ms"] as? NSNumber)?.doubleValue
        {
            outputStartedAt = Date(timeIntervalSince1970: milliseconds / 1000)
        }
        self.apply(
            Line(
                type: object["type"] as? String,
                payloadType: payload["type"] as? String,
                role: payload["role"] as? String,
                payloadModel: payload["model"] as? String,
                outputTokens: (last?["output_tokens"] as? NSNumber)?.intValue,
                // Codex counts cached input inside input.
                promptTokens: (last?["input_tokens"] as? NSNumber)?.intValue,
                cacheReadTokens: ((last?["cached_input_tokens"] ?? last?["cache_read_input_tokens"]) as? NSNumber)?
                    .intValue,
                outputStartedAt: outputStartedAt),
            at: timestamp)
    }

    private struct Line {
        let type: String?
        let payloadType: String?
        let role: String?
        let payloadModel: String?
        let outputTokens: Int?
        let promptTokens: Int?
        let cacheReadTokens: Int?
        /// When a reasoning or message item began streaming, from its `item_completed` event.
        let outputStartedAt: Date?
    }

    private mutating func apply(_ line: Line, at timestamp: Date) {
        switch (line.type, line.payloadType) {
        case ("turn_context", _):
            if let payloadModel = line.payloadModel, !payloadModel.isEmpty { self.model = payloadModel }
        case ("response_item", "message"):
            switch line.role {
            case "assistant": self.output(timestamp)
            case "user": self.input(timestamp)
            default: break
            }
        case ("response_item", "function_call_output"), ("response_item", "custom_tool_call_output"):
            self.input(timestamp)
        case ("response_item", _):
            self.output(timestamp)
        case ("event_msg", "item_completed"):
            guard self.awaitsOutputStart, let start = self.startedAt,
                  let outputStart = line.outputStartedAt, outputStart >= start
            else { return }
            self.outputStartedAt = outputStart
        case ("event_msg", "token_count"):
            guard self.startedAt != nil, let end = self.completedAt else { return }
            guard let outputTokens = line.outputTokens else { return }
            if let model = self.model {
                // The request went out with its input, and `item_completed` already checked the order.
                var firstTokenSeconds: TimeInterval?
                if let sent = self.startedAt, let first = self.outputStartedAt {
                    firstTokenSeconds = first.timeIntervalSince(sent)
                }
                self.allRequests.append(TokenOutputSpeedRequest(
                    model: model,
                    completedAt: end,
                    firstTokenSeconds: firstTokenSeconds,
                    promptTokens: line.promptTokens,
                    cacheReadTokens: line.promptTokens.map { _ in line.cacheReadTokens ?? 0 }))
                if let start = self.outputStartedAt {
                    self.samples.append(TokenOutputSpeedSample(
                        model: model,
                        outputTokens: outputTokens,
                        startedAt: start,
                        completedAt: end))
                }
            }
            self.startedAt = self.nextStartedAt
            self.outputStartedAt = nil
            self.completedAt = nil
            self.nextStartedAt = nil
        default:
            break
        }
    }

    private mutating func input(_ timestamp: Date) {
        if self.completedAt == nil {
            self.startedAt = timestamp
            self.outputStartedAt = nil
        } else {
            self.nextStartedAt = timestamp
        }
    }

    private mutating func output(_ timestamp: Date) {
        if let next = self.nextStartedAt {
            // The previous request never reported tokens; start over from the newer input.
            self.startedAt = next
            self.outputStartedAt = nil
            self.nextStartedAt = nil
        }
        if self.startedAt != nil { self.completedAt = timestamp }
    }

    private static func parseTimestamp(_ raw: String) -> Date? {
        CostUsageScanner.dateFromTimestamp(raw)
    }
}
