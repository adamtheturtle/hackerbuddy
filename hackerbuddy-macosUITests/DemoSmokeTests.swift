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

        for section in sections {
            navigate(to: section, in: app)
        }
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
