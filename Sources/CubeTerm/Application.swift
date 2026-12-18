import AppKit

@MainActor
final class CubeWindow: NSWindow {
    var workspace: WorkspaceView? { contentView as? WorkspaceView }
    private var press: NSEvent?
    private var optionKey: UInt16?
    private struct SelectionDrag {
        let terminal: ShellSession
        let previousMouseReporting: Bool
        var startNewRange: Bool
    }
    private var selection: SelectionDrag?

    private func endSelection() {
        guard let selection else { return }
        selection.terminal.allowMouseReporting = selection.previousMouseReporting
        self.selection = nil
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    convenience init(cubeSize size: CGSize) {
        self.init(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .miniaturizable],
                  backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovableByWindowBackground = false
        isReleasedWhenClosed = false
    }

    // AppKit can dispatch a menu shortcut before sendEvent gets the key-down.
    // Resolve the destination first, even if the old face still has focus.
    @objc func paste(_ sender: Any) {
        guard let workspace, workspace.sessionSwitcher == nil, !workspace.isDragging, selection == nil else { return }
        workspace.prepareForTyping()
        makeFirstResponder(workspace.current)
        workspace.current.pasteFromClipboard(sender)
    }

    private func handlePasteShortcut(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, event.window === self,
              event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command,
              event.charactersIgnoringModifiers?.lowercased() == "v",
              firstResponder is ShellSession || firstResponder === self else { return false }
        paste(event)
        return true
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        handlePasteShortcut(event) || super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        guard let workspace else { super.sendEvent(event); return }
        let point = { workspace.convert(event.locationInWindow, from: nil) }
        // Only a standalone Option press and release counts. Keep modifier events paired
        // for terminals that report them, and leave Option key combinations untouched.
        switch event.type {
        case .flagsChanged:
            super.sendEvent(event)
            let pending = optionKey
            optionKey = nil
            guard event.keyCode == 58 || event.keyCode == 61, selection == nil, !workspace.isDragging else { return }
            let flags = event.modifierFlags.intersection([.command, .control, .shift, .option, .function])
            if flags == .option, pending == nil {
                optionKey = event.keyCode
            } else if flags.isEmpty, pending == event.keyCode {
                workspace.toggleSessionSwitcher()
            }
            return
        case .keyDown, .keyUp, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel:
            optionKey = nil
        default: break
        }
        if let switcher = workspace.sessionSwitcher {
            if event.type == .leftMouseDown, !switcher.frame.contains(point()) {
                workspace.dismissSessionSwitcher()
                return
            }
            super.sendEvent(event)
            return
        }
        switch event.type {
        case .leftMouseDown:
            endSelection()
            guard workspace.projection.face(at: point()) != nil else { break }
            makeKey()
            if event.modifierFlags.contains(.command) {
                performDrag(with: event)
                return
            }
            let terminal = workspace.current
            let modifiers = event.modifierFlags.intersection([.shift, .control, .option])
            if modifiers == .shift, !workspace.isSettling,
               workspace.projection.face(at: point()) == workspace.pose.front,
               let parent = terminal.superview,
               terminal.hitTest(parent.convert(event.locationInWindow, from: nil)) === terminal {
                makeFirstResponder(terminal)
                selection = SelectionDrag(terminal: terminal, previousMouseReporting: terminal.allowMouseReporting,
                                          startNewRange: event.clickCount == 1)
                terminal.allowMouseReporting = false
                terminal.mouseDown(with: event)
                return
            }
            if modifiers.isEmpty && workspace.beginDrag(at: point()) {
                press = event
                return
            }
        case .leftMouseDragged where selection != nil:
            guard let drag = selection else { return }
            if drag.startNewRange {
                // SwiftTerm extends on Shift-click. A drag starts at the new press instead.
                drag.terminal.selectNone()
                selection?.startNewRange = false
            }
            drag.terminal.mouseDragged(with: event)
            return
        case .leftMouseUp where selection != nil:
            selection?.terminal.mouseUp(with: event)
            endSelection()
            return
        case .leftMouseDragged where workspace.isDragging:
            workspace.drag(to: point())
            return
        case .leftMouseUp where workspace.isDragging:
            workspace.drag(to: point())
            let click = !workspace.moved && workspace.projection.face(at: point()) == workspace.pose.front
            workspace.endDrag()
            if click, let down = press, workspace.current.bounds.contains(workspace.current.convert(event.locationInWindow, from: nil)) {
                workspace.current.mouseDown(with: down)
                workspace.current.mouseUp(with: event)
            }
            press = nil
            return
        case .keyDown:
            if handlePasteShortcut(event) { return }
            if workspace.isDragging {
                if event.keyCode == 53 { workspace.endDrag(cancel: true); press = nil }
                return
            }
            workspace.prepareForTyping()
            if !event.modifierFlags.contains(.command) { workspace.current.noteUserInput() }
        default: break
        }
        super.sendEvent(event)
    }

    override func resignKey() {
        optionKey = nil
        workspace?.dismissSessionSwitcher()
        endSelection()
        press = nil
        workspace?.endDrag(cancel: true)
        super.resignKey()
    }

    @objc func switchSession(_ sender: Any?) {
        guard selection == nil else { return }
        workspace?.toggleSessionSwitcher()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var settings: SettingsPanel?
    private let updates = UpdateManager()
    private var window: CubeWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        NSApp.mainMenu = makeMenu()
        let available = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1000, height: 800)
        let height = min(940, available.height * 0.98, available.width * 0.98 / 1.06)
        let size = CGSize(width: round(height * 1.06), height: round(height))
        let window = CubeWindow(cubeSize: size)
        let workspace = WorkspaceView(frame: CGRect(origin: .zero, size: size))
        window.delegate = self
        window.contentView = workspace
        window.center()
        self.window = window
        window.makeKeyAndOrderFront(nil)
        workspace.start()
        updates.startIfConfigured()
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { window?.workspace?.stop() }

    func windowWillClose(_ notification: Notification) {
        window?.workspace?.stop()
        settings?.close()
    }

    @objc private func showSettings() {
        guard let workspace = window?.workspace else { return }
        if settings == nil { settings = SettingsPanel(updates: updates) }
        settings?.show(for: workspace)
    }

    @objc private func checkForUpdates() {
        if updates.feed == nil {
            showSettings()
            settings?.focusUpdateURL()
        } else {
            updates.checkForUpdates()
        }
    }

    @objc private func turn(_ sender: NSMenuItem) {
        if let direction = sender.representedObject as? Turn { window?.workspace?.rotate(direction) }
    }

    @objc private func restart() { window?.workspace?.restartExitedShell() }
    @objc private func closeWindow() { NSApp.keyWindow?.close() }
    @objc private func minimize() { window?.miniaturize(nil) }
    @objc private func resize(_ item: NSMenuItem) {
        guard let window, let screen = window.screen else { return }
        let available = screen.visibleFrame
        let height = clampHeight(window.frame.height + CGFloat(item.tag), available: available.size)
        let size = CGSize(width: round(height * 1.06), height: round(height))
        let x = max(available.minX, min(available.maxX - size.width, window.frame.midX - size.width / 2))
        let y = max(available.minY, min(available.maxY - size.height, window.frame.midY - size.height / 2))
        window.setFrame(CGRect(origin: CGPoint(x: x, y: y), size: size), display: true)
    }

    private func clampHeight(_ height: CGFloat, available: CGSize) -> CGFloat {
        min(max(360, height), available.height, available.width / 1.06)
    }

    private func makeMenu() -> NSMenu {
        let bar = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            item.submenu = menu
            bar.addItem(item)
            return menu
        }
        let app = submenu("CubeTerm")
        app.addItem(withTitle: "About CubeTerm", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(withTitle: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "Hide CubeTerm", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(.separator())
        app.addItem(withTitle: "Quit CubeTerm", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = submenu("Edit")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSResponder.selectAll(_:)), keyEquivalent: "a")
        let cube = submenu("Cube")
        cube.addItem(withTitle: "Switch Session…", action: #selector(CubeWindow.switchSession(_:)), keyEquivalent: "")
        cube.addItem(.separator())
        for direction in Turn.allCases {
            let item = cube.addItem(withTitle: "Turn \(direction.rawValue.capitalized)", action: #selector(turn(_:)),
                                    keyEquivalent: String(direction.arrow))
            item.keyEquivalentModifierMask = [.command, .option]
            item.target = self
            item.representedObject = direction
        }
        cube.addItem(.separator())
        cube.addItem(withTitle: "Restart Exited Shell", action: #selector(restart), keyEquivalent: "").target = self
        let windows = submenu("Window")
        for (name, key, delta) in [("Larger Cube", "+", 90), ("Smaller Cube", "-", -90)] {
            let item = windows.addItem(withTitle: name, action: #selector(resize(_:)), keyEquivalent: key)
            item.target = self
            item.tag = delta
        }
        windows.addItem(.separator())
        windows.addItem(withTitle: "Minimize", action: #selector(minimize), keyEquivalent: "m").target = self
        windows.addItem(withTitle: "Close", action: #selector(closeWindow), keyEquivalent: "w").target = self
        NSApp.windowsMenu = windows
        return bar
    }
}
