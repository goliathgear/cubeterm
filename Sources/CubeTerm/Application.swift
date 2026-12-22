import AppKit

@MainActor
final class CubeWindow: NSWindow {
    var workspace: WorkspaceView? { contentView as? WorkspaceView }
    private(set) var historyPanel: TmuxHistoryPanel?
    private var optionKey: UInt16?
    private enum Press {
        case terminal(ShellSession, NSEvent)
        case reporting(ShellSession)
        case selecting(ShellSession, previousMouseReporting: Bool)
        case side(Face, CGPoint)
        case resize(WideMode.Drag)
    }
    private var press: Press?

    private func endPress() {
        if case let .selecting(terminal, previous) = press {
            terminal.allowMouseReporting = previous
        }
        press = nil
    }

    private func cancelResize() {
        guard case let .resize(drag) = press, let workspace else { return }
        workspace.wideMode.cancel(drag, in: self)
        workspace.layoutSubtreeIfNeeded()
        endPress()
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
        guard let workspace, workspace.sessionSwitcher == nil, !workspace.isDragging, press == nil else { return }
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
            guard event.keyCode == 58 || event.keyCode == 61, press == nil, !workspace.isDragging else { return }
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
            endPress()
            guard workspace.projection.face(at: point()) != nil else { break }
            makeKey()
            if event.modifierFlags.contains(.command) {
                workspace.prepareForTyping()
                performDrag(with: event)
                workspace.restoreWidth(animated: false)
                return
            }
            let modifiers = event.modifierFlags.intersection([.shift, .control, .option])
            if modifiers == .shift, workspace.beginDrag(at: point()) { return }
            let blockSelection = modifiers == .option && workspace.current.sendsMouseDrags
            guard modifiers.isEmpty || blockSelection else { break }
            workspace.prepareForTyping()
            guard let face = workspace.projection.face(at: point()) else { return }
            if blockSelection && (face != workspace.pose.front || workspace.projection.header.contains(point())) { break }
            if face == workspace.pose.front, workspace.panels[face]?.recoveryButton(at: point(), in: workspace) != nil {
                super.sendEvent(event)
                return
            }
            if face == workspace.pose.front, workspace.projection.header.contains(point()), event.clickCount == 2 {
                workspace.toggleWideMode()
                return
            }
            if let (edge, _) = workspace.projection.widthHandles.first(where: { $0.1.contains(point()) }),
               let drag = workspace.wideMode.beginDrag(edge: edge, x: convertPoint(toScreen: event.locationInWindow).x,
                                                        in: self) {
                press = .resize(drag)
                return
            }
            if face != workspace.pose.front {
                press = .side(face, point())
                return
            }
            let terminal = workspace.current
            if let parent = terminal.superview,
               terminal.hitTest(parent.convert(event.locationInWindow, from: nil)) === terminal {
                makeFirstResponder(terminal)
                // Forward the complete gesture to SwiftTerm for tmux pane
                // resizing. Option-drag still makes a local block selection.
                if terminal.sendsMouseDrags {
                    press = .reporting(terminal)
                    terminal.mouseDown(with: event)
                    return
                }
                // Wait to distinguish a click for a mouse-aware program from a local selection.
                press = .terminal(terminal, event)
                return
            }
        case .leftMouseDragged, .leftMouseUp:
            if workspace.isDragging {
                workspace.drag(to: point())
                if event.type == .leftMouseUp { workspace.endDrag() }
                return
            }
            guard let press else { break }
            let released = event.type == .leftMouseUp
            defer { if released { endPress() } }
            switch press {
            case let .reporting(terminal):
                if released { terminal.mouseUp(with: event) }
                else { terminal.mouseDragged(with: event) }
            case let .resize(drag):
                let x = convertPoint(toScreen: event.locationInWindow).x
                if abs(x - drag.start) >= 2 || frame != drag.frame {
                    workspace.wideMode.update(drag, to: x, in: self)
                    workspace.layoutSubtreeIfNeeded()
                    if released {
                        workspace.wideMode.saveDrag(for: workspace.pose.front, width: workspace.projection.frontFrame.width)
                    }
                }
            case let .side(face, origin):
                let position = point()
                if WorkspaceView.isDrag(from: origin, to: position) {
                    endPress()
                } else if released, workspace.projection.face(at: position) == face,
                          let turn = workspace.pose.direction(to: face) {
                    workspace.rotate(turn)
                }
            case let .terminal(terminal, _), let .selecting(terminal, _):
                if case let .terminal(_, down) = press {
                    let dragged = WorkspaceView.isDrag(from: down.locationInWindow, to: event.locationInWindow)
                    guard released || dragged else { return }
                    if dragged {
                        self.press = .selecting(terminal, previousMouseReporting: terminal.allowMouseReporting)
                        terminal.allowMouseReporting = false
                    }
                    terminal.mouseDown(with: down)
                }
                if released { terminal.mouseUp(with: event) }
                else { terminal.mouseDragged(with: event) }
            }
            return
        case .keyDown:
            if case .resize = press {
                if event.keyCode == 53 { cancelResize() }
                return
            }
            if handlePasteShortcut(event) { return }
            if workspace.isDragging {
                if event.keyCode == 53 { workspace.endDrag(cancel: true) }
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
        cancelResize()
        endPress()
        workspace?.endDrag(cancel: true)
        super.resignKey()
    }

    @objc func switchSession(_ sender: Any?) {
        guard press == nil else { return }
        workspace?.toggleSessionSwitcher()
    }

    func installHistoryShortcut(in menu: NSMenu) {
        let history = menu.addItem(withTitle: "tmux History…", action: #selector(showTmuxHistory(_:)), keyEquivalent: "H")
        history.target = self
        history.keyEquivalentModifierMask = [.command, .shift]
        history.isHidden = true
        history.allowsKeyEquivalentWhenHidden = true
    }

    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(showTmuxHistory(_:)) {
            return (NSApp.keyWindow == nil || isKeyWindow) && workspace?.current.tmuxConnection != nil &&
                workspace?.sessionSwitcher == nil
        }
        return super.validateMenuItem(menuItem)
    }

    @objc func showTmuxHistory(_ sender: Any?) {
        guard let workspace, press == nil, !workspace.isDragging, workspace.sessionSwitcher == nil else { return }
        workspace.prepareForTyping()
        guard let connection = workspace.current.tmuxConnection else { return }
        let panel = historyPanel ?? TmuxHistoryPanel()
        historyPanel = panel
        panel.show(connection, title: workspace.current.sessionTitle)
    }

    @objc func toggleWideMode(_ sender: Any?) {
        guard press == nil else { return }
        workspace?.toggleWideMode()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var settings: SettingsPanel?
    private let updates = UpdateManager()
    private var window: CubeWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        let available = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1000, height: 800)
        let height = min(940, available.height * 0.98, available.width * 0.98 / 1.06)
        let size = CGSize(width: round(height * 1.06), height: round(height))
        let window = CubeWindow(cubeSize: size)
        let workspace = WorkspaceView(frame: CGRect(origin: .zero, size: size))
        window.delegate = self
        window.contentView = workspace
        window.center()
        self.window = window
        NSApp.mainMenu = makeMenu()
        window.makeKeyAndOrderFront(nil)
        workspace.start()
        updates.startIfConfigured()
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { window?.workspace?.stop() }

    func windowWillClose(_ notification: Notification) {
        window?.historyPanel?.close()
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
        guard let window, let screen = window.screen, let workspace = window.workspace, !workspace.isDragging else { return }
        workspace.prepareForTyping()
        workspace.wideMode.setExtra(0, in: window)
        let available = screen.visibleFrame
        let height = clampHeight(window.frame.height + CGFloat(item.tag), available: available.size)
        let size = CGSize(width: round(height * 1.06), height: round(height))
        let x = max(available.minX, min(available.maxX - size.width, window.frame.midX - size.width / 2))
        let y = max(available.minY, min(available.maxY - size.height, window.frame.midY - size.height / 2))
        window.setFrame(CGRect(origin: CGPoint(x: x, y: y), size: size), display: true)
        workspace.layoutSubtreeIfNeeded()
        workspace.restoreWidth(animated: false)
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
        window?.installHistoryShortcut(in: cube)
        cube.addItem(.separator())
        for direction in Turn.allCases {
            let item = cube.addItem(withTitle: "Turn \(direction.rawValue.capitalized)", action: #selector(turn(_:)),
                                    keyEquivalent: String(direction.arrow))
            item.keyEquivalentModifierMask = [.command, .option]
            item.target = self
            item.representedObject = direction
        }
        cube.addItem(.separator())
        cube.addItem(withTitle: "Restart Exited Shell", action: #selector(restart), keyEquivalent: "r").target = self
        let windows = submenu("Window")
        let wide = windows.addItem(withTitle: "Toggle Wide Mode", action: #selector(CubeWindow.toggleWideMode(_:)),
                                   keyEquivalent: "\r")
        wide.keyEquivalentModifierMask = [.command, .shift]
        windows.addItem(.separator())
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
