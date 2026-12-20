import AppKit

enum Scrollback {
    static let defaultLines = 2_000
    static let limits = 0...1_000_000
    static let key = "scrollbackLines"

    static func load(from defaults: UserDefaults) -> Int {
        guard let lines = defaults.object(forKey: key) as? Int, limits.contains(lines) else {
            return defaultLines
        }
        return lines
    }

    static func parse(_ input: String) -> Int? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let lines = Int(text), limits.contains(lines) else { return nil }
        return lines
    }
}

@MainActor
final class SettingsPanel: NSPanel, NSTextFieldDelegate {
    private let updates: UpdateManager
    private var skinButtons: [SkinButton] = []
    private let editPhotos = NSButton(title: "Edit Photos…", target: nil, action: nil)
    private let updateURL = NSTextField()
    private let updateNote = NSTextField(labelWithString: "")
    private let autoCheck = NSButton(checkboxWithTitle: "Check daily", target: nil, action: nil)
    private let autoInstall = NSButton(checkboxWithTitle: "Install automatically on quit", target: nil, action: nil)
    private let field = NSTextField()
    private let note = NSTextField(wrappingLabelWithString: "")
    private let currentFace = NSTextField(labelWithString: "")
    private let commandNote = NSTextField(wrappingLabelWithString: "")
    private var rows: [Face: SessionSettingsRow] = [:]
    private let saveButton = NSButton(title: "Save", target: nil, action: nil)
    private weak var workspace: WorkspaceView?

    init(updates: UpdateManager? = nil) {
        self.updates = updates ?? UpdateManager()
        let size = NSSize(width: 654, height: 658)
        super.init(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable],
                   backing: .buffered, defer: false)
        title = "CubeTerm Settings"
        isReleasedWhenClosed = false
        let skinLabel = NSTextField(labelWithString: "Cube skin")
        skinLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        skinLabel.frame = NSRect(x: 22, y: 626, width: 150, height: 19)
        contentView?.addSubview(skinLabel)
        editPhotos.frame = NSRect(x: 500, y: 619, width: 136, height: 32)
        editPhotos.target = self
        editPhotos.action = #selector(showPhotoEditor)
        contentView?.addSubview(editPhotos)
        for (index, skin) in CubeSkin.allCases.enumerated() {
            let button = SkinButton(skin: skin, frame: NSRect(x: 22 + 154 * index, y: 570, width: 148, height: 48))
            button.target = self
            button.action = #selector(previewSkin(_:))
            contentView?.addSubview(button)
            skinButtons.append(button)
        }
        let skinRule = NSBox(frame: NSRect(x: 24, y: 559, width: 606, height: 1))
        skinRule.boxType = .separator
        contentView?.addSubview(skinRule)
        let label = NSTextField(labelWithString: "Scrollback")
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.frame = NSRect(x: 22, y: 533, width: 88, height: 19)
        field.frame = NSRect(x: 112, y: 532, width: 100, height: 23)
        field.setAccessibilityLabel("Scrollback lines per session")
        field.alignment = .right
        field.delegate = self
        let unit = NSTextField(labelWithString: "lines per session")
        unit.frame = NSRect(x: 220, y: 533, width: 260, height: 19)
        note.frame = NSRect(x: 22, y: 498, width: 610, height: 26)
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        let divider = NSBox(frame: NSRect(x: 24, y: 489, width: 606, height: 1))
        divider.boxType = .separator
        let heading = NSTextField(labelWithString: "Face sessions")
        heading.font = .systemFont(ofSize: 13, weight: .semibold)
        heading.frame = NSRect(x: 22, y: 457, width: 215, height: 20)
        currentFace.font = .systemFont(ofSize: 12, weight: .medium)
        currentFace.alignment = .right
        currentFace.textColor = NSColor(srgbRed: 0.48, green: 0.89, blue: 0.69, alpha: 1)
        currentFace.frame = NSRect(x: 371, y: 457, width: 261, height: 19)
        let explanation = NSTextField(labelWithString: "Changes apply on the next start. Use tmux locally or enter an SSH alias or user@host to run it remotely.")
        explanation.font = .systemFont(ofSize: 12)
        explanation.textColor = .secondaryLabelColor
        explanation.frame = NSRect(x: 22, y: 437, width: 610, height: 18)
        for view in [label, field, unit, note, divider, heading, currentFace, explanation] {
            contentView?.addSubview(view)
        }

        for (title, x, width) in [("Face", 22, 60), ("Use tmux", 82, 66), ("Startup command or SSH host", 150, 275),
                                  ("Session name", 435, 134), ("Mouse", 584, 48)] {
            let caption = NSTextField(labelWithString: title)
            caption.frame = CGRect(x: x, y: 414, width: width, height: 17)
            caption.font = .systemFont(ofSize: 11, weight: .medium)
            caption.textColor = .secondaryLabelColor
            contentView?.addSubview(caption)
        }
        var previous: NSView = field
        for (index, face) in Face.allCases.enumerated() {
            let row = SessionSettingsRow(face: face, y: CGFloat(385 - index * 33), parent: contentView!, delegate: self)
            row.enabled.target = self
            row.enabled.action = #selector(toggleTmux(_:))
            rows[face] = row
            for control in [row.enabled, row.command, row.destination, row.name, row.mouse] {
                previous.nextKeyView = control
                previous = control
            }
        }
        commandNote.frame = NSRect(x: 22, y: 186, width: 610, height: 28)
        commandNote.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        let updateRule = NSBox(frame: NSRect(x: 24, y: 180, width: 606, height: 1))
        updateRule.boxType = .separator
        let updateTitle = NSTextField(labelWithString: "Software updates")
        updateTitle.font = .systemFont(ofSize: 13, weight: .semibold)
        updateTitle.frame = NSRect(x: 22, y: 146, width: 180, height: 20)
        let urlLabel = NSTextField(labelWithString: "Feed URL")
        urlLabel.frame = NSRect(x: 22, y: 114, width: 86, height: 19)
        updateURL.frame = NSRect(x: 112, y: 112, width: 518, height: 24)
        updateURL.placeholderString = "https://example.com/cubeterm/appcast.xml"
        updateURL.usesSingleLineMode = true
        updateURL.cell?.isScrollable = true
        updateURL.delegate = self
        updateURL.setAccessibilityLabel("HTTPS update feed URL")
        updateURL.identifier = NSUserInterfaceItemIdentifier("updateFeedURL")
        previous.nextKeyView = updateURL
        autoCheck.frame = NSRect(x: 112, y: 83, width: 126, height: 20)
        autoInstall.frame = NSRect(x: 248, y: 83, width: 275, height: 20)
        autoCheck.target = self
        autoCheck.action = #selector(validateInput)
        updateNote.frame = NSRect(x: 22, y: 55, width: 610, height: 19)
        updateNote.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        for view in [updateRule, updateTitle, urlLabel, updateURL, autoCheck, autoInstall, updateNote] {
            contentView?.addSubview(view)
        }
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(dismissSettings))
        cancel.frame = NSRect(x: 447, y: 14, width: 90, height: 32)
        cancel.keyEquivalent = "\u{1b}"
        saveButton.frame = NSRect(x: 546, y: 14, width: 90, height: 32)
        saveButton.keyEquivalent = "\r"
        saveButton.target = self
        saveButton.action = #selector(save)
        for view in [commandNote, cancel, saveButton] { contentView?.addSubview(view) }
        initialFirstResponder = field
    }

    func show(for workspace: WorkspaceView) {
        if let attachedSheet { attachedSheet.makeKeyAndOrderFront(nil); return }
        self.workspace = workspace
        workspace.frontFaceChanged = { [weak self] face in
            self?.currentFace.stringValue = "Viewing \(face.rawValue)"
        }
        currentFace.stringValue = "Viewing \(workspace.pose.front.rawValue)"
        if !isVisible {
            selectSkin(workspace.skin)
            field.stringValue = String(workspace.scrollbackLines)
            updateURL.stringValue = updates.feed?.absoluteString ?? ""
            autoCheck.state = updates.checksAutomatically ? .on : .off
            autoInstall.state = updates.installsAutomatically ? .on : .off
            for row in rows.values { row.load(workspace.startupCommands) }
            validateInput()
            positionForPreview(beside: workspace.window)
        }
        makeKeyAndOrderFront(nil)
        field.selectText(nil)
    }

    // Leave the live cube visible on the same display, even when it has been moved.
    private func positionForPreview(beside cube: NSWindow?) {
        guard let cube, let screen = cube.screen?.visibleFrame else { center(); return }
        let x = cube.frame.midX <= screen.midX ? cube.frame.maxX + 8 : cube.frame.minX - frame.width - 8
        let y = cube.frame.midY - frame.height / 2
        setFrameOrigin(NSPoint(x: min(max(x, screen.minX), screen.maxX - frame.width),
                               y: min(max(y, screen.minY), screen.maxY - frame.height)))
    }

    override func close() {
        (attachedSheet as? PhotoEditor)?.cancelEditing()
        workspace?.restoreSavedSkin()
        workspace?.frontFaceChanged = nil
        super.close()
    }

    private func selectSkin(_ skin: CubeSkin) {
        editPhotos.isHidden = skin != .photo
        for button in skinButtons {
            button.state = button.skin == skin ? .on : .off
            button.needsDisplay = true
        }
    }

    @objc private func showPhotoEditor() {
        guard let workspace, workspace.skin == .photo, attachedSheet == nil else { return }
        beginSheet(PhotoEditor(workspace: workspace))
    }

    @objc private func previewSkin(_ sender: SkinButton) {
        selectSkin(sender.skin)
        workspace?.setSkin(sender.skin, persist: false)
    }

    func controlTextDidBeginEditing(_ notification: Notification) {
        guard let input = notification.object as? NSTextField,
              let editor = input.currentEditor() as? NSTextView else { return }
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
    }

    func controlTextDidChange(_ notification: Notification) { validateInput() }

    @objc private func toggleTmux(_ sender: NSButton) {
        guard let row = rows.values.first(where: { $0.enabled === sender }) else { return }
        row.updateMode()
        validateInput()
    }

    func focusUpdateURL() { updateURL.selectText(nil) }

    @objc private func validateInput() {
        let valid = Scrollback.parse(field.stringValue) != nil
        note.textColor = valid ? .secondaryLabelColor : .systemOrange
        note.stringValue = valid
            ? "Enter 0 to disable scrollback. Lowering the limit trims older lines in open sessions."
            : "Enter a whole number from 0 to 1,000,000 without commas."
        let invalid = Face.allCases.compactMap { rows[$0]?.validationError }.first
        let empty = updateURL.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasFeed = UpdateManager.validatedURL(updateURL.stringValue) != nil
        autoCheck.isEnabled = hasFeed
        autoInstall.isEnabled = hasFeed && autoCheck.state == .on
        updateNote.textColor = empty || hasFeed ? .secondaryLabelColor : .systemOrange
        updateNote.stringValue = empty ? "Updates are off. Enter a feed URL from the publisher to enable them."
            : hasFeed ? "CubeTerm verifies the publisher’s signature before installing updates."
            : "Enter an HTTPS feed URL without credentials or a fragment."
        saveButton.isEnabled = valid && invalid == nil && (empty || hasFeed)
        commandNote.textColor = invalid == nil ? .secondaryLabelColor : .systemOrange
        if let invalid {
            commandNote.stringValue = invalid
        } else if rows.values.contains(where: { $0.enabled.state == .on }) {
            commandNote.stringValue = "tmux must be installed on the chosen host. Mouse enables pane dragging and Option-drag copies text. Turn off tmux to restore the saved startup command."
        } else {
            commandNote.stringValue = "Commands are saved in plain text. Use SSH keys or an agent and leave passwords out."
        }
    }

    @objc private func save() {
        validateInput()
        guard saveButton.isEnabled, let lines = Scrollback.parse(field.stringValue),
              let commands = StartupCommands(rows.mapValues { $0.command.stringValue }, tmux: rows.compactMapValues { $0.profile }) else { return }
        do {
            try workspace?.savePhotoPreview()
        } catch {
            let alert = NSAlert(error: error)
            alert.messageText = "Couldn’t save photos"
            alert.beginSheetModal(for: self)
            return
        }
        if let selected = skinButtons.first(where: { $0.state == .on }) {
            workspace?.setSkin(selected.skin)
        }
        workspace?.setScrollbackLines(lines)
        workspace?.setStartupCommands(commands)
        updates.configure(url: UpdateManager.validatedURL(updateURL.stringValue),
                          check: autoCheck.state == .on, install: autoInstall.state == .on)
        dismissSettings()
    }

    @objc private func dismissSettings() {
        close()
        workspace?.window?.makeKeyAndOrderFront(nil)
    }
}
