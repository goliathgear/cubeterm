import AppKit
import UniformTypeIdentifiers

/// The sheet edits the Settings preview. Only Settings → Save writes to disk.
@MainActor
final class PhotoEditor: NSPanel {
    private let workspace: WorkspaceView
    private let original: [Face: CubePhoto]
    private(set) var face: Face
    private var buttons: [Face: PhotoFaceButton] = [:]
    private let canvas = PhotoCanvas(frame: NSRect(x: 176, y: 120, width: 350, height: 350))
    private let instructions = NSTextField(labelWithString: "")
    private let sourceLabel = NSTextField(labelWithString: "")
    private let applyAll = NSButton(title: "Apply to All Faces", target: nil, action: nil)
    private var beforeApply: [Face: CubePhoto]?
    private let choose = NSButton(title: "Choose Photo…", target: nil, action: nil)
    private let restore = NSButton(title: "Restore Sample", target: nil, action: nil)
    private let zoom = NSSlider(value: 1, minValue: PhotoCrop.zoomRange.lowerBound,
                                maxValue: PhotoCrop.zoomRange.upperBound, target: nil, action: nil)
    private let percent = NSTextField(labelWithString: "")
    private let reset = NSButton(title: "Reset", target: nil, action: nil)
    private let done = NSButton(title: "Done", target: nil, action: nil)
    private var loading = false

    init(workspace: WorkspaceView) {
        self.workspace = workspace
        original = workspace.photos
        face = workspace.pose.front
        super.init(contentRect: NSRect(x: 0, y: 0, width: 550, height: 554), styleMask: [.titled],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        title = "Photo Cube"
        let heading = NSTextField(labelWithString: title)
        heading.font = .systemFont(ofSize: 19, weight: .semibold)
        heading.frame = NSRect(x: 22, y: 505, width: 116, height: 27)
        sourceLabel.frame = NSRect(x: 146, y: 509, width: 210, height: 19)
        sourceLabel.font = .systemFont(ofSize: 12, weight: .medium)
        sourceLabel.textColor = .secondaryLabelColor
        instructions.frame = NSRect(x: 22, y: 483, width: 508, height: 20)
        instructions.textColor = .secondaryLabelColor
        for view in [heading, sourceLabel, instructions, canvas] { contentView?.addSubview(view) }

        for (index, side) in Face.allCases.enumerated() {
            let button = PhotoFaceButton(face: side, frame: NSRect(x: 22, y: 420 - index * 60, width: 138, height: 50))
            button.target = self
            button.action = #selector(selectFace(_:))
            contentView?.addSubview(button)
            buttons[side] = button
        }
        canvas.onMove = { [weak self] delta in
            self?.editCrop { $0.move(by: delta, in: $1) }
        }
        canvas.onDrop = { [weak self] url in self?.importPhoto(url) }
        canvas.onChoose = { [weak self] in self?.pickPhoto() }
        let label = NSTextField(labelWithString: "Zoom")
        label.frame = NSRect(x: 176, y: 82, width: 45, height: 19)
        zoom.frame = NSRect(x: 224, y: 80, width: 172, height: 23)
        zoom.isContinuous = true
        zoom.setAccessibilityLabel("Photo zoom")
        zoom.target = self
        zoom.action = #selector(changeZoom)
        percent.frame = NSRect(x: 398, y: 82, width: 47, height: 19)
        percent.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        percent.alignment = .right
        let separator = NSBox(frame: NSRect(x: 24, y: 62, width: 502, height: 1))
        separator.boxType = .separator
        for view in [label, zoom, percent, separator] { contentView?.addSubview(view) }

        func button(_ control: NSButton, _ action: Selector, x: CGFloat, y: CGFloat = 15, width: CGFloat) {
            control.frame = NSRect(x: x, y: y, width: width, height: 32)
            control.target = self
            control.action = action
            contentView?.addSubview(control)
        }
        button(applyAll, #selector(toggleApplyAll), x: 372, y: 503, width: 160)
        button(reset, #selector(resetCrop), x: 454, y: 76, width: 78)
        button(choose, #selector(pickPhoto), x: 16, width: 148)
        button(restore, #selector(toggleSample), x: 168, width: 148)
        let cancel = NSButton(title: "Cancel", target: nil, action: nil)
        cancel.keyEquivalent = "\u{1b}"
        button(cancel, #selector(cancelEditing), x: 343, width: 90)
        done.keyEquivalent = "\r"
        button(done, #selector(finishEditing), x: 442, width: 90)
        refresh()
    }

    private func refresh() {
        let photos = workspace.photos
        let photo = photos[face]
        for (side, button) in buttons {
            button.state = side == face ? .on : .off
            button.isEnabled = !loading
            button.display(photos[side])
        }
        let custom = photo != nil && photo?.sample == nil
        let source = photo == nil ? "Magenta Obsidian" : custom ? "Your photo" : "Sample"
        sourceLabel.stringValue = "\(face.rawValue) · \(source)"
        instructions.stringValue = loading ? "Opening photo…" : custom
            ? "Drag the photo to position it. Zoom in for a closer crop."
            : "Choose your own photo or drop it on the preview to replace this face."
        refreshCrop(photo)
        choose.title = custom ? "Replace Photo…" : "Choose Photo…"
        choose.isEnabled = !loading
        done.isEnabled = !loading
        restore.title = photo?.sample == face ? "Use Obsidian" : "Restore Sample"
        restore.isEnabled = !loading && CubePhoto.samples[face] != nil
        zoom.isEnabled = !loading && photo != nil
    }

    private func refreshCrop(_ photo: CubePhoto?) {
        canvas.display(photo, face: face)
        zoom.doubleValue = Double(photo?.crop.zoom ?? 1)
        percent.stringValue = "\(Int((zoom.doubleValue * 100).rounded()))%"
        reset.isEnabled = !loading && photo != nil && photo?.crop != PhotoCrop()
        applyAll.title = beforeApply == nil ? "Apply to All Faces" : "Undo Apply to All"
        applyAll.isEnabled = !loading && photo != nil &&
            (beforeApply != nil || Face.allCases.contains { workspace.photos[$0] != photo })
    }

    @objc private func toggleApplyAll() {
        guard !loading, let photo = workspace.photos[face] else { return }
        if let previous = beforeApply {
            workspace.previewPhotos(previous)
            beforeApply = nil
        } else {
            beforeApply = workspace.photos
            workspace.previewPhotos(Dictionary(uniqueKeysWithValues: Face.allCases.map { ($0, photo) }))
        }
        refresh()
    }

    @objc private func selectFace(_ sender: PhotoFaceButton) {
        face = sender.face
        refresh()
    }

    @objc private func pickPhoto() {
        guard !loading else { return }
        let picker = NSOpenPanel()
        picker.title = "Choose a photo for \(face.rawValue)"
        picker.allowedContentTypes = [.image]
        picker.canChooseDirectories = false
        picker.allowsMultipleSelection = false
        picker.beginSheetModal(for: self) { [weak self] result in
            if result == .OK, let url = picker.url { self?.importPhoto(url) }
        }
    }

    func importPhoto(_ url: URL) {
        guard !loading, sheetParent != nil else { return }
        loading = true
        refresh()
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                Result { try CubePhoto(importing: url) }
            }.value
            guard let self, self.loading, self.sheetParent != nil else { return }
            self.loading = false
            switch result {
            case .success(let photo): self.replace(photo)
            case .failure(let error):
                self.refresh()
                await NSAlert(error: error).beginSheetModal(for: self)
            }
        }
    }

    private func replace(_ photo: CubePhoto?, cropOnly: Bool = false) {
        beforeApply = nil
        var photos = workspace.photos
        photos[face] = photo
        workspace.previewPhotos(photos)
        if cropOnly {
            buttons[face]?.display(photo)
            refreshCrop(photo)
        } else {
            refresh()
        }
    }

    private func editCrop(_ edit: (inout PhotoCrop, CGSize) -> Void) {
        guard !loading, var photo = workspace.photos[face] else { return }
        let size = photo.size
        edit(&photo.crop, size)
        guard photo != workspace.photos[face] else { return }
        replace(photo, cropOnly: true)
    }

    @objc private func changeZoom() { editCrop { $0.setZoom(zoom.doubleValue, in: $1) } }
    @objc private func resetCrop() { editCrop { crop, _ in crop = PhotoCrop() } }
    @objc private func toggleSample() {
        replace(workspace.photos[face]?.sample == face ? nil : CubePhoto.samples[face])
    }
    @objc private func finishEditing() { sheetParent?.endSheet(self, returnCode: .OK) }
    @objc func cancelEditing() {
        loading = false
        workspace.previewPhotos(original)
        sheetParent?.endSheet(self, returnCode: .cancel)
    }

    override func close() {
        if sheetParent != nil { cancelEditing() } else { super.close() }
    }
}

@MainActor
private final class PhotoFaceButton: NSButton {
    let face: Face
    private var thumb: NSImage?
    private var photo: CubePhoto?

    init(face: Face, frame: NSRect) {
        self.face = face
        super.init(frame: frame)
        cell = SelectionTileCell(textCell: face.rawValue)
        setButtonType(.radio)
        isBordered = false
        focusRingType = .exterior
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    func display(_ value: CubePhoto?) {
        if thumb == nil || value != photo {
            photo = value
            if let cg = value?.cropped ?? FaceMaterial.magenta {
                thumb = NSImage(cgImage: cg, size: NSSize(width: 36, height: 36))
            }
            setAccessibilityLabel("\(title), \(value == nil ? "no photo" : "photo set")")
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let selected = state == .on
        let accent = NSColor(srgbRed: 0.39, green: 0.91, blue: 0.69, alpha: 1)
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 9, yRadius: 9)
        (selected ? accent.withAlphaComponent(0.12) : NSColor.black.withAlphaComponent(0.16)).setFill()
        shape.fill()
        (selected ? accent : NSColor.separatorColor).setStroke()
        shape.lineWidth = selected ? 2 : 1
        shape.stroke()
        let rect = NSRect(x: 8, y: 7, width: 36, height: 36)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).addClip()
        thumb?.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        NSGraphicsContext.restoreGraphicsState()
        title.draw(at: CGPoint(x: 54, y: 17), withAttributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: selected ? accent : NSColor.labelColor
        ])
    }
}

@MainActor
final class PhotoCanvas: NSView {
    var onMove: ((CGSize) -> Void)?
    var onChoose: (() -> Void)?
    var onDrop: ((URL) -> Void)?
    private var hasPhoto = false
    private var lastPoint: NSPoint?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.masksToBounds = true
        layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        layer?.borderWidth = 1
        registerForDraggedTypes([.fileURL])
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    func display(_ photo: CubePhoto?, face: Face) {
        hasPhoto = photo != nil
        layer?.contents = photo?.cropped ?? FaceMaterial.magenta
        window?.invalidateCursorRects(for: self)
        setAccessibilityLabel("\(face.rawValue) crop preview")
        setAccessibilityHelp("Drag or use the arrow keys to move a photo.")
    }

    override var acceptsFirstResponder: Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: hasPhoto ? .openHand : .pointingHand) }
    override func mouseDown(with event: NSEvent) {
        guard hasPhoto else { onChoose?(); return }
        window?.makeFirstResponder(self)
        lastPoint = event.locationInWindow
    }

    override func mouseDragged(with event: NSEvent) {
        guard let point = lastPoint else { return }
        let next = event.locationInWindow
        lastPoint = next
        onMove?(CGSize(width: (next.x - point.x) / bounds.width, height: (next.y - point.y) / bounds.height))
    }

    override func mouseUp(with event: NSEvent) { lastPoint = nil }
    override func keyDown(with event: NSEvent) {
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 0.1 : 0.01
        switch event.keyCode {
        case 123: onMove?(CGSize(width: -step, height: 0))
        case 124: onMove?(CGSize(width: step, height: 0))
        case 125: onMove?(CGSize(width: 0, height: -step))
        case 126: onMove?(CGSize(width: 0, height: step))
        default: super.keyDown(with: event)
        }
    }

    private func file(_ sender: NSDraggingInfo) -> URL? {
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: [UTType.image.identifier]])
        return urls?.first as? URL
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        file(sender) == nil ? [] : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let url = file(sender) else { return false }
        onDrop?(url)
        return true
    }
}
