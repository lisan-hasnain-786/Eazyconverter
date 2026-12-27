import XCTest

/// Uses the app the way a keyboard or VoiceOver user does: by control names and keys.
/// VoiceOver itself can't be automated, so these check the names, the focus and the keys it relies on.
@MainActor
final class ReadingUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = true
    }

    private func launch(_ extra: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = extra
        app.launch()
    }

    private func press(_ element: XCUIElement) {
        #if os(macOS)
        element.click()
        #else
        element.tap()
        #endif
    }

    private var documentText: XCUIElement { app.textViews["Document text, read only"].firstMatch }

    /// Opens a small document through "Type or paste text".
    private func openSample() {
        let paste = app.buttons["Type or paste text"].firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 20))
        press(paste)
        let editor = app.textViews["Text"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        press(editor)
        editor.typeText("# Garden plan\n\nPlant the beans.\n\n## Tools\n\nSpade and can.")
        press(app.buttons["Open"].firstMatch)
        XCTAssertTrue(documentText.waitForExistence(timeout: 10))
        sleep(2)
    }

    private func picture(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func openReadMenu() {
        #if os(macOS)
        press(app.menuButtons["Read aloud and navigate"].firstMatch)
        #else
        press(app.buttons["Read aloud and navigate"].firstMatch)
        #endif
    }

    private func command(_ title: String) -> XCUIElement {
        #if os(macOS)
        return app.menuItems[title].firstMatch
        #else
        return app.buttons[title].firstMatch
        #endif
    }

    func testDocumentIsOneTextArea() {
        launch()
        openSample()
        let value = documentText.value as? String ?? ""
        XCTAssertTrue(value.contains("Garden plan") && value.contains("Spade and can."), value)
        picture("document")
    }

    func testArrowKeysMoveTheCursorAndTypingChangesNothing() {
        launch(["-pretendHardwareKeyboard"])
        openSample()
        let before = documentText.value as? String
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.rightArrow, modifierFlags: [])
        app.typeKey("x", modifierFlags: [])
        XCTAssertEqual(documentText.value as? String, before)
        #if os(iOS)
        XCTAssertFalse(app.keyboards.firstMatch.exists && app.keyboards.firstMatch.frame.height > 100,
                       "The on-screen keyboard should stay hidden")
        #endif
        openReadMenu()
        XCTAssertTrue(command("Read aloud from the cursor").waitForExistence(timeout: 5), "The cursor didn't move")
        picture("read-menu")
    }

    /// After Tab, the arrow keys must no longer reach the document's cursor.
    func testTabLeavesTheDocument() {
        launch(["-pretendHardwareKeyboard"])
        openSample()
        app.typeKey(.tab, modifierFlags: [])
        sleep(1)
        app.typeKey(.downArrow, modifierFlags: [])
        openReadMenu()
        XCTAssertTrue(command("Read aloud from the start").waitForExistence(timeout: 5), "Tab should move out of the document")
    }

    #if os(iOS)
    /// Finds out which key presses reach the app, and when.
    func testKeyDiagnosis() {
        launch()
        _ = app.buttons["Type or paste text"].firstMatch.waitForExistence(timeout: 20)
        app.typeKey("o", modifierFlags: .command)
        print("DIAG start, Command-O: \(app.buttons["Cancel"].firstMatch.waitForExistence(timeout: 8))")

        launch()
        press(app.buttons["Type or paste text"].firstMatch)
        sleep(1)
        press(app.buttons["Cancel"].firstMatch)
        sleep(1)
        app.typeKey("o", modifierFlags: .command)
        print("DIAG start after a cancelled sheet, Command-O: \(app.buttons["Cancel"].firstMatch.waitForExistence(timeout: 8))")

        for (name, arguments) in [("no text focus", ["-openSampleDocument"]), ("text focus", ["-openSampleDocument", "-pretendHardwareKeyboard"])] {
            for (key, flags, look) in [("t", XCUIElement.KeyModifierFlags([.command, .shift]), "Plant the beans."),
                                       ("u", [.command, .shift], "Type or paste text"),
                                       ("h", [.command, .shift], "Tools, heading level 2"),
                                       ("s", [.command, .shift], "Save as PDF…"),
                                       ("o", [.command], "Cancel")] {
                launch(arguments)
                _ = documentText.waitForExistence(timeout: 10)
                sleep(2)
                app.typeKey(key, modifierFlags: flags)
                let found = app.descendants(matching: .any)[look].firstMatch.waitForExistence(timeout: 5)
                print("DIAG document, \(name), \(key): \(found)")
            }
        }
        launch(["-pretendHardwareKeyboard"])
        openSample()
        app.typeKey("a", modifierFlags: .command)
        sleep(1)
        print("DIAG after Command-A: copy offered \(app.menuItems["Copy"].exists), grabbers \(app.otherElements["com.apple.text.grabber.leading"].firstMatch.frame)")
        app.typeKey(.tab, modifierFlags: [])
        sleep(1)
        print("DIAG after Tab: \(app.debugDescription.contains("Keyboard Focused"))")
    }
    #endif

    private func pressShortcut(_ key: String) {
        launch(["-pretendHardwareKeyboard"])
        openSample()
        app.typeKey(key, modifierFlags: [.command, .shift])
    }

    func testShortcutHeadings() {
        pressShortcut("h")
        let heading = app.descendants(matching: .any)["Tools, heading level 2"].firstMatch
        let listed = heading.waitForExistence(timeout: 5)
        XCTAssertTrue(listed, "Command-Shift-H should list the headings")
        picture("headings")
        guard listed else { print("HEADINGS, app state \(app.state.rawValue):\n\(app.debugDescription.prefix(6000))"); return }
        press(heading)
        XCTAssertTrue(documentText.waitForExistence(timeout: 5))
        sleep(2)
        openReadMenu()
        XCTAssertTrue(command("Read aloud from the cursor").waitForExistence(timeout: 5), "The cursor should be at the heading")
    }

    func testShortcutOneItemAtATime() {
        pressShortcut("t")
        XCTAssertTrue(app.staticTexts["Plant the beans."].firstMatch.waitForExistence(timeout: 5))
        picture("one-item-at-a-time")
        app.typeKey("t", modifierFlags: [.command, .shift])
        XCTAssertTrue(documentText.waitForExistence(timeout: 5))
    }

    func testShortcutUpload() {
        launch(["-pretendHardwareKeyboard"])
        openSample()
        app.typeKey("o", modifierFlags: .command)
        XCTAssertTrue(app.buttons["Cancel"].firstMatch.waitForExistence(timeout: 15), "Command-O should open the file picker")
    }

    func testShortcutConvert() {
        pressShortcut("s")
        let format = app.buttons["Save as PDF…"].firstMatch
        let offered = format.waitForExistence(timeout: 5)
        XCTAssertTrue(offered, "Command-Shift-S should offer the formats")
        picture("convert")
        guard offered else { return }
        press(format)
        #if os(macOS)
        XCTAssertTrue(app.sheets.buttons["Cancel"].firstMatch.waitForExistence(timeout: 15), "The save panel should open")
        #else
        XCTAssertTrue(app.buttons["Cancel"].firstMatch.waitForExistence(timeout: 15), "The save screen should open")
        #endif
    }

    func testShortcutBackToUpload() {
        pressShortcut("u")
        XCTAssertTrue(app.buttons["Type or paste text"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(documentText.exists)
    }

    func testShortcutReadAloud() {
        pressShortcut("r")
        openReadMenu()
        XCTAssertTrue(command("Pause reading").waitForExistence(timeout: 5), "Command-Shift-R should start reading")
    }

    #if os(iOS)
    func testPhotoPickerOpens() {
        launch()
        let photo = app.buttons["Choose a photo"].firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 20))
        photo.tap()
        XCTAssertTrue(app.otherElements["photos_layout"].waitForExistence(timeout: 20)
                      || app.scrollViews["photos_layout"].waitForExistence(timeout: 2)
                      || app.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo'")).firstMatch.waitForExistence(timeout: 10))
        picture("photo-picker")
        let photos = app.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo'"))
        _ = photos.firstMatch.waitForExistence(timeout: 10)
        if let first = photos.allElementsBoundByIndex.first(where: \.isHittable) {
            first.tap()
            XCTAssertTrue(documentText.waitForExistence(timeout: 40), "The photo should open as a document")
            XCTAssertTrue((documentText.value as? String ?? "").contains("Image description"))
            picture("photo-opened")
        }
    }

    func testSaveScreenOpens() {
        launch()
        openSample()
        app.buttons["Convert and save"].firstMatch.tap()
        app.buttons["Save as Word document…"].firstMatch.tap()
        sleep(5)
        picture("save-word")
        print("SAVE SCREEN:\n\(app.debugDescription)")
    }

    func testLargestText() throws {
        launch(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        XCTAssertTrue(app.buttons["Upload file to convert"].firstMatch.waitForExistence(timeout: 20))
        picture("largest-text-start")
        try audit("start, largest text")
        openSample()
        picture("largest-text-document")
        try audit("document, largest text")
    }
    #endif

    /// VoiceOver must hear what each toolbar button does, not the name of its picture.
    func testToolbarNames() {
        launch()
        openSample()
        var names = ["Back to upload screen", "Convert and save", "Read aloud and navigate"]
        #if os(macOS)
        names += ["Upload file to convert", "Type or paste text", "Make picture from text", "Copy all text", "Clear document"]
        #endif
        for name in names {
            XCTAssertTrue(app.descendants(matching: .any)[name].firstMatch.exists, "No control is named \(name)")
        }
        for wrong in ["Download", "Volume High", "Share"] {
            XCTAssertFalse(app.windows.firstMatch.descendants(matching: .any)[wrong].firstMatch.exists, "A control is named \(wrong)")
        }
    }

    #if os(iOS)
    /// Apple's own checker: missing names, small targets, clipped text, contrast, text size.
    func testAccessibilityAudit() throws {
        launch()
        XCTAssertTrue(app.buttons["Upload file to convert"].firstMatch.waitForExistence(timeout: 20))
        try audit("start")
        openSample()
        try audit("document")
        app.typeKey("t", modifierFlags: [.command, .shift])
        sleep(1)
        try audit("one item at a time")
    }

    /// Not run on Mac, where it reports the system's own window parts.
    private func audit(_ screen: String) throws {
        try app.performAccessibilityAudit { issue in
            // The system shortens a long title in the bar; VoiceOver still reads all of it.
            if screen != "start", issue.auditType == .textClipped, issue.element?.frame.minY ?? 999 < 110 { return true }
            print("AUDIT [\(screen)] \(issue.compactDescription) | \(issue.element?.debugDescription.prefix(160) ?? "no element")")
            return false
        }
    }
    #endif
}
