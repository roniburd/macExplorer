// Sources/UI/DragDrop/DragSource.swift
import AppKit
import Core
import MacxFS
import MacxPluginKit

/// Drag pasteboard payload (§5.6): every URL as its own public.file-url item (the legacy NSFilenamesPboardType path
/// list is derived from them by the pasteboard), and the secondary-drag marker for right-drags.
@MainActor
enum DragPasteboard {
    static let filenamesType = NSPasteboard.PasteboardType("NSFilenamesPboardType")
    static let secondaryType = NSPasteboard.PasteboardType(DropPolicy.secondaryDragType)

    /// One public.file-url item per URL (promised above the eager limit). The pasteboard synthesizes
    /// NSFilenamesPboardType from file-URL items, so writing it explicitly too would only double the cost.
    /// Above FileURLPasteboardItems.eagerLimit the file URLs are promised; this provider answers for the drag in
    /// progress (kept until the next drag).
    private static var provider: FileURLPasteboardProvider?
    private static var providerPasteboard: NSPasteboard.Name?
    private static var providerChangeCount = 0

    static func write(_ urls: [URL], secondary: Bool, to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        let (items, provider) = FileURLPasteboardItems.make(urls)
        Self.provider = provider
        pasteboard.writeObjects(items)
        if secondary { pasteboard.setData(Data(), forType: secondaryType) }
        providerPasteboard = pasteboard.name
        providerChangeCount = pasteboard.changeCount
    }

    /// File URL items first: the NSFilenamesPboardType list synthesized from promised items costs a round trip
    /// per item, while reading the items themselves does not.
    static func readURLs(from pasteboard: NSPasteboard) -> [URL] {
        if pasteboard.name == providerPasteboard,
           let own = FileURLPasteboardItems.ownURLs(pasteboard, provider: provider, changeCount: providerChangeCount) {
            return own                          // internal drop of our own promised drag
        }
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            return urls
        }
        let paths = pasteboard.propertyList(forType: filenamesType) as? [String] ?? []
        return paths.map { URL(filePath: $0) }
    }

    static func isSecondary(_ pasteboard: NSPasteboard) -> Bool {
        pasteboard.types?.contains(secondaryType) ?? false
    }
}

/// How a dragged item looks: a list row (icon and name on one line) or a grid item (icon above its name).
enum DragItemStyle: Equatable {
    case row(iconPoints: CGFloat)
    case grid(iconPoints: CGFloat)

    var iconPoints: CGFloat {
        switch self {
        case .row(let points), .grid(let points): points
        }
    }

    var isGrid: Bool { if case .grid = self { true } else { false } }
}

/// One drag image per dragged item, drawn like the item in its view, so the selection moves as the user sees it
/// (Finder style). There is no count badge in the images: the drag manager badges the session with the number of
/// items, the count a destination sets in numberOfValidItemsForDrop.
@MainActor
enum DragImageComposer {
    static func itemImage(icon: CGImage, name: String, style: DragItemStyle, height: CGFloat, maxWidth: CGFloat) -> NSImage {
        let points = style.iconPoints
        let iconImage = NSImage(cgImage: icon, size: NSSize(width: points, height: points))
        switch style {
        case .row:
            let attributes: [NSAttributedString.Key: Any] = [.font: CellStyle.font, .foregroundColor: NSColor.labelColor]
            let text = name as NSString
            let textSize = text.size(withAttributes: attributes)
            let gap = NameCellView.iconTextGap
            let width = max(min(points + gap + ceil(textSize.width) + 4, maxWidth), points)
            let size = NSSize(width: width, height: max(height, points))
            return NSImage(size: size, flipped: false) { _ in
                iconImage.draw(in: NSRect(x: 0, y: (size.height - points) / 2, width: points, height: points))
                let textRect = NSRect(x: points + gap, y: (size.height - textSize.height) / 2, width: max(width - points - gap, 0),
                                      height: textSize.height)
                text.draw(with: textRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attributes)
                return true
            }
        case .grid:
            let attributes: [NSAttributedString.Key: Any] = [.font: CellStyle.smallFont, .foregroundColor: NSColor.labelColor]
            let text = name as NSString
            let textSize = text.size(withAttributes: attributes)
            let size = NSSize(width: max(maxWidth, points), height: max(height, points + textSize.height + 10))
            return NSImage(size: size, flipped: true) { _ in
                iconImage.draw(in: NSRect(x: (size.width - points) / 2, y: 4, width: points, height: points))
                let width = min(ceil(textSize.width), size.width)
                text.draw(with: NSRect(x: (size.width - width) / 2, y: points + 6, width: width, height: textSize.height),
                          options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attributes)
                return true
            }
        }
    }

    /// A grid item as two drag image components, so formations that show only icons (the pile) drop the names:
    /// the icon, and the name in an accent capsule with white text (Finder's dragged-name look). `size` is the
    /// item's drag frame size; frames are in the item's coordinates, top-down when the source view is flipped.
    static func gridComponents(icon: CGImage, name: String, iconPoints points: CGFloat, size: NSSize,
                               flipped: Bool) -> [NSDraggingImageComponent] {
        let attributes: [NSAttributedString.Key: Any] = [.font: CellStyle.smallFont, .foregroundColor: NSColor.white]
        let text = name as NSString
        let textSize = text.size(withAttributes: attributes)
        let iconTop: CGFloat = 4
        let labelSize = NSSize(width: min(ceil(textSize.width) + 10, size.width), height: ceil(textSize.height) + 2)
        let labelTop = iconTop + points + 2
        func rect(top: CGFloat, size item: NSSize) -> NSRect {
            NSRect(x: (size.width - item.width) / 2, y: flipped ? top : size.height - top - item.height, width: item.width,
                   height: item.height)
        }
        let iconComponent = NSDraggingImageComponent(key: .icon)
        iconComponent.contents = NSImage(cgImage: icon, size: NSSize(width: points, height: points))
        iconComponent.frame = rect(top: iconTop, size: NSSize(width: points, height: points))
        let labelComponent = NSDraggingImageComponent(key: .label)
        labelComponent.contents = NSImage(size: labelSize, flipped: false) { bounds in
            NSColor.controlAccentColor.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
            text.draw(with: bounds.insetBy(dx: 5, dy: 1), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                      attributes: attributes)
            return true
        }
        labelComponent.frame = rect(top: labelTop, size: labelSize)
        return [iconComponent, labelComponent]
    }
}

/// When a drag gathers into a pile (Finder style): only once the pointer is well outside the source view, and it
/// spreads out again only well back inside, so it doesn't flap at the edge.
enum PileLatch {
    static let gatherOutside: CGFloat = 8
    static let spreadInside: CGFloat = 24

    static func piled(_ piled: Bool, pointer: NSPoint, sourceRect: NSRect) -> Bool {
        if piled { return !sourceRect.insetBy(dx: spreadInside, dy: spreadInside).contains(pointer) }
        return !sourceRect.insetBy(dx: -gatherOutside, dy: -gatherOutside).contains(pointer)
    }
}

/// Starts drags from a list. Up to imagedItemLimit items get a dragging item and image; the full URL list is
/// written in willBeginAt so 100k-item drags stay within budget (§5.6, §4.4).
@MainActor
final class DragSourceController: NSObject, NSDraggingSource {
    /// At most this many items get drag images (and dragging items).
    static let imagedItemLimit = 64
    private let icons: IconCache
    private var pendingURLs: [URL] = []
    private var pendingSecondary = false
    /// A drag of remote rows (file promises, copy only; spec §4.5) is in progress.
    private var pendingRemote = false
    private var promiseDelegate: RemoteFilePromiseDelegate?
    private let environment: CoreEnvironment?
    private(set) var isDragging = false
    /// The session `begin` started; only its `endedAt` ends the drag (an older session's late callback doesn't).
    private var session: AnyObject?
    /// Icons drags gather into a pile outside the source view (not remote drags, not with Reduce Motion).
    private weak var sourceView: NSView?
    private(set) var allowsPile = false
    private(set) var piled = false
    /// Seam for tests: Reduce Motion keeps the group spread out everywhere.
    var reduceMotion: @MainActor () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// Starts the AppKit session (tests replace it: a real session would run a drag loop). Nil: no session started.
    var startSession: @MainActor (_ view: NSView, _ items: [NSDraggingItem], _ event: NSEvent,
                                  _ source: DragSourceController) -> AnyObject? = { view, items, event, source in
        let session = view.beginDraggingSession(with: items, event: event, source: source)
        session.animatesToStartingPositionsOnCancelOrFail = true
        session.draggingFormation = .none
        session.draggingLeaderIndex = 0
        return session
    }

    /// `environment` is needed only for drags out of repository folders (nil: remote rows can't be dragged).
    init(icons: IconCache, environment: CoreEnvironment? = nil) {
        self.icons = icons
        self.environment = environment
        super.init()
    }

    /// A new mouse press: whatever drag this controller started is over (AppKit doesn't deliver presses to the view
    /// while one of its sessions runs). Clears a drag that never got a session going, so it can't block every later
    /// drag from this view.
    func pressBegan() {
        guard isDragging else { return }
        endDrag()
    }

    private func endDrag() {
        pendingURLs = []
        pendingRemote = false
        isDragging = false
        session = nil
        sourceView = nil
        allowsPile = false
        piled = false
    }

    private func start(_ items: [NSDraggingItem], view: NSView, event: NSEvent, style: DragItemStyle) {
        sourceView = view
        piled = false
        allowsPile = style.isGrid && !pendingRemote && !reduceMotion()
        guard let started = startSession(view, items, event, self) else {
            NSLog("MacExplorer couldn't start a drag from %@", String(describing: type(of: view)))
            return endDrag()
        }
        session = started
    }

    /// `rowFrame(row)`: where the row is drawn in `view` (zero for a row in a collapsed group). `leader`: the row
    /// the user grabbed; it is the drag's first item (always imaged, under the pointer), then the others in order.
    func begin(event: NSEvent, rows: IndexSet, source: any RowSource, view: NSView, rowFrame: (Int) -> NSRect, secondary: Bool,
               style: DragItemStyle = .row(iconPoints: 16), leader: Int? = nil) {
        let valid = Self.leaderFirst(rows.filteredIndexSet { $0 < source.rowCount }, leader: leader)
        guard !valid.isEmpty else { return }
        if let folder = source as? FolderModel, folder.isRemote {
            if let environment {
                beginRemote(event: event, rows: valid, folder: folder, view: view, rowFrame: rowFrame, style: style,
                            environment: environment)
            }
            return
        }
        let sample = Array(valid.prefix(Self.imagedItemLimit))
        begin(event: event, urls: valid.map { source.url(atRow: $0) }, typeIndices: sample.map { source.entry(atRow: $0).typeIndex },
              names: sample.map { source.displayName(atRow: $0) }, view: view, frame: { rowFrame(sample[$0]) }, secondary: secondary,
              style: style)
    }

    /// `rows` in order with `leader` (when it is one of them) moved to the front.
    static func leaderFirst(_ rows: IndexSet, leader: Int?) -> [Int] {
        guard let leader, rows.contains(leader) else { return Array(rows) }
        return [leader] + rows.filter { $0 != leader }
    }

    /// Any URLs (the sidebar's tree folders): `typeIndices`, `names` and `frame(i)` describe the first of them, up to
    /// imagedItemLimit. `names` defaults to the URLs' last path components.
    func begin(event: NSEvent, urls: [URL], typeIndices: [UInt16], names: [String]? = nil, view: NSView, frame: (Int) -> NSRect,
               secondary: Bool, style: DragItemStyle = .row(iconPoints: 16)) {
        guard !urls.isEmpty, !isDragging else { return }
        pendingURLs = urls
        pendingSecondary = secondary
        isDragging = true
        let count = min(typeIndices.count, urls.count, Self.imagedItemLimit)
        let images = Self.layout(count: count, pointer: view.convert(event.locationInWindow, from: nil), visible: view.visibleRect,
                                 style: style, frame: frame) { index, height, width in
            DragImageComposer.itemImage(icon: self.icon(typeIndices[index], style, view), name: names?[index] ?? urls[index].lastPathComponent,
                                        style: style, height: height, maxWidth: width)
        }
        let items: [NSDraggingItem] = (0..<count).map { index in
            let item = NSDraggingItem(pasteboardWriter: urls[index] as NSURL)
            setImage(of: item, images[index], style: style, view: view, icon: { self.icon(typeIndices[index], style, view) },
                     name: names?[index] ?? urls[index].lastPathComponent)
            return item
        }
        start(items, view: view, event: event, style: style)
    }

    /// A grid item gets separate icon and name components (the pile shows icons only); a row keeps one image.
    private func setImage(of item: NSDraggingItem, _ image: (frame: NSRect, image: NSImage), style: DragItemStyle, view: NSView,
                          icon: () -> CGImage, name: String) {
        guard case .grid(let points) = style else { return item.setDraggingFrame(image.frame, contents: image.image) }
        item.draggingFrame = image.frame
        let components = DragImageComposer.gridComponents(icon: icon(), name: name, iconPoints: points, size: image.frame.size,
                                                          flipped: view.isFlipped)
        item.imageComponentsProvider = { components }
    }

    private func icon(_ typeIndex: UInt16, _ style: DragItemStyle, _ view: NSView) -> CGImage {
        icons.typeIcon(typeIndex, points: Double(style.iconPoints), scale: Double(view.window?.backingScaleFactor ?? 2))
    }

    /// Each item's image where it is drawn. A row's image starts just left of the pointer (in the name column).
    /// An item with no frame (a collapsed group) or one scrolled far out of view sits under the pointer, so the
    /// drag stays one compact group.
    static func layout(count: Int, pointer: NSPoint, visible: NSRect, style: DragItemStyle, frame: (Int) -> NSRect,
                       image: (_ index: Int, _ height: CGFloat, _ maxWidth: CGFloat) -> NSImage) -> [(frame: NSRect, image: NSImage)] {
        let near = visible.insetBy(dx: 0, dy: -max(visible.height, 200))
        return (0..<count).map { index in
            let itemFrame = frame(index)
            let known = !itemFrame.isEmpty && near.intersects(itemFrame)
            let picture: NSImage
            var rect: NSRect
            switch style {
            case .row(let points):
                picture = image(index, known ? itemFrame.height : points + 4, 320)
                rect = NSRect(origin: NSPoint(x: pointer.x - points - 8, y: itemFrame.minY), size: picture.size)
            case .grid(let points):
                picture = image(index, known ? itemFrame.height : points + 30, known ? itemFrame.width : points + 40)
                rect = NSRect(origin: itemFrame.origin, size: picture.size)
            }
            if !known {
                let step = CGFloat(min(index, 8)) * 3
                rect.origin = NSPoint(x: pointer.x - rect.width / 2 + step, y: pointer.y - rect.height / 2 + step)
            }
            return (rect, picture)
        }
    }

    /// Remote rows (spec §4.5): one file promise per item, downloaded only when dropped.
    private func beginRemote(event: NSEvent, rows: [Int], folder: FolderModel, view: NSView, rowFrame: (Int) -> NSRect,
                             style: DragItemStyle, environment: CoreEnvironment) {
        guard !isDragging else { return }
        let delegate = RemoteFilePromiseDelegate(environment: environment)
        promiseDelegate = delegate
        pendingRemote = true
        isDragging = true
        let count = min(rows.count, Self.imagedItemLimit)
        let images = Self.layout(count: count, pointer: view.convert(event.locationInWindow, from: nil), visible: view.visibleRect,
                                 style: style, frame: { rowFrame(rows[$0]) }) { index, height, width in
            DragImageComposer.itemImage(icon: self.icon(folder.entry(atRow: rows[index]).typeIndex, style, view),
                                        name: folder.displayName(atRow: rows[index]), style: style, height: height, maxWidth: width)
        }
        let items: [NSDraggingItem] = rows.enumerated().map { index, row in
            let kind: RemoteItemKind = folder.entry(atRow: row).kind == .directory ? .directory : .file
            let provider = RemoteFilePromiseProvider(
                remoteURL: folder.url(atRow: row),
                fileType: RemoteFilePromiseProvider.fileType(for: RemoteItem(name: folder.name(atRow: row), kind: kind)),
                delegate: delegate)
            let item = NSDraggingItem(pasteboardWriter: provider)
            // Every promise is a dragging item of its own; past the imaged ones they ride, invisible, with the first.
            if index < count {
                setImage(of: item, images[index], style: style, view: view,
                         icon: { self.icon(folder.entry(atRow: row).typeIndex, style, view) }, name: folder.displayName(atRow: row))
            } else {
                item.setDraggingFrame(NSRect(origin: images[0].frame.origin, size: NSSize(width: 1, height: 1)), contents: nil)
            }
            return item
        }
        start(items, view: view, event: event, style: style)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        pendingRemote ? [.copy] : [.copy, .move, .link, .generic]
    }

    func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
        // Remote drags carry their own pasteboard writers (the file promises); file URLs would point at nothing.
        if !pendingRemote { DragPasteboard.write(pendingURLs, secondary: pendingSecondary, to: session.draggingPasteboard) }
    }

    /// Native-first gather (Finder): spread out over the source view, a pile under the pointer once it leaves.
    func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
        guard session === self.session, let next = pileChange(at: screenPoint) else { return }
        session.draggingFormation = next ? .pile : .none
    }

    /// The new piled state when the pointer at `screenPoint` changes it, else nil.
    func pileChange(at screenPoint: NSPoint) -> Bool? {
        guard allowsPile, let view = sourceView, let window = view.window else { return nil }
        let rect = window.convertToScreen(view.convert(view.visibleRect, to: nil))
        let next = PileLatch.piled(piled, pointer: screenPoint, sourceRect: rect)
        guard next != piled else { return nil }
        piled = next
        return next
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        guard session === self.session else { return }
        endDrag()
        // promiseDelegate stays until the next remote drag: a receiving app (Finder) asks for the promised files
        // after the drop, possibly after the session ended, and NSFilePromiseProvider's delegate is weak.
    }
}
