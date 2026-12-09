import XCTest
import XCUIAutomation

/// Launch-level checks of the main window. Runs against an empty, in-memory history.
final class ScoopyVideoUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    private func launchApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing"]
        app.launch()
        return app
    }

    @MainActor
    func testShowsEmptyStateAndLinkField() throws {
        let window = launchApp().windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 10))
        XCTAssertTrue(window.textFields["linkField"].waitForExistence(timeout: 5))
        XCTAssertTrue(window.staticTexts["Paste a Link to Start"].exists)
    }

    @MainActor
    func testDownloadButtonIsDisabledUntilALinkIsEntered() throws {
        let window = launchApp().windows.firstMatch
        let button = window.buttons["downloadButton"]
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        XCTAssertFalse(button.isEnabled)

        let field = window.textFields["linkField"]
        field.click()
        field.typeText("example.com/video.mp4")
        XCTAssertTrue(button.isEnabled)
    }

    @MainActor
    func testSidebarListsFilters() throws {
        let window = launchApp().windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 10))
        for title in ["All Downloads", "In Progress", "Completed", "Failed"] {
            XCTAssertTrue(window.outlines.staticTexts[title].exists, "Missing sidebar item \(title)")
        }
    }
}
