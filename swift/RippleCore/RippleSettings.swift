import Foundation

public struct RippleSettings: Codable, Equatable, Sendable {
    public var downloadDirectoryPath: String
    public var startPausedByDefault: Bool
    public var enableFastresume: Bool
    public var seedRatioLimit: Double?
    public var preventSleepWhileActive: Bool
    public var notifyOnDownloadComplete: Bool
    public var showDockSpeedBadges: Bool
    public var geoipDatabasePath: String

    public var globalDownloadLimitKbps: Int?
    public var globalUploadLimitKbps: Int?
    public var defaultPeerLimit: Int
    public var concurrentInitLimit: Int
    public var connectTimeoutSeconds: Int
    public var maxRequestWindow: Int

    public var useFixedListenPort: Bool
    public var listenPort: Int
    public var enableUtp: Bool
    public var enableUpnp: Bool
    public var ipv4Only: Bool
    public var proxyURL: String

    public var enableDht: Bool
    public var enableLsd: Bool
    public var enableTrackers: Bool
    public var defaultTrackersText: String
    public var trackerListURL: String
    public var blocklistURL: String

    private static let storageKey = "com.ripple.settings.v1"

    public init(
        downloadDirectoryPath: String = RippleSettings.defaultDownloadDirectory().path,
        startPausedByDefault: Bool = false,
        enableFastresume: Bool = true,
        seedRatioLimit: Double? = nil,
        preventSleepWhileActive: Bool = true,
        notifyOnDownloadComplete: Bool = true,
        showDockSpeedBadges: Bool = true,
        geoipDatabasePath: String = "",
        globalDownloadLimitKbps: Int? = nil,
        globalUploadLimitKbps: Int? = nil,
        defaultPeerLimit: Int = 128,
        concurrentInitLimit: Int = 3,
        connectTimeoutSeconds: Int = 10,
        maxRequestWindow: Int = 128,
        useFixedListenPort: Bool = false,
        listenPort: Int = 6881,
        enableUtp: Bool = true,
        enableUpnp: Bool = true,
        ipv4Only: Bool = false,
        proxyURL: String = "",
        enableDht: Bool = true,
        enableLsd: Bool = true,
        enableTrackers: Bool = true,
        defaultTrackersText: String = "",
        trackerListURL: String = "",
        blocklistURL: String = ""
    ) {
        self.downloadDirectoryPath = downloadDirectoryPath
        self.startPausedByDefault = startPausedByDefault
        self.enableFastresume = enableFastresume
        self.seedRatioLimit = seedRatioLimit
        self.preventSleepWhileActive = preventSleepWhileActive
        self.notifyOnDownloadComplete = notifyOnDownloadComplete
        self.showDockSpeedBadges = showDockSpeedBadges
        self.geoipDatabasePath = geoipDatabasePath
        self.globalDownloadLimitKbps = globalDownloadLimitKbps
        self.globalUploadLimitKbps = globalUploadLimitKbps
        self.defaultPeerLimit = defaultPeerLimit
        self.concurrentInitLimit = concurrentInitLimit
        self.connectTimeoutSeconds = connectTimeoutSeconds
        self.maxRequestWindow = maxRequestWindow
        self.useFixedListenPort = useFixedListenPort
        self.listenPort = listenPort
        self.enableUtp = enableUtp
        self.enableUpnp = enableUpnp
        self.ipv4Only = ipv4Only
        self.proxyURL = proxyURL
        self.enableDht = enableDht
        self.enableLsd = enableLsd
        self.enableTrackers = enableTrackers
        self.defaultTrackersText = defaultTrackersText
        self.trackerListURL = trackerListURL
        self.blocklistURL = blocklistURL
    }

    public init(from decoder: any Decoder) throws {
        let defaults = RippleSettings()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        downloadDirectoryPath = try c.decodeIfPresent(String.self, forKey: .downloadDirectoryPath) ?? defaults.downloadDirectoryPath
        startPausedByDefault = try c.decodeIfPresent(Bool.self, forKey: .startPausedByDefault) ?? defaults.startPausedByDefault
        enableFastresume = try c.decodeIfPresent(Bool.self, forKey: .enableFastresume) ?? defaults.enableFastresume
        seedRatioLimit = try c.decodeIfPresent(Double.self, forKey: .seedRatioLimit)
        preventSleepWhileActive = try c.decodeIfPresent(Bool.self, forKey: .preventSleepWhileActive) ?? defaults.preventSleepWhileActive
        notifyOnDownloadComplete = try c.decodeIfPresent(Bool.self, forKey: .notifyOnDownloadComplete) ?? defaults.notifyOnDownloadComplete
        showDockSpeedBadges = try c.decodeIfPresent(Bool.self, forKey: .showDockSpeedBadges) ?? defaults.showDockSpeedBadges
        geoipDatabasePath = try c.decodeIfPresent(String.self, forKey: .geoipDatabasePath) ?? defaults.geoipDatabasePath
        globalDownloadLimitKbps = try c.decodeIfPresent(Int.self, forKey: .globalDownloadLimitKbps)
        globalUploadLimitKbps = try c.decodeIfPresent(Int.self, forKey: .globalUploadLimitKbps)
        defaultPeerLimit = try c.decodeIfPresent(Int.self, forKey: .defaultPeerLimit) ?? defaults.defaultPeerLimit
        concurrentInitLimit = try c.decodeIfPresent(Int.self, forKey: .concurrentInitLimit) ?? defaults.concurrentInitLimit
        connectTimeoutSeconds = try c.decodeIfPresent(Int.self, forKey: .connectTimeoutSeconds) ?? defaults.connectTimeoutSeconds
        maxRequestWindow = try c.decodeIfPresent(Int.self, forKey: .maxRequestWindow) ?? defaults.maxRequestWindow
        useFixedListenPort = try c.decodeIfPresent(Bool.self, forKey: .useFixedListenPort) ?? defaults.useFixedListenPort
        listenPort = try c.decodeIfPresent(Int.self, forKey: .listenPort) ?? defaults.listenPort
        enableUtp = try c.decodeIfPresent(Bool.self, forKey: .enableUtp) ?? defaults.enableUtp
        enableUpnp = try c.decodeIfPresent(Bool.self, forKey: .enableUpnp) ?? defaults.enableUpnp
        ipv4Only = try c.decodeIfPresent(Bool.self, forKey: .ipv4Only) ?? defaults.ipv4Only
        proxyURL = try c.decodeIfPresent(String.self, forKey: .proxyURL) ?? defaults.proxyURL
        enableDht = try c.decodeIfPresent(Bool.self, forKey: .enableDht) ?? defaults.enableDht
        enableLsd = try c.decodeIfPresent(Bool.self, forKey: .enableLsd) ?? defaults.enableLsd
        enableTrackers = try c.decodeIfPresent(Bool.self, forKey: .enableTrackers) ?? defaults.enableTrackers
        defaultTrackersText = try c.decodeIfPresent(String.self, forKey: .defaultTrackersText) ?? defaults.defaultTrackersText
        trackerListURL = try c.decodeIfPresent(String.self, forKey: .trackerListURL) ?? defaults.trackerListURL
        blocklistURL = try c.decodeIfPresent(String.self, forKey: .blocklistURL) ?? defaults.blocklistURL
    }

    public static func defaultDownloadDirectory() -> URL {
        let fm = FileManager.default
        let downloadsDir = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true)
        return downloadsDir.appendingPathComponent("Ripple", isDirectory: true)
    }

    public static func defaultStateDirectory() -> URL {
        let fm = FileManager.default
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport.appendingPathComponent("com.ripple.app", isDirectory: true)
    }

    public static func load(from defaults: UserDefaults = .standard) -> RippleSettings {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(RippleSettings.self, from: data) else {
            return RippleSettings()
        }
        return decoded
    }

    public func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }

    public func parsedDefaultTrackers() -> [String] {
        defaultTrackersText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    public var effectiveTrackerListURL: URL? {
        let trimmed = trackerListURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty else {
            return nil
        }
        return url
    }

    public var effectiveDownloadLimitBps: UInt64? {
        guard let kbps = globalDownloadLimitKbps, kbps > 0 else { return nil }
        return UInt64(kbps) * 1024
    }

    public var effectiveUploadLimitBps: UInt64? {
        guard let kbps = globalUploadLimitKbps, kbps > 0 else { return nil }
        return UInt64(kbps) * 1024
    }

    public var effectiveDownloadURL: URL {
        let trimmed = downloadDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return Self.defaultDownloadDirectory()
        }
        return URL(fileURLWithPath: trimmed, isDirectory: true)
    }

    public var effectiveGeoIPDatabasePath: String? {
        let expanded = MMDBReader.expandPath(geoipDatabasePath)
        return expanded.isEmpty ? nil : expanded
    }

    public func makeEngineConfig(stateDirectory: URL = Self.defaultStateDirectory()) -> EngineConfig {
        let clampedPort = min(max(listenPort, 1), 65535)
        let trimmedProxy = proxyURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedBlocklist = blocklistURL.trimmingCharacters(in: .whitespacesAndNewlines)

        return EngineConfig(
            downloadDir: effectiveDownloadURL.path,
            stateDir: stateDirectory.path,
            enableDht: enableDht,
            enableUtp: enableUtp,
            enableUpnp: enableUpnp,
            listenPort: useFixedListenPort ? UInt16(clampedPort) : nil,
            enableLsd: enableLsd,
            enableTrackers: enableTrackers,
            ipv4Only: ipv4Only,
            proxyUrl: trimmedProxy.isEmpty ? nil : trimmedProxy,
            peerLimit: defaultPeerLimit > 0 ? UInt32(defaultPeerLimit) : nil,
            concurrentInitLimit: concurrentInitLimit > 0 ? UInt32(concurrentInitLimit) : nil,
            connectTimeoutSecs: connectTimeoutSeconds > 0 ? UInt64(connectTimeoutSeconds) : nil,
            maxRequestWindow: maxRequestWindow > 0 ? UInt32(maxRequestWindow) : nil,
            downloadLimitBps: effectiveDownloadLimitBps,
            uploadLimitBps: effectiveUploadLimitBps,
            defaultTrackers: parsedDefaultTrackers(),
            blocklistUrl: trimmedBlocklist.isEmpty ? nil : trimmedBlocklist,
            enableFastresume: enableFastresume
        )
    }

    public func requiresEngineRestart(comparedTo other: RippleSettings) -> Bool {
        effectiveDownloadURL.path != other.effectiveDownloadURL.path
            || enableFastresume != other.enableFastresume
            || defaultPeerLimit != other.defaultPeerLimit
            || concurrentInitLimit != other.concurrentInitLimit
            || connectTimeoutSeconds != other.connectTimeoutSeconds
            || maxRequestWindow != other.maxRequestWindow
            || useFixedListenPort != other.useFixedListenPort
            || (useFixedListenPort && listenPort != other.listenPort)
            || enableUtp != other.enableUtp
            || enableUpnp != other.enableUpnp
            || ipv4Only != other.ipv4Only
            || proxyURL.trimmingCharacters(in: .whitespacesAndNewlines)
                != other.proxyURL.trimmingCharacters(in: .whitespacesAndNewlines)
            || enableDht != other.enableDht
            || enableLsd != other.enableLsd
            || enableTrackers != other.enableTrackers
            || parsedDefaultTrackers() != other.parsedDefaultTrackers()
            || blocklistURL.trimmingCharacters(in: .whitespacesAndNewlines)
                != other.blocklistURL.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
