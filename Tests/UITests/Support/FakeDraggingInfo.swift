import AppKit

/// A drag carrying file URLs on a private, uniquely named pasteboard (never the general or drag pasteboard), so a
/// drop target's `draggingEntered` / `performDragOperation` can run headless. Call `release()` when done.
@MainActor
final class FakeDraggingInfo: NSObject, @MainActor NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    let draggingSourceOperationMask: NSDragOperation

    init(fileURLs: [URL], sourceMask: NSDragOperation = [.copy, .move, .link, .generic]) {
        draggingPasteboard = NSPasteboard(name: NSPasteboard.Name("macx-tests-drag-\(UUID().uuidString)"))
        draggingPasteboard.clearContents()
        draggingPasteboard.writeObjects(fileURLs as [NSURL])
        draggingSourceOperationMask = sourceMask
    }

    func release() { draggingPasteboard.releaseGlobally() }

    var draggingDestinationWindow: NSWindow? { nil }
    /// Window coordinates of the pointer; tests set it over the item they drop onto.
    var draggingLocation: NSPoint = .zero
    var draggedImageLocation: NSPoint { .zero }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 0
    /// How many dragging items enumerateDraggingItems offers (default: one per URL), and the frames the
    /// destination set on them.
    var draggingItemCount: Int?
    private(set) var enumeratedFrames: [NSRect] = []
    func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?,
                                classes classArray: [AnyClass],
                                searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
                                using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {
        var stop: ObjCBool = false
        for index in 0..<(draggingItemCount ?? draggingPasteboard.pasteboardItems?.count ?? 0) {
            let item = NSDraggingItem(pasteboardWriter: NSPasteboardItem())
            block(item, index, &stop)
            enumeratedFrames.append(item.draggingFrame)
            if stop.boolValue { return }
        }
    }
    var springLoadingHighlight: NSSpringLoadingHighlight = .none
    func resetSpringLoading() {}
}
