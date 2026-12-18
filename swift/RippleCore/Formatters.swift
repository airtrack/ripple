import Foundation

public struct DiskSpaceInfo: Equatable, Sendable {
    public let availableBytes: UInt64
    public let totalBytes: UInt64

    public init(availableBytes: UInt64, totalBytes: UInt64) {
        self.availableBytes = availableBytes
        self.totalBytes = totalBytes
    }

    public var usedBytes: UInt64 {
        totalBytes > availableBytes ? (totalBytes - availableBytes) : 0
    }

    public var usedFraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(max(Double(usedBytes) / Double(totalBytes), 0), 1)
    }
}

public enum RippleFormatters {
    public static func bytes(_ count: UInt64) -> String {
        if count == 0 { return "0 B" }
        return ByteCountFormatter.string(
            fromByteCount: Int64(min(count, UInt64(Int64.max))),
            countStyle: .binary
        )
    }

    public static func speed(_ bytesPerSecond: UInt64) -> String {
        if bytesPerSecond == 0 { return "0 B/s" }
        return "\(bytes(bytesPerSecond))/s"
    }

    public static func compactSpeed(_ bytesPerSecond: UInt64) -> String {
        guard bytesPerSecond > 0 else { return "" }
        let kib = 1024.0
        let mib = kib * 1024.0
        let gib = mib * 1024.0
        let value = Double(bytesPerSecond)
        if value >= gib {
            return String(format: "%.1fG", value / gib)
        }
        if value >= mib {
            let mb = value / mib
            return mb >= 100 ? String(format: "%.0fM", mb) : String(format: "%.1fM", mb)
        }
        if value >= kib {
            let kb = value / kib
            return kb >= 100 ? String(format: "%.0fK", kb) : String(format: "%.0fK", max(kb, 1))
        }
        return "\(bytesPerSecond)B"
    }

    public static func duration(_ seconds: UInt64?) -> String {
        guard let seconds, seconds > 0 else { return "—" }
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        let secs = seconds % 60
        if hours > 0 {
            return "\(hours)h \(minutes)m"
        }
        if minutes > 0 {
            return "\(minutes)m \(secs)s"
        }
        return "\(secs)s"
    }

    public static func ratio(uploaded: UInt64, downloaded: UInt64) -> String {
        guard downloaded > 0 else {
            return uploaded > 0 ? "∞" : "0.00"
        }
        let value = Double(uploaded) / Double(downloaded)
        return String(format: "%.2f", value)
    }

    public static func percentage(progress: UInt64, total: UInt64) -> Double {
        guard total > 0 else { return 0 }
        return min(max(Double(progress) / Double(total), 0), 1)
    }

    public static func percentageText(progress: UInt64, total: UInt64) -> String {
        let pct = percentage(progress: progress, total: total) * 100
        return String(format: "%.1f%%", pct)
    }

    public static func diskSpace(at directoryURL: URL) -> DiskSpaceInfo? {
        var probe = directoryURL.standardizedFileURL
        let fm = FileManager.default
        while !fm.fileExists(atPath: probe.path) {
            let parent = probe.deletingLastPathComponent()
            if parent.path == probe.path {
                break
            }
            probe = parent
        }

        let keys: Set<URLResourceKey> = [
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey,
            .volumeTotalCapacityKey,
        ]
        guard let values = try? probe.resourceValues(forKeys: keys) else {
            return nil
        }

        let availableInt64: Int64?
        if let important = values.volumeAvailableCapacityForImportantUsage, important > 0 {
            availableInt64 = important
        } else if let standard = values.volumeAvailableCapacity {
            availableInt64 = Int64(standard)
        } else {
            availableInt64 = nil
        }

        guard let available = availableInt64, available >= 0 else {
            return nil
        }
        let total = max(Int64(values.volumeTotalCapacity ?? 0), available)
        return DiskSpaceInfo(
            availableBytes: UInt64(available),
            totalBytes: UInt64(total)
        )
    }
}
