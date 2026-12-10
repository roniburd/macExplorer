// Tests/UITests/DragDropTests.swift
import XCTest
import AppKit
import Darwin
import Synchronization
@testable import UI
import Core
import MacxFS

@MainActor
final class DragDropTests: XCTestCase {
    private func pasteboard(_ h: ContentTestHarness) -> NSPasteboard { NSPasteboard(name: NSPasteboard.Name(h.pasteboardName)) }

    func testDragPasteboardWritesEveryURLAndFilenames() async throws {
        let h = try await ContentTestHarness.make(self)
        let urls = try ["a", "b", "c"].map { try h.file($0) }
        let board = pasteboard(h)
        DragPasteboard.write(urls, secondary: false, to: board)
        let read = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        XCTAssertEqual(read?.map(\.standardizedFileURL), urls.map(\.standardizedFileURL), "one public.file-url item per URL")
        XCTAssertEqual(board.propertyList(forType: DragPasteboard.filenamesType) as? [String], urls.map(\.path))
        XCTAssertEqual(DragPasteboard.readURLs(from: board).map(\.path), urls.map(\.path))
        XCTAssertFalse(DragPasteboard.isSecondary(board))
    }

    func testDragPasteboardMarksSecondaryDrag() async throws {
        let h = try await ContentTestHarness.make(self)
        let board = pasteboard(h)
        DragPasteboard.write([try h.file("a")], secondary: true, to: board)
        XCTAssertTrue(DragPasteboard.isSecondary(board))
        XCTAssertEqual(DragPasteboard.secondaryType.rawValue, DropPolicy.secondaryDragType)
    }

    /// The ≤10k-in-300 ms budget (overview §4.4 decision) is measured by macx-bench's `pasteboard` metric (release
    /// build, same FileURLPasteboardItems path), not with wall time here: a debug build on a shared CI runner has no
    /// reliable timing. This test checks the structure that keeps it fast: above the eager limit the items are promised.
    func testDragPasteboardPromisesTenThousandAndReadsThemBack() async throws {
        let h = try await ContentTestHarness.make(self)
        let urls = (0..<10_000).map { h.url("f\($0).txt") }   // paths only; nothing is created
        XCTAssertGreaterThan(urls.count, FileURLPasteboardItems.eagerLimit, "exercises the promised (lazy) path")
        DragPasteboard.write(urls, secondary: false, to: pasteboard(h))
        XCTAssertEqual(pasteboard(h).pasteboardItems?.count, 10_000)
        XCTAssertEqual(DragPasteboard.readURLs(from: pasteboard(h)).map(\.path), urls.map(\.path), "promised items read back")
    }

    func testDragImagesShowEachItemWithItsNameAndNoBadge() async throws {
        let h = try await ContentTestHarness.make(self)
        let icon = h.context.icons.typeIcon(TypeRegistry.dataIndex, points: 16, scale: 2)
        let short = DragImageComposer.itemImage(icon: icon, name: "a.txt", style: .row(iconPoints: 16), height: 22, maxWidth: 320)
        let long = DragImageComposer.itemImage(icon: icon, name: String(repeating: "long name ", count: 10), style: .row(iconPoints: 16),
                                               height: 22, maxWidth: 320)
        XCTAssertEqual(short.size.height, 22, "a row image is as tall as the row")
        XCTAssertGreaterThan(short.size.width, 16, "icon and name")
        XCTAssertEqual(long.size.width, 320, "long names are cut at maxWidth")
        let grid = DragImageComposer.itemImage(icon: icon, name: "a.txt", style: .grid(iconPoints: 64), height: 110, maxWidth: 96)
        XCTAssertEqual(grid.size, NSSize(width: 96, height: 110), "a grid image is the item's size")
    }

    /// One image per item where the item is drawn, capped, so the selection moves as it is laid out (Finder style).
    func testDragImageLayoutKeepsItemPositionsAndGathersHiddenOnes() {
        let visible = NSRect(x: 0, y: 0, width: 600, height: 400)
        let frames = [NSRect(x: 0, y: 40, width: 600, height: 22), NSRect(x: 0, y: 62, width: 600, height: 22), .zero,
                      NSRect(x: 0, y: 50_000, width: 600, height: 22)]
        let pointer = NSPoint(x: 120, y: 50)
        let laidOut = DragSourceController.layout(count: frames.count, pointer: pointer, visible: visible, style: .row(iconPoints: 16),
                                                  frame: { frames[$0] }) { _, height, _ in NSImage(size: NSSize(width: 100, height: height)) }
        XCTAssertEqual(laidOut.count, 4)
        XCTAssertEqual(laidOut[0].frame, NSRect(x: 96, y: 40, width: 100, height: 22), "at its row, next to the pointer")
        XCTAssertEqual(laidOut[1].frame.minY, 62, "the next row below it")
        for index in [2, 3] {
            XCTAssertLessThan(abs(laidOut[index].frame.midY - pointer.y), 40, "item \(index) (collapsed / far away) stays near the pointer")
        }
        let grid = DragSourceController.layout(count: 1, pointer: pointer, visible: visible, style: .grid(iconPoints: 64),
                                               frame: { _ in NSRect(x: 200, y: 10, width: 96, height: 110) }) { _, height, width in
            NSImage(size: NSSize(width: width, height: height))
        }
        XCTAssertEqual(grid[0].frame, NSRect(x: 200, y: 10, width: 96, height: 110), "a grid item's image covers the item")
    }

    private func dragEvent() throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDragged, location: .zero, modifierFlags: [], timestamp: 0,
                                         windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    func testDragThatGetsNoSessionDoesNotBlockLaterDrags() async throws {
        let h = try await ContentTestHarness.make(self)
        let drag = DragSourceController(icons: h.context.icons)
        var starts = 0
        drag.startSession = { _, _, _, _ in starts += 1; return nil }
        let url = try h.file("a")
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        drag.begin(event: try dragEvent(), urls: [url], typeIndices: [TypeRegistry.dataIndex], view: view, frame: { _ in .zero },
                   secondary: false)
        XCTAssertEqual(starts, 1)
        XCTAssertFalse(drag.isDragging, "no session: not dragging")
        drag.begin(event: try dragEvent(), urls: [url], typeIndices: [TypeRegistry.dataIndex], view: view, frame: { _ in .zero },
                   secondary: false)
        XCTAssertEqual(starts, 2, "the next drag still starts")
    }

    func testSessionThatNeverReportsBackIsClearedByTheNextPress() async throws {
        let h = try await ContentTestHarness.make(self)
        let drag = DragSourceController(icons: h.context.icons)
        var starts = 0
        drag.startSession = { _, _, _, _ in starts += 1; return NSObject() }   // started, but AppKit never calls back
        let url = try h.file("a")
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        func begin() throws {
            drag.begin(event: try dragEvent(), urls: [url], typeIndices: [TypeRegistry.dataIndex], view: view,
                       frame: { _ in .zero }, secondary: false)
        }
        try begin()
        XCTAssertTrue(drag.isDragging)
        try begin()
        XCTAssertEqual(starts, 1, "one session per press")
        drag.pressBegan()
        XCTAssertFalse(drag.isDragging, "a new press means no drag of ours is running")
        try begin()
        XCTAssertEqual(starts, 2)
    }

    func testDetailsPressClearsAStaleDrag() async throws {
        let h = try await ContentTestHarness.make(self)
        try h.file("a")
        let folder = try await h.openFolder()
        let details = DetailsViewController(context: h.context)
        let window = try h.host(details)
        details.bind(folder)
        details.view.layoutSubtreeIfNeeded()
        details.dragSource.startSession = { _, _, _, _ in NSObject() }
        details.dragSource.begin(event: try dragEvent(), urls: [h.url("a")], typeIndices: [TypeRegistry.dataIndex],
                                 view: details.tableView, frame: { _ in .zero }, secondary: false)
        XCTAssertTrue(details.dragSource.isDragging)
        let press = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 5, y: 5), modifierFlags: [],
                                                     timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                     eventNumber: 0, clickCount: 1, pressure: 1))
        details.tableView.mouseDown(with: press)
        XCTAssertFalse(details.dragSource.isDragging)
        details.tableView.mouseUp(with: try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseUp, location: NSPoint(x: 5, y: 5), modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
    }

    func testALateEndFromAnOlderSessionDoesNotEndTheCurrentDrag() async throws {
        let h = try await ContentTestHarness.make(self)
        let drag = DragSourceController(icons: h.context.icons)
        let current = NSDraggingSession()
        drag.startSession = { _, _, _, _ in current }
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        drag.begin(event: try dragEvent(), urls: [try h.file("a")], typeIndices: [TypeRegistry.dataIndex], view: view,
                   frame: { _ in .zero }, secondary: false)
        XCTAssertTrue(drag.isDragging)
        drag.draggingSession(NSDraggingSession(), endedAt: .zero, operation: [])
        XCTAssertTrue(drag.isDragging, "an older session's endedAt isn't this drag's end")
        drag.draggingSession(current, endedAt: .zero, operation: [])
        XCTAssertFalse(drag.isDragging)
    }

    /// Starts a drag that never reports back on `drag`, so a later press must clear it.
    private func beginStaleDrag(_ drag: DragSourceController, _ h: ContentTestHarness, view: NSView) throws {
        drag.startSession = { _, _, _, _ in NSObject() }
        drag.begin(event: try dragEvent(), urls: [h.url("a")], typeIndices: [TypeRegistry.dataIndex], view: view,
                   frame: { _ in .zero }, secondary: false)
        XCTAssertTrue(drag.isDragging)
    }

    private func press(_ type: NSEvent.EventType, in window: NSWindow?, at point: NSPoint = NSPoint(x: 5, y: 5)) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                                         windowNumber: window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1,
                                         pressure: 1))
    }

    func testIconsPressesClearAStaleDrag() async throws {
        let h = try await ContentTestHarness.make(self)
        try h.file("a")
        let folder = try await h.openFolder()
        let icons = IconsViewController(context: h.context)
        let window = try h.host(icons)
        icons.bind(folder)
        icons.view.layoutSubtreeIfNeeded()
        // On the item: a press on empty space would start a rubber band, which tracks events until a real release.
        let frame = icons.layout.frame(forItem: 0)
        let item = icons.collectionView.convert(NSPoint(x: frame.midX, y: frame.midY), to: nil)
        try beginStaleDrag(icons.dragSource, h, view: icons.collectionView)
        icons.collectionView.mouseDown(with: try press(.leftMouseDown, in: window, at: item))
        XCTAssertFalse(icons.dragSource.isDragging, "a left press")
        icons.collectionView.mouseUp(with: try press(.leftMouseUp, in: window, at: item))
        try beginStaleDrag(icons.dragSource, h, view: icons.collectionView)
        icons.collectionView.rightMouseDown(with: try press(.rightMouseDown, in: window, at: item))
        XCTAssertFalse(icons.dragSource.isDragging, "a right press")
    }

    func testColumnsPressesClearAStaleDrag() async throws {
        try requireGUISession()
        let h = try await ContentTestHarness.make(self)
        try h.file("a")
        let controller = ColumnsViewController(context: h.context)
        let window = try h.host(controller)
        let env = h.environment
        let chain = ColumnChain(root: h.url("")) { url in env.makeFolderModel(url) }
        addTeardownBlock { @MainActor in chain.close() }
        controller.bindChain(chain)
        try await h.waitUntil("root listed") { chain.models[0].state == .complete }
        let column = try XCTUnwrap(controller.columnControllers.first)
        let rect = column.tableView.rect(ofRow: 0)
        let row = column.tableView.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
        try beginStaleDrag(column.dragSource, h, view: column.tableView)
        column.tableView.mouseDown(with: try press(.leftMouseDown, in: window, at: row))
        XCTAssertFalse(column.dragSource.isDragging, "a left press")
        column.tableView.mouseUp(with: try press(.leftMouseUp, in: window, at: row))
        try beginStaleDrag(column.dragSource, h, view: column.tableView)
        column.tableView.rightMouseDown(with: try press(.rightMouseDown, in: window, at: row))
        XCTAssertFalse(column.dragSource.isDragging, "a right press")
    }

    func testSidebarRightPressClearsAStaleDrag() async throws {
        let h = try await SidebarHarness.make(self) { try $0.dir("a") }
        let drag = h.sidebar.dragSource
        drag.startSession = { _, _, _, _ in NSObject() }
        drag.begin(event: try dragEvent(), urls: [h.url("a")], typeIndices: [TypeRegistry.folderIndex], view: h.outline,
                   frame: { _ in .zero }, secondary: true)
        XCTAssertTrue(drag.isDragging)
        h.outline.rightMouseDown(with: try press(.rightMouseDown, in: h.outline.window))
        XCTAssertFalse(drag.isDragging)
        h.outline.presentMenu = { _, _, _ in }
        h.outline.rightMouseUp(with: try press(.rightMouseUp, in: h.outline.window))
    }

    func testRightDragTrackerThreshold() {
        var tracker = RightDragTracker()
        tracker.rightMouseDown(at: NSPoint(x: 10, y: 10))
        XCTAssertEqual(tracker.rightMouseDragged(to: NSPoint(x: 12, y: 11)), .none)
        XCTAssertEqual(tracker.rightMouseUp(at: NSPoint(x: 12, y: 11)), .showMenu(at: NSPoint(x: 10, y: 10)), "small wobble → menu")
        tracker.rightMouseDown(at: NSPoint(x: 10, y: 10))
        XCTAssertEqual(tracker.rightMouseDragged(to: NSPoint(x: 14, y: 10)), .beginDrag)
        XCTAssertEqual(tracker.rightMouseDragged(to: NSPoint(x: 30, y: 10)), .none, "only one drag per press")
        XCTAssertEqual(tracker.rightMouseUp(at: NSPoint(x: 30, y: 10)), .none, "no menu after a drag")
        XCTAssertEqual(tracker.rightMouseUp(at: .zero), .none, "up without down")
    }

    /// Slice Review Focus 4.
    func testDropOnFileOrPackageRowTargetsCurrentFolder() async throws {
        let h = try await ContentTestHarness.make(self)
        try h.dir("folder"); try h.file("file.txt"); try h.dir("Fake.app/Contents")
        let folder = try await h.openFolder()
        func destination(_ name: String, onRow: Bool = true) throws -> DropRetarget.Result {
            DropRetarget.destination(row: try XCTUnwrap(folder.row(named: name)), onRow: onRow, folder: folder)
        }
        XCTAssertEqual(try destination("folder"), DropRetarget.Result(url: folder.url(atRow: folder.row(named: "folder")!), retargetToFolder: false))
        XCTAssertEqual(try destination("file.txt"), DropRetarget.Result(url: folder.directory, retargetToFolder: true))
        XCTAssertEqual(try destination("Fake.app"), DropRetarget.Result(url: folder.directory, retargetToFolder: true), "packages are files (§5.7)")
        XCTAssertEqual(try destination("folder", onRow: false), DropRetarget.Result(url: folder.directory, retargetToFolder: true),
                       "between rows → the displayed folder")
        XCTAssertEqual(DropRetarget.destination(row: -1, onRow: true, folder: folder).url, folder.directory)
    }

    func testSpringLoadingOnlyForFolders() {
        XCTAssertTrue(SpringLoadPolicy.opens(.directory))
        for kind in [Kind.package, .file, .symlink, .alias, .other] { XCTAssertFalse(SpringLoadPolicy.opens(kind), "\(kind)") }
    }

    func testDropDestinationResolver() async throws {
        let h = try await ContentTestHarness.make(self)
        try h.dir("sub"); try h.file("a.txt")
        let folder = try await h.openFolder()
        XCTAssertEqual(DropDestinationResolver.resolve("", folder: folder, favorites: []), folder.directory)
        XCTAssertEqual(DropDestinationResolver.resolve("sub", folder: folder, favorites: [])?.lastPathComponent, "sub")
        XCTAssertEqual(DropDestinationResolver.resolve("a.txt", folder: folder, favorites: []), folder.directory)
        XCTAssertNil(DropDestinationResolver.resolve("missing", folder: folder, favorites: []))
        let favorite = Favorite(bookmark: Data(), displayName: "Fav", lastKnownPath: h.url("sub").path)
        XCTAssertEqual(DropDestinationResolver.resolve("sidebar:Fav", folder: folder, favorites: [favorite])?.path, h.url("sub").path)
        let root = URL(filePath: "/", directoryHint: .isDirectory)
        let dir = URL(filePath: "/Users/x/dev", directoryHint: .isDirectory)
        XCTAssertEqual(DropDestinationResolver.crumbURL(0, of: dir, volumeRoot: root)?.path, "/")
        XCTAssertEqual(DropDestinationResolver.crumbURL(2, of: dir, volumeRoot: root)?.path, "/Users/x")
        XCTAssertEqual(DropDestinationResolver.crumbURL(3, of: dir, volumeRoot: root)?.standardizedFileURL, dir.standardizedFileURL)
        XCTAssertNil(DropDestinationResolver.crumbURL(4, of: dir, volumeRoot: root))
    }

    func testDropChoiceMapping() {
        let src = [URL(filePath: "/s/a")]
        let dst = URL(filePath: "/d", directoryHint: .isDirectory)
        XCTAssertEqual(DropChoice.copy.jobKind(sources: src, destination: dst), .copy(sources: src, destination: dst))
        XCTAssertEqual(DropChoice.move.jobKind(sources: src, destination: dst), .move(sources: src, destination: dst))
        XCTAssertEqual(DropChoice.alias.jobKind(sources: src, destination: dst), .alias(sources: src, destination: dst))
        XCTAssertEqual(DropChoice.symlink.jobKind(sources: src, destination: dst), .symlink(sources: src, destination: dst))
        XCTAssertNil(DropChoice.cancel.jobKind(sources: src, destination: dst))
        XCTAssertEqual(DropTarget.dragOperation(.copy), .copy)
        XCTAssertEqual(DropTarget.dragOperation(.move), .move)
        XCTAssertEqual(DropTarget.dragOperation(.alias), .link)
        XCTAssertEqual(DropTarget.dragOperation(.menu), .generic)
        XCTAssertEqual(DropTarget.dragOperation(.none), [])
        XCTAssertNil(DropChoice(menuChoice: DragOperation.none))
        XCTAssertEqual(DropChoice(menuChoice: .alias), .alias)
    }

    func testDropMenuTitles() {
        let menu = DropMenu.makeMenu { _ in }
        XCTAssertEqual(menu.items.map { $0.isSeparatorItem ? "-" : $0.title },
                       ["Copy Here", "Move Here", "Create Alias Here", "Create Symbolic Link Here", "-", "Cancel"])
    }

    func testRunMoveOnSameVolume() async throws {
        let h = try await ContentTestHarness.make(self)
        try h.file("a.txt"); try h.dir("sub")
        let drops = DropTarget(context: h.context)
        let op = drops.operation(sources: [h.url("a.txt")], destination: h.url("sub"), modifiers: [], secondary: false)
        XCTAssertEqual(op, .move, "same volume moves by default")
        XCTAssertEqual(drops.operation(sources: [h.url("a.txt")], destination: h.url("sub"), modifiers: .option, secondary: false), .copy)
        XCTAssertTrue(drops.run(op, sources: [h.url("a.txt")], destination: h.url("sub"), menuAt: .zero, in: nil))
        try await h.waitUntil("moved") { h.exists("sub/a.txt") && !h.exists("a.txt") }
    }

    func testSelfOrDescendantDropIsRefused() async throws {
        let h = try await ContentTestHarness.make(self)
        try h.dir("A/sub")
        let drops = DropTarget(context: h.context)
        XCTAssertEqual(drops.operation(sources: [h.url("A")], destination: h.url("A/sub"), modifiers: [], secondary: false), .none)
        XCTAssertEqual(drops.operation(sources: [h.url("A")], destination: h.url("A"), modifiers: .option, secondary: false), .none)
        XCTAssertFalse(drops.run(.none, sources: [h.url("A")], destination: h.url("A/sub"), menuAt: .zero, in: nil))
    }

    func testMenuDropRunsChosenSymlink() async throws {
        let h = try await ContentTestHarness.make(self)
        try h.file("a.txt"); try h.dir("sub")
        let drops = DropTarget(context: h.context)
        drops.presentMenu = { _, _ in .symlink }
        let op = drops.operation(sources: [h.url("a.txt")], destination: h.url("sub"), modifiers: [], secondary: true)
        XCTAssertEqual(op, .menu, "right-drag → drop menu")
        XCTAssertTrue(drops.run(op, sources: [h.url("a.txt")], destination: h.url("sub"), menuAt: .zero, in: NSView()))
        try await h.waitUntil("symlink created") {
            (try? FileManager.default.contentsOfDirectory(atPath: h.url("sub").path))?.isEmpty == false
        }
        let made = try XCTUnwrap(try FileManager.default.contentsOfDirectory(atPath: h.url("sub").path).first)
        let info = try XCTUnwrap(h.lstatInfo("sub/\(made)"))
        XCTAssertEqual(info.st_mode & S_IFMT, S_IFLNK)
        XCTAssertTrue(h.exists("a.txt"), "the source stays")
    }

    func testMenuDropCancelDoesNothing() async throws {
        let h = try await ContentTestHarness.make(self)
        try h.file("a.txt"); try h.dir("sub")
        let drops = DropTarget(context: h.context)
        drops.presentMenu = { _, _ in nil }
        XCTAssertFalse(drops.run(.menu, sources: [h.url("a.txt")], destination: h.url("sub"), menuAt: .zero, in: NSView()))
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(h.exists("a.txt"))
        XCTAssertFalse(h.exists("sub/a.txt"))
    }

    func testScenarioDropHookMovesIntoFolder() async throws {
        let h = try await ContentTestHarness.make(self)
        try h.file("a.txt"); try h.dir("sub")
        let browser = try await h.openBrowserWindow()
        await browser.probePerformDrop(sources: [h.url("a.txt")], onto: "sub", modifiers: [], secondary: false, menuChoice: nil)
        try await h.waitUntil("moved by the probe") { h.exists("sub/a.txt") && !h.exists("a.txt") }
    }

    func testScenarioDropSecondaryUsesMenuChoice() async throws {
        let h = try await ContentTestHarness.make(self)
        try h.file("a.txt"); try h.dir("sub")
        let browser = try await h.openBrowserWindow()
        await browser.probePerformDrop(sources: [h.url("a.txt")], onto: "sub", modifiers: [], secondary: true, menuChoice: .copy)
        try await h.waitUntil("copied by the probe") { h.exists("sub/a.txt") }
        XCTAssertTrue(h.exists("a.txt"))
    }

    /// Answers conflicts only once the test opens it, like a user looking at the sheet; records that it was asked.
    private final class GatedInteraction: FileOpInteraction {
        let inner = ScriptedInteraction(conflicts: [.one(.keepBoth)])
        private let state = Mutex<(asked: Bool, open: Bool, waiting: [CheckedContinuation<Void, Never>])>((false, false, []))

        var asked: Bool { state.withLock { $0.asked } }
        var isOpen: Bool { state.withLock { $0.open } }

        func open() {
            let waiting = state.withLock { s -> [CheckedContinuation<Void, Never>] in
                s.open = true
                defer { s.waiting = [] }
                return s.waiting
            }
            for c in waiting { c.resume() }
        }

        func resolveConflict(_ conflict: ConflictInfo, job: JobSnapshot) async -> ConflictResolution {
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                let resume = state.withLock { s -> Bool in
                    s.asked = true
                    if s.open { return true }
                    s.waiting.append(c)
                    return false
                }
                if resume { c.resume() }
            }
            return await inner.resolveConflict(conflict, job: job)
        }
        func resolveError(_ error: FileOpError, job: JobSnapshot) async -> ErrorResolution { .skip }
        func confirmInsufficientSpace(_ shortfall: SpaceShortfall, job: JobSnapshot) async -> Bool { false }
        func confirmPermanentDeleteWithoutTrash(_ urls: [URL], job: JobSnapshot) async -> Bool { false }
    }

    /// QA round 1: the scenario drop step returns once the job is started, so a later answerConflict step can run.
    /// The answer is held by a gate the test opens only after the drop step has returned, so the step provably did
    /// not wait for it (no wall-clock comparison).
    func testScenarioDropReturnsWhileTheJobAsksAQuestion() async throws {
        let h = try await ContentTestHarness.make(self)
        try h.file("a.txt"); try h.file("sub/a.txt")
        let interaction = GatedInteraction()
        h.environment.interaction.setTarget(interaction)
        defer { interaction.open() }   // never leave the job suspended on a failed assertion
        let browser = try await h.openBrowserWindow()
        // If the drop step wrongly waited for the answer it would never return; this opens the gate after a generous
        // deadline so that regression fails the assertion below instead of hanging the run.
        let watchdog = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
            interaction.open()
        }
        await browser.probePerformDrop(sources: [h.url("a.txt")], onto: "sub", modifiers: [], secondary: false, menuChoice: nil)
        watchdog.cancel()
        XCTAssertFalse(interaction.isOpen, "the drop step returned without waiting for the conflict answer")
        XCTAssertTrue(h.exists("a.txt"), "the drop step returned before the conflict was answered")
        try await h.waitUntil("the job asked about the conflict") { interaction.asked }
        XCTAssertTrue(h.exists("a.txt"), "nothing moves until the question is answered")
        interaction.open()
        try await h.waitUntil("kept both") { h.exists("sub/a 2.txt") && !h.exists("a.txt") }
    }

    // MARK: Icons grid as a drop destination (the grid is not isSelectable, so it handles drops itself)

    private func hostIcons(_ h: ContentTestHarness) async throws -> (IconsViewController, FolderModel) {
        try h.dir("Dest"); for name in ["a.txt", "b.txt", "c.txt"] { try h.file(name) }
        let folder = try await h.openFolder()
        let icons = IconsViewController(context: h.context)
        icons.dropTarget = DropTarget(context: h.context)
        try h.host(icons, size: NSSize(width: 620, height: 500))
        icons.bind(folder)
        icons.view.layoutSubtreeIfNeeded()
        return (icons, folder)
    }

    private func windowPoint(ofItem row: Int, in icons: IconsViewController) -> NSPoint {
        let frame = icons.layout.frame(forItem: row)
        return icons.collectionView.convert(NSPoint(x: frame.midX, y: frame.midY), to: nil)
    }

    func testIconsGridAcceptsDropOntoAFolderItem() async throws {
        let h = try await ContentTestHarness.make(self)
        let (icons, folder) = try await hostIcons(h)
        let info = FakeDraggingInfo(fileURLs: [h.url("a.txt"), h.url("b.txt")])
        defer { info.release() }
        info.draggingLocation = windowPoint(ofItem: try XCTUnwrap(folder.row(named: "Dest")), in: icons)
        XCTAssertEqual(icons.collectionView.draggingEntered(info), .move)
        XCTAssertEqual(icons.collectionView.draggingUpdated(info), .move)
        XCTAssertEqual(icons.dropHighlight, .item(try XCTUnwrap(folder.row(named: "Dest"))))
        XCTAssertEqual(info.numberOfValidItemsForDrop, 2)
        XCTAssertTrue(icons.collectionView.performDragOperation(info))
        icons.collectionView.concludeDragOperation(info)
        XCTAssertNil(icons.dropHighlight, "the highlight goes with the drag")
        try await h.waitUntil("moved into Dest") {
            h.exists("Dest/a.txt") && h.exists("Dest/b.txt") && !h.exists("a.txt") && !h.exists("b.txt")
        }
    }

    /// Finder's cue before a spring-loaded folder opens: it flashes (AppKit's emphasized highlight).
    func testIconsGridFlashesAFolderBeforeItSpringsOpen() async throws {
        let h = try await ContentTestHarness.make(self)
        let (icons, folder) = try await hostIcons(h)
        let info = FakeDraggingInfo(fileURLs: [h.url("a.txt")])
        defer { info.release() }
        info.draggingLocation = windowPoint(ofItem: try XCTUnwrap(folder.row(named: "Dest")), in: icons)
        _ = icons.collectionView.draggingUpdated(info)
        info.springLoadingHighlight = .emphasized
        icons.collectionView.springLoadingHighlightChanged(info)
        XCTAssertTrue(icons.springLoadingOpens)
        info.springLoadingHighlight = .standard
        icons.collectionView.springLoadingHighlightChanged(info)
        XCTAssertFalse(icons.springLoadingOpens)
        info.springLoadingHighlight = .emphasized
        icons.collectionView.springLoadingHighlightChanged(info)
        icons.collectionView.draggingExited(info)
        XCTAssertFalse(icons.springLoadingOpens, "leaving ends the flash")
    }

    func testIconsGridRefusesMovingItemsIntoTheirOwnFolder() async throws {
        let h = try await ContentTestHarness.make(self)
        let (icons, folder) = try await hostIcons(h)
        let info = FakeDraggingInfo(fileURLs: [h.url("a.txt"), h.url("b.txt")])
        defer { info.release() }
        info.draggingLocation = windowPoint(ofItem: try XCTUnwrap(folder.row(named: "c.txt")), in: icons)
        XCTAssertEqual(icons.collectionView.draggingUpdated(info), [], "over a file → the displayed folder, where they already are")
        XCTAssertNil(icons.dropHighlight)
        XCTAssertEqual(info.numberOfValidItemsForDrop, 2, "a refused drop keeps the badge's count (0 would show 0)")
        icons.collectionView.draggingExited(info)
    }

    func testIconsGridHighlightsTheWholeFolderForADropFromElsewhere() async throws {
        let h = try await ContentTestHarness.make(self)
        try h.dir("Other"); try h.file("Other/x.txt")
        let (icons, folder) = try await hostIcons(h)
        let info = FakeDraggingInfo(fileURLs: [h.url("Other/x.txt")])
        defer { info.release() }
        info.draggingLocation = windowPoint(ofItem: try XCTUnwrap(folder.row(named: "c.txt")), in: icons)
        XCTAssertEqual(icons.collectionView.draggingUpdated(info), .move)
        XCTAssertEqual(icons.dropHighlight, .folder)
        icons.collectionView.draggingExited(info)
        XCTAssertNil(icons.dropHighlight)
    }

    // MARK: nothing inside a cell takes a drop away from its list

    /// NSImageView registers for file and image drops even when it isn't editable, so an icon inside a cell became
    /// the drop target over its whole area and refused the drop: only the label let drops through to the list.
    func testNoViewInsideAListCellIsADropTarget() {
        func registered(_ view: NSView) -> [String] {
            let own = view.registeredDraggedTypes.isEmpty ? [] : ["\(type(of: view)): \(view.registeredDraggedTypes.count) types"]
            return own + view.subviews.flatMap(registered)
        }
        let item = IconItem()
        item.loadView()
        XCTAssertEqual(registered(item.view), [], "Icons item")
        XCTAssertEqual(registered(NameCellView()), [], "Details name cell")
        XCTAssertEqual(registered(ColumnCellView()), [], "Columns cell")
        XCTAssertEqual(registered(SidebarCellView(header: false)), [], "sidebar cell")
    }

    // MARK: native-first gather (Finder style)

    func testGrabbedItemLeadsTheDrag() {
        XCTAssertEqual(DragSourceController.leaderFirst(IndexSet([2, 5, 80, 90]), leader: 80), [80, 2, 5, 90])
        XCTAssertEqual(DragSourceController.leaderFirst(IndexSet([2, 5]), leader: 7), [2, 5], "a leader outside the drag is ignored")
        XCTAssertEqual(DragSourceController.leaderFirst(IndexSet([2, 5]), leader: nil), [2, 5])
    }

    func testIconsDragImagesTheGrabbedItemFirstEvenPastTheImageLimit() async throws {
        let h = try await ContentTestHarness.make(self)
        for i in 0..<100 { try h.file(String(format: "f%03d.txt", i)) }
        let folder = try await h.openFolder()
        let drag = DragSourceController(icons: h.context.icons)
        var items: [NSDraggingItem] = []
        drag.startSession = { _, started, _, _ in items = started; return NSObject() }
        drag.reduceMotion = { false }
        let view = FlippedView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        drag.begin(event: try dragEvent(), rows: IndexSet(0..<100), source: folder, view: view,
                   rowFrame: { NSRect(x: 0, y: CGFloat($0) * 20, width: 96, height: 110) }, secondary: false,
                   style: .grid(iconPoints: 64), leader: 90)
        XCTAssertEqual(items.count, DragSourceController.imagedItemLimit)
        XCTAssertEqual((items.first?.item as? URL)?.lastPathComponent, "f090.txt", "the grabbed item leads")
        let keys = items[0].imageComponents?.map(\.key) ?? []
        XCTAssertEqual(keys, [.icon, .label], "icons and names are separate so the pile shows icons only")
        let icon = try XCTUnwrap(items[0].imageComponents?.first)
        XCTAssertEqual(icon.frame.minY, 4, "top-down in a flipped view")
        XCTAssertTrue(drag.allowsPile)
    }

    func testPileLatchGathersAShortWayIntoTheDragAndStays() {
        let start = NSPoint(x: 100, y: 100)
        XCTAssertFalse(PileLatch.piled(false, pointer: NSPoint(x: 120, y: 120), start: start), "28 pt: still lifting")
        XCTAssertTrue(PileLatch.piled(false, pointer: NSPoint(x: 140, y: 100), start: start), "40 pt: pile")
        XCTAssertTrue(PileLatch.piled(true, pointer: start, start: start), "back at the start: still a pile")
    }

    func testPileChangeReportsOnlyTheSwitch() async throws {
        let h = try await ContentTestHarness.make(self)
        let drag = DragSourceController(icons: h.context.icons)
        drag.startSession = { _, _, _, _ in NSObject() }
        drag.reduceMotion = { false }
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        drag.begin(event: try dragEvent(), urls: [try h.file("a"), try h.file("b")], typeIndices: [TypeRegistry.dataIndex], view: view,
                   frame: { _ in .zero }, secondary: false, style: .grid(iconPoints: 64))
        XCTAssertNil(drag.pileChange(at: NSPoint(x: 0, y: 0)), "the first move sets the start")
        XCTAssertNil(drag.pileChange(at: NSPoint(x: 10, y: 0)))
        XCTAssertEqual(drag.pileChange(at: NSPoint(x: 50, y: 0)), true)
        XCTAssertNil(drag.pileChange(at: NSPoint(x: 0, y: 0)), "stays a pile")
    }

    func testNoPileForListRowsRemoteDragsOrReduceMotion() async throws {
        let h = try await ContentTestHarness.make(self)
        let url = try h.file("a")
        let drag = DragSourceController(icons: h.context.icons)
        drag.startSession = { _, _, _, _ in NSObject() }
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        drag.reduceMotion = { false }
        drag.begin(event: try dragEvent(), urls: [url], typeIndices: [TypeRegistry.dataIndex], view: view, frame: { _ in .zero },
                   secondary: false, style: .row(iconPoints: 16))
        XCTAssertFalse(drag.allowsPile, "list rows keep their layout")
        drag.pressBegan()
        drag.reduceMotion = { true }
        drag.begin(event: try dragEvent(), urls: [url], typeIndices: [TypeRegistry.dataIndex], view: view, frame: { _ in .zero },
                   secondary: false, style: .grid(iconPoints: 64))
        XCTAssertFalse(drag.allowsPile, "Reduce Motion: no gathering")
        XCTAssertNil(drag.pileChange(at: NSPoint(x: 10_000, y: 10_000)))
    }

    func testDropOntoAFolderFliesTheImagesIntoItsIconTouchingAtMostTheImagedItems() async throws {
        let h = try await ContentTestHarness.make(self)
        let (icons, folder) = try await hostIcons(h)
        let info = FakeDraggingInfo(fileURLs: [h.url("a.txt"), h.url("b.txt")])
        defer { info.release() }
        info.draggingItemCount = 500
        let dest = try XCTUnwrap(folder.row(named: "Dest"))
        info.draggingLocation = windowPoint(ofItem: dest, in: icons)
        XCTAssertEqual(icons.collectionView.draggingUpdated(info), .move)
        XCTAssertTrue(icons.collectionView.prepareForDragOperation(info))
        XCTAssertTrue(info.animatesToDestination)
        XCTAssertTrue(icons.collectionView.performDragOperation(info))
        XCTAssertEqual(info.enumeratedFrames.count, DragSourceController.imagedItemLimit)
        XCTAssertEqual(Set(info.enumeratedFrames), [icons.folderIconTarget(dest)])
        XCTAssertTrue(icons.layout.frame(forItem: dest).contains(icons.folderIconTarget(dest)))
        try await h.waitUntil("moved into Dest") { h.exists("Dest/a.txt") && h.exists("Dest/b.txt") }
    }

    func testDropIntoTheDisplayedFolderDoesNotFlyAnywhere() async throws {
        let h = try await ContentTestHarness.make(self)
        try h.dir("Other"); try h.file("Other/x.txt")
        let (icons, folder) = try await hostIcons(h)
        let info = FakeDraggingInfo(fileURLs: [h.url("Other/x.txt")])
        defer { info.release() }
        info.draggingLocation = windowPoint(ofItem: try XCTUnwrap(folder.row(named: "c.txt")), in: icons)
        XCTAssertEqual(icons.collectionView.draggingUpdated(info), .move)
        XCTAssertTrue(icons.collectionView.prepareForDragOperation(info))
        XCTAssertFalse(info.animatesToDestination)
        XCTAssertTrue(icons.collectionView.performDragOperation(info))
        XCTAssertEqual(info.enumeratedFrames, [])
        try await h.waitUntil("moved") { h.exists("x.txt") }
    }
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
