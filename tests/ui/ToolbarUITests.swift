import XCTest

final class ToolbarUITests: XCTestCase {
    func testSingleTapExpansionCollapseDragAndPersistence() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--toolbar-ui-test"]
        app.launch()
        let toggle = app.buttons["toolbar.toggle"]
        let reload = app.buttons["toolbar.reload"]
        let paste = app.descendants(matching: .any)["toolbar.paste"]
        let screenshot = app.buttons["toolbar.screenshot"]
        let back = app.buttons["toolbar.back"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 12))
        XCTAssertTrue(toggle.isHittable)

        // Touches outside the floating capsule must reach the underlying WKWebView.
        let webButton = app.webViews.buttons["Tap web page"]
        XCTAssertTrue(webButton.waitForExistence(timeout: 10))
        XCTAssertTrue(webButton.isHittable)
        webButton.tap()
        XCTAssertTrue(app.webViews.staticTexts["Web tap received"].waitForExistence(timeout: 5))
        let webInput = app.webViews.textFields["Web input test"]
        XCTAssertTrue(webInput.isHittable)
        webInput.tap()
        webInput.typeText("touch passthrough")
        XCTAssertEqual(webInput.value as? String, "touch passthrough")
        if reload.exists && reload.isHittable { toggle.tap() }
        XCTAssertFalse(reload.isHittable)

        // Single real taps, repeated; no accessibility-action shortcut.
        for _ in 0..<3 {
            toggle.tap()
            XCTAssertTrue(reload.waitForExistence(timeout: 3))
            XCTAssertTrue(reload.isHittable)
            XCTAssertTrue(paste.isHittable)
            XCTAssertTrue(screenshot.isHittable)
            XCTAssertTrue(back.exists)
            XCTAssertTrue(toggle.isHittable)
            XCTAssertFalse(app.buttons["toolbar.share"].exists)
            // Expanded toolbar must remain non-modal: the web page still receives taps.
            webButton.tap()
            XCTAssertTrue(app.webViews.staticTexts["Web tap received"].exists)
            XCTAssertLessThan(reload.frame.minY, paste.frame.minY)
            XCTAssertLessThan(paste.frame.minY, screenshot.frame.minY)
            XCTAssertLessThan(screenshot.frame.minY, back.frame.minY)
            XCTAssertLessThan(back.frame.minY, toggle.frame.minY)
            toggle.tap()
            XCTAssertFalse(reload.isHittable)
            XCTAssertTrue(toggle.isHittable)
        }

        // Drag the collapsed button well away from the edge. It must not expand.
        let old = toggle.frame
        let destination = app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.40))
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: destination)
        XCTAssertFalse(reload.isHittable)
        XCTAssertGreaterThan(abs(toggle.frame.midX - old.midX), 25)
        let moved = toggle.frame
        app.terminate()
        app.launch()
        XCTAssertTrue(toggle.waitForExistence(timeout: 8))
        XCTAssertFalse(reload.isHittable)
        XCTAssertEqual(toggle.frame.midX, moved.midX, accuracy: 6)
        XCTAssertEqual(toggle.frame.midY, moved.midY, accuracy: 6)
        toggle.tap()
        XCTAssertTrue(reload.waitForExistence(timeout: 3))
        XCTAssertTrue(reload.isHittable)
        // Drag from a real action button. It must not perform the action or collapse.
        let expandedStart = reload.frame
        reload.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.35)))
        XCTAssertTrue(reload.isHittable)
        XCTAssertTrue(toggle.isHittable)
        XCTAssertGreaterThan(abs(reload.frame.midX - expandedStart.midX), 25)
        toggle.tap()
        XCTAssertFalse(reload.isHittable)
    }

    func testNativePasteSupportsTextImageAndFiles() throws {
        assertNativePaste("--toolbar-paste-test-text", expected: "Pasted text: Native clipboard text")
        assertNativePaste("--toolbar-paste-test-image", expected: "Pasted image")
        assertNativePaste("--toolbar-paste-test-file", expected: "Pasted file")
    }

    private func assertNativePaste(_ launchArgument: String, expected: String,
                                   file: StaticString = #file, line: UInt = #line) {
        let app = XCUIApplication()
        app.launchArguments = ["--toolbar-ui-test", launchArgument]
        app.launch()

        let composerReady = app.webViews.staticTexts["No paste"]
        XCTAssertTrue(composerReady.waitForExistence(timeout: 10), file: file, line: line)

        let toggle = app.buttons["toolbar.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 8), file: file, line: line)
        let paste = app.descendants(matching: .any)["toolbar.paste"]
        if !paste.isHittable { toggle.tap() }
        XCTAssertTrue(paste.waitForExistence(timeout: 5), file: file, line: line)

        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"),
                                                object: paste)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 5), .completed, file: file, line: line)
        paste.tap()

        let result = app.webViews.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", expected)).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 10), file: file, line: line)
        app.terminate()
    }
}
