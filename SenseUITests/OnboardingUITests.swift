import XCTest

/// Walks through onboarding the way a person does, answers the permission prompts,
/// and checks the app reaches Monitor and keeps running.
final class OnboardingUITests: XCTestCase {
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUp() {
        continueAfterFailure = false
    }

    func testOnboardingReachesMonitorWithoutCrashing() {
        let app = XCUIApplication()
        app.launch()

        // The footer button has a fixed identifier: the keyboard's return key is also labelled "Continue".
        let next = app.buttons["onboarding.next"]
        tap(next, in: app)

        let name = app.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 10), "Name field missing")
        name.tap()
        name.typeText("Alex")
        tap(next, in: app)
        XCTAssertEqual(next.label, "Continue")
        tap(next, in: app)
        XCTAssertEqual(next.label, "Allow and start")
        tap(next, in: app)

        answerPermissionPrompts(app)

        XCTAssertTrue(app.buttons["Start session"].waitForExistence(timeout: 20),
                      "Monitor didn't appear after onboarding (app state \(app.state.rawValue))")
        sleep(5)
        XCTAssertEqual(app.state, .runningForeground, "Sense stopped running after onboarding")

        // Relaunch: the app must start straight into Monitor.
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Start session"].waitForExistence(timeout: 20), "Monitor didn't appear on relaunch")
        sleep(3)
        XCTAssertEqual(app.state, .runningForeground, "Sense stopped running after relaunch")
    }

    private func tap(_ element: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "\(element) not found (app state \(app.state.rawValue))")
        element.tap()
    }

    /// Notification permission is a system alert; the Health sheet is shown inside the app.
    private func answerPermissionPrompts(_ app: XCUIApplication) {
        let deadline = Date().addingTimeInterval(45)
        while Date() < deadline {
            if app.state != .runningForeground && app.state != .runningBackground { return }
            if app.buttons["Start session"].exists { return }
            var tapped = false
            for label in ["Allow", "Allow Notifications"] where springboard.buttons[label].exists {
                springboard.buttons[label].tap(); tapped = true; break
            }
            if !tapped {
                for label in ["Turn On All", "Turn On All Categories"] where app.buttons[label].exists || app.staticTexts[label].exists {
                    (app.buttons[label].exists ? app.buttons[label] : app.staticTexts[label]).tap(); tapped = true; break
                }
            }
            if !tapped, app.navigationBars.buttons["Allow"].exists {
                app.navigationBars.buttons["Allow"].tap(); tapped = true
            }
            if !tapped, app.buttons["Allow"].exists, !app.buttons["Allow and start"].exists {
                app.buttons["Allow"].tap(); tapped = true
            }
            sleep(1)
        }
    }
}
