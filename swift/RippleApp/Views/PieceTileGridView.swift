import RippleCore
import SwiftUI

enum PieceTilePalette {
    static func fillColor(
        for level: Int,
        colorScheme: ColorScheme,
        muted: Bool = false
    ) -> Color {
        let base: Color
        if colorScheme == .dark {
            switch level {
            case ...0:
                base = Color.primary.opacity(0.11)
            case 1:
                base = Color(red: 0.055, green: 0.267, blue: 0.161)
            case 2:
                base = Color(red: 0.000, green: 0.427, blue: 0.196)
            case 3:
                base = Color(red: 0.149, green: 0.651, blue: 0.255)
            default:
                base = Color(red: 0.224, green: 0.827, blue: 0.325)
            }
        } else {
            switch level {
            case ...0:
                base = Color.primary.opacity(0.09)
            case 1:
                base = Color(red: 0.608, green: 0.914, blue: 0.659)
            case 2:
                base = Color(red: 0.251, green: 0.769, blue: 0.388)
            case 3:
                base = Color(red: 0.188, green: 0.631, blue: 0.306)
            default:
                base = Color(red: 0.129, green: 0.431, blue: 0.224)
            }
        }
        return muted ? base.opacity(level <= 0 ? 0.55 : 0.45) : base
    }

    static func skippedFillColor(colorScheme: ColorScheme) -> Color {
        Color.primary.opacity(colorScheme == .dark ? 0.045 : 0.035)
    }

    static func skippedStripeColor(colorScheme: ColorScheme) -> Color {
        Color.primary.opacity(colorScheme == .dark ? 0.20 : 0.17)
    }

    static func borderColor(for level: Int, colorScheme: ColorScheme, isSkipped: Bool = false) -> Color {
        if isSkipped {
            return Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.10)
        }
        if level <= 0 {
            return Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.07)
        }
        return colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.09)
    }

    static func addDiagonalStripes(in rect: CGRect, to path: inout Path) {
        let x = rect.minX
        let y = rect.minY
        let s = min(rect.width, rect.height)

        path.move(to: CGPoint(x: x, y: y + s * 0.5))
        path.addLine(to: CGPoint(x: x + s * 0.5, y: y))

        path.move(to: CGPoint(x: x, y: y + s))
        path.addLine(to: CGPoint(x: x + s, y: y))

        path.move(to: CGPoint(x: x + s * 0.5, y: y + s))
        path.addLine(to: CGPoint(x: x + s, y: y + s * 0.5))
    }

    static func hoverSummary(for tile: PieceTile) -> String {
        if tile.isSinglePiece {
            let piece = Int64(tile.pieceStart)
            if tile.isFullySkipped {
                return tile.completedPieces > 0
                    ? RippleL10n.format("Piece #%lld · Downloaded (file deselected)", piece)
                    : RippleL10n.format("Piece #%lld · Skipped", piece)
            }
            return tile.isComplete
                ? RippleL10n.format("Piece #%lld · Completed", piece)
                : RippleL10n.format("Piece #%lld · Pending", piece)
        }

        if tile.hasPieceRange {
            let first = Int64(tile.pieceStart)
            let last = Int64(tile.pieceEnd > 0 ? tile.pieceEnd - 1 : tile.pieceStart)
            if tile.isFullySkipped {
                if tile.completedPieces > 0 {
                    return RippleL10n.format(
                        "Pieces #%lld–#%lld · %lld/%lld on disk (skipped)",
                        first,
                        last,
                        Int64(tile.completedPieces),
                        Int64(tile.totalPieces)
                    )
                }
                return RippleL10n.format(
                    "Pieces #%lld–#%lld · Skipped (%lld pieces)",
                    first,
                    last,
                    Int64(tile.totalPieces)
                )
            }

            let pct = Int64((tile.ratio * 100).rounded())
            if tile.hasSkippedPieces {
                return RippleL10n.format(
                    "Pieces #%lld–#%lld · Selected %lld/%lld (%lld%%) · Skipped %lld",
                    first,
                    last,
                    Int64(tile.selectedCompletedPieces),
                    Int64(tile.selectedPieces),
                    pct,
                    Int64(tile.skippedPieces)
                )
            }
            return RippleL10n.format(
                "Pieces #%lld–#%lld · %lld/%lld (%lld%%)",
                first,
                last,
                Int64(tile.completedPieces),
                Int64(tile.totalPieces),
                pct
            )
        }

        let pct = Int64((tile.ratio * 100).rounded())
        return RippleL10n.format("Block progress %lld%%", pct)
    }
}

enum PieceTileSource: Equatable {
    case bitmap(PieceBitmap, Range<UInt32>)
    case fallbackBuckets([Float])
}

/// Renders a GitHub-contribution-style rounded-square tile wall for torrent or per-file pieces.
struct PieceTileGridView: View {
    @Environment(\.colorScheme) private var colorScheme

    let source: PieceTileSource
    let maxRows: Int
    let tileSize: CGFloat
    let gap: CGFloat
    let isMuted: Bool
    let onHoverTile: ((PieceTile?) -> Void)?

    @State private var measuredWidth: CGFloat = 200
    @State private var hoveredIndex: Int?

    init(
        source: PieceTileSource,
        maxRows: Int = 4,
        tileSize: CGFloat = 7.5,
        gap: CGFloat = 2.0,
        isMuted: Bool = false,
        onHoverTile: ((PieceTile?) -> Void)? = nil
    ) {
        self.source = source
        self.maxRows = max(maxRows, 1)
        self.tileSize = tileSize
        self.gap = gap
        self.isMuted = isMuted
        self.onHoverTile = onHoverTile
    }

    private var pitch: CGFloat {
        tileSize + gap
    }

    private var columns: Int {
        max(Int(floor((measuredWidth + gap) / pitch)), 6)
    }

    private var tiles: [PieceTile] {
        switch source {
        case .bitmap(let bitmap, let range):
            return bitmap.tiles(in: range, maxTiles: columns * maxRows)
        case .fallbackBuckets(let buckets):
            return PieceTile.fromFallbackBuckets(buckets)
        }
    }

    private var rowCount: Int {
        max((tiles.count + columns - 1) / columns, 1)
    }

    private var canvasHeight: CGFloat {
        CGFloat(rowCount) * tileSize + CGFloat(max(rowCount - 1, 0)) * gap
    }

    var body: some View {
        let currentTiles = tiles
        let cols = columns
        let rows = rowCount
        let cornerRadius = min(max(tileSize * 0.26, 1.5), 2.5)

        Canvas { context, _ in
            var skippedClipPath = Path()
            var skippedStripesPath = Path()
            var hasStripedTiles = false

            for (index, tile) in currentTiles.enumerated() {
                let row = index / cols
                let col = index % cols
                let rect = CGRect(
                    x: CGFloat(col) * pitch,
                    y: CGFloat(row) * pitch,
                    width: tileSize,
                    height: tileSize
                )
                let path = Path(roundedRect: rect, cornerRadius: cornerRadius)
                let level = tile.intensityLevel

                if tile.isFullySkipped {
                    let fill: Color = tile.completedPieces > 0
                        ? PieceTilePalette.fillColor(for: level, colorScheme: colorScheme, muted: true)
                        : PieceTilePalette.skippedFillColor(colorScheme: colorScheme)
                    context.fill(path, with: .color(fill))

                    skippedClipPath.addRoundedRect(
                        in: rect,
                        cornerSize: CGSize(width: cornerRadius, height: cornerRadius)
                    )
                    PieceTilePalette.addDiagonalStripes(in: rect, to: &skippedStripesPath)
                    hasStripedTiles = true
                } else {
                    context.fill(
                        path,
                        with: .color(
                            PieceTilePalette.fillColor(
                                for: level,
                                colorScheme: colorScheme,
                                muted: isMuted
                            )
                        )
                    )
                }
            }

            if hasStripedTiles {
                var stripeContext = context
                stripeContext.clip(to: skippedClipPath)
                stripeContext.stroke(
                    skippedStripesPath,
                    with: .color(PieceTilePalette.skippedStripeColor(colorScheme: colorScheme)),
                    style: StrokeStyle(lineWidth: 0.9, lineCap: .square)
                )
            }

            for (index, tile) in currentTiles.enumerated() {
                let row = index / cols
                let col = index % cols
                let rect = CGRect(
                    x: CGFloat(col) * pitch,
                    y: CGFloat(row) * pitch,
                    width: tileSize,
                    height: tileSize
                )
                let strokeRect = rect.insetBy(dx: 0.25, dy: 0.25)
                let strokePath = Path(roundedRect: strokeRect, cornerRadius: max(cornerRadius - 0.25, 1))
                context.stroke(
                    strokePath,
                    with: .color(
                        PieceTilePalette.borderColor(
                            for: tile.intensityLevel,
                            colorScheme: colorScheme,
                            isSkipped: tile.isFullySkipped
                        )
                    ),
                    lineWidth: 0.5
                )

                if hoveredIndex == index {
                    let highlightPath = Path(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: cornerRadius)
                    context.stroke(
                        highlightPath,
                        with: .color(Color.primary.opacity(0.75)),
                        lineWidth: 1.2
                    )
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: canvasHeight)
        .clipped()
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { newWidth in
            guard newWidth > 0 else { return }
            let newCols = max(Int(floor((newWidth + gap) / pitch)), 6)
            let oldCols = max(Int(floor((measuredWidth + gap) / pitch)), 6)
            if newCols != oldCols {
                measuredWidth = newWidth
            }
        }
        .onContinuousHover(coordinateSpace: .local) { phase in
            switch phase {
            case .active(let location):
                let col = Int(floor(location.x / pitch))
                let row = Int(floor(location.y / pitch))
                if col >= 0, col < cols, row >= 0, row < rows {
                    let idx = row * cols + col
                    if idx < currentTiles.count {
                        if hoveredIndex != idx {
                            hoveredIndex = idx
                        }
                        onHoverTile?(currentTiles[idx])
                        return
                    }
                }
                if hoveredIndex != nil {
                    hoveredIndex = nil
                }
                onHoverTile?(nil)
            case .ended:
                hoveredIndex = nil
                onHoverTile?(nil)
            }
        }
        .onChange(of: source) { _, _ in
            if let idx = hoveredIndex {
                let updated = tiles
                if idx < updated.count {
                    onHoverTile?(updated[idx])
                } else {
                    hoveredIndex = nil
                    onHoverTile?(nil)
                }
            }
        }
    }
}

/// Reusable 8x8 tile swatch supporting both solid intensity levels and diagonal-striped skipped state.
struct PieceTileSwatchView: View {
    @Environment(\.colorScheme) private var colorScheme

    let level: Int
    let isSkipped: Bool
    let hasCompletedData: Bool

    init(level: Int = 0, isSkipped: Bool = false, hasCompletedData: Bool = false) {
        self.level = level
        self.isSkipped = isSkipped
        self.hasCompletedData = hasCompletedData
    }

    var body: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            let cornerRadius: CGFloat = 2
            let path = Path(roundedRect: rect, cornerRadius: cornerRadius)

            if isSkipped {
                let fill: Color = hasCompletedData
                    ? PieceTilePalette.fillColor(for: level, colorScheme: colorScheme, muted: true)
                    : PieceTilePalette.skippedFillColor(colorScheme: colorScheme)
                context.fill(path, with: .color(fill))

                var stripes = Path()
                PieceTilePalette.addDiagonalStripes(in: rect, to: &stripes)
                var stripeCtx = context
                stripeCtx.clip(to: path)
                stripeCtx.stroke(
                    stripes,
                    with: .color(PieceTilePalette.skippedStripeColor(colorScheme: colorScheme)),
                    style: StrokeStyle(lineWidth: 0.9, lineCap: .square)
                )
            } else {
                context.fill(
                    path,
                    with: .color(PieceTilePalette.fillColor(for: level, colorScheme: colorScheme))
                )
            }

            let strokePath = Path(roundedRect: rect.insetBy(dx: 0.25, dy: 0.25), cornerRadius: 1.75)
            context.stroke(
                strokePath,
                with: .color(PieceTilePalette.borderColor(for: level, colorScheme: colorScheme, isSkipped: isSkipped)),
                lineWidth: 0.5
            )
        }
        .frame(width: 8, height: 8)
    }
}

/// Compact GitHub-style intensity legend (`[///] Skipped · Pending □ ■ ■ ■ ■ Done`).
struct PieceTileLegendView: View {
    var showSkipped: Bool = false

    var body: some View {
        HStack(spacing: 3) {
            if showSkipped {
                PieceTileSwatchView(isSkipped: true)
                Text("Skipped")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .padding(.trailing, 3)
            }

            Text("Pending")
                .font(.caption2)
                .foregroundStyle(.tertiary)

            ForEach(0...4, id: \.self) { level in
                PieceTileSwatchView(level: level)
            }

            Text("Done")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }
}

/// Small inline status readout used when hovering a tile cell.
struct PieceTileHoverBadge: View {
    let tile: PieceTile

    var body: some View {
        HStack(spacing: 5) {
            PieceTileSwatchView(
                level: tile.intensityLevel,
                isSkipped: tile.isFullySkipped,
                hasCompletedData: tile.completedPieces > 0
            )

            Text(PieceTilePalette.hoverSummary(for: tile))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
    }
}
