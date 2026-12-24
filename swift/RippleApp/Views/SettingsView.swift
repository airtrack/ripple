import AppKit
import RippleCore
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Bindable var store: TorrentStore

    @State private var draft: RippleSettings = RippleSettings()
    @State private var hasInitialized = false
    @State private var ratioLimitEnabled = false
    @State private var ratioLimitText = "2.0"
    @State private var downloadLimitEnabled = false
    @State private var downloadLimitKbpsText = "10240"
    @State private var uploadLimitEnabled = false
    @State private var uploadLimitKbpsText = "2048"
    private struct TrackerListTestFeedback: Equatable {
        let message: String
        let isError: Bool
    }

    private struct GeoIPStatusFeedback: Equatable {
        let message: String
        let symbolName: String
        let isValid: Bool
    }

    @State private var statusFeedback: String?
    @State private var saveErrorMessage: String?
    @State private var isTestingTrackerList = false
    @State private var trackerListTestFeedback: TrackerListTestFeedback?
    @State private var geoipValidationStatus: MMDBValidationStatus = .empty

    var body: some View {
        VStack(spacing: 0) {
            TabView {
                generalTab
                    .tabItem {
                        Label("General", systemImage: "gearshape")
                    }

                bandwidthTab
                    .tabItem {
                        Label("Bandwidth & Peers", systemImage: "speedometer")
                    }

                networkTab
                    .tabItem {
                        Label("Network & Proxy", systemImage: "network")
                    }

                discoveryTab
                    .tabItem {
                        Label("Discovery & Filter", systemImage: "antenna.radiowaves.left.and.right")
                    }
            }
            .padding(.top, 12)
            .padding(.horizontal, 18)

            Divider()

            footerBar
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
        }
        .frame(width: 580, height: 530)
        .onAppear {
            if !hasInitialized {
                syncDraftFromStore()
                hasInitialized = true
            }
        }
        .onChange(of: store.settings) { _, _ in
            if !hasChanges {
                syncDraftFromStore()
            }
        }
        .task(id: draft.geoipDatabasePath) {
            let targetPath = draft.geoipDatabasePath
            let trimmed = targetPath.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                geoipValidationStatus = .empty
                return
            }
            let status = await Task.detached(priority: .utility) {
                MMDBReader.validate(atPath: trimmed)
            }.value
            guard !Task.isCancelled, draft.geoipDatabasePath == targetPath else {
                return
            }
            geoipValidationStatus = status
        }
    }

    private var generalTab: some View {
        Form {
            Section("Download Directory") {
                HStack(spacing: 8) {
                    TextField(
                        "Default save folder",
                        text: $draft.downloadDirectoryPath,
                        prompt: Text("Default save folder")
                    )
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.leading)

                    Button("Change…") {
                        chooseDownloadDirectory()
                    }

                    Button {
                        NSWorkspace.shared.open(draft.effectiveDownloadURL)
                    } label: {
                        Image(systemName: "folder")
                    }
                    .help("Open in Finder")
                }

                Text("Changing the default download directory restarts the engine to update global paths.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Defaults & System Integration") {
                Toggle("Start newly added tasks paused by default", isOn: $draft.startPausedByDefault)
                Toggle("Prevent Mac from sleeping during active transfers", isOn: $draft.preventSleepWhileActive)
                Toggle("Send macOS notification when download completes", isOn: $draft.notifyOnDownloadComplete)
                Toggle("Show live upload / download speeds on Dock icon", isOn: $draft.showDockSpeedBadges)
                Toggle("Enable FastResume (skip full hash check on restart)", isOn: $draft.enableFastresume)
            }

            Section("Seeding Management (App-Level)") {
                Toggle("Auto-pause seeding when target share ratio is reached", isOn: $ratioLimitEnabled)
                    .onChange(of: ratioLimitEnabled) { _, enabled in
                        syncRatioToDraft(enabled: enabled, text: ratioLimitText)
                    }

                if ratioLimitEnabled {
                    HStack {
                        Text("Target Share Ratio")
                        Spacer()
                        TextField("e.g. 2.0", text: $ratioLimitText, prompt: Text("e.g. 2.0"))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.leading)
                            .frame(width: 90)
                            .onChange(of: ratioLimitText) { _, newValue in
                                syncRatioToDraft(enabled: ratioLimitEnabled, text: newValue)
                            }
                    }
                }
            }

            Section("Peer GeoIP Database (Optional)") {
                HStack(spacing: 8) {
                    TextField(
                        "/path/to/GeoLite2-Country.mmdb",
                        text: $draft.geoipDatabasePath,
                        prompt: Text("/path/to/GeoLite2-Country.mmdb")
                    )
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.leading)

                    Button("Choose…") {
                        chooseGeoIPDatabaseFile()
                    }

                    if !draft.geoipDatabasePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button {
                            draft.geoipDatabasePath = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .help("Clear")
                    }
                }

                Text("Optional local .mmdb database used to display peer country/region icons. Leave empty or invalid to disable (no engine restart required).")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let feedback = geoipStatusFeedback {
                    HStack(spacing: 5) {
                        Image(systemName: feedback.symbolName)
                            .font(.caption)
                        Text(feedback.message)
                            .font(.caption)
                    }
                    .foregroundStyle(feedback.isValid ? .green : .orange)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var bandwidthTab: some View {
        Form {
            Section("Global Rate Limits (Applied Immediately)") {
                Toggle("Limit global download speed", isOn: $downloadLimitEnabled)
                    .onChange(of: downloadLimitEnabled) { _, enabled in
                        syncDownloadLimitToDraft(enabled: enabled, text: downloadLimitKbpsText)
                    }

                if downloadLimitEnabled {
                    HStack {
                        Text("Max Download Speed (KB/s)")
                        Spacer()
                        TextField("KB/s", text: $downloadLimitKbpsText, prompt: Text("KB/s"))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.leading)
                            .frame(width: 110)
                            .onChange(of: downloadLimitKbpsText) { _, text in
                                syncDownloadLimitToDraft(enabled: downloadLimitEnabled, text: text)
                            }
                    }
                }

                Toggle("Limit global upload speed", isOn: $uploadLimitEnabled)
                    .onChange(of: uploadLimitEnabled) { _, enabled in
                        syncUploadLimitToDraft(enabled: enabled, text: uploadLimitKbpsText)
                    }

                if uploadLimitEnabled {
                    HStack {
                        Text("Max Upload Speed (KB/s)")
                        Spacer()
                        TextField("KB/s", text: $uploadLimitKbpsText, prompt: Text("KB/s"))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.leading)
                            .frame(width: 110)
                            .onChange(of: uploadLimitKbpsText) { _, text in
                                syncUploadLimitToDraft(enabled: uploadLimitEnabled, text: text)
                            }
                    }
                }
            }

            Section("Connections & Concurrency (Requires Engine Restart)") {
                Stepper(
                    RippleL10n.format("Default Max Peers per Task: %lld", Int64(draft.defaultPeerLimit)),
                    value: $draft.defaultPeerLimit,
                    in: 8...512,
                    step: 8
                )

                Stepper(
                    RippleL10n.format("Concurrent Init / Hash Checks: %lld", Int64(draft.concurrentInitLimit)),
                    value: $draft.concurrentInitLimit,
                    in: 1...16
                )

                Stepper(
                    RippleL10n.format("Peer Connect Timeout: %lld s", Int64(draft.connectTimeoutSeconds)),
                    value: $draft.connectTimeoutSeconds,
                    in: 3...60
                )

                Stepper(
                    RippleL10n.format("Max Request Window per Peer: %lld", Int64(draft.maxRequestWindow)),
                    value: $draft.maxRequestWindow,
                    in: 16...512,
                    step: 16
                )
            }
        }
        .formStyle(.grouped)
    }

    private var networkTab: some View {
        Form {
            Section("Listen Port & Transport (Requires Engine Restart)") {
                Toggle("Use fixed listen port", isOn: $draft.useFixedListenPort)

                if draft.useFixedListenPort {
                    HStack {
                        Text("Listen Port (TCP / uTP)")
                        Spacer()
                        TextField(
                            "6881",
                            value: $draft.listenPort,
                            format: .number.grouping(.never),
                            prompt: Text("6881")
                        )
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.leading)
                        .frame(width: 90)
                    }
                }

                Toggle("Enable uTP protocol (BEP-29)", isOn: $draft.enableUtp)
                Toggle("Enable UPnP automatic port forwarding", isOn: $draft.enableUpnp)
                Toggle("IPv4 only", isOn: $draft.ipv4Only)
            }

            Section("SOCKS5 Outbound Proxy (Requires Engine Restart)") {
                TextField(
                    "e.g. socks5://127.0.0.1:1080 or socks5h://user:pass@host:port",
                    text: $draft.proxyURL,
                    prompt: Text("e.g. socks5://127.0.0.1:1080 or socks5h://user:pass@host:port")
                )
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.leading)

                Text("Leave empty for direct connection; supports socks5:// (local DNS) and socks5h:// (proxy DNS).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var discoveryTab: some View {
        Form {
            Section("Peer Discovery (Requires Engine Restart)") {
                Toggle("Enable DHT (Distributed Hash Table)", isOn: $draft.enableDht)
                Toggle("Enable LSD (Local Service Discovery)", isOn: $draft.enableLsd)
                Toggle("Enable Tracker announcements", isOn: $draft.enableTrackers)
            }

            Section("Global Default Trackers (one URL per line)") {
                MultilineTextEditor(
                    text: $draft.defaultTrackersText,
                    fontSize: NSFont.smallSystemFontSize,
                    height: 92
                )
            }

            Section("Tracker List URL (Optional)") {
                HStack(spacing: 8) {
                    TextField(
                        "https://... tracker list URL",
                        text: $draft.trackerListURL,
                        prompt: Text("https://... tracker list URL")
                    )
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.leading)
                        .onChange(of: draft.trackerListURL) { _, _ in
                            trackerListTestFeedback = nil
                        }

                    Button {
                        testTrackerListURL()
                    } label: {
                        if isTestingTrackerList {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Text("Test")
                        }
                    }
                    .disabled(
                        draft.trackerListURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || isTestingTrackerList
                            || trackerListURLValidationError != nil
                    )
                }

                Text("Fetched automatically when adding new tasks; valid tracker URLs are appended to each new task (no engine restart required).")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let trackerListTestFeedback {
                    Text(trackerListTestFeedback.message)
                        .font(.caption)
                        .foregroundStyle(trackerListTestFeedback.isError ? .red : .green)
                }
            }

            Section("IP Blocklist URL (Optional)") {
                TextField(
                    "https://... blocklist URL",
                    text: $draft.blocklistURL,
                    prompt: Text("https://... blocklist URL")
                )
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.leading)

                Text("Note: the engine fetches this blocklist at startup; make sure the URL is reachable.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var footerBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                if let err = validationError ?? saveErrorMessage {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                } else {
                    Text(footerStatusText)
                        .font(.caption)
                        .foregroundStyle(needsRestart ? .orange : .secondary)
                }

                if let statusFeedback, validationError == nil, saveErrorMessage == nil {
                    Text(statusFeedback)
                        .font(.caption2)
                        .foregroundStyle(.green)
                }
            }

            Spacer()

            Button("Reset Defaults") {
                draft = RippleSettings()
                syncLocalInputFields(from: draft)
                statusFeedback = nil
                saveErrorMessage = nil
                trackerListTestFeedback = nil
            }
            .disabled(draft == RippleSettings() && validationError == nil)

            Button("Revert") {
                syncDraftFromStore()
                statusFeedback = nil
                saveErrorMessage = nil
                trackerListTestFeedback = nil
            }
            .disabled(!hasChanges && validationError == nil)

            Button {
                applyDraft()
            } label: {
                if store.isRestartingEngine {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Text(
                        needsRestart
                            ? RippleL10n.string("Save & Restart Engine")
                            : RippleL10n.string("Save & Apply")
                    )
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(!hasChanges || validationError != nil || store.isRestartingEngine)
        }
    }

    private var validationError: String? {
        if ratioLimitEnabled {
            guard let parsed = Double(ratioLimitText.trimmingCharacters(in: .whitespaces)), parsed > 0 else {
                return RippleL10n.string("Target share ratio must be a number greater than 0.")
            }
        }
        if downloadLimitEnabled {
            guard let parsed = Int(downloadLimitKbpsText.trimmingCharacters(in: .whitespaces)), parsed > 0 else {
                return RippleL10n.string("Download limit must be an integer greater than 0 (KB/s).")
            }
        }
        if uploadLimitEnabled {
            guard let parsed = Int(uploadLimitKbpsText.trimmingCharacters(in: .whitespaces)), parsed > 0 else {
                return RippleL10n.string("Upload limit must be an integer greater than 0 (KB/s).")
            }
        }
        if draft.useFixedListenPort && !(1...65535).contains(draft.listenPort) {
            return RippleL10n.string("Listen port must be between 1 and 65535.")
        }
        let proxy = draft.proxyURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !proxy.isEmpty {
            guard let url = URL(string: proxy),
                  let scheme = url.scheme?.lowercased(),
                  (scheme == "socks5" || scheme == "socks5h"),
                  url.host != nil,
                  url.port != nil else {
                return RippleL10n.string("Proxy must be a valid socks5:// or socks5h://host:port URL.")
            }
        }
        if let trackerListError = trackerListURLValidationError {
            return trackerListError
        }
        let blocklist = draft.blocklistURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !blocklist.isEmpty {
            guard let url = URL(string: blocklist),
                  let scheme = url.scheme?.lowercased(),
                  (scheme == "http" || scheme == "https"),
                  url.host != nil else {
                return RippleL10n.string("Blocklist URL must be a valid http:// or https:// URL.")
            }
        }
        for tracker in draft.parsedDefaultTrackers() {
            guard let url = URL(string: tracker), url.scheme != nil, url.host != nil else {
                return RippleL10n.format("Invalid default tracker URL: %@", tracker)
            }
        }
        return nil
    }

    private var trackerListURLValidationError: String? {
        let trackerList = draft.trackerListURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trackerList.isEmpty else { return nil }
        guard let url = URL(string: trackerList),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = url.host,
              !host.isEmpty else {
            return RippleL10n.string("Tracker list URL must be a valid http:// or https:// URL.")
        }
        return nil
    }

    private var hasChanges: Bool {
        draft != store.settings
    }

    private var needsRestart: Bool {
        hasChanges && draft.requiresEngineRestart(comparedTo: store.settings)
    }

    private var footerStatusText: String {
        if store.isRestartingEngine {
            return RippleL10n.string("Restarting BitTorrent engine…")
        }
        if !hasChanges {
            return RippleL10n.string("All settings are up to date")
        }
        if needsRestart {
            return RippleL10n.string("Includes network/port/engine changes — saving will restart the engine")
        }
        return RippleL10n.string("Includes live changes (rate limits / ratio / defaults)")
    }

    private func syncDraftFromStore() {
        draft = store.settings
        syncLocalInputFields(from: store.settings)
    }

    private func syncLocalInputFields(from source: RippleSettings) {
        if let ratio = source.seedRatioLimit, ratio > 0 {
            ratioLimitEnabled = true
            ratioLimitText = String(format: "%.2f", ratio)
        } else {
            ratioLimitEnabled = false
        }

        if let down = source.globalDownloadLimitKbps, down > 0 {
            downloadLimitEnabled = true
            downloadLimitKbpsText = "\(down)"
        } else {
            downloadLimitEnabled = false
        }

        if let up = source.globalUploadLimitKbps, up > 0 {
            uploadLimitEnabled = true
            uploadLimitKbpsText = "\(up)"
        } else {
            uploadLimitEnabled = false
        }
    }

    private func syncRatioToDraft(enabled: Bool, text: String) {
        saveErrorMessage = nil
        guard enabled else {
            draft.seedRatioLimit = nil
            return
        }
        if let parsed = Double(text.trimmingCharacters(in: .whitespaces)), parsed > 0 {
            draft.seedRatioLimit = parsed
        }
    }

    private func syncDownloadLimitToDraft(enabled: Bool, text: String) {
        saveErrorMessage = nil
        guard enabled else {
            draft.globalDownloadLimitKbps = nil
            return
        }
        if let parsed = Int(text.trimmingCharacters(in: .whitespaces)), parsed > 0 {
            draft.globalDownloadLimitKbps = parsed
        }
    }

    private func syncUploadLimitToDraft(enabled: Bool, text: String) {
        saveErrorMessage = nil
        guard enabled else {
            draft.globalUploadLimitKbps = nil
            return
        }
        if let parsed = Int(text.trimmingCharacters(in: .whitespaces)), parsed > 0 {
            draft.globalUploadLimitKbps = parsed
        }
    }

    private var geoipStatusFeedback: GeoIPStatusFeedback? {
        switch geoipValidationStatus {
        case .empty:
            return nil
        case .valid(let metadata):
            let ipLabel = metadata.ipVersion == 6 ? "IPv4 / IPv6" : "IPv4"
            let message = metadata.databaseType.isEmpty
                ? RippleL10n.format("Valid MMDB database (%@)", ipLabel)
                : RippleL10n.format("Valid MMDB: %@ (%@)", metadata.databaseType, ipLabel)
            return GeoIPStatusFeedback(
                message: message,
                symbolName: "checkmark.circle.fill",
                isValid: true
            )
        case .fileNotFound:
            return GeoIPStatusFeedback(
                message: RippleL10n.string("File not found — peer country display will be disabled."),
                symbolName: "exclamationmark.triangle.fill",
                isValid: false
            )
        case .isDirectory:
            return GeoIPStatusFeedback(
                message: RippleL10n.string("Path points to a folder — peer country display will be disabled."),
                symbolName: "exclamationmark.triangle.fill",
                isValid: false
            )
        case .unreadable:
            return GeoIPStatusFeedback(
                message: RippleL10n.string("Unable to read file — peer country display will be disabled."),
                symbolName: "exclamationmark.triangle.fill",
                isValid: false
            )
        case .invalidFormat:
            return GeoIPStatusFeedback(
                message: RippleL10n.string("Invalid MMDB file — peer country display will be disabled."),
                symbolName: "exclamationmark.triangle.fill",
                isValid: false
            )
        }
    }

    private func chooseDownloadDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            draft.downloadDirectoryPath = url.path
        }
    }

    private func chooseGeoIPDatabaseFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if let mmdbType = UTType(filenameExtension: "mmdb") {
            panel.allowedContentTypes = [mmdbType]
        }
        if panel.runModal() == .OK, let url = panel.url {
            draft.geoipDatabasePath = url.path
        }
    }

    private func testTrackerListURL() {
        let targetURL = draft.trackerListURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !targetURL.isEmpty, trackerListURLValidationError == nil else { return }
        isTestingTrackerList = true
        trackerListTestFeedback = nil

        Task {
            defer { isTestingTrackerList = false }
            do {
                let trackers = try await store.testTrackerListURL(targetURL)
                guard draft.trackerListURL.trimmingCharacters(in: .whitespacesAndNewlines) == targetURL else {
                    return
                }
                if trackers.isEmpty {
                    trackerListTestFeedback = TrackerListTestFeedback(
                        message: RippleL10n.string("No valid tracker URLs found in response."),
                        isError: true
                    )
                } else {
                    trackerListTestFeedback = TrackerListTestFeedback(
                        message: RippleL10n.format("Fetched %lld valid trackers", Int64(trackers.count)),
                        isError: false
                    )
                }
            } catch {
                guard draft.trackerListURL.trimmingCharacters(in: .whitespacesAndNewlines) == targetURL else {
                    return
                }
                trackerListTestFeedback = TrackerListTestFeedback(
                    message: RippleL10n.format("Failed to fetch tracker list: %@", error.localizedDescription),
                    isError: true
                )
            }
        }
    }

    private func applyDraft() {
        guard validationError == nil else { return }
        statusFeedback = nil
        saveErrorMessage = nil

        let toApply = draft
        Task {
            let ok = await store.applySettings(toApply)
            if ok {
                syncDraftFromStore()
                statusFeedback = RippleL10n.string("Saved and applied")
            } else {
                saveErrorMessage = store.lastErrorMessage ?? RippleL10n.string("Failed to apply settings")
            }
        }
    }
}
