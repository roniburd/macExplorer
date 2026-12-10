import AppKit
import Core
import MacxFS

/// Drag source, right-drag and drop destination for the Icons grid (§5.6, P1-36).
extension IconsViewController {
    func handleMouseDragged(_ event: NSEvent) {
        guard let source, let start = mouse.mouseDownWindowPoint, let row = mouse.mouseDownRow(in: source), !dragSource.isDragging,
              RightDragTracker.exceedsThreshold(from: start, to: event.locationInWindow) else { return }
        mouse.cancelPendingForDrag()
        let rows = source.selection.rows.contains(row) ? source.selection.rows : IndexSet(integer: row)
        dragSource.begin(event: event, rows: rows, source: source, view: collectionView, rowFrame: { [layout] in layout.frame(forItem: $0) },
                         secondary: false, style: dragStyle, leader: row)
    }

    private var dragStyle: DragItemStyle { .grid(iconPoints: CGFloat(layout.iconSize.points)) }

    func handleRightMouseDown(_ event: NSEvent) {
        dragSource.pressBegan()
        rightDrag.rightMouseDown(at: event.locationInWindow)
        rightDownEvent = event
    }

    func handleRightMouseDragged(_ event: NSEvent) {
        guard rightDrag.rightMouseDragged(to: event.locationInWindow) == .beginDrag, let source, let down = rightDownEvent,
              let row = layout.itemIndex(at: collectionView.convert(down.locationInWindow, from: nil)), row < source.rowCount else { return }
        if !source.selection.rows.contains(row) { source.select(.set(IndexSet(integer: row), cursor: row)) }
        reloadSelectionDrawing()
        dragSource.begin(event: event, rows: source.selection.rows, source: source, view: collectionView,
                         rowFrame: { [layout] in layout.frame(forItem: $0) }, secondary: true, style: dragStyle, leader: row)
    }

    func handleRightMouseUp(_ event: NSEvent) {
        if case .showMenu = rightDrag.rightMouseUp(at: event.locationInWindow), let down = rightDownEvent,
           let menu = collectionView.menu(for: down) {
            NSMenu.popUpContextMenu(menu, with: down, for: collectionView)
        }
        rightDownEvent = nil
    }

    func springLoadTarget(_ info: any NSDraggingInfo) -> URL? {
        guard let source, let row = layout.itemIndex(at: collectionView.convert(info.draggingLocation, from: nil)),
              row < source.rowCount, SpringLoadPolicy.opens(source.entry(atRow: row).kind) else { return nil }
        return source.url(atRow: row)
    }

    /// Drop destination (FileCollectionView forwards draggingEntered/Updated): onto the folder item under the pointer,
    /// anywhere else (a file, a package, a gap, empty space) the displayed folder. Highlights what the drop would hit.
    func gridDragUpdated(_ info: any NSDraggingInfo) -> NSDragOperation {
        guard let folder, let dropTarget else { dropHighlight = nil; return [] }
        let result = gridDropDestination(info, folder: folder)
        let operation = dropTarget.validate(info, destination: result.url)
        dropHighlight = operation.isEmpty ? nil : result.retargetToFolder ? .folder : result.row.map { .item($0) }
        return operation
    }

    /// A drop onto a folder item flies the images into the folder's icon (Finder); elsewhere they just vanish.
    func gridPrepareDrop(_ info: any NSDraggingInfo) -> Bool {
        info.animatesToDestination = folder.map { gridDropDestination(info, folder: $0).folderRow != nil } ?? false
        return true
    }

    func gridPerformDrop(_ info: any NSDraggingInfo) -> Bool {
        defer { dropHighlight = nil }
        guard let folder, let dropTarget else { return false }
        let destination = gridDropDestination(info, folder: folder)
        let accepted = dropTarget.perform(info, destination: destination.url, in: collectionView)
        if accepted, let row = destination.folderRow { flyIn(info, to: folderIconTarget(row)) }
        return accepted
    }

    /// The images shrink into the folder's icon. At most imagedItemLimit dragging items are touched, read as
    /// plain pasteboard items, so a 100k-item drop resolves no promised URLs.
    private func flyIn(_ info: any NSDraggingInfo, to target: NSRect) {
        let limit = DragSourceController.imagedItemLimit
        info.enumerateDraggingItems(options: [], for: collectionView, classes: [NSPasteboardItem.self], searchOptions: [:]) {
            item, index, stop in
            item.draggingFrame = target
            if index >= limit - 1 { stop.pointee = true }
        }
    }

    /// A 24 pt square at the centre of item `row`'s icon, in grid coordinates.
    func folderIconTarget(_ row: Int) -> NSRect {
        let frame = layout.frame(forItem: row)
        let points = CGFloat(layout.iconSize.points)
        let center = NSPoint(x: frame.midX, y: frame.minY + 6 + points / 2)
        return NSRect(x: center.x - 12, y: center.y - 12, width: 24, height: 24)
    }

    private func gridDropDestination(_ info: any NSDraggingInfo, folder: FolderModel)
        -> (url: URL, retargetToFolder: Bool, row: Int?, folderRow: Int?) {
        let row = layout.itemIndex(at: collectionView.convert(info.draggingLocation, from: nil))
        let result = DropRetarget.destination(row: row ?? -1, onRow: row != nil, folder: folder)
        return (result.url, result.retargetToFolder, row, result.retargetToFolder ? nil : row)
    }

    /// Only a folder item is highlighted (as in Finder): a drop into the displayed folder draws nothing, so moving
    /// across items and the gaps between them doesn't flash a ring around the grid.
    func dropHighlightChanged(from old: GridDropHighlight?) {
        func row(_ highlight: GridDropHighlight?) -> Int? { if case .item(let row)? = highlight { row } else { nil } }
        guard row(old) != row(dropHighlight) else { return }
        reloadSelectionDrawing()
    }
}

/// The Icons grid's drop feedback.
enum GridDropHighlight: Equatable {
    case item(Int)
    case folder
}
