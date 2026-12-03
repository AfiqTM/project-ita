import XCTest

final class CoursesTests: XCTestCase {
    func testCoursesAndFonts() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-layout-fixture"]
        app.launch()
        let search = app.textFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 20))
        let first = app.buttons["layout.card.1"]
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        func shot(_ name: String) {
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        shot("Courses at rest")
        print("Search field and window", search.frame, app.frame)
        let initialY = search.frame.minY
        XCTAssertLessThan(initialY, 160, "Double top safe area")
        XCTAssertGreaterThan(initialY, 65, "Greeting above safe area")
        let bar = app.tabBars.firstMatch
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.38, dy: 0.52))
        center.press(forDuration: 0.06, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.52)))
        let board = app.staticTexts["Noticeboard"].firstMatch
        XCTAssertTrue(board.waitForExistence(timeout: 5))
        XCTAssertTrue(board.isHittable)
        shot("Noticeboard")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.86, dy: 0.52)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.14, dy: 0.52)))
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        XCTAssertEqual(search.frame.minY, initialY, accuracy: 2)
        let last = app.buttons["layout.card.12"]
        for _ in 0..<9 where !last.isHittable { app.swipeUp() }
        app.swipeUp()
        XCTAssertTrue(last.isHittable)
        print("Last course and tab bar", last.frame, bar.frame)
        XCTAssertLessThanOrEqual(last.frame.maxY, bar.frame.minY + 1)
        shot("Last course above tab bar")
        bar.buttons["Courses"].tap()
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        XCTAssertEqual(search.frame.minY, initialY, accuracy: 2)

        bar.buttons["Others"].tap()
        let dev = app.buttons.containing(.staticText, identifier: "Dev mode").firstMatch
        for _ in 0..<8 where !dev.isHittable { app.swipeUp() }
        dev.tap()
        let font = app.switches.containing(.staticText, identifier: "Use Google Sans").firstMatch
        XCTAssertTrue(font.waitForExistence(timeout: 5))
        XCTAssertEqual(font.value as? String, "0")
        font.tap()
        XCTAssertEqual(font.value as? String, "1")
        shot("Google Sans with Dev mode off")
        app.terminate()
        app.launch()
        bar.buttons["Others"].tap()
        for _ in 0..<8 where !dev.isHittable { app.swipeUp() }
        dev.tap()
        XCTAssertEqual(font.value as? String, "1")
        font.tap()
        XCTAssertEqual(font.value as? String, "0")
    }
}
