import AppKit

/// Layout debugging for a browser window (LayoutDebug): Help › Copy Layout Diagnostics and Show Layout Log, and a log
/// line whenever a resize moves toolbar items into or out of the overflow (»).
extension BrowserWindowController {
    static let copyLayoutDiagnosticsAction = NSSelectorFromString("macx_copyLayoutDiagnostics:")
    static let showLayoutLogAction = NSSelectorFromString("macx_showLayoutLog:")

    /// Everything the window's top area is made of: environment, toolbar items (shown or in the overflow) and the
    /// views they draw, and the command bar's widths.
    var layoutDiagnostics: String {
        var lines = ["== MacExplorer layout diagnostics"] + LayoutDebug.environmentLines(window: window)
        if let toolbar = window?.toolbar {
            lines.append("== toolbar (display mode \(toolbar.displayMode.rawValue), \(toolbar.items.count) items)")
            lines += toolbarItemLines(toolbar)
            if let toolbarView = window.flatMap(Self.toolbarView(in:)) {
                lines.append("== toolbar views")
                lines += LayoutDebug.describeTree(toolbarView, maxDepth: 9)
            }
        }
        if let bar = (contentPane as? ContentViewController)?.commandBar {
            lines.append("== command bar" + (bar.isHidden ? " (hidden)" : ""))
            lines += bar.layoutReport
            lines += LayoutDebug.describeTree(bar, maxDepth: 3)
        }
        return lines.joined(separator: "\n")
    }

    private func toolbarItemLines(_ toolbar: NSToolbar) -> [String] {
        let shown = Set((toolbar.visibleItems ?? []).map(ObjectIdentifier.init))
        return toolbar.items.map { item in
            var line = "  \(item.itemIdentifier.rawValue) \"\(item.label)\" "
                + (shown.contains(ObjectIdentifier(item)) ? "shown" : "IN OVERFLOW")
            if let view = item.view {
                let frame = view.convert(view.bounds, to: nil)
                line += " view=\(type(of: view)) (\(LayoutDebug.fmt(frame.minX)),\(LayoutDebug.fmt(frame.minY)) "
                    + "\(LayoutDebug.fmt(frame.width))×\(LayoutDebug.fmt(frame.height)))"
            }
            if let group = item as? NSToolbarItemGroup {
                line += " subitems [\(group.subitems.map(\.label).joined(separator: ", "))] selected \(group.selectedIndex)"
            }
            if !item.isEnabled { line += " disabled" }
            return line
        }
    }

    /// AppKit's private toolbar view in the title bar, found by class name (nil if a release renames it).
    private static func toolbarView(in window: NSWindow) -> NSView? {
        func find(_ view: NSView) -> NSView? {
            if String(describing: type(of: view)).contains("NSToolbarView") { return view }
            for subview in view.subviews { if let found = find(subview) { return found } }
            return nil
        }
        return window.contentView?.superview.flatMap(find)
    }

    @objc func macx_copyLayoutDiagnostics(_ sender: Any?) {
        let report = layoutDiagnostics
        LayoutDebug.record(report)
        guard let pasteboard = context.imagePasteboard else { return }
        pasteboard.clearContents()
        pasteboard.setString(report, forType: .string)
    }

    @objc func macx_showLayoutLog(_ sender: Any?) {
        guard let url = LayoutDebug.logURL, !context.options.isSandboxed else { return }
        if !FileManager.default.fileExists(atPath: url.path) { LayoutDebug.record("layout log started") }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// Logs the toolbar items in the overflow whenever a resize changes them.
    @objc public func windowDidResize(_ notification: Notification) {
        guard LayoutDebug.isEnabled, let window, let toolbar = window.toolbar else { return }
        let shown = Set((toolbar.visibleItems ?? []).map(ObjectIdentifier.init))
        let overflow = toolbar.items.filter { !shown.contains(ObjectIdentifier($0)) }.map(\.itemIdentifier.rawValue)
        let signature = overflow.joined(separator: ",")
        guard signature != layoutDebugOverflow else { return }
        layoutDebugOverflow = signature
        LayoutDebug.record("toolbar at window width \(LayoutDebug.fmt(window.frame.width)): "
                           + (overflow.isEmpty ? "every item shown" : "in overflow: \(overflow.joined(separator: ", "))"))
    }
}
