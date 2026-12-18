import XCTest

/// Drives the app to pose for the App Store and writes PNGs to the directory
/// named in `HATBAND_SHOTS`. Nothing here asserts anything about correctness;
/// it is a camera, not a test, which is why it has its own scheme and CI never
/// runs it.
///
/// Everything it does, it does through the app's real UI. There is no seeding
/// seam in the shipped code and there should not be one, so the people in the
/// People tab get there the way anyone's would: a card arrives by URL and the
/// review sheet is filled in and saved. That is why the work is split across
/// five test methods, driven in order by `scripts/screenshots.sh` with
/// `simctl openurl` between them. The last photographs Messages rather than
/// the app, because an iMessage extension is listed separately on the store.
final class ScreenshotTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private var shots: URL {
        get throws {
            let directory = try XCTUnwrap(ProcessInfo.processInfo.environment["HATBAND_SHOTS"],
                                          "set HATBAND_SHOTS to a directory")
            let url = URL(fileURLWithPath: directory)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }
    }

    /// The whole screen at the device's own resolution, which is what App
    /// Store Connect wants: no scaling and no chrome of ours.
    private func shoot(_ name: String) throws {
        let png = XCUIScreen.main.screenshot().pngRepresentation
        try png.write(to: try shots.appendingPathComponent(name + ".png"))
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @discardableResult
    private func tap(_ element: XCUIElement, _ what: String, timeout: TimeInterval = 15) throws -> XCUIElement {
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "no \(what)")
        element.tap()
        return element
    }

    private func settle(_ seconds: TimeInterval = 1.2) {
        Thread.sleep(forTimeInterval: seconds)
    }

    // MARK: - 1. Onboarding

    /// The first run. Fill it in as someone would, so the card in every later
    /// screenshot is a card the app actually made and signed.
    func testAOnboards() throws {
        app.launch()
        guard app.staticTexts["Name and address?"].waitForExistence(timeout: 20) else { return }
        try tap(app.buttons["Type It In"], "Type It In")
        try type("Name", "Leopold Bloom")
        try type("Company", "Freeman's Journal")
        try type("Phone, with + and the country code", "+353 87 123 4567")
        // Return puts the keyboard away, so the form can scroll.
        try type("Email", "henry.flower@example.ie\n")
        // The lock defaults on wherever it can, and a screenshot of a locked
        // screen shows none of the app. The feature is the description's to
        // sell; these frames are for what it holds. Wave 1's two sections put
        // the toggle below the fold, and a form row off screen is not in the
        // hierarchy at all until it is scrolled to.
        let lock = app.switches["Lock scanned people behind Face ID or passcode"]
        for _ in 0..<6 where !lock.exists {
            app.swipeUp()
            settle(0.5)
        }
        if lock.waitForExistence(timeout: 5), (lock.value as? String) == "1" {
            // The row's centre is its label; the toggle is at the trailing end.
            lock.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        }
        XCTAssertEqual(lock.value as? String, "0", "the lock is still on; every tab but Card will be locked")
        // Continue sits below the form, always on screen.
        try tap(app.buttons["Continue"], "Continue")
        XCTAssertTrue(app.tabBars.buttons["Card"].waitForExistence(timeout: 20), "never reached the tabs")
    }

    // MARK: - 2. Someone's card arrives

    /// `simctl openurl` has just handed the app a card, so activate rather
    /// than launch: launching would terminate the app and lose the review.
    func testBSavesThePendingReview() throws {
        app.activate()
        let place = ProcessInfo.processInfo.environment["HATBAND_PLACE"] ?? ""
        let field = app.textFields["Where (a place or an event)"]
        XCTAssertTrue(field.waitForExistence(timeout: 25), "no review sheet")
        dismissRatingPrompt()
        // A coarse fix, so the Where tab has somewhere as well as a name.
        let locating = app.switches.containing(
            NSPredicate(format: "label CONTAINS[c] 'location'")).firstMatch
        if locating.exists {
            if (locating.value as? String) == "0" {
                locating.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
            }
            // A fix takes a moment, and saving before it lands writes the
            // meeting with no location at all.
            for _ in 0..<20 where locating.label.contains("Finding") || locating.label.contains("No location") {
                settle(0.5)
            }
        }
        if !place.isEmpty {
            focus(field)
            field.typeText(place)
        }
        try tap(app.buttons["Save"], "Save")
        XCTAssertTrue(app.tabBars.buttons["Card"].waitForExistence(timeout: 20), "review never closed")
    }

    // MARK: - 2b. A paper card

    /// A photograph of a paper card, picked from the library through the scan
    /// sheet's Paper Card from a Photo, so People shows someone kept apart as
    /// "Not signed". The script draws the card and adds it to the library.
    func testBReadsAPaperCard() throws {
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Card"].waitForExistence(timeout: 25), "never reached the tabs")
        // The Scan accessory above the tab bar.
        try tap(app.buttons["Scan a Card"], "Scan accessory")
        try tap(app.buttons["Paper Card from a Photo"], "Paper Card from a Photo")
        // The picker runs out of process; the grid runs newest first, ahead
        // of the sample photos the simulator keeps through an erase.
        let newest = app.images.matching(identifier: "PXGGridLayout-Info").firstMatch
        try tap(newest, "the paper card in the library")
        XCTAssertTrue(app.staticTexts["New person"].waitForExistence(timeout: 25), "no review sheet")
        // A paper card's fields are all editable, so the meeting is a few
        // screens down and not in the hierarchy until scrolled to.
        let field = app.textFields["Where (a place or an event)"]
        for _ in 0..<8 where !field.exists {
            app.swipeUp()
            settle(0.4)
        }
        XCTAssertTrue(field.waitForExistence(timeout: 5), "no meeting section")
        dismissRatingPrompt()
        let place = ProcessInfo.processInfo.environment["HATBAND_PLACE"] ?? ""
        if !place.isEmpty {
            focus(field)
            field.typeText(place)
        }
        try tap(app.buttons["Save"], "Save")
        XCTAssertTrue(app.tabBars.buttons["Card"].waitForExistence(timeout: 20), "review never closed")
    }

    // MARK: - 3. The photographs

    func testCTakesTheScreenshots() throws {
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Card"].waitForExistence(timeout: 25), "never reached the tabs")

        // Event mode, so the Card tab shows its banner: started from the
        // People menu, which is on screen whatever the list holds. A second
        // run, for the dark appearance, finds it already on.
        try tap(app.tabBars.buttons["People"], "People tab")
        try tap(app.buttons["Sort, Group and Export"], "People menu")
        let startEvent = app.buttons["Start Event Mode…"]
        if startEvent.waitForExistence(timeout: 5) {
            startEvent.tap()
            try type("Event name", "Bloomsday")
            try tap(app.buttons["Start"], "Start")
        } else {
            app.tap()
        }
        settle()

        // The card, the event banner and the Scan accessory.
        try tap(app.tabBars.buttons["Card"], "Card tab")
        settle(2)
        try shoot("01-card")

        try tap(app.tabBars.buttons["People"], "People tab")
        settle()
        try shoot("02-people")

        // Sort and group.
        try tap(app.buttons["Sort, Group and Export"], "People menu")
        settle()
        try tap(app.buttons["Group By"], "Group By")
        settle()
        try shoot("03-people-sort")
        try tap(app.buttons["Company"], "Company")
        settle()

        // The first person, and what the app remembers about meeting them.
        let first = app.collectionViews.buttons.firstMatch
        if first.waitForExistence(timeout: 5) {
            first.tap()
            settle()
            try shoot("04-person")
            if app.navigationBars.buttons.firstMatch.exists {
                app.navigationBars.buttons.firstMatch.tap()
            }
        }

        try tap(app.tabBars.buttons["Where"], "Where tab")
        settle(2.5)
        try shoot("05-where")

        try tap(app.tabBars.buttons["Settings"], "Settings tab")
        settle()
        try shoot("06-settings")

        // The print sheet, over the card: SVG, PNG and a PDF business card.
        try tap(app.tabBars.buttons["Card"], "Card tab")
        settle()
        // Print is in the "More" menu.
        let more = app.buttons["More"]
        if more.waitForExistence(timeout: 5) {
            more.tap()
        }
        let printer = app.buttons["Print"]
        if printer.waitForExistence(timeout: 5) {
            printer.tap()
            settle(1.5)
            try shoot("07-print")
        }
    }

    // MARK: - 4. The Messages extension

    /// The App Store asks for its own screenshots of an iMessage app, so this
    /// one photographs Messages rather than Hatband: the card picker in the
    /// `+` drawer, which is the whole of the extension's own UI.
    ///
    /// The drawer only exists inside a conversation, and nothing needs seeding
    /// to get one: the simulator ships two sample conversations and they
    /// survive the `simctl erase` at the top of `scripts/screenshots.sh`. An
    /// `sms:` URL is the wrong way to make one -- it opens a *new message*
    /// whose recipient is still being resolved, and the `+` there is not the
    /// conversation's app drawer.
    func testDMessagesDrawer() throws {
        let messages = XCUIApplication(bundleIdentifier: "com.apple.MobileSMS")
        messages.launch()
        settle(4)
        let conversation = messages.cells.firstMatch
        XCTAssertTrue(conversation.waitForExistence(timeout: 15), "no conversation")
        conversation.tap()
        settle(3)
        // The "+" beside the message field opens the app drawer.
        let add = messages.buttons["add"]
        XCTAssertTrue(add.waitForExistence(timeout: 15), "no add button")
        add.tap()
        settle(3)
        // The drawer is a list, and Hatband is below its fold.
        let hatband = messages.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS[c] 'hatband'")).firstMatch
        for _ in 0..<6 where !hatband.exists {
            messages.swipeUp()
            settle(1)
        }
        XCTAssertTrue(hatband.waitForExistence(timeout: 10), "Hatband is not in the drawer")
        hatband.tap()
        settle(5)
        try shoot("08-messages-drawer")

        // Tapping a card stages it in the conversation; sending it puts the
        // balloon in the transcript, which is what the extension is for. Both
        // of these are assertions rather than conditions on purpose: a card
        // that never appeared would otherwise leave eight screenshots and a
        // green run, and the missing one is on the App Store listing.
        let card = messages.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] 'Leopold'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10), "no card in the drawer")
        card.tap()
        settle(4)
        let send = messages.buttons["Send"].exists
            ? messages.buttons["Send"] : messages.buttons.matching(
                NSPredicate(format: "label CONTAINS[c] 'send'")).firstMatch
        XCTAssertTrue(send.waitForExistence(timeout: 8), "no send button")
        send.tap()
        settle(5)
        try shoot("09-messages-balloon")
    }

    private func type(_ placeholder: String, _ text: String) throws {
        let field = app.textFields[placeholder]
        XCTAssertTrue(field.waitForExistence(timeout: 15), "no \(placeholder)")
        focus(field)
        field.typeText(text)
    }

    /// StoreKit asks for a rating after the third save of a launch, and
    /// `activate` keeps one launch across all the cards: its sheet sits over
    /// the next review and takes the keyboard.
    private func dismissRatingPrompt() {
        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 2) {
            notNow.tap()
            settle(0.8)
        }
    }

    /// A tap that lands while the sheet above is still settling (the location
    /// row relabels itself as the fix arrives) can leave the field without
    /// the keyboard, and typing then fails. Tap until it has focus.
    private func focus(_ field: XCUIElement) {
        for _ in 0..<5 {
            field.tap()
            if (field.value(forKey: "hasKeyboardFocus") as? Bool) == true { return }
            settle(0.6)
        }
    }
}
