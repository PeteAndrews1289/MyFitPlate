import XCTest

final class DietTrackingUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false

        app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-screenshot-mode", "-screenshot-screen", "home"]
        app.launch()
    }

    func testQuickLogMenuOpens() throws {
        let quickLogButton = app.buttons["quick_log_button"]
        let reports = app.buttons["tab_reports"]
        let dockIsLaidOut = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard quickLogButton.exists, reports.exists else { return false }
            let button = quickLogButton.frame, tab = reports.frame
            return button.width >= 44 && button.height >= 44 && tab.width >= 44
                && self.app.frame.contains(button) && tab.maxX <= button.minX
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [dockIsLaidOut], timeout: 15), .completed)
        quickLogButton.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.textFields["food_search_field"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["food_search_action_barcode"].isHittable)
        XCTAssertTrue(app.buttons["food_search_action_camera"].isHittable)
        app.buttons["food_search_more_actions"].tap()
        XCTAssertTrue(app.buttons["Running"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Log exercise"].isHittable)
    }
}
