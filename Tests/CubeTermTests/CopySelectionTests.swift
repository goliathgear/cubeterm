import AppKit
import XCTest
@testable import CubeTerm
@testable import SwiftTerm

@MainActor
final class CopySelectionTests: XCTestCase {
    func testShiftDragCopiesOnReleaseAndPlainDragTurns() throws {
        _ = NSApplication.shared
        let size = CGSize(width: 690, height: 620)
        let window = CubeWindow(cubeSize: size)
        let workspace = WorkspaceView(frame: CGRect(origin: .zero, size: size))
        window.contentView = workspace
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        workspace.layoutSubtreeIfNeeded()
        let terminal = workspace.current
        window.makeFirstResponder(terminal)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        terminal.selectionPasteboard = board
        board.setString("previous clipboard", forType: .string)
        terminal.feed(text: "alpha bravo\r\nsecond line")

        func event(_ type: NSEvent.EventType, col: Int, row: Int = 0,
                   shift: Bool = true, clicks: Int = 1) throws {
            let cell = try XCTUnwrap(terminal.cellDimension)
            let point = CGPoint(x: (CGFloat(col) + 0.5) * cell.width,
                                y: terminal.bounds.height - (CGFloat(row) + 0.5) * cell.height)
            let mouse = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: terminal.convert(point, to: nil),
                modifierFlags: shift ? [.shift] : [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: clicks, pressure: 1))
            window.sendEvent(mouse)
        }

        try event(.leftMouseDown, col: 6)
        try event(.leftMouseDragged, col: 11)
        XCTAssertEqual(board.string(forType: .string), "previous clipboard")
        XCTAssertFalse(workspace.isDragging)
        try event(.leftMouseUp, col: 11)
        XCTAssertEqual(terminal.getSelection(), "bravo")
        XCTAssertEqual(board.string(forType: .string), "bravo")
        XCTAssertEqual(workspace.pose, CubePose())

        // Each Shift-drag should start at its own mouse-down, including in a mouse-aware TUI.
        terminal.feed(text: "\u{1b}[?1003h\u{1b}[?1006h\u{1b}[>1s")
        try event(.leftMouseDown, col: 0, row: 1)
        try event(.leftMouseDragged, col: 6, row: 1)
        try event(.leftMouseUp, col: 6, row: 1, shift: false)
        XCTAssertEqual(board.string(forType: .string), "second")
        terminal.feed(text: "\u{1b}[?1003l\u{1b}[?1006l\u{1b}[>0s")

        try event(.leftMouseDown, col: 2, shift: false, clicks: 2)
        try event(.leftMouseUp, col: 2, shift: false, clicks: 2)
        XCTAssertEqual(board.string(forType: .string), "alpha")
        try event(.leftMouseDown, col: 32, shift: false)
        try event(.leftMouseDragged, col: 12, shift: false)
        XCTAssertTrue(workspace.moved)
        try event(.leftMouseUp, col: 12, shift: false)
        workspace.prepareForTyping()
        XCTAssertEqual(board.string(forType: .string), "alpha")
        XCTAssertEqual(workspace.pose.front, .right)
    }
}
