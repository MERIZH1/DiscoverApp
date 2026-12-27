import XCTest

/// Faehrt die Hauptwege gegen ci/mock_server.py ab und legt Bildschirmfotos ab.
/// Die Fotos sind das Ergebnis: Sie zeigen Layout und Liquid Glass ohne iPhone.
final class DiscoverSmokeTests: XCTestCase {
    private let app = XCUIApplication()
    private let shots = URL(fileURLWithPath: "/tmp/discover-shots")

    /// Testserver: so tun, als spiele ein anderes Gerät (nil = keins).
    /// song: dort läuft „Song <n>“ aus den Test-Playlists, sonst ein fremder Song.
    private func setRemote(_ name: String?, song: Int? = nil) {
        var req = URLRequest(url: URL(string: "http://127.0.0.1:8765/test/remote")!)
        req.httpMethod = "POST"
        let t: [String: Any] = song.map { ["name": "Song \($0)", "artist": "Kuenstler \($0 % 9 + 1)",
                                          "uri": "spotify:track:test\($0)", "image": "/cover/\($0 % 40 + 1).png"] }
            ?? ["name": "Fremder Song", "artist": "Kuenstler 5", "uri": "spotify:track:test77", "image": "/cover/5.png"]
        let body: [String: Any] = name.map { ["device_id": "test-pc", "device_name": $0, "playing": true,
                                              "position": 30.0, "duration": 200.0, "track": t] } ?? [:]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: req) { _, _, _ in done.signal() }.resume()
        _ = done.wait(timeout: .now() + 5)
    }

    /// Testserver: Sonderdesign an oder aus.
    private func setSpecial(_ on: Bool, extras: Bool = false, autoplay: Bool = false, anhang: Bool = false, intro: Bool = false) {
        var req = URLRequest(url: URL(string: "http://127.0.0.1:8765/test/special")!)
        req.httpMethod = "POST"
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["on": on, "extras": extras,
                                                                    "autoplay": autoplay, "anhang": anhang, "intro": intro])
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: req) { _, _, _ in done.signal() }.resume()
        _ = done.wait(timeout: .now() + 5)
    }

    /// Testserver: auf „bist du da?“ nicht mehr antworten.
    private func setPing(aus: Bool) {
        var req = URLRequest(url: URL(string: "http://127.0.0.1:8765/test/ping")!)
        req.httpMethod = "POST"
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["aus": aus])
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: req) { _, _, _ in done.signal() }.resume()
        _ = done.wait(timeout: .now() + 5)
    }

    /// Testserver: Knopf „House & Dance“ mit Live-Set anbieten.
    private func setLive(_ an: Bool) {
        var req = URLRequest(url: URL(string: "http://127.0.0.1:8765/test/live")!)
        req.httpMethod = "POST"
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["an": an])
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: req) { _, _, _ in done.signal() }.resume()
        _ = done.wait(timeout: .now() + 5)
    }

    private func shotNow(_ name: String) {
        let png = XCUIScreen.main.screenshot().pngRepresentation
        try? png.write(to: shots.appendingPathComponent(name + ".png"))
    }

    override func setUp() {
        continueAfterFailure = true
        setRemote(nil)
        setPing(aus: false)
        setSpecial(false)
        try? FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)
        app.launchArguments = ["-serverURL", "http://127.0.0.1:8765", "-profileId", "test"]
        app.launch()
    }

    private func shot(_ name: String) {
        sleep(2)
        let png = XCUIScreen.main.screenshot().pngRepresentation
        try? png.write(to: shots.appendingPathComponent(name + ".png"))
    }

    private func tab(_ name: String) {
        let b = app.tabBars.buttons[name]
        // Beim Scrollen klappt die Leiste ein, und bei offener Suche steht das Suchfeld an ihrer Stelle
        for _ in 0..<3 where !(b.waitForExistence(timeout: 8) && b.isHittable) {
            for n in ["Close", "Schließen", "Cancel", "Abbrechen"] {
                let x = app.buttons[n].firstMatch
                if x.exists && x.isHittable { x.tap(); break }
            }
            app.swipeDown()
            sleep(1)
            let erster = app.tabBars.buttons.firstMatch
            if !b.isHittable, erster.exists, erster.isHittable { erster.tap(); sleep(1) }
        }
        XCTAssertTrue(b.exists && b.isHittable, "Tab fehlt: \(name)\n\(app.tabBars.firstMatch.debugDescription)")
        b.tap()
    }

    /// Der Mini-Player an der Tab-Leiste, Antippen öffnet den großen Player.
    private func playerOeffnen() {
        let mini = app.descendants(matching: .any).matching(identifier: "mini.player").firstMatch
        XCTAssertTrue(mini.waitForExistence(timeout: 15), "Mini-Player fehlt")
        mini.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["player.close"].firstMatch.waitForExistence(timeout: 8), "Player geht nicht auf")
    }

    /// Zeile in einer Liste. Der Mini-Player zeigt nach dem Start den zuletzt gehörten Song und heißt dann genauso:
    /// `firstMatch` traf ihn und öffnete nur den Player, statt den Song zu starten.
    private func zeile(_ name: String) -> XCUIElement {
        let alle = app.staticTexts.matching(NSPredicate(format: "label == %@", name))
        let mini = app.descendants(matching: .any).matching(identifier: "mini.player").firstMatch
        for _ in 0..<20 {
            let leiste = mini.exists ? mini.frame : .zero
            for i in 0..<min(alle.count, 6) {
                let e = alle.element(boundBy: i)
                if e.exists, !leiste.contains(CGPoint(x: e.frame.midX, y: e.frame.midY)) { return e }
            }
            sleep(1)
        }
        return alle.firstMatch
    }

    private func zurueck() {
        let b = app.navigationBars.buttons["BackButton"].firstMatch
        (b.exists ? b : app.navigationBars.buttons.firstMatch).tap()
    }

    /// Bilder der Seiten, die sonst kein Test zeigt: Account, Einstellungen, Gerätewahl, eingeklappte Leiste.
    func testAnsichten() {
        tab("Bibliothek")
        let liste = app.staticTexts["Playlist 2"].firstMatch
        XCTAssertTrue(liste.waitForExistence(timeout: 20))
        liste.tap()
        let song = zeile("Song 2")
        XCTAssertTrue(song.waitForExistence(timeout: 10))
        song.tap()
        sleep(3)
        app.swipeUp()
        shot("70-leiste-eingeklappt")
        let geraete = app.buttons["Wiedergabe-Gerät"].firstMatch
        // Eingeklappt zeigt der Mini-Player den Knopf absichtlich nicht; ein Wischen klappt ihn nicht immer aus
        for i in 0..<5 where !geraete.waitForExistence(timeout: 2) {
            if i < 2 { app.swipeDown(); continue }
            shotNow("70b-leiste-noch-eingeklappt")
            app.tabBars.buttons.firstMatch.tap()      // Antippen klappt die Leiste aus
        }
        XCTAssertTrue(geraete.waitForExistence(timeout: 5), "Geräte-Knopf fehlt")
        geraete.tap()
        shot("71-geraete")
        app.navigationBars["Wiedergabe-Gerät"].buttons.firstMatch.tap()
        sleep(1)
        playerOeffnen()
        app.buttons["player.queue"].firstMatch.tap()
        shot("72-warteschlange")
        // Bogen: der laufende Song in der Mitte, Antippen spielt, „Reihenfolge ändern“ zeigt die Liste mit Griffen
        let jetzt = app.descendants(matching: .any).matching(identifier: "schlange.jetzt").firstMatch
        XCTAssertTrue(jetzt.waitForExistence(timeout: 5), "Bogen ohne laufenden Song")
        let mitte = jetzt.frame.midY
        XCTAssertEqual(mitte, app.frame.midY + 49, accuracy: 25, "Der laufende Song steht nicht in der Mitte")
        // Äußerste Karte oben am Rand antippen: Der Bogen rückt sie zur Mitte, das Tippen muss dort treffen, wo sie zu sehen ist
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: app.frame.width * 0.75, dy: mitte + 258)).tap()
        XCTAssertTrue(jetzt.staticTexts["Song 6"].waitForExistence(timeout: 6), "Antippen im Bogen trifft die falsche Karte: \(jetzt.staticTexts.firstMatch.label)")
        sleep(1)
        XCTAssertEqual(jetzt.frame.midY, mitte, accuracy: 4, "Nach dem Songwechsel nicht in der Mitte")
        shot("72b-warteschlange-song-6")
        app.swipeUp()
        shot("72c-warteschlange-gedreht")
        app.buttons["schlange.sortieren"].firstMatch.tap()
        shot("72d-warteschlange-sortieren")
        app.buttons["schlange.fertig"].firstMatch.tap()
        sleep(1)
        app.buttons["schlange.zurueck"].firstMatch.tap()
        sleep(1)
        app.buttons["player.close"].firstMatch.tap()
        sleep(1)
        tab("Home")
        app.buttons["Account"].firstMatch.tap()
        shot("73-account")
        app.staticTexts["Einstellungen"].firstMatch.tap()
        shot("74-einstellungen")
        app.swipeUp()
        shot("75-einstellungen-unten")
    }

    /// Bilder aller Blätter über Player und Listen: Hier überlagern sich Titel, Knöpfe und runde Ecken am leichtesten.
    /// Jeder Schritt für sich: Fehlt ein Knopf, fehlt nur dessen Bild.
    func testBlaetter() {
        continueAfterFailure = true
        tab("Bibliothek")
        let liste = app.staticTexts["Playlist 2"].firstMatch
        XCTAssertTrue(liste.waitForExistence(timeout: 20))
        liste.tap()
        let song = zeile("Song 2")
        XCTAssertTrue(song.waitForExistence(timeout: 10))
        song.tap()
        sleep(3)
        func zu() {
            for n in ["Close", "Schließen", "Fertig", "Abbrechen"] {
                let b = app.buttons.matching(identifier: n).firstMatch
                if b.exists && b.isHittable { b.tap(); sleep(1); return }
            }
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
            sleep(1)
        }
        func menue(_ punkt: String, _ bild: String) {
            zeile("Song 4").press(forDuration: 1.2)
            let b = app.buttons[punkt].firstMatch
            if !b.waitForExistence(timeout: 4) {
                app.buttons["Mehr"].firstMatch.tap()
                sleep(1)
            }
            guard b.waitForExistence(timeout: 4) else { XCTFail("Menüpunkt fehlt: \(punkt)"); zu(); return }
            b.tap()
            shot(bild)
            zu()
        }
        // Lange drücken auf den Mini-Player: Warteschlange als halbes Blatt
        let mini = app.descendants(matching: .any).matching(identifier: "mini.player").firstMatch
        mini.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.5)).press(forDuration: 1.0)
        shot("80-mini-warteschlange")
        let jetzt = app.descendants(matching: .any).matching(identifier: "schlange.jetzt").firstMatch
        XCTAssertTrue(jetzt.waitForExistence(timeout: 5), "Halbes Blatt ohne laufenden Song")
        XCTAssertEqual(jetzt.frame.midY, app.frame.height * 0.757, accuracy: 25, "Der laufende Song steht im halben Blatt nicht in der Mitte")
        jetzt.press(forDuration: 1.2)
        shot("80b-warteschlange-menue")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        sleep(1)
        app.swipeUp()
        shot("81-mini-warteschlange-gross")
        zu()
        menue("Zu Playlist hinzufügen", "82-zu-playlist")
        menue("Match von Hand fixen", "83-youtube-match")
        app.buttons["Mehrere auswählen"].firstMatch.tap()
        zeile("Song 3").tap()
        shot("84-auswahl")
        app.buttons["Auswahl beenden"].firstMatch.tap()
        playerOeffnen()
        // Rechte Gruppe im Kopf des Players: Schlaf, Hintergrund-Sound, Geräte, Menü
        for (x, bild) in [(0.726, "85-hintergrund-sound"), (0.814, "86-player-geraete")] {
            app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.106)).tap()
            shot(bild)
            zu()
        }
        app.buttons["player.close"].firstMatch.tap()
        sleep(1)
        tab("Radio")
        app.buttons["Sender hinzufügen"].firstMatch.tap()
        shot("87-sender-suchen")
        zu()
        tab("Home")
        app.buttons["Account"].firstMatch.tap()
        sleep(1)
        app.staticTexts["Konsole (Status & Befehle)"].firstMatch.tap()
        shot("88-konsole")
        app.swipeUp()
        shot("89-konsole-unten")
    }

    /// Hinweis „Server nicht erreichbar“: schiebt die Seite nach unten, statt Titel, Suchfeld und Knöpfe zu verdecken.
    func testServerHinweis() {
        tab("Home")
        XCTAssertTrue(app.buttons["Account"].firstMatch.waitForExistence(timeout: 20))
        setPing(aus: true)
        defer { setPing(aus: false) }
        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()
        let zu = app.buttons["Hinweis schliessen"].firstMatch
        XCTAssertTrue(zu.waitForExistence(timeout: 15), "Hinweis fehlt")
        shot("76-server-hinweis-home")
        XCTAssertGreaterThanOrEqual(app.buttons["Account"].firstMatch.frame.minY, zu.frame.maxY, "Hinweis liegt über der Titelleiste")
        tab("Suchen")
        shot("77-server-hinweis-suche")
        XCTAssertGreaterThanOrEqual(app.buttons["Songs"].firstMatch.frame.minY, zu.frame.maxY, "Hinweis liegt über den Filtern")
        zu.tap()
        sleep(1)
        XCTAssertFalse(zu.exists, "Hinweis geht nicht zu")
        shot("78-server-hinweis-zu")
    }

    func testHauptwege() {
        tab("Home")
        sleep(5)   // Testserver rechnet die Cover langsam
        shot("01-home")
        app.swipeUp()
        shot("02-home-gescrollt")

        tab("Suchen")
        shot("03-suche")
        let feld = app.searchFields.firstMatch.exists ? app.searchFields.firstMatch : app.textFields.firstMatch
        if feld.waitForExistence(timeout: 5) {
            feld.tap()
            feld.typeText("Song")
            sleep(2)
            shot("03b-kuenstler-streifen")
            app.keyboards.buttons["search"].firstMatch.tap()
            shot("04-suche-ergebnis")
        }

        tab("Bibliothek")
        shot("05-bibliothek")
        for f in ["Alle", "Radios", "Verlauf"] {
            XCTAssertTrue(app.buttons[f].firstMatch.isHittable, "Filter fehlt in der Bibliothek: \(f)")
        }
        app.swipeUp()
        shot("06-bibliothek-gescrollt")
        app.swipeDown()
        sleep(2)   // rollt die Liste noch aus, hält das Antippen sie nur an

        let liste = app.staticTexts["Playlist 2"].firstMatch
        XCTAssertTrue(liste.waitForExistence(timeout: 8))
        liste.tap()
        shot("07-playlist")
        let song = zeile("Song 2")
        XCTAssertTrue(song.waitForExistence(timeout: 8), "Playlist geht nicht auf")
        song.tap()
        shot("08-minispieler")
        playerOeffnen()
        shot("09-player")
    }

    /// Der schnelle Lauf: nur Song starten und die Modus-Knoepfe pruefen.
    func testWiedergabe() {
        tab("Bibliothek")
        let liste = app.staticTexts["Playlist 2"].firstMatch
        XCTAssertTrue(liste.waitForExistence(timeout: 20))
        liste.tap()
        let song = zeile("Song 2")
        XCTAssertTrue(song.waitForExistence(timeout: 10))
        song.tap()
        shot("20-spielt")
        playerOeffnen()
        shot("21-player")
        // Herz: liken und wieder entfernen, der Testserver merkt sich den Stand
        let herz = app.buttons["player.like"].firstMatch
        XCTAssertTrue(herz.waitForExistence(timeout: 5), "Herz fehlt im Player")
        herz.tap()
        let gelikt = app.buttons["Aus Lieblingssongs entfernen"].firstMatch
        XCTAssertTrue(gelikt.waitForExistence(timeout: 5), "Herz bleibt leer")
        shot("21b-gelikt")
        gelikt.tap()
        XCTAssertTrue(app.buttons["Zu Lieblingssongs hinzufügen"].firstMatch.waitForExistence(timeout: 5), "Herz bleibt voll")
        // Songtext ersetzt das Cover, die Knöpfe bleiben stehen; Tippen auf den Knopf bringt das Cover zurück
        let text = app.buttons["player.songtext"].firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 5), "Songtext-Knopf fehlt")
        text.tap()
        XCTAssertTrue(app.staticTexts["Probezeile 1"].firstMatch.waitForExistence(timeout: 10), "Songtext lädt nicht")
        XCTAssertTrue(app.buttons["player.play"].firstMatch.isHittable, "Play verschwindet im Songtext")
        sleep(5)
        shot("24-songtext")
        text.tap()
        sleep(1)
        XCTAssertFalse(app.staticTexts["Probezeile 1"].exists, "Songtext bleibt offen")
        let mix = app.buttons["player.shuffle"].firstMatch
        XCTAssertTrue(mix.waitForExistence(timeout: 5))
        mix.tap()
        shot("22-shuffle-an")
        mix.tap()
        let wdh = app.buttons["player.repeat"].firstMatch
        for (i, soll) in ["Weiter abspielen", "Song wiederholen", "Wiederholen aus"].enumerated() {
            wdh.tap()
            sleep(1)
            XCTAssertEqual(wdh.value as? String, soll)
            let png = XCUIScreen.main.screenshot().pngRepresentation
            try? png.write(to: shots.appendingPathComponent("23-wiederholen-\(i + 1).png"))
        }
    }

    /// Alle Songs gleich laut: Ein leiser Song läuft durch Verstärkung und Begrenzer, die Stelle wandert weiter.
    func testGleichLaut() {
        tab("Bibliothek")
        let liste = app.staticTexts["Playlist 2"].firstMatch
        XCTAssertTrue(liste.waitForExistence(timeout: 20))
        liste.tap()
        let song = zeile("Song 4")
        XCTAssertTrue(song.waitForExistence(timeout: 10))
        song.tap()
        var stelle = 0
        for _ in 0..<20 where stelle < 5 {
            sleep(1)
            stelle = zaehler()["stelle Song 4"] ?? 0
        }
        XCTAssertGreaterThanOrEqual(stelle, 5, "Angehobener Song läuft nicht")
        playerOeffnen()
        XCTAssertEqual(app.buttons["player.play"].firstMatch.value as? String, "spielt")
    }

    /// Leiser Song, den noch keiner gehört hat (23.12.2026): Die App holt die Lautheit vor dem ersten Ton und nimmt
    /// dann die Datei statt HLS. Vorher klang er beim ersten Mal leise.
    func testGleichLautErstesMal() {
        tab("Bibliothek")
        let liste = app.staticTexts["Playlist 2"].firstMatch
        XCTAssertTrue(liste.waitForExistence(timeout: 20))
        liste.tap()
        let song = zeile("Song 7")
        XCTAssertTrue(song.waitForExistence(timeout: 10))
        song.tap()
        var z = zaehler()
        for _ in 0..<20 where (z["stelle Song 7"] ?? 0) < 4 {
            sleep(1)
            z = zaehler()
        }
        XCTAssertGreaterThanOrEqual(z["stelle Song 7"] ?? 0, 4, "Neuer leiser Song läuft nicht")
        XCTAssertGreaterThan(z["neuer Song Lautheit"] ?? 0, 0, "Lautheit nicht geholt")
        XCTAssertGreaterThan(z["neuer Song als Datei"] ?? 0, 0, "Lief als HLS, also nicht angehoben")
    }

    private func warte(_ was: String, sek: Int = 20, _ ok: ([String: Int]) -> Bool) {
        var z = zaehler()
        for _ in 0..<sek where !ok(z) { sleep(1); z = zaehler() }
        XCTAssertTrue(ok(z), "\(was): \(z.filter { $0.key.contains("live") || $0.key.contains("Set-Song") || $0.key.contains("house") })")
    }

    /// Live-Set im Knopf „House & Dance“ (Auto-DJ, 27.12.2026): eine lange MP3-Datei, die der Server erst beim Abspielen
    /// mischt. Startet, zeigt die Zeit im Song, springt nach „Weiter“ zum neuen Song und übernimmt das neue Ende.
    func testLiveSet() {
        setLive(true)
        defer { setLive(false) }
        app.terminate(); app.launch()
        let karte = app.buttons.matching(NSPredicate(format: "label CONTAINS 'House & Dance'")).firstMatch
        XCTAssertTrue(karte.waitForExistence(timeout: 20), "Karte fehlt")
        karte.tap()
        warte("Set startet nicht") { ($0["stelle Set-Song 1"] ?? 0) >= 4 && $0["live gewuenscht"] == 1 }
        playerOeffnen()
        XCTAssertEqual(app.buttons["player.play"].firstMatch.value as? String, "spielt")
        shotNow("live-set-1")
        // Mehr davon: anderer Plan, der laufende Song endet 20 s später
        app.buttons["player.like"].firstMatch.tap()
        warte("Herz ändert den Plan nicht") { $0["live herz"] == 1 && $0["laenge Set-Song 1"] == 200 }
        // Weggedrückt: neuer Song an der nächsten freien Stelle der Datei
        app.buttons["player.next"].firstMatch.tap()
        warte("Weggedrückt, neuer Song läuft nicht") { z in
            guard let p = z["live neu ab"] else { return false }
            return z.contains { $0.key.hasPrefix("beginn Set-Song") && $0.value == p } && z.contains { $0.key.hasPrefix("stelle Set-Song") && $0.key != "stelle Set-Song 1" && $0.value >= 3 }
        }
        let z = zaehler()
        // Lädt neu ab dort oder hat die Stelle schon vorgeladen (dann keine neue Anfrage), aber nie dahinter
        XCTAssertLessThanOrEqual(z["live ab"] ?? 999, (z["live neu ab"] ?? 0) + 2, "Sprung landet falsch: \(z)")
        XCTAssertLessThan(z["POST /api/house/next"] ?? 0, 8, "Zu viele Nachschub-Anfragen")
        shotNow("live-set-2")
        // Noch ein Sprung, dann Pause und weiter
        app.buttons["player.next"].firstMatch.tap()
        sleep(4)
        app.buttons["player.play"].firstMatch.tap(); sleep(2)
        app.buttons["player.play"].firstMatch.tap(); sleep(3)
        XCTAssertEqual(app.buttons["player.play"].firstMatch.value as? String, "spielt")
        shotNow("live-set-3")
    }

    private func zaehler() -> [String: Int] {
        var out: [String: Int] = [:]
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: URL(string: "http://127.0.0.1:8765/test/zaehler")!) { d, _, _ in
            if let d, let o = try? JSONSerialization.jsonObject(with: d) as? [String: Int] { out = o }
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + 5)
        return out
    }

    /// Musik läuft, App im Hintergrund: Der Stand geht nur noch bei Änderungen raus, und es läuft trotzdem weiter
    /// (Akku, 22.12.2026). Vorher waren es rund 19 Meldungen je Minute.
    func testHintergrundSparsam() {
        tab("Bibliothek")
        let liste = app.staticTexts["Playlist 2"].firstMatch
        XCTAssertTrue(liste.waitForExistence(timeout: 20))
        liste.tap()
        let song = zeile("Song 2")
        XCTAssertTrue(song.waitForExistence(timeout: 10))
        song.tap()
        sleep(6)
        let vorn = zaehler()["POST /api/sync/state"] ?? 0
        XCTAssertGreaterThan(vorn, 0, "Stand kommt im Vordergrund nicht an")
        XCUIDevice.shared.press(.home)
        sleep(26)   // sparsam wird sie nach der ersten langen Antwort, der Testserver lässt sich dafür 20 s Zeit
        let a = zaehler()
        sleep(20)
        let b = zaehler()
        let meldungen = (b["POST /api/sync/state"] ?? 0) - (a["POST /api/sync/state"] ?? 0)
        print("HINTERGRUND: \(meldungen) Meldungen in 20 s, lange Anfragen \(b["/api/sync/wait?hinten"] ?? 0)")
        XCTAssertGreaterThan(b["/api/sync/wait?hinten"] ?? 0, 0, "App fragt im Hintergrund nicht mehr")
        XCTAssertLessThanOrEqual(meldungen, 2, "zu viele Meldungen im Hintergrund")
        app.activate()
        sleep(5)
        XCTAssertGreaterThan(zaehler()["POST /api/sync/state"] ?? 0, b["POST /api/sync/state"] ?? 0, "Vordergrund meldet nicht mehr")
        playerOeffnen()
        let play = app.buttons["player.play"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        XCTAssertEqual(play.value as? String, "spielt")
        shot("24-nach-hintergrund")
    }

    /// Spielt ein anderes Gerät, geht der eigene Player trotzdem auf. Das andere Gerät steht dort oben.
    func testAnderesGeraet() {
        defer { setRemote(nil) }
        tab("Bibliothek")
        let liste = app.staticTexts["Playlist 2"].firstMatch
        XCTAssertTrue(liste.waitForExistence(timeout: 20))
        liste.tap()
        let song = zeile("Song 2")
        XCTAssertTrue(song.waitForExistence(timeout: 10))
        song.tap()
        playerOeffnen()
        let play = app.buttons["player.play"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 15))
        sleep(2)
        play.tap()   // hier anhalten, sonst zählt das andere Gerät nicht
        sleep(1)
        app.buttons["player.close"].firstMatch.tap()
        setRemote("Test-PC")
        let leiste = app.staticTexts["Fremder Song"].firstMatch
        XCTAssertTrue(leiste.waitForExistence(timeout: 12), "Leiste zeigt das andere Gerät nicht")
        shot("30-anderes-geraet-leiste")
        leiste.tap()
        XCTAssertTrue(app.buttons["player.play"].firstMatch.waitForExistence(timeout: 8), "Player geht nicht auf")
        XCTAssertTrue(app.staticTexts["Läuft auf Test-PC"].firstMatch.waitForExistence(timeout: 8), "Anderes Gerät fehlt im Player")
        shot("31-anderes-geraet-player")
        // Die Markierung in der Liste folgt dem Song auf dem anderen Gerät
        app.buttons["player.close"].firstMatch.tap()
        func markiert(_ name: String) -> XCUIElement {
            app.staticTexts.matching(NSPredicate(format: "label == %@ AND selected == true", name)).firstMatch
        }
        setRemote("Test-PC", song: 4)
        XCTAssertTrue(markiert("Song 4").waitForExistence(timeout: 12), "Markierung folgt dem anderen Gerät nicht")
        XCTAssertFalse(markiert("Song 2").exists, "Alter Song bleibt markiert")
        shot("32-anderes-geraet-markierung")
        setRemote("Test-PC", song: 5)
        XCTAssertTrue(markiert("Song 5").waitForExistence(timeout: 12), "Markierung wechselt nicht mit")
        XCTAssertFalse(markiert("Song 4").exists, "Vorheriger Song bleibt markiert")
    }

    /// Sonderdesign vom Server: Symbole schweben, die Akzentfarbe wechselt, Play und Liken
    /// lösen einen kleinen Ausbruch aus. Ohne Sonderdesign ist alles wie immer.
    /// Ziehen und Ablegen: In „Reihenfolge ändern“ Song 3 an Song 1 vorbei nach oben ziehen; der Testserver
    /// speichert die neue Reihenfolge, die Playlist zeigt sie nach „Fertig“.
    func testReihenfolge() {
        tab("Bibliothek")
        let liste = app.staticTexts["Playlist 5"].firstMatch
        XCTAssertTrue(liste.waitForExistence(timeout: 20))
        liste.tap()
        XCTAssertTrue(app.staticTexts["Song 3"].firstMatch.waitForExistence(timeout: 10))
        let knopf = app.buttons["playlist.sortieren"].firstMatch
        XCTAssertTrue(knopf.waitForExistence(timeout: 8), "Knopf Reihenfolge ändern fehlt")
        knopf.tap()
        let griff = { (name: String) -> XCUIElement in
            self.app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND (label BEGINSWITH 'Reorder' OR label CONTAINS[c] 'anordnen' OR label CONTAINS[c] 'reorder')", name)).firstMatch
        }
        let g3 = griff("Song 3,"), g1 = griff("Song 1,")
        let zeile = { (name: String) in self.app.cells.containing(NSPredicate(format: "label CONTAINS %@", name)).firstMatch }
        XCTAssertTrue(g3.waitForExistence(timeout: 8) || zeile("Song 3,").waitForExistence(timeout: 2), "Liste fehlt")
        shot("50-reihenfolge")
        // Auf einem langsamen Mac greift das Ziehen manchmal nicht (23.12.2026: keine Anfrage am Server): höchstens 3 Versuche
        for _ in 0..<3 {
            if g3.exists && g1.exists {
                g3.press(forDuration: 0.6, thenDragTo: g1)
            } else {
                // Griff ohne eigenen Namen: rechts in der Zeile anfassen
                let von = zeile("Song 3,").coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5))
                let nach = zeile("Song 1,").coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.3))
                von.press(forDuration: 0.6, thenDragTo: nach)
            }
            sleep(1)
            if zeile("Song 3,").frame.minY < zeile("Song 2,").frame.minY { break }
        }
        shot("51-reihenfolge-gezogen")
        app.buttons["sortieren.fertig"].firstMatch.tap()
        sleep(1)
        // Über den Helfer: Der Mini-Player kann denselben Song zeigen
        let s3 = self.zeile("Song 3"), s2 = self.zeile("Song 2")
        XCTAssertTrue(s3.waitForExistence(timeout: 5) && s2.exists)
        XCTAssertLessThan(s3.frame.minY, s2.frame.minY, "Song 3 steht nicht über Song 2")
        shot("52-reihenfolge-playlist")
    }

    func testSonderdesign() {
        defer { setSpecial(false) }
        // Erst beenden, dann einschalten: sonst holt die noch startende App aus setUp den Stand schon ab und
        // merkt sich Vorspann/Nachricht als gesehen (Wettlauf, ließ den Test zufällig scheitern)
        app.terminate()
        setSpecial(true)
        app.launch()
        tab("Home")
        sleep(1)
        shotNow("40-sonderdesign-start")
        sleep(5)
        shotNow("41-sonderdesign-home")
        // Sonderkarte und eigene Begrüßung; die Karte öffnet eine Playlist mit Kapiteln
        XCTAssertTrue(app.staticTexts["Probe-Gruß"].firstMatch.waitForExistence(timeout: 10), "Begrüßung fehlt")
        let karte = app.descendants(matching: .any).matching(identifier: "home.specialCard").firstMatch
        XCTAssertTrue(karte.waitForExistence(timeout: 10), "Sonderkarte fehlt")
        karte.tap()
        XCTAssertTrue(app.staticTexts["Kapitel 2"].firstMatch.waitForExistence(timeout: 10), "Kapitel fehlen")
        shot("41b-sonderkarte-playlist")
        tab("Bibliothek")
        let liste = app.staticTexts["Playlist 2"].firstMatch
        XCTAssertTrue(liste.waitForExistence(timeout: 20))
        liste.tap()
        shot("42-sonderdesign-playlist")
        let song = zeile("Song 2")
        XCTAssertTrue(song.waitForExistence(timeout: 10))
        song.tap()
        playerOeffnen()
        let liken = app.buttons["player.like"].firstMatch
        XCTAssertTrue(liken.waitForExistence(timeout: 8), "Player geht nicht auf")
        sleep(2)
        shotNow("43-sonderdesign-player")
        liken.tap()
        usleep(350_000)
        shotNow("44-sonderdesign-ausbruch")
        liken.tap()
        // Play: einmal anhalten, dann starten, die Symbole sprühen aus dem Knopf
        let play = app.buttons["player.play"].firstMatch
        play.tap()
        sleep(2)
        play.tap()
        usleep(300_000)
        shotNow("44b-sonderdesign-play")
        // Ende: Der Server meldet nichts mehr, nach dem Zurückholen ist alles wie immer
        setSpecial(false)
        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()
        sleep(4)
        shotNow("45-sonderdesign-vorbei")
    }

    /// Vorspann beim Öffnen: Raketen sammeln sich zu einer Form, dann die Fotos nacheinander; Antippen zeigt den
    /// Kalender (Blatt von gestern reißt ab) und die Zeit, nochmal Antippen spielt das Video, danach die Playlist.
    /// Jedes Tippen sprüht (Fenster über allem).
    func testVorspann() {
        defer { setSpecial(false) }
        // Erst beenden, dann einschalten: sonst holt die noch startende App aus setUp den Stand schon ab und
        // merkt sich Vorspann/Nachricht als gesehen (Wettlauf, ließ den Test zufällig scheitern)
        app.terminate()
        setSpecial(true, intro: true)
        app.launch()
        let v = app.descendants(matching: .any).matching(identifier: "special.intro").firstMatch
        XCTAssertTrue(v.waitForExistence(timeout: 15), "Vorspann fehlt")
        sleep(2)
        shotNow("60-vorspann-raketen")
        sleep(1)
        shotNow("61-vorspann-form")
        sleep(1)
        usleep(500_000)
        shotNow("61b-vorspann-funkenregen")
        sleep(3)
        shotNow("62-vorspann-foto1")
        sleep(4)
        shotNow("62b-vorspann-foto2")
        v.tap()
        sleep(1)
        shotNow("63-kalender-gestern")
        sleep(1)
        usleep(500_000)
        shotNow("63b-kalender-abriss")
        sleep(3)
        shotNow("63c-vorspann-zeit")
        XCTAssertTrue(v.label.contains("Probe-Vergleich."), "Zeit fehlt: \(v.label)")
        XCTAssertTrue(v.label.contains("1 Jahr"), "Jahre falsch: \(v.label)")
        v.tap()
        // Am Ende das Video, nach dem Schließen die Playlist
        let vzu = app.buttons["special.video.close"].firstMatch
        XCTAssertTrue(vzu.waitForExistence(timeout: 10), "Video kommt nicht")
        sleep(2)
        shotNow("64-vorspann-video")
        vzu.tap()
        // Nach dem Video der Brief: Tippen zeigt alles, nochmal Tippen öffnet die Playlist
        let brief = app.descendants(matching: .any).matching(identifier: "special.brief").firstMatch
        XCTAssertTrue(brief.waitForExistence(timeout: 10), "Brief fehlt")
        sleep(3)
        shotNow("65-vorspann-brief")
        brief.tap()
        sleep(1)
        shotNow("65b-vorspann-brief-ganz")
        XCTAssertTrue(brief.label.contains("Probe-Unterschrift"), "Brief unvollständig: \(brief.label)")
        brief.tap()
        XCTAssertTrue(app.staticTexts["Kapitel 2"].firstMatch.waitForExistence(timeout: 10), "Playlist geht nicht auf")
        sleep(1)
        shotNow("66-vorspann-playlist")
        // Tippen irgendwo sprüht weiter
        app.staticTexts["Kapitel 2"].firstMatch.tap()
        usleep(300_000)
        shotNow("67-tippen-spruehen")
        // Neustart mit gemerktem Sonderdesign (Tippen an): darf nicht abstürzen
        app.terminate()
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Home"].waitForExistence(timeout: 20), "Neustart mit gemerktem Sonderdesign stürzt ab")
        sleep(2)
        shotNow("68-neustart")
    }

    /// Sonderkarte mit „autoplay“: Antippen öffnet die Playlist und spielt ab Song 1. Die Playlist zeigt ihren
    /// Anhang (Nachricht, Video) über den Songs.
    func testSonderkarteSpielt() {
        defer { setSpecial(false) }
        // Erst beenden, dann einschalten: sonst holt die noch startende App aus setUp den Stand schon ab und
        // merkt sich Vorspann/Nachricht als gesehen (Wettlauf, ließ den Test zufällig scheitern)
        app.terminate()
        setSpecial(true, autoplay: true, anhang: true)
        app.launch()
        tab("Home")
        let karte = app.descendants(matching: .any).matching(identifier: "home.specialCard").firstMatch
        XCTAssertTrue(karte.waitForExistence(timeout: 15), "Sonderkarte fehlt")
        karte.tap()
        XCTAssertTrue(app.staticTexts["Kapitel 2"].firstMatch.waitForExistence(timeout: 10), "Playlist geht nicht auf")
        // Song 1 steht in der Liste und im Mini-Player, sobald er spielt
        let song1 = app.staticTexts.matching(NSPredicate(format: "label == %@", "Song 1"))
        let ende = Date().addingTimeInterval(12)
        while song1.count < 2 && Date() < ende { usleep(300_000) }
        XCTAssertGreaterThanOrEqual(song1.count, 2, "Antippen der Karte spielt nicht ab")
        shot("49-sonderkarte-spielt")
        let nachricht = app.descendants(matching: .any).matching(identifier: "playlist.anhang.message").firstMatch
        XCTAssertTrue(nachricht.waitForExistence(timeout: 8), "Anhang: Nachricht fehlt")
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "playlist.anhang.video").firstMatch.exists,
                      "Anhang: Video fehlt")
        nachricht.tap()
        let zu = app.buttons["special.message.close"].firstMatch
        XCTAssertTrue(zu.waitForExistence(timeout: 8), "Nachricht geht nicht auf")
        XCTAssertTrue(app.staticTexts["Bleibt in der Playlist."].firstMatch.exists)
        shotNow("49b-anhang-nachricht")
        zu.tap()
        app.descendants(matching: .any).matching(identifier: "playlist.anhang.video").firstMatch.tap()
        let vzu = app.buttons["special.video.close"].firstMatch
        XCTAssertTrue(vzu.waitForExistence(timeout: 10), "Video geht nicht auf")
        sleep(2)
        shotNow("49c-anhang-video")
        vzu.tap()
    }

    /// Sonderdesign mit Nachricht beim Öffnen und Einblendung mit Video.
    func testSonderNachricht() {
        defer { setSpecial(false) }
        // Erst beenden, dann einschalten: sonst holt die noch startende App aus setUp den Stand schon ab und
        // merkt sich Vorspann/Nachricht als gesehen (Wettlauf, ließ den Test zufällig scheitern)
        app.terminate()
        setSpecial(true, extras: true)
        app.launch()
        let nachricht = app.descendants(matching: .any).matching(identifier: "special.message").firstMatch
        XCTAssertTrue(nachricht.waitForExistence(timeout: 20), "Nachricht fehlt")
        sleep(1)
        shotNow("46-nachricht")
        app.buttons["special.message.close"].firstMatch.tap()
        // Einblendung zur Uhrzeit, Antippen öffnet das Video
        let banner = app.descendants(matching: .any).matching(identifier: "special.notice").firstMatch
        XCTAssertTrue(banner.waitForExistence(timeout: 20), "Einblendung fehlt")
        shotNow("47-einblendung")
        banner.tap()
        let zu = app.buttons["special.video.close"].firstMatch
        XCTAssertTrue(zu.waitForExistence(timeout: 10), "Video geht nicht auf")
        sleep(2)
        shotNow("48-video")
        // Vor dem Ende geschlossen: Die Einblendung bleibt
        zu.tap()
        XCTAssertTrue(banner.waitForExistence(timeout: 8), "Einblendung weg, obwohl das Video nicht zu Ende lief")
        // Bis zum Ende geschaut (Probevideo 12 s): Die Einblendung verschwindet
        banner.tap()
        XCTAssertTrue(zu.waitForExistence(timeout: 10))
        let ende = Date().addingTimeInterval(35)
        while zu.exists && Date() < ende { sleep(1) }
        XCTAssertFalse(zu.exists, "Video schließt sich am Ende nicht")
        sleep(1)
        XCTAssertFalse(banner.exists, "Einblendung noch da, obwohl das Video zu Ende lief")
    }

    /// Kennt Spotify den Song nicht, steht der genaue YouTube-Treffer oben in „Songs“, auch ohne Enter.
    func testSucheYouTube() {
        tab("Suchen")
        let feld = app.searchFields.firstMatch.exists ? app.searchFields.firstMatch : app.textFields.firstMatch
        XCTAssertTrue(feld.waitForExistence(timeout: 10))
        feld.tap()
        feld.typeText("Cover")
        let treffer = app.staticTexts["Cover aus dem Studio"].firstMatch
        XCTAssertTrue(treffer.waitForExistence(timeout: 12), "YouTube-Treffer fehlt beim Tippen")
        app.keyboards.buttons["search"].firstMatch.tap()
        sleep(3)
        shot("35-suche-youtube")
        let song = app.staticTexts["Song 1"].firstMatch
        XCTAssertTrue(treffer.exists && song.exists && treffer.frame.minY < song.frame.minY, "YouTube-Treffer steht nicht oben")
        let alle = app.buttons["Alle anzeigen"].firstMatch
        for _ in 0..<3 where !alle.isHittable { app.swipeUp() }
        shot("36-suche-alle-knopf")
        alle.tap()
        sleep(1)
        shot("37-suche-alle-songs")
        XCTAssertFalse(alle.exists, "„Alle anzeigen“ wechselt nicht auf Songs")
        XCTAssertTrue(app.staticTexts["Song 8"].firstMatch.waitForExistence(timeout: 5))
    }

    /// Song ohne Ton und ohne Nachfolger: Der Player darf nicht behaupten, er spiele.
    func testToterSong() {
        tab("Suchen")
        let feld = app.searchFields.firstMatch.exists ? app.searchFields.firstMatch : app.textFields.firstMatch
        XCTAssertTrue(feld.waitForExistence(timeout: 10))
        feld.tap()
        feld.typeText("Tot")
        app.keyboards.buttons["search"].firstMatch.tap()
        let song = zeile("Toter Song")
        XCTAssertTrue(song.waitForExistence(timeout: 10))
        song.tap()
        sleep(8)
        shot("30-toter-song")
        let play = app.buttons["player.play"].firstMatch
        if !play.exists { playerOeffnen() }
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        // Auf einem langsamen Runner dauert es länger, bis die App aufgibt: bis zu 25 s warten
        let steht = expectation(for: NSPredicate(format: "value == %@", "angehalten"), evaluatedWith: play)
        wait(for: [steht], timeout: 25)
        shot("31-toter-song-player")
    }

    /// Lokaler Song ohne Spotify-Verweise: Künstler und Album gehen trotzdem auf.
    func testMenueZiele() {
        tab("Suchen")
        let feld = app.searchFields.firstMatch.exists ? app.searchFields.firstMatch : app.textFields.firstMatch
        XCTAssertTrue(feld.waitForExistence(timeout: 10))
        feld.tap()
        feld.typeText("Lokal")
        app.keyboards.buttons["search"].firstMatch.tap()
        let song = app.staticTexts["Lokaler Song"].firstMatch
        XCTAssertTrue(song.waitForExistence(timeout: 10))

        song.press(forDuration: 1.2)
        shot("40-song-menue")
        app.buttons["Künstler*in anzeigen"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Kuenstler 2"].firstMatch.waitForExistence(timeout: 10))
        // Echte Seite im Such-Tab, die Tab-Leiste bleibt sichtbar
        XCTAssertTrue(app.tabBars.firstMatch.exists)
        shot("41-kuenstler-lokal")
        zurueck()
        sleep(1)

        XCTAssertTrue(song.waitForExistence(timeout: 10))
        song.press(forDuration: 1.2)
        app.buttons["Album anzeigen"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Song 1"].firstMatch.waitForExistence(timeout: 10))
        shot("42-album-lokal")
    }

    /// Hörbücher liefern keine Folgen: Die Seite erklärt das und führt zu Spotify.
    func testHoerbuch() {
        tab("Suchen")
        let feld = app.searchFields.firstMatch.exists ? app.searchFields.firstMatch : app.textFields.firstMatch
        XCTAssertTrue(feld.waitForExistence(timeout: 10))
        feld.tap()
        feld.typeText("Buch")
        app.keyboards.buttons["search"].firstMatch.tap()
        let karte = app.staticTexts["Testbuch"].firstMatch
        XCTAssertTrue(karte.waitForExistence(timeout: 10))
        karte.tap()
        XCTAssertTrue(app.descendants(matching: .any)["Auf Spotify öffnen"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Testbuch"].firstMatch.exists)
        XCTAssertFalse(app.staticTexts["0 Folgen"].exists)
        shot("43-hoerbuch")
    }

    func testRadio() {
        tab("Radio")
        shot("10-radio")
    }
}
