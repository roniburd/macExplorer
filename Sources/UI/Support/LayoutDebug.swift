import AppKit
import os

/// Layout debugging, off unless asked for: `defaults write com.macexplorer.app macxLayoutDebug -bool YES` (then
/// relaunch), or `MACX_LAYOUT_DEBUG=1` in the environment. While it is on:
///
/// - the command bar logs its layout each time it changes (bar width, the width its titles need, compact or not, and
///   each button's frame against the width it needs), and outlines in red any control narrower than it needs;
/// - each browser window logs which toolbar items are shown and which went into the overflow (») when that changes;
/// - Help › Copy Layout Diagnostics copies the whole window's report (toolbar items, their view trees, the command
///   bar) to the clipboard and adds it to the log, and Help › Show Layout Log reveals the log.
///
/// Every line goes to the unified log (subsystem `com.macexplorer.app`, category `layout`; watch it with
/// `log stream --predicate 'subsystem == "com.macexplorer.app" AND category == "layout"'`) and to
/// `~/Library/Logs/MacExplorer/layout.log`, which is kept under 4 MB (the previous one is `layout.1.log`).
@MainActor
enum LayoutDebug {
    static let defaultsKey = "macxLayoutDebug"
    static let environmentKey = "MACX_LAYOUT_DEBUG"

    /// Read once at launch; tests set it directly.
    static var isEnabled: Bool = ProcessInfo.processInfo.environment[environmentKey] == "1"
        || UserDefaults.standard.bool(forKey: defaultsKey)

    /// Where `record` writes; nil keeps it to the unified log (tests).
    static var logURL: URL? = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Library/Logs/MacExplorer/layout.log")

    private static let log = Logger(subsystem: "com.macexplorer.app", category: "layout")
    private static let maxLogBytes = 4 * 1024 * 1024
    private static let timestamp: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    /// Logs `message` (several lines are fine) when layout debugging is on.
    static func record(_ message: String) {
        guard isEnabled else { return }
        log.notice("\(message, privacy: .public)")
        guard let url = logURL else { return }
        let text = message.split(separator: "\n", omittingEmptySubsequences: false)
            .map { "\(timestamp.string(from: Date())) \($0)" }.joined(separator: "\n") + "\n"
        append(Data(text.utf8), to: url)
    }

    private static func append(_ data: Data, to url: URL) {
        let manager = FileManager.default
        try? manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let size = (try? manager.attributesOfItem(atPath: url.path))?[.size] as? Int, size > maxLogBytes {
            let previous = url.deletingPathExtension().appendingPathExtension("1.log")
            try? manager.removeItem(at: previous)
            try? manager.moveItem(at: url, to: previous)
        }
        guard let handle = try? FileHandle(forWritingTo: url) else {
            try? data.write(to: url)
            return
        }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
    }

    // MARK: reports

    /// The window, screen and text settings a layout depends on.
    static func environmentLines(window: NSWindow?) -> [String] {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = "\(info["CFBundleShortVersionString"] as? String ?? "?") (\(info["CFBundleVersion"] as? String ?? "?"))"
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        var lines = ["app \(version), macOS \(os), locale \(Locale.current.identifier)",
                     "system font \(fmt(NSFont.systemFontSize)) pt, appearance \(NSApp.effectiveAppearance.name.rawValue)"]
        if let window {
            let screen = window.screen.map { "screen \(fmt($0.frame.width))×\(fmt($0.frame.height)) @\(fmt($0.backingScaleFactor))x" } ?? "no screen"
            lines.append("window \(fmt(window.frame.width))×\(fmt(window.frame.height)), \(screen), tabbed \(window.tabbedWindows?.count ?? 1)"
                         + (window.styleMask.contains(.fullScreen) ? ", full screen" : ""))
        }
        return lines
    }

    /// One line per view down to `maxDepth`: class, frame, intrinsic width, and for buttons and text their title and
    /// image position. A control narrower than its intrinsic width is marked SQUEEZED; ambiguous layout is marked too.
    static func describeTree(_ view: NSView, depth: Int = 0, maxDepth: Int = 6) -> [String] {
        var parts = ["\(String(repeating: "  ", count: depth))\(type(of: view))"]
        if let id = view.accessibilityIdentifier().nonEmpty { parts.append("id=\(id)") }
        parts.append("frame=(\(fmt(view.frame.minX)),\(fmt(view.frame.minY)) \(fmt(view.frame.width))×\(fmt(view.frame.height)))")
        let intrinsic = view.intrinsicContentSize.width
        if intrinsic != NSView.noIntrinsicMetric { parts.append("intrinsic=\(fmt(intrinsic))") }
        if let button = view as? NSButton {
            parts.append("title=\"\(button.title)\" image=\(button.image == nil ? "none" : imagePositionName(button.imagePosition))")
            if !button.isEnabled { parts.append("disabled") }
        } else if let field = view as? NSTextField {
            parts.append("text=\"\(field.stringValue)\"")
        }
        if let label = view.accessibilityLabel()?.nonEmpty, !(view is NSButton) { parts.append("ax=\"\(label)\"") }
        if view.isHidden { parts.append("hidden") }
        if view is NSControl, intrinsic != NSView.noIntrinsicMetric, view.frame.width < intrinsic - 0.5 {
            parts.append("SQUEEZED by \(fmt(intrinsic - view.frame.width))")
        }
        if view.hasAmbiguousLayout { parts.append("AMBIGUOUS") }
        var lines = [parts.joined(separator: " ")]
        guard depth < maxDepth, !view.isHidden else { return lines }
        for subview in view.subviews { lines += describeTree(subview, depth: depth + 1, maxDepth: maxDepth) }
        return lines
    }

    static func imagePositionName(_ position: NSControl.ImagePosition) -> String {
        switch position {
        case .noImage: "noImage"
        case .imageOnly: "imageOnly"
        case .imageLeft: "imageLeft"
        case .imageRight: "imageRight"
        case .imageBelow: "imageBelow"
        case .imageAbove: "imageAbove"
        case .imageOverlaps: "imageOverlaps"
        case .imageLeading: "imageLeading"
        case .imageTrailing: "imageTrailing"
        @unknown default: "position\(position.rawValue)"
        }
    }

    static func fmt(_ value: CGFloat) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", Double(value))
    }
}

private extension Optional where Wrapped == String {
    var nonEmpty: String? { self?.isEmpty == false ? self : nil }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
