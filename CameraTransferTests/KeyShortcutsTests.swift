import XCTest
@testable import CameraTransfer

/// The keyboard shortcut catalogue (`KeyShortcuts`): one key does one thing per screen, the "?" sheet is
/// built from it (the screen in front first), it agrees with the key maps that run the keys, and the keys
/// Cull already had keep working.
final class KeyShortcutsTests: XCTestCase {

    // MARK: Catalogue

    func testEveryEntryHasATitleAGroupAndAUniqueID() {
        XCTAssertFalse(KeyShortcuts.all.isEmpty)
        for entry in KeyShortcuts.all {
            XCTAssertFalse(entry.title.trimmingCharacters(in: .whitespaces).isEmpty, entry.id)
            XCTAssertFalse(entry.action.isEmpty, entry.id)
            XCTAssertFalse(entry.contexts.isEmpty, entry.id)
            XCTAssertFalse(entry.group.title.isEmpty, entry.id)
            XCTAssertFalse(entry.caps.isEmpty, entry.id)
        }
        let ids = KeyShortcuts.all.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "an entry is listed once: \(ids.filter { id in ids.filter { $0 == id }.count > 1 })")
    }

    /// The screens that are in front together: a screen with the keys that work everywhere, and Crop with
    /// the rest of the photo editor.
    private func activeSets() -> [[ShortcutContext]] {
        ShortcutContext.allCases.filter { $0 != .global }.map { context in
            context == .crop ? [.crop, .photoEditor, .global] : [context, .global]
        } + [[.global]]
    }

    func testNoTwoActionsShareAKeyOnOneScreen() {
        for set in activeSets() {
            let entries = KeyShortcuts.all.filter { !Set($0.contexts).isDisjoint(with: set) }
            for (index, a) in entries.enumerated() {
                for b in entries[(index + 1)...] where a.sameKey(as: b) && a.action != b.action {
                    let aGlobal = a.contexts.contains(.global), bGlobal = b.contexts.contains(.global)
                    // A screen may take a ⌘ key over the Go menu's only when the catalogue says so.
                    if aGlobal != bGlobal, (aGlobal ? b : a).overridesGlobal { continue }
                    XCTFail("\(a.keyLabel) is both \"\(a.title)\" and \"\(b.title)\" on \(set.map(\.rawValue))")
                }
            }
        }
    }

    func testKeyCapsUseTheMacGlyphsInMenuOrder() {
        XCTAssertEqual(KeyShortcuts.help.caps, ["?"], "Shift-/ is shown as ?")
        XCTAssertEqual(KeyShortcuts.helpCommand.keyLabel, "⌘/")
        let redo = KeyShortcuts.entries(in: .photoEditor).first { $0.action == "redo" }
        XCTAssertEqual(redo?.caps, ["⇧", "⌘", "Z"])
        XCTAssertEqual(redo?.keyLabel, "⇧⌘Z")
        let reset = KeyShortcuts.entries(in: .crop).first { $0.action == "cropReset" }
        XCTAssertEqual(reset?.keyLabel, "⌥⌘R")
        XCTAssertEqual(ShortcutModifiers([.command, .shift, .option, .control]).glyphs, ["⌃", "⌥", "⇧", "⌘"])
    }

    // MARK: The "?" sheet

    func testHelpListsTheScreenInFrontFirstThenEverywhere() {
        let sections = ShortcutHelp.sections(current: [.photoEditor])
        XCTAssertEqual(sections.first?.context, .photoEditor)
        XCTAssertEqual(sections.first?.isCurrent, true)
        XCTAssertTrue(sections.first?.title.contains("Photo Editor") ?? false)
        XCTAssertEqual(sections.dropFirst().first?.context, .global)
        XCTAssertEqual(sections.filter(\.isCurrent).count, 1)

        let crop = ShortcutHelp.sections(current: [.crop, .photoEditor])
        XCTAssertEqual(crop.prefix(3).map(\.context), [.crop, .photoEditor, .global])

        // No screen in front (the Cull tab's list): the keys that work everywhere first.
        XCTAssertEqual(ShortcutHelp.sections(current: []).first?.context, .global)
    }

    func testHelpIsBuiltFromTheWholeCatalogue() {
        let sections = ShortcutHelp.sections(current: [.burstReview])
        // Every context with keys has a section, once.
        let withKeys = ShortcutContext.allCases.filter { !KeyShortcuts.entries(in: $0).isEmpty }
        XCTAssertEqual(Set(sections.map(\.context)), Set(withKeys))
        XCTAssertEqual(sections.count, withKeys.count)
        // Every key of every entry is on its screen's rows.
        for entry in KeyShortcuts.all {
            for context in entry.contexts {
                let row = sections.first { $0.context == context }?.rows.first { $0.action == entry.action }
                XCTAssertNotNil(row, entry.id)
                XCTAssertTrue(row?.keys.contains(entry.caps) ?? false, entry.id)
            }
        }
        // After the screen in front and Everywhere, areas come in their order.
        let rest = sections.dropFirst(2).map(\.context.group)
        let order = ShortcutGroup.allCases
        XCTAssertEqual(rest, rest.sorted { order.firstIndex(of: $0)! < order.firstIndex(of: $1)! })
    }

    func testOneRowPerActionWithEveryKey() {
        let keep = ShortcutHelp.rows(for: .burstReview).first { $0.action == "keep" }
        XCTAssertEqual(keep?.keys, [["P"], ["K"]])
        XCTAssertEqual(keep?.mirrors, [.lightroom, .app])
    }

    func testSearchFindsByNameOrKey() {
        let crop = ShortcutHelp.sections(current: [], query: "crop")
        XCTAssertFalse(crop.isEmpty)
        XCTAssertTrue(crop.allSatisfy { $0.rows.allSatisfy { $0.title.lowercased().contains("crop") || $0.keys.contains { $0.joined().lowercased().contains("crop") } } })
        let undo = ShortcutHelp.sections(current: [], query: "⌘Z")
        XCTAssertTrue(undo.flatMap(\.rows).contains { $0.action == "undo" })
        XCTAssertTrue(ShortcutHelp.sections(current: [], query: "no such shortcut").isEmpty)
    }

    func testQuestionMarkAndLetterKeysAreOffWhileTyping() {
        XCTAssertTrue(KeyShortcuts.help.isBareKey, "? types a character")
        XCTAssertFalse(ShortcutHelp.isAllowed(KeyShortcuts.help, whileTyping: true))
        XCTAssertTrue(ShortcutHelp.isAllowed(KeyShortcuts.help, whileTyping: false))
        XCTAssertTrue(ShortcutHelp.isAllowed(KeyShortcuts.helpCommand, whileTyping: true), "⌘/ still opens the sheet")
        let keep = KeyShortcuts.entries(in: .burstReview).first { $0.action == "keep" }!
        XCTAssertFalse(ShortcutHelp.isAllowed(keep, whileTyping: true))
        let undo = KeyShortcuts.entries(in: .burstReview).first { $0.action == "undo" }!
        XCTAssertTrue(ShortcutHelp.isAllowed(undo, whileTyping: true))
        let shiftOnly = KeyShortcuts.entries(in: .burstReview).first { $0.action == "rejectBurst" }!
        XCTAssertTrue(shiftOnly.isBareKey, "Shift-X types X")
    }

    // MARK: The catalogue agrees with the keys that run

    private func cullKey(_ key: ShortcutKey) -> CullKey {
        switch key {
        case .character(let c): return .character(c)
        case .left: return .left
        case .right: return .right
        case .up: return .up
        case .down: return .down
        case .space: return .space
        case .returnKey: return .returnKey
        case .escape: return .escape
        case .delete: return .delete
        case .tab: return .tab
        case .home, .end: return .escape
        }
    }

    private func cullModifiers(_ m: ShortcutModifiers) -> CullKeyModifiers {
        var out: CullKeyModifiers = []
        if m.contains(.command) { out.insert(.command) }
        if m.contains(.shift) { out.insert(.shift) }
        if m.contains(.option) { out.insert(.option) }
        if m.contains(.control) { out.insert(.control) }
        return out
    }

    func testBurstReviewKeysDoWhatTheSheetSays() {
        for entry in KeyShortcuts.entries(in: .burstReview) {
            let action = CullKeyAction(rawValue: entry.action)
            XCTAssertNotNil(action, "\(entry.action) is a Cull action")
            XCTAssertEqual(CullKeyMap.action(for: cullKey(entry.key), modifiers: cullModifiers(entry.modifiers)), action, entry.id)
        }
        // Every Cull action has a key in the sheet.
        let listed = Set(KeyShortcuts.entries(in: .burstReview).map(\.action))
        for action in CullKeyAction.allCases {
            XCTAssertTrue(listed.contains(action.rawValue), "\(action) is listed")
        }
        XCTAssertEqual(CullKeyMap.help.count, ShortcutHelp.rows(for: .burstReview).count)
    }

    func testQuickReviewListsOnlyWhatItDoes() {
        // Quick Review runs the same key map but has none of Burst Review's tools.
        let handled: Set<CullKeyAction> = [.keep, .reject, .clear, .previousFrame, .nextFrame, .previousBurst, .nextBurst,
                                           .nextUndecidedBurst, .toggleZoom, .undo, .redo, .rejectBurst, .favorite,
                                           .keepBest1, .keepBest2]
        for entry in KeyShortcuts.entries(in: .quickReview) {
            let action = CullKeyAction(rawValue: entry.action)
            XCTAssertTrue(action.map(handled.contains) ?? false, entry.id)
            // Quick Review reads only ⌘ and ⇧.
            XCTAssertTrue(entry.modifiers.isSubset(of: [.command, .shift]), entry.id)
        }
    }

    func testFullScreenKeysDoWhatTheSheetSays() {
        for entry in KeyShortcuts.entries(in: .fullScreen) {
            let command = CullFullScreenCommand.command(for: cullKey(entry.key), modifiers: cullModifiers(entry.modifiers))
            XCTAssertEqual(command?.shortcutAction, entry.action, entry.id)
        }
    }

    private func editorKey(_ key: ShortcutKey) -> EditorKey? {
        switch key {
        case .character(let c): return .character(c)
        case .left: return .left
        case .right: return .right
        case .up: return .up
        case .down: return .down
        case .space: return .space
        case .returnKey: return .returnKey
        case .escape: return .escape
        case .delete: return .delete
        case .home: return .home
        case .end: return .end
        case .tab: return nil
        }
    }

    func testVideoEditorKeysDoWhatTheSheetSays() {
        for entry in KeyShortcuts.entries(in: .videoEditor) {
            var modifiers: EditorKeyModifiers = []
            if entry.modifiers.contains(.command) { modifiers.insert(.command) }
            if entry.modifiers.contains(.shift) { modifiers.insert(.shift) }
            if entry.modifiers.contains(.option) { modifiers.insert(.option) }
            let key = try? XCTUnwrap(editorKey(entry.key))
            XCTAssertEqual(key.flatMap { EditorKeyMap.action(for: $0, modifiers: modifiers) }?.rawValue, entry.action, entry.id)
        }
        let listed = Set(KeyShortcuts.entries(in: .videoEditor).map(\.action))
        // ⌘/ (Keyboard Shortcuts) is the app-wide entry.
        for action in EditorKeyAction.allCases where action != .showShortcuts {
            XCTAssertTrue(listed.contains(action.rawValue), "\(action) is listed")
        }
    }

    // MARK: Keys Cull already had

    func testCullKeysThatExistedKeepTheirMeaning() {
        let kept: [(ShortcutKey, ShortcutModifiers, CullKeyAction)] = [
            (.character("k"), [], .keep), (.character("p"), [], .keep), (.character("x"), [], .reject),
            (.character("x"), .shift, .rejectBurst), (.character("u"), [], .clear), (.character("1"), [], .keepBest1),
            (.character("2"), [], .keepBest2), (.character("."), [], .favorite), (.character("c"), [], .compare),
            (.character("f"), [], .peaking), (.character("h"), [], .headLock), (.space, [], .toggleZoom),
            (.returnKey, [], .nextUndecidedBurst), (.left, [], .previousFrame), (.right, [], .nextFrame),
            (.up, [], .previousBurst), (.down, [], .nextBurst), (.left, .command, .previousBurst),
            (.right, .command, .nextBurst), (.character("z"), .command, .undo), (.character("z"), [.command, .shift], .redo)
        ]
        for (key, modifiers, action) in kept {
            XCTAssertEqual(KeyShortcuts.entry(for: key, modifiers: modifiers, in: .burstReview)?.action, action.rawValue,
                           "\(key) \(modifiers.glyphs)")
            XCTAssertEqual(CullKeyMap.action(for: cullKey(key), modifiers: cullModifiers(modifiers)), action)
        }
        XCTAssertNil(CullKeyMap.action(for: .character("1"), modifiers: .command), "⌘1 stays the Go menu's")
        XCTAssertEqual(KeyShortcuts.entry(for: .character("1"), modifiers: .command, in: .global)?.action, "tabImport")
    }

    func testNewCullKeysFollowLightroomAndPhotos() {
        XCTAssertEqual(CullKeyMap.action(for: .character("z")), .toggleZoom, "Lightroom Z")
        XCTAssertEqual(CullKeyMap.action(for: .delete), .reject, "Photos Delete marks the photo rejected; nothing is deleted")
        XCTAssertEqual(CullKeyMap.action(for: .character("d")), .edit, "Lightroom D (Develop)")
        XCTAssertEqual(CullKeyMap.action(for: .character("r")), .crop, "Lightroom R")
        XCTAssertEqual(CullKeyMap.action(for: .character("i")), .details, "Lightroom I")
        XCTAssertEqual(CullKeyMap.action(for: .character("i"), modifiers: .command), .details, "Photos ⌘I")
        XCTAssertEqual(CullKeyMap.action(for: .character("b")), .addToAlbum, "Lightroom B (quick collection)")
        XCTAssertEqual(CullKeyMap.action(for: .character("f"), modifiers: .shift), .fullScreen)
        XCTAssertEqual(CullKeyMap.action(for: .character("x"), modifiers: .option), .rejectRest)
        XCTAssertEqual(CullKeyMap.action(for: .up, modifiers: .option), .mergePrevious)
        XCTAssertEqual(CullKeyMap.action(for: .up, modifiers: .command), .previousBurst, "⌘↑ still moves to the previous burst")
        // In Full Screen, Delete and Z reach the same actions; B stays Keep Both.
        XCTAssertEqual(CullFullScreenCommand.command(for: .delete), .action(.reject))
        XCTAssertEqual(CullFullScreenCommand.command(for: .character("z")), .action(.toggleZoom))
        XCTAssertEqual(CullFullScreenCommand.command(for: .character("b")), .compare(.keepBoth))
        XCTAssertNil(CullFullScreenCommand.command(for: .character("d")), "Burst Review's tools are not Full Screen's")
    }

    func testShellShortcutsReadTheCatalogue() {
        XCTAssertEqual(ShellShortcut.settings.keys, "⌘,")
        XCTAssertEqual(ShellShortcut.shortcuts.keys, "⌘/")
        XCTAssertEqual(ShellShortcut.importTab.title, KeyShortcuts.tabImport.title)
    }

    // MARK: The list for the owner

    func testMarkdownListsEveryScreen() throws {
        let markdown = ShortcutHelp.markdown()
        XCTAssertTrue(markdown.hasPrefix("# Keyboard Shortcuts"))
        for group in ShortcutGroup.allCases where ShortcutContext.allCases.contains(where: { $0.group == group && !KeyShortcuts.entries(in: $0).isEmpty }) {
            XCTAssertTrue(markdown.contains("## \(group.title)"), group.title)
        }
        XCTAssertTrue(markdown.contains("| Action | Key | Mirrors |"))
        XCTAssertFalse(markdown.lowercased().contains("http"))
        // `TEST_RUNNER_SHORTCUTS_EXPORT=<file>` on the xcodebuild command line writes the list out.
        if let path = ProcessInfo.processInfo.environment["SHORTCUTS_EXPORT"], !path.isEmpty {
            try markdown.write(toFile: path, atomically: true, encoding: .utf8)
        }
    }
}
