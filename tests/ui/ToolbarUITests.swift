import XCTest

final class ToolbarUITests: XCTestCase {
    // A busy macOS runner can launch the WebKit process slowly. Wait for the
    // actual fixture, not a fixed sleep. On failure retain the screen and UI tree.
    private func requireFixture(_ text: String, in app: XCUIApplication,
                                timeout: TimeInterval = 60,
                                file: StaticString = #filePath, line: UInt = #line) {
        // Retry only initial fixture startup, never assertions after user interaction.
        // A wedged WebContent/AX process may not recover by waiting longer.
        let started = ProcessInfo.processInfo.systemUptime
        for attempt in 1...2 {
            let marker = app.webViews.staticTexts[text]
            if marker.waitForExistence(timeout: timeout) {
                print("Fixture ready: \(text), attempt \(attempt), \(Int((ProcessInfo.processInfo.systemUptime - started) * 1000)) ms")
                return
            }
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = "Fixture startup failure (attempt \(attempt))"
            screenshot.lifetime = .keepAlways
            add(screenshot)
            let hierarchy = XCTAttachment(string: app.debugDescription)
            hierarchy.name = "Fixture UI hierarchy (attempt \(attempt))"
            hierarchy.lifetime = .keepAlways
            add(hierarchy)
            if attempt == 1 {
                print("Fixture not ready: \(text); relaunching once")
                app.terminate()
                app.launch()
            }
        }
        XCTFail("Fixture did not become ready after two launches: \(text)", file: file, line: line)
    }

    func testNonConversationNestedPagesAndSettingsScrollWithNativeGestures() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--toolbar-ui-test", "--nonchat-scroll-ui-test", "-AppleLanguages", "(en)"]
        app.launch()
        requireFixture("Directory at top", in: app, timeout: 90)
        let web = app.webViews.firstMatch
        XCTAssertTrue(web.exists)
        web.swipeUp()
        XCTAssertTrue(web.staticTexts["Directory scrolled"].waitForExistence(timeout: 5))
        web.buttons["Open settings"].tap()
        XCTAssertTrue(web.staticTexts["Settings at top"].waitForExistence(timeout: 5))
        web.swipeUp()
        XCTAssertTrue(web.staticTexts["Settings scrolled"].waitForExistence(timeout: 5))
        web.swipeDown()
        // A second upward swipe must still work; no root refresh/reload.
        web.swipeUp()
        XCTAssertTrue(web.staticTexts["Settings scrolled"].waitForExistence(timeout: 5))
        XCTAssertTrue(web.buttons["Open settings"].exists)
    }

    func testDockedToolbarComposerVisibilityAndLayoutPersistence() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--toolbar-ui-test", "--toolbar-layout-ui-test", "--clipboard-ui-test"]
        app.launch()
        requireFixture("Waiting for text", in: app)
        let toggle = app.buttons["toolbar.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 8))
        let editor = app.webViews.textViews["Composer"]
        // WebKit may represent a contenteditable textbox as a text field.
        let composer = app.webViews.descendants(matching: .any).matching(identifier: "Composer").firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 8) || editor.exists)
        toggle.press(forDuration: 0.6)
        let dock = app.buttons["toolbar.layout.1"]
        XCTAssertTrue(dock.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["toolbar.action.find"].exists)
        XCTAssertTrue(app.buttons["toolbar.action.exportChat"].exists)
        XCTAssertTrue(app.buttons["toolbar.action.downloads"].exists)
        XCTAssertTrue(app.buttons["toolbar.action.home"].exists)
        XCTAssertEqual(app.buttons["toolbar.action.home"].label, "New chat")
        XCTAssertTrue(app.buttons["toolbar.zoomOut"].exists)
        XCTAssertTrue(app.buttons["toolbar.zoomReset"].exists)
        XCTAssertTrue(app.buttons["toolbar.zoomIn"].exists)
        dock.tap()
        XCTAssertEqual(toggle.label, "Hide composer")
        let reload = app.buttons["toolbar.reload"]
        XCTAssertTrue(reload.isHittable)
        XCTAssertEqual(reload.frame.midY, toggle.frame.midY, accuracy: 2)
        // The fixed-bottom fixture already supplies 20pt of web spacing.
        // After the bridge settles the actual composer, not the web frame,
        // must be aligned with the seven equal-width toolbar buttons.
        let aligned = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            abs(toggle.frame.minY - composer.frame.maxY - 5) <= 3 &&
            abs(reload.frame.minX - composer.frame.minX) <= 3 &&
            abs(toggle.frame.maxX - composer.frame.maxX) <= 3
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [aligned], timeout: 12), .completed)
        XCTAssertGreaterThanOrEqual(reload.frame.width, 44)
        let dockedWebBottom = app.webViews.firstMatch.frame.maxY
        composer.tap()
        if app.keyboards.firstMatch.waitForExistence(timeout: 5) {
            let keyboard = app.keyboards.firstMatch
            let clearKeyboard = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                toggle.frame.maxY <= keyboard.frame.minY + 3 && toggle.isHittable
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [clearKeyboard], timeout: 10), .completed)
        }
        toggle.tap()
        XCTAssertEqual(toggle.label, "Show composer")
        let hidden = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: composer)
        XCTAssertEqual(XCTWaiter.wait(for: [hidden], timeout: 5), .completed)
        let retainedViewport = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            abs(app.webViews.firstMatch.frame.maxY - dockedWebBottom) <= 3
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [retainedViewport], timeout: 5), .completed,
                       "Keep the measured reserve while the composer is hidden and the keyboard is dismissed")
        toggle.tap()
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.label, "Hide composer")
        XCTAssertEqual(toggle.frame.minY - composer.frame.maxY, 5, accuracy: 3)
        app.terminate()
        app.launch()
        requireFixture("Waiting for text", in: app)
        XCTAssertTrue(toggle.waitForExistence(timeout: 8))
        XCTAssertEqual(toggle.label, "Hide composer")
        toggle.press(forDuration: 0.6)
        let floating = app.buttons["toolbar.layout.0"]
        XCTAssertTrue(floating.waitForExistence(timeout: 5))
        floating.tap()
        XCTAssertTrue(["Expand toolbar", "Collapse toolbar"].contains(toggle.label))
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(app.webViews.firstMatch.frame.maxY, dockedWebBottom + 20)
    }

    func testToolbarControlsExposeStableAccessibilityLabelsAndState() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--toolbar-ui-test"]
        app.launch()

        let toggle = app.buttons["toolbar.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 12))
        // Other tests intentionally persist the toolbar's state across launches.
        // Normalize via the real control rather than relying on test order.
        if toggle.value as? String == "Expanded" { toggle.tap() }
        XCTAssertEqual(toggle.label, "Expand toolbar")
        XCTAssertEqual(toggle.value as? String, "Collapsed")

        toggle.tap()
        let reload = app.buttons["toolbar.reload"]
        let paste = app.buttons["toolbar.paste"]
        let photos = app.buttons["toolbar.photos"]
        let screenshot = app.buttons["toolbar.screenshot"]
        let back = app.buttons["toolbar.back"]
        let forward = app.buttons["toolbar.forward"]
        let camera = app.buttons["toolbar.camera"]

        XCTAssertTrue(reload.waitForExistence(timeout: 3))
        XCTAssertEqual(toggle.label, "Collapse toolbar")
        XCTAssertEqual(toggle.value as? String, "Expanded")
        XCTAssertEqual(reload.label, "Reload page")
        XCTAssertEqual(paste.label, "Paste")
        XCTAssertEqual(photos.label, "Choose photos")
        XCTAssertEqual(screenshot.label, "Capture screenshot")
        XCTAssertEqual(back.label, "Go back")
        XCTAssertEqual(forward.label, "Go forward")
        XCTAssertEqual(camera.label, "Quick camera")
        XCTAssertGreaterThanOrEqual(reload.frame.width, 44)
        XCTAssertGreaterThanOrEqual(reload.frame.height, 44)
        XCTAssertGreaterThanOrEqual(photos.frame.height, 44)
        XCTAssertGreaterThanOrEqual(toggle.frame.width, 44)
        XCTAssertGreaterThanOrEqual(toggle.frame.height, 44)
        XCTAssertGreaterThanOrEqual(camera.frame.height, 44)
        XCTAssertTrue(toggle.isHittable)
        let cameraHittable = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "isHittable == true"), object: camera)
        XCTAssertEqual(XCTWaiter.wait(for: [cameraHittable], timeout: 3), .completed)
    }

    func testDownloadsListsAndFindsFilesAcrossFormats() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--toolbar-ui-test", "--downloads-ui-test", "-AppleLanguages", "(en)"]
        app.launch()
        requireFixture("Waiting for web tap", in: app)

        let toggle = app.buttons["toolbar.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 8))
        toggle.press(forDuration: 0.6)
        let downloads = app.buttons["toolbar.action.downloads"]
        XCTAssertTrue(downloads.waitForExistence(timeout: 5))
        downloads.tap()
        let report = app.buttons["downloads.file.Report.txt"]
        let archive = app.buttons["downloads.file.Archive.ipa"]
        XCTAssertTrue(report.waitForExistence(timeout: 8))
        XCTAssertTrue(archive.exists)
        XCTAssertTrue(app.buttons["downloads.more"].exists ||
                      app.navigationBars["Downloads"].buttons["More options"].waitForExistence(timeout: 3) ||
                      app.buttons["More options"].exists)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "2 files")).firstMatch.exists)
        let listScreenshot = XCTAttachment(screenshot: app.screenshot())
        listScreenshot.name = "Downloads list"
        listScreenshot.lifetime = .keepAlways
        add(listScreenshot)

        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 15))
        search.typeText("archive")
        let entered = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "archive"), object: search)
        XCTAssertEqual(XCTWaiter.wait(for: [entered], timeout: 10), .completed, "Search field must receive the complete query")
        let filtered = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: report)
        XCTAssertEqual(XCTWaiter.wait(for: [filtered], timeout: 15), .completed)
        XCTAssertTrue(archive.exists)
        let searchScreenshot = XCTAttachment(screenshot: app.screenshot())
        searchScreenshot.name = "Downloads search"
        searchScreenshot.lifetime = .keepAlways
        add(searchScreenshot)

        search.typeText("-missing")
        let emptySearch = app.staticTexts["No matching files."]
        XCTAssertTrue(emptySearch.waitForExistence(timeout: 5))
        let archiveHidden = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: archive)
        XCTAssertEqual(XCTWaiter.wait(for: [archiveHidden], timeout: 5), .completed)
        XCTAssertFalse(report.exists)

        let clearSearch = search.buttons["Clear text"]
        if clearSearch.exists && clearSearch.isHittable {
            clearSearch.tap()
        } else if app.buttons["Cancel"].exists {
            app.buttons["Cancel"].tap()
        }
        XCTAssertTrue(report.waitForExistence(timeout: 5))
        XCTAssertTrue(archive.waitForExistence(timeout: 5))
        let emptyCleared = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: emptySearch)
        XCTAssertEqual(XCTWaiter.wait(for: [emptyCleared], timeout: 5), .completed)

        let archivesFilter = app.buttons["Archives"]
        if archivesFilter.exists && archivesFilter.isHittable {
            archivesFilter.tap()
        }
        search.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 15))
        search.typeText("missing")
        XCTAssertTrue(emptySearch.waitForExistence(timeout: 5))
        let showAllFiles = app.buttons["downloads.showAllFiles"]
        XCTAssertTrue(showAllFiles.waitForExistence(timeout: 5))
        XCTAssertEqual(showAllFiles.label, "Show all files")
        showAllFiles.tap()
        XCTAssertTrue(report.waitForExistence(timeout: 5))
        XCTAssertTrue(archive.waitForExistence(timeout: 5))
        let emptyReset = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: emptySearch)
        XCTAssertEqual(XCTWaiter.wait(for: [emptyReset], timeout: 5), .completed)
    }

    func testPreviousSentMessageJumpsImmediatelyThroughNativeToolbar() throws {
        try checkSentMessageNavigation(modern: false)
    }

    func testPreviousSentMessageJumpsInModernReversedTimeline() throws {
        try checkSentMessageNavigation(modern: true)
    }

    private func checkSentMessageNavigation(modern: Bool) throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--toolbar-ui-test", "--response-navigation-ui-test", "-AppleLanguages", "(en)"]
        if modern { app.launchArguments.append("--response-navigation-modern") }
        app.launch()
        requireFixture("At bottom", in: app, timeout: 90)
        let jump = app.buttons["toolbar.previousResponse"]
        XCTAssertTrue(jump.waitForExistence(timeout: 8))
        XCTAssertTrue(jump.isHittable)
        for name in ["Third sent message start", "Second sent message start", "First sent message start"] {
            jump.tap()
            XCTAssertTrue(app.webViews.staticTexts[name].waitForExistence(timeout: 3),
                          "Native tap must land at \(name)")
        }
        jump.tap()
        XCTAssertTrue(app.webViews.staticTexts["First sent message start"].exists)
        XCTAssertTrue(app.staticTexts["Already at your first sent message."].waitForExistence(timeout: 3))
        app.buttons["toolbar.scrollBottom"].tap()
        XCTAssertTrue(app.webViews.staticTexts["At bottom"].waitForExistence(timeout: 5))
        jump.tap()
        XCTAssertTrue(app.webViews.staticTexts["Third sent message start"].waitForExistence(timeout: 3))
        jump.press(forDuration: 0.5)
        let list = app.navigationBars["Sent messages"]
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        let second = app.cells["responses.item.1"]
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        XCTAssertTrue(second.staticTexts["Question two"].exists)
        let third = app.cells["responses.item.2"]
        XCTAssertTrue(third.exists)
        XCTAssertEqual(third.staticTexts["Question three"].value as? String, "Current")
        let table = app.tables["responses.list"]
        XCTAssertEqual(table.cells.count, 3, "Only sent messages belong in the picker")
        XCTAssertFalse(table.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Processed in")).firstMatch.exists)
        XCTAssertLessThan(table.frame.height, app.frame.height * 0.7, "Three messages must use a compact sheet")
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = modern ? "Sent messages — modern" : "Sent messages — legacy"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        second.tap()
        XCTAssertTrue(app.webViews.staticTexts["Second sent message start"].waitForExistence(timeout: 5))
        XCTAssertFalse(list.exists)
        jump.tap()
        XCTAssertTrue(app.webViews.staticTexts["First sent message start"].waitForExistence(timeout: 3))
    }

    func testToolbarSettingsCustomizationAndNativeUpdateAlert() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--toolbar-ui-test", "--toolbar-settings-ui-test", "--update-available-ui-test", "-AppleLanguages", "(en)"]
        app.launch()
        requireFixture("Waiting for web tap", in: app)

        let toggle = app.buttons["toolbar.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 8))
        toggle.press(forDuration: 0.6)
        let exportChatRow = app.buttons["toolbar.action.exportChat"]
        XCTAssertTrue(exportChatRow.waitForExistence(timeout: 5))
        XCTAssertEqual(exportChatRow.label, "Export chat")
        let quickZoomOut = app.buttons["toolbar.zoomOut"]
        let quickZoomReset = app.buttons["toolbar.zoomReset"]
        let quickZoomIn = app.buttons["toolbar.zoomIn"]
        XCTAssertTrue(quickZoomOut.waitForExistence(timeout: 5))
        XCTAssertTrue(quickZoomReset.exists)
        XCTAssertTrue(quickZoomIn.exists)
        XCTAssertTrue(quickZoomIn.isHittable)
        quickZoomIn.tap()
        let quickZoomedIn = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "105%"), object: quickZoomReset)
        XCTAssertEqual(XCTWaiter.wait(for: [quickZoomedIn], timeout: 5), .completed)
        XCTAssertTrue(quickZoomReset.isEnabled)
        quickZoomOut.tap()
        let quickZoomedOut = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "100%"), object: quickZoomReset)
        XCTAssertEqual(XCTWaiter.wait(for: [quickZoomedOut], timeout: 5), .completed)
        quickZoomIn.tap()
        let quickZoomedAgain = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "105%"), object: quickZoomReset)
        XCTAssertEqual(XCTWaiter.wait(for: [quickZoomedAgain], timeout: 5), .completed)
        quickZoomReset.tap()
        let quickZoomRestored = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "100%"), object: quickZoomReset)
        XCTAssertEqual(XCTWaiter.wait(for: [quickZoomRestored], timeout: 5), .completed)

        let settingsRow = app.buttons["toolbar.action.settings"]
        XCTAssertTrue(settingsRow.waitForExistence(timeout: 5))
        settingsRow.tap()

        XCTAssertTrue(app.navigationBars["Toolbar settings"].waitForExistence(timeout: 5))
        func reveal(_ element: XCUIElement, maxDrags: Int = 14) {
            let list = app.collectionViews.firstMatch
            let container = list.exists ? list : app
            let start = container.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
            let end = container.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.28))
            for _ in 0..<maxDrags {
                if element.exists && element.isHittable &&
                    element.frame.midY < container.frame.maxY - 60 {
                    return
                }
                start.press(forDuration: 0.05, thenDragTo: end)
            }
        }

        let layoutPicker = app.segmentedControls["settings.layoutPicker"]
        let dockedSegment = layoutPicker.exists ? layoutPicker.buttons["Docked toolbar"] : app.buttons["Docked toolbar"]
        reveal(dockedSegment)
        XCTAssertTrue(dockedSegment.waitForExistence(timeout: 5))
        if !dockedSegment.isSelected { dockedSegment.tap() }

        let gapSlider = app.sliders["settings.gapSlider"]
        reveal(gapSlider)
        XCTAssertTrue(gapSlider.waitForExistence(timeout: 5))
        let initialGap = gapSlider.value as? String ?? ""
        XCTAssertTrue(initialGap.hasSuffix(" pt"), "Expected gap slider accessibilityValue in pt, got '\(initialGap)'")
        XCTAssertEqual(app.staticTexts["settings.gapValue"].label, initialGap)
        gapSlider.adjust(toNormalizedSliderPosition: 0.5)
        let gapUpdated = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let value = gapSlider.value as? String ?? ""
            return value.hasSuffix(" pt") && value != initialGap
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [gapUpdated], timeout: 5), .completed)
        XCTAssertEqual(app.staticTexts["settings.gapValue"].label, gapSlider.value as? String)

        let opacitySlider = app.sliders["settings.opacitySlider"]
        reveal(opacitySlider)
        XCTAssertTrue(opacitySlider.waitForExistence(timeout: 5))
        let initialOpacity = opacitySlider.value as? String ?? ""
        XCTAssertTrue(initialOpacity.hasSuffix("%"), "Expected opacity slider accessibilityValue in %, got '\(initialOpacity)'")
        opacitySlider.adjust(toNormalizedSliderPosition: 0.25)
        let opacityUpdated = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let value = opacitySlider.value as? String ?? ""
            return value.hasSuffix("%") && value != initialOpacity
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [opacityUpdated], timeout: 5), .completed)

        let zoomIn = app.buttons["settings.zoomIn"]
        reveal(zoomIn)
        XCTAssertTrue(zoomIn.waitForExistence(timeout: 5))
        zoomIn.tap()
        let zoomReset = app.buttons["settings.zoomReset"]
        let zoomed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "105%"), object: zoomReset)
        XCTAssertEqual(XCTWaiter.wait(for: [zoomed], timeout: 5), .completed)
        zoomReset.tap()
        let zoomRestored = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "100%"), object: zoomReset)
        XCTAssertEqual(XCTWaiter.wait(for: [zoomRestored], timeout: 5), .completed)

        let removeScreenshot = app.buttons["settings.remove.screenshot"]
        reveal(removeScreenshot)
        XCTAssertTrue(removeScreenshot.waitForExistence(timeout: 5))
        removeScreenshot.tap()

        let addScrollBottom = app.buttons["settings.add.scrollBottom"]
        reveal(addScrollBottom)
        XCTAssertTrue(addScrollBottom.waitForExistence(timeout: 5))
        addScrollBottom.tap()

        let checkUpdates = app.buttons["settings.checkUpdates"]
        reveal(checkUpdates)
        XCTAssertTrue(checkUpdates.waitForExistence(timeout: 5))
        checkUpdates.tap()

        let updateAlert = app.alerts["Update Available"]
        XCTAssertTrue(updateAlert.waitForExistence(timeout: 5))
        XCTAssertTrue(updateAlert.buttons["Download"].exists)
        XCTAssertTrue(updateAlert.buttons["Release notes"].exists)
        XCTAssertTrue(updateAlert.buttons["Later"].exists)
        updateAlert.buttons["Later"].tap()

        app.buttons["settings.done"].tap()
        if toggle.value as? String == "Collapsed" { toggle.tap() }
        XCTAssertTrue(app.buttons["toolbar.scrollBottom"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["toolbar.screenshot"].exists)

        // Restore defaults through Settings so subsequent tests see clean defaults.
        toggle.press(forDuration: 0.6)
        XCTAssertTrue(settingsRow.waitForExistence(timeout: 5))
        settingsRow.tap()
        XCTAssertTrue(app.navigationBars["Toolbar settings"].waitForExistence(timeout: 5))
        let reset = app.buttons["settings.reset"]
        reveal(reset, maxDrags: 16)
        XCTAssertTrue(reset.waitForExistence(timeout: 5))
        reset.tap()
        XCTAssertTrue(app.buttons["settings.undoReset"].waitForExistence(timeout: 5))
        app.buttons["settings.done"].tap()
        if toggle.value as? String == "Collapsed" { toggle.tap() }
        XCTAssertTrue(app.buttons["toolbar.screenshot"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["toolbar.scrollBottom"].exists)
    }

    func testClipboardTextImageAndFileThroughRealToolbar() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--toolbar-ui-test", "--clipboard-ui-test"]
        app.launch()
        requireFixture("Waiting for text", in: app)
        let toggle = app.buttons["toolbar.toggle"]
        let paste = app.buttons["toolbar.paste"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 8))
        if !paste.isHittable { toggle.tap() }
        XCTAssertTrue(paste.isHittable)
        paste.tap()
        XCTAssertTrue(app.webViews.staticTexts["Text pasted"].waitForExistence(timeout: 12))
        XCTAssertTrue(app.webViews.staticTexts["Image and file pasted"].waitForExistence(timeout: 12))
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: paste)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 5), .completed)
        XCTAssertFalse(app.alerts["ChatGPT Web"].exists)
    }

    func testHoldPasteSelectsOnlyOneClipboardItem() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--toolbar-ui-test", "--clipboard-ui-test"]
        app.launch()
        requireFixture("Waiting for text", in: app)
        let toggle = app.buttons["toolbar.toggle"]
        let paste = app.buttons["toolbar.paste"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 8))
        if !paste.isHittable { toggle.tap() }
        XCTAssertTrue(paste.isHittable)
        // Releasing on the original icon cancels, never triggers paste-all.
        paste.press(forDuration: 0.8)
        XCTAssertTrue(app.webViews.staticTexts["Waiting for text"].exists)
        XCTAssertTrue(app.webViews.staticTexts["Waiting for files"].exists)
        // Text selection focuses the composer and can resize the surface for
        // the keyboard. Resolve fresh coordinates for every hold, not just once.
        func choose(_ index: Int) {
            let viewport = app.webViews.firstMatch.frame
            let anchor = paste.frame
            let leftRoom = max(0,anchor.minX-viewport.minX-16)
            let rightRoom = max(0,viewport.maxX-anchor.maxX-16)
            let width = min(248,max(leftRoom,rightRoom))
            let x = leftRoom >= rightRoom ? anchor.minX-8-width/2 : anchor.maxX+8+width/2
            let height = min(202,viewport.height-16)
            let top = max(viewport.minY+8, min(viewport.maxY-8-height, anchor.midY-63))
            let y = top+36+27+CGFloat(index)*54
            XCTAssertGreaterThanOrEqual(viewport.maxY, y)
            print("Clipboard gesture row=\(index) viewport=\(viewport) anchor=\(anchor) target=\(x),\(y)")
            let destination = app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: x-app.frame.minX, dy: y-app.frame.minY))
            paste.coordinate(withNormalizedOffset: CGVector(dx: 0.5,dy: 0.5))
                .press(forDuration: 0.9, thenDragTo: destination)
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: paste)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 8), .completed)
        }
        choose(1)
        XCTAssertTrue(app.webViews.staticTexts["Image pasted without URL"].waitForExistence(timeout: 12))
        XCTAssertTrue(app.webViews.staticTexts["Waiting for text"].exists, "Image selection does not paste the other items")
        choose(0)
        XCTAssertTrue(app.webViews.staticTexts["Text pasted"].waitForExistence(timeout: 12))
        XCTAssertTrue(app.webViews.staticTexts["Image pasted without URL"].exists, "Text selection does not attach files")
        choose(2)
        XCTAssertTrue(app.webViews.staticTexts["Selected file pasted"].waitForExistence(timeout: 12))
        XCTAssertFalse(app.alerts["ChatGPT Web"].exists)
    }

    func testClipboardTextBudgetIncludesSeparatorBetweenItems() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--toolbar-ui-test", "--clipboard-ui-test", "--clipboard-text-limit-ui-test", "-AppleLanguages", "(en)"]
        app.launch()
        requireFixture("Waiting for text", in: app)
        let toggle = app.buttons["toolbar.toggle"]
        let paste = app.buttons["toolbar.paste"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 8))
        if !paste.isHittable { toggle.tap() }
        XCTAssertTrue(paste.isHittable)
        paste.tap()
        let notice = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "Clipboard exceeds the paste limit")).firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 10))
        XCTAssertTrue(app.webViews.staticTexts["Waiting for text"].exists)
    }

    func testImageWithTextAliasUsesPhotoUploadInsteadOfText() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--toolbar-ui-test", "--clipboard-ui-test", "--clipboard-image-alias-test"]
        app.launch()
        requireFixture("Waiting for files", in: app)
        let toggle = app.buttons["toolbar.toggle"]
        let paste = app.buttons["toolbar.paste"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 8))
        if !paste.isHittable { toggle.tap() }
        XCTAssertTrue(paste.isHittable)
        paste.tap()
        XCTAssertTrue(app.webViews.staticTexts["Image pasted without URL"].waitForExistence(timeout: 12))
        XCTAssertFalse(app.alerts["ChatGPT Web"].exists)
    }

    func testForwardedImageDoesNotShowNativeAlert() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--toolbar-ui-test", "--clipboard-ui-test", "--clipboard-forwarded-test"]
        app.launch()
        requireFixture("Waiting for files", in: app)
        let toggle = app.buttons["toolbar.toggle"]
        let paste = app.buttons["toolbar.paste"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 8))
        if !paste.isHittable { toggle.tap() }
        XCTAssertTrue(paste.isHittable)
        paste.tap()
        XCTAssertTrue(app.webViews.staticTexts["Image forwarded silently"].waitForExistence(timeout: 12))
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: paste)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 5), .completed)
        XCTAssertFalse(app.alerts["ChatGPT Web"].exists)
        XCTAssertTrue(paste.isHittable)
    }

    func testRealFileURLClipboard() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--toolbar-ui-test", "--clipboard-ui-test", "--clipboard-file-url-test"]
        app.launch()
        requireFixture("Waiting for files", in: app)
        let toggle = app.buttons["toolbar.toggle"]
        let paste = app.buttons["toolbar.paste"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 8))
        if !paste.isHittable { toggle.tap() }
        XCTAssertTrue(paste.isHittable)
        paste.tap()
        XCTAssertTrue(app.webViews.staticTexts["Real file pasted"].waitForExistence(timeout: 12))
        XCTAssertFalse(app.alerts["ChatGPT Web"].exists)
    }

    func testQuickCameraHoldReleaseAttachesPhotoWithoutChangingDraft() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--toolbar-ui-test", "--quick-camera-ui-test"]
        app.launch()
        requireFixture("Waiting for camera", in: app)
        let toggle = app.buttons["toolbar.toggle"]
        let camera = app.buttons["toolbar.camera"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 8))
        if !camera.isHittable { toggle.tap() }
        XCTAssertTrue(camera.isHittable)
        camera.tap()
        XCTAssertTrue(app.webViews.staticTexts["Waiting for camera"].exists)
        // Release before the simulated camera is ready: no attachment.
        camera.press(forDuration: 0.25)
        XCTAssertTrue(app.webViews.staticTexts["Waiting for camera"].exists)
        XCTAssertFalse(app.buttons["camera.cancel"].exists, "Cold-start cancellation must remove the preview shell")
        // Horizontal slide away cancels; vertical slides are now zoom.
        let cancelX: CGFloat = camera.frame.midX > app.frame.midX ? 0.08 : 0.92
        let cancelY = (camera.frame.midY-app.frame.minY)/app.frame.height
        camera.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.8, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: cancelX, dy: cancelY)))
        XCTAssertTrue(app.webViews.staticTexts["Waiting for camera"].exists)
        // Swipe vertically into the free space from the capsule and release.
        let center = (app.buttons["toolbar.reload"].frame.minY + toggle.frame.maxY)/2
        let zoomY = max(0.05, min(0.95, cancelY + (center > app.frame.midY ? -0.28 : 0.28)))
        let zoomX = (camera.frame.midX-app.frame.minX)/app.frame.width
        camera.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.8, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: zoomX, dy: zoomY)))
        XCTAssertTrue(app.webViews.staticTexts["Camera photo attached 1"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.webViews.staticTexts["Zoom applied"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.alerts["ChatGPT Web"].exists)
        XCTAssertTrue(camera.isHittable)
        let paste = app.buttons["toolbar.paste"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: paste)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 5), .completed)
        camera.press(forDuration: 1.2)
        XCTAssertTrue(app.webViews.staticTexts["Camera photo attached 2"].waitForExistence(timeout: 10))
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: paste)], timeout: 5), .completed)
        let newChat = app.webViews.buttons["Start new chat"]
        XCTAssertTrue(newChat.isHittable)
        newChat.tap()
        XCTAssertTrue(app.webViews.buttons["New chat ready"].waitForExistence(timeout: 5))
        camera.press(forDuration: 1.2)
        XCTAssertTrue(app.webViews.staticTexts["Camera photo attached 3"].waitForExistence(timeout: 12))
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: paste)], timeout: 5), .completed)
        camera.press(forDuration: 1.2)
        XCTAssertTrue(app.webViews.staticTexts["Camera photo attached 4"].waitForExistence(timeout: 12))
        XCTAssertFalse(app.alerts["ChatGPT Web"].exists)
    }

    func testQuickCameraDenialShowsRecoveryMessage() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--toolbar-ui-test", "--quick-camera-denied-ui-test", "-AppleLanguages", "(en)"]
        app.launch()
        requireFixture("Waiting for camera", in: app)
        let toggle = app.buttons["toolbar.toggle"]
        let camera = app.buttons["toolbar.camera"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 8))
        if !camera.isHittable { toggle.tap() }
        XCTAssertTrue(camera.isHittable)
        camera.press(forDuration: 0.7)
        let notice = app.staticTexts["Camera access is unavailable. Check Settings to use Quick Camera."]
        XCTAssertTrue(notice.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Settings"].exists)
        XCTAssertTrue(app.webViews.staticTexts["Waiting for camera"].exists)
        XCTAssertFalse(app.alerts["ChatGPT Web"].exists)
    }

    func testBackAndForwardNavigation() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--toolbar-ui-test", "--navigation-ui-test"]
        app.launch()
        requireFixture("Page one", in: app, timeout: 90)
        let toggle = app.buttons["toolbar.toggle"]
        let back = app.buttons["toolbar.back"]
        let forward = app.buttons["toolbar.forward"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 8))
        if !forward.exists || !forward.isHittable { toggle.tap() }
        XCTAssertTrue(forward.exists)
        XCTAssertFalse(forward.isEnabled)
        app.webViews.buttons["Open page two"].tap()
        XCTAssertTrue(app.webViews.staticTexts["Page two"].waitForExistence(timeout: 8))
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: back)], timeout: 5), .completed)
        back.tap()
        XCTAssertTrue(app.webViews.staticTexts["Page one"].waitForExistence(timeout: 8))
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: forward)], timeout: 5), .completed)
        forward.tap()
        XCTAssertTrue(app.webViews.staticTexts["Page two"].waitForExistence(timeout: 8))
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == false"), object: forward)], timeout: 5), .completed)
    }

    func testSingleTapExpansionCollapseDragAndPersistence() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--toolbar-ui-test"]
        app.launch()
        let toggle = app.buttons["toolbar.toggle"]
        let reload = app.buttons["toolbar.reload"]
        let paste = app.buttons["toolbar.paste"]
        let screenshot = app.buttons["toolbar.screenshot"]
        let back = app.buttons["toolbar.back"]
        let forward = app.buttons["toolbar.forward"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 12))
        XCTAssertTrue(toggle.isHittable)

        // Touches outside the floating capsule must reach the underlying WKWebView.
        let webButton = app.webViews.buttons["Tap web page"]
        XCTAssertTrue(webButton.waitForExistence(timeout: 10))
        XCTAssertTrue(webButton.isHittable)
        func physicalTap(_ element: XCUIElement) {
            let point = CGVector(dx: element.frame.midX - app.frame.minX,
                                 dy: element.frame.midY - app.frame.minY)
            app.coordinate(withNormalizedOffset: .zero).withOffset(point).tap()
        }
        physicalTap(webButton)
        XCTAssertTrue(app.webViews.staticTexts["Web tap received 1"].waitForExistence(timeout: 5))
        let popupButton = app.webViews.buttons["Request blank popup"]
        XCTAssertTrue(popupButton.isHittable)
        physicalTap(popupButton)
        XCTAssertTrue(app.webViews.buttons["Popup requested"].waitForExistence(timeout: 5))
        XCTAssertTrue(webButton.isHittable, "An auxiliary blank popup must not replace the web page")
        let webInput = app.webViews.textFields["Web input test"]
        XCTAssertTrue(webInput.isHittable)
        physicalTap(webInput)
        XCTAssertTrue(app.webViews.staticTexts["Web input focused"].waitForExistence(timeout: 10))
        webInput.typeText("touch passthrough")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "touch passthrough"), object: webInput)], timeout: 10), .completed)
        if reload.exists && reload.isHittable { toggle.tap() }
        XCTAssertFalse(reload.isHittable)

        // Single real taps, repeated; no accessibility-action shortcut.
        for index in 0..<3 {
            toggle.tap()
            XCTAssertTrue(reload.waitForExistence(timeout: 3))
            XCTAssertTrue(reload.isHittable)
            XCTAssertTrue(paste.isHittable)
            XCTAssertTrue(screenshot.isHittable)
            XCTAssertTrue(back.exists)
            XCTAssertTrue(forward.exists)
            XCTAssertFalse(forward.isEnabled)
            XCTAssertTrue(toggle.isHittable)
            XCTAssertFalse(app.buttons["toolbar.share"].exists)
            // Expanded toolbar must remain non-modal: the web page still receives taps.
            physicalTap(webButton)
            XCTAssertTrue(app.webViews.staticTexts["Web tap received \(index + 2)"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.webViews.staticTexts["Web input blurred"].waitForExistence(timeout: 10))
            // Wait for actual keyboard dismissal before computing the next
            // physical tap coordinate; Intel runners can lag during relayout.
            let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.keyboards.firstMatch)
            XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 15), .completed)
            XCTAssertTrue(webInput.isHittable)
            physicalTap(webInput)
            XCTAssertTrue(app.webViews.staticTexts["Web input focused"].waitForExistence(timeout: 10))
            webInput.typeText("x")
            let expectedLength = "touch passthrough".count + index + 1
            let typed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                let value = webInput.value as? String ?? ""
                return value.contains("touch passthrough") && value.count == expectedLength
            }, object: webInput)
            XCTAssertEqual(XCTWaiter.wait(for: [typed], timeout: 10), .completed)
            XCTAssertLessThan(reload.frame.minY, paste.frame.minY)
            XCTAssertLessThan(paste.frame.minY, screenshot.frame.minY)
            XCTAssertLessThan(screenshot.frame.minY, back.frame.minY)
            XCTAssertLessThan(back.frame.minY, forward.frame.minY)
            XCTAssertLessThan(forward.frame.minY, toggle.frame.minY)
            toggle.tap()
            XCTAssertFalse(reload.isHittable)
            XCTAssertTrue(toggle.isHittable)
        }

        // Compare persistence in the same viewport geometry. Typing above opens
        // the keyboard, which temporarily shrinks the available toolbar travel.
        // The page button explicitly blurs the input and records a fresh tap.
        physicalTap(webButton)
        XCTAssertTrue(app.webViews.staticTexts["Web tap received 5"].waitForExistence(timeout: 5))
        let keyboardGone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                                     object: app.keyboards.firstMatch)
        XCTAssertEqual(XCTWaiter.wait(for: [keyboardGone], timeout: 8), .completed)
        // Wait for the keyboard dismissal/layout animation before measuring.
        let settled = expectation(description: "Viewport settled")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { settled.fulfill() }
        wait(for: [settled], timeout: 3)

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
        // Native controls are available before a freshly launched WebContent
        // process finishes publishing accessibility. Wait for the real page.
        requireFixture("Waiting for web tap", in: app, timeout: 90)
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

        // Verify a fresh page tap and actual scroll after relaunch and toolbar movement.
        XCTAssertTrue(webButton.waitForExistence(timeout: 8))
        physicalTap(webButton)
        XCTAssertTrue(app.webViews.staticTexts["Web tap received 1"].waitForExistence(timeout: 5))
        let scrollStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.82))
        let scrollEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.22))
        let reached = app.webViews.staticTexts["Scroll reached the bottom"]
        for _ in 0..<4 {
            if reached.exists { break }
            scrollStart.press(forDuration: 0.05, thenDragTo: scrollEnd)
        }
        XCTAssertTrue(reached.waitForExistence(timeout: 5))
        XCTAssertTrue(reached.isHittable)
    }

    func testChatLinksSheetListsLinksAndCloses() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--toolbar-ui-test", "--chat-links-ui-test", "-AppleLanguages", "(en)"]
        app.launch()
        requireFixture("Chat links ready", in: app)

        let toggle = app.buttons["toolbar.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 8))
        toggle.press(forDuration: 0.6)

        let chatLinksRow = app.buttons["toolbar.action.chatLinks"]
        XCTAssertTrue(chatLinksRow.waitForExistence(timeout: 5))
        XCTAssertEqual(chatLinksRow.label, "Links in chat")
        chatLinksRow.tap()

        let navBar = app.navigationBars["Links in chat"]
        XCTAssertTrue(navBar.waitForExistence(timeout: 5))
        let table = app.tables["chatLinks.list"]
        XCTAssertTrue(table.waitForExistence(timeout: 5))

        let item0 = app.cells["chatLinks.item.0"]
        let item1 = app.cells["chatLinks.item.1"]
        let item2 = app.cells["chatLinks.item.2"]
        let item3 = app.cells["chatLinks.item.3"]
        XCTAssertTrue(item0.waitForExistence(timeout: 5))
        XCTAssertTrue(item1.exists)
        XCTAssertTrue(item2.exists)
        XCTAssertTrue(item3.exists)
        XCTAssertEqual(table.cells.count, 4)
        XCTAssertTrue(item0.staticTexts["Swift Documentation"].exists || item0.label.contains("Swift Documentation"))
        XCTAssertTrue(item1.staticTexts["Research Citation"].exists || item1.label.contains("Research Citation"))
        XCTAssertTrue(item2.staticTexts["Quarterly Report PDF"].exists || item2.label.contains("Quarterly Report PDF"))
        XCTAssertTrue(item3.staticTexts["Email Support"].exists || item3.label.contains("Email Support"))
        XCTAssertTrue(
            (item2.value as? String) == "Download" ||
            (item2.staticTexts["Quarterly Report PDF"].value as? String) == "Download"
        )
        XCTAssertFalse(table.staticTexts["Nav Link"].exists)
        XCTAssertFalse(table.staticTexts["Internal Chat"].exists)

        let closeButton = navBar.buttons["Close"].exists ? navBar.buttons["Close"] : navBar.buttons.firstMatch
        XCTAssertTrue(closeButton.waitForExistence(timeout: 5))
        closeButton.tap()
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: navBar)
        XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 5), .completed)
    }

    func testToolbarSettingsExperienceTogglesExistToggleAndPersist() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--toolbar-ui-test", "-AppleLanguages", "(en)"]

        func openSettings() {
            let toggle = app.buttons["toolbar.toggle"]
            XCTAssertTrue(toggle.waitForExistence(timeout: 8))
            toggle.press(forDuration: 0.6)
            let settingsRow = app.buttons["toolbar.action.settings"]
            XCTAssertTrue(settingsRow.waitForExistence(timeout: 5))
            settingsRow.tap()
            XCTAssertTrue(app.navigationBars["Toolbar settings"].waitForExistence(timeout: 5))
        }

        func reveal(_ element: XCUIElement, maxDrags: Int = 14) {
            let list = app.collectionViews.firstMatch
            let container = list.exists ? list : app
            let start = container.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
            let end = container.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.28))
            for _ in 0..<maxDrags {
                if element.exists && element.isHittable &&
                    element.frame.midY < container.frame.maxY - 60 {
                    return
                }
                start.press(forDuration: 0.05, thenDragTo: end)
            }
        }

        func switchElement(_ identifier: String) -> XCUIElement {
            let direct = app.switches[identifier]
            if direct.exists { return direct }
            return app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        }

        func switchValue(_ element: XCUIElement) -> String? {
            if let value = element.value as? String, value == "0" || value == "1" {
                return value
            }
            let nested = element.switches.firstMatch
            if nested.exists {
                return nested.value as? String
            }
            return element.value as? String
        }

        func tapSwitch(_ element: XCUIElement) {
            let nested = element.switches.firstMatch
            let target = nested.exists ? nested : element
            if target.frame.width > 80 {
                target.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
            } else {
                target.tap()
            }
        }

        app.launch()
        requireFixture("Waiting for web tap", in: app)
        openSettings()

        let openExternal = switchElement("settings.openLinksExternally")
        reveal(openExternal)
        XCTAssertTrue(openExternal.waitForExistence(timeout: 5))
        XCTAssertEqual(switchValue(openExternal), "0")

        let keepAwake = switchElement("settings.keepScreenAwake")
        reveal(keepAwake)
        XCTAssertTrue(keepAwake.waitForExistence(timeout: 5))
        XCTAssertEqual(switchValue(keepAwake), "0")

        tapSwitch(openExternal)
        let externalEnabled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            switchValue(openExternal) == "1"
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [externalEnabled], timeout: 5), .completed)

        tapSwitch(keepAwake)
        let awakeEnabled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            switchValue(keepAwake) == "1"
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [awakeEnabled], timeout: 5), .completed)

        app.buttons["settings.done"].tap()
        let settingsDismissed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: app.navigationBars["Toolbar settings"]
        )
        XCTAssertEqual(XCTWaiter.wait(for: [settingsDismissed], timeout: 5), .completed)

        app.terminate()
        app.launch()
        requireFixture("Waiting for web tap", in: app)
        openSettings()

        let persistedExternal = switchElement("settings.openLinksExternally")
        reveal(persistedExternal)
        XCTAssertTrue(persistedExternal.waitForExistence(timeout: 5))
        XCTAssertEqual(switchValue(persistedExternal), "1")

        let persistedAwake = switchElement("settings.keepScreenAwake")
        reveal(persistedAwake)
        XCTAssertTrue(persistedAwake.waitForExistence(timeout: 5))
        XCTAssertEqual(switchValue(persistedAwake), "1")

        tapSwitch(persistedExternal)
        let externalDisabled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            switchValue(persistedExternal) == "0"
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [externalDisabled], timeout: 5), .completed)

        tapSwitch(persistedAwake)
        let awakeDisabled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            switchValue(persistedAwake) == "0"
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [awakeDisabled], timeout: 5), .completed)

        app.buttons["settings.done"].tap()
    }
}
