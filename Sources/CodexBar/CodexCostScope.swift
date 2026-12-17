import CodexBarCore

enum CodexCostScope: Equatable {
    case creator
    case directory
    case allLocal

    var title: String {
        switch self {
        case .creator: L("Sessions created by this account")
        case .directory: L("Profile sessions")
        case .allLocal: L("All local sessions")
        }
    }

    var explanation: String {
        switch self {
        case .creator:
            L("Resumed sessions stay with their creator. Sessions without a creator are excluded.")
        case .directory:
            L("Local usage comes from the current Codex profile.")
        case .allLocal:
            L("Local usage is shared across accounts on this Mac.")
        }
    }

    var menuLabel: String {
        switch self {
        case .creator: L("Current account")
        case .directory: L("Current profile")
        case .allLocal: self.title
        }
    }
}

extension UsageStore {
    struct TokenCostScope: Equatable, Sendable {
        var codexHomePath: String?
        let signature: String
        var creator: CodexSessionCreator?

        var displayScope: CodexCostScope {
            if self.creator != nil { return .creator }
            return self.codexHomePath == nil ? .allLocal : .directory
        }
    }

    func codexCostScope(for provider: UsageProvider) -> CodexCostScope? {
        provider == .codex ? self.tokenCostScope(for: provider).displayScope : nil
    }

    func tokenCostScope(for provider: UsageProvider) -> TokenCostScope {
        let home = self.tokenCostHome(for: provider)
        let base = TokenCostScope(codexHomePath: home.codexHomePath, signature: home.signature)
        guard provider == .codex, !self.settings.codexLocalSessionCostLedgerEnabled,
              case let .providerAccount(id) = self.currentCodexRuntimeIdentity(
                  source: self.settings.codexActiveSource,
                  preferCurrentSnapshot: false,
                  allowLastKnownLiveFallback: false),
              let creator = CodexSessionCreator(accountID: id)
        else { return base }
        return TokenCostScope(
            codexHomePath: home.codexHomePath,
            signature: "\(home.signature)|creator=\(creator.digest)",
            creator: creator)
    }
}
