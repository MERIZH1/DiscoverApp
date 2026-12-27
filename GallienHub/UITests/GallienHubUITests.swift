import XCTest

/// Tippt wie ein Mensch auf die Knöpfe — prüft, ob sie reagieren.
final class GallienHubUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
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
        XCTAssertTrue(app.navigationBars["Server"].waitForExistence(timeout: 15), "Server-Seite fehlt")
        // Der Knopf liegt ganz unten; Listen bauen Zeilen erst beim Scrollen.
        let knopf = app.buttons["neustart"]
        var versuche = 0
        while !(knopf.exists && knopf.isHittable), versuche < 12 { app.swipeUp(); versuche += 1 }
        XCTAssertTrue(knopf.exists, "Neustart-Knopf fehlt")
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
        // Erst die Seite aufgehen lassen, sonst wischt der Test am Knopf vorbei.
        _ = knopf.waitForExistence(timeout: 5)
        var versuche = 0
        while !knopf.exists || !knopf.isHittable, versuche < 8 { app.swipeUp(); versuche += 1 }
        knopf.tap()
        XCTAssertTrue(app.staticTexts["Bazarr neu starten?"].waitForExistence(timeout: 5), "Rückfrage beim Dienst erscheint nicht")
    }

    @MainActor
    func testDateiLoeschenBietetRueckgaengig() {
        let app = starte("ordner")
        let knopf = app.buttons["Aktionen für Mietvertrag.pdf"].firstMatch
        XCTAssertTrue(knopf.waitForExistence(timeout: 15), "Datei fehlt im Ordner")
        knopf.tap()
        let loeschen = app.buttons["Löschen"].firstMatch
        XCTAssertTrue(loeschen.waitForExistence(timeout: 5), "Menü öffnet sich nicht")
        loeschen.tap()
        XCTAssertTrue(app.buttons["Rückgängig"].waitForExistence(timeout: 5), "Rückgängig fehlt")
    }

    @MainActor
    func testFolgeHatJellyfinKnopf() {
        let app = starte("titel")
        let staffel = app.staticTexts["Staffel 1"].firstMatch
        XCTAssertTrue(app.navigationBars["Leuchtfeuer"].waitForExistence(timeout: 15), "Titelseite fehlt")
        var versuche = 0
        while !(staffel.exists && staffel.isHittable), versuche < 6 { app.swipeUp(); versuche += 1 }
        staffel.tap()
        let knopf = app.buttons["S01E01 in Jellyfin ansehen"]
        _ = knopf.waitForExistence(timeout: 5)
        versuche = 0
        while !(knopf.exists && knopf.isHittable), versuche < 6 { app.swipeUp(); versuche += 1 }
        XCTAssertTrue(knopf.isHittable, "Jellyfin-Knopf an der Folge fehlt")
        let bild = XCTAttachment(screenshot: app.screenshot())
        bild.lifetime = .keepAlways
        add(bild)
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
