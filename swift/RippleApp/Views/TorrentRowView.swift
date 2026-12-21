import RippleCore
import SwiftUI

struct TorrentRowView: View {
    let torrent: TorrentSummary
    let batchCount: Int
    let onTogglePauseResume: () -> Void
    let onBatchResume: () -> Void
    let onBatchPause: () -> Void
    let onOpenInFinder: () -> Void
    let onExportTorrent: () -> Void
    let onCopyMagnet: () -> Void
    let onCopyHash: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(statusColor.opacity(0.14))
                    .frame(width: 40, height: 40)

                Image(systemName: torrent.contentSymbolName)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(statusColor)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(torrent.name)
                        .font(.body.weight(.medium))
                        .lineLimit(1)

                    Spacer(minLength: 8)

                    Text(torrent.statusLabel)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(statusColor.opacity(0.14), in: Capsule())
                        .foregroundStyle(statusColor)
                }

                ProgressView(value: torrent.progressFraction)
                    .progressViewStyle(.linear)
                    .tint(statusColor)
                    .controlSize(.small)

                HStack(spacing: 10) {
                    Text(
                        "\(RippleFormatters.bytes(torrent.progressBytes)) / \(RippleFormatters.bytes(torrent.totalBytes)) (\(RippleFormatters.percentageText(progress: torrent.progressBytes, total: torrent.totalBytes)))"
                    )

                    Spacer(minLength: 8)

                    if torrent.downloadSpeedBps > 0 {
                        Label(
                            RippleFormatters.speed(torrent.downloadSpeedBps),
                            systemImage: "arrow.down"
                        )
                        .foregroundStyle(.primary)
                    }

                    if torrent.uploadSpeedBps > 0 {
                        Label(
                            RippleFormatters.speed(torrent.uploadSpeedBps),
                            systemImage: "arrow.up"
                        )
                    }

                    if let eta = torrent.etaSeconds, torrent.status == .downloading {
                        Label(RippleFormatters.duration(eta), systemImage: "clock")
                    }

                    Label("\(torrent.connectedPeers)", systemImage: "person.2")
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }

            Button(action: onTogglePauseResume) {
                Image(systemName: isPausedOrErrored ? "play.circle.fill" : "pause.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help(isPausedOrErrored ? RippleL10n.string("Resume Task") : RippleL10n.string("Pause Task"))
        }
        .padding(.vertical, 4)
        .contextMenu {
            if batchCount > 1 {
                let count = Int64(batchCount)
                Button(
                    RippleL10n.format("Resume %lld Selected Tasks", count),
                    systemImage: "play.fill",
                    action: onBatchResume
                )
                Button(
                    RippleL10n.format("Pause %lld Selected Tasks", count),
                    systemImage: "pause.fill",
                    action: onBatchPause
                )
                Divider()
                Button(
                    RippleL10n.format("Remove %lld Selected Tasks…", count),
                    systemImage: "trash",
                    role: .destructive,
                    action: onDelete
                )
            } else {
                Button(
                    isPausedOrErrored ? RippleL10n.string("Resume Download") : RippleL10n.string("Pause Download"),
                    systemImage: isPausedOrErrored ? "play.fill" : "pause.fill",
                    action: onTogglePauseResume
                )
                Button("Show in Finder", systemImage: "folder", action: onOpenInFinder)
                Button("Export .torrent…", systemImage: "square.and.arrow.up", action: onExportTorrent)
                Divider()
                Button("Copy Magnet Link", systemImage: "link", action: onCopyMagnet)
                Button("Copy InfoHash", systemImage: "number", action: onCopyHash)
                Divider()
                Button("Remove Task…", systemImage: "trash", role: .destructive, action: onDelete)
            }
        }
    }

    private var isPausedOrErrored: Bool {
        torrent.status == .paused || torrent.status == .error
    }

    private var statusColor: Color {
        switch torrent.status {
        case .initializing:
            return .orange
        case .downloading:
            return .accentColor
        case .seeding:
            return .green
        case .paused:
            return torrent.finished ? .green : .secondary
        case .error:
            return .red
        }
    }
}
