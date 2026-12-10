import XCTest
import AppKit
@testable import UI
import MacxFixtures

/// Layout debugging (LayoutDebug): the reports name a control drawn narrower than it needs, and the log is written
/// only while debugging is on.
@MainActor
final class LayoutDebugTests: XCTestCase {
    private var savedEnabled = false
    private var savedURL: URL?

    override func setUp() async throws {
        savedEnabled = LayoutDebug.isEnabled
        savedURL = LayoutDebug.logURL
    }

    override func tearDown() async throws {
        LayoutDebug.isEnabled = savedEnabled
        LayoutDebug.logURL = savedURL
    }

    func testCommandBarReportMarksOnlyTheSqueezedButton() throws {
        let bar = CommandBarView()
        bar.frame = NSRect(x: 0, y: 0, width: bar.titledWidth + 100, height: 28)
        bar.layoutSubtreeIfNeeded()
        XCTAssertTrue(try XCTUnwrap(bar.layoutReport.first).hasSuffix("nothing squeezed"), bar.layoutReport.joined(separator: "\n"))

        let cut = try XCTUnwrap(bar.button(for: .cut))
        cut.frame.size.width = 10                     // what Auto Layout does to a titled button when the bar is short
        let report = bar.layoutReport
        XCTAssertTrue(try XCTUnwrap(report.first).hasSuffix("1 SQUEEZED"), report.joined(separator: "\n"))
        let line = try XCTUnwrap(report.first { $0.contains("SQUEEZED by") })
        XCTAssertTrue(line.trimmingCharacters(in: .whitespaces).hasPrefix("Cut"), line)
        XCTAssertTrue(line.contains("imageLeading x=") && line.contains(" w=10 "), line)
    }

    func testTreeMarksAControlNarrowerThanItsTitle() {
        let button = NSButton(title: "Rename", target: nil, action: nil)
        button.frame = NSRect(x: 0, y: 0, width: 8, height: 20)
        let line = LayoutDebug.describeTree(button).joined()
        XCTAssertTrue(line.contains("title=\"Rename\""), line)
        XCTAssertTrue(line.contains("SQUEEZED by"), line)
    }

    func testRecordWritesTheLogOnlyWhileEnabled() throws {
        let sandbox = try Sandbox()
        addTeardownBlock { sandbox.destroy() }
        let url = sandbox.root.appending(path: "Logs/layout.log")
        LayoutDebug.logURL = url

        LayoutDebug.isEnabled = false
        LayoutDebug.record("off")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))

        LayoutDebug.isEnabled = true
        LayoutDebug.record("first\nsecond")
        LayoutDebug.record("third")
        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.map { $0.split(separator: " ").last.map(String.init) }, ["first", "second", "third"])
    }
}
