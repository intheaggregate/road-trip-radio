import XCTest

final class BuilderUITests: XCTestCase {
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
