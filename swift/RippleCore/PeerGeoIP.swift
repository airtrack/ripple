import CoreText
import Darwin
import Foundation

public struct MMDBMetadata: Sendable, Equatable {
    public let databaseType: String
    public let ipVersion: UInt16
    public let nodeCount: UInt32
    public let recordSize: UInt16
    public let buildEpoch: UInt64?

    public init(
        databaseType: String,
        ipVersion: UInt16,
        nodeCount: UInt32,
        recordSize: UInt16,
        buildEpoch: UInt64? = nil
    ) {
        self.databaseType = databaseType
        self.ipVersion = ipVersion
        self.nodeCount = nodeCount
        self.recordSize = recordSize
        self.buildEpoch = buildEpoch
    }
}

public enum MMDBValidationStatus: Sendable, Equatable {
    case empty
    case valid(MMDBMetadata)
    case fileNotFound
    case isDirectory
    case unreadable
    case invalidFormat
}

public enum MMDBError: Error, Equatable, Sendable {
    case fileNotFound
    case isDirectory
    case unreadable
    case fileTooLarge
    case invalidFormat
}

public enum PeerRegionPresentation: Sendable, Equatable, Hashable {
    case flagEmoji(String)
    case codeBadge(String)
    case symbol(String)
}

public enum PeerRegion: Sendable, Equatable, Hashable {
    case country(code: String)
    case localNetwork
    case unknown

    public var countryCode: String? {
        if case .country(let code) = self {
            return code
        }
        return nil
    }

    /// Converts a 2-letter ASCII ISO 3166-1 alpha-2 code (e.g. "US") into its Unicode
    /// Regional Indicator flag emoji string without checking font glyph availability.
    public static func rawFlagEmoji(for countryCode: String) -> String? {
        let upper = countryCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard upper.count == 2 else { return nil }
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(2)
        for scalar in upper.unicodeScalars {
            guard scalar.value >= 0x41 && scalar.value <= 0x5A,
                  let flagScalar = UnicodeScalar(0x1F1E6 + (scalar.value - 0x41)) else {
                return nil
            }
            scalars.append(flagScalar)
        }
        return String(scalars)
    }

    public var presentation: PeerRegionPresentation {
        presentation(emojiSupportCheck: FlagEmojiSupportCache.shared.canRender(countryCode:emoji:))
    }

    public func presentation(
        emojiSupportCheck: (String, String) -> Bool
    ) -> PeerRegionPresentation {
        switch self {
        case .country(let code):
            let normalized = code.uppercased()
            if let emoji = Self.rawFlagEmoji(for: normalized),
               emojiSupportCheck(normalized, emoji) {
                return .flagEmoji(emoji)
            }
            return .codeBadge(normalized)
        case .localNetwork:
            return .symbol("network")
        case .unknown:
            return .symbol("globe")
        }
    }

    public func localizedLabel(locale: Locale = .current) -> String {
        switch self {
        case .country(let code):
            let normalized = code.uppercased()
            if let name = locale.localizedString(forRegionCode: normalized),
               !name.isEmpty,
               name.caseInsensitiveCompare(normalized) != .orderedSame {
                return RippleL10n.format("%@ (%@)", name, normalized)
            }
            return normalized
        case .localNetwork:
            return RippleL10n.string("Local Network")
        case .unknown:
            return RippleL10n.string("Unknown Region")
        }
    }
}

private final class FlagEmojiSupportCache: @unchecked Sendable {
    static let shared = FlagEmojiSupportCache()

    private let lock = NSLock()
    private var cache: [String: Bool] = [:]

    func canRender(countryCode: String, emoji: String) -> Bool {
        lock.lock()
        if let cached = cache[countryCode] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let supported = Self.probeCoreText(emoji: emoji)

        lock.lock()
        cache[countryCode] = supported
        lock.unlock()
        return supported
    }

    /// Verifies that macOS's system font cascade ligates the 2 regional indicator scalars into
    /// a single non-`.notdef` emoji glyph (rejecting unligated pairs like "AP"/"XX" or suppressed flags).
    private static func probeCoreText(emoji: String) -> Bool {
        guard let systemFont = CTFontCreateUIFontForLanguage(.system, 13, nil) else {
            return false
        }
        let attributes: [NSAttributedString.Key: Any] = [
            kCTFontAttributeName as NSAttributedString.Key: systemFont,
        ]
        let attributed = NSAttributedString(string: emoji, attributes: attributes)
        let line = CTLineCreateWithAttributedString(attributed)
        guard let runs = CTLineGetGlyphRuns(line) as? [CTRun],
              runs.count == 1,
              let run = runs.first,
              CTRunGetGlyphCount(run) == 1 else {
            return false
        }

        var glyph: CGGlyph = 0
        CTRunGetGlyphs(run, CFRange(location: 0, length: 1), &glyph)
        guard glyph != 0 else {
            return false
        }

        guard let runAttrs = CTRunGetAttributes(run) as? [CFString: Any],
              let fontObj = runAttrs[kCTFontAttributeName] else {
            return false
        }
        let runFont = unsafeBitCast(fontObj as AnyObject, to: CTFont.self)
        let postScriptName = CTFontCopyPostScriptName(runFont) as String
        guard postScriptName.localizedCaseInsensitiveContains("Emoji") else {
            return false
        }

        let cgFont = CTFontCopyGraphicsFont(runFont, nil)
        if let glyphName = cgFont.name(for: glyph) as String? {
            let lower = glyphName.lowercased()
            if lower == ".notdef" || lower.contains("notdef") || lower.contains("tofu") {
                return false
            }
        }

        var bounds = CGRect.zero
        _ = CTFontGetBoundingRectsForGlyphs(runFont, .default, &glyph, &bounds, 1)
        return bounds.width > 0 && bounds.height > 0
    }
}

/// Pure-Swift reader for MaxMind DB (MMDB) v2.0 files supporting 24-, 28-, and 32-bit trees,
/// IPv4 and IPv6 databases, and both nested GeoLite2/DB-IP and flat IPinfo country record schemas.
public final class MMDBReader: Sendable {
    public let metadata: MMDBMetadata

    private let bytes: [UInt8]
    private let nodeByteSize: Int
    private let searchTreeSize: Int
    private let dataSectionStart: Int
    private let metadataMarkerOffset: Int
    private let ipv4StartNode: UInt32

    private static let metadataMarker: [UInt8] = [
        0xAB, 0xCD, 0xEF,
        0x4D, 0x61, 0x78, 0x4D, 0x69, 0x6E, 0x64, 0x2E, 0x63, 0x6F, 0x6D, // "MaxMind.com"
    ]
    private static let maxMetadataSearchBytes = 128 * 1024
    private static let dataSectionSeparatorSize = 16
    private static let maxFileSizeBytes = 256 * 1024 * 1024
    private static let maxDecodeDepth = 64
    private static let maxPointerDepth = 32

    public init(data: Data) throws {
        let buffer = [UInt8](data)
        let header = try Self.parseHeader(fromFullBuffer: buffer)
        self.bytes = buffer
        self.metadata = header.metadata
        self.nodeByteSize = header.nodeByteSize
        self.searchTreeSize = header.searchTreeSize
        self.dataSectionStart = header.dataSectionStart
        self.metadataMarkerOffset = header.markerOffset
        self.ipv4StartNode = Self.computeIPv4StartNode(
            bytes: buffer,
            metadata: header.metadata,
            nodeByteSize: header.nodeByteSize
        )
    }

    public convenience init(contentsOfPath rawPath: String) throws {
        let expanded = Self.expandPath(rawPath)
        switch Self.validate(atPath: expanded) {
        case .valid:
            break
        case .empty, .fileNotFound:
            throw MMDBError.fileNotFound
        case .isDirectory:
            throw MMDBError.isDirectory
        case .unreadable:
            throw MMDBError.unreadable
        case .invalidFormat:
            throw MMDBError.invalidFormat
        }

        let url = URL(fileURLWithPath: expanded)
        guard let data = try? Data(contentsOf: url) else {
            throw MMDBError.unreadable
        }
        try self.init(data: data)
    }

    /// Lightweight validation that inspects only the metadata tail and 16-byte separator without
    /// loading the entire database into memory.
    public static func validate(atPath rawPath: String) -> MMDBValidationStatus {
        let expanded = expandPath(rawPath)
        guard !expanded.isEmpty else {
            return .empty
        }

        let resolvedPath = URL(fileURLWithPath: expanded).resolvingSymlinksInPath().path
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: resolvedPath, isDirectory: &isDir) else {
            return .fileNotFound
        }
        if isDir.boolValue {
            return .isDirectory
        }

        let url = URL(fileURLWithPath: resolvedPath)
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: resolvedPath),
              let fileSizeNumber = attrs[.size] as? NSNumber else {
            return .unreadable
        }
        let fileSize = fileSizeNumber.intValue
        guard fileSize >= dataSectionSeparatorSize + metadataMarker.count,
              fileSize <= maxFileSizeBytes else {
            return .invalidFormat
        }

        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return .unreadable
        }
        defer { try? handle.close() }

        let tailWindow = min(fileSize, maxMetadataSearchBytes + metadataMarker.count)
        let tailStart = fileSize - tailWindow
        do {
            try handle.seek(toOffset: UInt64(tailStart))
            guard let tailData = try handle.read(upToCount: tailWindow) else {
                return .unreadable
            }
            let tailBytes = [UInt8](tailData)
            guard let localMarkerOffset = findLastMarker(in: tailBytes) else {
                return .invalidFormat
            }
            let globalMarkerOffset = tailStart + localMarkerOffset
            let localMetadataStart = localMarkerOffset + metadataMarker.count
            let metadata = try decodeMetadata(
                in: tailBytes,
                metadataStart: localMetadataStart,
                limit: tailBytes.count
            )
            let layout = try validateLayout(metadata: metadata, markerOffset: globalMarkerOffset)

            // Verify the 16-byte NUL separator between search tree and data section.
            try handle.seek(toOffset: UInt64(layout.searchTreeSize))
            guard let sepData = try handle.read(upToCount: dataSectionSeparatorSize),
                  sepData.count == dataSectionSeparatorSize,
                  sepData.allSatisfy({ $0 == 0 }) else {
                return .invalidFormat
            }
            return .valid(metadata)
        } catch {
            return .invalidFormat
        }
    }

    public func lookupCountryCode(forIP ipString: String) -> String? {
        guard let ip = ParsedIP.parse(hostOrAddress: ipString) else {
            return nil
        }
        return lookupCountryCode(for: ip)
    }

    func lookupCountryCode(for ip: ParsedIP) -> String? {
        let record: UInt32
        switch ip {
        case .v4(let b0, let b1, let b2, let b3):
            let startNode: UInt32 = metadata.ipVersion == 6 ? ipv4StartNode : 0
            record = walkTree(startNode: startNode, bytes: [b0, b1, b2, b3])
        case .v6(let addrBytes):
            if let mappedV4 = ip.ipv4Mapped {
                return lookupCountryCode(for: mappedV4)
            }
            guard metadata.ipVersion == 6 else {
                return nil
            }
            record = walkTree(startNode: 0, bytes: addrBytes)
        }

        guard record > metadata.nodeCount else {
            return nil
        }
        let offsetFromTreeEnd = Int(record - metadata.nodeCount)
        guard offsetFromTreeEnd >= Self.dataSectionSeparatorSize else {
            return nil
        }
        let dataOffset = dataSectionStart + (offsetFromTreeEnd - Self.dataSectionSeparatorSize)
        guard dataOffset >= dataSectionStart && dataOffset < metadataMarkerOffset else {
            return nil
        }

        return extractCountryCode(at: dataOffset)
    }

    private func walkTree(startNode: UInt32, bytes ipBytes: [UInt8]) -> UInt32 {
        var node = startNode
        for byte in ipBytes {
            for shift in stride(from: 7, through: 0, by: -1) {
                if node >= metadata.nodeCount {
                    return node
                }
                let bit = (byte >> shift) & 1
                node = Self.readRecord(
                    bytes: self.bytes,
                    node: node,
                    bit: bit,
                    recordSize: metadata.recordSize,
                    nodeByteSize: nodeByteSize
                )
            }
        }
        return node
    }

    private static func computeIPv4StartNode(
        bytes: [UInt8],
        metadata: MMDBMetadata,
        nodeByteSize: Int
    ) -> UInt32 {
        guard metadata.ipVersion == 6 else { return 0 }
        var node: UInt32 = 0
        for _ in 0..<96 {
            if node >= metadata.nodeCount {
                break
            }
            node = readRecord(
                bytes: bytes,
                node: node,
                bit: 0,
                recordSize: metadata.recordSize,
                nodeByteSize: nodeByteSize
            )
        }
        return node
    }

    private static func readRecord(
        bytes: [UInt8],
        node: UInt32,
        bit: UInt8,
        recordSize: UInt16,
        nodeByteSize: Int
    ) -> UInt32 {
        let base = Int(node) * nodeByteSize
        switch recordSize {
        case 24:
            if bit == 0 {
                return (UInt32(bytes[base]) << 16)
                    | (UInt32(bytes[base + 1]) << 8)
                    | UInt32(bytes[base + 2])
            } else {
                return (UInt32(bytes[base + 3]) << 16)
                    | (UInt32(bytes[base + 4]) << 8)
                    | UInt32(bytes[base + 5])
            }
        case 28:
            let middle = UInt32(bytes[base + 3])
            if bit == 0 {
                return ((middle & 0xF0) << 20)
                    | (UInt32(bytes[base]) << 16)
                    | (UInt32(bytes[base + 1]) << 8)
                    | UInt32(bytes[base + 2])
            } else {
                return ((middle & 0x0F) << 24)
                    | (UInt32(bytes[base + 4]) << 16)
                    | (UInt32(bytes[base + 5]) << 8)
                    | UInt32(bytes[base + 6])
            }
        case 32:
            if bit == 0 {
                return (UInt32(bytes[base]) << 24)
                    | (UInt32(bytes[base + 1]) << 16)
                    | (UInt32(bytes[base + 2]) << 8)
                    | UInt32(bytes[base + 3])
            } else {
                return (UInt32(bytes[base + 4]) << 24)
                    | (UInt32(bytes[base + 5]) << 16)
                    | (UInt32(bytes[base + 6]) << 8)
                    | UInt32(bytes[base + 7])
            }
        default:
            return 0
        }
    }

    // MARK: - Header & Metadata Parsing

    private struct ParsedHeader {
        let metadata: MMDBMetadata
        let nodeByteSize: Int
        let searchTreeSize: Int
        let dataSectionStart: Int
        let markerOffset: Int
    }

    private static func parseHeader(fromFullBuffer bytes: [UInt8]) throws -> ParsedHeader {
        guard bytes.count >= dataSectionSeparatorSize + metadataMarker.count,
              bytes.count <= maxFileSizeBytes else {
            throw MMDBError.invalidFormat
        }
        let searchStart = max(0, bytes.count - (maxMetadataSearchBytes + metadataMarker.count))
        guard let markerOffset = findLastMarker(in: bytes, startingAt: searchStart) else {
            throw MMDBError.invalidFormat
        }
        let metadataStart = markerOffset + metadataMarker.count
        let metadata = try decodeMetadata(in: bytes, metadataStart: metadataStart, limit: bytes.count)
        let layout = try validateLayout(metadata: metadata, markerOffset: markerOffset)

        for index in layout.searchTreeSize..<layout.dataSectionStart {
            guard bytes[index] == 0 else {
                throw MMDBError.invalidFormat
            }
        }

        return ParsedHeader(
            metadata: metadata,
            nodeByteSize: layout.nodeByteSize,
            searchTreeSize: layout.searchTreeSize,
            dataSectionStart: layout.dataSectionStart,
            markerOffset: markerOffset
        )
    }

    private static func validateLayout(
        metadata: MMDBMetadata,
        markerOffset: Int
    ) throws -> (nodeByteSize: Int, searchTreeSize: Int, dataSectionStart: Int) {
        let nodeByteSize = (Int(metadata.recordSize) * 2) / 8
        let (treeSize, overflow) = Int(metadata.nodeCount).multipliedReportingOverflow(by: nodeByteSize)
        guard !overflow else {
            throw MMDBError.invalidFormat
        }
        let (dataStart, sepOverflow) = treeSize.addingReportingOverflow(dataSectionSeparatorSize)
        guard !sepOverflow, dataStart <= markerOffset else {
            throw MMDBError.invalidFormat
        }
        return (nodeByteSize, treeSize, dataStart)
    }

    private static func findLastMarker(in bytes: [UInt8], startingAt startIndex: Int = 0) -> Int? {
        let markerCount = metadataMarker.count
        guard bytes.count >= startIndex + markerCount else { return nil }
        let lastPossible = bytes.count - markerCount
        for idx in stride(from: lastPossible, through: startIndex, by: -1) {
            var matched = true
            for offset in 0..<markerCount {
                if bytes[idx + offset] != metadataMarker[offset] {
                    matched = false
                    break
                }
            }
            if matched {
                return idx
            }
        }
        return nil
    }

    private static func decodeMetadata(
        in bytes: [UInt8],
        metadataStart: Int,
        limit: Int
    ) throws -> MMDBMetadata {
        var cursor = metadataStart
        guard let header = readFieldHeader(
            in: bytes,
            cursor: &cursor,
            baseOffset: metadataStart,
            limit: limit,
            pointerDepth: 0
        ), header.dataType == 7 else {
            throw MMDBError.invalidFormat
        }

        var majorVersion: UInt64?
        var nodeCount: UInt64?
        var recordSize: UInt64?
        var ipVersion: UInt64?
        var databaseType = ""
        var buildEpoch: UInt64?

        var mapCursor = header.payloadOffset
        for _ in 0..<header.size {
            guard mapCursor < limit else {
                throw MMDBError.invalidFormat
            }
            guard let key = readString(
                in: bytes,
                cursor: &mapCursor,
                baseOffset: metadataStart,
                limit: limit,
                pointerDepth: 0
            ) else {
                throw MMDBError.invalidFormat
            }

            switch key {
            case "binary_format_major_version":
                majorVersion = readUnsignedInt(
                    in: bytes,
                    cursor: &mapCursor,
                    baseOffset: metadataStart,
                    limit: limit,
                    pointerDepth: 0
                )
            case "node_count":
                nodeCount = readUnsignedInt(
                    in: bytes,
                    cursor: &mapCursor,
                    baseOffset: metadataStart,
                    limit: limit,
                    pointerDepth: 0
                )
            case "record_size":
                recordSize = readUnsignedInt(
                    in: bytes,
                    cursor: &mapCursor,
                    baseOffset: metadataStart,
                    limit: limit,
                    pointerDepth: 0
                )
            case "ip_version":
                ipVersion = readUnsignedInt(
                    in: bytes,
                    cursor: &mapCursor,
                    baseOffset: metadataStart,
                    limit: limit,
                    pointerDepth: 0
                )
            case "database_type":
                databaseType = readString(
                    in: bytes,
                    cursor: &mapCursor,
                    baseOffset: metadataStart,
                    limit: limit,
                    pointerDepth: 0
                ) ?? ""
            case "build_epoch":
                buildEpoch = readUnsignedInt(
                    in: bytes,
                    cursor: &mapCursor,
                    baseOffset: metadataStart,
                    limit: limit,
                    pointerDepth: 0
                )
            default:
                guard skipValue(in: bytes, cursor: &mapCursor, limit: limit, depth: 0) else {
                    throw MMDBError.invalidFormat
                }
            }
        }

        guard majorVersion == 2,
              let rawNodeCount = nodeCount, rawNodeCount > 0, rawNodeCount <= UInt64(UInt32.max),
              let rawRecordSize = recordSize, (rawRecordSize == 24 || rawRecordSize == 28 || rawRecordSize == 32),
              let rawIPVersion = ipVersion, (rawIPVersion == 4 || rawIPVersion == 6) else {
            throw MMDBError.invalidFormat
        }

        return MMDBMetadata(
            databaseType: databaseType,
            ipVersion: UInt16(rawIPVersion),
            nodeCount: UInt32(rawNodeCount),
            recordSize: UInt16(rawRecordSize),
            buildEpoch: buildEpoch
        )
    }

    // MARK: - Data Section Country Extraction

    private func extractCountryCode(at offset: Int) -> String? {
        var cursor = offset
        guard let header = Self.readFieldHeader(
            in: bytes,
            cursor: &cursor,
            baseOffset: dataSectionStart,
            limit: metadataMarkerOffset,
            pointerDepth: 0
        ) else {
            return nil
        }

        // Some minimal custom MMDBs map an IP directly to a 2-letter string (e.g. "US").
        if header.dataType == 2 {
            guard let raw = Self.sliceUTF8(
                in: bytes,
                offset: header.payloadOffset,
                length: header.size,
                limit: metadataMarkerOffset
            ) else {
                return nil
            }
            return Self.normalizeCountryCode(raw)
        }

        guard header.dataType == 7 else {
            return nil
        }

        var countryCode: String?
        var directCountry: String?
        var topLevelCode: String?
        var registeredCountry: String?
        var representedCountry: String?

        var mapCursor = header.payloadOffset
        for _ in 0..<header.size {
            guard mapCursor < metadataMarkerOffset,
                  let key = Self.readString(
                      in: bytes,
                      cursor: &mapCursor,
                      baseOffset: dataSectionStart,
                      limit: metadataMarkerOffset,
                      pointerDepth: 0
                  ) else {
                break
            }

            switch key {
            case "country":
                if let extracted = readCountryField(cursor: &mapCursor) {
                    if extracted.fromNestedMap {
                        countryCode = extracted.code
                    } else {
                        directCountry = extracted.code
                    }
                }
            case "registered_country":
                if let extracted = readCountryField(cursor: &mapCursor) {
                    registeredCountry = extracted.code
                }
            case "represented_country":
                if let extracted = readCountryField(cursor: &mapCursor) {
                    representedCountry = extracted.code
                }
            case "iso_code", "country_code":
                if let raw = Self.readString(
                    in: bytes,
                    cursor: &mapCursor,
                    baseOffset: dataSectionStart,
                    limit: metadataMarkerOffset,
                    pointerDepth: 0
                ), let normalized = Self.normalizeCountryCode(raw) {
                    topLevelCode = normalized
                }
            default:
                guard Self.skipValue(in: bytes, cursor: &mapCursor, limit: metadataMarkerOffset, depth: 0) else {
                    break
                }
            }
        }

        return countryCode ?? directCountry ?? topLevelCode ?? registeredCountry ?? representedCountry
    }

    private func readCountryField(cursor: inout Int) -> (code: String, fromNestedMap: Bool)? {
        guard let header = Self.readFieldHeader(
            in: bytes,
            cursor: &cursor,
            baseOffset: dataSectionStart,
            limit: metadataMarkerOffset,
            pointerDepth: 0
        ) else {
            return nil
        }

        // Advance caller cursor past inline payload if not a pointer.
        if !header.wasPointer {
            var skipCursor = header.valueStartOffset
            _ = Self.skipValue(in: bytes, cursor: &skipCursor, limit: metadataMarkerOffset, depth: 0)
            cursor = skipCursor
        }

        // IPinfo format: `"country": "US"`
        if header.dataType == 2 {
            guard let raw = Self.sliceUTF8(
                in: bytes,
                offset: header.payloadOffset,
                length: header.size,
                limit: metadataMarkerOffset
            ), let normalized = Self.normalizeCountryCode(raw) else {
                return nil
            }
            return (normalized, false)
        }

        // MaxMind / DB-IP / Clash format: `"country": { "iso_code": "US", ... }`
        guard header.dataType == 7 else {
            return nil
        }

        var nestedCursor = header.payloadOffset
        for _ in 0..<header.size {
            guard nestedCursor < metadataMarkerOffset,
                  let nestedKey = Self.readString(
                      in: bytes,
                      cursor: &nestedCursor,
                      baseOffset: dataSectionStart,
                      limit: metadataMarkerOffset,
                      pointerDepth: 0
                  ) else {
                break
            }

            if nestedKey == "iso_code" || nestedKey == "code" {
                if let raw = Self.readString(
                    in: bytes,
                    cursor: &nestedCursor,
                    baseOffset: dataSectionStart,
                    limit: metadataMarkerOffset,
                    pointerDepth: 0
                ), let normalized = Self.normalizeCountryCode(raw) {
                    return (normalized, true)
                }
            } else {
                guard Self.skipValue(in: bytes, cursor: &nestedCursor, limit: metadataMarkerOffset, depth: 0) else {
                    break
                }
            }
        }
        return nil
    }

    private static func normalizeCountryCode(_ raw: String) -> String? {
        let upper = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard upper.count == 2 else { return nil }
        var hasLetter = false
        for scalar in upper.unicodeScalars {
            let isLetter = scalar.value >= 0x41 && scalar.value <= 0x5A
            let isDigit = scalar.value >= 0x30 && scalar.value <= 0x39
            guard isLetter || isDigit else { return nil }
            if isLetter { hasLetter = true }
        }
        return hasLetter ? upper : nil
    }

    // MARK: - Low-Level MMDB Data Decoder

    private struct FieldHeader {
        let dataType: Int
        let size: Int
        let payloadOffset: Int
        let valueStartOffset: Int
        let wasPointer: Bool
    }

    private static func readFieldHeader(
        in bytes: [UInt8],
        cursor: inout Int,
        baseOffset: Int,
        limit: Int,
        pointerDepth: Int
    ) -> FieldHeader? {
        guard cursor < limit, pointerDepth <= maxPointerDepth else { return nil }
        let start = cursor
        let ctrl = bytes[cursor]
        cursor += 1

        var dataType = Int(ctrl >> 5)
        let sizeBits = Int(ctrl & 0x1F)

        // Type 1: Pointer
        if dataType == 1 {
            guard let targetRelative = decodePointerOffset(ctrl: ctrl, bytes: bytes, cursor: &cursor, limit: limit) else {
                return nil
            }
            let targetOffset = baseOffset + targetRelative
            guard targetOffset >= baseOffset && targetOffset < limit else {
                return nil
            }
            var derefCursor = targetOffset
            guard let resolved = readFieldHeader(
                in: bytes,
                cursor: &derefCursor,
                baseOffset: baseOffset,
                limit: limit,
                pointerDepth: pointerDepth + 1
            ) else {
                return nil
            }
            return FieldHeader(
                dataType: resolved.dataType,
                size: resolved.size,
                payloadOffset: resolved.payloadOffset,
                valueStartOffset: resolved.valueStartOffset,
                wasPointer: true
            )
        }

        // Type 0: Extended type
        if dataType == 0 {
            guard cursor < limit else { return nil }
            dataType = 7 + Int(bytes[cursor])
            cursor += 1
        }

        // Boolean (14) and end marker (13) carry no extra size bytes.
        let size: Int
        if dataType == 14 {
            size = sizeBits
        } else if dataType == 13 {
            size = 0
        } else {
            guard let decodedSize = decodeSize(sizeBits: sizeBits, bytes: bytes, cursor: &cursor, limit: limit) else {
                return nil
            }
            size = decodedSize
        }

        return FieldHeader(
            dataType: dataType,
            size: size,
            payloadOffset: cursor,
            valueStartOffset: start,
            wasPointer: false
        )
    }

    private static func decodePointerOffset(
        ctrl: UInt8,
        bytes: [UInt8],
        cursor: inout Int,
        limit: Int
    ) -> Int? {
        let pointerSize = Int((ctrl >> 3) & 0x03)
        let v = Int(ctrl & 0x07)
        switch pointerSize {
        case 0:
            guard cursor < limit else { return nil }
            let b0 = Int(bytes[cursor])
            cursor += 1
            return (v << 8) | b0
        case 1:
            guard cursor + 1 < limit else { return nil }
            let b0 = Int(bytes[cursor])
            let b1 = Int(bytes[cursor + 1])
            cursor += 2
            return ((v << 16) | (b0 << 8) | b1) + 2048
        case 2:
            guard cursor + 2 < limit else { return nil }
            let b0 = Int(bytes[cursor])
            let b1 = Int(bytes[cursor + 1])
            let b2 = Int(bytes[cursor + 2])
            cursor += 3
            return ((v << 24) | (b0 << 16) | (b1 << 8) | b2) + 526_336
        case 3:
            guard cursor + 3 < limit else { return nil }
            let b0 = Int(bytes[cursor])
            let b1 = Int(bytes[cursor + 1])
            let b2 = Int(bytes[cursor + 2])
            let b3 = Int(bytes[cursor + 3])
            cursor += 4
            return (b0 << 24) | (b1 << 16) | (b2 << 8) | b3
        default:
            return nil
        }
    }

    private static func decodeSize(
        sizeBits: Int,
        bytes: [UInt8],
        cursor: inout Int,
        limit: Int
    ) -> Int? {
        switch sizeBits {
        case 0..<29:
            return sizeBits
        case 29:
            guard cursor < limit else { return nil }
            let b0 = Int(bytes[cursor])
            cursor += 1
            return 29 + b0
        case 30:
            guard cursor + 1 < limit else { return nil }
            let b0 = Int(bytes[cursor])
            let b1 = Int(bytes[cursor + 1])
            cursor += 2
            return 285 + ((b0 << 8) | b1)
        case 31:
            guard cursor + 2 < limit else { return nil }
            let b0 = Int(bytes[cursor])
            let b1 = Int(bytes[cursor + 1])
            let b2 = Int(bytes[cursor + 2])
            cursor += 3
            return 65_821 + ((b0 << 16) | (b1 << 8) | b2)
        default:
            return nil
        }
    }

    private static func readString(
        in bytes: [UInt8],
        cursor: inout Int,
        baseOffset: Int,
        limit: Int,
        pointerDepth: Int
    ) -> String? {
        guard let header = readFieldHeader(
            in: bytes,
            cursor: &cursor,
            baseOffset: baseOffset,
            limit: limit,
            pointerDepth: pointerDepth
        ) else {
            return nil
        }

        if !header.wasPointer {
            var skipCursor = header.valueStartOffset
            guard skipValue(in: bytes, cursor: &skipCursor, limit: limit, depth: 0) else {
                return nil
            }
            cursor = skipCursor
        }

        guard header.dataType == 2 else {
            return nil
        }
        return sliceUTF8(in: bytes, offset: header.payloadOffset, length: header.size, limit: limit)
    }

    private static func readUnsignedInt(
        in bytes: [UInt8],
        cursor: inout Int,
        baseOffset: Int,
        limit: Int,
        pointerDepth: Int
    ) -> UInt64? {
        guard let header = readFieldHeader(
            in: bytes,
            cursor: &cursor,
            baseOffset: baseOffset,
            limit: limit,
            pointerDepth: pointerDepth
        ) else {
            return nil
        }

        if !header.wasPointer {
            var skipCursor = header.valueStartOffset
            guard skipValue(in: bytes, cursor: &skipCursor, limit: limit, depth: 0) else {
                return nil
            }
            cursor = skipCursor
        }

        // uint16 (5), uint32 (6), uint64 (9)
        guard header.dataType == 5 || header.dataType == 6 || header.dataType == 9,
              header.size <= 8,
              header.payloadOffset + header.size <= limit else {
            return nil
        }

        var value: UInt64 = 0
        for idx in header.payloadOffset..<(header.payloadOffset + header.size) {
            value = (value << 8) | UInt64(bytes[idx])
        }
        return value
    }

    private static func sliceUTF8(in bytes: [UInt8], offset: Int, length: Int, limit: Int) -> String? {
        guard length >= 0, offset >= 0, offset + length <= limit else {
            return nil
        }
        return String(bytes: bytes[offset..<(offset + length)], encoding: .utf8)
    }

    private static func skipValue(
        in bytes: [UInt8],
        cursor: inout Int,
        limit: Int,
        depth: Int
    ) -> Bool {
        guard cursor < limit, depth <= maxDecodeDepth else { return false }
        let ctrl = bytes[cursor]
        cursor += 1

        var dataType = Int(ctrl >> 5)
        let sizeBits = Int(ctrl & 0x1F)

        // Pointer: skip pointer bytes only (O(1)).
        if dataType == 1 {
            return decodePointerOffset(ctrl: ctrl, bytes: bytes, cursor: &cursor, limit: limit) != nil
        }

        if dataType == 0 {
            guard cursor < limit else { return false }
            dataType = 7 + Int(bytes[cursor])
            cursor += 1
        }

        switch dataType {
        case 13, 14:
            // End marker and boolean have zero payload bytes.
            return true
        case 2, 3, 4, 5, 6, 8, 9, 10, 15:
            guard let size = decodeSize(sizeBits: sizeBits, bytes: bytes, cursor: &cursor, limit: limit),
                  cursor + size <= limit else {
                return false
            }
            cursor += size
            return true
        case 7:
            // Map: `size` key-value pairs.
            guard let count = decodeSize(sizeBits: sizeBits, bytes: bytes, cursor: &cursor, limit: limit) else {
                return false
            }
            for _ in 0..<count {
                guard skipValue(in: bytes, cursor: &cursor, limit: limit, depth: depth + 1),
                      skipValue(in: bytes, cursor: &cursor, limit: limit, depth: depth + 1) else {
                    return false
                }
            }
            return true
        case 11, 12:
            // Array or data cache container: `size` elements.
            guard let count = decodeSize(sizeBits: sizeBits, bytes: bytes, cursor: &cursor, limit: limit) else {
                return false
            }
            for _ in 0..<count {
                guard skipValue(in: bytes, cursor: &cursor, limit: limit, depth: depth + 1) else {
                    return false
                }
            }
            return true
        default:
            return false
        }
    }

    public static func expandPath(_ rawPath: String) -> String {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        return (trimmed as NSString).expandingTildeInPath
    }
}

enum ParsedIP: Equatable, Sendable {
    case v4(UInt8, UInt8, UInt8, UInt8)
    case v6([UInt8])

    static func extractHost(from peerAddress: String) -> String {
        let trimmed = peerAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        var host: Substring
        if trimmed.hasPrefix("["), let closeBracket = trimmed.firstIndex(of: "]") {
            let afterOpen = trimmed.index(after: trimmed.startIndex)
            host = trimmed[afterOpen..<closeBracket]
        } else {
            let firstColon = trimmed.firstIndex(of: ":")
            let lastColon = trimmed.lastIndex(of: ":")
            if let firstColon, firstColon == lastColon {
                // Single colon -> IPv4:port
                host = trimmed[..<firstColon]
            } else {
                // Bare IPv4 or bare IPv6
                host = trimmed[...]
            }
        }

        if let zoneIndex = host.firstIndex(of: "%") {
            host = host[..<zoneIndex]
        }
        return String(host)
    }

    static func parse(hostOrAddress: String) -> ParsedIP? {
        let host = extractHost(from: hostOrAddress)
        guard !host.isEmpty else { return nil }

        var addr4 = in_addr()
        if host.withCString({ inet_pton(AF_INET, $0, &addr4) }) == 1 {
            return withUnsafeBytes(of: &addr4) { raw in
                .v4(raw[0], raw[1], raw[2], raw[3])
            }
        }

        var addr6 = in6_addr()
        if host.withCString({ inet_pton(AF_INET6, $0, &addr6) }) == 1 {
            let bytes = withUnsafeBytes(of: &addr6) { Array($0) }
            guard bytes.count == 16 else { return nil }
            return .v6(bytes)
        }

        return nil
    }

    var ipv4Mapped: ParsedIP? {
        guard case .v6(let b) = self, b.count == 16 else { return nil }
        for idx in 0..<10 where b[idx] != 0 {
            return nil
        }
        guard b[10] == 0xFF && b[11] == 0xFF else { return nil }
        return .v4(b[12], b[13], b[14], b[15])
    }

    var isLocalNetwork: Bool {
        switch self {
        case .v4(let b0, let b1, _, _):
            if b0 == 0 || b0 == 10 || b0 == 127 { return true }
            if b0 == 169 && b1 == 254 { return true }
            if b0 == 172 && (b1 & 0xF0) == 16 { return true }
            if b0 == 192 && b1 == 168 { return true }
            return false
        case .v6(let b):
            if let mapped = ipv4Mapped {
                return mapped.isLocalNetwork
            }
            guard b.count == 16 else { return false }
            let allFirst15Zero = b[0..<15].allSatisfy { $0 == 0 }
            if allFirst15Zero && (b[15] == 0 || b[15] == 1) {
                return true
            }
            // Unique local fc00::/7 or link-local fe80::/10
            if (b[0] & 0xFE) == 0xFC { return true }
            if b[0] == 0xFE && (b[1] & 0xC0) == 0x80 { return true }
            return false
        }
    }
}

/// Thread-safe cached peer IP -> `PeerRegion` resolver backed by a user-configured MMDB file.
public final class PeerGeoIPResolver: @unchecked Sendable {
    public let metadata: MMDBMetadata

    private let reader: MMDBReader
    private let lock = NSLock()
    private var cache: [String: PeerRegion] = [:]
    private let maxCacheEntries = 4096

    public init(reader: MMDBReader) {
        self.reader = reader
        self.metadata = reader.metadata
    }

    public convenience init(contentsOfPath path: String) throws {
        let reader = try MMDBReader(contentsOfPath: path)
        self.init(reader: reader)
    }

    public func region(forPeerAddress peerAddress: String) -> PeerRegion {
        let host = ParsedIP.extractHost(from: peerAddress)
        guard !host.isEmpty else { return .unknown }

        lock.lock()
        if let cached = cache[host] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let resolved: PeerRegion
        if let ip = ParsedIP.parse(hostOrAddress: host) {
            if let code = reader.lookupCountryCode(for: ip) {
                resolved = .country(code: code)
            } else if ip.isLocalNetwork {
                resolved = .localNetwork
            } else {
                resolved = .unknown
            }
        } else {
            resolved = .unknown
        }

        lock.lock()
        if cache.count >= maxCacheEntries {
            cache.removeAll(keepingCapacity: true)
        }
        cache[host] = resolved
        lock.unlock()

        return resolved
    }
}
