import AppKit
import XCTest
@testable import CubeTerm
@testable import SwiftTerm

@MainActor
final class CopySelectionTests: XCTestCase {
    func testPlainDragCopiesOnReleaseAndShiftDragTurns() throws {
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
                   shift: Bool = false, clicks: Int = 1) throws {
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

        // Modifiers at mouse-down determine the whole gesture.
        terminal.allowMouseReporting = false
        try event(.leftMouseDown, col: 6)
        try event(.leftMouseDragged, col: 3, row: 1, shift: true)
        try event(.leftMouseDragged, col: 6, row: 1, shift: true)
        try event(.leftMouseUp, col: 6, row: 1, shift: true)
        XCTAssertEqual(board.string(forType: .string), "bravo\nsecond")
        XCTAssertFalse(terminal.allowMouseReporting)
        XCTAssertFalse(workspace.isDragging)
        terminal.allowMouseReporting = true

        // Each drag starts at its own mouse-down, even in a mouse-aware TUI.
        terminal.feed(text: "\u{1b}[?1003h\u{1b}[?1006h\u{1b}[>1s")
        try event(.leftMouseDown, col: 0, row: 1)
        try event(.leftMouseDragged, col: 6, row: 1)
        XCTAssertFalse(terminal.allowMouseReporting)
        try event(.leftMouseUp, col: 6, row: 1, shift: true)
        XCTAssertTrue(terminal.allowMouseReporting)
        XCTAssertEqual(board.string(forType: .string), "second")
        terminal.feed(text: "\u{1b}[?1003l\u{1b}[?1006l\u{1b}[>0s")

        try event(.leftMouseDown, col: 2, clicks: 2)
        try event(.leftMouseUp, col: 2, clicks: 2)
        XCTAssertEqual(board.string(forType: .string), "alpha")
        // A Shift-click should not extend the old selection or change the clipboard.
        try event(.leftMouseDown, col: 10, shift: true)
        try event(.leftMouseUp, col: 10, shift: true)
        XCTAssertEqual(terminal.getSelection(), "alpha")
        XCTAssertEqual(board.string(forType: .string), "alpha")

        // Releasing Shift early must not turn an in-progress rotation into a selection.
        try event(.leftMouseDown, col: 32, shift: true)
        try event(.leftMouseDragged, col: 18, shift: true)
        try event(.leftMouseDragged, col: 12)
        XCTAssertTrue(workspace.moved)
        try event(.leftMouseUp, col: 12)
        workspace.prepareForTyping()
        XCTAssertEqual(board.string(forType: .string), "alpha")
        XCTAssertEqual(workspace.pose.front, .right)
    }

    func testPlainSideClickTurnsButSideDragDoesNot() throws {
        _ = NSApplication.shared
        let size = CGSize(width: 720, height: 680)
        let window = CubeWindow(cubeSize: size)
        let workspace = WorkspaceView(frame: CGRect(origin: .zero, size: size))
        window.contentView = workspace
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        let side = try XCTUnwrap(workspace.projection.faces[.right]).center
        func mouse(_ type: NSEvent.EventType, at point: CGPoint) throws {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            window.sendEvent(event)
        }
        try mouse(.leftMouseDown, at: side)
        try mouse(.leftMouseDragged, at: CGPoint(x: side.x - 200, y: side.y))
        XCTAssertFalse(workspace.moved)
        try mouse(.leftMouseUp, at: side)
        XCTAssertFalse(workspace.isSettling)
        XCTAssertNil(workspace.panels[.right]?.session)
        try mouse(.leftMouseDown, at: side)
        try mouse(.leftMouseUp, at: side)
        workspace.prepareForTyping()
        XCTAssertEqual(workspace.pose.front, .right)
    }
}
