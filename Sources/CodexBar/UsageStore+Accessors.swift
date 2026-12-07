import CodexBarCore
import Foundation

extension UsageStore {
    var statusChecksEnabled: Bool {
        self.settings.statusChecksEnabled
    }

    /// Compile-time implementation kinds for provider-specific fetch and bespoke UI boundaries.
    func enabledFirstPartyProviders() -> [UsageProvider] {
        self.enabledProviders().compactMap(\.firstPartyProvider)
    }

    func enabledFirstPartyProvidersForDisplay() -> [UsageProvider] {
        self.enabledProvidersForDisplay().compactMap(\.firstPartyProvider)
    }

    func version(for provider: UsageProvider) -> String? {
        self.versions[provider.instanceID]
    }

    /// Version text for display. A resolved Claude binary whose gated version probe has not run yet reads as
    /// installed rather than missing.
    func versionDisplayText(for provider: UsageProvider) -> String {
        if let version = self.version(for: provider) {
            return version
        }
        // Provider-specific by design: only Claude's version probe is background-gated.
        if provider == .claude, self.claudeBinaryResolvedWithoutVersion {
            return L("installed (version not detected)")
        }
        return L("not detected")
    }

    var codexSnapshot: UsageSnapshot? {
        // Provider-specific by design: dedicated Codex consumers require the reconciled primary-account snapshot.
        self.snapshots[.codex]
    }

    var claudeSnapshot: UsageSnapshot? {
        // Provider-specific by design: Claude swap/account consumers require the active Claude snapshot directly.
        self.snapshots[.claude]
    }

    func presentationSnapshot(for provider: UsageProvider) -> UsageSnapshot? {
        // Provider-specific by design: the Codex dashboard attachment overlays live state.
        if let snapshot = self.snapshot(for: provider.instanceID) {
            if provider == .codex {
                if self.openAIDashboardAttachmentAuthorized,
                   let dashboard = self.openAIDashboard,
                   dashboard.subscriptionRenewsAt != nil || dashboard.subscriptionExpiresAt != nil
                {
                    return snapshot.withSubscriptionMetadata(
                        expiresAt: dashboard.subscriptionExpiresAt,
                        renewsAt: dashboard.subscriptionRenewsAt)
                }

                if let cache = OpenAIDashboardCacheStore.load(),
                   cache.snapshot.subscriptionRenewsAt != nil || cache.snapshot.subscriptionExpiresAt != nil,
                   let cacheEmail = CodexIdentityResolver.normalizeEmail(cache.accountEmail),
                   let accountEmail = CodexIdentityResolver.normalizeEmail(
                       snapshot.accountEmail(for: .codex) ?? self.accountInfo(for: .codex).email),
                   cacheEmail == accountEmail
                {
                    return snapshot.withSubscriptionMetadata(
                        expiresAt: cache.snapshot.subscriptionExpiresAt,
                        renewsAt: cache.snapshot.subscriptionRenewsAt)
                }
            }
            return snapshot
        }
        return nil
    }

    var userFacingLastCreditsError: String? {
        CodexUIErrorMapper.userFacingMessage(self.lastCreditsError)
    }

    var userFacingLastOpenAIDashboardError: String? {
        CodexUIErrorMapper.userFacingMessage(self.lastOpenAIDashboardError)
    }

    func error(for provider: UsageProvider) -> String? {
        self.errors[provider.instanceID]
    }

    func diagnostic(for provider: UsageProvider) -> String? {
        self.diagnostics[provider.instanceID]
    }

    func userFacingError(for provider: UsageProvider) -> String? {
        guard let presentation = self.userFacingErrorPresentation(for: provider) else { return nil }
        guard let capturedAt = presentation.lastKnownUsageCapturedAt else { return presentation.message }
        return presentation.message + " " + LastKnownUsagePresentation.message(capturedAt: capturedAt)
    }

    func userFacingErrorPresentation(
        for provider: UsageProvider) -> (message: String, lastKnownUsageCapturedAt: Date?)?
    {
        if let raw = self.errors[provider.instanceID] {
            switch provider {
            case .codex:
                return CodexUIErrorMapper.userFacingMessage(raw).map { ($0, nil) }
            case .claude:
                return ClaudeUIErrorMapper.userFacingMessage(
                    raw,
                    staleSnapshotUpdatedAt: nil,
                    safariNeedsFullDiskAccess: {
                        self.settings.claudeCookieSource == .auto
                            && self.browserDetection.safariCookieStoreNeedsFullDiskAccess()
                    }).map { ($0, self.snapshots[provider.instanceID]?.updatedAt) }
            case .antigravity:
                return (raw, nil)
            }
        }
        if let diagnostic = self.diagnostics[provider.instanceID] {
            return (diagnostic, nil)
        }
        return self.unavailableMessage(for: provider).map { ($0, nil) }
    }

    func unavailableMessage(for provider: UsageProvider) -> String? {
        guard self.enabledProvidersForDisplay().contains(provider.instanceID),
              !self.isProviderAvailable(provider)
        else {
            return nil
        }

        if let adapter = ProviderDescriptorRegistry.descriptor(for: provider).credentials {
            let environment = ProviderRegistry.makeEnvironment(
                base: self.environmentBase,
                provider: provider,
                settings: self.settings,
                tokenOverride: nil)
            if let message = adapter.unavailableMessage(environment: environment) {
                return message
            }
        }

        return "\(self.metadata(for: provider).displayName) is unavailable in the current environment."
    }

    func status(for provider: UsageProvider) -> ProviderStatus? {
        guard self.statusChecksEnabled else { return nil }
        return self.statuses[provider.instanceID]
    }

    func statusIndicator(for provider: UsageProvider) -> ProviderStatusIndicator {
        self.status(for: provider)?.indicator ?? .none
    }

    func statusComponents(for provider: UsageProvider) -> [ProviderStatusComponent] {
        guard self.statusChecksEnabled else { return [] }
        return self.statusComponents[provider.instanceID] ?? []
    }

    func accountInfo(for provider: UsageProvider) -> AccountInfo {
        let now = Date()
        let configRevision = self.settings.configRevision
        if let cached = self.accountInfoCache[provider.instanceID],
           cached.isValid(now: now, configRevision: configRevision)
        {
            return cached.account
        }

        let account: AccountInfo
        // Provider-specific by design: Codex account info must be loaded through its selected filesystem scope.
        if provider == .codex {
            let env = ProviderRegistry.makeEnvironment(
                base: self.environmentBase,
                provider: .codex,
                settings: self.settings,
                tokenOverride: nil)
            let fetcher = ProviderRegistry.makeFetcher(base: self.codexFetcher, provider: .codex, env: env)
            account = fetcher.loadAccountInfo()
        } else {
            account = self.codexFetcher.loadAccountInfo()
        }
        self.accountInfoCache[provider.instanceID] = AccountInfoCacheEntry(
            account: account,
            configRevision: configRevision,
            expiresAt: now.addingTimeInterval(self.accountInfoCacheTTL))
        return account
    }
}
