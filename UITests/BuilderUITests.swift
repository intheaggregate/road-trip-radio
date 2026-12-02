import XCTest

final class BuilderUITests: XCTestCase {
    func testSongbookLinkOffersConnectionAndCanBeDismissed() throws {
        let app = XCUIApplication()
        app.launch()
        let key = String(repeating:"a",count:43)
        let link = try XCTUnwrap(URL(string:"roadtripradio://songbook/969f9b59-14cb-44b5-aa6a-28e4c0daa852#" + key))
        app.open(link)
        let use = app.buttons["Use this songbook"]
        if !use.waitForExistence(timeout:3) {
            let springboard = XCUIApplication(bundleIdentifier:"com.apple.springboard")
            let open = springboard.alerts.buttons["Open"]
            if open.waitForExistence(timeout:3) { open.tap() }
            else if app.alerts.buttons["Open"].exists { app.alerts.buttons["Open"].tap() }
        }
        XCTAssertTrue(use.waitForExistence(timeout:10))
        app.buttons["Cancel"].tap()
        XCTAssertFalse(use.exists)
    }

    func testSpotifyLoginIsAvailableWithoutEnteringDeveloperDetails() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons["Log in with Spotify"].waitForExistence(timeout:12))
        app.tabBars.buttons["Settings"].tap()
        XCTAssertTrue(app.buttons["Log in with Spotify"].waitForExistence(timeout:6))
        XCTAssertFalse(app.textFields["Spotify Client ID"].exists)
    }

    func testOpenPlannerBeforeConnectingAnyAccounts() throws {
        let app = XCUIApplication()
        app.launch()
        let create = app.buttons["Plan a drive"]
        XCTAssertTrue(create.waitForExistence(timeout:12))
        create.tap()
        XCTAssertTrue(app.buttons["Choose starting point"].waitForExistence(timeout:6))
        XCTAssertTrue(app.buttons["Destination"].exists)
        XCTAssertFalse(app.buttons["Build a discovery drive"].isEnabled)
        app.buttons["Choose starting point"].tap()
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout:6))
    }

    func testPlannerOffersPersonalChatAndPoeBeforeConnectingSpotify() {
        let app=XCUIApplication()
        app.launch()
        app.buttons["Plan a drive"].tap()
        app.buttons["More planning options"].tap()
        let research=app.buttons["Research with my AI chat"]
        if !research.isHittable { app.swipeUp() }
        XCTAssertTrue(research.exists)
        let connect=app.buttons["Connect an AI account for automatic picks"]
        if !connect.isHittable { app.swipeUp() }
        connect.tap()
        XCTAssertTrue(app.buttons["Continue with ChatGPT"].waitForExistence(timeout:6))
        let poe=app.segmentedControls.buttons["Poe"]
        XCTAssertTrue(poe.waitForExistence(timeout:6))
        poe.tap()
        XCTAssertTrue(app.secureTextFields["Poe account key"].exists)
        XCTAssertFalse(app.buttons["Connect Poe"].isEnabled)
    }
}
