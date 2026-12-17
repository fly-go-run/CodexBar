import Foundation

public enum CostUsageError: LocalizedError, Sendable {
    case unsupportedProvider(UsageProvider)
    case timedOut(seconds: Int)

    public var errorDescription: String? {
        switch self {
        case let .unsupportedProvider(provider):
            return "Cost summary is not supported for \(provider.rawValue)."
        case let .timedOut(seconds):
            if seconds >= 60, seconds % 60 == 0 {
                return "Cost refresh timed out after \(seconds / 60)m."
            }
            return "Cost refresh timed out after \(seconds)s."
        }
    }
}

// swiftlint:disable:next type_body_length
public struct CostUsageFetcher: Sendable {
    private static let codexAutomaticScanDurationPerRefresh: TimeInterval = 2

    package struct CachedCodexTokenSnapshotResult: Sendable {
        package let snapshot: CostUsageTokenSnapshot
        package let lastRefreshAt: Date?
        package let staleSnapshotUpdatedAt: Date?
    }

    package struct CodexScanCatchUpStatus: Sendable, Equatable {
        package let pending: Bool
        package let progressKey: String
        package let processedBytes: Int64
        package let totalBytes: Int64
        package let completedFiles: Int
        package let totalFiles: Int
        package let staleSnapshotUpdatedAt: Date?
        package let completionIsConfirmed: Bool
        package var yieldedBeforeFileAttempt: Bool

        var historyCoverageIsEstablished: Bool {
            !self.pending && self.progressKey != "scope-mismatch"
        }

        package init(
            pending: Bool,
            progressKey: String,
            processedBytes: Int64 = 0,
            totalBytes: Int64 = 0,
            completedFiles: Int = 0,
            totalFiles: Int = 0,
            staleSnapshotUpdatedAt: Date? = nil,
            completionIsConfirmed: Bool = false,
            yieldedBeforeFileAttempt: Bool = false)
        {
            self.pending = pending
            self.progressKey = progressKey
            self.processedBytes = max(0, processedBytes)
            self.totalBytes = max(0, totalBytes)
            self.completedFiles = max(0, completedFiles)
            self.totalFiles = max(0, totalFiles)
            self.staleSnapshotUpdatedAt = staleSnapshotUpdatedAt
            self.completionIsConfirmed = completionIsConfirmed
            self.yieldedBeforeFileAttempt = yieldedBeforeFileAttempt
        }
    }

    private let scannerOptions: CostUsageScanner.Options?

    public init(cacheRoot: URL? = nil, calendar: Calendar? = nil) {
        self.scannerOptions = cacheRoot == nil && calendar == nil
            ? nil : CostUsageScanner.Options(cacheRoot: cacheRoot, calendar: calendar ?? .current)
    }

    init(scannerOptions: CostUsageScanner.Options) {
        self.scannerOptions = scannerOptions
    }

    public func loadCachedCodexTokenSnapshot(
        now: Date = Date(),
        codexHomePath: String? = nil,
        historyDays: Int = 30,
        calendar: Calendar? = nil) async -> CostUsageTokenSnapshot?
    {
        await Self.loadCachedCodexTokenSnapshot(
            now: now,
            codexHomePath: codexHomePath,
            historyDays: historyDays,
            scannerOptions: self.scannerOptions(calendar: calendar))
    }

    package func loadCachedCodexTokenActivity(
        now: Date = Date(),
        codexHomePath: String? = nil,
        codexCreator: CodexSessionCreator? = nil,
        maximumDays: Int = 365,
        calendar: Calendar? = nil) async -> CostUsageTokenActivityCache?
    {
        await Self.loadCachedCodexTokenActivity(
            now: now,
            codexHomePath: codexHomePath,
            codexCreator: codexCreator,
            maximumDays: maximumDays,
            scannerOptions: self.scannerOptions(calendar: calendar))
    }

    package func loadCachedCodexTokenSnapshotResult(
        now: Date = Date(),
        codexHomePath: String? = nil,
        codexCreator: CodexSessionCreator? = nil,
        historyDays: Int = 30,
        calendar: Calendar? = nil,
        requireCompleteHistory: Bool = false,
        environment: [String: String] = ProcessInfo.processInfo.environment) async -> CachedCodexTokenSnapshotResult?
    {
        await Self.loadCachedCodexTokenSnapshotResult(
            now: now,
            codexHomePath: codexHomePath,
            codexCreator: codexCreator,
            historyDays: historyDays,
            allowScopedCodexHome: requireCompleteHistory,
            requireCompleteHistory: requireCompleteHistory,
            scannerOptions: self.scannerOptions(calendar: calendar),
            environment: environment)
    }

    package func loadCachedCodexTokenSnapshotForScopedHome(
        now: Date = Date(),
        codexHomePath: String,
        codexCreator: CodexSessionCreator? = nil,
        historyDays: Int = 30,
        includeProjectAndSessionBreakdowns: Bool = false,
        calendar: Calendar? = nil) async -> CostUsageTokenSnapshot?
    {
        await Self.loadCachedCodexTokenSnapshot(
            now: now,
            codexHomePath: codexHomePath,
            codexCreator: codexCreator,
            historyDays: historyDays,
            allowScopedCodexHome: true,
            includeProjectAndSessionBreakdowns: includeProjectAndSessionBreakdowns,
            scannerOptions: self.scannerOptions(calendar: calendar))
    }

    package func loadTokenSnapshot(
        provider: UsageProvider,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        now: Date = Date(),
        forceRefresh: Bool = false,
        codexHomePath: String? = nil,
        codexCreator: CodexSessionCreator? = nil,
        historyDays: Int = 30,
        allowPricingRefresh: Bool = true,
        refreshPricingInBackground: Bool = true,
        bypassScannerDebounce: Bool = false,
        calendar: Calendar? = nil,
        reportContext: CostUsageReportContext? = nil) async throws -> CostUsageTokenSnapshot
    {
        try await Self.loadTokenSnapshot(
            provider: provider,
            environment: environment,
            now: now,
            forceRefresh: forceRefresh,
            codexHomePath: codexHomePath,
            codexCreator: codexCreator,
            historyDays: historyDays,
            allowPricingRefresh: allowPricingRefresh,
            refreshPricingInBackground: refreshPricingInBackground,
            bypassScannerDebounce: bypassScannerDebounce,
            scannerOptions: self.scannerOptions(calendar: calendar),
            reportContext: reportContext)
    }

    private func scannerOptions(calendar: Calendar?) -> CostUsageScanner.Options? {
        guard calendar != nil || self.scannerOptions != nil else { return self.scannerOptions }
        var options = self.scannerOptions ?? CostUsageScanner.Options()
        if let calendar {
            options.calendar = calendar
        }
        return options
    }

    package func codexScanCatchUpStatus(
        codexHomePath: String? = nil,
        calendar: Calendar? = nil,
        historyDays: Int? = nil,
        now: Date = Date()) async -> CodexScanCatchUpStatus
    {
        // Provider-specific by design: Codex exposes bounded background catch-up for its incremental JSONL scanner.
        let options = Self.resolvedScannerOptions(
            self.scannerOptions(calendar: calendar),
            provider: .codex,
            codexHomePath: codexHomePath)
        return await (try? CostUsageScanExecutor.run { checkCancellation in
            try checkCancellation()
            return Self.codexScanCatchUpStatus(options: options, historyDays: historyDays, now: now)
        }) ?? CodexScanCatchUpStatus(pending: false, progressKey: "unavailable")
    }

    package func advanceCodexScanCatchUp(
        now: Date = Date(),
        codexHomePath: String? = nil,
        historyDays: Int = 30,
        scanDurationPerRefresh: TimeInterval? = nil,
        calendar: Calendar? = nil) async throws -> CostUsageScanExecutor.TimedResult<CodexScanCatchUpStatus>
    {
        var options = Self.resolvedScannerOptions(
            self.scannerOptions(calendar: calendar),
            provider: .codex, // Provider-specific by design: this catch-up operation is owned by Codex's ledger.
            codexHomePath: codexHomePath)
        options.forceRescan = false
        options.refreshMinIntervalSeconds = 0
        let clampedHistoryDays = max(1, historyDays)
        options.maxCodexScanDurationPerRefresh =
            scanDurationPerRefresh ?? Self.codexAutomaticScanDurationPerRefresh
        let since = CostReportingPeriod.rolling(days: clampedHistoryDays)
            .bounds(now: now, calendar: options.calendar).lowerBound
        let scanOptions = options
        // Provider-specific by design: this catch-up step advances only the Codex incremental scanner.
        return try await CostUsageScanExecutor.runTimed { checkCancellation in
            var options = scanOptions
            let yieldedBeforeAttempt = CostUsageScanExecutor.LockedState(false)
            options.codexScanDidYieldBeforeFileAttempt = { value in yieldedBeforeAttempt.withLock { $0 = value } }
            _ = try CostUsageScanner.loadDailyReportCancellable(
                provider: .codex,
                since: since,
                until: now,
                now: now,
                options: options,
                checkCancellation: checkCancellation)
            try checkCancellation()
            var status = Self.codexScanCatchUpStatus(options: options)
            status.yieldedBeforeFileAttempt = yieldedBeforeAttempt.withLock { $0 }
            return status
        }
    }

    private static func codexScanCatchUpStatus(
        options: CostUsageScanner.Options,
        historyDays: Int? = nil,
        now: Date = Date()) -> CodexScanCatchUpStatus
    {
        let roots = CostUsageScanner.codexSessionsRoots(options: options)
        let rootsFingerprint = CostUsageScanner.codexRootsFingerprint(options: options)
        let view = CostUsageStoreAccess.readView(
            cacheRoot: options.cacheRoot,
            calendar: options.calendar,
            purpose: .status)
        let requiredRange = historyDays.map { days in
            CostUsageScanner.CostUsageDayRange(
                since: CostReportingPeriod.rolling(days: max(1, days))
                    .bounds(now: now, calendar: options.calendar).lowerBound,
                until: now,
                calendar: options.calendar)
        }
        return view.catchUpStatus(roots: roots, rootsFingerprint: rootsFingerprint, requiredRange: requiredRange)
    }

    private static let establishedEmptyCodexDailyReport = CostUsageDailyReport(data: [], summary: nil)

    private static func resolvedScannerOptions(
        _ override: CostUsageScanner.Options?,
        provider: UsageProvider,
        codexHomePath: String?) -> CostUsageScanner.Options
    {
        var options = override ?? CostUsageScanner.Options()
        // Provider-specific by design: Codex managed profiles relocate sessions and archived_sessions roots.
        if provider == .codex, let sessionsRoot = CodexHomeScope.sessionsRoot(homePath: codexHomePath) {
            options.codexSessionsRoot = sessionsRoot
        }
        return options
    }

    static func loadTokenSnapshot(
        provider: UsageProvider,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        now: Date = Date(),
        forceRefresh: Bool = false,
        codexHomePath: String? = nil,
        codexCreator: CodexSessionCreator? = nil,
        historyDays: Int = 30,
        allowPricingRefresh: Bool = true,
        refreshPricingInBackground: Bool = true,
        bypassScannerDebounce: Bool = false,
        scannerOptions overrideScannerOptions: CostUsageScanner.Options? = nil,
        modelsDevClient: ModelsDevClient = ModelsDevClient(),
        retryUnknownPricing: Bool = true,
        reportContext: CostUsageReportContext? = nil) async throws -> CostUsageTokenSnapshot
    {
        guard self.supportsTokenSnapshot(provider) else {
            throw CostUsageError.unsupportedProvider(provider)
        }

        let clampedHistoryDays = max(1, historyDays)

        // Provider-specific by design: Antigravity reads its own local stores without the shared transcript scanner.
        if provider == .antigravity {
            let calendar = overrideScannerOptions?.calendar ?? .current
            let pricing = AntigravityPricingOptions(
                cacheRoot: overrideScannerOptions?.cacheRoot,
                refresh: PricingRefreshOptions(
                    provider: .antigravity,
                    isAllowed: allowPricingRefresh,
                    retryUnknown: retryUnknownPricing,
                    inBackground: refreshPricingInBackground || !forceRefresh),
                client: modelsDevClient)
            if let local = try await self.loadPricedAntigravityLocalSnapshot(
                context: .init(environment: environment),
                now: now,
                historyDays: clampedHistoryDays,
                calendar: calendar,
                pricing: pricing)
            {
                return local
            }
            return Self.tokenSnapshot(
                from: CostUsageDailyReport(data: [], summary: nil),
                now: now,
                historyDays: clampedHistoryDays,
                calendar: calendar,
                historyCoverageIsEstablished: false)
        }

        var options = Self.resolvedScannerOptions(
            overrideScannerOptions,
            provider: provider,
            codexHomePath: codexHomePath)
        // Rolling window is inclusive, so a 30-day display starts 29 days before `now`.
        let since = options.calendar.date(byAdding: .day, value: -(clampedHistoryDays - 1), to: now) ?? now
        await Self.refreshPricingIfAllowed(
            options: PricingRefreshOptions(
                provider: provider,
                isAllowed: allowPricingRefresh,
                retryUnknown: retryUnknownPricing,
                inBackground: refreshPricingInBackground),
            now: now,
            cacheRoot: options.cacheRoot,
            client: modelsDevClient)

        Self.configureScannerRefresh(
            &options,
            provider: provider,
            forceRefresh: forceRefresh,
            bypassScannerDebounce: bypassScannerDebounce)

        let scanOptions = options
        let localScanOptions = LocalTokenScanOptions(
            scanOptions: scanOptions,
            codexCreator: codexCreator,
            environment: environment,
            reportContext: reportContext)
        let scan = try await Self.loadLocalTokenScanResult(
            provider: provider,
            since: since,
            now: now,
            options: localScanOptions)

        if allowPricingRefresh,
           retryUnknownPricing,
           let request = Self.unknownPricingRefreshRequest(
               provider: provider,
               daily: scan.daily,
               now: now,
               cacheRoot: options.cacheRoot,
               client: modelsDevClient),
           await Self.refreshUnknownPricingIfNeeded(request, inBackground: refreshPricingInBackground)
        {
            return try await self.loadTokenSnapshot(
                provider: provider,
                environment: environment,
                now: now,
                forceRefresh: forceRefresh,
                codexHomePath: codexHomePath,
                codexCreator: codexCreator,
                historyDays: historyDays,
                allowPricingRefresh: allowPricingRefresh,
                refreshPricingInBackground: false,
                scannerOptions: options,
                modelsDevClient: modelsDevClient,
                retryUnknownPricing: false,
                reportContext: reportContext)
        }

        return Self.tokenSnapshot(
            from: scan.daily,
            now: now,
            historyDays: clampedHistoryDays,
            calendar: scanOptions.calendar,
            historyCoverageIsEstablished: scan.historyCoverageIsEstablished,
            costProvenance: .listPriceEstimate,
            projects: scan.projects,
            sessions: scan.sessions,
            detailsAreComplete: scan.detailsAreComplete,
            updatedAt: scan.staleSnapshotUpdatedAt)
    }

    private struct LocalTokenScanReport: Sendable {
        let daily: CostUsageDailyReport
        let projects: [CostUsageProjectBreakdown]
        let sessions: [CostUsageSessionBreakdown]
        let staleSnapshotUpdatedAt: Date?
        let historyCoverageIsEstablished: Bool
        let detailsAreComplete: Bool
    }

    private struct LocalTokenScanOptions: Sendable {
        let scanOptions: CostUsageScanner.Options
        let codexCreator: CodexSessionCreator?
        @ProcessEnvironment private(set) var environment: [String: String]
        let reportContext: CostUsageReportContext?
    }

    private static func loadLocalTokenScanResult(
        provider: UsageProvider,
        since: Date,
        now: Date,
        options: LocalTokenScanOptions) async throws -> LocalTokenScanReport
    {
        try Task.checkCancellation()
        // Provider-specific by design: Codex owns project/session attribution, while Claude uses the
        // transcript scanner directly.
        // These synchronous scans can run for minutes on large archives. The dedicated queue keeps
        // them off the cooperative pool and bridges task cancellation into scanner-level checks.
        return try await CostUsageScanExecutor.run { checkCancellation in
            var daily = try CostUsageScanner.loadDailyReportCancellable(
                provider: provider,
                since: since,
                until: now,
                now: now,
                options: options.scanOptions,
                reportContext: options.reportContext,
                checkCancellation: checkCancellation)
            try checkCancellation()

            var projects: [CostUsageProjectBreakdown] = []
            var sessions: [CostUsageSessionBreakdown] = []
            var staleSnapshotUpdatedAt: Date?
            var detailsAreComplete = true
            var historyCoverageIsEstablished = provider != .codex
            if provider == .codex {
                let roots = CostUsageScanner.codexSessionsRoots(options: options.scanOptions)
                let rootsFingerprint = CostUsageScanner.codexRootsFingerprint(options: options.scanOptions)
                let range = CostUsageScanner.CostUsageDayRange(
                    since: since, until: now, calendar: options.scanOptions.calendar)
                let source = Self.codexReportView(
                    options: options.scanOptions, range: range, creator: options.codexCreator)
                let view = source.scoped(to: options.codexCreator)
                historyCoverageIsEstablished = source.historyCoverageIsEstablished(
                    range: range,
                    rootsFingerprint: rootsFingerprint)
                detailsAreComplete = historyCoverageIsEstablished &&
                    (view.days.isEmpty || view.projectMetadataVersion == CostUsageScanner.codexProjectMetadataVersion)
                if options.codexCreator == nil, !historyCoverageIsEstablished,
                   let previous = view.previousReport(range: range, rootsFingerprint: rootsFingerprint)
                {
                    staleSnapshotUpdatedAt = previous.updatedAt
                } else {
                    let reports = view.reports(range: range, cacheRoot: options.scanOptions.cacheRoot, roots: roots)
                    daily = reports.daily
                    (projects, sessions) = Self.codexBreakdownsWithMetadata(
                        reports.sessions,
                        projects: reports.projects,
                        projectSessionIDs: view.projectSessionIDs(range: range),
                        sessionsRoot: roots.first,
                        environment: options.environment)
                }
                projects = Self.mergedProjectBreakdowns(projects)
            }
            return LocalTokenScanReport(
                daily: daily,
                projects: projects,
                sessions: sessions,
                staleSnapshotUpdatedAt: staleSnapshotUpdatedAt,
                historyCoverageIsEstablished: historyCoverageIsEstablished,
                detailsAreComplete: detailsAreComplete)
        }
    }

    /// Refresh presentation metadata once per database, without changing the cached accounting.
    static func codexBreakdownsWithMetadata(
        _ sessions: [CostUsageSessionBreakdown],
        projects: [CostUsageProjectBreakdown] = [],
        projectSessionIDs: [String: Set<String>] = [:],
        sessionsRoot: URL?,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default,
        projectMetadataLookup: (URL, Set<String>, Set<String>) -> CodexThreadMetadataReader.ProjectMetadata = {
            CodexThreadMetadataReader(databaseURL: $0).projectMetadata(for: $1, sessionIDs: $2)
        }) -> (projects: [CostUsageProjectBreakdown], sessions: [CostUsageSessionBreakdown])
    {
        var result = (projects: projects, sessions: sessions)
        guard !projects.isEmpty || !sessions.isEmpty,
              let sessionsRoot, sessionsRoot.lastPathComponent == "sessions"
        else { return result }
        let home = sessionsRoot.deletingLastPathComponent()
        let projectlessMetadata = CodexProjectlessWorkspaceMetadata.load(codexHomeDirectory: home)
        var databasesByWorkingDirectory: [String?: URL] = [:]
        var databasesBySQLiteHome: [URL: URL] = [:]
        func database(for workingDirectory: String?) -> URL {
            if let database = databasesByWorkingDirectory[workingDirectory] { return database }
            let sqliteHome = CodexThreadMetadataReader.sqliteHomeDirectory(
                codexHomeDirectory: home,
                environment: environment,
                resolvedWorkingDirectory: workingDirectory.map { URL(fileURLWithPath: $0, isDirectory: true) })
            let database = databasesBySQLiteHome[sqliteHome] ?? CodexThreadMetadataReader.databaseURL(
                sqliteHomeDirectory: sqliteHome, fileManager: fileManager)
            databasesBySQLiteHome[sqliteHome] = database
            databasesByWorkingDirectory[workingDirectory] = database
            return database
        }
        var pathsByDatabase: [URL: Set<String>] = [:]
        var memberIDsByDatabase: [URL: Set<String>] = [:]
        let projectLookups = projects.map { project in
            // A canonical project may combine worktrees with different relative SQLite homes.
            project.sources.compactMap { source -> (database: URL, path: String)? in
                guard let path = source.path else { return nil }
                let database = database(for: path)
                pathsByDatabase[database, default: []].insert(path)
                memberIDsByDatabase[database, default: []].formUnion(projectSessionIDs[path] ?? [])
                return (database, path)
            }
        }
        let sessionGroups = Dictionary(grouping: sessions.indices) { index in
            let session = sessions[index]
            let database = database(for: session.workingDirectory)
            pathsByDatabase[database, default: []].formUnion(session.workingDirectory.map { [$0] } ?? [])
            memberIDsByDatabase[database, default: []].insert(session.sessionID)
            return database
        }
        let metadataByDatabase = Dictionary(uniqueKeysWithValues: pathsByDatabase.map { database, paths in
            let candidates = (memberIDsByDatabase[database] ?? []).intersection(projectlessMetadata?.threadIDs ?? [])
            return (database, projectMetadataLookup(database, paths, candidates))
        })
        var assignedSessionIDs: Set<String> = []
        for metadata in metadataByDatabase.values {
            assignedSessionIDs.formUnion(metadata.assignedSessionIDs)
            for path in metadata.ownedPaths {
                assignedSessionIDs.formUnion(projectSessionIDs[path] ?? [])
            }
        }
        for index in projects.indices {
            let lookups = projectLookups[index]
            guard !lookups.isEmpty, lookups.count == projects[index].sources.count else { continue }
            let names = lookups.compactMap { metadataByDatabase[$0.database]?.names[$0.path] }
            guard names.count == lookups.count, Set(names).count == 1,
                  let name = names.first else { continue }
            result.projects[index].name = name
        }
        let indexedNames = CodexThreadMetadataReader.indexedThreadNames(
            codexHomeDirectory: home, sessionIDs: Set(sessions.map(\.sessionID)))
        for (database, indices) in sessionGroups {
            let metadata = CodexThreadMetadataReader(databaseURL: database).metadata(
                for: Set(indices.map { sessions[$0].sessionID }), indexedNames: indexedNames)
            for index in indices {
                let session = sessions[index]
                if let title = metadata[session.sessionID]?.title {
                    result.sessions[index] = session.withTitle(title)
                }
                if let path = session.workingDirectory {
                    if let name = metadataByDatabase[database]?.names[path] {
                        result.sessions[index].projectName = name
                    }
                    if metadataByDatabase[database]?.ownedPaths.contains(path) == true {
                        assignedSessionIDs.insert(session.sessionID)
                    }
                }
            }
        }
        return Self.codexBreakdownsWithProjectlessMetadata(
            projects: result.projects,
            sessions: result.sessions,
            projectSessionIDs: projectSessionIDs,
            metadata: projectlessMetadata,
            assignedSessionIDs: assignedSessionIDs)
    }

    private static func codexReportView(
        options: CostUsageScanner.Options,
        range: CostUsageScanner.CostUsageDayRange,
        creator: CodexSessionCreator?) -> CostUsageStoreReadView
    {
        let roots = CostUsageScanner.codexSessionsRoots(options: options)
        let rootsFingerprint = CostUsageScanner.codexRootsFingerprint(options: options)
        // Keep a fallback detail read on the same validated connection.
        let store = CostUsageStore(cacheRoot: options.cacheRoot)
        // Previous reports only contain all-account daily totals. A creator needs file rows even during catch-up.
        if creator != nil {
            return store.syncLoadCodexReadView(calendar: options.calendar, purpose: .report).scoped(to: roots)
        }
        var view = store.syncLoadCodexReadView(calendar: options.calendar, purpose: .status).scoped(to: roots)
        if view.hasPendingScan {
            view = store.syncLoadCodexReadView(calendar: options.calendar, purpose: .activity).scoped(to: roots)
        }
        if view.previousReport(range: range, rootsFingerprint: rootsFingerprint) == nil {
            view = store.syncLoadCodexReadView(calendar: options.calendar, purpose: .report).scoped(to: roots)
        }
        return view
    }

    private struct PricingRefreshOptions: Sendable {
        let provider: UsageProvider
        let isAllowed: Bool
        let retryUnknown: Bool
        let inBackground: Bool
    }

    private static func refreshPricingIfAllowed(
        options: PricingRefreshOptions,
        now: Date,
        cacheRoot: URL?,
        client: ModelsDevClient) async
    {
        guard options.isAllowed,
              options.retryUnknown,
              options.provider == .codex || options.provider == .claude || options.provider == .antigravity
        else { return }

        if options.inBackground {
            Task.detached(priority: .utility) {
                await ModelsDevPricingPipeline.refreshIfNeeded(now: now, cacheRoot: cacheRoot, client: client)
            }
        } else {
            await ModelsDevPricingPipeline.refreshIfNeeded(now: now, cacheRoot: cacheRoot, client: client)
        }
    }

    private struct AntigravityPricingOptions {
        let cacheRoot: URL?
        let refresh: PricingRefreshOptions
        let client: ModelsDevClient
    }

    private static func loadPricedAntigravityLocalSnapshot(
        context: AntigravityLocalReader.Context,
        now: Date,
        historyDays: Int,
        calendar: Calendar,
        pricing: AntigravityPricingOptions) async throws -> CostUsageTokenSnapshot?
    {
        let snapshot = try await self.loadAntigravityLocalSnapshot(
            context: context,
            now: now,
            historyDays: historyDays,
            calendar: calendar,
            pricingCacheRoot: pricing.cacheRoot)
        // Antigravity returns before the shared scan path, so it requests its own unknown-model pricing
        // refresh; without it a newly released model stays unpriced forever.
        guard let snapshot, !snapshot.daily.isEmpty,
              pricing.refresh.isAllowed,
              pricing.refresh.retryUnknown
        else { return snapshot }
        guard let request = Self.unknownPricingRefreshRequest(
            provider: .antigravity,
            daily: CostUsageDailyReport(data: snapshot.daily, summary: nil),
            now: now,
            cacheRoot: pricing.cacheRoot,
            client: pricing.client)
        else {
            await self.refreshPricingIfAllowed(
                options: PricingRefreshOptions(
                    provider: pricing.refresh.provider, isAllowed: true, retryUnknown: true, inBackground: true),
                now: now,
                cacheRoot: pricing.cacheRoot,
                client: pricing.client)
            return snapshot
        }
        guard await Self.refreshUnknownPricingIfNeeded(request, inBackground: pricing.refresh.inBackground)
        else { return snapshot }
        let repriced = try await self.loadAntigravityLocalSnapshot(
            context: context,
            now: now,
            historyDays: historyDays,
            calendar: calendar,
            pricingCacheRoot: pricing.cacheRoot)
        // A pricing download must not replace a complete scan with history truncated in the meantime.
        guard let repriced, snapshot.historyScanIsPartial || !repriced.historyScanIsPartial else { return snapshot }
        return repriced
    }

    private static func loadAntigravityLocalSnapshot(
        context: AntigravityLocalReader.Context,
        now: Date,
        historyDays: Int,
        calendar: Calendar,
        pricingCacheRoot: URL?) async throws -> CostUsageTokenSnapshot?
    {
        let reportResult = try await CostUsageScanExecutor.run { checkCancellation in
            try AntigravityLocalReader.makeDailyReportWithStatus(
                context: context,
                calendar: calendar,
                estimateCost: true,
                pricingCacheRoot: pricingCacheRoot,
                checkCancellation: checkCancellation)
        }
        // Partial scans keep their rows as a marked lower bound; contradicted or unstable evidence stays
        // unpublishable because the surviving rows may be wrong, not merely incomplete.
        guard reportResult.isAvailable
            || (!reportResult.report.data.isEmpty && !reportResult.evidenceIsContradicted
                && !reportResult.evidenceIsUnstable)
        else { return nil }
        let report = reportResult.report
        guard !report.data.isEmpty || reportResult.isComplete else { return nil }
        let entries = CostReportingPeriod.rolling(days: historyDays).entries(report.data, now: now, calendar: calendar)
        let costs = entries.compactMap(\.costUSD)
        let summary: CostUsageDailyReport.Summary? = entries.isEmpty ? nil : .init(
            totalInputTokens: nil,
            totalOutputTokens: nil,
            totalTokens: CheckedSum.integers(entries.compactMap(\.totalTokens)),
            totalCostUSD: costs.isEmpty ? nil : costs.reduce(0, +))
        let daily = CostUsageDailyReport(data: entries, summary: summary)
        return Self.tokenSnapshot(
            from: daily,
            now: now,
            historyDays: historyDays,
            useCurrentLocalDayForSession: true,
            calendar: calendar,
            historyCoverageIsEstablished: reportResult.isComplete,
            historyScanIsPartial: !reportResult.isComplete,
            costProvenance: daily.summary?.totalCostUSD == nil ? .unknown : .listPriceEstimate)
    }

    private struct UnknownPricingRefreshRequest: Sendable {
        let targets: Set<ModelsDevPricingTarget>
        let now: Date
        let cacheRoot: URL?
        let client: ModelsDevClient
    }

    private static func unknownPricingRefreshRequest(
        provider: UsageProvider,
        daily: CostUsageDailyReport,
        now: Date,
        cacheRoot: URL?,
        client: ModelsDevClient) -> UnknownPricingRefreshRequest?
    {
        guard provider == .codex || provider == .claude || provider == .antigravity else { return nil }
        var targets = Set<ModelsDevPricingTarget>()
        for entry in daily.data {
            for breakdown in entry.modelBreakdowns ?? [] {
                guard breakdown.costUSD == nil else { continue }
                let pricingTargets: [(providerID: String, modelID: String)]
                if provider == .antigravity {
                    pricingTargets = AntigravityLocalReader.pricingRefreshTargets(for: breakdown.modelName)
                } else if provider == .codex {
                    guard CodexSubscriptionModel.countsTowardSubscription(modelName: breakdown.modelName)
                    else { continue }
                    guard !CostUsagePricing.isCodexUnattributedModel(breakdown.modelName) else { continue }
                    pricingTargets = CostUsagePricing.codexModelsDevPricingTargets(for: breakdown.modelName)
                } else {
                    pricingTargets = CostUsagePricing.claudeModelsDevPricingTargets(for: breakdown.modelName)
                }
                for target in pricingTargets {
                    targets.insert(ModelsDevPricingTarget(providerID: target.providerID, modelID: target.modelID))
                }
            }
        }
        guard !targets.isEmpty else { return nil }

        return UnknownPricingRefreshRequest(
            targets: targets,
            now: now,
            cacheRoot: cacheRoot,
            client: client)
    }

    private static func refreshUnknownPricingIfNeeded(
        _ request: UnknownPricingRefreshRequest,
        inBackground: Bool) async -> Bool
    {
        func refreshTargets() async -> Bool {
            let targetsByProvider = Dictionary(grouping: request.targets, by: \.providerID)
            for providerID in targetsByProvider.keys.sorted() {
                let modelIDs = Set(targetsByProvider[providerID, default: []].map(\.modelID))
                let outcome = await ModelsDevPricingPipeline.refreshForUnknownModelsIfNeeded(
                    providerID: providerID,
                    modelIDs: modelIDs,
                    now: request.now,
                    cacheRoot: request.cacheRoot,
                    client: request.client)
                if outcome == .pricingAvailable {
                    return true
                }
            }
            // An earlier group may refresh the shared catalog without resolving its own alias.
            let catalog = ModelsDevCache.load(now: request.now, cacheRoot: request.cacheRoot).artifact?.catalog
            return request.targets.contains {
                catalog?.pricing(providerID: $0.providerID, modelID: $0.modelID) != nil
            }
        }

        if inBackground {
            Task.detached(priority: .utility) {
                _ = await refreshTargets()
            }
            return false
        }
        return await refreshTargets()
    }

    static func loadCachedCodexTokenSnapshot(
        now: Date = Date(),
        codexHomePath: String? = nil,
        codexCreator: CodexSessionCreator? = nil,
        historyDays: Int = 30,
        allowScopedCodexHome: Bool = false,
        includeProjectAndSessionBreakdowns: Bool = true,
        scannerOptions overrideScannerOptions: CostUsageScanner.Options? = nil) async -> CostUsageTokenSnapshot?
    {
        await self.loadCachedCodexTokenSnapshotResult(
            now: now,
            codexHomePath: codexHomePath,
            codexCreator: codexCreator,
            historyDays: historyDays,
            allowScopedCodexHome: allowScopedCodexHome,
            includeProjectAndSessionBreakdowns: includeProjectAndSessionBreakdowns,
            scannerOptions: overrideScannerOptions)?.snapshot
    }

    static func loadCachedCodexTokenActivity(
        now: Date = Date(),
        codexHomePath: String? = nil,
        codexCreator: CodexSessionCreator? = nil,
        maximumDays: Int = 365,
        scannerOptions overrideScannerOptions: CostUsageScanner.Options? = nil) async
        -> CostUsageTokenActivityCache?
    {
        try? await CostUsageScanExecutor.run { _ -> CostUsageTokenActivityCache? in
            // Provider-specific by design: cached activity is read from the Codex ledger's fixed scanner scope.
            let options = Self.resolvedScannerOptions(
                overrideScannerOptions,
                provider: .codex,
                codexHomePath: codexHomePath)
            let days = max(1, min(365, maximumDays))
            let since = options.calendar.date(byAdding: .day, value: -(days - 1), to: now) ?? now
            let requestedRange = CostUsageScanner.CostUsageDayRange(
                since: since,
                until: now,
                calendar: options.calendar)
            let roots = CostUsageScanner.codexSessionsRoots(options: options)
            let rootsFingerprint = CostUsageScanner.codexRootsFingerprint(options: options)
            let cache = CostUsageStoreAccess.readView(
                cacheRoot: options.cacheRoot,
                calendar: options.calendar,
                purpose: .activity).scoped(to: roots)
            guard cache.timeZoneIdentifier == options.calendar.timeZone.identifier,
                  cache.roots == rootsFingerprint,
                  !cache.hasPendingScan,
                  let cachedSince = cache.scanSinceKey,
                  let cachedUntil = cache.scanUntilKey
            else { return nil }

            let coverageSince = max(cachedSince, requestedRange.scanSinceKey)
            let coverageUntil = min(cachedUntil, requestedRange.scanUntilKey)
            guard coverageSince <= coverageUntil else { return nil }
            let scoped = cache.scoped(to: codexCreator)
            let daily = scoped.days.keys
                .filter { $0 >= coverageSince && $0 <= coverageUntil }
                .sorted()
                .map { day -> CostUsageDailyReport.Entry in
                    var total = 0
                    for (model, packed) in scoped.days[day, default: [:]] {
                        guard CodexSubscriptionModel.countsTowardSubscription(modelName: model) else {
                            continue
                        }
                        for value in [packed[safe: 0] ?? 0, packed[safe: 2] ?? 0] {
                            let addition = total.addingReportingOverflow(max(0, value))
                            total = addition.overflow ? Int.max : addition.partialValue
                        }
                    }
                    return CostUsageDailyReport.Entry(
                        date: day,
                        inputTokens: nil,
                        outputTokens: nil,
                        totalTokens: total,
                        costUSD: nil,
                        modelsUsed: nil,
                        modelBreakdowns: nil)
                }
            return CostUsageTokenActivityCache(
                daily: daily,
                coverageSinceKey: coverageSince,
                coverageUntilKey: coverageUntil)
        }
    }

    static func loadCachedCodexTokenSnapshotResult(
        now: Date = Date(),
        codexHomePath: String? = nil,
        codexCreator: CodexSessionCreator? = nil,
        historyDays: Int = 30,
        allowScopedCodexHome: Bool = false,
        includeProjectAndSessionBreakdowns: Bool = true,
        requireCompleteHistory: Bool = false,
        scannerOptions overrideScannerOptions: CostUsageScanner.Options? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment) async
        -> CachedCodexTokenSnapshotResult?
    {
        let scopedCodexHomePath = codexHomePath?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard scopedCodexHomePath?.isEmpty != false || allowScopedCodexHome else { return nil }

        // Snapshot assembly can touch many SQLite rows; keep it off the cooperative pool
        // alongside the scans themselves.
        return try? await CostUsageScanExecutor.run { check -> CachedCodexTokenSnapshotResult? in
            try check()
            let clampedHistoryDays = max(1, historyDays)
            // Provider-specific by design: cached Codex token publication uses the Codex scanner and its roots.
            let options = Self.resolvedScannerOptions(
                overrideScannerOptions,
                provider: .codex,
                codexHomePath: codexHomePath)
            let since = CostReportingPeriod.rolling(days: clampedHistoryDays)
                .bounds(now: now, calendar: options.calendar).lowerBound
            let range = CostUsageScanner.CostUsageDayRange(
                since: since,
                until: now,
                calendar: options.calendar)
            let roots = CostUsageScanner.codexSessionsRoots(options: options)
            let rootsFingerprint = CostUsageScanner.codexRootsFingerprint(options: options)
            let source = Self.codexReportView(options: options, range: range, creator: codexCreator)
            let cache = source.scoped(to: codexCreator)
            var reports: [CostUsageDailyReport] = []
            var projects: [CostUsageProjectBreakdown] = []
            var sessions: [CostUsageSessionBreakdown] = []
            // Raw inputs for the derived result fields below: the native cache's own scan
            // time, every constituent scan time, and whether a second source joined the merge.
            var nativeScanAt: Date?
            var scanTimes: [Date] = []
            var staleSnapshotUpdatedAt: Date?
            let nativeHistoryCoverageIsEstablished = source.historyCoverageIsEstablished(
                range: range,
                rootsFingerprint: rootsFingerprint)
            // Final catch-up publication must not fall back to the report from before a new pending scan.
            guard !requireCompleteHistory || nativeHistoryCoverageIsEstablished else { return nil }

            if codexCreator == nil, !nativeHistoryCoverageIsEstablished,
               let previous = cache.previousReport(
                   range: range,
                   rootsFingerprint: rootsFingerprint)
            {
                reports.append(previous.report)
                staleSnapshotUpdatedAt = previous.updatedAt
                if let updatedAt = previous.updatedAt {
                    scanTimes.append(updatedAt)
                }
            } else if cache.timeZoneIdentifier == range.calendar.timeZone.identifier,
                      !cache.days.isEmpty,
                      cache.roots == rootsFingerprint,
                      !cache.windowExpandsCache(range)
            {
                let projections = cache.reports(
                    range: range,
                    cacheRoot: options.cacheRoot,
                    roots: roots,
                    includeBreakdowns: includeProjectAndSessionBreakdowns,
                    includeProjects: cache.projectMetadataVersion == CostUsageScanner.codexProjectMetadataVersion)
                let daily = projections.daily
                if !daily.data.isEmpty {
                    reports.append(daily)
                    if cache.lastScanUnixMs > 0 {
                        let scanAt = Date(timeIntervalSince1970: TimeInterval(cache.lastScanUnixMs) / 1000)
                        nativeScanAt = scanAt
                        scanTimes.append(scanAt)
                    }
                    if includeProjectAndSessionBreakdowns {
                        sessions = projections.sessions
                        projects = projections.projects
                        (projects, sessions) = Self.codexBreakdownsWithMetadata(
                            sessions,
                            projects: projects,
                            projectSessionIDs: cache.projectSessionIDs(range: range),
                            sessionsRoot: roots.first,
                            environment: environment)
                    }
                }
            }

            // A completed scan can legitimately have no rows (a fresh account or a quiet
            // window). Keep that established-empty state across app restarts instead of
            // collapsing it back to "unavailable" merely because the cache has no day map.
            if reports.isEmpty, nativeHistoryCoverageIsEstablished {
                reports.append(Self.establishedEmptyCodexDailyReport)
                if cache.lastScanUnixMs > 0 {
                    let scanAt = Date(timeIntervalSince1970: TimeInterval(cache.lastScanUnixMs) / 1000)
                    nativeScanAt = scanAt
                    scanTimes.append(scanAt)
                }
            }

            let nativeDetailsAreComplete = includeProjectAndSessionBreakdowns && nativeHistoryCoverageIsEstablished
                && (cache.days.isEmpty || cache.projectMetadataVersion == CostUsageScanner.codexProjectMetadataVersion)

            try check()
            guard !reports.isEmpty else { return nil }
            // `previous` is an exact report captured before the current bounded refresh became
            // pending. Its rows remain established even though native catch-up is still active;
            // `staleSnapshotUpdatedAt` keeps refresh scheduling and stale presentation explicit.
            let displayedHistoryCoverageIsEstablished = nativeHistoryCoverageIsEstablished
                || staleSnapshotUpdatedAt != nil
            // updatedAt keeps the caches' real (oldest) scan time; stamping the hydration time
            // would let stale token rows inherit app-start freshness (#1964). lastRefreshAt
            // drives TTL suppression and stays native-only: a merged load must never delay a
            // rescan on the strength of another source's scan.
            return CachedCodexTokenSnapshotResult(
                snapshot: Self.tokenSnapshot(
                    from: CostUsageDailyReport.merged(reports, calendar: options.calendar),
                    now: now,
                    historyDays: clampedHistoryDays,
                    calendar: options.calendar,
                    historyCoverageIsEstablished: displayedHistoryCoverageIsEstablished,
                    costProvenance: .listPriceEstimate,
                    projects: Self.mergedProjectBreakdowns(projects),
                    sessions: sessions,
                    detailsAreComplete: nativeDetailsAreComplete,
                    updatedAt: scanTimes.min()),
                lastRefreshAt: staleSnapshotUpdatedAt != nil ? nil : nativeScanAt,
                staleSnapshotUpdatedAt: staleSnapshotUpdatedAt)
        }
    }

    /// Providers whose token-cost snapshot `loadTokenSnapshot` can produce.
    static func supportsTokenSnapshot(_ provider: UsageProvider) -> Bool {
        ProviderDescriptorRegistry.descriptor(for: provider).tokenCost.supportsTokenSnapshot
    }

    static func tokenSnapshot(
        from daily: CostUsageDailyReport,
        now: Date,
        historyDays: Int = 30,
        currencyCode: String = "USD",
        useCurrentLocalDayForSession: Bool = true,
        calendar: Calendar = .current,
        historyCoverageIsEstablished: Bool = true,
        historyScanIsPartial: Bool = false,
        monetaryValuesAreAvailable: Bool = true,
        costProvenance: CostProvenance = .unknown,
        credentialScopeFingerprint: String? = nil,
        historyLabel: String? = nil,
        projects: [CostUsageProjectBreakdown] = [],
        sessions: [CostUsageSessionBreakdown] = [],
        detailsAreComplete: Bool = false,
        updatedAt: Date? = nil) -> CostUsageTokenSnapshot
    {
        let sessionEntry = useCurrentLocalDayForSession
            ? CostUsageTokenSnapshot.entry(in: daily.data, forLocalDayContaining: now, calendar: calendar)
            : CostUsageTokenSnapshot.latestEntry(in: daily.data)
        let requests = daily.data.compactMap(\.requestCount)
        let requestsAreComplete = !requests.isEmpty && requests.count == daily.data.count
        let establishedEmptyHistory = historyCoverageIsEstablished && !historyScanIsPartial && daily.data.isEmpty
        let emptySession: Int? = historyCoverageIsEstablished && !historyScanIsPartial ? 0 : nil
        let sessionCostUSD = monetaryValuesAreAvailable
            ? (sessionEntry.map(\.costUSD) ?? emptySession.map(Double.init)) : nil
        // Prefer summary totals when present; fall back to summing daily entries. A non-empty
        // row set where every row carries an explicit value is a known total even when it sums
        // to zero; keep nil only for genuinely missing values.
        let last30DaysCostUSD = monetaryValuesAreAvailable ? daily.summary?.totalCostUSD
            ?? (!daily.data.isEmpty && daily.data.allSatisfy { $0.costUSD != nil }
                ? daily.data.compactMap(\.costUSD).reduce(0, +)
                : establishedEmptyHistory ? 0 : nil) : nil
        let last30DaysTokens = daily.summary?.totalTokens
            ?? (!daily.data.isEmpty && daily.data.allSatisfy { $0.totalTokens != nil }
                ? CheckedSum.integers(daily.data.compactMap(\.totalTokens))
                : establishedEmptyHistory ? 0 : nil)

        return CostUsageTokenSnapshot(
            sessionTokens: sessionEntry.map(\.totalTokens) ?? emptySession,
            sessionCostUSD: sessionCostUSD,
            sessionRequests: sessionEntry.map(\.requestCount) ?? (requests.isEmpty ? nil : emptySession),
            last30DaysTokens: last30DaysTokens,
            last30DaysCostUSD: last30DaysCostUSD,
            last30DaysRequests: requestsAreComplete ? CheckedSum.integers(requests) : nil,
            currencyCode: currencyCode,
            historyDays: historyDays,
            historyCoverageIsEstablished: historyCoverageIsEstablished,
            historyScanIsPartial: historyScanIsPartial,
            historyLabel: historyLabel,
            costProvenance: costProvenance,
            credentialScopeFingerprint: credentialScopeFingerprint,
            daily: daily.data,
            projects: projects,
            sessions: sessions,
            detailsAreComplete: detailsAreComplete,
            hourly: daily.hourly,
            quotaSlices: daily.quotaSlices,
            updatedAt: updatedAt ?? now)
    }

    package static func resolvedCodexScanDurationPerRefresh(
        provider: UsageProvider,
        bypassScannerDebounce: Bool,
        configuredDuration: TimeInterval?) -> TimeInterval?
    {
        // Provider-specific by design: only Codex refresh uses a bounded initial scan before background catch-up.
        guard provider == .codex,
              bypassScannerDebounce,
              configuredDuration == nil
        else { return configuredDuration }

        // UsageStore refreshes set bypassScannerDebounce. Bound that first app scan too,
        // so it can publish a partial snapshot and hand remaining work to the persistent
        // catch-up loop instead of consuming the whole 512 MiB byte budget continuously.
        return self.codexAutomaticScanDurationPerRefresh
    }

    private static func configureScannerRefresh(
        _ options: inout CostUsageScanner.Options,
        provider: UsageProvider,
        forceRefresh: Bool,
        bypassScannerDebounce: Bool)
    {
        if provider == .claude {
            options.claudeLogProviderFilter = .excludeVertexAI
        }
        if forceRefresh || bypassScannerDebounce {
            options.refreshMinIntervalSeconds = 0
        }
        options.maxCodexScanDurationPerRefresh = self.resolvedCodexScanDurationPerRefresh(
            provider: provider,
            bypassScannerDebounce: bypassScannerDebounce,
            configuredDuration: options.maxCodexScanDurationPerRefresh)
    }

    static func mergedProjectBreakdowns(
        _ projects: [CostUsageProjectBreakdown]) -> [CostUsageProjectBreakdown]
    {
        var dailyByPath: [String: [CostUsageDailyReport]] = [:]
        var namesByPath: [String: String] = [:]
        var projectlessByPath: [String: Bool] = [:]
        var sourceDailyByProjectPath: [String: [String: [CostUsageDailyReport]]] = [:]
        var sourceNamesByProjectPath: [String: [String: String]] = [:]
        for project in projects {
            let key = project.path ?? ""
            if namesByPath[key] == nil || projectlessByPath[key] != false || !project.isProjectless {
                namesByPath[key] = project.name
            }
            projectlessByPath[key] = (projectlessByPath[key] ?? true) && project.isProjectless
            dailyByPath[key, default: []].append(CostUsageDailyReport(data: project.daily, summary: nil))
            let sources = project.sources.isEmpty
                ? [
                    CostUsageProjectSourceBreakdown(
                        name: project.name,
                        path: project.path,
                        totalTokens: project.totalTokens,
                        totalCostUSD: project.totalCostUSD,
                        daily: project.daily,
                        modelBreakdowns: project.modelBreakdowns),
                ]
                : project.sources
            for source in sources {
                let sourceKey = source.path ?? ""
                sourceNamesByProjectPath[key, default: [:]][sourceKey] = source.name
                sourceDailyByProjectPath[key, default: [:]][sourceKey, default: []]
                    .append(CostUsageDailyReport(data: source.daily, summary: nil))
            }
        }
        return dailyByPath.map { key, reports in
            let merged = CostUsageDailyReport.merged(reports)
            return CostUsageProjectBreakdown(
                name: namesByPath[key] ?? CostUsageProjectBreakdown.unknownProjectName,
                path: key.isEmpty ? nil : key,
                totalTokens: merged.summary?.totalTokens,
                totalCostUSD: merged.summary?.totalCostUSD,
                daily: merged.data,
                modelBreakdowns: Self.projectModelBreakdowns(from: merged.data),
                sources: Self.mergedProjectSources(
                    sourceDailyByPath: sourceDailyByProjectPath[key] ?? [:],
                    sourceNamesByPath: sourceNamesByProjectPath[key] ?? [:]),
                isProjectless: projectlessByPath[key] == true)
        }
        .sorted { lhs, rhs in
            let lhsCost = lhs.totalCostUSD ?? -1
            let rhsCost = rhs.totalCostUSD ?? -1
            if lhsCost != rhsCost {
                return lhsCost > rhsCost
            }
            let lhsTokens = lhs.totalTokens ?? -1
            let rhsTokens = rhs.totalTokens ?? -1
            if lhsTokens != rhsTokens {
                return lhsTokens > rhsTokens
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    private static func mergedProjectSources(
        sourceDailyByPath: [String: [CostUsageDailyReport]],
        sourceNamesByPath: [String: String]) -> [CostUsageProjectSourceBreakdown]
    {
        sourceDailyByPath.map { key, reports in
            let merged = CostUsageDailyReport.merged(reports)
            return CostUsageProjectSourceBreakdown(
                name: sourceNamesByPath[key] ?? CostUsageProjectBreakdown.unknownProjectName,
                path: key.isEmpty ? nil : key,
                totalTokens: merged.summary?.totalTokens,
                totalCostUSD: merged.summary?.totalCostUSD,
                daily: merged.data,
                modelBreakdowns: Self.projectModelBreakdowns(from: merged.data))
        }
        .sorted { lhs, rhs in
            let lhsCost = lhs.totalCostUSD ?? -1
            let rhsCost = rhs.totalCostUSD ?? -1
            if lhsCost != rhsCost {
                return lhsCost > rhsCost
            }
            let lhsTokens = lhs.totalTokens ?? -1
            let rhsTokens = rhs.totalTokens ?? -1
            if lhsTokens != rhsTokens {
                return lhsTokens > rhsTokens
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    private static func projectModelBreakdowns(
        from entries: [CostUsageDailyReport.Entry]) -> [CostUsageDailyReport.ModelBreakdown]?
    {
        let summaries = CostUsageDailyReport.modelCostSummaries(from: entries)
        guard !summaries.isEmpty else { return nil }
        return CostUsageDailyReport.sortedModelBreakdowns(summaries)
    }
}

extension CostUsageFetcher {
    static func codexScanProgressKey(
        cache: CostUsageCache,
        scopedFiles: [String: CostUsageFileUsage]) -> String
    {
        var progressHasher = Hasher()
        progressHasher.combine(cache.codexScanCompletedFiles)

        for (path, usage) in scopedFiles.sorted(by: { $0.key < $1.key }) {
            progressHasher.combine(path)
            progressHasher.combine(usage.codexScanFileId)
            progressHasher.combine(usage.codexScanTargetSize)
            progressHasher.combine(usage.codexScanComplete)
            if usage.codexScanComplete == false {
                progressHasher.combine(usage.parsedBytes)
                progressHasher.combine(usage.size)
                progressHasher.combine(usage.codexJSONLResumeState?.offset)
            }
            let hasBufferedRetry = usage.hasBufferedCodexForkRetryLines
            progressHasher.combine(hasBufferedRetry)
            if hasBufferedRetry {
                progressHasher.combine(usage.forkedFromId)
                progressHasher.combine(usage.forkBaselineDependencyKey)
                progressHasher.combine(usage.hasBufferedCodexSubagentLines)
                progressHasher.combine(usage.hasBufferedCodexUnresolvedForkLines)
            }
        }

        if let discovery = cache.codexSessionDiscovery {
            progressHasher.combine(discovery.generation)
            progressHasher.combine(discovery.directoryPaths.count)
            progressHasher.combine(discovery.nextDirectoryIndex)
            progressHasher.combine(discovery.filePaths.count)
            progressHasher.combine(discovery.nextFileIndex)
            progressHasher.combine(discovery.headScan?.path)
            progressHasher.combine(discovery.headScan?.offset)
            progressHasher.combine(discovery.headScan?.resumeState?.offset)
            progressHasher.combine(discovery.filePathBySessionId.count)
            progressHasher.combine(discovery.missingSessionIds.sorted())
            progressHasher.combine(discovery.pendingSessionIds.sorted())
            progressHasher.combine(discovery.validationDirectoryIndex)
            progressHasher.combine(discovery.isComplete)
        } else {
            progressHasher.combine("no-discovery")
        }

        if let lookback = cache.codexActiveLookbackState {
            progressHasher.combine(lookback.scanSinceKey)
            progressHasher.combine(lookback.rootPaths.sorted())
            progressHasher.combine("next-day")
            for (root, dayKey) in lookback.nextDayKeyByRoot.sorted(by: { $0.key < $1.key }) {
                progressHasher.combine(root)
                progressHasher.combine(dayKey)
            }
            progressHasher.combine("next-directory-offset")
            progressHasher.combine(lookback.nextDirectoryOffsetByRoot == nil)
            for (root, offset) in (lookback.nextDirectoryOffsetByRoot ?? [:]).sorted(by: { $0.key < $1.key }) {
                progressHasher.combine(root)
                progressHasher.combine(offset)
            }
            progressHasher.combine(lookback.completedRootPaths.sorted())
            progressHasher.combine(lookback.pendingFilePaths.sorted())
            progressHasher.combine(lookback.legacyRecursivePendingRootPaths.sorted())
            progressHasher.combine("current-window-next-day")
            progressHasher.combine(lookback.currentWindowNextDayKeyByRoot == nil)
            for (root, dayKey) in (lookback.currentWindowNextDayKeyByRoot ?? [:]).sorted(by: { $0.key < $1.key }) {
                progressHasher.combine(root)
                progressHasher.combine(dayKey)
            }
            progressHasher.combine("current-window-directory-offset")
            progressHasher.combine(lookback.currentWindowDirectoryOffsetByRoot == nil)
            for (root, offset) in (lookback.currentWindowDirectoryOffsetByRoot ?? [:])
                .sorted(by: { $0.key < $1.key })
            {
                progressHasher.combine(root)
                progressHasher.combine(offset)
            }
            progressHasher.combine("completed-current-window-roots")
            progressHasher.combine(lookback.completedCurrentWindowRootPaths == nil)
            progressHasher.combine((lookback.completedCurrentWindowRootPaths ?? []).sorted())
            progressHasher.combine("current-window-flat-directory-offset")
            progressHasher.combine(lookback.currentWindowFlatDirectoryOffsetByRoot == nil)
            for (root, offset) in (lookback.currentWindowFlatDirectoryOffsetByRoot ?? [:])
                .sorted(by: { $0.key < $1.key })
            {
                progressHasher.combine(root)
                progressHasher.combine(offset)
            }
            progressHasher.combine("completed-current-window-flat-roots")
            progressHasher.combine(lookback.completedCurrentWindowFlatRootPaths == nil)
            progressHasher.combine((lookback.completedCurrentWindowFlatRootPaths ?? []).sorted())
            progressHasher.combine(lookback.cacheWideMigrationQueueActive)
        } else {
            progressHasher.combine("no-lookback")
        }

        if let inventoryPaths = cache.codexScanInventoryPaths {
            progressHasher.combine("inventory")
            progressHasher.combine(inventoryPaths.sorted())
        } else {
            progressHasher.combine("no-inventory")
        }

        return "v2:\(scopedFiles.count):\(progressHasher.finalize())"
    }
}
