//
//  UniOTPUITests.swift
//  UniOTPUITests
//
//  Created by aodjo on 7/18/26.
//

import XCTest

final class UniOTPUITests: XCTestCase {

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
    func testOnboardingExplainsAccountAddition() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "-hasCompletedOnboarding", "NO",
            "-AppleLanguages", "(en)"
        ]
        app.launch()

        XCTAssertTrue(app.staticTexts["What is UniOTP?"].waitForExistence(timeout: 3))

        let nextButton = app.buttons["Next"]
        XCTAssertTrue(nextButton.exists)
        let mainScreenTitle = app.staticTexts["Main Screen"]
        XCTAssertFalse(mainScreenTitle.isHittable)

        app.swipeLeft()

        XCTAssertTrue(mainScreenTitle.waitForExistence(timeout: 2))
        XCTAssertTrue(mainScreenTitle.isHittable)
        XCTAssertTrue(
            app.staticTexts[
                "Tap a code to copy it. Press and hold an account to reorder it, or swipe to delete it."
            ].exists
        )

        app.buttons["Next"].tap()

        XCTAssertTrue(app.staticTexts["Add an Account"].waitForExistence(timeout: 2))
        XCTAssertTrue(
            app.staticTexts[
                "Tap + to scan a QR code, or choose manual entry to add a setup key."
            ].exists
        )

        app.buttons["Next"].tap()

        XCTAssertTrue(app.staticTexts["Settings"].waitForExistence(timeout: 2))
        XCTAssertTrue(
            app.staticTexts[
                "Require authentication, manage iCloud Keychain backup, and choose when copied codes are cleared."
            ].exists
        )
        XCTAssertTrue(app.buttons["Get Started"].isHittable)
    }

    @MainActor
    func testLaunchPerformance() throws {
        // This measures how long it takes to launch your application.
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            XCUIApplication().launch()
        }
    }
}
