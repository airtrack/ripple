import RippleCore
import SwiftUI

struct InspectorPeersTab: View {
    let detail: TorrentDetail
    let peerRows: [PeerDisplayRow]

    var body: some View {
        VStack(spacing: 0) {
            PeerChipFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                statChip(RippleL10n.string("Live"), value: "\(detail.summary.connectedPeers)")
                statChip(RippleL10n.string("Seeders"), value: "\(detail.summary.seeders)")
                statChip(RippleL10n.string("Connecting"), value: "\(detail.connectingPeers)")
                statChip(RippleL10n.string("Queued"), value: "\(detail.queuedPeers)")
                statChip(RippleL10n.string("Seen"), value: "\(detail.seenPeers)")
                statChip("TCP", value: "\(detail.liveTcpPeers)")
                statChip("uTP", value: "\(detail.liveUtpPeers)")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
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

    @ViewBuilder
    private func peerCard(row: PeerDisplayRow) -> some View {
        switch row.peer.state {
        case "connecting":
            connectingPeerCard(row: row)
        default:
            livePeerCard(row: row)
        }
    }

    private func livePeerCard(row: PeerDisplayRow) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if let region = row.region {
                    PeerRegionIconView(region: region)
                }

                Text(row.peer.address)
                    .font(.caption.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 4)

                stateBadge(RippleL10n.string("Live"), color: .green)

                stateBadge(
                    protocolLabel(row.peer.`protocol`),
                    color: protocolColor(row.peer.`protocol`)
                )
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

                Spacer(minLength: 0)
            }
            .font(.caption2.monospacedDigit())
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func connectingPeerCard(row: PeerDisplayRow) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if let region = row.region {
                    PeerRegionIconView(region: region)
                }

                Text(row.peer.address)
                    .font(.caption.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 4)

                stateBadge(RippleL10n.string("Connecting"), color: .orange)
            }

            Text(RippleL10n.string("Establishing connection…"))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func stateBadge(_ title: String, color: Color) -> some View {
        Text(title)
            .font(.caption2.weight(.medium))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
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
        .fixedSize(horizontal: true, vertical: false)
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

private struct PeerRegionIconView: View {
    let region: PeerRegion

    var body: some View {
        Group {
            switch region.presentation {
            case .flagEmoji(let emoji):
                Text(emoji)
                    .font(.system(size: 13))
                    .frame(minWidth: 16, alignment: .center)
            case .codeBadge(let code):
                Text(code)
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(.quaternary.opacity(0.85), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            case .symbol(let name):
                Image(systemName: name)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 16, alignment: .center)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityLabel(region.localizedLabel())
        .help(region.localizedLabel())
    }
}

private struct PeerChipFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 6
    var verticalSpacing: CGFloat = 6

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                usedWidth = max(usedWidth, x - horizontalSpacing)
                x = 0
                y += rowHeight + verticalSpacing
                rowHeight = 0
            }
            x += size.width + horizontalSpacing
            rowHeight = max(rowHeight, size.height)
        }
        if x > 0 {
            usedWidth = max(usedWidth, x - horizontalSpacing)
        }
        return CGSize(width: min(usedWidth, maxWidth), height: y + rowHeight)
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + verticalSpacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + horizontalSpacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
