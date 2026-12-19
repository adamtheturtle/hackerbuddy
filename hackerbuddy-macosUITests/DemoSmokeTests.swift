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

        func audit(_ page: String) {
            print("AXPAGE",page)
            do {
                try app.performAccessibilityAudit { issue in
                    print("AXISSUE", page, issue.auditType.rawValue, issue.compactDescription, issue.element?.debugDescription ?? "unknown")
                    return true
                }
            } catch { XCTFail("Audit failed: \(error)") }
        }
        for section in sections {
            navigate(to: section, in: app)
            Thread.sleep(forTimeInterval: 1)
            let attachment = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
            attachment.name = "HackerBuddy-\(appearance)-\(section)"
            attachment.lifetime = .keepAlways
            add(attachment)
            audit(section)
            if section == "Tests", appearance == "Dark" {
                app.typeKey("f", modifierFlags: .command)
                Thread.sleep(forTimeInterval: 1)
                app.typeText("zzzznorecords")
                Thread.sleep(forTimeInterval: 2)
                let shot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
                shot.name = "SearchEmpty"
                shot.lifetime = .keepAlways
                add(shot)
                XCTAssertFalse(app.staticTexts["Select a test"].firstMatch.exists)
                let search = app.searchFields.firstMatch
                if search.exists { XCTAssertEqual(search.value as? String, "zzzznorecords") }
                app.typeKey("k", modifierFlags: [.command,.shift])
                Thread.sleep(forTimeInterval: 2)
                let restored = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
                restored.name = "Restored"
                restored.lifetime = .keepAlways
                add(restored)
                if !app.staticTexts["Backend Engineer Screen"].firstMatch.waitForExistence(timeout: 5) {
                    app.typeKey("K", modifierFlags: [.command,.shift])
                    Thread.sleep(forTimeInterval: 2)
                    let afterUpper = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
                    afterUpper.name = "AfterUpper"
                    afterUpper.lifetime = .keepAlways
                    add(afterUpper)
                    app.menuBars.menuBarItems["View"].click()
                    for line in app.debugDescription.split(separator: "\n") where line.contains("Reset") {print("AXPAGE", line)}
                    let reset = app.menuItems["Reset Filters"].firstMatch
                    if reset.exists && reset.isEnabled { reset.click() } else { app.typeKey(.escape, modifierFlags: []) }
                    Thread.sleep(forTimeInterval: 1)
                    let menuShot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
                    menuShot.name = "AfterMenu"
                    menuShot.lifetime = .keepAlways
                    add(menuShot)
                    XCTFail("Keyboard reset did not restore rows")
                }
                Thread.sleep(forTimeInterval: 1)
            }
            if section == "Tests" {
                let disclosure = app.descendants(matching: .any).matching(identifier: "filter-disclosure").firstMatch
                XCTAssertTrue(disclosure.waitForExistence(timeout: 6))
                disclosure.click()
                Thread.sleep(forTimeInterval: 1)
                let expanded = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
                expanded.name = "Expanded"
                expanded.lifetime = .keepAlways
                add(expanded)
                disclosure.click()
                if app.staticTexts["Backend Engineer Screen"].firstMatch.exists {
                    app.staticTexts["Backend Engineer Screen"].firstMatch.click()
                    Thread.sleep(forTimeInterval: 1)
                    let detail = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
                    detail.name = "Detail"
                    detail.lifetime = .keepAlways
                    add(detail)
                    audit("Detail")
                }
            }
        }
        app.typeKey(",", modifierFlags: .command)
        Thread.sleep(forTimeInterval: 2)
        let settings = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        settings.name = "Settings"
        settings.lifetime = .keepAlways
        add(settings)
        audit("General")
        for pane in ["MCP Server", "Accounts"] {
            let tab = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR title == %@", pane, pane)).firstMatch
            if tab.exists && tab.isHittable {
                tab.click()
                Thread.sleep(forTimeInterval: 1)
                audit(pane)
                let shot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
                shot.name = pane
                shot.lifetime = .keepAlways
                add(shot)
            }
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
