import Foundation

/// A single cell in a GitHub-style piece completion matrix.
/// Represents either one exact piece (`totalPieces == 1`) or a contiguous slice
/// of pieces when downsampled to fit the inspector grid.
public struct PieceTile: Equatable, Hashable, Sendable {
    public let index: Int
    public let pieceStart: UInt32
    public let pieceEnd: UInt32
    public let completedPieces: UInt32
    public let totalPieces: UInt32
    public let selectedPieces: UInt32
    public let selectedCompletedPieces: UInt32

    public init(
        index: Int,
        pieceStart: UInt32,
        pieceEnd: UInt32,
        completedPieces: UInt32,
        totalPieces: UInt32,
        selectedPieces: UInt32? = nil,
        selectedCompletedPieces: UInt32? = nil
    ) {
        self.index = index
        self.pieceStart = pieceStart
        self.pieceEnd = pieceEnd
        self.completedPieces = completedPieces
        self.totalPieces = totalPieces
        self.selectedPieces = selectedPieces ?? totalPieces
        self.selectedCompletedPieces = selectedCompletedPieces ?? completedPieces
    }

    public var hasPieceRange: Bool {
        pieceEnd > pieceStart
    }

    public var isSinglePiece: Bool {
        hasPieceRange && (pieceEnd - pieceStart) == 1
    }

    public var skippedPieces: UInt32 {
        totalPieces > selectedPieces ? (totalPieces - selectedPieces) : 0
    }

    public var isFullySkipped: Bool {
        totalPieces > 0 && selectedPieces == 0
    }

    public var hasSkippedPieces: Bool {
        skippedPieces > 0
    }

    public var isComplete: Bool {
        if selectedPieces > 0 {
            return selectedCompletedPieces >= selectedPieces
        }
        return totalPieces > 0 && completedPieces >= totalPieces
    }

    /// Completion ratio among selected pieces (or across all pieces when none are selected).
    public var ratio: Double {
        if selectedPieces > 0 {
            return min(max(Double(selectedCompletedPieces) / Double(selectedPieces), 0), 1)
        }
        guard totalPieces > 0 else { return 0 }
        return min(max(Double(completedPieces) / Double(totalPieces), 0), 1)
    }

    /// GitHub-style 5-step intensity level (`0` = empty/uncompleted, `1...3` = partial, `4` = 100% completed).
    public var intensityLevel: Int {
        let numerator = selectedPieces > 0 ? selectedCompletedPieces : completedPieces
        let denominator = selectedPieces > 0 ? selectedPieces : totalPieces
        guard denominator > 0, numerator > 0 else { return 0 }
        if numerator >= denominator {
            return 4
        }
        let r = Double(numerator) / Double(denominator)
        if r <= 0.33 {
            return 1
        } else if r <= 0.66 {
            return 2
        } else {
            return 3
        }
    }

    public static func fromFallbackBuckets(_ buckets: [Float]) -> [PieceTile] {
        buckets.enumerated().map { idx, rawRatio in
            let clamped = min(max(Double(rawRatio), 0), 1)
            let completed: UInt32
            if clamped <= 0 {
                completed = 0
            } else if clamped >= 1 {
                completed = 100
            } else {
                completed = max(1, min(99, UInt32((clamped * 100).rounded())))
            }
            return PieceTile(
                index: idx,
                pieceStart: 0,
                pieceEnd: 0,
                completedPieces: completed,
                totalPieces: 100
            )
        }
    }
}

/// MSB-first packed bitsets of completed and selected pieces for a torrent,
/// matching BitTorrent bitfield order.
/// When `selectedBits` is `nil`, all pieces in `0..<totalPieces` are treated as selected.
public struct PieceBitmap: Equatable, Hashable, Sendable {
    public let packedBits: Data
    public let selectedBits: Data?
    public let totalPieces: UInt32

    public init(packedBits: Data, totalPieces: UInt32, selectedBits: Data? = nil) {
        self.packedBits = packedBits
        self.selectedBits = selectedBits
        self.totalPieces = totalPieces
    }

    public var isEmpty: Bool {
        packedBits.isEmpty || totalPieces == 0
    }

    public var fullRange: Range<UInt32> {
        0..<totalPieces
    }

    public var hasSkippedPieces: Bool {
        guard !isEmpty, selectedBits != nil else { return false }
        return selectedCount(in: fullRange) < totalPieces
    }

    public func clampedRange(_ range: Range<UInt32>) -> Range<UInt32> {
        guard totalPieces > 0, range.lowerBound < range.upperBound else { return 0..<0 }
        let lower = min(range.lowerBound, totalPieces)
        let upper = min(range.upperBound, totalPieces)
        return lower < upper ? lower..<upper : 0..<0
    }

    public func hasPiece(_ pieceIndex: UInt32) -> Bool {
        Self.bit(at: pieceIndex, in: packedBits, totalPieces: totalPieces)
    }

    public func isPieceSelected(_ pieceIndex: UInt32) -> Bool {
        guard pieceIndex < totalPieces else { return false }
        guard let selectedBits else { return true }
        return Self.bit(at: pieceIndex, in: selectedBits, totalPieces: totalPieces)
    }

    public func completedCount(in range: Range<UInt32>) -> UInt32 {
        let clamped = clampedRange(range)
        guard !clamped.isEmpty, !packedBits.isEmpty else { return 0 }
        return Self.countBits(in: clamped, bits: packedBits)
    }

    public func selectedCount(in range: Range<UInt32>) -> UInt32 {
        let clamped = clampedRange(range)
        guard !clamped.isEmpty else { return 0 }
        guard let selectedBits else { return clamped.upperBound - clamped.lowerBound }
        return Self.countBits(in: clamped, bits: selectedBits)
    }

    public func completedSelectedCount(in range: Range<UInt32>) -> UInt32 {
        let clamped = clampedRange(range)
        guard !clamped.isEmpty, !packedBits.isEmpty else { return 0 }
        guard let selectedBits else {
            return Self.countBits(in: clamped, bits: packedBits)
        }
        return Self.countAndBits(in: clamped, lhs: packedBits, rhs: selectedBits)
    }

    public func skippedCount(in range: Range<UInt32>) -> UInt32 {
        let clamped = clampedRange(range)
        let total = clamped.upperBound - clamped.lowerBound
        let selected = selectedCount(in: clamped)
        return total > selected ? (total - selected) : 0
    }

    /// Slices `range` into up to `maxTiles` sequential tiles.
    /// When `range.count <= maxTiles`, every tile corresponds 1:1 to a single piece.
    public func tiles(in range: Range<UInt32>, maxTiles: Int) -> [PieceTile] {
        let clamped = clampedRange(range)
        guard !clamped.isEmpty, maxTiles > 0, !packedBits.isEmpty else { return [] }

        let pieceCount = Int(clamped.upperBound - clamped.lowerBound)
        let tileCount = min(pieceCount, maxTiles)
        var tiles: [PieceTile] = []
        tiles.reserveCapacity(tileCount)

        for idx in 0..<tileCount {
            let relStart = idx * pieceCount / tileCount
            let relEnd = max((idx + 1) * pieceCount / tileCount, relStart + 1)
            let absStart = clamped.lowerBound + UInt32(relStart)
            let absEnd = clamped.lowerBound + UInt32(relEnd)
            let slice = absStart..<absEnd
            let done = completedCount(in: slice)
            let selected = selectedCount(in: slice)
            let selectedDone = selectedBits == nil ? done : completedSelectedCount(in: slice)
            tiles.append(
                PieceTile(
                    index: idx,
                    pieceStart: absStart,
                    pieceEnd: absEnd,
                    completedPieces: done,
                    totalPieces: absEnd - absStart,
                    selectedPieces: selected,
                    selectedCompletedPieces: selectedDone
                )
            )
        }

        return tiles
    }

    /// Builds an MSB-first bitset of pieces belonging to included files.
    /// Returns `nil` when all files are included (or file metadata is unavailable),
    /// indicating no pieces are skipped.
    public static func makeSelectedBits(from files: [TorrentFileInfo], totalPieces: UInt32) -> Data? {
        guard totalPieces > 0, !files.isEmpty else { return nil }
        guard files.contains(where: { !$0.included }) else { return nil }

        let byteCount = Int((totalPieces + 7) / 8)
        var bytes = [UInt8](repeating: 0, count: byteCount)

        for file in files where file.included {
            let start = min(file.pieceStart, totalPieces)
            let end = min(file.pieceEnd, totalPieces)
            guard start < end else { continue }

            var cursor = start
            while cursor < end && (cursor % 8) != 0 {
                bytes[Int(cursor / 8)] |= UInt8(1 << (7 - Int(cursor % 8)))
                cursor += 1
            }

            let fullByteEnd = end - (end % 8)
            while cursor < fullByteEnd {
                bytes[Int(cursor / 8)] = 0xFF
                cursor += 8
            }

            while cursor < end {
                bytes[Int(cursor / 8)] |= UInt8(1 << (7 - Int(cursor % 8)))
                cursor += 1
            }
        }

        return Data(bytes)
    }

    private static func bit(at pieceIndex: UInt32, in bits: Data, totalPieces: UInt32) -> Bool {
        guard pieceIndex < totalPieces else { return false }
        let byteIndex = Int(pieceIndex / 8)
        guard byteIndex < bits.count else { return false }
        let bitOffset = 7 - Int(pieceIndex % 8)
        let byte = bits[bits.startIndex + byteIndex]
        return (byte & (1 << bitOffset)) != 0
    }

    private static func countBits(in range: Range<UInt32>, bits: Data) -> UInt32 {
        let maxReadable = UInt32(min(Int64(bits.count) * 8, Int64(UInt32.max)))
        let start = min(range.lowerBound, maxReadable)
        let end = min(range.upperBound, maxReadable)
        guard start < end else { return 0 }

        var count: UInt32 = 0
        var cursor = start
        let base = bits.startIndex

        while cursor < end && (cursor % 8) != 0 {
            let byte = bits[base + Int(cursor / 8)]
            if (byte & (1 << (7 - Int(cursor % 8)))) != 0 {
                count += 1
            }
            cursor += 1
        }

        let fullByteEnd = end - (end % 8)
        while cursor < fullByteEnd {
            count += UInt32(bits[base + Int(cursor / 8)].nonzeroBitCount)
            cursor += 8
        }

        while cursor < end {
            let byte = bits[base + Int(cursor / 8)]
            if (byte & (1 << (7 - Int(cursor % 8)))) != 0 {
                count += 1
            }
            cursor += 1
        }

        return count
    }

    private static func countAndBits(in range: Range<UInt32>, lhs: Data, rhs: Data) -> UInt32 {
        let minBytes = min(lhs.count, rhs.count)
        let maxReadable = UInt32(min(Int64(minBytes) * 8, Int64(UInt32.max)))
        let start = min(range.lowerBound, maxReadable)
        let end = min(range.upperBound, maxReadable)
        guard start < end else { return 0 }

        var count: UInt32 = 0
        var cursor = start
        let lhsBase = lhs.startIndex
        let rhsBase = rhs.startIndex

        while cursor < end && (cursor % 8) != 0 {
            let byteIdx = Int(cursor / 8)
            let mask = UInt8(1 << (7 - Int(cursor % 8)))
            if ((lhs[lhsBase + byteIdx] & rhs[rhsBase + byteIdx]) & mask) != 0 {
                count += 1
            }
            cursor += 1
        }

        let fullByteEnd = end - (end % 8)
        while cursor < fullByteEnd {
            let byteIdx = Int(cursor / 8)
            count += UInt32((lhs[lhsBase + byteIdx] & rhs[rhsBase + byteIdx]).nonzeroBitCount)
            cursor += 8
        }

        while cursor < end {
            let byteIdx = Int(cursor / 8)
            let mask = UInt8(1 << (7 - Int(cursor % 8)))
            if ((lhs[lhsBase + byteIdx] & rhs[rhsBase + byteIdx]) & mask) != 0 {
                count += 1
            }
            cursor += 1
        }

        return count
    }
}

extension TorrentDetail {
    public var pieceBitmap: PieceBitmap {
        let selected = PieceBitmap.makeSelectedBits(from: files, totalPieces: summary.totalPieces)
        return PieceBitmap(
            packedBits: pieceHaveBits,
            totalPieces: summary.totalPieces,
            selectedBits: selected
        )
    }
}

extension TorrentFileInfo {
    public var pieceRange: Range<UInt32> {
        pieceStart < pieceEnd ? pieceStart..<pieceEnd : 0..<0
    }

    public var pieceCount: UInt32 {
        pieceStart < pieceEnd ? (pieceEnd - pieceStart) : 0
    }
}
