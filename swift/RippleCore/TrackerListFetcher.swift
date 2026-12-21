import Foundation

public protocol TrackerListFetching: Sendable {
    func fetchTrackers(from url: URL) async throws -> [String]
}

public enum TrackerListFetchError: LocalizedError, Equatable, Sendable {
    case invalidURL
    case invalidStatusCode(Int)
    case invalidTextEncoding

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return RippleL10n.string("Invalid tracker list URL.")
        case .invalidStatusCode(let code):
            return RippleL10n.format("Server returned HTTP %lld.", Int64(code))
        case .invalidTextEncoding:
            return RippleL10n.string("Tracker list response could not be decoded as text.")
        }
    }
}

public enum TrackerListParser {
    public static let supportedSchemes: Set<String> = ["http", "https", "udp"]

    /// Parses plain-text tracker lists (newline-separated with optional blank lines/comments,
    /// or comma-separated lists such as aria2 tracker lists) and returns validated, deduplicated URLs.
    public static func parse(_ text: String) -> [String] {
        var cleaned = text
        if cleaned.hasPrefix("\u{FEFF}") {
            cleaned.removeFirst()
        }

        var result: [String] = []
        var seen = Set<String>()

        for rawLine in cleaned.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("//") {
                continue
            }

            let candidates = splitCandidates(from: line)
            for candidate in candidates {
                let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
                guard isValidTrackerURL(trimmed), seen.insert(trimmed).inserted else {
                    continue
                }
                result.append(trimmed)
            }
        }

        return result
    }

    /// Merges explicit per-task trackers with additional remote trackers, preserving order and deduplicating.
    public static func merge(primary: [String], additional: [String]) -> [String] {
        var merged: [String] = []
        var seen = Set<String>()

        for list in [primary, additional] {
            for raw in list {
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, seen.insert(trimmed).inserted else {
                    continue
                }
                merged.append(trimmed)
            }
        }

        return merged
    }

    public static func isValidTrackerURL(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.contains("://") else {
            return false
        }
        guard !trimmed.unicodeScalars.contains(where: {
            CharacterSet.whitespacesAndNewlines.contains($0)
                || CharacterSet.controlCharacters.contains($0)
        }) else {
            return false
        }
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              supportedSchemes.contains(scheme),
              let host = components.host,
              !host.isEmpty,
              URL(string: trimmed) != nil else {
            return false
        }
        return true
    }

    private static func splitCandidates(from line: String) -> [String] {
        guard line.contains(",") else {
            return [line]
        }
        let commaParts = line
            .split(separator: ",", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let schemeCount = commaParts.filter(startsWithSupportedScheme).count
        if schemeCount >= 2 {
            return commaParts
        }
        return [line]
    }

    private static func startsWithSupportedScheme(_ value: String) -> Bool {
        let lower = value.lowercased()
        return lower.hasPrefix("http://")
            || lower.hasPrefix("https://")
            || lower.hasPrefix("udp://")
    }
}

public final class URLSessionTrackerListFetcher: TrackerListFetching {
    private let session: URLSession
    private let ownsSession: Bool
    private let timeoutInterval: TimeInterval
    private let maxResponseBytes: Int

    public init(
        session: URLSession? = nil,
        timeoutInterval: TimeInterval = 10,
        maxResponseBytes: Int = 2 * 1024 * 1024
    ) {
        if let session {
            self.session = session
            self.ownsSession = false
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = timeoutInterval
            config.timeoutIntervalForResource = max(timeoutInterval + 2, timeoutInterval)
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            config.httpAdditionalHeaders = [
                "Accept": "text/plain, */*;q=0.8",
                "User-Agent": "Ripple",
            ]
            self.session = URLSession(configuration: config)
            self.ownsSession = true
        }
        self.timeoutInterval = timeoutInterval
        self.maxResponseBytes = maxResponseBytes
    }

    deinit {
        if ownsSession {
            session.finishTasksAndInvalidate()
        }
    }

    public func fetchTrackers(from url: URL) async throws -> [String] {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty else {
            throw TrackerListFetchError.invalidURL
        }

        var request = URLRequest(
            url: url,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: timeoutInterval
        )
        request.httpMethod = "GET"

        let (bytes, response) = try await session.bytes(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw TrackerListFetchError.invalidStatusCode(http.statusCode)
        }

        var data = Data()
        data.reserveCapacity(min(maxResponseBytes, 16 * 1024))
        for try await byte in bytes {
            data.append(byte)
            if data.count >= maxResponseBytes {
                break
            }
        }

        guard let text = String(data: data, encoding: .utf8) else {
            throw TrackerListFetchError.invalidTextEncoding
        }
        return TrackerListParser.parse(text)
    }
}
