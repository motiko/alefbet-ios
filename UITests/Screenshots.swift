// App Store screenshots: taps through the app on a simulator and saves PNGs to $SCREENSHOT_DIR.
// Needs a host named "studio" with tmux sessions (tools/screenshots.sh sets one up).

import XCTest

final class Screenshots: XCTestCase {
    private var app: XCUIApplication!
    private var dir: String { ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] ?? NSTemporaryDirectory() }

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launch()
    }

    private func shot(_ name: String) {
        sleep(1)
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        try? XCUIScreen.main.screenshot().pngRepresentation
            .write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(device)-\(name).png"))
    }

    /// Sessions list, then the terminal attached to the "alefbet" session, then the key screen.
    func testSessionsAndTerminal() {
        app.staticTexts["studio"].firstMatch.tap()
        XCTAssert(app.staticTexts["alefbet"].waitForExistence(timeout: 15))
        shot("2-sessions")
        app.staticTexts["alefbet"].tap()
        sleep(3)
        // The keyboard's first-run tip ("slide to type") covers the terminal once.
        if app.buttons["Continue"].waitForExistence(timeout: 3) { app.buttons["Continue"].tap() }
        sleep(2)
        shot("1-terminal")
        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["key"].firstMatch.tap()
        sleep(1)
        shot("4-key")
    }

    func testHosts() {
        XCTAssert(app.staticTexts["studio"].waitForExistence(timeout: 5))
        shot("3-hosts")
    }

    /// A slow walk through the app for the App Review video (recorded with `simctl io recordVideo`).
    func testWalkthrough() {
        sleep(2)
        app.buttons["key"].firstMatch.tap()
        sleep(4)
        app.buttons["Done"].tap()
        sleep(1)
        app.staticTexts["studio"].firstMatch.tap()
        XCTAssert(app.staticTexts["alefbet"].waitForExistence(timeout: 15))
        sleep(3)
        app.staticTexts["alefbet"].tap()
        sleep(3)
        if app.buttons["Continue"].waitForExistence(timeout: 2) { app.buttons["Continue"].tap() }
        sleep(1)
        app.typeText("git log --oneline -4\n")
        sleep(3)
        app.typeText("ls\n")
        sleep(4)
        app.navigationBars.buttons.firstMatch.tap()
        sleep(2)
        app.staticTexts["notes"].tap()
        sleep(5)
        app.navigationBars.buttons.firstMatch.tap()
        sleep(2)
    }
}
