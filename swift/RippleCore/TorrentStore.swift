import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers

public struct DockTransferStatus: Equatable, Sendable {
    public let downloadSpeedBps: UInt64
    public let uploadSpeedBps: UInt64
    public let activeTorrentCount: Int
    public let showSpeedBadges: Bool

    public init(
        downloadSpeedBps: UInt64,
        uploadSpeedBps: UInt64,
        activeTorrentCount: Int,
        showSpeedBadges: Bool
    ) {
        self.downloadSpeedBps = downloadSpeedBps
        self.uploadSpeedBps = uploadSpeedBps
        self.activeTorrentCount = activeTorrentCount
        self.showSpeedBadges = showSpeedBadges
    }
}

@MainActor
@Observable
public final class TorrentStore {
    public var sidebarDestination: SidebarDestination = .filter(.all) {
        didSet {
            if sidebarDestination == .search {
                searchFocusRequestID &+= 1
            }
        }
    }
    public var searchFocusRequestID: Int = 0
    public var sortOption: TorrentSortOption = .addedOrder
    public var sortAscending: Bool = true
    public var searchText: String = ""

    public var isSearching: Bool {
        sidebarDestination == .search
    }

    public func requestSearchFocus() {
        if sidebarDestination != .search {
            sidebarDestination = .search
        } else {
            searchFocusRequestID &+= 1
        }
    }

    public var selectedFilter: TorrentFilter {
        get {
            if case .filter(let filter) = sidebarDestination {
                return filter
            }
            return .all
        }
        set {
            sidebarDestination = .filter(newValue)
        }
    }
    public var selectedTorrentIDs: Set<UInt32> = [] {
        didSet {
            if primarySelectedID(from: selectedTorrentIDs) != primarySelectedID(from: oldValue) {
                refreshNow()
            }
        }
    }
    public var inspectorTab: InspectorTab = .overview
    public var isInspectorPresented: Bool = true {
        didSet {
            if isInspectorPresented && !oldValue {
                refreshNow()
            }
        }
    }

    public private(set) var settings: RippleSettings
    public private(set) var isRestartingEngine: Bool = false
    public private(set) var pendingAdditions: [PendingMagnetTask] = []
    public private(set) var overview = SessionOverview(
        downloadSpeedBps: 0,
        uploadSpeedBps: 0,
        fetchedBytes: 0,
        uploadedBytes: 0,
        activePeers: 0,
        uptimeSeconds: 0,
        downloadLimitBps: nil,
        uploadLimitBps: nil
    )
    public private(set) var torrents: [TorrentSummary] = []
    public private(set) var selectedDetail: TorrentDetail?
    public private(set) var peerRows: [PeerDisplayRow] = []
    public private(set) var isGeoIPEnabled: Bool = false
    public private(set) var speedHistory: [UInt32: [SpeedSample]] = [:]
    public private(set) var sessionSpeedHistory: [SpeedSample] = []
    public private(set) var lastErrorMessage: String?

    public var onDockStatusChanged: ((DockTransferStatus) -> Void)?

    public var selectedTorrentID: UInt32? {
        get { primarySelectedID(from: selectedTorrentIDs) }
        set { selectedTorrentIDs = newValue.map { [$0] } ?? [] }
    }

    public var defaultDownloadDirectory: URL {
        settings.effectiveDownloadURL
    }

    public var isPreventingSleep: Bool {
        sleepController.isPreventingSleep
    }

    public var activeTransferCount: Int {
        torrents.filter {
            $0.status == .downloading || $0.status == .initializing || $0.status == .seeding
        }.count
    }

    public var currentDockStatus: DockTransferStatus {
        DockTransferStatus(
            downloadSpeedBps: overview.downloadSpeedBps,
            uploadSpeedBps: overview.uploadSpeedBps,
            activeTorrentCount: activeTransferCount,
            showSpeedBadges: settings.showDockSpeedBadges
        )
    }

    private var engine: any RippleEngineProtocol
    private let engineFactory: (@Sendable (EngineConfig) throws -> any RippleEngineProtocol)?
    private let defaults: UserDefaults?
    private let notifier: any DownloadNotifier
    private let trackerListFetcher: any TrackerListFetching
    private let sleepController = SleepPreventionController()
    private var peerRateTracker = PeerRateTracker()
    private var geoipResolver: PeerGeoIPResolver?
    private var loadedGeoIPPath: String?
    private var geoipLoadGeneration: UInt64 = 0
    private var pollingTask: Task<Void, Never>?
    private var isPollingInFlight = false
    private var pendingRefreshRequested = false
    private var engineGeneration: UInt64 = 0
    private var lastHistoryRecordedAt: Date?
    private var hasSeenInitialSnapshot = false
    private var knownUnfinishedIDs: Set<UInt32> = []
    private var autoPausedForRatioIDs: Set<UInt32> = []
    private var ratioExemptIDs: Set<UInt32> = []
    private let maxHistoryPoints = 45
    private let minHistoryInterval: TimeInterval = 0.5

    public init(
        engine: any RippleEngineProtocol,
        settings: RippleSettings = RippleSettings(),
        defaults: UserDefaults? = nil,
        notifier: any DownloadNotifier = SystemDownloadNotifier(),
        trackerListFetcher: any TrackerListFetching = URLSessionTrackerListFetcher(),
        engineFactory: (@Sendable (EngineConfig) throws -> any RippleEngineProtocol)? = nil
    ) {
        self.engine = engine
        self.settings = settings
        self.defaults = defaults
        self.notifier = notifier
        self.trackerListFetcher = trackerListFetcher
        self.engineFactory = engineFactory

        let initialGeoIPPath = settings.effectiveGeoIPDatabasePath
        self.loadedGeoIPPath = initialGeoIPPath
        if let initialGeoIPPath {
            self.geoipResolver = try? PeerGeoIPResolver(contentsOfPath: initialGeoIPPath)
        } else {
            self.geoipResolver = nil
        }
        self.isGeoIPEnabled = self.geoipResolver != nil
    }

    public static func makeLiveStore() throws -> TorrentStore {
        let settings = RippleSettings.load()
        let config = settings.makeEngineConfig()
        let engine = try RippleEngine(config: config)
        let notifier = SystemDownloadNotifier()
        if settings.notifyOnDownloadComplete {
            notifier.requestAuthorizationIfNeeded()
        }
        return TorrentStore(
            engine: engine,
            settings: settings,
            defaults: .standard,
            notifier: notifier,
            engineFactory: { newConfig in
                try RippleEngine(config: newConfig)
            }
        )
    }

    public var filteredTorrents: [TorrentSummary] {
        let filtered: [TorrentSummary]
        switch sidebarDestination {
        case .search:
            let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if query.isEmpty {
                filtered = torrents
            } else {
                filtered = torrents.filter { torrent in
                    torrent.name.lowercased().contains(query)
                        || torrent.infoHash.lowercased().contains(query)
                }
            }
        case .filter(let filter):
            filtered = torrents.filter { filter.matches($0) }
        }
        return sortOption.sort(filtered, ascending: sortAscending)
    }

    public var selectedSummaries: [TorrentSummary] {
        guard !selectedTorrentIDs.isEmpty else { return [] }
        return torrents.filter { selectedTorrentIDs.contains($0.id) }
    }

    public var selectedSummary: TorrentSummary? {
        guard let selectedTorrentID else { return nil }
        return torrents.first(where: { $0.id == selectedTorrentID })
    }

    public var currentSpeedHistory: [SpeedSample] {
        guard let selectedTorrentID else { return [] }
        return speedHistory[selectedTorrentID] ?? []
    }

    public func startPolling() {
        guard pollingTask == nil else { return }
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.pollOnce()
                try? await Task.sleep(for: .milliseconds(750))
            }
        }
    }

    public func stopPolling() {
        pollingTask?.cancel()
        pollingTask = nil
    }

    public func refreshNow() {
        Task { [weak self] in
            await self?.pollOnce()
        }
    }

    public func pollOnce() async {
        guard !isRestartingEngine else { return }
        if isPollingInFlight {
            pendingRefreshRequested = true
            return
        }

        isPollingInFlight = true
        defer {
            isPollingInFlight = false
        }

        repeat {
            pendingRefreshRequested = false
            guard !isRestartingEngine else { break }

            let currentEngine = self.engine
            let generation = self.engineGeneration
            let targetID = isInspectorPresented ? selectedTorrentID : nil
            do {
                let snap = try await Task.detached(priority: .userInitiated) {
                    try currentEngine.snapshot(selectedTorrentId: targetID)
                }.value
                if generation == self.engineGeneration && !self.isRestartingEngine {
                    applySnapshot(snap, at: Date())
                }
            } catch {
                if generation == self.engineGeneration && !self.isRestartingEngine {
                    lastErrorMessage = error.localizedDescription
                }
            }
        } while pendingRefreshRequested && !isRestartingEngine
    }

    public func applySnapshot(_ snapshot: EngineSnapshot, at timestamp: Date = Date()) {
        overview = snapshot.overview
        torrents = snapshot.torrents

        let activeIDs = Set(snapshot.torrents.map(\.id))
        let prunedSelection = selectedTorrentIDs.intersection(activeIDs)
        if prunedSelection != selectedTorrentIDs {
            selectedTorrentIDs = prunedSelection
        }

        if selectedTorrentID == nil {
            selectedDetail = nil
            peerRows = []
            peerRateTracker.reset()
        } else {
            selectedDetail = snapshot.selectedDetail
            if let detail = snapshot.selectedDetail {
                let rawRows = peerRateTracker.update(
                    torrentID: detail.summary.id,
                    peers: detail.peers,
                    at: timestamp
                )
                peerRows = applyingGeoIP(to: rawRows)
            } else {
                peerRows = []
            }
        }

        handleCompletionNotifications(for: snapshot.torrents, activeIDs: activeIDs)
        updateSleepAssertion()

        autoPausedForRatioIDs = autoPausedForRatioIDs.intersection(activeIDs)
        ratioExemptIDs = ratioExemptIDs.intersection(activeIDs)

        if let targetRatio = settings.seedRatioLimit, targetRatio > 0 {
            for torrent in snapshot.torrents where shouldAutoPauseForRatio(torrent, targetRatio: targetRatio) {
                autoPausedForRatioIDs.insert(torrent.id)
                pauseTorrentByID(torrent.id)
            }
        }

        var updatedHistory = speedHistory
        for existingID in updatedHistory.keys where !activeIDs.contains(existingID) {
            updatedHistory.removeValue(forKey: existingID)
        }

        let shouldRecordSample: Bool
        if let lastTime = lastHistoryRecordedAt {
            shouldRecordSample = timestamp.timeIntervalSince(lastTime) >= minHistoryInterval
        } else {
            shouldRecordSample = true
        }

        if shouldRecordSample {
            lastHistoryRecordedAt = timestamp
            var updatedSessionHistory = sessionSpeedHistory
            updatedSessionHistory.append(
                SpeedSample(
                    timestamp: timestamp,
                    downloadBps: snapshot.overview.downloadSpeedBps,
                    uploadBps: snapshot.overview.uploadSpeedBps
                )
            )
            if updatedSessionHistory.count > maxHistoryPoints {
                updatedSessionHistory.removeFirst(updatedSessionHistory.count - maxHistoryPoints)
            }
            sessionSpeedHistory = updatedSessionHistory

            for torrent in snapshot.torrents {
                var samples = updatedHistory[torrent.id] ?? []
                samples.append(
                    SpeedSample(
                        timestamp: timestamp,
                        downloadBps: torrent.downloadSpeedBps,
                        uploadBps: torrent.uploadSpeedBps
                    )
                )
                if samples.count > maxHistoryPoints {
                    samples.removeFirst(samples.count - maxHistoryPoints)
                }
                updatedHistory[torrent.id] = samples
            }
        }
        speedHistory = updatedHistory

        onDockStatusChanged?(currentDockStatus)
    }

    public func defaultTaskOptions(
        outputFolder: String? = nil,
        startPaused: Bool? = nil
    ) -> AddTaskOptions {
        AddTaskOptions(
            outputFolder: outputFolder,
            startPaused: startPaused ?? settings.startPausedByDefault,
            overwrite: true,
            downloadLimitBps: nil,
            uploadLimitBps: nil,
            peerLimit: nil,
            onlyFiles: nil,
            onlyFilesRegex: nil,
            customTrackers: []
        )
    }

    public func testTrackerListURL(_ rawURL: String) async throws -> [String] {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty else {
            throw TrackerListFetchError.invalidURL
        }
        let fetcher = self.trackerListFetcher
        return try await fetcher.fetchTrackers(from: url)
    }

    public func previewMagnet(
        _ magnetOrURL: String,
        customTrackers: [String] = []
    ) async throws -> TorrentPreview {
        let engine = self.engine
        let remoteTrackers = await fetchRemoteTrackersIfConfigured()
        let mergedTrackers = TrackerListParser.merge(primary: customTrackers, additional: remoteTrackers)
        return try await Task.detached(priority: .userInitiated) {
            try engine.previewMagnet(magnetOrUrl: magnetOrURL, customTrackers: mergedTrackers)
        }.value
    }

    public func previewTorrentFile(_ fileURL: URL) async throws -> TorrentPreview {
        let engine = self.engine
        let path = fileURL.path
        return try await Task.detached(priority: .userInitiated) {
            try engine.previewTorrentFile(filePath: path)
        }.value
    }

    public func addMagnet(_ magnetOrURL: String, options: AddTaskOptions? = nil) {
        let engine = self.engine
        let baseOptions = options ?? defaultTaskOptions()
        let pending = PendingMagnetTask(label: MagnetLinkHelper.displayLabel(for: magnetOrURL))
        pendingAdditions.append(pending)
        updateSleepAssertion()

        Task { [weak self] in
            defer {
                self?.pendingAdditions.removeAll { $0.id == pending.id }
                self?.updateSleepAssertion()
            }
            let remoteTrackers = await self?.fetchRemoteTrackersIfConfigured() ?? []
            let resolvedOptions = Self.mergingTrackers(remoteTrackers, into: baseOptions)
            do {
                let id = try await Task.detached(priority: .userInitiated) {
                    try engine.addMagnet(magnetOrUrl: magnetOrURL, options: resolvedOptions)
                }.value
                self?.selectedTorrentID = id
                await self?.pollOnce()
            } catch {
                self?.lastErrorMessage = error.localizedDescription
            }
        }
    }

    public func addTorrentFile(_ fileURL: URL, options: AddTaskOptions? = nil) {
        let engine = self.engine
        let path = fileURL.path
        let baseOptions = options ?? defaultTaskOptions()
        Task { [weak self] in
            let remoteTrackers = await self?.fetchRemoteTrackersIfConfigured() ?? []
            let resolvedOptions = Self.mergingTrackers(remoteTrackers, into: baseOptions)
            do {
                let id = try await Task.detached(priority: .userInitiated) {
                    try engine.addTorrentFile(filePath: path, options: resolvedOptions)
                }.value
                self?.selectedTorrentID = id
                await self?.pollOnce()
            } catch {
                self?.lastErrorMessage = error.localizedDescription
            }
        }
    }

    public func togglePauseResume(_ torrent: TorrentSummary) {
        let shouldResume = torrent.status == .paused || torrent.status == .error
        if shouldResume {
            resumeTorrents([torrent.id])
        } else {
            pauseTorrents([torrent.id])
        }
    }

    public func togglePauseResumeSelected() {
        let items = selectedSummaries
        guard !items.isEmpty else { return }
        let anyActive = items.contains {
            $0.status == .downloading || $0.status == .seeding || $0.status == .initializing
        }
        let ids = Set(items.map(\.id))
        if anyActive {
            pauseTorrents(ids)
        } else {
            resumeTorrents(ids)
        }
    }

    public func pauseTorrents(_ ids: Set<UInt32>) {
        guard !ids.isEmpty else { return }
        let ordered = ids.sorted()
        let engine = self.engine
        Task { [weak self] in
            var firstError: String?
            for id in ordered {
                do {
                    try await Task.detached(priority: .userInitiated) {
                        try engine.pauseTorrent(torrentId: id)
                    }.value
                } catch {
                    if firstError == nil { firstError = error.localizedDescription }
                }
            }
            if let firstError {
                self?.lastErrorMessage = firstError
            }
            await self?.pollOnce()
        }
    }

    public func resumeTorrents(_ ids: Set<UInt32>) {
        guard !ids.isEmpty else { return }
        let ordered = ids.sorted()
        for id in ordered {
            if let item = torrents.first(where: { $0.id == id }), item.finished {
                ratioExemptIDs.insert(id)
                autoPausedForRatioIDs.remove(id)
            }
        }
        let engine = self.engine
        Task { [weak self] in
            var firstError: String?
            for id in ordered {
                do {
                    try await Task.detached(priority: .userInitiated) {
                        try engine.resumeTorrent(torrentId: id)
                    }.value
                } catch {
                    if firstError == nil { firstError = error.localizedDescription }
                }
            }
            if let firstError {
                self?.lastErrorMessage = firstError
            }
            await self?.pollOnce()
        }
    }

    public func pauseAll() {
        let activeIDs = Set(
            torrents
                .filter { $0.status == .downloading || $0.status == .seeding || $0.status == .initializing }
                .map(\.id)
        )
        pauseTorrents(activeIDs)
    }

    public func resumeAll() {
        let pausedIDs = Set(
            torrents
                .filter { $0.status == .paused || $0.status == .error }
                .map(\.id)
        )
        resumeTorrents(pausedIDs)
    }

    public func removeTorrent(_ id: UInt32, deleteFiles: Bool) {
        removeTorrents([id], deleteFiles: deleteFiles)
    }

    public func removeTorrents(_ ids: Set<UInt32>, deleteFiles: Bool) {
        guard !ids.isEmpty else { return }
        let engine = self.engine
        let ordered = ids.sorted()
        Task { [weak self] in
            var firstError: String?
            for id in ordered {
                do {
                    try await Task.detached(priority: .userInitiated) {
                        try engine.removeTorrent(torrentId: id, deleteFiles: deleteFiles)
                    }.value
                    self?.selectedTorrentIDs.remove(id)
                } catch {
                    if firstError == nil { firstError = error.localizedDescription }
                }
            }
            if let firstError {
                self?.lastErrorMessage = firstError
            }
            await self?.pollOnce()
        }
    }

    public func setFileIncluded(torrentID: UInt32, fileIndex: UInt32, included: Bool) {
        setFilesIncluded(torrentID: torrentID, fileIndices: [fileIndex], included: included)
    }

    public func setFilesIncluded(torrentID: UInt32, fileIndices: [UInt32], included: Bool) {
        guard let detail = selectedDetail, detail.summary.id == torrentID else { return }
        var indices = Set(detail.files.filter(\.included).map(\.index))
        if included {
            indices.formUnion(fileIndices)
        } else {
            indices.subtract(fileIndices)
        }
        guard !indices.isEmpty else {
            lastErrorMessage = RippleL10n.string("At least one file must remain selected for download.")
            return
        }
        applyIncludedFiles(torrentID: torrentID, indices: Array(indices).sorted())
    }

    public func setAllFilesIncluded(torrentID: UInt32, included: Bool) {
        guard let detail = selectedDetail, detail.summary.id == torrentID else { return }
        let indices: [UInt32]
        if included {
            indices = detail.files.map(\.index)
        } else if let first = detail.files.first {
            indices = [first.index]
        } else {
            return
        }
        applyIncludedFiles(torrentID: torrentID, indices: indices)
    }

    private func applyIncludedFiles(torrentID: UInt32, indices: [UInt32]) {
        let engine = self.engine
        Task { [weak self] in
            do {
                try await Task.detached(priority: .userInitiated) {
                    try engine.setIncludedFiles(torrentId: torrentID, fileIndices: indices)
                }.value
                await self?.pollOnce()
            } catch {
                self?.lastErrorMessage = error.localizedDescription
            }
        }
    }

    public func setRateLimits(downloadLimitBps: UInt64?, uploadLimitBps: UInt64?) {
        var updated = settings
        updated.globalDownloadLimitKbps = downloadLimitBps.map { Int($0 / 1024) }
        updated.globalUploadLimitKbps = uploadLimitBps.map { Int($0 / 1024) }
        settings = updated
        if let defaults {
            updated.save(to: defaults)
        }

        let engine = self.engine
        Task { [weak self] in
            do {
                try await Task.detached(priority: .userInitiated) {
                    try engine.setRateLimits(
                        downloadLimitBps: downloadLimitBps,
                        uploadLimitBps: uploadLimitBps
                    )
                }.value
                await self?.pollOnce()
            } catch {
                self?.lastErrorMessage = error.localizedDescription
            }
        }
    }

    @discardableResult
    public func applySettings(_ newSettings: RippleSettings) async -> Bool {
        let previousSettings = settings
        let needsRestart = newSettings.requiresEngineRestart(comparedTo: previousSettings)

        if !needsRestart {
            settings = newSettings
            if let defaults {
                newSettings.save(to: defaults)
            }
            if newSettings.notifyOnDownloadComplete && !previousSettings.notifyOnDownloadComplete {
                notifier.requestAuthorizationIfNeeded()
            }
            if newSettings.seedRatioLimit != previousSettings.seedRatioLimit {
                autoPausedForRatioIDs.removeAll()
            }
            updateSleepAssertion()
            onDockStatusChanged?(currentDockStatus)

            if newSettings.effectiveGeoIPDatabasePath != loadedGeoIPPath {
                await reloadGeoIPResolver(for: newSettings.effectiveGeoIPDatabasePath)
            }

            if newSettings.effectiveDownloadLimitBps != previousSettings.effectiveDownloadLimitBps
                || newSettings.effectiveUploadLimitBps != previousSettings.effectiveUploadLimitBps {
                do {
                    let engine = self.engine
                    let down = newSettings.effectiveDownloadLimitBps
                    let up = newSettings.effectiveUploadLimitBps
                    try await Task.detached(priority: .userInitiated) {
                        try engine.setRateLimits(downloadLimitBps: down, uploadLimitBps: up)
                    }.value
                } catch {
                    lastErrorMessage = error.localizedDescription
                    return false
                }
            }
            await pollOnce()
            return true
        }

        guard let engineFactory else {
            settings = newSettings
            if let defaults {
                newSettings.save(to: defaults)
            }
            if newSettings.effectiveGeoIPDatabasePath != loadedGeoIPPath {
                await reloadGeoIPResolver(for: newSettings.effectiveGeoIPDatabasePath)
            }
            updateSleepAssertion()
            onDockStatusChanged?(currentDockStatus)
            return true
        }

        let shouldResumePolling = pollingTask != nil
        stopPolling()
        isRestartingEngine = true
        engineGeneration &+= 1
        defer {
            isRestartingEngine = false
            if shouldResumePolling {
                startPolling()
            }
        }

        let previousEngine = self.engine
        let nextConfig = newSettings.makeEngineConfig()
        let fallbackConfig = previousSettings.makeEngineConfig()

        do {
            let nextEngine = try await Task.detached(priority: .userInitiated) {
                previousEngine.shutdown()
                return try engineFactory(nextConfig)
            }.value
            self.engine = nextEngine
            self.engineGeneration &+= 1
            self.settings = newSettings
            if let defaults {
                newSettings.save(to: defaults)
            }
            if newSettings.notifyOnDownloadComplete {
                notifier.requestAuthorizationIfNeeded()
            }
            autoPausedForRatioIDs.removeAll()
            peerRateTracker.reset()
            sessionSpeedHistory.removeAll()
            hasSeenInitialSnapshot = false
            knownUnfinishedIDs.removeAll()
            isRestartingEngine = false
            if newSettings.effectiveGeoIPDatabasePath != loadedGeoIPPath {
                await reloadGeoIPResolver(for: newSettings.effectiveGeoIPDatabasePath)
            }
            updateSleepAssertion()
            onDockStatusChanged?(currentDockStatus)
            await pollOnce()
            return true
        } catch {
            let initError = error.localizedDescription
            if let recovered = try? await Task.detached(priority: .userInitiated, operation: {
                try engineFactory(fallbackConfig)
            }).value {
                self.engine = recovered
                self.engineGeneration &+= 1
            }
            lastErrorMessage = RippleL10n.format("Failed to apply settings and restart engine: %@", initError)
            return false
        }
    }

    public func openInFinder(_ torrent: TorrentSummary) {
        let folderURL = URL(fileURLWithPath: torrent.outputFolder, isDirectory: true)
        let candidate = folderURL.appendingPathComponent(torrent.name)
        if FileManager.default.fileExists(atPath: candidate.path) {
            NSWorkspace.shared.activateFileViewerSelecting([candidate])
        } else if FileManager.default.fileExists(atPath: folderURL.path) {
            NSWorkspace.shared.activateFileViewerSelecting([folderURL])
        } else {
            openDownloadDirectoryInFinder()
        }
    }

    public func openDownloadDirectoryInFinder() {
        let target = defaultDownloadDirectory
        let fm = FileManager.default
        if !fm.fileExists(atPath: target.path) {
            try? fm.createDirectory(at: target, withIntermediateDirectories: true)
        }
        if fm.fileExists(atPath: target.path) {
            NSWorkspace.shared.open(target)
        } else {
            NSWorkspace.shared.open(target.deletingLastPathComponent())
        }
    }

    public func copyMagnetLink(_ torrent: TorrentSummary) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(torrent.magnetURI, forType: .string)
    }

    public func copyInfoHash(_ torrent: TorrentSummary) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(torrent.infoHash, forType: .string)
    }

    public func exportTorrentData(for torrentID: UInt32) async throws -> Data {
        let engine = self.engine
        return try await Task.detached(priority: .userInitiated) {
            try engine.exportTorrentBytes(torrentId: torrentID)
        }.value
    }

    @discardableResult
    public func exportTorrentFile(_ torrent: TorrentSummary, to destinationURL: URL) async -> Bool {
        do {
            let data = try await exportTorrentData(for: torrent.id)
            try await Task.detached(priority: .userInitiated) {
                try data.write(to: destinationURL, options: .atomic)
            }.value
            return true
        } catch {
            lastErrorMessage = RippleL10n.format(
                "Failed to export .torrent file: %@",
                error.localizedDescription
            )
            return false
        }
    }

    public func presentExportTorrentPanel(for torrent: TorrentSummary) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "torrent")].compactMap { $0 }
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = torrent.suggestedTorrentFilename
        guard panel.runModal() == .OK, let destinationURL = panel.url else {
            return
        }
        Task { [weak self] in
            _ = await self?.exportTorrentFile(torrent, to: destinationURL)
        }
    }

    public func dismissError() {
        lastErrorMessage = nil
    }

    public func shutdown() {
        stopPolling()
        sleepController.end()
        engine.shutdown()
    }

    private func fetchRemoteTrackersIfConfigured() async -> [String] {
        guard settings.enableTrackers,
              let url = settings.effectiveTrackerListURL else {
            return []
        }
        let fetcher = self.trackerListFetcher
        do {
            return try await fetcher.fetchTrackers(from: url)
        } catch {
            return []
        }
    }

    private static func mergingTrackers(
        _ remoteTrackers: [String],
        into options: AddTaskOptions
    ) -> AddTaskOptions {
        guard !remoteTrackers.isEmpty else { return options }
        let merged = TrackerListParser.merge(
            primary: options.customTrackers,
            additional: remoteTrackers
        )
        return AddTaskOptions(
            outputFolder: options.outputFolder,
            startPaused: options.startPaused,
            overwrite: options.overwrite,
            downloadLimitBps: options.downloadLimitBps,
            uploadLimitBps: options.uploadLimitBps,
            peerLimit: options.peerLimit,
            onlyFiles: options.onlyFiles,
            onlyFilesRegex: options.onlyFilesRegex,
            customTrackers: merged
        )
    }

    private func primarySelectedID(from ids: Set<UInt32>) -> UInt32? {
        ids.min()
    }

    private func handleCompletionNotifications(for list: [TorrentSummary], activeIDs: Set<UInt32>) {
        if !hasSeenInitialSnapshot {
            hasSeenInitialSnapshot = true
            knownUnfinishedIDs = Set(list.filter { !$0.finished }.map(\.id))
            return
        }

        knownUnfinishedIDs = knownUnfinishedIDs.intersection(activeIDs)

        for torrent in list {
            if torrent.finished {
                if knownUnfinishedIDs.remove(torrent.id) != nil, settings.notifyOnDownloadComplete {
                    notifier.notifyDownloadCompleted(
                        torrentID: torrent.id,
                        name: torrent.name,
                        totalBytes: torrent.totalBytes
                    )
                }
            } else {
                knownUnfinishedIDs.insert(torrent.id)
            }
        }
    }

    private func updateSleepAssertion() {
        guard settings.preventSleepWhileActive else {
            sleepController.update(shouldPreventSleep: false)
            return
        }
        let hasActiveWork = !pendingAdditions.isEmpty || torrents.contains { torrent in
            switch torrent.status {
            case .downloading, .initializing:
                return true
            case .seeding:
                return torrent.uploadSpeedBps > 0
            case .paused, .error:
                return false
            }
        }
        sleepController.update(shouldPreventSleep: hasActiveWork)
    }

    private func shouldAutoPauseForRatio(_ torrent: TorrentSummary, targetRatio: Double) -> Bool {
        guard torrent.status == .seeding,
              torrent.finished,
              torrent.progressBytes > 0,
              !autoPausedForRatioIDs.contains(torrent.id),
              !ratioExemptIDs.contains(torrent.id) else {
            return false
        }
        let ratio = Double(torrent.uploadedBytes) / Double(torrent.progressBytes)
        return ratio >= targetRatio
    }

    private func pauseTorrentByID(_ id: UInt32) {
        let engine = self.engine
        Task { [weak self] in
            try? await Task.detached(priority: .userInitiated) {
                try engine.pauseTorrent(torrentId: id)
            }.value
            await self?.pollOnce()
        }
    }

    private func reloadGeoIPResolver(for path: String?) async {
        geoipLoadGeneration &+= 1
        let generation = geoipLoadGeneration

        guard let path else {
            geoipResolver = nil
            loadedGeoIPPath = nil
            isGeoIPEnabled = false
            peerRows = applyingGeoIP(to: peerRows)
            return
        }

        let resolved = await Task.detached(priority: .userInitiated) {
            try? PeerGeoIPResolver(contentsOfPath: path)
        }.value

        guard generation == geoipLoadGeneration else { return }
        geoipResolver = resolved
        loadedGeoIPPath = path
        isGeoIPEnabled = resolved != nil
        peerRows = applyingGeoIP(to: peerRows)
    }

    private func applyingGeoIP(to rows: [PeerDisplayRow]) -> [PeerDisplayRow] {
        guard let resolver = geoipResolver else {
            return rows.map { row in
                PeerDisplayRow(
                    peer: row.peer,
                    downloadRateBps: row.downloadRateBps,
                    uploadRateBps: row.uploadRateBps,
                    region: nil
                )
            }
        }
        return rows.map { row in
            PeerDisplayRow(
                peer: row.peer,
                downloadRateBps: row.downloadRateBps,
                uploadRateBps: row.uploadRateBps,
                region: resolver.region(forPeerAddress: row.peer.address)
            )
        }
    }
}
