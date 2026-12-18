import XCTest

/// Tippt wie ein Mensch auf die Knöpfe — prüft, ob sie reagieren.
final class GallienHubUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func starte(_ bildschirm: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        if let bildschirm { app.launchArguments += ["-screen", bildschirm] }
        app.launch()
        return app
    }

    @MainActor
    func testNeustartKnopfFragtNach() {
        let app = starte("server")
        let knopf = app.buttons["neustart"]
        XCTAssertTrue(knopf.waitForExistence(timeout: 15), "Neustart-Knopf fehlt")
        var versuche = 0
        while !knopf.isHittable, versuche < 8 { app.swipeUp(); versuche += 1 }
        knopf.tap()
        let frage = app.alerts["Server neu starten?"]
        XCTAssertTrue(frage.waitForExistence(timeout: 5), "Rückfrage erscheint nicht")
        frage.buttons["Abbrechen"].tap()
    }

    @MainActor
    func testDienstRueckfrageErscheint() {
        let app = starte("dienste")
        let zeile = app.staticTexts["Bazarr"].firstMatch
        XCTAssertTrue(zeile.waitForExistence(timeout: 15), "Bazarr fehlt in der Liste")
        zeile.tap()
        let knopf = app.buttons["Neu starten"].firstMatch
        var versuche = 0
        while !knopf.exists || !knopf.isHittable, versuche < 8 { app.swipeUp(); versuche += 1 }
        knopf.tap()
        XCTAssertTrue(app.staticTexts["Bazarr neu starten?"].waitForExistence(timeout: 5), "Rückfrage beim Dienst erscheint nicht")
    }

    @MainActor
    func testStatuskarteReagiert() {
        let app = starte()
        let karte = app.buttons["statuskarte"]
        XCTAssertTrue(karte.waitForExistence(timeout: 15), "Statuskarte fehlt")
        karte.tap()
        // In der Vorführung ist ein Dienst gestört → Zentrale.
        XCTAssertTrue(app.navigationBars["Zentrale"].waitForExistence(timeout: 5), "Tipp auf die Statuskarte bewirkt nichts")
    }
}
