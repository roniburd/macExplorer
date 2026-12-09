import AppKit

/// An image view that never takes a drop. NSImageView registers for file and image drops even when it isn't
/// editable, so an icon inside a list cell would be the drop target over its whole area and refuse the drop,
/// leaving only the label to let drops through to the list. Cells use this for their icons and badges.
final class PassiveImageView: NSImageView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        unregisterDraggedTypes()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        unregisterDraggedTypes()
    }
}
