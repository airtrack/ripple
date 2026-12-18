import RippleCore
import SwiftUI

struct InspectorFilesTab: View {
    let detail: TorrentDetail
    let onToggleFiles: ([UInt32], Bool) -> Void
    let onSelectAll: (Bool) -> Void

    @State private var expandedDirectories: Set<String> = []
    @State private var expandedTileFiles: Set<String> = []
    @State private var initializedTorrentID: UInt32?
    @State private var showPieceTiles: Bool = true

    private var treeRoots: [FileTreeNode] {
        FileTreeBuilder.build(from: detail.files)
    }

    private var pieceBitmap: PieceBitmap {
        detail.pieceBitmap
    }

    var body: some View {
        VStack(spacing: 0) {
            let includedCount = detail.files.filter(\.included).count
            let countSummary = RippleL10n.format(
                "%lld files · %lld selected",
                Int64(detail.files.count),
                Int64(includedCount)
            )
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(countSummary)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)

                    Spacer(minLength: 6)

                    if !pieceBitmap.isEmpty {
                        pieceTileToggleButton
                    }
                }

                if hasDirectories || detail.files.count > 1 {
                    HStack(spacing: 8) {
                        fileSelectionButtons
                        Spacer(minLength: 0)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)

            if showPieceTiles && !pieceBitmap.isEmpty && !detail.files.isEmpty {
                Group {
                    if pieceBitmap.hasSkippedPieces {
                        VStack(alignment: .leading, spacing: 4) {
                            pieceSummaryLabel
                            PieceTileLegendView(showSkipped: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        HStack(spacing: 8) {
                            pieceSummaryLabel
                            Spacer(minLength: 4)
                            PieceTileLegendView(showSkipped: false)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 5)
                .background(.quaternary.opacity(0.25))
            }

            Divider().opacity(0.4)

            if detail.files.isEmpty {
                InspectorEmptyStateView(
                    title: "No File List",
                    systemImage: "doc",
                    description: RippleL10n.string("Resolving torrent metadata…")
                )
            } else {
                let isSingleFileTorrent = detail.files.count == 1
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(treeRoots) { node in
                            FileTreeRowView(
                                node: node,
                                depth: 0,
                                showProgress: true,
                                expandedDirectories: $expandedDirectories,
                                onToggleNodes: onToggleFiles,
                                pieceBitmap: pieceBitmap,
                                showPieceTiles: showPieceTiles,
                                isSingleFileTorrent: isSingleFileTorrent,
                                expandedTileFiles: $expandedTileFiles
                            )
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                }
            }
        }
        .onAppear {
            seedExpandedFoldersIfNeeded()
        }
        .onChange(of: detail.summary.id) { _, _ in
            expandedTileFiles.removeAll()
            seedExpandedFoldersIfNeeded()
        }
    }

    @ViewBuilder
    private var pieceTileToggleButton: some View {
        Button {
            showPieceTiles.toggle()
        } label: {
            Image(systemName: showPieceTiles ? "square.grid.3x3.fill" : "chart.bar.xaxis")
                .font(.caption)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(showPieceTiles ? Color.accentColor : Color.secondary)
        .help(
            showPieceTiles
                ? RippleL10n.string("Current: Piece tile wall (click for progress bars)")
                : RippleL10n.string("Current: Linear progress bars (click for piece tiles)")
        )
    }

    @ViewBuilder
    private var fileSelectionButtons: some View {
        if hasDirectories {
            Button(
                allDirectoriesExpanded
                    ? RippleL10n.string("Collapse")
                    : RippleL10n.string("Expand")
            ) {
                toggleAllDirectories()
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .lineLimit(1)

            if detail.files.count > 1 {
                Text("·")
                    .foregroundStyle(.quaternary)
            }
        }

        if detail.files.count > 1 {
            Button("Select All") { onSelectAll(true) }
                .buttonStyle(.borderless)
                .font(.caption)
                .lineLimit(1)
            Text("·")
                .foregroundStyle(.quaternary)
            Button("First Only") { onSelectAll(false) }
                .buttonStyle(.borderless)
                .font(.caption)
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private var pieceSummaryLabel: some View {
        if pieceBitmap.hasSkippedPieces {
            let selectedTotal = pieceBitmap.selectedCount(in: pieceBitmap.fullRange)
            let selectedDone = pieceBitmap.completedSelectedCount(in: pieceBitmap.fullRange)
            let skippedTotal = pieceBitmap.skippedCount(in: pieceBitmap.fullRange)
            Text(
                RippleL10n.format(
                    "Selected %lld/%lld · Skipped %lld",
                    Int64(selectedDone),
                    Int64(selectedTotal),
                    Int64(skippedTotal)
                )
            )
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
        } else {
            let completedTotal = pieceBitmap.completedCount(in: pieceBitmap.fullRange)
            Text(
                RippleL10n.format(
                    "Pieces %lld/%lld",
                    Int64(completedTotal),
                    Int64(pieceBitmap.totalPieces)
                )
            )
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
    }

    private var allDirectoryIDs: Set<String> {
        var result: Set<String> = []
        func collect(_ nodes: [FileTreeNode]) {
            for node in nodes where node.isDirectory {
                result.insert(node.id)
                collect(node.children)
            }
        }
        collect(treeRoots)
        return result
    }

    private var hasDirectories: Bool {
        treeRoots.contains(where: \.isDirectory)
    }

    private var allDirectoriesExpanded: Bool {
        let all = allDirectoryIDs
        return !all.isEmpty && all.isSubset(of: expandedDirectories)
    }

    private func toggleAllDirectories() {
        if allDirectoriesExpanded {
            expandedDirectories.removeAll()
        } else {
            expandedDirectories = allDirectoryIDs
        }
    }

    private func seedExpandedFoldersIfNeeded() {
        guard initializedTorrentID != detail.summary.id else { return }
        initializedTorrentID = detail.summary.id
        // Auto-expand top-level folders so nested contents are immediately discoverable.
        expandedDirectories = Set(treeRoots.filter(\.isDirectory).map(\.id))
    }
}

struct FileTreeRowView: View {
    let node: FileTreeNode
    let depth: Int
    let showProgress: Bool
    @Binding var expandedDirectories: Set<String>
    let onToggleNodes: ([UInt32], Bool) -> Void
    var pieceBitmap: PieceBitmap? = nil
    var showPieceTiles: Bool = false
    var isSingleFileTorrent: Bool = false
    var expandedTileFiles: Binding<Set<String>>? = nil

    @State private var hoveredTile: PieceTile?

    var body: some View {
        if node.isDirectory {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Button {
                        toggleExpanded()
                    } label: {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 14, height: 14)
                    }
                    .buttonStyle(.plain)

                    selectionCheckbox

                    Image(systemName: isExpanded ? "folder.fill" : "folder")
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)

                    Text(node.name)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer(minLength: 6)

                    Text(RippleL10n.format("%lld items", Int64(node.descendantFileIndices.count)))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)

                    Text(RippleFormatters.bytes(node.length))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .padding(.leading, CGFloat(depth) * 14)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
                .onTapGesture {
                    toggleExpanded()
                }

                if showProgress {
                    ProgressView(value: node.progressFraction)
                        .progressViewStyle(.linear)
                        .controlSize(.mini)
                        .tint(node.selectionState == .none ? Color.secondary : Color.accentColor)
                        .padding(.leading, CGFloat(depth) * 14 + 38)
                        .padding(.trailing, 4)
                        .padding(.bottom, 3)
                }

                if isExpanded {
                    ForEach(node.children) { child in
                        FileTreeRowView(
                            node: child,
                            depth: depth + 1,
                            showProgress: showProgress,
                            expandedDirectories: $expandedDirectories,
                            onToggleNodes: onToggleNodes,
                            pieceBitmap: pieceBitmap,
                            showPieceTiles: showPieceTiles,
                            isSingleFileTorrent: isSingleFileTorrent,
                            expandedTileFiles: expandedTileFiles
                        )
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Color.clear
                        .frame(width: 14, height: 14)

                    selectionCheckbox

                    Image(systemName: "doc")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text(node.name)
                        .font(.callout)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer(minLength: 6)

                    if showProgress {
                        Text(
                            RippleFormatters.percentageText(
                                progress: node.downloadedBytes,
                                total: node.length
                            )
                        )
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    } else {
                        Text(RippleFormatters.bytes(node.length))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                if showProgress {
                    if showPieceTiles, let bitmap = pieceBitmap, !bitmap.isEmpty, node.pieceCount > 0 {
                        let isTileExpanded = expandedTileFiles?.wrappedValue.contains(node.id) ?? false
                        let rowsBudget = isSingleFileTorrent ? 7 : (isTileExpanded ? 10 : 4)
                        let tileSize: CGFloat = isSingleFileTorrent ? 8.0 : 7.0
                        let tileGap: CGFloat = isSingleFileTorrent ? 2.5 : 2.0
                        let completedPieces = bitmap.completedCount(in: node.pieceRange)
                        let skippedInFile = bitmap.skippedCount(in: node.pieceRange)

                        PieceTileGridView(
                            source: .bitmap(bitmap, node.pieceRange),
                            maxRows: rowsBudget,
                            tileSize: tileSize,
                            gap: tileGap,
                            isMuted: false,
                            onHoverTile: { tile in
                                hoveredTile = tile
                            }
                        )
                        .padding(6)
                        .background(
                            .quaternary.opacity(0.32),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                        .padding(.leading, 38)
                        .padding(.trailing, 2)

                        HStack(spacing: 6) {
                            if let hoveredTile {
                                PieceTileHoverBadge(tile: hoveredTile)
                            } else if node.selectionState == .none {
                                if completedPieces > 0 {
                                    Text(
                                        RippleL10n.format(
                                            "%@ / %@ · Skipped (%lld pieces)",
                                            RippleFormatters.bytes(node.downloadedBytes),
                                            RippleFormatters.bytes(node.length),
                                            Int64(skippedInFile)
                                        )
                                    )
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                } else {
                                    Text(
                                        RippleL10n.format(
                                            "%@ · Skipped (%lld pieces)",
                                            RippleFormatters.bytes(node.length),
                                            Int64(node.pieceCount)
                                        )
                                    )
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                }
                            } else {
                                Text(
                                    RippleL10n.format(
                                        "%@ / %@ · %lld/%lld pieces",
                                        RippleFormatters.bytes(node.downloadedBytes),
                                        RippleFormatters.bytes(node.length),
                                        Int64(completedPieces),
                                        Int64(node.pieceCount)
                                    )
                                )
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            }

                            Spacer(minLength: 4)

                            if !isSingleFileTorrent, node.pieceCount > 96, expandedTileFiles != nil {
                                Button(
                                    isTileExpanded ? RippleL10n.string("Less") : RippleL10n.string("More")
                                ) {
                                    toggleTileExpansion()
                                }
                                .buttonStyle(.borderless)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.leading, 38)
                        .padding(.trailing, 2)
                    } else {
                        ProgressView(value: node.progressFraction)
                            .progressViewStyle(.linear)
                            .controlSize(.mini)
                            .tint(node.selectionState == .none ? Color.secondary : Color.accentColor)
                            .padding(.leading, 38)

                        Text(
                            "\(RippleFormatters.bytes(node.downloadedBytes)) / \(RippleFormatters.bytes(node.length))"
                        )
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.leading, 38)
                    }
                }
            }
            .padding(.leading, CGFloat(depth) * 14)
            .padding(.vertical, 4)
        }
    }

    private func toggleTileExpansion() {
        guard let expandedTileFiles else { return }
        if expandedTileFiles.wrappedValue.contains(node.id) {
            expandedTileFiles.wrappedValue.remove(node.id)
        } else {
            expandedTileFiles.wrappedValue.insert(node.id)
        }
    }

    private var isExpanded: Bool {
        expandedDirectories.contains(node.id)
    }

    private func toggleExpanded() {
        if isExpanded {
            expandedDirectories.remove(node.id)
        } else {
            expandedDirectories.insert(node.id)
        }
    }

    private var selectionCheckbox: some View {
        Button {
            let nextIncluded = node.selectionState != .all
            onToggleNodes(node.descendantFileIndices, nextIncluded)
        } label: {
            Image(systemName: checkboxSymbolName)
                .font(.body)
                .foregroundStyle(node.selectionState == .none ? Color.secondary : Color.accentColor)
        }
        .buttonStyle(.plain)
        .help(
            node.selectionState == .all
                ? RippleL10n.string("Deselect file")
                : RippleL10n.string("Select for download")
        )
    }

    private var checkboxSymbolName: String {
        switch node.selectionState {
        case .all: return "checkmark.square.fill"
        case .mixed: return "minus.square.fill"
        case .none: return "square"
        }
    }
}
