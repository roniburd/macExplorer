import AppKit
import Core

/// The menu bar (§5.3: every command is in it, so Help search finds them all). Command items are nil-targeted
/// `Selector(command.selectorName)` actions that follow the first responder (§5.6 step 5), carry the identifier
/// `macx.menu.<rawValue>`, and take their single key equivalent from the active bindings' primary (Settings ›
/// Shortcuts; System Settings › Keyboard › App Shortcuts still overrides it). Titles are matched in English by the scenario runner (`menu` steps).
@MainActor public enum MainMenuBuilder {
    /// Commands with no main-menu item. Esc (cancelOperation) is a key, not a menu command. Every other command has
    /// one, so a primary assigned in Settings › Shortcuts works (primaries fire only as menu key equivalents): the
    /// saved-search commands (also in the SEARCHES context menu, P3-11) and Download for Preview (also the preview
    /// pane's button, P3-12) included.
    static let notInMenu: Set<Command> = [.cancelOperation]

    public static func build() -> NSMenu {
        // Tabs come only from MacExplorer's own commands (⌘T, "+", Open in New Tab); AppKit must not add its
        // automatic tab items next to the Window menu's own.
        NSWindow.allowsAutomaticWindowTabbing = false
        let main = NSMenu(title: "MainMenu")
        for (title, id, items) in [
            ("MacExplorer", "app", appItems()), ("File", "file", fileItems()), ("Edit", "edit", editItems()),
            ("View", "view", viewItems()), ("Go", "go", goItems()), ("Window", "window", windowItems()),
            ("Help", "help", helpItems()),
        ] {
            main.addItem(submenu(L10n.string(title), id: id, items))
        }
        main.items.first { $0.identifier?.rawValue == "macx.menu.file" }?.submenu?.delegate = CloseItemTitler.shared
        return main
    }

    /// Installs `build()` as the app's main menu and registers its Services, Window and Help menus.
    public static func install(in app: NSApplication) {
        let menu = build()
        app.mainMenu = menu
        func top(_ id: String) -> NSMenu? { menu.items.first { $0.identifier?.rawValue == "macx.menu.\(id)" }?.submenu }
        app.servicesMenu = top("app")?.items.first { $0.identifier?.rawValue == "macx.menu.services" }?.submenu
        if let window = top("window") { app.windowsMenu = window }
        app.helpMenu = top("help")
    }

    /// KeyChord → NSMenuItem key equivalent. Shifted characters keep the unshifted key plus `.shift` (⌘⇧. is "." with
    /// [.command, .shift]); ⌫ is BS (0x08), Del is NSDeleteFunctionKey.
    static func keyEquivalent(for chord: KeyChord) -> (key: String, modifiers: NSEvent.ModifierFlags)? {
        func scalar(_ code: Int) -> String { String(Character(UnicodeScalar(UInt32(code))!)) }
        var modifiers: NSEvent.ModifierFlags = []
        if chord.modifiers.contains(.command) { modifiers.insert(.command) }
        if chord.modifiers.contains(.option) { modifiers.insert(.option) }
        if chord.modifiers.contains(.control) { modifiers.insert(.control) }
        if chord.modifiers.contains(.shift) { modifiers.insert(.shift) }
        let key: String
        switch chord.key {
        case .character(let c): key = c
        case .up: key = scalar(NSUpArrowFunctionKey)
        case .down: key = scalar(NSDownArrowFunctionKey)
        case .left: key = scalar(NSLeftArrowFunctionKey)
        case .right: key = scalar(NSRightArrowFunctionKey)
        case .returnKey: key = "\r"
        case .enter: key = "\u{3}"
        case .tab: key = "\t"
        case .escape: key = "\u{1b}"
        case .space: key = " "
        case .backspace: key = "\u{8}"
        case .forwardDelete: key = scalar(NSDeleteFunctionKey)
        case .function(let n):
            guard (1...20).contains(n) else { return nil }
            key = scalar(NSF1FunctionKey + n - 1)
        }
        return (key, modifiers)
    }

    // MARK: menus

    private static func appItems() -> [NSMenuItem] {
        let services = submenu(L10n.string("Services"), id: "services", [])
        return [
            standard("About MacExplorer", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            // AppDelegate implements macx_checkForUpdates: (disabled when no updater is configured).
            standard("Check for Updates…", UpdateCommands.checkForUpdates),
            // AppDelegate implements macx_installPreviousVersion: (disabled with the updater).
            standard("Install Previous Version…", UpdateCommands.installPreviousVersion),
            .separator(),
            // P1-30's AppDelegate implements macx_showSettings: (disabled until then).
            standard("Settings…", NSSelectorFromString("macx_showSettings:")),
            .separator(),
            services,
            .separator(),
            standard("Hide MacExplorer", #selector(NSApplication.hide(_:))),
            standard("Hide Others", #selector(NSApplication.hideOtherApplications(_:))),
            standard("Show All", #selector(NSApplication.unhideAllApplications(_:))),
            .separator(),
            standard("Quit MacExplorer", #selector(NSApplication.terminate(_:))),
        ]
    }

    private static func fileItems() -> [NSMenuItem] {
        [
            item(.newWindow), item(.newTab), item(.newFolder), item(.newTextFile), item(.newEmptyFile), .separator(),
            item(.open), item(.openInNewWindow), item(.openInNewTab), item(.quickLook), item(.showPackageContents), item(.openInTerminal), item(.revealInFinder),
            .separator(),
            item(.rename), item(.batchRename), item(.duplicate), item(.makeAlias), item(.makeSymlink),
            submenu(L10n.string("Compress"), id: "compress", [item(.compressZip), item(.compressAppleArchive)]), item(.extractHere), .separator(),
            item(.moveToTrash), item(.deletePermanently), .separator(),
            item(.share), item(.properties), .separator(),
            item(.saveSearch), .separator(),
            item(.eject), item(.removeFromFavorites), item(.renameSavedSearch), item(.removeSavedSearch), .separator(),
            item(.closeWindow),
        ]
    }

    private static func editItems() -> [NSMenuItem] {
        [
            item(.undo), item(.redo), .separator(),
            item(.cut), item(.copy), item(.paste), item(.moveItemHere), item(.copyAsPath), CopyPathMenu.submenuItem(), .separator(),
            item(.selectAll), item(.selectNone), item(.invertSelection),
        ]
    }

    /// SF Symbols for the View menu items that carry an icon: the
    /// view modes (matching the toolbar's view switcher), the submenu headers, the pane/visibility toggles, Search,
    /// Refresh and Full Screen. Keyed by identifier suffix (a Command raw value or a submenu id); the two standard
    /// AppKit items (Show Sidebar, Enter Full Screen) pass theirs to `standard`. Everything else stays text-only.
    static let viewMenuSymbols: [String: String] = [
        Command.viewAsDetails.rawValue: "list.bullet",
        Command.viewAsIcons.rawValue: "square.grid.2x2",
        Command.viewAsColumns.rawValue: "rectangle.split.3x1",
        "iconSize": "square.arrowtriangle.4.outward",
        "density": "line.3.horizontal",
        "sortBy": "arrow.up.arrow.down",
        "groupBy": "rectangle.3.group",
        Command.toggleHidden.rawValue: "eye",
        Command.toggleCommandBar.rawValue: "menubar.rectangle",
        Command.togglePreviewPane.rawValue: "sidebar.right",
        "search": "magnifyingglass",
        Command.refresh.rawValue: "arrow.clockwise",
    ]

    private static func viewItems() -> [NSMenuItem] {
        let items: [NSMenuItem] = [
            item(.viewAsDetails), item(.viewAsIcons), item(.viewAsColumns), .separator(),
            submenu(L10n.string("Icon Size"), id: "iconSize", [item(.iconSizeSmall), item(.iconSizeMedium), item(.iconSizeLarge)]),
            submenu(L10n.string("Density"), id: "density", [item(.densityCompact), item(.densityRegular), item(.densityComfortable)]),
            submenu(L10n.string("Sort By"), id: "sortBy", [
                item(.sortByName), item(.sortByDateModified), item(.sortBySize), item(.sortByKind), item(.sortByDateCreated),
                .separator(), item(.sortAscending), item(.sortDescending),
            ]),
            submenu(L10n.string("Group By"), id: "groupBy", [
                item(.groupByNone), .separator(),
                item(.groupByKind), item(.groupByDateModified), item(.groupBySize), item(.groupByName),
            ]),
            item(.toggleFolderSizes), .separator(),
            item(.useViewAsDefault), item(.applyViewToAllFolders), item(.resetFolderView),
            .separator(),
            item(.toggleHidden), item(.toggleCommandBar),
            standard("Show Sidebar", #selector(NSSplitViewController.toggleSidebar(_:)), symbol: "sidebar.left"),
            item(.togglePreviewPane), item(.showInPreview), item(.downloadForPreview),
            item(.previewZoomIn), item(.previewZoomOut), item(.previewActualSize),
            .separator(),
            submenu(L10n.string("Search"), id: "search", [
                item(.searchScopeThisFolder), item(.searchScopeSubfolders), item(.searchScopeThisMac), .separator(),
                item(.searchModeName), item(.searchModeContents), .separator(),
                item(.stopSearch),
            ]),
            .separator(),
            item(.refresh), .separator(),
            standard("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), symbol: "arrow.up.left.and.arrow.down.right"),
        ]
        let prefix = "macx.menu."
        for item in items {
            let key = item.identifier.map { String($0.rawValue.dropFirst(prefix.count)) }
            guard let key, let symbol = viewMenuSymbols[key] else { continue }
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        }
        return items
    }

    private static func goItems() -> [NSMenuItem] {
        [
            item(.back), item(.forward), item(.up), item(.openContainingFolder), .separator(),
            item(.focusAddressBar), item(.focusSearch), .separator(),
            item(.cycleFocusForward), item(.cycleFocusBackward), .separator(),
            item(.showCommandPalette),
        ]
    }

    private static func windowItems() -> [NSMenuItem] {
        [
            standard("Minimize", #selector(NSWindow.performMiniaturize(_:))),
            standard("Zoom", #selector(NSWindow.performZoom(_:))),
            .separator(),
            // NSWindow's own tab actions (Command.windowTabCommands); NSWindow validates and retitles them.
            item(.showTabBar), item(.showAllTabs), item(.previousTab), item(.nextTab),
            item(.moveTabToNewWindow), item(.mergeAllWindows),
            .separator(),
            item(.showOperations),
            .separator(),
            standard("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))),
        ]
    }

    private static func helpItems() -> [NSMenuItem] {
        var items: [NSMenuItem] = [
            standard("MacExplorer Help", #selector(NSApplication.showHelp(_:))),
            .separator(),
            standard("Report a Bug…", FeedbackActions.reportBugAction),
            standard("Request a Feature…", FeedbackActions.requestFeatureAction),
        ]
        if LayoutDebug.isEnabled {    // defaults write com.macexplorer.app macxLayoutDebug -bool YES
            items += [.separator(),
                      standard("Copy Layout Diagnostics", BrowserWindowController.copyLayoutDiagnosticsAction),
                      standard("Show Layout Log", BrowserWindowController.showLayoutLogAction)]
        }
        return items
    }

    // MARK: items

    /// A command item: nil target, `macx.menu.<raw>` identifier, the active primary.
    static func item(_ command: Command) -> NSMenuItem {
        let item = NSMenuItem(title: MainMenuTitles.title(command), action: Selector(command.selectorName), keyEquivalent: "")
        item.identifier = NSUserInterfaceItemIdentifier("macx.menu.\(command.rawValue)")
        if let chord = ActiveKeyBindings.current.primary(command) { setKeyEquivalent(of: item, to: chord) }
        return item
    }

    /// Rewrites the key equivalent of every command item in `menu` (recursively) from `bindings`. Never rebuilds.
    static func applyKeyEquivalents(_ bindings: KeyBindings, to menu: NSMenu) {
        let prefix = "macx.menu."
        for item in menu.items {
            if let submenu = item.submenu { applyKeyEquivalents(bindings, to: submenu) }
            guard let id = item.identifier?.rawValue, id.hasPrefix(prefix),
                  let command = Command(rawValue: String(id.dropFirst(prefix.count))) else { continue }
            setKeyEquivalent(of: item, to: bindings.primary(command))
        }
    }

    private static func setKeyEquivalent(of item: NSMenuItem, to chord: KeyChord?) {
        if let chord, let equivalent = keyEquivalent(for: chord) {
            item.keyEquivalent = equivalent.key
            item.keyEquivalentModifierMask = equivalent.modifiers
        } else {
            item.keyEquivalent = ""
            item.keyEquivalentModifierMask = []
        }
    }

    /// A non-command item. Its key equivalent, if any, comes from `KeyBindings.fixedMenuChords[title]` (all reserved,
    /// so no rebinding can shadow or take it).
    /// `symbol`, if given, is its SF Symbol image.
    private static func standard(_ title: String, _ action: Selector, symbol: String? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: L10n.string(title), action: action, keyEquivalent: "")
        if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        if let chord = KeyBindings.fixedMenuChords[title] {
            if chord == KeyChord(.character("/"), [.shift, .command]) {
                item.keyEquivalent = "?"                         // shown as ⌘?, the macOS Help convention
                item.keyEquivalentModifierMask = .command
            } else {
                setKeyEquivalent(of: item, to: chord)
            }
        }
        return item
    }

    /// Submenu identifiers ("macx.menu.file", "macx.menu.sortBy") never equal a Command raw value.
    private static func submenu(_ title: String, id: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: title)
        for child in items { menu.addItem(child) }
        item.submenu = menu
        item.identifier = NSUserInterfaceItemIdentifier("macx.menu.\(id)")
        return item
    }
}

/// Retitles File › Close Window / Close Tab for the key window when the File menu opens, so windows whose panes do
/// not validate it (Settings, Properties, the Operations panel) never show a stale "Close Tab" (P2-05).
@MainActor
final class CloseItemTitler: NSObject, NSMenuDelegate {
    static let shared = CloseItemTitler()

    func menuNeedsUpdate(_ menu: NSMenu) {
        let action = Selector(Command.closeWindow.selectorName)
        for item in menu.items where item.action == action {
            MenuValidation.updateTitle(of: item, command: .closeWindow, window: NSApplication.shared.keyWindow)
        }
    }
}
