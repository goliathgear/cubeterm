import AppKit
import XCTest
@testable import CubeTerm

@MainActor
final class SkinTests: XCTestCase {
    private let frame = CGRect(x: 0, y: 0, width: 720, height: 640)

    func testSettingsPreviewCancelSaveAndReopen() throws {
        _ = NSApplication.shared
        let suite = "CubeTermTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(CubeSkin.load(from: defaults), .obsidian)
        defaults.set("unknown", forKey: CubeSkin.key)
        let space = WorkspaceView(frame: frame, defaults: defaults)
        XCTAssertEqual(space.skin, .obsidian)
        let panel = SettingsPanel(updates: UpdateManager(defaults: defaults))
        defer { panel.close() }
        panel.show(for: space)
        let buttons = try XCTUnwrap(panel.contentView).subviews.compactMap { $0 as? NSButton }
        let skins = buttons.compactMap { $0 as? SkinButton }
        XCTAssertEqual(skins.map(\.skin), CubeSkin.allCases)
        XCTAssertEqual(skins.filter { $0.state == .on }.map(\.skin), [.obsidian])
        let puzzle = try XCTUnwrap(skins.first { $0.skin == .puzzle })
        let dice = try XCTUnwrap(skins.first { $0.skin == .dice })
        puzzle.performClick(nil)
        XCTAssertTrue(space.panels.values.allSatisfy { $0.skin == .puzzle })
        XCTAssertEqual(defaults.string(forKey: CubeSkin.key), "unknown")
        try XCTUnwrap(buttons.first { $0.title == "Cancel" }).performClick(nil)
        XCTAssertEqual(space.skin, .obsidian)

        panel.show(for: space)
        dice.performClick(nil)
        try XCTUnwrap(buttons.first { $0.title == "Save" }).performClick(nil)
        XCTAssertEqual(space.skin, .dice)
        let restored = WorkspaceView(frame: frame, defaults: defaults)
        XCTAssertTrue(restored.panels.values.allSatisfy { $0.skin == .dice })
        panel.show(for: restored)
        XCTAssertEqual(skins.filter { $0.state == .on }.map(\.skin), [.dice])
        puzzle.performClick(nil)
        panel.close()
        XCTAssertEqual(restored.skin, .dice)
        XCTAssertEqual(restored.panels.values.compactMap(\.session).count, 1)
    }

    func testSkinChangesKeepShellsAndScrollbackAndRespectLazyFaces() throws {
        _ = NSApplication.shared
        let suite = "CubeTermTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let space = WorkspaceView(frame: frame, command: ShellCommand(path: "/bin/sh", login: false), defaults: defaults)
        space.start()
        defer { space.stop() }
        let front = space.current
        let pid = front.process.shellPid
        XCTAssertGreaterThan(pid, 0)
        // The shell can append its prompt while we switch skins. Check the saved history independently.
        let history = "skin-marker\n" + String(repeating: "line\n", count: 80)
        front.feed(text: history.replacingOccurrences(of: "\n", with: "\r\n"))
        space.setSkin(.puzzle)
        XCTAssertEqual(space.panels.values.compactMap(\.session).count, 1)
        space.rotate(.right)
        space.prepareForTyping()
        let right = space.current
        XCTAssertEqual(right.caretColor, front.caretColor)
        let rightPID = right.process.shellPid
        XCTAssertGreaterThan(rightPID, 0)
        space.setSkin(.dice)
        XCTAssertTrue(space.current === right)
        XCTAssertEqual(right.process.shellPid, rightPID)
        XCTAssertTrue(space.panels[.front]?.session === front)
        XCTAssertEqual(front.process.shellPid, pid)
        XCTAssertTrue(String(decoding: front.getBufferAsData(), as: UTF8.self).contains(history))
        XCTAssertEqual(space.panels.values.compactMap(\.session).count, 2)
    }

    func testDiceHaveBlackPipsOnWhiteFaces() throws {
        for face in Face.allCases {
            let image = try XCTUnwrap(CubeSkin.dice.texture(for: face, pixels: 100))
            let bitmap = NSBitmapImageRep(cgImage: image)
            // Sample the nine grid centers, away from the bevels and highlights.
            for index in 0..<9 {
                let x = 21 + 29 * (index % 3)
                let y = 21 + 29 * (index / 3)
                let color = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                let channels = [color.redComponent, color.greenComponent, color.blueComponent]
                if face.pips.contains(index) {
                    XCTAssertTrue(channels.allSatisfy { $0 < 0.2 }, "Expected a black pip on \(face) at \(index)")
                } else {
                    XCTAssertTrue(channels.allSatisfy { $0 > 0.85 }, "Expected white resin on \(face) at \(index)")
                }
            }
        }
    }

    func testFaceArtwork() throws {
        let faces = Face.allCases
        XCTAssertEqual(faces.map { $0.pips.count }.sorted(), [1, 2, 3, 4, 5, 6])
        for (a, b) in [(Face.front, Face.back), (.top, .bottom), (.left, .right)] {
            XCTAssertEqual(a.pips.count + b.pips.count, 7)
        }
        for face in faces {
            XCTAssertEqual(Set(face.pips).count, face.pips.count)
            XCTAssertTrue(face.pips.allSatisfy { (0..<9).contains($0) })
            XCTAssertEqual(face.tiles.count, 9)
            for skin in [CubeSkin.puzzle, .dice] {
                let image = try XCTUnwrap(skin.texture(for: face, pixels: 96))
                XCTAssertEqual(image.width, 96)
                XCTAssertEqual(image.height, 96)
            }
        }
        XCTAssertEqual(Set(faces.map { $0.tiles[4] }), Set(Tile.allCases))
        let tiles = faces.flatMap(\.tiles)
        for color in Tile.allCases { XCTAssertEqual(tiles.filter { $0 == color }.count, 9) }
    }
}
