import AppKit
import RippleCore

@MainActor
final class DockTileRenderer {
    private var lastRenderedKey: String?
    private let baseIcon: NSImage

    init() {
        self.baseIcon = (NSApp.applicationIconImage?.copy() as? NSImage) ?? NSImage(size: NSSize(width: 256, height: 256))
    }

    func update(with status: DockTransferStatus) {
        let downText = status.showSpeedBadges ? RippleFormatters.compactSpeed(status.downloadSpeedBps) : ""
        let upText = status.showSpeedBadges ? RippleFormatters.compactSpeed(status.uploadSpeedBps) : ""
        let isDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let renderKey = "\(downText)|\(upText)|\(isDark)"

        guard renderKey != lastRenderedKey else { return }
        lastRenderedKey = renderKey

        let tile = NSApp.dockTile
        if downText.isEmpty && upText.isEmpty {
            tile.contentView = nil
            tile.display()
            return
        }

        let composite = renderCompositeIcon(downText: downText, upText: upText)
        let imageView = NSImageView(frame: NSRect(x: 0, y: 0, width: 128, height: 128))
        imageView.image = composite
        imageView.imageScaling = .scaleProportionallyUpOrDown
        tile.contentView = imageView
        tile.display()
    }

    func reset() {
        lastRenderedKey = nil
        NSApp.dockTile.contentView = nil
        NSApp.dockTile.display()
    }

    private func renderCompositeIcon(downText: String, upText: String) -> NSImage {
        let canvasSize = NSSize(width: 256, height: 256)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(canvasSize.width),
            pixelsHigh: Int(canvasSize.height),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ),
        let context = NSGraphicsContext(bitmapImageRep: rep) else {
            return baseIcon
        }
        rep.size = canvasSize

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high

        let sourceIcon = NSApp.applicationIconImage ?? baseIcon
        NSApp.effectiveAppearance.performAsCurrentDrawingAppearance {
            sourceIcon.draw(
                in: NSRect(origin: .zero, size: canvasSize),
                from: .zero,
                operation: .sourceOver,
                fraction: 1.0
            )

            drawSpeedCorners(
                upText: upText,
                downText: downText,
                canvasSize: canvasSize
            )
        }
        NSGraphicsContext.restoreGraphicsState()

        let image = NSImage(size: canvasSize)
        image.addRepresentation(rep)
        return image
    }

    private func drawSpeedCorners(
        upText: String,
        downText: String,
        canvasSize: NSSize
    ) {
        let rightMargin: CGFloat = 4
        let verticalMargin: CGFloat = 4
        let pillHeight: CGFloat = 56
        let horizontalPadding: CGFloat = 14
        let arrowSpacing: CGFloat = 1.5
        let baseFontSize: CGFloat = 44
        let arrowScale: CGFloat = 0.80
        let maxPillWidth = canvasSize.width - rightMargin - 8

        drawCornerPill(
            text: upText,
            symbolName: "arrow.up",
            fillColor: .systemGreen,
            baseFontSize: baseFontSize,
            arrowScale: arrowScale,
            arrowSpacing: arrowSpacing,
            pillHeight: pillHeight,
            horizontalPadding: horizontalPadding,
            rightMargin: rightMargin,
            verticalMargin: verticalMargin,
            maxPillWidth: maxPillWidth,
            canvasSize: canvasSize,
            isTop: true
        )

        drawCornerPill(
            text: downText,
            symbolName: "arrow.down",
            fillColor: .systemBlue,
            baseFontSize: baseFontSize,
            arrowScale: arrowScale,
            arrowSpacing: arrowSpacing,
            pillHeight: pillHeight,
            horizontalPadding: horizontalPadding,
            rightMargin: rightMargin,
            verticalMargin: verticalMargin,
            maxPillWidth: maxPillWidth,
            canvasSize: canvasSize,
            isTop: false
        )
    }

    private func roundedBoldFont(ofSize size: CGFloat) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: .black)
        if let descriptor = base.fontDescriptor.withDesign(.rounded),
           let rounded = NSFont(descriptor: descriptor, size: size) {
            return rounded
        }
        return base
    }

    private func badgeLayout(
        for text: String,
        symbolName: String,
        baseFontSize: CGFloat,
        arrowScale: CGFloat,
        arrowSpacing: CGFloat,
        maxContentWidth: CGFloat
    ) -> (font: NSFont, symbol: NSImage?, textWidth: CGFloat, arrowWidth: CGFloat) {
        var fontSize = baseFontSize
        let minFontSize: CGFloat = 28
        while true {
            let font = roundedBoldFont(ofSize: fontSize)
            let symbolConfig = NSImage.SymbolConfiguration(pointSize: fontSize * arrowScale, weight: .black)
                .applying(.init(paletteColors: [.white]))
            let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
                .withSymbolConfiguration(symbolConfig)
            let textWidth = (text as NSString).size(withAttributes: [.font: font]).width
            let arrowWidth = symbol?.size.width ?? 0

            if arrowWidth + arrowSpacing + textWidth <= maxContentWidth || fontSize <= minFontSize {
                return (font, symbol, textWidth, arrowWidth)
            }
            fontSize -= 1
        }
    }

    private func drawCornerPill(
        text: String,
        symbolName: String,
        fillColor: NSColor,
        baseFontSize: CGFloat,
        arrowScale: CGFloat,
        arrowSpacing: CGFloat,
        pillHeight: CGFloat,
        horizontalPadding: CGFloat,
        rightMargin: CGFloat,
        verticalMargin: CGFloat,
        maxPillWidth: CGFloat,
        canvasSize: NSSize,
        isTop: Bool
    ) {
        guard !text.isEmpty else { return }

        let layout = badgeLayout(
            for: text,
            symbolName: symbolName,
            baseFontSize: baseFontSize,
            arrowScale: arrowScale,
            arrowSpacing: arrowSpacing,
            maxContentWidth: maxPillWidth - horizontalPadding * 2
        )
        let font = layout.font
        let contentWidth = layout.arrowWidth + arrowSpacing + layout.textWidth
        let pillWidth = contentWidth + horizontalPadding * 2
        let pillX = canvasSize.width - rightMargin - pillWidth
        let pillY = isTop ? (canvasSize.height - verticalMargin - pillHeight) : verticalMargin
        let pillRect = NSRect(x: pillX, y: pillY, width: pillWidth, height: pillHeight)
        let pillPath = NSBezierPath(
            roundedRect: pillRect,
            xRadius: pillHeight / 2,
            yRadius: pillHeight / 2
        )

        NSGraphicsContext.saveGraphicsState()
        let pillShadow = NSShadow()
        pillShadow.shadowOffset = NSSize(width: 0, height: -1.5)
        pillShadow.shadowBlurRadius = 5
        pillShadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
        pillShadow.set()
        fillColor.setFill()
        pillPath.fill()
        NSGraphicsContext.restoreGraphicsState()

        NSColor.white.withAlphaComponent(0.35).setStroke()
        pillPath.lineWidth = 1.5
        pillPath.stroke()

        // Center the uppercase digits' cap height vertically inside the pill.
        let startX = pillX + horizontalPadding
        let capCenterY = pillRect.midY
        let baselineY = capCenterY - font.capHeight / 2
        let originY = baselineY + font.descender

        let textShadow = NSShadow()
        textShadow.shadowOffset = NSSize(width: 0, height: -1)
        textShadow.shadowBlurRadius = 2
        textShadow.shadowColor = NSColor.black.withAlphaComponent(0.22)

        NSGraphicsContext.saveGraphicsState()
        textShadow.set()
        if let symbol = layout.symbol {
            let symbolY = capCenterY - symbol.size.height / 2
            symbol.draw(
                in: NSRect(
                    x: startX,
                    y: symbolY,
                    width: symbol.size.width,
                    height: symbol.size.height
                )
            )
        }
        (text as NSString).draw(
            at: NSPoint(x: startX + layout.arrowWidth + arrowSpacing, y: originY),
            withAttributes: [
                .font: font,
                .foregroundColor: NSColor.white,
                .shadow: textShadow,
            ]
        )
        NSGraphicsContext.restoreGraphicsState()
    }
}
