import XCTest

/// Tippt wie ein Mensch auf die Knöpfe — prüft, ob sie reagieren.
final class GallienHubUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func starte(_ bildschirm: String? = nil, seite: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        if let bildschirm { app.launchArguments += ["-screen", bildschirm] }
        if let seite { app.launchArguments += ["-seite", seite] }
        app.launch()
        return app
    }

    /// Wischt waagerecht über den ganzen Schirm, auf Höhe eines Textes.
    @MainActor
    private func wische(_ element: XCUIElement, in app: XCUIApplication, von: CGFloat, bis: CGFloat) {
        let ecke = app.coordinate(withNormalizedOffset: .zero)
        let hoehe = element.frame.midY, breite = app.frame.width
        ecke.withOffset(CGVector(dx: breite * von, dy: hoehe))
            .press(forDuration: 0.05, thenDragTo: ecke.withOffset(CGVector(dx: breite * bis, dy: hoehe)))
    }

    @MainActor
    func testGanzDurchwischenStartetKeinenDienstNeu() {
        let app = starte("dienste")
        let zeile = app.staticTexts["Jellyfin"].firstMatch
        XCTAssertTrue(zeile.waitForExistence(timeout: 15), "Jellyfin fehlt in der Liste")
        wische(zeile, in: app, von: 0.92, bis: 0.03)
        XCTAssertTrue(app.buttons["Neustart"].waitForExistence(timeout: 4), "Wischen zeigt keinen Neustart-Knopf")
        XCTAssertFalse(app.staticTexts["Startet neu …"].exists, "Durchwischen startet den Dienst ungefragt neu")
    }

    @MainActor
    func testAufraeumenFragtVorDemLoeschen() {
        let app = starte(seite: "aufraeumen")
        let zeile = app.staticTexts["Der lange Sommer"].firstMatch
        XCTAssertTrue(zeile.waitForExistence(timeout: 15), "Vorschlag fehlt")
        wische(zeile, in: app, von: 0.9, bis: 0.45)
        let loeschen = app.buttons["Löschen"].firstMatch
        XCTAssertTrue(loeschen.waitForExistence(timeout: 4), "Wischen zeigt kein Löschen")
        loeschen.tap()
        let frage = app.alerts["„Der lange Sommer“ löschen?"]
        XCTAssertTrue(frage.waitForExistence(timeout: 4), "Rückfrage fehlt")
        XCTAssertTrue(frage.buttons["Samt allen Dateien löschen"].exists)
        frage.buttons["Abbrechen"].tap()
        XCTAssertTrue(zeile.exists, "Zeile verschwindet schon vor der Rückfrage")
    }

    @MainActor
    func testDownloadAbbrechenFragtNach() {
        let app = starte("downloads")
        let zeile = app.staticTexts["Der stille Hafen"].firstMatch
        XCTAssertTrue(zeile.waitForExistence(timeout: 15), "Download fehlt")
        wische(zeile, in: app, von: 0.9, bis: 0.35)
        XCTAssertTrue(app.buttons["Zuerst"].waitForExistence(timeout: 4), "Vorziehen fehlt")
        app.buttons["Abbrechen"].firstMatch.tap()
        let frage = app.alerts["Download abbrechen?"]
        XCTAssertTrue(frage.waitForExistence(timeout: 4), "Rückfrage fehlt")
        frage.buttons["Weiterladen"].tap()
        XCTAssertTrue(zeile.waitForExistence(timeout: 3))
    }

    @MainActor
    func testZurueckWischenFuehrtZurListe() {
        let app = starte("dienste")
        let zeile = app.staticTexts["Jellyfin"].firstMatch
        XCTAssertTrue(zeile.waitForExistence(timeout: 15), "Jellyfin fehlt in der Liste")
        zeile.tap()
        XCTAssertTrue(app.staticTexts["Steuern"].waitForExistence(timeout: 5), "Dienst geht nicht auf")
        let ecke = app.coordinate(withNormalizedOffset: .zero)
        ecke.withOffset(CGVector(dx: 1, dy: 420))
            .press(forDuration: 0.05, thenDragTo: ecke.withOffset(CGVector(dx: app.frame.width * 0.9, dy: 420)))
        XCTAssertTrue(app.navigationBars["Dienste"].waitForExistence(timeout: 5), "Zurückwischen führt nicht zur Liste")
        XCTAssertFalse(app.staticTexts["Steuern"].exists)
    }

    @MainActor
    func testMeldungErscheintAuchImBlatt() {
        let app = starte("ideen")
        let kopieren = app.buttons["Ideen zu Gallien Hub kopieren"]
        XCTAssertTrue(kopieren.waitForExistence(timeout: 15), "Ideen fehlen")
        kopieren.tap()
        // Dieselbe Meldung steht auch in der App darunter; eine davon muss vorn liegen.
        let meldungen = app.staticTexts.matching(identifier: "2 Ideen kopiert.")
        XCTAssertTrue(meldungen.firstMatch.waitForExistence(timeout: 3), "Meldung fehlt im Blatt")
        XCTAssertTrue(meldungen.allElementsBoundByIndex.contains { $0.isHittable }, "Meldung liegt hinter dem Blatt")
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
        let frage = app.alerts["Bazarr neu starten?"]
        XCTAssertTrue(frage.waitForExistence(timeout: 5), "Rückfrage beim Dienst erscheint nicht")
        XCTAssertTrue(frage.buttons["Abbrechen"].exists, "Abbrechen fehlt")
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
        let knopf = app.buttons["S1 E1 in Jellyfin ansehen"]
        _ = knopf.waitForExistence(timeout: 5)
        versuche = 0
        while !(knopf.exists && knopf.isHittable), versuche < 6 { app.swipeUp(); versuche += 1 }
        XCTAssertTrue(knopf.isHittable, "Jellyfin-Knopf an der Folge fehlt")
        let bild = XCTAttachment(screenshot: app.screenshot())
        bild.lifetime = .keepAlways
        add(bild)
    }

    @MainActor
    func testDiagrammeLassenSichUmschalten() {
        let app = starte("server")
        let woche = app.buttons.matching(identifier: "7 Tage")
        XCTAssertTrue(woche.firstMatch.waitForExistence(timeout: 15), "Zeitraum fehlt am Prozessor")
        woche.element(boundBy: 0).tap()
        XCTAssertTrue(app.staticTexts["Letzte 7 Tage"].waitForExistence(timeout: 5), "Prozessor schaltet nicht um")
        // Der zweite Umschalter gehört zur Leistung, erkennbar an „Live“ daneben.
        let live = app.buttons["Live"].firstMatch
        XCTAssertTrue(live.waitForExistence(timeout: 5), "Zeitraum fehlt an der Leistung")
        let ecke = app.coordinate(withNormalizedOffset: .zero)
        ecke.withOffset(CGVector(dx: app.frame.midX, dy: live.frame.minY - 40))
            .press(forDuration: 0.1, thenDragTo: ecke.withOffset(CGVector(dx: app.frame.midX, dy: 220)))
        let monat = app.buttons.matching(identifier: "30 Tage").allElementsBoundByIndex.last { $0.isHittable }
        guard let monat else { return XCTFail("30 Tage fehlen an der Leistung") }
        monat.tap()
        XCTAssertTrue(app.staticTexts["Letzte 30 Tage"].waitForExistence(timeout: 5), "Leistung schaltet nicht um")
        // Kurz stehen lassen, damit der Film den Verlauf zeigt.
        sleep(2)
        let bild = XCTAttachment(screenshot: app.screenshot())
        bild.lifetime = .keepAlways
        add(bild)
        XCTAssertTrue(live.isHittable, "Zurück zu Live fehlt")
        live.tap()
        XCTAssertTrue(app.staticTexts["Gerade am meisten beschäftigt"].waitForExistence(timeout: 5), "Live kommt nicht zurück")
    }

    @MainActor
    func testStromZeigtStundenUndTage() {
        let app = starte(seite: "strom")
        let tag = app.buttons["24 Std."].firstMatch
        XCTAssertTrue(tag.waitForExistence(timeout: 15), "Zeitraum fehlt beim Strom")
        tag.tap()
        XCTAssertTrue(app.staticTexts["Letzte 24 Std."].waitForExistence(timeout: 5), "Strom schaltet nicht auf Stunden um")
        sleep(2)
        app.buttons["7 Tage"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Letzte 7 Tage"].waitForExistence(timeout: 5), "Strom schaltet nicht auf Tage um")
        sleep(2)
        app.buttons["30 Tage"].firstMatch.tap()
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
