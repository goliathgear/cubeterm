import AppKit
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import CubeTerm

@MainActor
final class PhotoCubeTests: XCTestCase {
    private let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private var store: PhotoStore { PhotoStore(url: directory.appending(path: "CubeTerm/Photos.plist")) }

    private func fixture(width: Int = 400, height: Int = 200, orientation: Int = 1) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let folder = directory
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = directory.appending(path: "original.jpg")
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(NSColor.red.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        context.setFillColor(NSColor.blue.cgColor)
        context.fill(CGRect(x: width / 2, y: 0, width: width / 2, height: height))
        let output = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(output, try XCTUnwrap(context.makeImage()),
                                   [kCGImagePropertyOrientation: orientation] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(output))
        return url
    }

    func testCropStaysSquareAndPansWithThePointer() {
        let size = CGSize(width: 400, height: 200)
        var crop = PhotoCrop()
        XCTAssertEqual(crop.rect(in: size), CGRect(x: 100, y: 0, width: 200, height: 200))
        crop.setZoom(2, in: size)
        crop.move(by: CGSize(width: 0.5, height: 0.25), in: size)
        XCTAssertEqual(crop.rect(in: size), CGRect(x: 100, y: 75, width: 100, height: 100))
        crop.setZoom(10, in: size)
        crop.move(by: CGSize(width: -20, height: 20), in: size)
        XCTAssertEqual(crop.rect(in: size), CGRect(x: 350, y: 150, width: 50, height: 50))
        crop.setZoom(0, in: size)
        XCTAssertEqual(crop.rect(in: size), CGRect(x: 200, y: 0, width: 200, height: 200))
        for _ in 0..<10 { crop.move(by: CGSize(width: 0.001, height: 0), in: size) }
        XCTAssertEqual(crop.rect(in: size).minX, 198)
    }

    func testOrientedLocalCopySurvivesMovingOriginalAndDamagedSibling() throws {
        let url = try fixture(width: 3000, height: 1500, orientation: 6)
        var photo = try CubePhoto(importing: url)
        XCTAssertEqual(photo.size, CGSize(width: 1024, height: 2048))
        var photos = [Face.front: photo]
        photo.crop.move(by: CGSize(width: 0, height: 1), in: photo.size)
        photos[.bottom] = photo
        try store.save(photos)
        try FileManager.default.removeItem(at: url)
        XCTAssertThrowsError(try CubePhoto(importing: url))
        XCTAssertEqual(store.load().mapValues(\.crop), photos.mapValues(\.crop))
        let bytes = try Data(contentsOf: store.url)
        var records = try XCTUnwrap(PropertyListSerialization.propertyList(from: bytes, format: nil)
            as? [String: [String: Any]])
        records[Face.front.rawValue]?["data"] = Data([0])
        try PropertyListSerialization.data(fromPropertyList: records, format: .binary, options: 0).write(to: store.url)
        let loaded = store.load()
        XCTAssertEqual(loaded[.front], CubePhoto.samples[.front])
        let crop = try XCTUnwrap(loaded[.bottom]?.cropped)
        let center = try XCTUnwrap(NSBitmapImageRep(cgImage: crop).colorAt(x: 512, y: 512)?.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(center.blueComponent, 0.9)
        XCTAssertLessThan(center.redComponent, 0.1)
        try Data([0]).write(to: store.url)
        XCTAssertEqual(store.load(), CubePhoto.samples)
    }

    func testBundledSamplesMatchWebsiteAndAllowIndependentCrops() throws {
        let sheet = try XCTUnwrap(Bundle.module.url(forResource: "photo-cube", withExtension: "jpg"))
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        XCTAssertEqual(try Data(contentsOf: sheet), try Data(contentsOf: root.appending(path: "docs/assets/photo-cube.jpg")))
        var photos = store.load()
        XCTAssertEqual(photos.count, 6)
        for face in Face.allCases {
            let sample = try XCTUnwrap(photos[face])
            XCTAssertEqual(sample.sample, face)
            XCTAssertEqual(sample.size, CGSize(width: 512, height: 512))
            XCTAssertTrue(CubeSkin.photo.texture(for: face) === sample.image)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.url.path))
        let folder = directory
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        var mountain = try XCTUnwrap(photos[.front])
        mountain.crop.setZoom(2, in: mountain.size)
        photos[.right] = mountain
        photos[.bottom] = nil
        try store.save(photos)
        XCTAssertEqual(store.load(), photos)
        XCTAssertLessThan(try Data(contentsOf: store.url).count, 1024)
        try store.save(CubePhoto.samples)
        XCTAssertEqual(store.load(), CubePhoto.samples)
    }

    func testVersion060CustomPhotoWinsAndUnassignedFacesGainSamples() throws {
        let url = try fixture()
        var crop = PhotoCrop()
        crop.setZoom(2, in: CGSize(width: 400, height: 200))
        struct OldRecord: Codable {
            let data: Data
            let crop: PhotoCrop
        }
        let legacy = ["Right": OldRecord(data: try Data(contentsOf: url), crop: crop)]
        let bytes = try PropertyListEncoder().encode(legacy)
        try FileManager.default.createDirectory(at: store.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: store.url)
        let loaded = store.load()
        XCTAssertEqual(loaded.count, 6)
        XCTAssertNil(loaded[.right]?.sample)
        XCTAssertEqual(loaded[.right]?.crop, crop)
        XCTAssertEqual(loaded[.right]?.cropped?.width, 100)
        for face in Face.allCases where face != .right {
            XCTAssertEqual(loaded[face], CubePhoto.samples[face])
        }
        XCTAssertEqual(try Data(contentsOf: store.url), bytes)
        var edited = loaded
        edited[.top] = loaded[.front]
        edited[.bottom] = nil
        try store.save(edited)
        let compatible = try PropertyListDecoder().decode([String: OldRecord].self, from: Data(contentsOf: store.url))
        XCTAssertEqual(compatible["Right"]?.data, legacy["Right"]?.data)
        XCTAssertEqual(compatible["Right"]?.crop, crop)
    }

    private func click(_ title: String, in window: NSWindow) throws {
        let buttons = try XCTUnwrap(window.contentView).subviews.compactMap { $0 as? NSButton }
        let button = try XCTUnwrap(buttons.first { $0.title == title })
        XCTAssertTrue(button.isEnabled && !button.isHidden, title)
        button.performClick(nil)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(3)
        while !condition() && Date() < deadline { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertTrue(condition())
    }

    func testSkinAndPhotoFaceTilesAcceptClicksAcrossTheirBounds() async throws {
        _ = NSApplication.shared
        let suite = "CubeTermTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let space = WorkspaceView(frame: CGRect(x: 0, y: 0, width: 720, height: 640),
                                  defaults: defaults, photoStore: store)
        let panel = SettingsPanel(updates: UpdateManager(defaults: defaults))
        defer { panel.close() }
        panel.show(for: space)

        var eventNumber = 0
        func clickTile(_ title: String, in window: NSWindow, x: CGFloat, y: CGFloat) throws {
            eventNumber += 1
            let buttons = try XCTUnwrap(window.contentView).subviews.compactMap { $0 as? NSButton }
            let button = try XCTUnwrap(buttons.first { $0.title == title })
            let point = button.convert(NSPoint(x: x, y: y), to: nil)
            func mouse(_ type: NSEvent.EventType) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: eventNumber, clickCount: 1, pressure: 1))
            }
            // performClick bypasses hit testing. AppKit can consume mouse-up during
            // mouse-down tracking or leave it for the window to dispatch.
            NSApp.postEvent(try mouse(.leftMouseUp), atStart: true)
            window.sendEvent(try mouse(.leftMouseDown))
            if let up = window.nextEvent(matching: .leftMouseUp, until: .distantPast,
                                         inMode: .eventTracking, dequeue: true) {
                window.sendEvent(up)
            }
            XCTAssertEqual(button.state, .on, title)
        }

        // Right padding, label, top padding, and thumbnail.
        let skins: [(CubeSkin, CGFloat, CGFloat)] = [
            (.dice, 116, 24), (.puzzle, 65, 24), (.obsidian, 60, 5), (.photo, 22, 24)
        ]
        for (skin, x, y) in skins {
            try clickTile(skin.title, in: panel, x: x, y: y)
            XCTAssertEqual(space.skin, skin)
        }
        try click("Edit Photos…", in: panel)
        let editor = try XCTUnwrap(panel.attachedSheet as? PhotoEditor)
        try await waitUntil { editor.isVisible }
        let faces: [(Face, CGFloat, CGFloat)] = [
            (.right, 68, 24), (.back, 132, 24), (.left, 70, 5),
            (.top, 24, 24), (.bottom, 122, 43), (.front, 6, 25)
        ]
        for (face, x, y) in faces {
            try clickTile(face.rawValue, in: editor, x: x, y: y)
            XCTAssertEqual(editor.face, face)
        }
        try click("Cancel", in: editor)
        try await waitUntil { panel.attachedSheet == nil }
    }

    func testEditDormantFaceSaveReopenRestoreAndCancel() async throws {
        _ = NSApplication.shared
        let suite = "CubeTermTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let frame = CGRect(x: 0, y: 0, width: 720, height: 640)
        let space = WorkspaceView(frame: frame, defaults: defaults, photoStore: store)
        let shell = space.current
        let panel = SettingsPanel(updates: UpdateManager(defaults: defaults))
        defer { panel.close() }
        panel.show(for: space)
        try click("Photo Cube", in: panel)
        let empty = try XCTUnwrap(FaceMaterial.magenta)
        XCTAssertEqual(space.photos, CubePhoto.samples)
        let front = try XCTUnwrap(space.panels[.front]?.texture)
        XCTAssertFalse(front === empty)
        try click("Edit Photos…", in: panel)
        let editor = try XCTUnwrap(panel.attachedSheet as? PhotoEditor)
        XCTAssertEqual(editor.face, .front)
        try click("Right", in: editor)
        editor.importPhoto(try fixture())
        try await waitUntil { space.photos[.right]?.sample == nil }
        let views = try XCTUnwrap(editor.contentView).subviews
        let slider = try XCTUnwrap(views.compactMap { $0 as? NSSlider }.first)
        slider.doubleValue = 2
        slider.sendAction(slider.action, to: slider.target)
        let canvas = try XCTUnwrap(views.compactMap { $0 as? PhotoCanvas }.first)
        func pointer(_ type: NSEvent.EventType, x: CGFloat) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 300), modifierFlags: [],
                timestamp: 0, windowNumber: editor.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        canvas.mouseDown(with: try pointer(.leftMouseDown, x: 220))
        canvas.mouseDragged(with: try pointer(.leftMouseDragged, x: 220 + canvas.bounds.width / 2))
        canvas.mouseUp(with: try pointer(.leftMouseUp, x: 220 + canvas.bounds.width / 2))
        XCTAssertEqual(space.panels[.right]?.texture?.width, 100)
        XCTAssertEqual(space.photos[.right]?.crop.rect(in: CGSize(width: 400, height: 200)).minX, 100)
        XCTAssertTrue(space.panels[.front]?.texture === front)
        XCTAssertTrue(space.current === shell)
        XCTAssertEqual(space.panels.values.compactMap(\.session).count, 1)
        try click("Done", in: editor)
        try await waitUntil { panel.attachedSheet == nil }
        XCTAssertEqual(store.load(), CubePhoto.samples)
        try click("Save", in: panel)

        let restored = WorkspaceView(frame: frame, defaults: defaults, photoStore: store)
        XCTAssertEqual(restored.skin, .photo)
        XCTAssertEqual(restored.photos[.right]?.crop, space.photos[.right]?.crop)
        XCTAssertEqual(restored.panels[.right]?.texture?.width, 100)
        panel.show(for: restored)
        try click("Edit Photos…", in: panel)
        let second = try XCTUnwrap(panel.attachedSheet as? PhotoEditor)
        try click("Right", in: second)
        try click("Reset", in: second)
        XCTAssertEqual(restored.panels[.right]?.texture?.width, 200)
        try click("Restore Sample", in: second)
        XCTAssertEqual(restored.photos, CubePhoto.samples)
        try click("Use Obsidian", in: second)
        XCTAssertTrue(restored.panels[.right]?.texture === empty)
        try click("Restore Sample", in: second)
        XCTAssertEqual(restored.photos[.right], CubePhoto.samples[.right])
        try click("Cancel", in: second)
        try await waitUntil { panel.attachedSheet == nil }
        XCTAssertEqual(restored.panels[.right]?.texture?.width, 100)
        restored.previewPhotos([:])
        try click("Dice", in: panel)
        try click("Cancel", in: panel)
        XCTAssertEqual(restored.skin, .photo)
        XCTAssertEqual(restored.panels[.right]?.texture?.width, 100)
        restored.previewPhotos([:])
        try restored.savePhotoPreview()
        XCTAssertTrue(store.load().isEmpty)
    }

    func testApplyToAllCopiesSelectedCropSupportsUndoAndKeepsFacesIndependent() async throws {
        _ = NSApplication.shared
        let suite = "CubeTermTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let space = WorkspaceView(frame: CGRect(x: 0, y: 0, width: 720, height: 640),
                                  defaults: defaults, photoStore: store)
        space.setSkin(.photo)
        var photo = try CubePhoto(importing: fixture())
        let other = photo
        photo.crop.setZoom(2, in: photo.size)
        photo.crop.move(by: CGSize(width: 0.5, height: 0), in: photo.size)
        let original: [Face: CubePhoto] = [.top: photo, .left: other]
        space.previewPhotos(original)
        try space.savePhotoPreview()
        let panel = SettingsPanel(updates: UpdateManager(defaults: defaults))
        defer { panel.close() }
        panel.show(for: space)
        try click("Edit Photos…", in: panel)
        let editor = try XCTUnwrap(panel.attachedSheet as? PhotoEditor)
        let buttons = try XCTUnwrap(editor.contentView).subviews.compactMap { $0 as? NSButton }
        let apply = try XCTUnwrap(buttons.first { $0.title == "Apply to All Faces" })
        XCTAssertFalse(apply.isEnabled)
        try click("Top", in: editor)
        try click("Apply to All Faces", in: editor)
        XCTAssertTrue(Face.allCases.allSatisfy { space.photos[$0] == photo })
        XCTAssertTrue(space.panels.values.allSatisfy { $0.texture?.width == 100 })
        XCTAssertEqual(space.panels.values.compactMap(\.session).count, 1)
        XCTAssertEqual(store.load().count, 2)
        try click("Undo Apply to All", in: editor)
        XCTAssertEqual(space.photos, original)

        try click("Apply to All Faces", in: editor)
        try click("Right", in: editor)
        try click("Reset", in: editor)
        XCTAssertEqual(apply.title, "Apply to All Faces")
        try click("Done", in: editor)
        try await waitUntil { panel.attachedSheet == nil }
        try click("Save", in: panel)
        let saved = store.load()
        let image = try XCTUnwrap(saved[.top]?.image)
        for face in Face.allCases {
            XCTAssertTrue(saved[face]?.image === image)
            XCTAssertEqual(saved[face]?.crop, face == .right ? other.crop : photo.crop)
        }
    }

    func testFailedSaveKeepsTheDraftAndAllowsCancel() throws {
        _ = NSApplication.shared
        let suite = "CubeTermTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let original = try fixture()
        let photo = try CubePhoto(importing: original)
        let blocked = PhotoStore(url: original.appending(path: "Photos.plist"))
        let space = WorkspaceView(frame: CGRect(x: 0, y: 0, width: 720, height: 640),
                                  defaults: defaults, photoStore: blocked)
        space.setSkin(.photo)
        space.previewPhotos([.back: photo])
        XCTAssertThrowsError(try space.savePhotoPreview())
        XCTAssertEqual(space.photos[.back], photo)
        space.restoreSavedSkin()
        XCTAssertEqual(space.photos, CubePhoto.samples)
        XCTAssertEqual(space.panels[.back]?.texture?.width, CubePhoto.samples[.back]?.image.width)
    }
}
