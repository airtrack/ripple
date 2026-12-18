import RippleCore
import SwiftUI

struct InspectorPeersTab: View {
    let detail: TorrentDetail
    let peerRows: [PeerDisplayRow]

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                statChip(RippleL10n.string("Live"), value: "\(peerRows.count)")
                statChip("TCP", value: "\(detail.liveTcpPeers)")
                statChip("uTP", value: "\(detail.liveUtpPeers)")
                statChip(RippleL10n.string("Seen"), value: "\(detail.seenPeers)")
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)

            Divider().opacity(0.4)

            if peerRows.isEmpty {
                InspectorEmptyStateView(
                    title: "No Active Peers",
                    systemImage: "person.2",
                    description: detail.summary.status == .paused
                        ? RippleL10n.string("This task is currently paused.")
                        : RippleL10n.string("Searching for peers via DHT, Trackers, and Local Discovery…")
                )
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(peerRows) { row in
                            peerCard(row: row)
                        }
                    }
                    .padding(12)
                }
            }
        }
    }

    private func peerCard(row: PeerDisplayRow) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(row.peer.address)
                    .font(.caption.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 4)

                Text(protocolLabel(row.peer.`protocol`))
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(
                        protocolColor(row.peer.`protocol`).opacity(0.15),
                        in: Capsule()
                    )
                    .foregroundStyle(protocolColor(row.peer.`protocol`))
            }

            HStack(spacing: 6) {
                Text(row.peer.clientName)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 4)

                Text(RippleL10n.format("%lld pieces", Int64(row.peer.downloadedPieces)))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            HStack(spacing: 10) {
                Label(
                    row.downloadRateBps > 0
                        ? RippleFormatters.speed(row.downloadRateBps)
                        : RippleFormatters.bytes(row.peer.fetchedBytes),
                    systemImage: "arrow.down"
                )
                .foregroundStyle(row.downloadRateBps > 0 ? Color.accentColor : .secondary)
                .lineLimit(1)

                Label(
                    row.uploadRateBps > 0
                        ? RippleFormatters.speed(row.uploadRateBps)
                        : RippleFormatters.bytes(row.peer.uploadedBytes),
                    systemImage: "arrow.up"
                )
                .foregroundStyle(row.uploadRateBps > 0 ? .green : .secondary)
                .lineLimit(1)

                Spacer(minLength: 4)

                if row.peer.errors > 0 {
                    Text(RippleL10n.format("Err %lld", Int64(row.peer.errors)))
                        .foregroundStyle(.red)
                        .lineLimit(1)
                }
            }
            .font(.caption2.monospacedDigit())
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func statChip(_ title: String, value: String) -> some View {
        HStack(spacing: 3) {
            Text(title)
                .foregroundStyle(.secondary)
            Text(value)
                .fontWeight(.medium)
                .monospacedDigit()
        }
        .font(.caption2)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(.quaternary.opacity(0.6), in: Capsule())
    }

    private func protocolLabel(_ proto: ConnectionProtocol) -> String {
        switch proto {
        case .tcp: return "TCP"
        case .utp: return "uTP"
        case .socks: return "SOCKS"
        case .unknown: return "—"
        }
    }

    private func protocolColor(_ proto: ConnectionProtocol) -> Color {
        switch proto {
        case .tcp: return .blue
        case .utp: return .purple
        case .socks: return .orange
        case .unknown: return .secondary
        }
    }
}
