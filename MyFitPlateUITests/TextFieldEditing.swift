import XCTest

extension XCUIElement {
    /// A native menu or keyboard accessory can expose a visible frame before XCTest resolves its activation point.
    @MainActor
    func tapFromCenter(in app: XCUIApplication, offset: CGVector = .zero,
                       file: StaticString = #filePath, line: UInt = #line) {
        guard waitForExistence(timeout: 5) else {
            return XCTFail("The requested control did not appear.", file: file, line: line)
        }
        let viewport = app.frame
        let visible = frame.intersection(viewport)
        guard !visible.isNull, !visible.isEmpty else {
            return XCTFail("The requested control is outside the screen.", file: file, line: line)
        }
        let point = CGPoint(x: visible.midX + offset.dx, y: visible.midY + offset.dy)
        guard viewport.contains(point) else {
            return XCTFail("The requested touch is outside the screen.", file: file, line: line)
        }
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: point.x - viewport.minX, dy: point.y - viewport.minY)).tap()
    }

    /// Send one short contact to a settled control. Never repeat a state-changing touch.
    @MainActor
    func pressOnceFromCenter(in app: XCUIApplication, offset: CGVector = .zero,
                             file: StaticString = #filePath, line: UInt = #line) {
        guard waitForExistence(timeout: 5), wait(for: \.isHittable, toEqual: true, timeout: 5) else {
            return XCTFail("The control did not become hittable.", file: file, line: line)
        }
        let bounds = frame
        let viewport = app.frame
        let point = CGPoint(x: bounds.midX + offset.dx, y: bounds.midY + offset.dy)
        guard !bounds.isEmpty, viewport.contains(bounds), viewport.contains(point),
              isEnabled, isHittable, frame == bounds else {
            return XCTFail("Expected a stationary, enabled control on screen at \(point).", file: file, line: line)
        }
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: point.x - viewport.minX, dy: point.y - viewport.minY))
            .press(forDuration: 0.1)
    }

    /// Erase from the end, even when tapping a centered field put the caret in the middle.
    @MainActor
    func eraseFocusedContents(in app: XCUIApplication) {
        guard let displayed = value as? String, !displayed.isEmpty else { return }
        for _ in displayed { app.typeKey(XCUIKeyboardKey.rightArrow.rawValue, modifierFlags: []) }
        app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: displayed.count))
    }

    /// Replaces the whole field using its Clear control or the iPhone editing menu.
    @MainActor
    func replaceContents(with text: String, in app: XCUIApplication, using clearButton: XCUIElement? = nil,
                         file: StaticString = #filePath, line: UInt = #line) {
        if let clearButton {
            clearButton.tap()
            guard clearButton.wait(for: \.isEnabled, toEqual: false, timeout: 5) else {
                XCTFail("The input should be cleared before entering its replacement.", file: file, line: line)
                return
            }
        } else {
            tap()
            if let current = value as? String, !current.isEmpty {
                press(forDuration: 1)
                let selectAll = app.descendants(matching: .any)
                    .matching(NSPredicate(format: "label IN %@", ["Select All", "Select all"])).firstMatch
                if selectAll.waitForExistence(timeout: 2) {
                    selectAll.tap()
                } else {
                    tap(withNumberOfTaps: 3, numberOfTouches: 1)
                }
            }
        }
        typeText(text)
        assertTextValue(text, within: app, file: file, line: line)
    }

    @MainActor
    func assertTextValue(_ expected: String, within screen: XCUIElement,
                         file: StaticString = #filePath, line: UInt = #line) {
        let updated = screen.textFields.matching(NSPredicate(format: "identifier == %@ AND value == %@", identifier, expected)).firstMatch
        XCTAssertTrue(updated.waitForExistence(timeout: 8),
                      "Expected \(identifier) to show \(expected). Current value is \(value as? String ?? "empty").",
                      file: file, line: line)
    }
}
