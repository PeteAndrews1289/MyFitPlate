import XCTest

@MainActor
final class WaveFourWorkoutUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func testEarlyNextSetGetsItsOwnRestAndReopeningEarlierSetKeepsThatRest() {
        let app = launch()
        let initial = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'set_complete_' ")).firstMatch
        let firstID = initial.identifier
        let first = app.buttons[firstID]
        let firstRow = row(firstID, app: app)
        let weight = firstRow.textFields["set_weight_1"].firstMatch.value as? String
        let reps = firstRow.textFields["set_reps_1"].firstMatch.value as? String
        reveal(first, app: app)
        XCTAssertEqual(first.label, "Complete Set 1")
        XCTAssertEqual(first.value as? String, "Not completed")
        first.pressOnceFromCenter(in: app)
        waitValue(first, "Completed")
        let rest = any(app, "workout_rest_timer")
        XCTAssertTrue(rest.waitForExistence(timeout: 5))
        for _ in 0..<3 { app.buttons["workout_rest_add"].tap() }
        let extendedDeadline = deadline(rest)

        let next = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'set_complete_' AND value == 'Not completed'")).firstMatch
        let nextID = next.identifier
        let second = app.buttons[nextID]
        reveal(second, app: app)
        XCTAssertTrue(rest.exists)
        XCTAssertEqual(second.label, "Complete Set 2")
        XCTAssertEqual(second.value as? String, "Not completed")
        second.pressOnceFromCenter(in: app)
        waitValue(app.buttons[nextID], "Completed")
        XCTAssertTrue(rest.exists)
        let nextDeadline = deadline(rest)
        XCTAssertLessThan(nextDeadline, extendedDeadline - 10,
                          "A new completed set starts its full rest instead of inheriting the previous +90s rest.")
        extendRestForEditing(in: app)
        let editingDeadline = deadline(rest)
        XCTAssertEqual(firstRow.textFields["set_weight_1"].firstMatch.value as? String, weight)
        XCTAssertEqual(firstRow.textFields["set_reps_1"].firstMatch.value as? String, reps)

        reveal(first, app: app); first.tap()
        waitValue(first, "Not completed")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(any(app, "workout_input_context").label.contains("Reps"))
        XCTAssertEqual(deadline(rest), editingDeadline, accuracy: 2,
                       "Editing an earlier set must leave the later set's rest unchanged.")
        let input = firstRow.textFields["set_reps_1"].firstMatch
        XCTAssertTrue(input.isHittable)
        XCTAssertTrue(any(app, "workout_focused_header").exists)
        XCTAssertFalse(app.buttons["workout_finish"].exists)
        XCTAssertLessThanOrEqual(input.frame.maxY, app.keyboards.firstMatch.frame.minY)
        replace(input, with: "9", app: app)
        app.buttons["workout_rest_skip"].tap()
        XCTAssertTrue(rest.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.exists, "Skipping rest must not dismiss the active input.")
        XCTAssertEqual(input.value as? String, "9")
        app.buttons["workout_input_increase"].tap()
        XCTAssertEqual(input.value as? String, "10", "The keyboard command still targets the edited reps.")
        app.buttons["workout_input_complete"].tap()
        waitValue(first, "Completed")
        XCTAssertEqual(input.value as? String, "10")
        XCTAssertEqual(app.buttons[nextID].value as? String, "Completed")
        XCTAssertTrue(rest.waitForExistence(timeout: 5), "A deliberate correction can start its own fresh rest.")
        record(app, "Wave 4 - early set rest and deliberate correction")
    }

    func testFocusedFieldStaysVisibleAndRestSkipDoesNotLoseTyping() {
        let app = launch()
        let first = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'set_complete_' ")).firstMatch
        reveal(first, app: app); first.tap()
        waitValue(first, "Completed")
        extendRestForEditing(in: app)
        let next = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'set_complete_' AND value == 'Not completed'")).firstMatch
        let nextID = next.identifier
        let input = row(nextID, app: app).textFields.firstMatch
        reveal(input, app: app); input.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        let header = any(app, "workout_focused_header")
        XCTAssertTrue(header.exists)
        XCTAssertLessThanOrEqual(header.frame.height, 64)
        XCTAssertTrue(app.buttons["workout_rest_add"].isHittable)
        XCTAssertTrue(app.buttons["workout_rest_skip"].isHittable)
        XCTAssertGreaterThanOrEqual(input.frame.minY, any(app, "workout_player").scrollViews.firstMatch.frame.minY)
        XCTAssertLessThanOrEqual(input.frame.maxY, any(app, "workout_input_context").frame.minY)
        replace(input, with: "45", app: app)
        app.buttons["workout_rest_skip"].tap()
        XCTAssertTrue(any(app, "workout_rest_completion").waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        XCTAssertEqual(input.value as? String, "45")
        app.buttons["workout_input_next"].tap()
        XCTAssertTrue(any(app, "workout_input_context").label.contains("Reps"))
        XCTAssertEqual(app.buttons[nextID].value as? String, "Not completed")
        record(app, "Wave 4 - compact header and typing through rest skip")
        app.buttons["workout_input_done"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["workout_finish"].exists)
        XCTAssertEqual(input.value as? String, "45")
    }

    func testUndoWhileTypingReturnsToUndoneRepsWithoutLoggingNextSet() {
        let app = launch()
        let initial = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'set_complete_' ")).firstMatch
        let firstID = initial.identifier
        let first = app.buttons[firstID]
        let firstRow = row(firstID, app: app)
        let firstWeight = firstRow.textFields["set_weight_1"].firstMatch.value as? String
        let originalReps = Int(firstRow.textFields["set_reps_1"].firstMatch.value as? String ?? "") ?? 0
        XCTAssertGreaterThan(originalReps, 0)
        reveal(first, app: app); first.tap()
        waitValue(first, "Completed")
        extendRestForEditing(in: app)

        let next = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'set_complete_' AND value == 'Not completed'")).firstMatch
        let nextID = next.identifier
        let nextRow = row(nextID, app: app)
        let nextWeight = nextRow.textFields.firstMatch
        replace(nextWeight, with: "45", app: app)
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        app.buttons["workout_undo_set"].tap()

        waitValue(first, "Not completed")
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        let context = any(app, "workout_input_context")
        XCTAssertTrue(context.label.contains("Set 1"))
        XCTAssertTrue(context.label.contains("Reps"))
        let reopenedReps = firstRow.textFields["set_reps_1"].firstMatch
        XCTAssertTrue(reopenedReps.isHittable)
        XCTAssertLessThanOrEqual(reopenedReps.frame.maxY, context.frame.minY)
        XCTAssertEqual(firstRow.textFields["set_weight_1"].firstMatch.value as? String, firstWeight)
        XCTAssertEqual(nextWeight.value as? String, "45", "Undo preserves the later set's typed load.")
        XCTAssertEqual(app.buttons[nextID].value as? String, "Not completed")

        app.buttons["workout_input_increase"].tap()
        XCTAssertEqual(reopenedReps.value as? String, String(originalReps + 1),
                       "Undo retargets keyboard commands to the reopened set's reps.")
        XCTAssertEqual(first.value as? String, "Not completed", "Editing after Undo must not log a set.")
        XCTAssertEqual(app.buttons[nextID].value as? String, "Not completed")
        app.buttons["workout_input_complete"].tap()
        waitValue(first, "Completed")
        XCTAssertEqual(app.buttons[nextID].value as? String, "Not completed")
        XCTAssertEqual(nextWeight.value as? String, "45")
    }

    func testExerciseMenuBrowsesLaterLiftAndReturnsToCurrentSet() {
        let app = launch()
        let menu = app.buttons["workout_exercise_menu"]
        let options = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'exercise_options_'"))
        XCTAssertGreaterThan(options.count, 2)
        let later = app.buttons["Options for Dumbbell Shoulder Press"]
        XCTAssertTrue(later.exists)
        let first = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'set_complete_'")).firstMatch
        let active = app.staticTexts["workout_current_exercise"]
        let original = active.label
        XCTAssertFalse(later.isHittable)
        menu.tap()
        let choice = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "3. Dumbbell Shoulder Press")).firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        record(app, "Workout - exercise jump menu")
        choice.tapFromCenter(in: app)
        let visible = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == YES"), object: later)
        XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: 5), .completed)
        XCTAssertEqual(active.label, original)
        app.buttons["workout_current_set"].tap()
        let returned = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == YES"), object: first)
        XCTAssertEqual(XCTWaiter.wait(for: [returned], timeout: 5), .completed)
        XCTAssertEqual(first.value as? String, "Not completed")
        XCTAssertFalse(app.buttons["workout_undo_set"].exists)
    }

    func testDoLaterSurvivesRelaunchAndFinishingCanReturnToParkedLift() {
        let app = launch()
        let first = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'set_complete_'")).firstMatch
        let set = app.buttons[first.identifier]; reveal(set, app: app); set.tap()
        waitValue(set, "Completed")
        let park = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'park_exercise_'"))
        XCTAssertEqual(park.count, 1)
        reveal(park.firstMatch, app: app)
        XCTAssertEqual(park.firstMatch.label, "Do Later")
        let originalParkID = park.firstMatch.identifier
        let resumeID = "resume_parked_" + originalParkID.dropFirst("park_exercise_".count)
        park.firstMatch.tap()
        let active = app.staticTexts["workout_current_exercise"]
        XCTAssertTrue(active.wait(for: \.label, toEqual: "Dumbbell Row", timeout: 5))
        app.terminate()
        app.launchArguments.removeAll { $0 == "-ui-testing-reset-workout-draft" }
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["workout_resumed"].waitForExistence(timeout: 15))
        XCTAssertTrue(active.wait(for: \.label, toEqual: "Dumbbell Row", timeout: 5))
        let parked = app.buttons[resumeID]
        reveal(parked, app: app)
        XCTAssertTrue(parked.exists)
        app.buttons["workout_finish"].tap()
        let restore = app.buttons["Return to Dumbbell Bench Press"]
        XCTAssertTrue(restore.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(restore.isEnabled)
        restore.tapFromCenter(in: app)
        XCTAssertTrue(restore.waitForNonExistence(timeout: 5))
        XCTAssertTrue(active.wait(for: \.label, toEqual: "Dumbbell Bench Press", timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons[originalParkID].waitForExistence(timeout: 5))
        XCTAssertEqual(set.value as? String, "Completed")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'resume_parked_'")).firstMatch.exists)
    }

    func testAnotherLiftCanBeParkedFromItsOptionsWithoutMovingTheCurrentSet() {
        let app = launch()
        let current = app.staticTexts["workout_current_exercise"]
        XCTAssertEqual(current.label, "Dumbbell Bench Press")
        let options = app.buttons["Options for Dumbbell Row"]
        reveal(options, app: app)
        let rowID = options.identifier.dropFirst("exercise_options_".count)
        options.tap()
        let choice = app.buttons.matching(NSPredicate(format:
            "label == %@ AND NOT (identifier BEGINSWITH %@)", "Do Later", "park_exercise_")).firstMatch
        choice.tapFromCenter(in: app)
        let resume = app.buttons["resume_parked_\(rowID)"]
        reveal(resume, app: app)
        XCTAssertTrue(resume.isHittable)
        XCTAssertEqual(current.label, "Dumbbell Bench Press")
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-screenshot-mode", "-screenshot-screen", "workout-player",
            "-ui-testing-reset-workout-draft", "-ui-testing-reset-equipment", "-ui-testing-auto-rest"]
        app.launch()
        let first = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'set_complete_' ")).firstMatch
        if !first.waitForExistence(timeout: 10), app.buttons["welcome_get_started"].exists {
            app.terminate(); app.launch()
        }
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        XCTAssertTrue(first.isEnabled)
        return app
    }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func row(_ completeID: String, app: XCUIApplication) -> XCUIElement {
        any(app, "strength_set_row_" + completeID.replacingOccurrences(of: "set_complete_", with: ""))
    }

    private func waitValue(_ element: XCUIElement, _ value: String) {
        let check = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [check], timeout: 12), .completed,
                       "Expected \(element.identifier) to become \(value), got \(String(describing: element.value)).")
    }

    // These cases exercise input during a live rest. Keep the timer running
    // through keyboard interaction even when the simulator types slowly.
    private func extendRestForEditing(in app: XCUIApplication) {
        let add = app.buttons["workout_rest_add"]
        XCTAssertTrue(add.wait(for: \.isHittable, toEqual: true, timeout: 8))
        for _ in 0..<3 { add.tap() }
    }

    private func deadline(_ element: XCUIElement) -> TimeInterval {
        let parts = (element.value as? String ?? "").split(separator: ":")
        guard parts.count == 2, let minutes = Int(parts[0]), let seconds = Int(parts[1]) else {
            XCTFail("Missing valid rest countdown"); return 0
        }
        return Date().timeIntervalSince1970 + Double(minutes * 60 + seconds)
    }

    private func reveal(_ element: XCUIElement, app: XCUIApplication) {
        for _ in 0..<12 {
            let viewport = any(app, "workout_player").scrollViews.firstMatch.frame
            let top = viewport.minY + 3
            let bottom = min(viewport.maxY, app.keyboards.firstMatch.exists ? app.keyboards.firstMatch.frame.minY : viewport.maxY) - 3
            let rect = element.exists ? element.frame : .zero
            if element.exists && element.isHittable && rect.minY >= top && rect.maxY <= bottom { return }
            let above = element.exists && rect.minY < top
            let startY = (top + bottom) / 2
            let amount = min(110, (bottom - top) * 0.35)
            let origin = app.coordinate(withNormalizedOffset: .zero)
            origin.withOffset(CGVector(dx: viewport.maxX - 12, dy: startY))
                .press(forDuration: 0.1, thenDragTo: origin.withOffset(CGVector(dx: viewport.maxX - 12, dy: startY + (above ? amount : -amount))), withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        XCTAssertTrue(element.exists && element.isHittable, app.debugDescription)
    }

    private func replace(_ field: XCUIElement, with value: String, app: XCUIApplication) {
        reveal(field, app: app); field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 8))
        field.eraseFocusedContents(in: app)
        // An empty set field can expose its "0" prompt as its value.
        let cleared = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let displayed = field.value as? String ?? ""
            return displayed.isEmpty || displayed == field.placeholderValue || displayed == "0"
        }, object: nil)
        guard XCTWaiter.wait(for: [cleared], timeout: 8) == .completed else {
            XCTFail("Expected an empty set field before typing. Current value is \(String(describing: field.value)).")
            return
        }
        app.typeText(value)
        waitValue(field, value)
    }

    private func record(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
}
