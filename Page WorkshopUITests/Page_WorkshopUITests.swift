//
//  Page_WorkshopUITests.swift
//  Page WorkshopUITests
//
//  // REM: Robot tests, first one for Amber 02.001 (2026-12-13). His words: "Truncating and do i have to get a new
//  // REM: token per device or does it use a container cell?", "in other words is it persistant across devices",
//  // REM: "lock it in please". Checks the Sign In title and its subtitle are on screen whole (hittable, inside
//  // REM: the window: the truncation check), and a one-device Keychain save, read-back, delete. Sync between
//  // REM: devices cannot be tested here: DOUBLE-CHECK on his devices.
//

import XCTest

final class Page_WorkshopUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-resetSignIn"] + extra
        app.launch()
        return app
    }

    private func assertWhole(_ element: XCUIElement, in window: XCUIElement, _ name: String) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "\(name) is missing")
        XCTAssertTrue(element.isHittable, "\(name) is not hittable")
        XCTAssertTrue(window.frame.contains(element.frame), "\(name) does not fit in the window: \(element.frame) vs \(window.frame)")
    }

    /// A static text's words: iOS puts them in label, the Mac in value.
    private func text(of element: XCUIElement) -> String {
        element.label.isEmpty ? (element.value as? String ?? "") : element.label
    }

    func testSignInTitleAndSubtitleFit() throws {
        let app = launch()
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 10))

        // The subtitle carries its own accessibility identifier.
        assertWhole(app.staticTexts["signIn.subtitle"], in: window, "Connect your GitHub account")
        XCTAssertEqual(text(of: app.staticTexts["signIn.subtitle"]), "Connect your GitHub account")

        // The title is Apple's standard navigation title, which takes no identifier of its own:
        // on iPhone/iPad it is the navigation bar's title; on the Mac it is the window title.
        #if os(iOS)
        let bar = app.navigationBars["Sign In"]
        XCTAssertTrue(bar.waitForExistence(timeout: 10), "Navigation bar titled Sign In is missing")
        let title = bar.staticTexts["Sign In"]
        assertWhole(title, in: window, "Sign In title")
        #else
        XCTAssertEqual(window.title, "Sign In")
        #endif
        XCTAssertFalse(app.staticTexts["Sign In to GitHub"].exists, "Old, truncating title is still shown")
    }

    func testKeychainSaveReadBackDelete() throws {
        let app = launch(["-keychainSelfTest"])
        let result = app.staticTexts["keychainSelfTest.result"]
        XCTAssertTrue(result.waitForExistence(timeout: 10), "Keychain self-test row is missing")
        XCTAssertEqual(text(of: result), "PASS")
    }
}
