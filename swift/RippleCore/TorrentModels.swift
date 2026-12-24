import Foundation

extension TorrentSummary: Identifiable {}
extension TorrentFileInfo: Identifiable {
    public var id: UInt32 { index }
}
extension TrackerInfo: Identifiable {
    public var id: String { url }
}

private let magnetValueAllowedCharacters: CharacterSet = {
    var set = CharacterSet.urlQueryAllowed
    set.remove(charactersIn: "&=+#")
    return set
}()

public extension TorrentSummary {
    var progressFraction: Double {
        RippleFormatters.percentage(progress: progressBytes, total: totalBytes)
    }

    var magnetURI: String {
        let encodedName = name.addingPercentEncoding(withAllowedCharacters: magnetValueAllowedCharacters) ?? name
        return "magnet:?xt=urn:btih:\(infoHash)&dn=\(encodedName)"
    }

    var suggestedTorrentFilename: String {
        let sanitized = name
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        let base = sanitized.isEmpty ? infoHash : sanitized
        if base.lowercased().hasSuffix(".torrent") {
            return base
        }
        return "\(base).torrent"
    }

    var contentSymbolName: String {
        let lower = name.lowercased()
        let videoExts = [".mp4", ".mkv", ".mov", ".avi", ".webm", ".m4v"]
        let audioExts = [".mp3", ".flac", ".aac", ".wav", ".m4a", ".ogg"]
        let archiveExts = [".zip", ".tar", ".gz", ".xz", ".7z", ".rar", ".bz2"]
        let diskExts = [".iso", ".dmg", ".img"]

        if videoExts.contains(where: { lower.hasSuffix($0) }) { return "film" }
        if audioExts.contains(where: { lower.hasSuffix($0) }) { return "music.note" }
        if archiveExts.contains(where: { lower.hasSuffix($0) }) { return "doc.zipper" }
        if diskExts.contains(where: { lower.hasSuffix($0) }) { return "opticaldisc" }
        if lower.contains(".") && !lower.hasPrefix(".") { return "doc" }
        return "folder"
    }

    var statusLabel: String {
        switch status {
        case .initializing:
            return RippleL10n.string("Checking")
        case .downloading:
            return RippleL10n.string("Downloading")
        case .seeding:
            return RippleL10n.string("Seeding")
        case .paused:
            return finished ? RippleL10n.string("Completed") : RippleL10n.string("Paused")
        case .error:
            return RippleL10n.string("Error")
        }
    }
}

public enum MagnetLinkHelper {
    public static func isBareInfoHash(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 40 else { return false }
        return trimmed.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 48 && scalar.value <= 57)
                || (scalar.value >= 65 && scalar.value <= 70)
                || (scalar.value >= 97 && scalar.value <= 102)
        }
    }

    public static func isSupportedDownloadInput(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("magnet:?") { return true }
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            return URL(string: trimmed)?.host != nil
        }
        return isBareInfoHash(trimmed)
    }

    public static func displayLabel(for raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let components = URLComponents(string: trimmed),
           let dn = components.queryItems?.first(where: { $0.name.lowercased() == "dn" })?.value,
           !dn.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return dn.replacingOccurrences(of: "+", with: " ")
        }
        if let url = URL(string: trimmed),
           let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https",
           !url.lastPathComponent.isEmpty,
           url.lastPathComponent != "/" {
            return url.lastPathComponent
        }
        if isBareInfoHash(trimmed) {
            return "Magnet (\(trimmed.prefix(10).lowercased()))"
        }
        if let range = trimmed.range(of: "btih:", options: .caseInsensitive) {
            let suffix = trimmed[range.upperBound...].prefix { $0 != "&" }
            if !suffix.isEmpty {
                return "Magnet (\(suffix.prefix(10)))"
            }
        }
        return String(trimmed.prefix(48))
    }
}

public struct PendingMagnetTask: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let label: String
    public let startedAt: Date

    public init(id: UUID = UUID(), label: String, startedAt: Date = Date()) {
        self.id = id
        self.label = label
        self.startedAt = startedAt
    }
}

public enum SidebarDestination: Hashable, Sendable {
    case search
    case filter(TorrentFilter)

    public var title: String {
        switch self {
        case .search:
            return RippleL10n.string("Search")
        case .filter(let filter):
            return filter.title
        }
    }
}

public enum TorrentFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case downloading
    case seeding
    case completed
    case paused
    case error

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: return RippleL10n.string("All Tasks")
        case .downloading: return RippleL10n.string("Downloading")
        case .seeding: return RippleL10n.string("Seeding")
        case .completed: return RippleL10n.string("Completed")
        case .paused: return RippleL10n.string("Paused")
        case .error: return RippleL10n.string("Error")
        }
    }

    public var symbolName: String {
        switch self {
        case .all: return "tray.full"
        case .downloading: return "arrow.down.circle"
        case .seeding: return "arrow.up.circle"
        case .completed: return "checkmark.circle"
        case .paused: return "pause.circle"
        case .error: return "exclamationmark.triangle"
        }
    }

    public func matches(_ torrent: TorrentSummary) -> Bool {
        switch self {
        case .all:
            return true
        case .downloading:
            return torrent.status == .downloading || torrent.status == .initializing
        case .seeding:
            return torrent.status == .seeding
        case .completed:
            return torrent.finished
        case .paused:
            return torrent.status == .paused && !torrent.finished
        case .error:
            return torrent.status == .error
        }
    }

    public func count(in torrents: [TorrentSummary]) -> Int {
        torrents.reduce(into: 0) { count, item in
            if matches(item) { count += 1 }
        }
    }
}

public enum TorrentSortOption: String, CaseIterable, Identifiable, Sendable {
    case addedOrder
    case name
    case progress
    case downloadSpeed
    case totalSize
    case status

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .addedOrder: return RippleL10n.string("Date Added")
        case .name: return RippleL10n.string("Name")
        case .progress: return RippleL10n.string("Progress")
        case .downloadSpeed: return RippleL10n.string("Download Speed")
        case .totalSize: return RippleL10n.string("Size")
        case .status: return RippleL10n.string("Status")
        }
    }

    public func sort(_ torrents: [TorrentSummary], ascending: Bool) -> [TorrentSummary] {
        torrents.sorted { lhs, rhs in
            let ordered: Bool
            switch self {
            case .addedOrder:
                ordered = lhs.id < rhs.id
            case .name:
                let cmp = lhs.name.localizedStandardCompare(rhs.name)
                if cmp == .orderedSame {
                    ordered = lhs.id < rhs.id
                } else {
                    ordered = cmp == .orderedAscending
                }
            case .progress:
                if lhs.progressFraction == rhs.progressFraction {
                    ordered = lhs.id < rhs.id
                } else {
                    ordered = lhs.progressFraction < rhs.progressFraction
                }
            case .downloadSpeed:
                if lhs.downloadSpeedBps == rhs.downloadSpeedBps {
                    ordered = lhs.id < rhs.id
                } else {
                    ordered = lhs.downloadSpeedBps < rhs.downloadSpeedBps
                }
            case .totalSize:
                if lhs.totalBytes == rhs.totalBytes {
                    ordered = lhs.id < rhs.id
                } else {
                    ordered = lhs.totalBytes < rhs.totalBytes
                }
            case .status:
                let lRank = statusRank(lhs)
                let rRank = statusRank(rhs)
                ordered = lRank == rRank ? lhs.id < rhs.id : lRank < rRank
            }
            return ascending ? ordered : !ordered
        }
    }

    private func statusRank(_ summary: TorrentSummary) -> Int {
        switch summary.status {
        case .downloading: return 0
        case .initializing: return 1
        case .seeding: return 2
        case .paused: return summary.finished ? 4 : 3
        case .error: return 5
        }
    }
}

public enum InspectorTab: String, CaseIterable, Identifiable, Sendable {
    case overview
    case files
    case peers
    case trackers

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .overview: return RippleL10n.string("Overview")
        case .files: return RippleL10n.string("Files")
        case .peers: return RippleL10n.string("Peers")
        case .trackers: return RippleL10n.string("Trackers")
        }
    }
}

public struct SpeedSample: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let timestamp: Date
    public let downloadBps: UInt64
    public let uploadBps: UInt64

    public init(id: UUID = UUID(), timestamp: Date, downloadBps: UInt64, uploadBps: UInt64) {
        self.id = id
        self.timestamp = timestamp
        self.downloadBps = downloadBps
        self.uploadBps = uploadBps
    }
}

public struct PeerDisplayRow: Identifiable, Sendable, Equatable, Hashable {
    public var id: String { peer.address }
    public let peer: PeerInfo
    public let downloadRateBps: UInt64
    public let uploadRateBps: UInt64
    public let region: PeerRegion?

    public init(
        peer: PeerInfo,
        downloadRateBps: UInt64,
        uploadRateBps: UInt64,
        region: PeerRegion? = nil
    ) {
        self.peer = peer
        self.downloadRateBps = downloadRateBps
        self.uploadRateBps = uploadRateBps
        self.region = region
    }
}

public struct PeerRateTracker: Sendable {
    private struct PreviousSample: Sendable {
        let fetchedBytes: UInt64
        let uploadedBytes: UInt64
        let downloadRateBps: UInt64
        let uploadRateBps: UInt64
    }

    private var torrentID: UInt32?
    private var lastTimestamp: Date?
    private var previousByAddress: [String: PreviousSample] = [:]
    private let minSampleInterval: TimeInterval = 0.4

    public init() {}

    public mutating func reset() {
        torrentID = nil
        lastTimestamp = nil
        previousByAddress.removeAll()
    }

    public mutating func update(
        torrentID: UInt32,
        peers: [PeerInfo],
        at now: Date
    ) -> [PeerDisplayRow] {
        if self.torrentID != torrentID {
            self.torrentID = torrentID
            self.lastTimestamp = nil
            self.previousByAddress.removeAll()
        }

        if let lastTimestamp {
            let elapsed = now.timeIntervalSince(lastTimestamp)
            if elapsed < minSampleInterval {
                // Keep prior rates steady when UI triggers rapid immediate refreshes.
                return peers.map { peer in
                    let prev = previousByAddress[peer.address]
                    return PeerDisplayRow(
                        peer: peer,
                        downloadRateBps: prev?.downloadRateBps ?? 0,
                        uploadRateBps: prev?.uploadRateBps ?? 0
                    )
                }
            }

            var nextSamples: [String: PreviousSample] = [:]
            nextSamples.reserveCapacity(peers.count)
            let rows = peers.map { peer -> PeerDisplayRow in
                let downRate: UInt64
                let upRate: UInt64
                if let prev = previousByAddress[peer.address] {
                    let downDelta = peer.fetchedBytes >= prev.fetchedBytes
                        ? peer.fetchedBytes - prev.fetchedBytes
                        : 0
                    let upDelta = peer.uploadedBytes >= prev.uploadedBytes
                        ? peer.uploadedBytes - prev.uploadedBytes
                        : 0
                    downRate = UInt64(Double(downDelta) / elapsed)
                    upRate = UInt64(Double(upDelta) / elapsed)
                } else {
                    downRate = 0
                    upRate = 0
                }
                nextSamples[peer.address] = PreviousSample(
                    fetchedBytes: peer.fetchedBytes,
                    uploadedBytes: peer.uploadedBytes,
                    downloadRateBps: downRate,
                    uploadRateBps: upRate
                )
                return PeerDisplayRow(peer: peer, downloadRateBps: downRate, uploadRateBps: upRate)
            }

            self.lastTimestamp = now
            self.previousByAddress = nextSamples
            return rows
        } else {
            var nextSamples: [String: PreviousSample] = [:]
            nextSamples.reserveCapacity(peers.count)
            let rows = peers.map { peer -> PeerDisplayRow in
                nextSamples[peer.address] = PreviousSample(
                    fetchedBytes: peer.fetchedBytes,
                    uploadedBytes: peer.uploadedBytes,
                    downloadRateBps: 0,
                    uploadRateBps: 0
                )
                return PeerDisplayRow(peer: peer, downloadRateBps: 0, uploadRateBps: 0)
            }
            self.lastTimestamp = now
            self.previousByAddress = nextSamples
            return rows
        }
    }
}
