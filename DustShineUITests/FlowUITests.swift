import Foundation
import XCTest

@MainActor
final class FlowUITests: XCTestCase {
    private let pages = [
        ("home", "home.summary", "01-home"),
        ("wipe", "wipe.done", "02-wipe"),
        ("today", "today.budget", "03-today"),
        ("add", "add.presets", "04-add"),
        ("clean", "home.summary", "05-clean"),
        ("stats", "stats.report", "06-stats"),
        ("share", "share.image", "07-share"),
        ("cleanup", "cleanup.plan", "08-cleanup"),
        ("paywall", "closePaywall", "09-paywall"),
        ("widgets", "widgets.guide", "10-widgets"),
        ("report", "share.image", "11-report")
    ]

    private func launch(_ state: String, language: String, locale: String) -> XCUIApplication {
        executionTimeAllowance = 900
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-demo", state, "-AppleLanguages", "(\(language))", "-AppleLocale", locale]
        app.launch()
        return app
    }

    private func capture(_ index: Int, _ language: String = "en", _ locale: String = "en_US", _ tag: String = "") {
        let (state, ready, page) = pages[index]
        let app = launch(state, language: language, locale: locale)
        defer { app.terminate() }
        let element = app.descendants(matching: .any).matching(identifier: ready).firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: 90), state)
        sleep(1)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "store-" + tag + page
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testHome() { capture(0) }
    func testWipe() { capture(1) }
    func testToday() { capture(2) }
    func testAdd() { capture(3) }
    func testClean() { capture(4) }
    func testStats() { capture(5) }
    func testShare() { capture(6) }
    func testCleanup() { capture(7) }
    func testPaywall() { capture(8) }

    func testWidgetGuide() { capture(9) }
    func testMonthlyReport() { capture(10) }

    func testChineseScreens() {
        for index in 0...2 { capture(index, "zh-Hans", "zh_CN", "zh-") }
    }

    func testJapaneseScreens() {
        for index in 0...2 { capture(index, "ja", "ja_JP", "ja-") }
    }

    func testCompleteAndUndo() {
        let app = launch("today", language: "en", locale: "en_US")
        defer { app.terminate() }
        let done = app.buttons.matching(identifier: "chore.done").firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 90))
        done.tap()
        let skip = app.buttons["wipe.done"]
        XCTAssertTrue(skip.waitForExistence(timeout: 10))
        skip.tap()
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                                  object: skip)
        wait(for: [dismissed], timeout: 10)
        let undo = app.buttons["receipt.undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 10))
        undo.tap()
        XCTAssertTrue(done.waitForExistence(timeout: 10))
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }
}
