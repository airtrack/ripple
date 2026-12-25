import Foundation
@testable import RippleCore
import XCTest

private final class MockNotifier: DownloadNotifier, @unchecked Sendable {
    var authRequests = 0
    var completedEvents: [(UInt32, String, UInt64)] = []

    func requestAuthorizationIfNeeded() {
        authRequests += 1
    }

    func notifyDownloadCompleted(torrentID: UInt32, name: String, totalBytes: UInt64) {
        completedEvents.append((torrentID, name, totalBytes))
    }
}

private final class MockTrackerListFetcher: TrackerListFetching, @unchecked Sendable {
    var requestedURLs: [URL] = []
    var result: Result<[String], Error> = .success([])

    func fetchTrackers(from url: URL) async throws -> [String] {
        requestedURLs.append(url)
        return try result.get()
    }
}

private final class MockRippleEngine: RippleEngineProtocol, @unchecked Sendable {
    var pausedIDs: [UInt32] = []
    var resumedIDs: [UInt32] = []
    var removedCalls: [(UInt32, Bool)] = []
    var updatedFilesCalls: [(UInt32, [UInt32])] = []
    var rateLimitCalls: [(UInt64?, UInt64?)] = []
    var addedMagnets: [(String, AddTaskOptions)] = []
    var addedTorrentFiles: [(String, AddTaskOptions)] = []
    var previewedMagnets: [(String, [String])] = []
    var exportedTorrentIDs: [UInt32] = []
    var exportedTorrentBytesResult: Result<Data, Error> = .success(Data("d4:infod4:name4:teste".utf8))
    var previewToReturn: TorrentPreview?
    var snapshotCallCount = 0
    var shutdownCount = 0
    var addMagnetDelayMs: UInt64 = 0
    var snapshotToReturn: EngineSnapshot

    init(snapshot: EngineSnapshot) {
        self.snapshotToReturn = snapshot
    }

    func addMagnet(magnetOrUrl: String, options: AddTaskOptions) throws -> UInt32 {
        if addMagnetDelayMs > 0 {
            Thread.sleep(forTimeInterval: Double(addMagnetDelayMs) / 1000.0)
        }
        addedMagnets.append((magnetOrUrl, options))
        return 99
    }

    func addTorrentFile(filePath: String, options: AddTaskOptions) throws -> UInt32 {
        addedTorrentFiles.append((filePath, options))
        return 100
    }

    func previewMagnet(magnetOrUrl: String, customTrackers: [String]) throws -> TorrentPreview {
        previewedMagnets.append((magnetOrUrl, customTrackers))
        if let previewToReturn {
            return previewToReturn
        }
        return TorrentPreview(infoHash: "abc123", name: "PreviewMagnet", totalBytes: 1024, files: [])
    }

    func previewTorrentFile(filePath: String) throws -> TorrentPreview {
        if let previewToReturn {
            return previewToReturn
        }
        return TorrentPreview(infoHash: "def456", name: "PreviewFile", totalBytes: 2048, files: [])
    }

    func pauseTorrent(torrentId: UInt32) throws {
        pausedIDs.append(torrentId)
    }

    func removeTorrent(torrentId: UInt32, deleteFiles: Bool) throws {
        removedCalls.append((torrentId, deleteFiles))
    }

    func resumeTorrent(torrentId: UInt32) throws {
        resumedIDs.append(torrentId)
    }

    func setIncludedFiles(torrentId: UInt32, fileIndices: [UInt32]) throws {
        updatedFilesCalls.append((torrentId, fileIndices))
    }

    func exportTorrentBytes(torrentId: UInt32) throws -> Data {
        exportedTorrentIDs.append(torrentId)
        return try exportedTorrentBytesResult.get()
    }

    func setRateLimits(downloadLimitBps: UInt64?, uploadLimitBps: UInt64?) throws {
        rateLimitCalls.append((downloadLimitBps, uploadLimitBps))
    }

    func shutdown() {
        shutdownCount += 1
    }

    func snapshot(selectedTorrentId: UInt32?) throws -> EngineSnapshot {
        snapshotCallCount += 1
        return snapshotToReturn
    }
}

final class RippleCoreTests: XCTestCase {
    private func makeTorrent(
        id: UInt32,
        name: String,
        status: TorrentStatus,
        finished: Bool = false,
        progress: UInt64 = 500,
        total: UInt64 = 1000,
        uploaded: UInt64 = 250,
        downSpeed: UInt64 = 1024,
        upSpeed: UInt64 = 512
    ) -> TorrentSummary {
        TorrentSummary(
            id: id,
            infoHash: "hash\(id)deadbeef",
            name: name,
            outputFolder: "/tmp/Ripple",
            status: status,
            finished: finished,
            progressBytes: progress,
            totalBytes: total,
            uploadedBytes: uploaded,
            downloadSpeedBps: downSpeed,
            uploadSpeedBps: upSpeed,
            etaSeconds: 30,
            connectedPeers: 4,
            seeders: 2,
            totalPieces: 100,
            errorMessage: nil
        )
    }

    private func makeOverview(downBps: UInt64 = 0, upBps: UInt64 = 0) -> SessionOverview {
        SessionOverview(
            downloadSpeedBps: downBps,
            uploadSpeedBps: upBps,
            fetchedBytes: 0,
            uploadedBytes: 0,
            activePeers: 0,
            uptimeSeconds: 10,
            downloadLimitBps: nil,
            uploadLimitBps: nil
        )
    }

    func testFormattersAndCompactDockSpeeds() {
        XCTAssertEqual(RippleFormatters.bytes(0), "0 B")
        XCTAssertEqual(RippleFormatters.speed(0), "0 B/s")
        XCTAssertEqual(RippleFormatters.compactSpeed(0), "")
        XCTAssertEqual(RippleFormatters.compactSpeed(850), "850B")
        XCTAssertEqual(RippleFormatters.compactSpeed(512 * 1024), "512K")
        XCTAssertEqual(RippleFormatters.compactSpeed(12 * 1024 * 1024 + 512 * 1024), "12.5M")
        XCTAssertEqual(RippleFormatters.compactSpeed(2 * 1024 * 1024 * 1024), "2.0G")
        XCTAssertEqual(RippleFormatters.duration(nil), "—")
        XCTAssertEqual(RippleFormatters.duration(65), "1m 5s")
        XCTAssertEqual(RippleFormatters.duration(3660), "1h 1m")
        XCTAssertEqual(RippleFormatters.ratio(uploaded: 500, downloaded: 1000), "0.50")
        XCTAssertEqual(RippleFormatters.ratio(uploaded: 100, downloaded: 0), "∞")
        XCTAssertEqual(RippleFormatters.percentageText(progress: 500, total: 1000), "50.0%")
    }

    func testMagnetURIEscapesReservedQueryCharacters() {
        let torrent = makeTorrent(id: 1, name: "Tom & Jerry = Fun + #1", status: .downloading)
        let uri = torrent.magnetURI
        XCTAssertTrue(uri.hasPrefix("magnet:?xt=urn:btih:hash1deadbeef&dn="))
        XCTAssertFalse(uri.contains("Tom & Jerry"))
        XCTAssertTrue(uri.contains("%26"))
        XCTAssertTrue(uri.contains("%3D"))
        XCTAssertTrue(uri.contains("%2B"))
        XCTAssertTrue(uri.contains("%23"))
    }

    func testMagnetLinkHelperValidatesInputsAndExtractsDisplayLabel() {
        XCTAssertTrue(MagnetLinkHelper.isSupportedDownloadInput("MAGNET:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567"))
        XCTAssertTrue(MagnetLinkHelper.isSupportedDownloadInput("0123456789ABCDEF0123456789abcdef01234567"))
        XCTAssertTrue(MagnetLinkHelper.isSupportedDownloadInput("https://example.com/ubuntu.torrent"))
        XCTAssertFalse(MagnetLinkHelper.isSupportedDownloadInput("not-a-valid-input"))

        let withDN = "magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567&dn=Ubuntu+26.04"
        XCTAssertEqual(MagnetLinkHelper.displayLabel(for: withDN), "Ubuntu 26.04")
        XCTAssertEqual(
            MagnetLinkHelper.displayLabel(for: "0123456789ABCDEF0123456789abcdef01234567"),
            "Magnet (0123456789)"
        )
    }

    func testFileTreeBuilderGroupsFoldersAndComputesTriStateSelection() {
        let files = [
            TorrentFileInfo(index: 0, path: "Season 1/Ep01.mkv", name: "Ep01.mkv", length: 1000, downloadedBytes: 500, included: true, pieceStart: 0, pieceEnd: 10),
            TorrentFileInfo(index: 1, path: "Season 1/Ep02.mkv", name: "Ep02.mkv", length: 2000, downloadedBytes: 0, included: false, pieceStart: 10, pieceEnd: 30),
            TorrentFileInfo(index: 2, path: "Extras/Trailer.mp4", name: "Trailer.mp4", length: 500, downloadedBytes: 500, included: true, pieceStart: 30, pieceEnd: 35),
            TorrentFileInfo(index: 3, path: "README.txt", name: "README.txt", length: 100, downloadedBytes: 100, included: true, pieceStart: 35, pieceEnd: 36),
        ]

        let roots = FileTreeBuilder.build(from: files)
        XCTAssertEqual(roots.count, 3)
        XCTAssertEqual(roots[0].name, "Extras")
        XCTAssertTrue(roots[0].isDirectory)
        XCTAssertEqual(roots[0].selectionState, .all)
        XCTAssertEqual(roots[0].length, 500)

        XCTAssertEqual(roots[1].name, "Season 1")
        XCTAssertTrue(roots[1].isDirectory)
        XCTAssertEqual(roots[1].selectionState, .mixed)
        XCTAssertEqual(roots[1].length, 3000)
        XCTAssertEqual(roots[1].downloadedBytes, 500)
        XCTAssertEqual(roots[1].descendantFileIndices, [0, 1])
        XCTAssertEqual(roots[1].children.first?.pieceRange, 0..<10)

        XCTAssertEqual(roots[2].name, "README.txt")
        XCTAssertFalse(roots[2].isDirectory)
        XCTAssertEqual(roots[2].fileIndex, 3)
        XCTAssertEqual(roots[2].pieceRange, 35..<36)
    }

    func testPieceBitmapBitDecodingCountingAndTileDownsampling() {
        // 16 pieces: byte 0 = 0b1011_0001 (pieces 0,2,3,7), byte 1 = 0b1111_0010 (pieces 8,9,10,11,14)
        let data = Data([0b1011_0001, 0b1111_0010])
        let bitmap = PieceBitmap(packedBits: data, totalPieces: 16)

        XCTAssertTrue(bitmap.hasPiece(0))
        XCTAssertFalse(bitmap.hasPiece(1))
        XCTAssertTrue(bitmap.hasPiece(2))
        XCTAssertTrue(bitmap.hasPiece(7))
        XCTAssertTrue(bitmap.hasPiece(8))
        XCTAssertTrue(bitmap.hasPiece(11))
        XCTAssertFalse(bitmap.hasPiece(12))
        XCTAssertTrue(bitmap.hasPiece(14))
        XCTAssertFalse(bitmap.hasPiece(15))
        XCTAssertFalse(bitmap.hasPiece(16))

        // Unaligned cross-byte range: pieces 3..<13 -> set bits are 3, 7, 8, 9, 10, 11 (6 total)
        XCTAssertEqual(bitmap.completedCount(in: 3..<13), 6)
        // Exact full range: 4 + 5 = 9 pieces done
        XCTAssertEqual(bitmap.completedCount(in: 0..<16), 9)

        // 1:1 tiles when range fits in maxTiles
        let exactTiles = bitmap.tiles(in: 0..<4, maxTiles: 10)
        XCTAssertEqual(exactTiles.count, 4)
        XCTAssertEqual(exactTiles.map(\.intensityLevel), [4, 0, 4, 4])
        XCTAssertTrue(exactTiles[0].isSinglePiece)
        XCTAssertEqual(exactTiles[2].pieceStart, 2)
        XCTAssertEqual(exactTiles[2].pieceEnd, 3)

        // Downsampled tiles: 16 pieces into 4 tiles (4 pieces each)
        // Tile 0 (0..<4): 3/4 = 0.75 -> level 3
        // Tile 1 (4..<8): 1/4 = 0.25 -> level 1
        // Tile 2 (8..<12): 4/4 = 1.00 -> level 4
        // Tile 3 (12..<16): 1/4 = 0.25 -> level 1
        let grouped = bitmap.tiles(in: 0..<16, maxTiles: 4)
        XCTAssertEqual(grouped.count, 4)
        XCTAssertEqual(grouped.map(\.completedPieces), [3, 1, 4, 1])
        XCTAssertEqual(grouped.map(\.totalPieces), [4, 4, 4, 4])
        XCTAssertEqual(grouped.map(\.intensityLevel), [3, 1, 4, 1])

        // Fallback bucket mapping
        let fallback = PieceTile.fromFallbackBuckets([0.0, 0.2, 0.5, 0.9, 1.0])
        XCTAssertEqual(fallback.map(\.intensityLevel), [0, 1, 2, 3, 4])
        XCTAssertFalse(fallback[0].hasPieceRange)
    }

    func testPieceBitmapTracksSkippedPiecesAndSharedBoundaryPieces() {
        // 16 total pieces:
        // File 0 (included): pieces 0..<6 (shares piece 5 with File 1)
        // File 1 (excluded): pieces 5..<12
        // File 2 (included): pieces 12..<16
        let files = [
            TorrentFileInfo(index: 0, path: "a.bin", name: "a.bin", length: 600, downloadedBytes: 600, included: true, pieceStart: 0, pieceEnd: 6),
            TorrentFileInfo(index: 1, path: "b.bin", name: "b.bin", length: 700, downloadedBytes: 100, included: false, pieceStart: 5, pieceEnd: 12),
            TorrentFileInfo(index: 2, path: "c.bin", name: "c.bin", length: 400, downloadedBytes: 0, included: true, pieceStart: 12, pieceEnd: 16),
        ]

        // Pieces 0..5 downloaded (all of File 0 including shared piece 5), plus piece 8 previously on disk.
        // Byte 0: pieces 0..7 = 1111_1100 = 0xFC; Byte 1: pieces 8..15 = 1000_0000 = 0x80
        let have = Data([0xFC, 0x80])
        let selected = PieceBitmap.makeSelectedBits(from: files, totalPieces: 16)
        XCTAssertNotNil(selected)

        let bitmap = PieceBitmap(packedBits: have, totalPieces: 16, selectedBits: selected)
        XCTAssertTrue(bitmap.hasSkippedPieces)

        // Selected pieces: 0..5 (6) + 12..15 (4) = 10 selected, 6 skipped (6..11)
        XCTAssertEqual(bitmap.selectedCount(in: 0..<16), 10)
        XCTAssertEqual(bitmap.skippedCount(in: 0..<16), 6)
        XCTAssertEqual(bitmap.completedSelectedCount(in: 0..<16), 6)

        // Shared boundary piece 5 is still selected; interior piece 6..11 are skipped
        XCTAssertTrue(bitmap.isPieceSelected(5))
        XCTAssertFalse(bitmap.isPieceSelected(6))
        XCTAssertFalse(bitmap.isPieceSelected(11))
        XCTAssertTrue(bitmap.isPieceSelected(12))

        // 1:1 tiles for excluded File 1 (pieces 5..<12)
        let file1Tiles = bitmap.tiles(in: 5..<12, maxTiles: 16)
        XCTAssertEqual(file1Tiles.count, 7)
        // Piece 5: shared & completed -> not skipped, level 4
        XCTAssertFalse(file1Tiles[0].isFullySkipped)
        XCTAssertEqual(file1Tiles[0].intensityLevel, 4)
        // Piece 6: skipped & empty -> fully skipped, level 0
        XCTAssertTrue(file1Tiles[1].isFullySkipped)
        XCTAssertEqual(file1Tiles[1].intensityLevel, 0)
        // Piece 8 (index 3): skipped but previously downloaded -> fully skipped, level 4
        XCTAssertTrue(file1Tiles[3].isFullySkipped)
        XCTAssertEqual(file1Tiles[3].completedPieces, 1)
        XCTAssertEqual(file1Tiles[3].intensityLevel, 4)

        // Downsampled 16 pieces into 4 tiles (4 pieces each):
        // Tile 0 (0..<4): 4 selected, 4 done -> level 4
        // Tile 1 (4..<8): 2 selected (4,5) both done, 2 skipped (6,7) -> ratio 2/2 = 100% (level 4), skipped 2
        // Tile 2 (8..<12): 0 selected, 4 skipped, 1 already on disk (piece 8) -> isFullySkipped, level 1
        // Tile 3 (12..<16): 4 selected, 0 done -> not skipped, level 0
        let grouped = bitmap.tiles(in: 0..<16, maxTiles: 4)
        XCTAssertEqual(grouped[1].selectedPieces, 2)
        XCTAssertEqual(grouped[1].selectedCompletedPieces, 2)
        XCTAssertEqual(grouped[1].skippedPieces, 2)
        XCTAssertEqual(grouped[1].intensityLevel, 4)

        XCTAssertTrue(grouped[2].isFullySkipped)
        XCTAssertEqual(grouped[2].completedPieces, 1)
        XCTAssertEqual(grouped[2].intensityLevel, 1)

        XCTAssertFalse(grouped[3].isFullySkipped)
        XCTAssertEqual(grouped[3].intensityLevel, 0)

        // Fast path when all files included -> selectedBits == nil, hasSkippedPieces == false
        let allIncluded = files.map {
            TorrentFileInfo(
                index: $0.index,
                path: $0.path,
                name: $0.name,
                length: $0.length,
                downloadedBytes: $0.downloadedBytes,
                included: true,
                pieceStart: $0.pieceStart,
                pieceEnd: $0.pieceEnd
            )
        }
        XCTAssertNil(PieceBitmap.makeSelectedBits(from: allIncluded, totalPieces: 16))
    }

    func testFilterMatchesAndCounts() {
        let items = [
            makeTorrent(id: 1, name: "A", status: .downloading),
            makeTorrent(id: 2, name: "B", status: .seeding, finished: true, progress: 1000),
            makeTorrent(id: 3, name: "C", status: .paused, finished: true, progress: 1000),
            makeTorrent(id: 4, name: "D", status: .paused, finished: false),
            makeTorrent(id: 5, name: "E", status: .error),
        ]

        XCTAssertEqual(TorrentFilter.all.count(in: items), 5)
        XCTAssertEqual(TorrentFilter.downloading.count(in: items), 1)
        XCTAssertEqual(TorrentFilter.seeding.count(in: items), 1)
        XCTAssertEqual(TorrentFilter.completed.count(in: items), 2)
        XCTAssertEqual(TorrentFilter.paused.count(in: items), 1)
        XCTAssertEqual(TorrentFilter.error.count(in: items), 1)
    }

    func testSortOptionsOrderTorrents() {
        let t1 = makeTorrent(id: 1, name: "Zebra.iso", status: .downloading, progress: 200, total: 1000, downSpeed: 200)
        let t2 = makeTorrent(id: 2, name: "Alpha.mkv", status: .seeding, finished: true, progress: 1000, total: 2000, downSpeed: 500)

        let byName = TorrentSortOption.name.sort([t1, t2], ascending: true)
        XCTAssertEqual(byName.map(\.id), [2, 1])

        let bySpeedDesc = TorrentSortOption.downloadSpeed.sort([t1, t2], ascending: false)
        XCTAssertEqual(bySpeedDesc.map(\.id), [2, 1])
    }

    func testPeerRateTrackerComputesDeltasPreservesRateOnRapidRefreshAndResets() {
        var tracker = PeerRateTracker()
        let t0 = Date(timeIntervalSince1970: 1000)
        let p0 = PeerInfo(
            address: "1.2.3.4:51413",
            clientName: "qBittorrent",
            protocol: .utp,
            state: "live",
            fetchedBytes: 1000,
            uploadedBytes: 500,
            downloadedPieces: 2,
            errors: 0
        )

        let first = tracker.update(torrentID: 1, peers: [p0], at: t0)
        XCTAssertEqual(first.first?.downloadRateBps, 0)
        XCTAssertEqual(first.first?.uploadRateBps, 0)

        let t1 = Date(timeIntervalSince1970: 1002)
        let p1 = PeerInfo(
            address: "1.2.3.4:51413",
            clientName: "qBittorrent",
            protocol: .utp,
            state: "live",
            fetchedBytes: 5000,
            uploadedBytes: 1500,
            downloadedPieces: 4,
            errors: 0
        )
        let second = tracker.update(torrentID: 1, peers: [p1], at: t1)
        XCTAssertEqual(second.first?.downloadRateBps, 2000)
        XCTAssertEqual(second.first?.uploadRateBps, 500)

        let rapid = tracker.update(torrentID: 1, peers: [p1], at: Date(timeIntervalSince1970: 1002.1))
        XCTAssertEqual(rapid.first?.downloadRateBps, 2000)
        XCTAssertEqual(rapid.first?.uploadRateBps, 500)

        let switched = tracker.update(torrentID: 2, peers: [p1], at: Date(timeIntervalSince1970: 1004))
        XCTAssertEqual(switched.first?.downloadRateBps, 0)
    }

    func testSettingsRestartDetectionAndConfigMapping() {
        let base = RippleSettings()
        var hotChange = base
        hotChange.globalDownloadLimitKbps = 4096
        hotChange.seedRatioLimit = 1.5
        hotChange.startPausedByDefault = true
        hotChange.preventSleepWhileActive = false
        hotChange.notifyOnDownloadComplete = false
        hotChange.showDockSpeedBadges = false
        hotChange.trackerListURL = "https://cf.trackerslist.com/best.txt"
        hotChange.geoipDatabasePath = "/tmp/GeoLite2-Country.mmdb"
        XCTAssertFalse(hotChange.requiresEngineRestart(comparedTo: base))
        XCTAssertEqual(hotChange.effectiveTrackerListURL?.absoluteString, "https://cf.trackerslist.com/best.txt")
        XCTAssertEqual(hotChange.effectiveGeoIPDatabasePath, "/tmp/GeoLite2-Country.mmdb")

        var invalidTrackerURL = base
        invalidTrackerURL.trackerListURL = "udp://tracker.example.org:1337/announce"
        XCTAssertNil(invalidTrackerURL.effectiveTrackerListURL)

        var portChange = base
        portChange.useFixedListenPort = true
        portChange.listenPort = 51413
        XCTAssertTrue(portChange.requiresEngineRestart(comparedTo: base))

        var proxyChange = base
        proxyChange.proxyURL = "socks5://127.0.0.1:1080"
        proxyChange.defaultTrackersText = "udp://tracker.example.org:1337/announce\n\nhttps://example.org/announce"
        XCTAssertTrue(proxyChange.requiresEngineRestart(comparedTo: base))

        let cfg = proxyChange.makeEngineConfig(stateDirectory: URL(fileURLWithPath: "/tmp/ripple-state"))
        XCTAssertEqual(cfg.proxyUrl, "socks5://127.0.0.1:1080")
        XCTAssertEqual(cfg.defaultTrackers.count, 2)
    }

    @MainActor
    func testTorrentStoreNotificationsSleepGuardAndDockCallback() async {
        let alreadyDone = makeTorrent(id: 1, name: "Old.iso", status: .paused, finished: true, progress: 1000)
        let active = makeTorrent(id: 2, name: "New.iso", status: .downloading, finished: false, progress: 400, downSpeed: 2048)

        let engine = MockRippleEngine(
            snapshot: EngineSnapshot(
                overview: makeOverview(downBps: 2048, upBps: 512),
                torrents: [alreadyDone, active],
                selectedDetail: nil
            )
        )
        let notifier = MockNotifier()
        let store = TorrentStore(engine: engine, notifier: notifier)

        var dockUpdates: [DockTransferStatus] = []
        store.onDockStatusChanged = { dockUpdates.append($0) }

        await store.pollOnce()
        // Initial snapshot must not notify for already-finished torrent.
        XCTAssertTrue(notifier.completedEvents.isEmpty)
        XCTAssertTrue(store.isPreventingSleep)
        XCTAssertEqual(dockUpdates.last?.downloadSpeedBps, 2048)
        XCTAssertEqual(dockUpdates.last?.uploadSpeedBps, 512)

        // Transition torrent 2 to finished & idle seeding (0 upload speed).
        let completedNow = makeTorrent(id: 2, name: "New.iso", status: .seeding, finished: true, progress: 1000, downSpeed: 0, upSpeed: 0)
        engine.snapshotToReturn = EngineSnapshot(
            overview: makeOverview(downBps: 0, upBps: 0),
            torrents: [alreadyDone, completedNow],
            selectedDetail: nil
        )
        await store.pollOnce()

        XCTAssertEqual(notifier.completedEvents.count, 1)
        XCTAssertEqual(notifier.completedEvents.first?.0, 2)
        XCTAssertEqual(notifier.completedEvents.first?.1, "New.iso")
        XCTAssertFalse(store.isPreventingSleep)

        // Repeated snapshot must not fire duplicate notification.
        await store.pollOnce()
        XCTAssertEqual(notifier.completedEvents.count, 1)
    }

    @MainActor
    func testBatchSelectionAndPreviewAPIs() async throws {
        let t1 = makeTorrent(id: 1, name: "One.iso", status: .downloading)
        let t2 = makeTorrent(id: 2, name: "Two.iso", status: .downloading)
        let engine = MockRippleEngine(
            snapshot: EngineSnapshot(
                overview: makeOverview(),
                torrents: [t1, t2],
                selectedDetail: nil
            )
        )
        engine.previewToReturn = TorrentPreview(
            infoHash: "abcdef",
            name: "Bundle",
            totalBytes: 3000,
            files: [
                PreviewFileInfo(index: 0, path: "dir/a.bin", name: "a.bin", length: 1000),
                PreviewFileInfo(index: 1, path: "dir/b.bin", name: "b.bin", length: 2000),
            ]
        )

        let store = TorrentStore(engine: engine)
        await store.pollOnce()

        store.selectedTorrentIDs = [1, 2]
        store.togglePauseResumeSelected()
        try? await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(Set(engine.pausedIDs), [1, 2])

        store.removeTorrents([1, 2], deleteFiles: false)
        try? await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(engine.removedCalls.map(\.0), [1, 2])

        let preview = try await store.previewTorrentFile(URL(fileURLWithPath: "/tmp/test.torrent"))
        XCTAssertEqual(preview.name, "Bundle")
        XCTAssertEqual(preview.files.count, 2)
    }

    @MainActor
    func testTorrentStoreHotSettingsAndEngineRestartRefreshesImmediately() async {
        let emptySnap = EngineSnapshot(
            overview: makeOverview(),
            torrents: [],
            selectedDetail: nil
        )
        let firstEngine = MockRippleEngine(snapshot: emptySnap)
        let secondEngine = MockRippleEngine(snapshot: emptySnap)
        let store = TorrentStore(
            engine: firstEngine,
            settings: RippleSettings(),
            engineFactory: { _ in secondEngine }
        )

        var hot = store.settings
        hot.globalDownloadLimitKbps = 2048
        let hotOk = await store.applySettings(hot)
        XCTAssertTrue(hotOk)
        XCTAssertEqual(firstEngine.shutdownCount, 0)
        XCTAssertEqual(firstEngine.rateLimitCalls.last?.0, 2048 * 1024)

        var cold = hot
        cold.useFixedListenPort = true
        cold.listenPort = 51413
        let coldOk = await store.applySettings(cold)
        XCTAssertTrue(coldOk)
        XCTAssertEqual(firstEngine.shutdownCount, 1)
        XCTAssertEqual(secondEngine.snapshotCallCount, 1)
        XCTAssertEqual(store.settings.listenPort, 51413)
    }

    @MainActor
    func testPendingAdditionsTracksResolvingMagnetLifecycle() async {
        let engine = MockRippleEngine(
            snapshot: EngineSnapshot(
                overview: makeOverview(),
                torrents: [],
                selectedDetail: nil
            )
        )
        engine.addMagnetDelayMs = 80
        let store = TorrentStore(engine: engine)

        store.addMagnet("magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567&dn=ArchLinux")
        XCTAssertEqual(store.pendingAdditions.count, 1)
        XCTAssertEqual(store.pendingAdditions.first?.label, "ArchLinux")

        try? await Task.sleep(for: .milliseconds(160))
        XCTAssertTrue(store.pendingAdditions.isEmpty)
        XCTAssertEqual(engine.addedMagnets.count, 1)
    }

    @MainActor
    func testSeedRatioLimitAutoPausesOnceAndAllowsManualResume() async {
        let seedingOverRatio = makeTorrent(
            id: 7,
            name: "Seeded.iso",
            status: .seeding,
            finished: true,
            progress: 1000,
            total: 1000,
            uploaded: 2100
        )
        let engine = MockRippleEngine(
            snapshot: EngineSnapshot(
                overview: makeOverview(),
                torrents: [seedingOverRatio],
                selectedDetail: nil
            )
        )
        var settings = RippleSettings()
        settings.seedRatioLimit = 2.0
        let store = TorrentStore(engine: engine, settings: settings)

        await store.pollOnce()
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(engine.pausedIDs, [7])

        await store.pollOnce()
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(engine.pausedIDs, [7])

        let pausedVersion = makeTorrent(
            id: 7,
            name: "Seeded.iso",
            status: .paused,
            finished: true,
            progress: 1000,
            total: 1000,
            uploaded: 2100
        )
        store.togglePauseResume(pausedVersion)
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(engine.resumedIDs, [7])

        await store.pollOnce()
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(engine.pausedIDs, [7])
    }

    func testLocalizationTablesParityAndLookup() throws {
        let testFileURL = URL(fileURLWithPath: #filePath)
        let resourcesDir = testFileURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("RippleApp/Resources", isDirectory: true)

        let enLproj = resourcesDir.appendingPathComponent("en.lproj", isDirectory: true)
        let zhLproj = resourcesDir.appendingPathComponent("zh-Hans.lproj", isDirectory: true)

        let enDict = try XCTUnwrap(
            NSDictionary(contentsOf: enLproj.appendingPathComponent("Localizable.strings")) as? [String: String]
        )
        let zhDict = try XCTUnwrap(
            NSDictionary(contentsOf: zhLproj.appendingPathComponent("Localizable.strings")) as? [String: String]
        )

        XCTAssertGreaterThan(enDict.count, 200)
        XCTAssertEqual(Set(enDict.keys), Set(zhDict.keys))

        let specRegex = try NSRegularExpression(pattern: "%(?:[0-9]+\\$)?(?:ll|l|h|hh)?[@duifcs%]")
        func extractSpecs(_ value: String) -> [String] {
            let range = NSRange(value.startIndex..<value.endIndex, in: value)
            return specRegex.matches(in: value, range: range).compactMap { match in
                guard let swiftRange = Range(match.range, in: value) else { return nil }
                let token = String(value[swiftRange])
                return token == "%%" ? nil : token
            }
        }

        for (key, enValue) in enDict {
            let zhValue = try XCTUnwrap(zhDict[key])
            XCTAssertFalse(enValue.isEmpty, "Empty English value for key: \(key)")
            XCTAssertFalse(zhValue.isEmpty, "Empty Chinese value for key: \(key)")
            XCTAssertEqual(
                extractSpecs(enValue),
                extractSpecs(zhValue),
                "Format specifier mismatch for key: \(key)"
            )
        }

        let enBundle = try XCTUnwrap(Bundle(url: enLproj))
        let zhBundle = try XCTUnwrap(Bundle(url: zhLproj))

        XCTAssertEqual(RippleL10n.string("Downloading", bundle: enBundle), "Downloading")
        XCTAssertEqual(RippleL10n.string("Downloading", bundle: zhBundle), "下载中")
        XCTAssertEqual(
            RippleL10n.format("Pieces %lld/%lld", bundle: enBundle, Int64(12), Int64(40)),
            "Pieces 12/40"
        )
        XCTAssertEqual(
            RippleL10n.format("Pieces %lld/%lld", bundle: zhBundle, Int64(12), Int64(40)),
            "分片 12/40"
        )
    }

    @MainActor
    func testSidebarSearchDestinationScopesQueryToSearchTabOnly() async {
        let t1 = makeTorrent(id: 1, name: "Ubuntu 26.04.iso", status: .downloading)
        let t2 = makeTorrent(id: 2, name: "Debian 13.iso", status: .paused)
        let engine = MockRippleEngine(
            snapshot: EngineSnapshot(
                overview: makeOverview(),
                torrents: [t1, t2],
                selectedDetail: nil
            )
        )
        let store = TorrentStore(engine: engine)
        await store.pollOnce()

        store.sidebarDestination = .search
        store.searchText = "debian"
        XCTAssertTrue(store.isSearching)
        XCTAssertEqual(store.filteredTorrents.map(\.id), [2])

        // Switching to a normal transfer filter ignores searchText.
        store.sidebarDestination = .filter(.downloading)
        XCTAssertFalse(store.isSearching)
        XCTAssertEqual(store.filteredTorrents.map(\.id), [1])

        // Switching back to search applies the query again across all torrents.
        let focusBefore = store.searchFocusRequestID
        store.sidebarDestination = .search
        XCTAssertEqual(store.filteredTorrents.map(\.id), [2])
        XCTAssertGreaterThan(store.searchFocusRequestID, focusBefore)

        let focusAfterSwitch = store.searchFocusRequestID
        store.requestSearchFocus()
        XCTAssertEqual(store.sidebarDestination, .search)
        XCTAssertGreaterThan(store.searchFocusRequestID, focusAfterSwitch)
    }

    @MainActor
    func testSessionSpeedHistoryAndDiskSpaceHelper() {
        let engine = MockRippleEngine(
            snapshot: EngineSnapshot(
                overview: makeOverview(),
                torrents: [],
                selectedDetail: nil
            )
        )
        let store = TorrentStore(engine: engine)

        let base = Date(timeIntervalSince1970: 1_700_000_000)
        for idx in 0..<50 {
            let overview = SessionOverview(
                downloadSpeedBps: UInt64(idx * 1024),
                uploadSpeedBps: UInt64(idx * 512),
                fetchedBytes: UInt64(idx * 4096),
                uploadedBytes: UInt64(idx * 2048),
                activePeers: UInt32(idx % 5),
                uptimeSeconds: UInt64(idx),
                downloadLimitBps: nil,
                uploadLimitBps: nil
            )
            store.applySnapshot(
                EngineSnapshot(overview: overview, torrents: [], selectedDetail: nil),
                at: base.addingTimeInterval(Double(idx))
            )
        }

        XCTAssertEqual(store.sessionSpeedHistory.count, 45)
        XCTAssertEqual(store.sessionSpeedHistory.first?.downloadBps, 5 * 1024)
        XCTAssertEqual(store.sessionSpeedHistory.last?.downloadBps, 49 * 1024)
        XCTAssertEqual(store.sessionSpeedHistory.last?.uploadBps, 49 * 512)

        let nonExistentChild = FileManager.default.temporaryDirectory
            .appendingPathComponent("ripple-disk-probe-\(UUID().uuidString)/nested", isDirectory: true)
        let disk = RippleFormatters.diskSpace(at: nonExistentChild)
        XCTAssertNotNil(disk)
        if let disk {
            XCTAssertGreaterThan(disk.totalBytes, 0)
            XCTAssertLessThanOrEqual(disk.availableBytes, disk.totalBytes)
            XCTAssertGreaterThanOrEqual(disk.usedFraction, 0)
            XCTAssertLessThanOrEqual(disk.usedFraction, 1)
        }
    }

    func testTrackerListParserHandlesNewlinesCommentsAria2CommaFormatAndDedup() {
        let raw = """
        \u{FEFF}# Public trackers
        // Comment line
        udp://tracker.opentrackr.org:1337/announce\r

        https://tracker.example.org/announce
        udp://tracker.opentrackr.org:1337/announce
        wss://tracker.webtorrent.dev
        ftp://invalid.example.org/announce
        <html>Not a tracker</html>
        http://tracker.bad url/announce
        udp://[2001:db8::1]:6969/announce
        http://a.example.com:80/announce,udp://b.example.com:1337/announce,https://tracker.example.org/announce
        """

        let parsed = TrackerListParser.parse(raw)
        XCTAssertEqual(
            parsed,
            [
                "udp://tracker.opentrackr.org:1337/announce",
                "https://tracker.example.org/announce",
                "udp://[2001:db8::1]:6969/announce",
                "http://a.example.com:80/announce",
                "udp://b.example.com:1337/announce",
            ]
        )

        let merged = TrackerListParser.merge(
            primary: ["https://custom.example.org/announce", "udp://tracker.opentrackr.org:1337/announce"],
            additional: parsed
        )
        XCTAssertEqual(
            merged,
            [
                "https://custom.example.org/announce",
                "udp://tracker.opentrackr.org:1337/announce",
                "https://tracker.example.org/announce",
                "udp://[2001:db8::1]:6969/announce",
                "http://a.example.com:80/announce",
                "udp://b.example.com:1337/announce",
            ]
        )
    }

    func testLegacySettingsDecodeDefaultsTrackerListURLToEmpty() throws {
        let legacyJSON = #"{"downloadDirectoryPath":"/tmp/Ripple"}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(RippleSettings.self, from: legacyJSON)
        XCTAssertEqual(decoded.trackerListURL, "")
        XCTAssertNil(decoded.effectiveTrackerListURL)
        XCTAssertEqual(decoded.geoipDatabasePath, "")
        XCTAssertNil(decoded.effectiveGeoIPDatabasePath)
    }

    @MainActor
    func testTorrentStoreFetchesRemoteTrackerListForNewTasksAndFallsBackOnError() async throws {
        let engine = MockRippleEngine(
            snapshot: EngineSnapshot(
                overview: makeOverview(),
                torrents: [],
                selectedDetail: nil
            )
        )
        let fetcher = MockTrackerListFetcher()
        fetcher.result = .success([
            "udp://remote-1.example.org:1337/announce",
            "https://shared.example.org/announce",
            "https://remote-2.example.org/announce",
        ])

        var settings = RippleSettings()
        settings.trackerListURL = "https://trackers.example.org/best.txt"
        let store = TorrentStore(
            engine: engine,
            settings: settings,
            trackerListFetcher: fetcher
        )

        // 1. previewMagnet merges remote trackers with explicit customTrackers.
        _ = try await store.previewMagnet(
            "magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567",
            customTrackers: ["https://shared.example.org/announce"]
        )
        XCTAssertEqual(
            engine.previewedMagnets.last?.1,
            [
                "https://shared.example.org/announce",
                "udp://remote-1.example.org:1337/announce",
                "https://remote-2.example.org/announce",
            ]
        )

        // 2. addMagnet fetches fresh trackers and merges them into options.customTrackers.
        let magnetOpts = AddTaskOptions(
            outputFolder: nil,
            startPaused: false,
            overwrite: true,
            downloadLimitBps: nil,
            uploadLimitBps: nil,
            peerLimit: nil,
            onlyFiles: nil,
            onlyFilesRegex: nil,
            customTrackers: ["https://manual.example.org/announce"]
        )
        store.addMagnet("magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567", options: magnetOpts)
        try? await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(
            engine.addedMagnets.last?.1.customTrackers,
            [
                "https://manual.example.org/announce",
                "udp://remote-1.example.org:1337/announce",
                "https://shared.example.org/announce",
                "https://remote-2.example.org/announce",
            ]
        )

        // 3. addTorrentFile also fetches and appends remote trackers.
        store.addTorrentFile(URL(fileURLWithPath: "/tmp/sample.torrent"))
        try? await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(
            engine.addedTorrentFiles.last?.1.customTrackers,
            [
                "udp://remote-1.example.org:1337/announce",
                "https://shared.example.org/announce",
                "https://remote-2.example.org/announce",
            ]
        )
        XCTAssertEqual(fetcher.requestedURLs.count, 3)

        // 4. testTrackerListURL exposes fetched trackers and rejects invalid URLs.
        let tested = try await store.testTrackerListURL("https://trackers.example.org/best.txt")
        XCTAssertEqual(tested.count, 3)
        do {
            _ = try await store.testTrackerListURL("udp://not-http.example.org:1337")
            XCTFail("Expected invalidURL error")
        } catch let err as TrackerListFetchError {
            XCTAssertEqual(err, .invalidURL)
        }

        // 5. Fetch failure must not block adding a new task; falls back to explicit trackers.
        fetcher.result = .failure(TrackerListFetchError.invalidStatusCode(503))
        store.addTorrentFile(URL(fileURLWithPath: "/tmp/fallback.torrent"), options: magnetOpts)
        try? await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(engine.addedTorrentFiles.last?.0, "/tmp/fallback.torrent")
        XCTAssertEqual(engine.addedTorrentFiles.last?.1.customTrackers, ["https://manual.example.org/announce"])

        // 6. When trackers are globally disabled, skip fetching remote list altogether.
        let countBeforeDisabled = fetcher.requestedURLs.count
        var disabledSettings = store.settings
        disabledSettings.enableTrackers = false
        _ = await store.applySettings(disabledSettings)
        store.addTorrentFile(URL(fileURLWithPath: "/tmp/no-trackers.torrent"))
        try? await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(fetcher.requestedURLs.count, countBeforeDisabled)
        XCTAssertEqual(engine.addedTorrentFiles.last?.1.customTrackers, [])
    }

    @MainActor
    func testExportTorrentFileWritesBytesSanitizesFilenameAndReportsErrors() async throws {
        let normal = makeTorrent(id: 3, name: "Ubuntu/26.04:Desktop", status: .seeding)
        XCTAssertEqual(normal.suggestedTorrentFilename, "Ubuntu-26.04-Desktop.torrent")

        let alreadySuffixed = makeTorrent(id: 4, name: "Archive.TORRENT", status: .paused)
        XCTAssertEqual(alreadySuffixed.suggestedTorrentFilename, "Archive.TORRENT")

        let blankName = makeTorrent(id: 5, name: "   ", status: .paused)
        XCTAssertEqual(blankName.suggestedTorrentFilename, "hash5deadbeef.torrent")

        let payload = Data([0x64, 0x38, 0x3a, 0x61, 0x6e, 0x6e, 0x6f, 0x75, 0x6e, 0x63, 0x65, 0x65])
        let engine = MockRippleEngine(
            snapshot: EngineSnapshot(
                overview: makeOverview(),
                torrents: [normal],
                selectedDetail: nil
            )
        )
        engine.exportedTorrentBytesResult = .success(payload)
        let store = TorrentStore(engine: engine)

        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ripple-export-\(UUID().uuidString).torrent")
        defer { try? FileManager.default.removeItem(at: outURL) }

        let ok = await store.exportTorrentFile(normal, to: outURL)
        XCTAssertTrue(ok)
        XCTAssertEqual(engine.exportedTorrentIDs, [3])
        XCTAssertNil(store.lastErrorMessage)
        XCTAssertEqual(try Data(contentsOf: outURL), payload)

        engine.exportedTorrentBytesResult = .failure(EngineError.NotFound("torrent id 3 not found"))
        let failed = await store.exportTorrentFile(normal, to: outURL)
        XCTAssertFalse(failed)
        XCTAssertNotNil(store.lastErrorMessage)
    }

    func testPeerRegionEmojiAndFallbackPresentation() {
        XCTAssertEqual(PeerRegion.rawFlagEmoji(for: "us"), "🇺🇸")
        XCTAssertEqual(PeerRegion.rawFlagEmoji(for: "JP"), "🇯🇵")
        XCTAssertNil(PeerRegion.rawFlagEmoji(for: "A1"))
        XCTAssertNil(PeerRegion.rawFlagEmoji(for: "USA"))

        XCTAssertEqual(PeerRegion.supportedFlagCodes.count, 258)
        XCTAssertEqual(PeerRegion.country(code: "US").presentation, .flagEmoji("🇺🇸"))
        XCTAssertEqual(PeerRegion.country(code: "JP").presentation, .flagEmoji("🇯🇵"))
        XCTAssertEqual(PeerRegion.country(code: "SA").presentation, .flagEmoji("🇸🇦"))
        XCTAssertEqual(PeerRegion.country(code: "TW").presentation, .codeBadge("TW"))
        XCTAssertEqual(PeerRegion.country(code: "AP").presentation, .codeBadge("AP"))
        XCTAssertEqual(PeerRegion.country(code: "XX").presentation, .codeBadge("XX"))
        XCTAssertEqual(PeerRegion.country(code: "A1").presentation, .codeBadge("A1"))
        XCTAssertEqual(PeerRegion.localNetwork.presentation, .symbol("network"))
        XCTAssertEqual(PeerRegion.unknown.presentation, .symbol("globe"))

        let enLabel = PeerRegion.country(code: "US").localizedLabel(locale: Locale(identifier: "en"))
        XCTAssertTrue(enLabel.contains("United States"))
        XCTAssertTrue(enLabel.contains("US"))
        XCTAssertEqual(PeerRegion.country(code: "AP").localizedLabel(locale: Locale(identifier: "en")), "AP")
    }

    func testMMDBReaderSupportsRecordSizesIPv4IPv6PointersAndSchemas() throws {
        // Test 24-bit, 28-bit, and 32-bit IPv6 trees containing:
        // - 8.8.8.0/24 -> nested MaxMind schema with pointer-compressed key & nested map -> US
        // - 1.1.1.0/24 -> flat IPinfo schema (`country: "JP"`) -> JP
        // - 9.9.9.0/24 -> `registered_country` fallback (`registered_country.iso_code: "DE"`) -> DE
        // - 2001:db8::/32 -> nested MaxMind schema -> GB
        for recordSize in [UInt16(24), UInt16(28), UInt16(32)] {
            let dbData = SyntheticMMDBBuilder.buildIPv6Fixture(recordSize: recordSize)
            let reader = try MMDBReader(data: dbData)
            XCTAssertEqual(reader.metadata.databaseType, "GeoLite2-Country")
            XCTAssertEqual(reader.metadata.ipVersion, 6)
            XCTAssertEqual(reader.metadata.recordSize, recordSize)

            XCTAssertEqual(reader.lookupCountryCode(forIP: "8.8.8.8:51413"), "US")
            XCTAssertEqual(reader.lookupCountryCode(forIP: "[::ffff:8.8.8.8]:6881"), "US")
            XCTAssertEqual(reader.lookupCountryCode(forIP: "1.1.1.1:6881"), "JP")
            XCTAssertEqual(reader.lookupCountryCode(forIP: "9.9.9.9:12345"), "DE")
            XCTAssertEqual(reader.lookupCountryCode(forIP: "[2001:db8::42]:51413"), "GB")
            XCTAssertNil(reader.lookupCountryCode(forIP: "203.0.113.9:6881"))
            XCTAssertNil(reader.lookupCountryCode(forIP: "192.168.1.5:6881"))
        }

        // Test IPv4-only MMDB (unwraps IPv4-mapped IPv6 and rejects pure IPv6).
        let v4Data = SyntheticMMDBBuilder.buildIPv4OnlyFixture()
        let v4Reader = try MMDBReader(data: v4Data)
        XCTAssertEqual(v4Reader.metadata.ipVersion, 4)
        XCTAssertEqual(v4Reader.lookupCountryCode(forIP: "8.8.8.8:51413"), "US")
        XCTAssertEqual(v4Reader.lookupCountryCode(forIP: "[::ffff:8.8.8.8]:51413"), "US")
        XCTAssertNil(v4Reader.lookupCountryCode(forIP: "[2001:db8::1]:51413"))
    }

    func testMMDBValidationHandlesEmptyMissingDirectoryCorruptAndSymlinkFiles() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ripple-mmdb-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        XCTAssertEqual(MMDBReader.validate(atPath: "   "), .empty)
        XCTAssertEqual(
            MMDBReader.validate(atPath: tempDir.appendingPathComponent("missing.mmdb").path),
            .fileNotFound
        )
        XCTAssertEqual(MMDBReader.validate(atPath: tempDir.path), .isDirectory)

        let corruptURL = tempDir.appendingPathComponent("corrupt.mmdb")
        try Data("not a valid mmdb database payload at all".utf8).write(to: corruptURL)
        XCTAssertEqual(MMDBReader.validate(atPath: corruptURL.path), .invalidFormat)

        let validURL = tempDir.appendingPathComponent("Country.mmdb")
        try SyntheticMMDBBuilder.buildIPv6Fixture(recordSize: 24).write(to: validURL)
        guard case .valid(let meta) = MMDBReader.validate(atPath: validURL.path) else {
            return XCTFail("Expected valid MMDB metadata")
        }
        XCTAssertEqual(meta.databaseType, "GeoLite2-Country")
        XCTAssertEqual(meta.ipVersion, 6)

        let symlinkURL = tempDir.appendingPathComponent("Country-link.mmdb")
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: validURL)
        guard case .valid(let linkedMeta) = MMDBReader.validate(atPath: symlinkURL.path) else {
            return XCTFail("Expected valid MMDB metadata via symlink")
        }
        XCTAssertEqual(linkedMeta, meta)
    }

    @MainActor
    func testTorrentStoreHotReloadsGeoIPAndDisablesOnEmptyOrInvalidPath() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ripple-store-geoip-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let validMMDB = tempDir.appendingPathComponent("GeoLite2-Country.mmdb")
        try SyntheticMMDBBuilder.buildIPv6Fixture(recordSize: 28).write(to: validMMDB)

        let invalidMMDB = tempDir.appendingPathComponent("broken.mmdb")
        try Data("garbage".utf8).write(to: invalidMMDB)

        let torrent = makeTorrent(id: 1, name: "Debian.iso", status: .downloading)
        let peers = [
            PeerInfo(address: "8.8.8.8:51413", clientName: "qBittorrent", protocol: .tcp, state: "live", fetchedBytes: 100, uploadedBytes: 0, downloadedPieces: 1, errors: 0),
            PeerInfo(address: "1.1.1.1:6881", clientName: "Transmission", protocol: .utp, state: "live", fetchedBytes: 50, uploadedBytes: 0, downloadedPieces: 0, errors: 0),
            PeerInfo(address: "192.168.1.42:51413", clientName: "Ripple", protocol: .tcp, state: "live", fetchedBytes: 10, uploadedBytes: 0, downloadedPieces: 0, errors: 0),
            PeerInfo(address: "203.0.113.5:51413", clientName: "", protocol: .unknown, state: "connecting", fetchedBytes: 0, uploadedBytes: 0, downloadedPieces: 0, errors: 0),
        ]
        let detail = TorrentDetail(
            summary: torrent,
            files: [],
            peers: peers,
            trackers: [],
            pieceBuckets: [],
            pieceHaveBits: Data(),
            averagePieceDownloadMs: nil,
            seenPeers: 4,
            liveTcpPeers: 2,
            liveUtpPeers: 1,
            connectingPeers: 1,
            queuedPeers: 0
        )
        let engine = MockRippleEngine(
            snapshot: EngineSnapshot(
                overview: makeOverview(),
                torrents: [torrent],
                selectedDetail: detail
            )
        )

        // 1. Default empty path -> GeoIP disabled, all peer regions are nil.
        let store = TorrentStore(engine: engine)
        store.selectedTorrentID = 1
        await store.pollOnce()
        XCTAssertFalse(store.isGeoIPEnabled)
        XCTAssertEqual(store.peerRows.count, 4)
        XCTAssertTrue(store.peerRows.allSatisfy { $0.region == nil })

        // 2. Hot-applying valid MMDB path enables GeoIP immediately without engine restart.
        var enabledSettings = store.settings
        enabledSettings.geoipDatabasePath = validMMDB.path
        let appliedValid = await store.applySettings(enabledSettings)
        XCTAssertTrue(appliedValid)
        XCTAssertEqual(engine.shutdownCount, 0)
        XCTAssertTrue(store.isGeoIPEnabled)
        XCTAssertEqual(
            store.peerRows.map(\.region),
            [.country(code: "US"), .country(code: "JP"), .localNetwork, .unknown]
        )

        // 3. Switching to an invalid MMDB file disables GeoIP cleanly without failing save.
        var invalidSettings = store.settings
        invalidSettings.geoipDatabasePath = invalidMMDB.path
        let appliedInvalid = await store.applySettings(invalidSettings)
        XCTAssertTrue(appliedInvalid)
        XCTAssertEqual(engine.shutdownCount, 0)
        XCTAssertFalse(store.isGeoIPEnabled)
        XCTAssertTrue(store.peerRows.allSatisfy { $0.region == nil })

        // 4. Clearing the path keeps GeoIP disabled.
        var clearedSettings = store.settings
        clearedSettings.geoipDatabasePath = ""
        let appliedCleared = await store.applySettings(clearedSettings)
        XCTAssertTrue(appliedCleared)
        XCTAssertFalse(store.isGeoIPEnabled)
        XCTAssertTrue(store.peerRows.allSatisfy { $0.region == nil })
    }
}

private enum SyntheticMMDBBuilder {
    private final class TreeNode {
        var left: Edge = .empty
        var right: Edge = .empty
    }

    private enum Edge {
        case empty
        case node(Int)
        case dataOffset(Int)
    }

    static func buildIPv6Fixture(recordSize: UInt16) -> Data {
        var dataSection = Data()
        // Shared key string at offset 0 to test pointer dereferencing in map keys.
        let isoCodeKeyOffset = dataSection.count
        appendUTF8("iso_code", to: &dataSection)

        // Nested US country record using pointer for `"iso_code"` plus an extra map before it to test skipping.
        let usCountryMapOffset = dataSection.count
        appendMapHeader(pairCount: 2, to: &dataSection)
        appendUTF8("names", to: &dataSection)
        appendMapHeader(pairCount: 1, to: &dataSection)
        appendUTF8("en", to: &dataSection)
        appendUTF8("United States", to: &dataSection)
        appendPointer(offset: isoCodeKeyOffset, to: &dataSection)
        appendUTF8("US", to: &dataSection)

        let usRecordOffset = dataSection.count
        appendMapHeader(pairCount: 2, to: &dataSection)
        appendUTF8("is_in_european_union", to: &dataSection)
        appendBool(false, to: &dataSection)
        appendUTF8("country", to: &dataSection)
        appendPointer(offset: usCountryMapOffset, to: &dataSection)

        // Flat IPinfo record: `{ "continent": "AS", "country": "JP" }`
        let jpRecordOffset = dataSection.count
        appendMapHeader(pairCount: 2, to: &dataSection)
        appendUTF8("continent", to: &dataSection)
        appendUTF8("AS", to: &dataSection)
        appendUTF8("country", to: &dataSection)
        appendUTF8("JP", to: &dataSection)

        // `registered_country` fallback record: `{ "registered_country": { "iso_code": "DE" } }`
        let deRecordOffset = dataSection.count
        appendMapHeader(pairCount: 1, to: &dataSection)
        appendUTF8("registered_country", to: &dataSection)
        appendMapHeader(pairCount: 1, to: &dataSection)
        appendPointer(offset: isoCodeKeyOffset, to: &dataSection)
        appendUTF8("DE", to: &dataSection)

        // IPv6 GB record: `{ "country": { "iso_code": "GB" } }`
        let gbRecordOffset = dataSection.count
        appendMapHeader(pairCount: 1, to: &dataSection)
        appendUTF8("country", to: &dataSection)
        appendMapHeader(pairCount: 1, to: &dataSection)
        appendUTF8("iso_code", to: &dataSection)
        appendUTF8("GB", to: &dataSection)

        var nodes = [TreeNode()]
        // IPv4 entries live under ::/96 (96 zero bits + prefix).
        insert(prefixBits: Array(repeating: 0, count: 96) + bits(of: [8, 8, 8], count: 24), dataOffset: usRecordOffset, into: &nodes)
        insert(prefixBits: Array(repeating: 0, count: 96) + bits(of: [1, 1, 1], count: 24), dataOffset: jpRecordOffset, into: &nodes)
        insert(prefixBits: Array(repeating: 0, count: 96) + bits(of: [9, 9, 9], count: 24), dataOffset: deRecordOffset, into: &nodes)
        // IPv6 2001:db8::/32
        insert(prefixBits: bits(of: [0x20, 0x01, 0x0D, 0xB8], count: 32), dataOffset: gbRecordOffset, into: &nodes)

        return serialize(
            nodes: nodes,
            dataSection: dataSection,
            recordSize: recordSize,
            ipVersion: 6,
            databaseType: "GeoLite2-Country"
        )
    }

    static func buildIPv4OnlyFixture() -> Data {
        var dataSection = Data()
        let usOffset = dataSection.count
        appendMapHeader(pairCount: 1, to: &dataSection)
        appendUTF8("country", to: &dataSection)
        appendMapHeader(pairCount: 1, to: &dataSection)
        appendUTF8("iso_code", to: &dataSection)
        appendUTF8("US", to: &dataSection)

        var nodes = [TreeNode()]
        insert(prefixBits: bits(of: [8, 8, 8], count: 24), dataOffset: usOffset, into: &nodes)

        return serialize(
            nodes: nodes,
            dataSection: dataSection,
            recordSize: 24,
            ipVersion: 4,
            databaseType: "DBIP-Country-Lite"
        )
    }

    private static func bits(of bytes: [UInt8], count: Int) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(count)
        for byte in bytes {
            for shift in stride(from: 7, through: 0, by: -1) {
                if out.count == count { return out }
                out.append((byte >> shift) & 1)
            }
        }
        return out
    }

    private static func insert(prefixBits: [UInt8], dataOffset: Int, into nodes: inout [TreeNode]) {
        var current = 0
        for (idx, bit) in prefixBits.enumerated() {
            let isLast = idx == prefixBits.count - 1
            if isLast {
                if bit == 0 {
                    nodes[current].left = .dataOffset(dataOffset)
                } else {
                    nodes[current].right = .dataOffset(dataOffset)
                }
            } else {
                let existing = bit == 0 ? nodes[current].left : nodes[current].right
                switch existing {
                case .node(let nextIdx):
                    current = nextIdx
                default:
                    let nextIdx = nodes.count
                    nodes.append(TreeNode())
                    if bit == 0 {
                        nodes[current].left = .node(nextIdx)
                    } else {
                        nodes[current].right = .node(nextIdx)
                    }
                    current = nextIdx
                }
            }
        }
    }

    private static func serialize(
        nodes: [TreeNode],
        dataSection: Data,
        recordSize: UInt16,
        ipVersion: UInt16,
        databaseType: String
    ) -> Data {
        let nodeCount = UInt32(nodes.count)
        var out = Data()

        func encodeEdge(_ edge: Edge) -> UInt32 {
            switch edge {
            case .empty:
                return nodeCount
            case .node(let idx):
                return UInt32(idx)
            case .dataOffset(let offset):
                return nodeCount + 16 + UInt32(offset)
            }
        }

        for node in nodes {
            let left = encodeEdge(node.left)
            let right = encodeEdge(node.right)
            switch recordSize {
            case 24:
                out.append(contentsOf: [
                    UInt8((left >> 16) & 0xFF), UInt8((left >> 8) & 0xFF), UInt8(left & 0xFF),
                    UInt8((right >> 16) & 0xFF), UInt8((right >> 8) & 0xFF), UInt8(right & 0xFF),
                ])
            case 28:
                let mid = UInt8((((left >> 24) & 0x0F) << 4) | ((right >> 24) & 0x0F))
                out.append(contentsOf: [
                    UInt8((left >> 16) & 0xFF), UInt8((left >> 8) & 0xFF), UInt8(left & 0xFF),
                    mid,
                    UInt8((right >> 16) & 0xFF), UInt8((right >> 8) & 0xFF), UInt8(right & 0xFF),
                ])
            case 32:
                out.append(contentsOf: [
                    UInt8((left >> 24) & 0xFF), UInt8((left >> 16) & 0xFF), UInt8((left >> 8) & 0xFF), UInt8(left & 0xFF),
                    UInt8((right >> 24) & 0xFF), UInt8((right >> 16) & 0xFF), UInt8((right >> 8) & 0xFF), UInt8(right & 0xFF),
                ])
            default:
                preconditionFailure("Unsupported record size")
            }
        }

        // 16-byte NUL separator + data section
        out.append(contentsOf: [UInt8](repeating: 0, count: 16))
        out.append(dataSection)

        // Metadata marker + metadata map
        out.append(contentsOf: [0xAB, 0xCD, 0xEF])
        out.append(contentsOf: "MaxMind.com".utf8)
        appendMapHeader(pairCount: 6, to: &out)
        appendUTF8("binary_format_major_version", to: &out)
        appendUInt16(2, to: &out)
        appendUTF8("binary_format_minor_version", to: &out)
        appendUInt16(0, to: &out)
        appendUTF8("database_type", to: &out)
        appendUTF8(databaseType, to: &out)
        appendUTF8("ip_version", to: &out)
        appendUInt16(ipVersion, to: &out)
        appendUTF8("node_count", to: &out)
        appendUInt32(nodeCount, to: &out)
        appendUTF8("record_size", to: &out)
        appendUInt16(recordSize, to: &out)

        return out
    }

    private static func appendMapHeader(pairCount: Int, to data: inout Data) {
        precondition(pairCount < 29)
        data.append(UInt8((7 << 5) | pairCount))
    }

    private static func appendUTF8(_ text: String, to data: inout Data) {
        let bytes = Array(text.utf8)
        precondition(bytes.count < 29)
        data.append(UInt8((2 << 5) | bytes.count))
        data.append(contentsOf: bytes)
    }

    private static func appendPointer(offset: Int, to data: inout Data) {
        precondition(offset < 2048)
        let ctrl = UInt8((1 << 5) | ((offset >> 8) & 0x07))
        data.append(ctrl)
        data.append(UInt8(offset & 0xFF))
    }

    private static func appendBool(_ value: Bool, to data: inout Data) {
        // Extended type 14 -> ext = 14 - 7 = 7
        data.append(UInt8(value ? 1 : 0))
        data.append(7)
    }

    private static func appendUInt16(_ value: UInt16, to data: inout Data) {
        if value == 0 {
            data.append(UInt8(5 << 5))
        } else if value <= 0xFF {
            data.append(UInt8((5 << 5) | 1))
            data.append(UInt8(value))
        } else {
            data.append(UInt8((5 << 5) | 2))
            data.append(UInt8(value >> 8))
            data.append(UInt8(value & 0xFF))
        }
    }

    private static func appendUInt32(_ value: UInt32, to data: inout Data) {
        if value == 0 {
            data.append(UInt8(6 << 5))
            return
        }
        var bytes: [UInt8] = []
        var remaining = value
        while remaining > 0 {
            bytes.append(UInt8(remaining & 0xFF))
            remaining >>= 8
        }
        bytes.reverse()
        data.append(UInt8((6 << 5) | bytes.count))
        data.append(contentsOf: bytes)
    }
}
