import CryptoKit
import Foundation

/// The creator of a rollout, not proof of which account paid for a resumed turn.
/// Only this digest travels through the local scanner cache and publication guards.
public struct CodexSessionCreator: Codable, Equatable, Sendable {
    package let digest: String

    package init?(accountID: String?) {
        guard let id = CodexIdentityResolver.normalizeAccountID(accountID) else { return nil }
        self.digest = Data(SHA256.hash(data: Data("codex-session-creator:\(id)".utf8))).base64EncodedString()
    }
}
