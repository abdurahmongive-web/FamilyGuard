import XCTest

final class FamilyGuardUITests: XCTestCase {
    private func launch(_ screen: String, flow: Bool = false, language: String = "ru") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--screenshot-screen", screen,
                               "-familyguard.selectedLanguage", language,
                               "-AppleLanguages", "(\(language))"]
        if flow { app.launchArguments.append("--ui-flow") }
        app.launch()
        return app
    }

    private func tap(_ item: XCUIElement, _ name: String) {
        XCTAssertTrue(item.waitForExistence(timeout: 15), "Missing \(name)")
        item.tap()
    }

    func testParentNavigationAndProfileGate() {
        let app = launch("parent", flow: true)
        tap(app.tabBars.buttons["iPhone ребёнка"], "child devices tab")
        XCTAssertTrue(app.staticTexts["Устройства детей"].waitForExistence(timeout: 15))
        tap(app.tabBars.buttons["Разделы"], "tools tab")
        tap(app.buttons["openProfiles"], "profiles")
        XCTAssertTrue(app.navigationBars["Профили детей"].waitForExistence(timeout: 10))
        tap(app.buttons["addChildProfile"], "add child")
        XCTAssertTrue(app.staticTexts["FamilyGuard Pro"].waitForExistence(timeout: 10))
        tap(app.buttons["Закрыть"], "close paywall")
        XCTAssertTrue(app.navigationBars["Профили детей"].exists)
    }

    func testQuestFormValidationAndSave() {
        let app = launch("rewards", flow: true)
        tap(app.buttons["openQuestCreator"], "create quest")
        let save = app.buttons["saveQuest"]
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        XCTAssertFalse(save.isEnabled)
        let title = app.textFields["questTitle"]
        tap(title, "quest title")
        let unique = "UI Quest " + UUID().uuidString.prefix(8)
        title.typeText(unique)
        // The keyboard can cover the lower Form rows on a compact simulator.
        app.swipeUp()
        let custom = app.switches["customRewardToggle"]
        XCTAssertTrue(custom.waitForExistence(timeout: 15), "Missing custom minutes toggle")
        XCTAssertTrue(custom.isHittable, "Custom minutes toggle is obscured")
        // Tap the control itself; a centered tap can land on its Form label.
        custom.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(custom.value as? String, "1")
        app.swipeUp()
        let minutes = app.textFields["customRewardMinutes"]
        tap(minutes, "minutes field")
        minutes.typeText("4")
        XCTAssertFalse(save.isEnabled)
        minutes.typeText("5")
        XCTAssertTrue(save.isEnabled)
        tap(save, "save quest")
        XCTAssertTrue(app.staticTexts[unique].waitForExistence(timeout: 10))
    }

    func testChildQuestNavigation() {
        let app = launch("child")
        tap(app.buttons["openChildQuests"], "child quests")
        XCTAssertTrue(app.navigationBars["Задания и награды"].waitForExistence(timeout: 10))
        tap(app.navigationBars.buttons.firstMatch, "back to child")
        XCTAssertTrue(app.staticTexts["Моё время"].waitForExistence(timeout: 10))
    }

    func testGrantTimeOptionsAndCancellation() {
        let app = launch("grant")
        XCTAssertTrue(app.staticTexts["Дополнительное время действует только на дневной лимит. Ручная блокировка и расписания остаются в силе."].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["+15 минут"].exists)
        XCTAssertTrue(app.buttons["Снять лимит до конца дня"].exists)
        tap(app.buttons["Отмена"], "cancel grant")
    }
}
