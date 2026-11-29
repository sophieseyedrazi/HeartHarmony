//
//  HeartHarmonyUITests.swift
//  HeartHarmonyUITests
//
//  Created by Sima Valizadeh on 2026-05-24.
//

import XCTest

final class HeartHarmonyUITests: XCTestCase {

    override func setUpWithError() throws {
        // Put setup code here. This method is called before the invocation of each test method in the class.

        // In UI tests it is usually best to stop immediately when a failure occurs.
        continueAfterFailure = false

        // In UI tests it’s important to set the initial state - such as interface orientation - required for your tests before they run. The setUp method is a good place to do this.
    }

    override func tearDownWithError() throws {
        // Put teardown code here. This method is called after the invocation of each test method in the class.
    }

    @MainActor
    func testExample() throws {
        // UI tests must launch the application that they test.
        let app = XCUIApplication()
        app.launch()

        // Use XCTAssert and related functions to verify your tests produce the correct results.
    }

    /// Verifies navigation into and back out of the Sessions screen. Guards the
    /// fix that removed SessionsView's redundant nested NavigationStack so the
    /// parent stack owns the push (title shows, back button returns home).
    @MainActor
    func testNavigatesToSessionsAndBack() throws {
        let app = XCUIApplication()
        app.launch()

        let sessionsLink = app.navigationBars.buttons["Saved sessions"]
        XCTAssertTrue(sessionsLink.waitForExistence(timeout: 5))
        sessionsLink.tap()

        // The pushed screen shows its navigation title.
        XCTAssertTrue(
            app.navigationBars["Sessions"].waitForExistence(timeout: 5)
        )

        // The parent stack's back button returns to the main screen.
        app.navigationBars["Sessions"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(
            app.staticTexts["HeartHarmony"].waitForExistence(timeout: 5)
        )
    }

    @MainActor
    func testLaunchPerformance() throws {
        // This measures how long it takes to launch your application.
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            XCUIApplication().launch()
        }
    }
}
