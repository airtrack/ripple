import AppKit
import RippleCore
import SwiftUI

struct InspectorTrackersTab: View {
    let detail: TorrentDetail
    let isDhtEnabled: Bool
    let isTrackersEnabled: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text(RippleL10n.format("%lld Trackers", Int64(detail.trackers.count)))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 6)
                Text(discoverySummaryText)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)

            Divider().opacity(0.4)

            if detail.trackers.isEmpty {
                InspectorEmptyStateView(
                    title: "No Embedded Trackers",
                    systemImage: "antenna.radiowaves.left.and.right",
                    description: isDhtEnabled
                        ? RippleL10n.string("This task relies on DHT, PEX, and Local Service Discovery for peers.")
                        : RippleL10n.string(
                            "This task has no embedded trackers and DHT is disabled. Enable DHT in Settings or add trackers."
                        )
                )
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(detail.trackers) { tracker in
                            trackerCard(tracker: tracker)
                        }
                    }
                    .padding(12)
                }
            }
        }
    }

    private func trackerCard(tracker: TrackerInfo) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(tracker.scheme.uppercased())
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(.quaternary, in: Capsule())

                Text(trackerStatusLabel(tracker.status))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(trackerStatusColor(tracker.status))
                    .lineLimit(1)

                Spacer(minLength: 4)

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(tracker.url, forType: .string)
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.caption2)
                }
                .buttonStyle(.borderless)
                .help("Copy Tracker URL")
            }

            Text(tracker.url)
                .font(.caption.monospaced())
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .lineLimit(2)
                .truncationMode(.middle)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var discoverySummaryText: String {
        switch (isDhtEnabled, isTrackersEnabled) {
        case (true, true): return RippleL10n.string("DHT & PEX Enabled")
        case (false, true): return RippleL10n.string("DHT Disabled · PEX Only")
        case (true, false): return RippleL10n.string("Trackers Disabled · DHT/PEX Only")
        case (false, false): return RippleL10n.string("DHT & Trackers Disabled")
        }
    }

    private func trackerStatusLabel(_ raw: String) -> String {
        switch raw {
        case "active": return RippleL10n.string("Active")
        case "initializing": return RippleL10n.string("Preparing")
        case "paused": return RippleL10n.string("Paused")
        case "disabled": return RippleL10n.string("Disabled")
        case "error": return RippleL10n.string("Error")
        default: return raw
        }
    }

    private func trackerStatusColor(_ raw: String) -> Color {
        switch raw {
        case "active": return .green
        case "initializing": return .orange
        case "disabled": return .secondary
        case "error": return .red
        default: return .secondary
        }
    }
}
