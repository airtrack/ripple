import Charts
import RippleCore
import SwiftUI

struct InspectorOverviewTab: View {
    let detail: TorrentDetail
    let speedHistory: [SpeedSample]
    let onCopyHash: () -> Void
    let onOpenFinder: () -> Void

    @State private var hoveredOverviewTile: PieceTile?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let err = detail.summary.errorMessage, !err.isEmpty {
                    Label(err, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                speedChartSection
                pieceMapSection
                metadataSection
            }
            .padding(14)
        }
        .onChange(of: detail.summary.id) { _, _ in
            hoveredOverviewTile = nil
        }
    }

    private var speedChartSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Live Transfer Rate")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                HStack(spacing: 8) {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.down")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.blue)
                        Text(RippleFormatters.speed(detail.summary.downloadSpeedBps))
                    }
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.up")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.green)
                        Text(RippleFormatters.speed(detail.summary.uploadSpeedBps))
                    }
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.82)
            }

            if speedHistory.count >= 2 {
                TransferSpeedChartView(samples: speedHistory, height: 110)
                    .padding(10)
                    .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                Text("Sampling speed curve…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 80)
                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }

    private var pieceMapSection: some View {
        let bitmap = detail.pieceBitmap
        let hasBitmap = !bitmap.isEmpty
        let hasFallback = !detail.pieceBuckets.isEmpty

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Piece Map")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if hasBitmap {
                    if bitmap.hasSkippedPieces {
                        let selectedTotal = bitmap.selectedCount(in: bitmap.fullRange)
                        let selectedDone = bitmap.completedSelectedCount(in: bitmap.fullRange)
                        let skippedTotal = bitmap.skippedCount(in: bitmap.fullRange)
                        Text(
                            RippleL10n.format(
                                "Selected %lld / %lld · Skipped %lld",
                                Int64(selectedDone),
                                Int64(selectedTotal),
                                Int64(skippedTotal)
                            )
                        )
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    } else {
                        let done = bitmap.completedCount(in: bitmap.fullRange)
                        Text(
                            RippleL10n.format(
                                "Completed %lld / %lld pieces",
                                Int64(done),
                                Int64(detail.summary.totalPieces)
                            )
                        )
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                    }
                } else {
                    Text(RippleL10n.format("%lld Pieces", Int64(detail.summary.totalPieces)))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            if !hasBitmap && !hasFallback {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(.quaternary.opacity(0.5))
                    .frame(height: 24)
                    .overlay {
                        Text("Waiting for piece data")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    PieceTileGridView(
                        source: hasBitmap
                            ? .bitmap(bitmap, bitmap.fullRange)
                            : .fallbackBuckets(detail.pieceBuckets),
                        maxRows: 7,
                        tileSize: 8.0,
                        gap: 2.5,
                        onHoverTile: { tile in
                            hoveredOverviewTile = tile
                        }
                    )

                    if let hoveredOverviewTile {
                        PieceTileHoverBadge(tile: hoveredOverviewTile)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        HStack {
                            Spacer(minLength: 0)
                            PieceTileLegendView(showSkipped: hasBitmap && bitmap.hasSkippedPieces)
                        }
                    }
                }
                .padding(10)
                .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }

    private var metadataSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Task Details")
                .font(.subheadline.weight(.semibold))

            VStack(spacing: 8) {
                detailRow(
                    RippleL10n.string("Downloaded"),
                    "\(RippleFormatters.bytes(detail.summary.progressBytes)) / \(RippleFormatters.bytes(detail.summary.totalBytes))"
                )
                detailRow(RippleL10n.string("Uploaded"), RippleFormatters.bytes(detail.summary.uploadedBytes))
                detailRow(
                    RippleL10n.string("Share Ratio"),
                    RippleFormatters.ratio(
                        uploaded: detail.summary.uploadedBytes,
                        downloaded: detail.summary.progressBytes
                    )
                )
                detailRow(RippleL10n.string("ETA"), RippleFormatters.duration(detail.summary.etaSeconds))
                detailRow(
                    RippleL10n.string("Peers Summary"),
                    RippleL10n.format(
                        "Live %lld (TCP %lld · uTP %lld) / Seen %lld",
                        Int64(detail.summary.connectedPeers),
                        Int64(detail.liveTcpPeers),
                        Int64(detail.liveUtpPeers),
                        Int64(detail.seenPeers)
                    )
                )

                if let avgMs = detail.averagePieceDownloadMs {
                    detailRow(RippleL10n.string("Avg. Piece Time"), "\(avgMs) ms")
                }

                HStack(alignment: .top, spacing: 8) {
                    Text("InfoHash")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 84, alignment: .leading)
                    Text(detail.summary.infoHash)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .lineLimit(2)
                        .truncationMode(.middle)
                    Spacer(minLength: 4)
                    Button(action: onCopyHash) {
                        Image(systemName: "doc.on.doc")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .help("Copy InfoHash")
                }

                HStack(alignment: .top, spacing: 8) {
                    Text("Save Path")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 84, alignment: .leading)
                    Text(detail.summary.outputFolder)
                        .font(.caption)
                        .lineLimit(2)
                        .truncationMode(.middle)
                    Spacer(minLength: 4)
                    Button(action: onOpenFinder) {
                        Image(systemName: "arrow.up.right.square")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .help("Open in Finder")
                }
            }
            .padding(12)
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 84, alignment: .leading)
            Text(value)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
    }
}

private enum TransferChartSeries: String, CaseIterable, Identifiable {
    case download
    case upload

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .download:
            return .blue
        case .upload:
            return .green
        }
    }

    var areaOpacity: Double {
        switch self {
        case .download:
            return 0.18
        case .upload:
            return 0.16
        }
    }

    func kilobytesPerSecond(from sample: SpeedSample) -> Double {
        switch self {
        case .download:
            return Double(sample.downloadBps) / 1024.0
        case .upload:
            return Double(sample.uploadBps) / 1024.0
        }
    }

    func localizedLabel() -> String {
        switch self {
        case .download:
            return RippleL10n.string("Download")
        case .upload:
            return RippleL10n.string("Upload")
        }
    }
}

struct TransferSpeedChartView: View {
    let samples: [SpeedSample]
    let height: CGFloat

    var body: some View {
        let timeLabel = RippleL10n.string("Time")
        let peakKB = samples.reduce(0.0) { partial, sample in
            max(partial, Double(max(sample.downloadBps, sample.uploadBps)) / 1024.0)
        }

        Chart {
            ForEach(TransferChartSeries.allCases) { series in
                let seriesLabel = series.localizedLabel()
                ForEach(samples) { sample in
                    AreaMark(
                        x: .value(timeLabel, sample.timestamp),
                        y: .value("Speed", series.kilobytesPerSecond(from: sample)),
                        series: .value("Series", seriesLabel),
                        stacking: .unstacked
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [
                                series.color.opacity(series.areaOpacity),
                                series.color.opacity(0.01),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .interpolationMethod(.monotone)
                }
            }

            ForEach(TransferChartSeries.allCases) { series in
                let seriesLabel = series.localizedLabel()
                ForEach(samples) { sample in
                    LineMark(
                        x: .value(timeLabel, sample.timestamp),
                        y: .value("Speed", series.kilobytesPerSecond(from: sample)),
                        series: .value("Series", seriesLabel)
                    )
                    .foregroundStyle(series.color)
                    .interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: 2))
                }
            }
        }
        .chartXAxis(.hidden)
        .chartYScale(domain: 0 ... max(peakKB * 1.12, 1.0))
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 2]))
                AxisValueLabel {
                    if let kb = value.as(Double.self) {
                        Text(RippleFormatters.speed(UInt64(max(kb, 0) * 1024)))
                            .font(.caption2.monospacedDigit())
                    }
                }
            }
        }
        .frame(height: height)
    }
}
