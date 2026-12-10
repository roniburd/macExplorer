import AppKit

/// Layout debugging for the command bar (LayoutDebug). Icons drawn over their titles, or a title cut to a letter,
/// mean a button got less width than its current image position needs: the bar decided it had room for titles
/// (`titledWidth`) but Auto Layout, which sizes buttons by their intrinsic width, found less.
extension CommandBarView {
    /// One control's width: what it has and what it needs with titles and with its icon alone.
    struct ControlWidth {
        var name: String
        var frame: NSRect
        var imagePosition: NSControl.ImagePosition
        var intrinsic: CGFloat
        var titled: CGFloat
        var iconOnly: CGFloat
        var isEnabled: Bool

        /// The width its current image position needs: its intrinsic width, which is what Auto Layout works with
        /// (`titled` and `iconOnly` are the cell widths `titledWidth` adds up, rounded up to whole points).
        var needed: CGFloat { intrinsic }
        var shortfall: CGFloat { needed - frame.width }
        var isSqueezed: Bool { shortfall > 0.5 }
    }

    var controlWidths: [ControlWidth] {
        controls.compactMap { control in
            guard let button = control as? NSButton, !button.isHidden else { return nil }
            func cellWidth(_ position: NSControl.ImagePosition) -> CGFloat {
                guard let cell = button.cell?.copy() as? NSButtonCell else { return button.intrinsicContentSize.width }
                if !button.title.isEmpty { cell.imagePosition = position }
                return ceil(cell.cellSize.width)
            }
            return ControlWidth(name: button.accessibilityLabel() ?? button.title, frame: button.frame,
                                imagePosition: button.imagePosition, intrinsic: button.intrinsicContentSize.width,
                                titled: cellWidth(.imageLeading), iconOnly: cellWidth(.imageOnly),
                                isEnabled: button.isEnabled)
        }
    }

    /// The bar's state and every control's width, one line each; SQUEEZED marks the ones drawn too narrow.
    var layoutReport: [String] {
        let fmt = LayoutDebug.fmt
        let widths = controlWidths
        let visible = stack.arrangedSubviews.filter { !$0.isHidden }
        let fixed = stack.spacing * CGFloat(max(visible.count - 1, 0)) + stack.edgeInsets.left + stack.edgeInsets.right
        let intrinsicTotal = visible.reduce(fixed) { sum, view in
            let width = view.intrinsicContentSize.width
            return sum + (width == NSView.noIntrinsicMetric ? (view is NSBox ? 1 : 0) : width)
        }
        let squeezed = widths.filter(\.isSqueezed)
        var lines = ["command bar: width \(fmt(bounds.width)), titles need \(fmt(titledWidth)) (Auto Layout's intrinsic total "
                     + "\(fmt(intrinsicTotal))), \(isCompact ? "icons only" : "titles"), stack \(fmt(stack.frame.width)), "
                     + (squeezed.isEmpty ? "nothing squeezed" : "\(squeezed.count) SQUEEZED")]
        for width in widths {
            var line = "  \(width.name.padding(toLength: 18, withPad: " ", startingAt: 0)) "
                + "\(LayoutDebug.imagePositionName(width.imagePosition)) x=\(fmt(width.frame.minX)) w=\(fmt(width.frame.width)) "
                + "needs \(fmt(width.needed)) (titled \(fmt(width.titled)), icon \(fmt(width.iconOnly)), intrinsic \(fmt(width.intrinsic)))"
                + (width.isEnabled ? "" : " disabled")
            if width.isSqueezed { line += "  SQUEEZED by \(fmt(width.shortfall))" }
            lines.append(line)
        }
        return lines
    }

    /// After each layout: logs the report when it changed and outlines squeezed controls in red.
    func debugAfterLayout() {
        let widths = controlWidths
        for (control, width) in zip(controls.filter { !$0.isHidden }, widths) {
            control.wantsLayer = true
            control.layer?.borderWidth = width.isSqueezed ? 1 : 0
            control.layer?.borderColor = NSColor.systemRed.cgColor
        }
        // While the window is being resized only a change in what is squeezed (or in compact) is logged, not every width.
        let live = window?.inLiveResize ?? false
        let signature = (["\(isCompact)"] + widths.map { width in
            "\(width.imagePosition.rawValue):\(width.isSqueezed)" + (live ? "" : ":\(LayoutDebug.fmt(width.frame.width)):\(LayoutDebug.fmt(width.needed))")
        }).joined(separator: "|")
        guard signature != debugSignature else { return }
        debugSignature = signature
        LayoutDebug.record(layoutReport.joined(separator: "\n"))
    }
}
