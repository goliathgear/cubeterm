import AppKit

/// A plain-text snapshot stays still while the pane keeps producing output.
@MainActor
final class TmuxHistoryPanel: NSPanel, NSTextViewDelegate {
    private weak var connection: TmuxConnection?
    private var load: Task<Void, Never>?
    private var utf16AfterPrompt = 0
    private var promptEnd: Int { max(0, (text.string as NSString).length - utf16AfterPrompt) }
    private let scroll = NSScrollView()
    let text = HistoryTextView()
    private let status = NSTextField(labelWithString: "")
    private let emptyMessage = NSTextField(wrappingLabelWithString: "")
    private let refresh = NSButton(title: "Refresh", target: nil, action: #selector(reload))
    private let copyButton = NSButton(title: "Copy to Prompt", target: nil, action: #selector(copyToPrompt))

    init() {
        let size = NSSize(width: 780, height: 540)
        super.init(contentRect: NSRect(origin: .zero, size: size),
                   styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        contentMinSize = NSSize(width: 570, height: 230)
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.frame = NSRect(x: 0, y: 52, width: size.width, height: size.height - 52)
        scroll.autoresizingMask = [.width, .height]
        text.frame = NSRect(origin: .zero, size: scroll.contentSize)
        text.minSize = .zero
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.textContainerInset = NSSize(width: 12, height: 12)
        text.isRichText = false
        text.isEditable = false
        text.isSelectable = true
        text.usesFindBar = true
        text.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
        text.textColor = .white
        text.backgroundColor = ShellSession.background
        text.setAccessibilityLabel("tmux pane history")
        text.delegate = self
        scroll.documentView = text
        contentView?.addSubview(scroll)
        emptyMessage.textColor = .secondaryLabelColor
        emptyMessage.alignment = .center
        emptyMessage.translatesAutoresizingMaskIntoConstraints = false
        emptyMessage.isHidden = true
        contentView?.addSubview(emptyMessage)

        let find = NSButton(image: NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Find")!,
                            target: self, action: #selector(showFind))
        find.toolTip = "Find in history (⌘F)"
        refresh.target = self
        refresh.toolTip = "Replace this snapshot with the latest pane history"
        copyButton.target = self
        copyButton.toolTip = "Copy from the start of the selection through the prompt"
        copyButton.bezelColor = NSColor(srgbRed: 0.04, green: 0.42, blue: 0.33, alpha: 1)
        status.font = .systemFont(ofSize: 12)
        status.textColor = .secondaryLabelColor
        status.maximumNumberOfLines = 2
        status.lineBreakMode = .byWordWrapping
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        status.setContentHuggingPriority(.init(1), for: .horizontal)
        let help = NSButton(title: "", target: self, action: #selector(historyHelp))
        help.bezelStyle = .helpButton
        help.toolTip = "Missing history in Claude Code or tmux?"
        help.setAccessibilityLabel("Help with missing scrollback")
        let bar = NSStackView(views: [find, refresh, status, copyButton, help])
        bar.distribution = .fill
        bar.spacing = 10
        bar.translatesAutoresizingMaskIntoConstraints = false
        let content = contentView!
        content.addSubview(bar)
        NSLayoutConstraint.activate([
            emptyMessage.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            emptyMessage.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            emptyMessage.widthAnchor.constraint(equalToConstant: 380),
            bar.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            bar.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            bar.centerYAnchor.constraint(equalTo: content.bottomAnchor, constant: -26)
        ])
        center()
    }

    @objc private func historyHelp() {
        let alert = NSAlert()
        alert.messageText = "Missing part of a conversation?"
        alert.informativeText = """
        Fullscreen apps can keep older messages outside tmux. In Claude Code, press Control-O, release it, then press [ to write the transcript to scrollback. Leave it open and click Refresh here. Press Esc in Claude when you’re done.

        History reads the active pane in the configured tmux session. The server’s history-limit controls how many older rows it keeps. CubeTerm can’t recover rows that tmux has discarded.
        """
        alert.beginSheetModal(for: self)
    }

    func show(_ connection: TmuxConnection, title: String) {
        self.connection = connection
        self.title = "tmux History — \(title)"
        subtitle = ""
        text.string = ""
        emptyMessage.isHidden = true
        makeKeyAndOrderFront(nil)
        makeFirstResponder(text)
        reload()
    }

    override func close() {
        load?.cancel()
        load = nil
        connection = nil
        text.string = ""
        emptyMessage.isHidden = true
        super.close()
    }

    @objc func reload() {
        load?.cancel()
        guard let connection else {
            status.stringValue = "Session disconnected. Reconnect on the cube and reopen History."
            return
        }
        refresh.isEnabled = false
        copyButton.isEnabled = false
        status.stringValue = "Reading pane history…"
        if text.string.isEmpty {
            emptyMessage.stringValue = status.stringValue
            emptyMessage.isHidden = false
        }
        load = Task { [weak self] in
            let result = try? await connection.capture()
            guard !Task.isCancelled, let self else { return }
            self.refresh.isEnabled = true
            if let result {
                var details: [String] = []
                if result.alternateScreen { details.append("Fullscreen") }
                if result.isPlain {
                    details.append("Basic capture · Cursor position unavailable")
                } else if result.historyRows == 0 && !result.alternateScreen {
                    details.append("Current screen · tmux has no older rows for this pane")
                } else if let rows = result.historyRows, let limit = result.historyLimit {
                    details.append("tmux scrollback \(rows.formatted()) of \(limit.formatted()) rows")
                }
                if result.truncated { details.append("Showing the most recent 8 MB") }
                self.subtitle = details.joined(separator: " · ")
                self.copyButton.title = result.isPlain ? "Copy to End" : "Copy to Prompt"
                self.copyButton.toolTip = result.isPlain ? "Copy from the selection to the end of the captured text"
                    : "Copy from the start of the selection through the prompt"
                self.utf16AfterPrompt = result.utf16AfterPrompt
                let blank = result.text.allSatisfy(\.isWhitespace)
                self.emptyMessage.stringValue = "tmux returned an empty pane. Run a command in this pane, then click Refresh."
                self.emptyMessage.isHidden = !blank
                self.text.string = blank ? "" : result.text
                let end = NSRange(location: (self.text.string as NSString).length, length: 0)
                self.text.setSelectedRange(end)
                self.text.scrollRangeToVisible(end)
                self.status.stringValue = blank ? "No text to copy." : self.hint
                self.makeFirstResponder(self.text)
            } else {
                if self.text.string.isEmpty {
                    self.emptyMessage.stringValue = "Couldn’t read the tmux pane. Check the session and connection, then click Refresh."
                    self.emptyMessage.isHidden = false
                    self.status.stringValue = "History unavailable."
                } else {
                    self.status.stringValue = "Refresh failed. Showing the previous snapshot."
                }
            }
            self.updateButton()
        }
    }

    private var hint: String { "Click a starting point, then \(copyButton.title). Drag to copy a selection." }

    private func updateButton() {
        copyButton.isEnabled = refresh.isEnabled && text.selectedRange().location < promptEnd
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        text.needsDisplay = true
        updateButton()
        if !text.string.isEmpty && refresh.isEnabled { status.stringValue = hint }
    }

    @objc func copyToPrompt() {
        guard copyButton.isEnabled else { return }
        let start = text.selectedRange().location
        text.setSelectedRange(NSRange(location: start, length: promptEnd - start))
        text.copySelection()
        status.stringValue = "Copied to the clipboard."
    }

    @objc private func showFind() {
        let item = NSMenuItem()
        item.tag = NSTextFinder.Action.showFindInterface.rawValue
        text.performTextFinderAction(item)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command,
           event.charactersIgnoringModifiers == "f" {
            showFind()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) { close() }
}

@MainActor
final class HistoryTextView: NSTextView {
    var pasteboard = NSPasteboard.general

    // Read-only NSTextViews normally hide the insertion point. Mark the exact
    // start of a pending Copy to Prompt even when focus moves to the button.
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let range = selectedRange()
        guard let window, range.length == 0, range.location < (string as NSString).length else { return }
        let rect = firstRect(forCharacterRange: range, actualRange: nil)
        var mark = convert(window.convertFromScreen(rect), from: nil)
        mark.size.width = 2
        NSColor.systemMint.setFill()
        mark.fill()
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        copySelection()
    }

    func copySelection() {
        let range = selectedRange()
        guard range.length > 0 else { return }
        pasteboard.clearContents()
        pasteboard.setString((string as NSString).substring(with: range), forType: .string)
    }
}
