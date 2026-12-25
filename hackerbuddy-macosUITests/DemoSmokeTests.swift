//
//  DemoSmokeTests.swift
//  hackerbuddy-macosUITests
//

import XCTest

final class DemoSmokeTests: XCTestCase {
    private let sections = ["Tests", "Questions", "Interviews", "People", "Teams"]

    @MainActor
    func testDemoLaunchesAndNavigatesPrimarySections() {
        let app = launchDemo()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))

        navigate(to: "Tests", in: app)
        XCTAssertTrue(app.staticTexts["Backend Engineer Screen"].firstMatch.waitForExistence(timeout: 15))
        let goMenu = app.menuBars.menuBarItems["Go"]
        goMenu.click()
        let reload = goMenu.menuItems["Reload Tests"]
        XCTAssertTrue(reload.waitForExistence(timeout: 5))
        XCTAssertTrue(reload.isEnabled)
        app.typeKey(.escape, modifierFlags: [])

        for section in sections where section != "Tests" {
            navigate(to: section, in: app)
        }
    }

    @MainActor
    func testRemovingDemoAccountRequiresConfirmation() {
        continueAfterFailure = false
        let app = launchDemo()
        navigate(to: "Tests", in: app)
        XCTAssertTrue(app.staticTexts["Backend Engineer Screen"].firstMatch.waitForExistence(timeout: 15))
        app.typeKey(",", modifierFlags: .command)
        let accounts = app.toolbars.descendants(matching: .any)["Accounts"].firstMatch
        XCTAssertTrue(accounts.waitForExistence(timeout: 10))
        accounts.click()

        let remove = app.buttons["Remove account"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 10))
        remove.click()
        let confirm = app.sheets.buttons["Remove"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        app.sheets.buttons["Cancel"].firstMatch.click()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 5))
        XCTAssertTrue(remove.isEnabled)

        remove.click()
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.click()
        XCTAssertTrue(app.staticTexts["No Accounts"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(remove.isEnabled)
    }

    @MainActor
    func testCaptureLightMarketingScreenshots() {
        captureScreenshots(appearance: "Light")
    }

    @MainActor
    func testCaptureDarkMarketingScreenshots() {
        captureScreenshots(appearance: "Dark")
    }

    @MainActor
    private func captureScreenshots(appearance: String) {
        let app = launchDemo(appearance: appearance)
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))

        for section in sections {
            navigate(to: section, in: app)
            let attachment = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
            attachment.name = "HackerBuddy-\(appearance)-\(section)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    private func launchDemo(appearance: String = "Light") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["HACKERBUDDY_DEMO"] = "1"
        app.launchArguments += ["-ApplePersistenceIgnoreState", "YES", "-rb.appearance", appearance.lowercased()]
        app.launch()
        return app
    }

    @MainActor
    private func navigate(to section: String, in app: XCUIApplication) {
        // The sidebar uses selectable List rows. Navigate with the real Go menu.
        let menu = app.menuBars.menuBarItems["Go"]
        menu.click()
        let destination = menu.menuItems[section]
        XCTAssertTrue(destination.waitForExistence(timeout: 10), "\(section) destination is missing")
        destination.click()
        let title = app.windows.firstMatch.staticTexts[section].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10), "\(section) screen did not load")
    }
}
