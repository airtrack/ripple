import RippleCore
import SwiftUI

struct InspectorView: View {
    @Bindable var store: TorrentStore

    var body: some View {
        // Isolate inner tab intrinsic widths from the split view so all inspector tabs
        // share the exact unified minimum width configured by `.inspectorColumnWidth`.
        GeometryReader { proxy in
            Group {
                if let summary = store.selectedSummary {
                    VStack(spacing: 0) {
                        inspectorHeader(summary: summary)

                        if store.selectedTorrentIDs.count > 1 {
                            Text(
                                RippleL10n.format(
                                    "%lld tasks selected · Showing first item",
                                    Int64(store.selectedTorrentIDs.count)
                                )
                            )
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 5)
                            .background(.quaternary.opacity(0.45))
                        }

                        InspectorTabBar(selection: $store.inspectorTab)
                            .padding(.horizontal, 14)
                            .padding(.top, 6)
                            .padding(.bottom, 10)

                        Divider()
                            .opacity(0.4)

                        if let detail = store.selectedDetail, detail.summary.id == summary.id {
                            tabContent(detail: detail)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        } else {
                            ProgressView("Loading details…")
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                } else {
                    InspectorSessionOverview(store: store)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
        }
    }

    private func inspectorHeader(summary: TorrentSummary) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: summary.contentSymbolName)
                .font(.title3)
                .foregroundStyle(Color.accentColor)
                .frame(width: 32, height: 32)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(summary.name)
                    .font(.headline)
                    .lineLimit(2)

                Text(
                    "\(summary.statusLabel) · \(RippleFormatters.percentageText(progress: summary.progressBytes, total: summary.totalBytes))"
                )
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                store.presentExportTorrentPanel(for: summary)
            } label: {
                Image(systemName: "square.and.arrow.up")
                    .font(.callout)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(RippleL10n.string("Export .torrent…"))
            .help("Export .torrent…")
        }
        .frame(minHeight: 38, alignment: .center)
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 6)
    }

    @ViewBuilder
    private func tabContent(detail: TorrentDetail) -> some View {
        switch store.inspectorTab {
        case .overview:
            InspectorOverviewTab(
                detail: detail,
                speedHistory: store.currentSpeedHistory,
                onCopyHash: { store.copyInfoHash(detail.summary) },
                onOpenFinder: { store.openInFinder(detail.summary) }
            )
        case .files:
            InspectorFilesTab(
                detail: detail,
                onToggleFiles: { fileIndices, included in
                    store.setFilesIncluded(
                        torrentID: detail.summary.id,
                        fileIndices: fileIndices,
                        included: included
                    )
                },
                onSelectAll: { included in
                    store.setAllFilesIncluded(torrentID: detail.summary.id, included: included)
                }
            )
        case .peers:
            InspectorPeersTab(
                detail: detail,
                peerRows: store.peerRows
            )
        case .trackers:
            InspectorTrackersTab(
                detail: detail,
                isDhtEnabled: store.settings.enableDht,
                isTrackersEnabled: store.settings.enableTrackers
            )
        }
    }
}

private struct InspectorSessionOverview: View {
    @Bindable var store: TorrentStore
    @State private var diskSpace: DiskSpaceInfo?

    var body: some View {
        VStack(spacing: 0) {
            sessionHeader

            Divider()
                .opacity(0.4)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    globalRateSection
                    storageAndQueueSection
                    engineAndNetworkSection
                }
                .padding(14)
            }
        }
        .task(id: store.defaultDownloadDirectory.path) {
            await monitorDiskSpace()
        }
        .onChange(of: store.torrents.count) { _, _ in
            refreshDiskSpace()
        }
    }

    private var sessionHeader: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "water.waves")
                .font(.title3)
                .foregroundStyle(Color.accentColor)
                .frame(width: 32, height: 32)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text("Session Overview")
                    .font(.headline)
                    .lineLimit(1)

                Text(headerSubtitle)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()
        }
        .frame(minHeight: 38, alignment: .center)
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    private var headerSubtitle: String {
        let total = store.torrents.count
        let active = store.activeTransferCount
        if total == 0 {
            return RippleL10n.string("Ready")
        }
        return "\(RippleL10n.format("%lld tasks", Int64(total))) · \(RippleL10n.format("%lld active", Int64(active)))"
    }

    private var globalRateSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Global Transfer Rate")
                .font(.subheadline.weight(.semibold))

            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.down")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.blue)
                            Text("Download")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Text(RippleFormatters.speed(store.overview.downloadSpeedBps))
                            .font(.callout.weight(.semibold).monospacedDigit())
                            .lineLimit(1)
                        Text(rateLimitLabel(store.overview.downloadLimitBps))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Divider()
                        .frame(height: 36)
                        .opacity(0.4)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.green)
                            Text("Upload")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Text(RippleFormatters.speed(store.overview.uploadSpeedBps))
                            .font(.callout.weight(.semibold).monospacedDigit())
                            .lineLimit(1)
                        Text(rateLimitLabel(store.overview.uploadLimitBps))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                if store.sessionSpeedHistory.count >= 2 {
                    TransferSpeedChartView(samples: store.sessionSpeedHistory, height: 106)
                } else {
                    Text("Sampling speed curve…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 76)
                }
            }
            .padding(12)
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private var storageAndQueueSection: some View {
        let totalSize = store.torrents.reduce(UInt64(0)) { $0 + $1.totalBytes }
        let totalDone = store.torrents.reduce(UInt64(0)) { $0 + $1.progressBytes }
        let totalUploaded = store.torrents.reduce(UInt64(0)) { $0 + $1.uploadedBytes }
        let segments = statusDistributionSegments
        let abbreviatedPath = (store.defaultDownloadDirectory.path as NSString).abbreviatingWithTildeInPath

        return VStack(alignment: .leading, spacing: 8) {
            Text("Storage & Queue")
                .font(.subheadline.weight(.semibold))

            VStack(alignment: .leading, spacing: 10) {
                if let diskSpace {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Disk Free Space")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(RippleFormatters.bytes(diskSpace.availableBytes))
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(diskTintColor(for: diskSpace))
                        }

                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(.quaternary)
                                Capsule()
                                    .fill(diskTintColor(for: diskSpace).opacity(0.85))
                                    .frame(width: max(geo.size.width * diskSpace.usedFraction, 3))
                            }
                        }
                        .frame(height: 5)

                        Text(
                            RippleL10n.format(
                                "Used %@ / %@",
                                RippleFormatters.bytes(diskSpace.usedBytes),
                                RippleFormatters.bytes(diskSpace.totalBytes)
                            )
                        )
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                    }
                }

                HStack(spacing: 6) {
                    Image(systemName: "folder")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(abbreviatedPath)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 4)
                    Button {
                        store.openDownloadDirectoryInFinder()
                    } label: {
                        Image(systemName: "arrow.up.right.square")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help("Open in Finder")
                }

                Divider()
                    .opacity(0.35)

                VStack(spacing: 7) {
                    detailRow(
                        RippleL10n.string("Queue Progress"),
                        totalSize > 0
                            ? "\(RippleFormatters.bytes(totalDone)) / \(RippleFormatters.bytes(totalSize)) (\(RippleFormatters.percentageText(progress: totalDone, total: totalSize)))"
                            : RippleL10n.string("No tasks")
                    )

                    detailRow(
                        RippleL10n.string("Overall Share Ratio"),
                        RippleFormatters.ratio(uploaded: totalUploaded, downloaded: totalDone)
                    )
                }

                if !segments.isEmpty {
                    let totalCount = Double(store.torrents.count)
                    GeometryReader { geo in
                        HStack(spacing: 2) {
                            ForEach(segments) { segment in
                                Capsule()
                                    .fill(segment.color)
                                    .frame(
                                        width: max(
                                            (geo.size.width - CGFloat(max(segments.count - 1, 0) * 2))
                                                * (Double(segment.count) / totalCount),
                                            4
                                        )
                                    )
                            }
                        }
                    }
                    .frame(height: 6)

                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 96), alignment: .leading)],
                        alignment: .leading,
                        spacing: 6
                    ) {
                        ForEach(segments) { segment in
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(segment.color)
                                    .frame(width: 6, height: 6)
                                Text("\(segment.label) \(segment.count)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
            }
            .padding(12)
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private var engineAndNetworkSection: some View {
        let portValue = store.settings.useFixedListenPort
            ? "\(store.settings.listenPort)"
            : RippleL10n.string("Auto")
        let ratioLimitValue: String = {
            if let limit = store.settings.seedRatioLimit, limit > 0 {
                return String(format: "%.2fx", limit)
            }
            return RippleL10n.string("Unlimited")
        }()
        let sleepGuardValue: String = {
            if store.isPreventingSleep {
                return RippleL10n.string("Preventing Sleep")
            }
            if store.settings.preventSleepWhileActive {
                return RippleL10n.string("Standby")
            }
            return RippleL10n.string("Off")
        }()
        let uptimeValue = store.overview.uptimeSeconds == 0
            ? "0s"
            : RippleFormatters.duration(store.overview.uptimeSeconds)
        let hasProxy = !store.settings.proxyURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return VStack(alignment: .leading, spacing: 8) {
            Text("Engine & Network")
                .font(.subheadline.weight(.semibold))

            VStack(alignment: .leading, spacing: 10) {
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 8),
                        GridItem(.flexible(), spacing: 8),
                    ],
                    spacing: 8
                ) {
                    protocolChip(name: "DHT", enabled: store.settings.enableDht)
                    protocolChip(name: "Trackers", enabled: store.settings.enableTrackers)
                    protocolChip(name: "uTP", enabled: store.settings.enableUtp)
                    protocolChip(name: "UPnP", enabled: store.settings.enableUpnp)
                }

                Divider()
                    .opacity(0.35)

                VStack(spacing: 7) {
                    detailRow(RippleL10n.string("Listen Port"), portValue)
                    detailRow(RippleL10n.string("Active Peers"), "\(store.overview.activePeers)")
                    detailRow(RippleL10n.string("Seed Ratio Limit"), ratioLimitValue)
                    detailRow(
                        RippleL10n.string("Sleep Guard"),
                        sleepGuardValue,
                        valueColor: store.isPreventingSleep ? .green : .primary
                    )
                    if hasProxy {
                        detailRow(RippleL10n.string("Outbound Proxy"), RippleL10n.string("SOCKS5 Enabled"))
                    }
                    detailRow(RippleL10n.string("Session Uptime"), uptimeValue)
                }
            }
            .padding(12)
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func protocolChip(name: String, enabled: Bool) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(enabled ? Color.green : Color.secondary.opacity(0.45))
                .frame(width: 7, height: 7)
            Text(name)
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
            Spacer(minLength: 2)
            Text(enabled ? RippleL10n.string("On") : RippleL10n.string("Off"))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(.background.opacity(0.45), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func detailRow(_ label: String, _ value: String, valueColor: Color = .primary) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 88, alignment: .leading)
            Text(value)
                .font(.caption.monospacedDigit())
                .foregroundStyle(valueColor)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
    }

    private func rateLimitLabel(_ limitBps: UInt64?) -> String {
        if let limitBps, limitBps > 0 {
            return RippleL10n.format("Limit %@", RippleFormatters.speed(limitBps))
        }
        return RippleL10n.string("Unlimited")
    }

    private func diskTintColor(for info: DiskSpaceInfo) -> Color {
        let gib: UInt64 = 1024 * 1024 * 1024
        if info.availableBytes < 5 * gib {
            return .red
        }
        if info.availableBytes < 20 * gib {
            return .orange
        }
        return Color.accentColor
    }

    private var statusDistributionSegments: [QueueStatusSegment] {
        var downloading = 0
        var seeding = 0
        var completed = 0
        var paused = 0
        var errored = 0

        for torrent in store.torrents {
            switch torrent.status {
            case .downloading, .initializing:
                downloading += 1
            case .seeding:
                seeding += 1
            case .paused:
                if torrent.finished {
                    completed += 1
                } else {
                    paused += 1
                }
            case .error:
                errored += 1
            }
        }

        let raw: [QueueStatusSegment] = [
            QueueStatusSegment(
                id: "downloading",
                label: RippleL10n.string("Downloading"),
                count: downloading,
                color: Color.accentColor
            ),
            QueueStatusSegment(
                id: "seeding",
                label: RippleL10n.string("Seeding"),
                count: seeding,
                color: .green
            ),
            QueueStatusSegment(
                id: "completed",
                label: RippleL10n.string("Completed"),
                count: completed,
                color: .teal
            ),
            QueueStatusSegment(
                id: "paused",
                label: RippleL10n.string("Paused"),
                count: paused,
                color: .secondary
            ),
            QueueStatusSegment(
                id: "error",
                label: RippleL10n.string("Error"),
                count: errored,
                color: .red
            ),
        ]
        return raw.filter { $0.count > 0 }
    }

    private func refreshDiskSpace() {
        diskSpace = RippleFormatters.diskSpace(at: store.defaultDownloadDirectory)
    }

    private func monitorDiskSpace() async {
        while !Task.isCancelled {
            refreshDiskSpace()
            try? await Task.sleep(for: .seconds(10))
        }
    }
}

private struct QueueStatusSegment: Identifiable {
    let id: String
    let label: String
    let count: Int
    let color: Color
}

/// Fluid segmented tab control that scales smoothly down to 300pt without the fixed
/// minimum-width overflow of AppKit's NSSegmentedControl.
private struct InspectorTabBar: View {
    @Binding var selection: InspectorTab
    @Namespace private var activePillNamespace

    var body: some View {
        HStack(spacing: 2) {
            ForEach(InspectorTab.allCases) { tab in
                let isSelected = selection == tab
                Button {
                    withAnimation(.snappy(duration: 0.18)) {
                        selection = tab
                    }
                } label: {
                    Text(tab.title)
                        .font(.caption.weight(isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? .primary : .secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .padding(.horizontal, 4)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(.background)
                                    .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
                                    .matchedGeometryEffect(id: "activeInspectorTab", in: activePillNamespace)
                            }
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

/// Lightweight, fluid empty-state view that wraps cleanly at any inspector width.
struct InspectorEmptyStateView: View {
    let title: LocalizedStringKey
    let systemImage: String
    let description: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 26))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .multilineTextAlignment(.center)
            Text(description)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
