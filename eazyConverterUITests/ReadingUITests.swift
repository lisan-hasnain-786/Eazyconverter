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
        let menu = app.menuButtons["Read aloud and navigate"].firstMatch
        press(menu.exists ? menu : app.popUpButtons["Read aloud and navigate"].firstMatch)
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

    func testTabLeavesTheDocument() {
        launch(["-pretendHardwareKeyboard"])
        openSample()
        let focused = NSPredicate(format: "hasKeyboardFocus == true")
        expectation(for: focused, evaluatedWith: documentText)
        waitForExpectations(timeout: 5)
        app.typeKey(.tab, modifierFlags: [])
        sleep(1)
        let stuck = documentText.value(forKey: "hasKeyboardFocus") as? Bool ?? false
        XCTAssertFalse(stuck, "Tab should move out of the document")
    }

    func testShortcuts() {
        launch(["-pretendHardwareKeyboard"])
        openSample()

        app.typeKey("h", modifierFlags: [.command, .shift])
        let heading = app.buttons["Tools, heading level 2"].firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout: 5), "Command-Shift-H should list the headings")
        picture("headings")
        press(heading)
        XCTAssertTrue(documentText.waitForExistence(timeout: 5))
        sleep(1)

        app.typeKey("t", modifierFlags: [.command, .shift])
        XCTAssertTrue(app.staticTexts["Plant the beans."].firstMatch.waitForExistence(timeout: 5),
                      "Command-Shift-T should show one item at a time")
        picture("one-item-at-a-time")
        app.typeKey("t", modifierFlags: [.command, .shift])
        XCTAssertTrue(documentText.waitForExistence(timeout: 5))

        app.typeKey("s", modifierFlags: [.command, .shift])
        XCTAssertTrue(command("Save as PDF…").waitForExistence(timeout: 5),
                      "Command-Shift-S should offer the formats")
        picture("convert")
        app.typeKey(.escape, modifierFlags: [])
        sleep(1)

        app.typeKey("u", modifierFlags: [.command, .shift])
        XCTAssertTrue(app.buttons["Upload file to convert"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(documentText.exists, "Command-Shift-U should go back to the upload screen")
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
        let first = app.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo'")).firstMatch
        if first.waitForExistence(timeout: 10) {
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

    func testLargestText() {
        launch(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        picture("largest-text-start")
        openSample()
        picture("largest-text-document")
    }
    #endif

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

    private func audit(_ screen: String) throws {
        try app.performAccessibilityAudit { issue in
            print("AUDIT [\(screen)] \(issue.compactDescription) | \(issue.element?.debugDescription.prefix(160) ?? "no element")")
            return false
        }
    }
}
