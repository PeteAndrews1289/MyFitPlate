import XCTest

@MainActor
final class Wave3CoachingUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func testHomeMealOverridesPreviouslyBrowsedWeekWithoutChangingTheMeal() {
        let app = launch("home")
        app.buttons["tab_meal_plan"].tap()
        let heading = app.buttons["planner_view_mode"]
        XCTAssertTrue(heading.waitForExistence(timeout: 10))
        heading.tap()
        let calendar = app.buttons["planner_choose_date"]
        XCTAssertTrue(calendar.waitForExistence(timeout: 10))
        let today = calendar.value as? String
        app.buttons["planner_previous_week"].tap()
        XCTAssertNotEqual(calendar.value as? String, today)
        app.segmentedControls["planner_workspace"].buttons["Shop"].tap()
        app.buttons["tab_home"].tap()
        let guidance = app.buttons["home_guidance_disclosure"]
        reveal(guidance, app: app); guidance.tap()
        let allEvents = app.buttons["Show all day events"]
        reveal(allEvents, app: app)
        if allEvents.exists { allEvents.tap() }
        let planned = app.buttons.matching(identifier: "livingDayEvent")
            .matching(NSPredicate(format: "label CONTAINS[c] %@", "planned")).firstMatch
        revealPlannedMeal(planned, app: app)
        XCTAssertTrue(planned.exists && planned.isHittable, app.debugDescription)
        planned.tap()
        let review = app.navigationBars["Edit meal"]
        XCTAssertTrue(review.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Berry Protein Oats"].exists)
        let nutrition = app.staticTexts["planner_portion_nutrition"].label
        let amount = app.buttons["planner_portions-Increment"].value as? String
        XCTAssertEqual(nutrition, "475 cal · 35 g protein")
        XCTAssertEqual(amount, "1")
        review.buttons["Cancel"].tap()
        XCTAssertEqual(heading.value as? String, today, "An explicit Home action overrides the old planning week.")
        XCTAssertTrue(app.segmentedControls["planner_workspace"].buttons["Plan"].isSelected)
        XCTAssertEqual(heading.label, "Show week")
        let edit = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "planner_edit_")).firstMatch
        reveal(edit, app: app)
        XCTAssertEqual(edit.identifier, "planner_edit_planned-0-0")
        edit.tap()
        XCTAssertTrue(review.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Berry Protein Oats"].exists)
        XCTAssertEqual(app.staticTexts["planner_portion_nutrition"].label, nutrition)
        XCTAssertEqual(app.buttons["planner_portions-Increment"].value as? String, amount)
        attach(app, "Home meal opens its original day and reviewed amount")
    }

    func testLighterWeekReviewDoesNotApplyAdviceUntilExplicitlyAccepted() {
        let app = launch("coaching")
        let options = app.buttons.matching(NSPredicate(format: "label == %@", "Other training options")).firstMatch
        reveal(options, app: app); options.tap()
        let lighter = app.buttons["coaching_review_lighter_week"]
        reveal(lighter, app: app); lighter.tap()
        XCTAssertTrue(app.navigationBars["Rescue my week"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.buttons["rescue_primary"].label.contains("Preview"), "Advice must open choices before any change.")
        app.navigationBars["Rescue my week"].buttons["Done"].tap()
        let history = app.buttons["coaching_action_history"]
        reveal(history, app: app); history.tap()
        XCTAssertTrue(app.staticTexts["Lighter week · review closed"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.staticTexts["Lighter week · accepted change"].exists)
        attach(app, "Declined coaching records a closed review, not a saved change")
    }

    private func launch(_ screen: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-screenshot-mode", "-screenshot-screen", screen,
            "-ui-testing-wave2-phul", "-ui-testing-reset-editor-drafts", "-ui-testing-reset-workout-draft"]
        app.launch()
        let ready = screen == "coaching" ? app.buttons["coaching_primary_action"] : app.buttons["tab_home"]
        if !ready.waitForExistence(timeout: 15), app.buttons["welcome_get_started"].exists { app.terminate(); app.launch() }
        XCTAssertTrue(ready.waitForExistence(timeout: 15), app.debugDescription)
        return app
    }

    private func revealPlannedMeal(_ meal: XCUIElement, app: XCUIApplication) {
        let scroll = app.scrollViews["home_scroll"]
        let dock = app.descendants(matching: .any).matching(identifier: "main_navigation_dock").firstMatch
        let bar = app.navigationBars.firstMatch
        let window = app.frame
        let origin = app.coordinate(withNormalizedOffset: .zero)
        for step in 0...12 {
            // Home pins the date header above the scroll view. A full swipe can skip the entire viewport.
            let viewport = scroll.frame.intersection(window)
            let top = max(viewport.minY, bar.exists ? bar.frame.maxY : window.minY, window.minY + 75) + 8
            let bottom = min(viewport.maxY, dock.frame.minY, window.maxY - 75) - 8
            guard !viewport.isEmpty, bottom - top > 100 else { break }
            let safe = CGRect(x: viewport.minX, y: top, width: viewport.width, height: bottom - top)
            let row = (try? meal.snapshot())?.frame ?? .zero
            if !row.isEmpty, safe.contains(row), meal.isHittable { return }
            guard step < 12 else { break }

            let limit = min(180, safe.height * 0.4)
            let travel: CGFloat
            if row.isEmpty {
                travel = -limit
            } else if row.minY < top {
                travel = min(limit, max(36, top - row.minY))
            } else {
                travel = -min(limit, max(36, row.maxY - bottom))
            }
            let start = origin.withOffset(CGVector(dx: safe.midX - window.minX, dy: safe.midY - window.minY))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: travel)),
                        withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTFail("The entire planned meal must be hittable between the Home header and dock.")
    }

    private func reveal(_ element: XCUIElement, app: XCUIApplication) {
        for _ in 0..<12 {
            if element.exists, element.isHittable, element.frame.minY > 75,
               element.frame.maxY < app.frame.maxY - 75 { return }
            let scroll = app.scrollViews.allElementsBoundByIndex.last(where: \.isHittable)
                ?? app.collectionViews.allElementsBoundByIndex.last(where: \.isHittable)
            if element.exists, element.frame.minY < 75 { (scroll ?? app).swipeDown() } else { (scroll ?? app).swipeUp() }
        }
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = name; capture.lifetime = .keepAlways; add(capture)
    }
}
