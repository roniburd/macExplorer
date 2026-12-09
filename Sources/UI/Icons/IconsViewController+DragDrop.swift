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
                         secondary: false, style: dragStyle)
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
                         rowFrame: { [layout] in layout.frame(forItem: $0) }, secondary: true, style: dragStyle)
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

    func gridPerformDrop(_ info: any NSDraggingInfo) -> Bool {
        defer { dropHighlight = nil }
        guard let folder, let dropTarget else { return false }
        return dropTarget.perform(info, destination: gridDropDestination(info, folder: folder).url, in: collectionView)
    }

    private func gridDropDestination(_ info: any NSDraggingInfo, folder: FolderModel) -> (url: URL, retargetToFolder: Bool, row: Int?) {
        let row = layout.itemIndex(at: collectionView.convert(info.draggingLocation, from: nil))
        let result = DropRetarget.destination(row: row ?? -1, onRow: row != nil, folder: folder)
        return (result.url, result.retargetToFolder, row)
    }

    func dropHighlightChanged() {
        reloadSelectionDrawing()
        scrollView.wantsLayer = true
        let ring = dropHighlight == .folder
        scrollView.effectiveAppearance.performAsCurrentDrawingAppearance {
            scrollView.layer?.borderColor = ring ? NSColor.selectedContentBackgroundColor.cgColor : nil
        }
        scrollView.layer?.borderWidth = ring ? 2 : 0
    }
}

/// The Icons grid's drop feedback.
enum GridDropHighlight: Equatable {
    case item(Int)
    case folder
}
