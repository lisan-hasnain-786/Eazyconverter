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

    /// Starts with the same document already open.
    private func launchWithSample(_ extra: [String] = []) {
        launch(["-openSampleDocument"] + extra)
        XCTAssertTrue(documentText.waitForExistence(timeout: 20))
        sleep(2)
        #if os(iOS)
        // The simulator drops the first key after a launch. At the start of the document,
        // Left Arrow does nothing, so it's safe to lose.
        app.typeKey(.leftArrow, modifierFlags: [])
        app.typeKey(.leftArrow, modifierFlags: [])
        sleep(1)
        #endif
    }

    /// Presses a shortcut until its result shows. Simulators sometimes lose a key press, so it gets three tries.
    private func press(_ key: String, _ flags: XCUIElement.KeyModifierFlags, shows result: XCUIElement) -> Bool {
        for attempt in 1...3 {
            pressKey(key, flags)
            if result.waitForExistence(timeout: 5) {
                if attempt > 1 { print("KEYS \(key) needed \(attempt) presses") }
                return true
            }
        }
        return false
    }

    /// Presses a key with Command and friends held down. On the simulators,
    /// typeKey(_:modifierFlags:) often loses the held keys, so hold them separately.
    private func pressKey(_ key: String, _ flags: XCUIElement.KeyModifierFlags) {
        #if os(macOS)
        app.typeKey(key, modifierFlags: flags)
        #else
        XCUIElement.perform(withKeyModifiers: flags) { app.typeKey(key, modifierFlags: []) }
        #endif
    }

    /// The system's save screen has a name box or, sometimes on iPhone, only its own bar with Save in it.
    private func saveScreenOpens() -> Bool {
        let bar = app.navigationBars["FullDocumentManagerViewControllerNavigationBar"]
        for _ in 1...20 {
            if app.textFields.firstMatch.exists || bar.exists { return true }
            sleep(1)
        }
        return false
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

    func testReadingAloudStartsAtTheTop() {
        launchWithSample()
        openReadMenu()
        XCTAssertTrue(command("Read aloud from the start").waitForExistence(timeout: 5))
        press(command("Read aloud from the start"))
        openReadMenu()
        XCTAssertTrue(command("Pause reading").waitForExistence(timeout: 5))
    }

    func testArrowKeysMoveTheCursorAndTypingChangesNothing() {
        launchWithSample(["-pretendHardwareKeyboard"])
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
        launchWithSample(["-pretendHardwareKeyboard"])
        app.typeKey(.tab, modifierFlags: [])
        sleep(1)
        app.typeKey(.downArrow, modifierFlags: [])
        openReadMenu()
        XCTAssertTrue(command("Read aloud from the start").waitForExistence(timeout: 5), "Tab should move out of the document")
    }

    func testShortcutHeadings() {
        launchWithSample(["-pretendHardwareKeyboard"])
        let heading = app.descendants(matching: .any)["Tools, heading level 2"].firstMatch
        let listed = press("h", [.command, .shift], shows: heading)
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
        launchWithSample(["-pretendHardwareKeyboard"])
        XCTAssertTrue(press("t", [.command, .shift], shows: app.staticTexts["Plant the beans."].firstMatch))
        picture("one-item-at-a-time")
        XCTAssertTrue(press("t", [.command, .shift], shows: documentText))
    }

    func testShortcutUpload() {
        launchWithSample(["-pretendHardwareKeyboard"])
        XCTAssertTrue(press("o", .command, shows: app.descendants(matching: .any)["Cancel"].firstMatch), "Command-O should open the file picker")
    }

    func testShortcutConvert() {
        launchWithSample(["-pretendHardwareKeyboard"])
        let format = app.buttons["Save as PDF…"].firstMatch
        let offered = press("s", [.command, .shift], shows: format)
        XCTAssertTrue(offered, "Command-Shift-S should offer the formats")
        picture("convert")
        guard offered else { return }
        press(format)
        XCTAssertTrue(saveScreenOpens(), "The system's save screen should open")
    }

    func testShortcutBackToUpload() {
        launchWithSample(["-pretendHardwareKeyboard"])
        XCTAssertTrue(press("u", [.command, .shift], shows: app.descendants(matching: .any)["Read the privacy policy on the web"].firstMatch))
        XCTAssertFalse(documentText.exists)
    }

    func testShortcutReadAloud() {
        launchWithSample(["-pretendHardwareKeyboard"])
        pressKey("r", [.command, .shift])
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
        XCTAssertTrue(saveScreenOpens(), "The system's save screen should open")
        picture("save-word")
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

    #if os(iOS)
func testProbeVoiceOver() {
        let vo: XCUIElement.KeyModifierFlags = [.control, .option]
        func mark(_ name: String) { print("VOMARK \(Date().timeIntervalSince1970) \(name)") }
        func say(_ name: String, _ key: String, _ flags: XCUIElement.KeyModifierFlags = [], _ wait: UInt32 = 3) {
            mark(name)
            if flags.isEmpty { app.typeKey(key, modifierFlags: []) } else { pressKey(key, flags) }
            sleep(wait)
        }
        let down = XCUIKeyboardKey.downArrow.rawValue, right = XCUIKeyboardKey.rightArrow.rawValue, left = XCUIKeyboardKey.leftArrow.rawValue
        mark("start screen"); launch(); sleep(5)
        for i in 1...10 { say("start screen, next \(i)", right, vo, 4) }
        mark("open a document, keyboard connected"); launch(["-openSampleDocument", "-pretendHardwareKeyboard"]); sleep(6)
        for i in 1...12 { say("down \(i)", down) }
        say("top", XCUIKeyboardKey.upArrow.rawValue, .command)
        for i in 1...3 { say("next heading \(i)", "h", [.control, .option, .command]) }
        for i in 1...2 { say("previous heading \(i)", "h", [.control, .option, .command, .shift]) }
        say("next table", "t", [.control, .option, .command])
        say("typing x", "x")
        for i in 1...6 { say("previous item \(i)", left, vo) }
        say("Command-Shift-S", "s", [.command, .shift], 4)
        for i in 1...4 { say("formats, next \(i)", right, vo) }
        mark("open a document, touch only"); launch(["-openSampleDocument"]); sleep(6)
        for i in 1...3 { say("touch only, next heading \(i)", "h", [.control, .option, .command]) }
        mark("back to upload"); app.buttons["Back to upload screen"].firstMatch.tap(); sleep(6)
        mark("end")
    }
    func testProbeTabThrough() {
        func tour(_ name: String, _ n: Int) {
            for i in 1...n {
                app.typeKey(.tab, modifierFlags: [])
                usleep(500_000)
                let f = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).allElementsBoundByIndex
                print("TAB \(name) \(i): " + f.map { "\($0.elementType.rawValue) \($0.label)" }.joined(separator: " | "))
            }
        }
        launch(); sleep(3); tour("start", 9)
        launchWithSample(["-pretendHardwareKeyboard"]); tour("document", 9)
        print("ORDER document:\n\(app.debugDescription)")
    }
    #endif

    #if os(iOS)
    /// VoiceOver swipes follow this order: each heading before what it introduces.
    func testReadingOrder() {
        launch()
        XCTAssertTrue(app.buttons["Upload file to convert"].firstMatch.waitForExistence(timeout: 20))
        let screen = app.debugDescription
        print("ORDER start:\n\(screen)")
        var last = screen.startIndex
        for name in ["Upload file to convert", "Choose a photo", "Type or paste text", "Opens", "Saves as"] {
            guard let found = screen.range(of: "label: '\(name)'", range: last..<screen.endIndex) else {
                XCTFail("\(name) is missing or out of order"); return
            }
            last = found.upperBound
        }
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
        pressKey("t", [.command, .shift])
        sleep(1)
        try audit("one item at a time")
    }

    /// Not run on Mac, where it reports the system's own window parts.
    private func audit(_ screen: String) throws {
        try app.performAccessibilityAudit { issue in
            // The system shortens a long title in the bar; VoiceOver still reads all of it.
            if screen != "start", issue.auditType == .textClipped, issue.element?.frame.minY ?? 999 < 110 { return true }
            // Text it thinks it saw in the picture of the screen, with no control to point to.
            if issue.element == nil { return true }
            print("AUDIT [\(screen)] \(issue.compactDescription) | \(issue.element?.debugDescription.prefix(160) ?? "no element")")
            return false
        }
    }
    #endif
}
