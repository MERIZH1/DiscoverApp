import Foundation

/// Vorführmodus: beantwortet jede Anfrage mit erfundenen, aber stimmigen
/// Daten. Startet mit `-demo` (Screenshots im Simulator, Vorschau ohne
/// Server). Enthält bewusst keine echten Daten.
struct DemoTransport: HubTransport {
    func herunterladen(_ pfad: String, als name: String, melden: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let ort = try DateiAblage.neu().appendingPathComponent(name)
        try Data("Beispiel".utf8).write(to: ort)
        melden(1)
        return ort
    }

    func senden(_ methode: String, _ pfad: String, body: Data?, typ: String, csrf: String?) async throws -> Data {
        try await Task.sleep(for: .milliseconds(120))
        let teile = pfad.split(separator: "?", maxSplits: 1).map(String.init)
        let weg = teile[0]
        let abfrage = Self.abfrage(teile.count > 1 ? teile[1] : "")
        let antwort: [String: Any] = methode == "GET" ? lesen(weg, abfrage) : schreiben(weg, body)
        return try JSONSerialization.data(withJSONObject: antwort)
    }

    private static func abfrage(_ text: String) -> [String: String] {
        var werte: [String: String] = [:]
        for paar in text.split(separator: "&") {
            let teile = paar.split(separator: "=", maxSplits: 1).map(String.init)
            let schluessel = teile[0]
            let wert = teile.count > 1 ? (teile[1].removingPercentEncoding ?? teile[1]) : ""
            werte[schluessel] = wert
        }
        return werte
    }

    private var jetzt: Int { Int(Date().timeIntervalSince1970) }

    private static var kontoGruppen: [[String: Any]] { [
        ["pk": "g1", "name": "authentik Admins", "superuser": true, "members": 1],
        ["pk": "g2", "name": "Gallien Hub Admins", "superuser": false, "members": 1],
        ["pk": "g3", "name": "Medien", "superuser": false, "members": 3],
    ] }

    private static func konto(_ pk: Int, _ benutzer: String, _ name: String, verwalter: Bool = false, aktiv: Bool = true) -> [String: Any] {
        let gruppen: [[String: Any]] = verwalter ? [["pk": "g1", "name": "authentik Admins"], ["pk": "g2", "name": "Gallien Hub Admins"]]
            : [["pk": "g3", "name": "Medien"]]
        return ["pk": pk, "username": benutzer, "name": name, "email": "", "active": aktiv, "superuser": verwalter,
                "last_login": Int(Date().timeIntervalSince1970) - pk * 86_400, "groups": gruppen]
    }

    // MARK: - Lesen

    private func lesen(_ weg: String, _ abfrage: [String: String]) -> [String: Any] {
        switch weg {
        case "/api/bootstrap":
            return ["csrf_token": "demo", "is_admin": true, "name": "Alex",
                    "user": ["name": "Alex", "preferred_username": "alex", "is_admin": true]]
        case "/api/containers": return ["containers": Self.dienste.map(\.json), "summary": ["total": Self.dienste.count]]
        case "/api/metrics/current": return messwerte()
        case "/api/metrics/history": return verlauf(abfrage["range"] ?? "24h", von: abfrage["from"].flatMap(Int.init), bis: abfrage["to"].flatMap(Int.init))
        case "/api/metrics/top":
            return ["minutes": 60,
                    "cpu": [["name": "Jellyfin", "container": "jellyfin", "detail": "wandelt um", "cpu": 18.4, "peak": 61.0],
                            ["name": "Musik-Aufgabe", "container": "probelauf-b", "detail": "probelauf-b", "cpu": 3.2, "peak": 9.5],
                            ["name": "Schreibt auf die Platte", "detail": "kworker/u8:3-events_power_efficient", "cpu": 1.1, "peak": 2.0]],
                    "memory": [["name": "Jellyfin", "container": "jellyfin", "bytes": 2_150_000_000],
                               ["name": "Immich", "container": "immich", "bytes": 1_420_000_000],
                               ["name": "Authentik", "container": "authentik", "bytes": 910_000_000]],
                    "summary": ["cpu_avg": 14.2, "cpu_max": 63.0, "memory_avg": 41.0, "memory_max": 44.0, "temperature_avg": 47.0, "temperature_max": 58.0, "power_avg": 8.6, "power_max": 31.4]]
        case "/api/integrations/sabnzbd": return downloads()
        case "/api/pc":
            return ["configured": true, "available": true, "name": "Schreibtisch-PC", "mac": "02:00:00:00:00:07", "ip": "192.168.2.44", "online": false, "starting": false]
        case "/api/ideas":
            return ["projects": ["Gallien Hub", "Webseite", "Sonstiges"], "open": 3, "ideas": [
                ["id": "i1", "text": "Widget mit den nächsten Folgen", "project": "Gallien Hub", "by": "alex", "created_at": jetzt - 1_800, "done_at": NSNull()],
                ["id": "i2", "text": "Plakate größer zeigen, wenn das iPad quer liegt", "project": "Gallien Hub", "by": "alex", "created_at": jetzt - 90_000, "done_at": NSNull()],
                ["id": "i3", "text": "Startseite kürzen", "project": "Webseite", "by": "alex", "created_at": jetzt - 200_000, "done_at": NSNull()],
                ["id": "i4", "text": "Dunkles Design", "project": "Webseite", "by": "alex", "created_at": jetzt - 400_000, "done_at": jetzt - 50_000],
            ] as [[String: Any]]]
        case "/api/files": return dateien(abfrage["path"] ?? "")
        case "/api/files/search":
            return ["entries": [Self.datei("Meine Dateien/Rezepte/Pizzateig.pdf", 240_000, "pdf", vor: 9)], "truncated": false]
        case "/api/files/trash":
            return ["size": 5_400_000,
                    "entries": [["id": "a1", "name": "Alte Notizen.txt", "from": "Meine Dateien/Alte Notizen.txt", "folder": false,
                                 "size": 1_200, "deleted": jetzt - 86_400, "days_left": 29, "kind": "text"],
                                ["id": "a2", "name": "Entwürfe", "from": "Meine Dateien/Entwürfe", "folder": true,
                                 "size": 5_400_000, "deleted": jetzt - 20 * 86_400, "days_left": 10, "kind": "ordner"]]]
        case "/api/control/events": return ereignisse()
        case "/api/control/autopilot": return autopilot()
        case "/api/control/commands": return ["groups": []]
        case "/api/media/pipeline": return medien()
        case "/api/media/quality": return qualitaet()
        case "/api/media/discover": return suche(abfrage["q"] ?? "")
        case "/api/recent": return zuletzt()
        case "/api/resilience": return sicherungen()
        case "/api/updates": return aktualisierungen()
        case "/api/catalog": return katalog()
        case "/api/network": return netzwerk()
        case "/api/topology": return landkarte()
        case "/api/audit": return protokoll()
        case "/api/host": return serverHelfer()
        case "/api/metrics/live": return liveLeistung()
        case "/api/media/now-playing": return laeuftGerade()
        case "/api/media/calendar": return kalender()
        case "/api/media/cleanup": return aufraeumen()
        case "/api/media/notify": return ["enabled": true, "configured": true]
        case "/api/host/disks": return platten()
        case "/api/security": return sicherheit()
        case "/api/host/restore": return wiederherstellung()
        case "/api/maintenance":
            return ["enabled": true, "time": "04:30", "system": true, "reboot": false, "containers": ["sonarr", "radarr"],
                    "running": false, "next": jetzt + 20_000,
                    "report": ["day": "", "ts": jetzt - 60_000, "by": "Nachtwartung", "reboot": false, "reboot_required": false,
                               "steps": [["label": "Systemupdates", "ok": true, "text": "7 Pakete aktualisiert."],
                                         ["label": "sonarr aktualisieren", "ok": true, "text": "sonarr läuft mit dem neuen Image."]]]]
        case "/api/host/compose-files":
            return ["files": [["file": "/home/demo/docker-compose.yml", "project": "demo", "services": 12]],
                    "changes": [["kind": "update", "container": "sonarr", "ts": jetzt - 60_000, "fields": []],
                                ["kind": "edit", "container": "demo", "ts": jetzt - 200_000, "fields": ["ports"]]]]
        case "/api/logs/search":
            return ["query": abfrage["q"] ?? "", "searched": 24, "truncated": false,
                    "results": [["container": "sonarr", "display_name": "Sonarr", "ts": "2026-12-20T09:12:03.000Z",
                                 "line": "[Warn] Demo: Verbindung kurz unterbrochen, neuer Versuch"]]]
        case "/api/power":
            let tage: [[String: Any]] = (0..<14).map { i in
                let datum = Calendar.current.date(byAdding: .day, value: i - 13, to: .now) ?? .now
                let kwh = 0.26 + Double((i * 7) % 5) * 0.01
                return ["date": datum.formatted(.iso8601.year().month().day()), "kwh": kwh, "eur": kwh * 0.341,
                        "normaal_kwh": kwh * 0.55, "dal_kwh": kwh * 0.45, "hours": 24]
            }
            let stunden: [[String: Any]] = (0..<24).map { i in
                let kwh = 0.011 + Double((i * 5) % 7) * 0.0012
                return ["ts": (jetzt / 3_600 - 23 + i) * 3_600, "kwh": kwh, "eur": kwh * 0.341, "dal": i % 24 < 8]
            }
            return ["hours": stunden, "tariff": ["mode": "dubbel", "enkel": 0.34242, "normaal": 0.33637, "dal": 0.34847, "dal_from": 23, "dal_to": 7,
                               "weekend_dal": true, "holiday_dal": true, "extra_watts": 8],
                    "now": ["cpu_watts": 3.4, "watts": 11.4], "avg_watts": 11.2,
                    "today": tage.last ?? [:], "yesterday": tage[12],
                    "month": ["kwh": 5.6, "eur": 1.91, "forecast_eur": 2.84], "year_forecast_eur": 33.4,
                    "days": tage, "recorded_since": tage.first?["date"] ?? ""]
        case "/api/security/lan":
            return ["available": true, "devices": [
                ["id": 9, "mac": "02:00:00:00:00:09", "ip": "192.168.2.61", "name": "", "vendor": "Espressif", "online": true, "known": false, "new": true, "first_seen": jetzt - 3_600],
                ["id": 2, "mac": "02:00:00:00:00:02", "ip": "192.168.2.20", "name": "Fernseher", "vendor": "LG Electronics", "online": true, "known": true, "new": false],
                ["id": 3, "mac": "02:00:00:00:00:03", "ip": "192.168.2.31", "name": "Drucker", "vendor": "Brother", "online": false, "known": true, "new": false],
            ]]
        case "/api/stacks":
            return ["stacks": [
                ["project": "azerothcore", "name": "AzerothCore", "state": "stopped", "running": 0, "total": 5, "protected": false,
                 "containers": [["name": "ac-database", "state": "exited"], ["name": "ac-worldserver", "state": "exited"], ["name": "ac-authserver", "state": "exited"]]],
                ["project": "paperless", "name": "Paperless", "state": "running", "running": 2, "total": 2, "protected": false,
                 "containers": [["name": "paperless-webserver-1", "state": "running"], ["name": "paperless-broker-1", "state": "running"]]],
                ["project": "gallien-hub", "name": "Gallien Hub", "state": "running", "running": 4, "total": 4, "protected": true, "containers": []],
            ]]
        case "/api/watchtower":
            return ["installed": true, "running": true, "time": "04:00", "schedule": "0 0 4 * * *", "next": jetzt + 18_000,
                    "paused": false, "keep_images": true, "covered": ["jellyfin", "radarr", "sonarr"],
                    "excluded": [["name": "gallien-hub", "reason": "per Label ausgenommen", "switchable": false]],
                    "runs": [["ts": jetzt - 40_000, "scanned": 17, "updated": 1, "failed": 0, "containers": ["sonarr"], "errors": []],
                             ["ts": jetzt - 126_000, "scanned": 17, "updated": 0, "failed": 0, "containers": [], "errors": []]]]
        case "/api/accounts":
            return ["ready": true, "me": "alex", "service_accounts": 2, "groups": Self.kontoGruppen,
                    "users": [Self.konto(1, "alex", "Alex", verwalter: true), Self.konto(2, "sam", "Sam"), Self.konto(3, "besuch", "Besuch", aktiv: false)]]
        case "/api/seerr/accounts":
            return ["accounts": [["id": 1, "name": "Alex"], ["id": 2, "name": "Sam"], ["id": 3, "name": "Besuch"]]]
        default: break
        }
        if weg.hasPrefix("/api/accounts/") {
            var konto = Self.konto(2, "sam", "Sam")
            konto["devices"] = [["name": "iPhone", "kind": "totp", "label": "TOTP-Gerät"]]
            konto["sessions"] = [["uuid": "demo", "ip": "100.64.0.7", "used": jetzt - 3_600, "agent": "Safari"]]
            return konto
        }
        if weg.hasPrefix("/api/host/console/") {
            return ["done": true, "ok": true, "exit": 0, "cwd": "/root", "duration": 0.2,
                    "output": " 09:41:00 up 12 days,  3:02,  0 users,  load average: 0.42, 0.38, 0.35"]
        }
        if weg.hasPrefix("/api/media/seasons/") {
            return ["title": "Leuchtfeuer", "seasons": (1...4).map { n -> [String: Any] in ["number": n, "name": "Staffel \(n)", "episodes": 8 + n,
                                                                     "status": n <= 2 ? "available" : "missing"] }]
        }
        if weg.hasPrefix("/api/host/compose/") {
            if weg.contains("/secret/") { return ["value": "demo-wert"] }
            return einstellungen()
        }
        if weg.hasSuffix("/releases") { return releases() }
        if weg == "/api/media/title/lookup" { return ["source": "sonarr", "arr_id": 7] }
        if weg.hasPrefix("/api/media/title/") { return titel(weg.contains("radarr")) }
        if weg.hasSuffix("/stats") {
            return ["cpu_percent": 3.4, "memory_percent": 6.2, "memory_usage": 512 * 1_048_576, "memory_limit": 8_192 * 1_048_576]
        }
        if weg.hasSuffix("/logs") {
            let zeilen = (0..<40).map { i -> String in
                "2026-12-17T09:\(String(format: "%02d", i)):12Z  INFO  [Demo] Anfrage \(1200 + i * 7) bearbeitet in \(12 + i % 9) ms"
            }
            return ["logs": zeilen.joined(separator: "\n")]
        }
        if weg.hasPrefix("/api/catalog/jobs/") {
            return ["job": ["id": "demo", "status": "running", "message": "Installation abgeschlossen."] as [String: Any]]
        }
        if weg.hasPrefix("/api/updates/operations/") {
            return ["job": ["id": "demo", "status": "completed", "message": "Alles geprüft."] as [String: Any]]
        }
        return ["ok": true]
    }

    // MARK: - Schreiben

    private func schreiben(_ weg: String, _ body: Data?) -> [String: Any] {
        let eingabe = (body.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
        if weg == "/api/control/command/preview" {
            let befehl = (eingabe["command"] as? String ?? "").lowercased()
            if befehl.contains("problem") {
                return ["kind": "navigate", "title": "Offene Hinweise anzeigen", "detail": "Zwei Dinge brauchen gerade deine Aufmerksamkeit.", "view": "control"]
            }
            if befehl.contains("download") {
                return ["kind": "action", "title": "Downloads pausieren", "detail": "SABnzbd hält alle laufenden Downloads an.",
                        "token": "demo", "confirm_label": "Pausieren"]
            }
            return ["kind": "action", "title": "Jellyfin neu starten", "detail": "Der Mediaserver ist für etwa 20 Sekunden nicht erreichbar.",
                    "token": "demo", "confirm_label": "Neu starten"]
        }
        if weg.hasSuffix("/prepare") {
            return ["kind": "action", "title": "Bazarr neu starten", "detail": "Startet den Untertitel-Dienst neu.", "token": "demo", "confirm_label": "Neu starten"]
        }
        if weg == "/api/files/delete" { return ["ids": ["a1"], "message": "„\(((eingabe["paths"] as? [String])?.first ?? "").split(separator: "/").last ?? "Datei")“ gelöscht"] }
        if weg.hasSuffix("/preflight") { return ["ok": true, "message": "Alles bereit."] }
        if weg == "/api/host/console" { return ["ok": true, "id": "demo"] }
        if weg == "/api/accounts" {
            return ["user": Self.konto(4, eingabe["username"] as? String ?? "neu", eingabe["name"] as? String ?? ""), "password": "Demo-nur-Beispiel"]
        }
        if weg.hasSuffix("/password") { return ["password": "Demo-nur-Beispiel"] }
        if weg.hasPrefix("/api/accounts/") {
            if weg.hasSuffix("/logout") || weg.hasSuffix("/mfa-reset") {
                return ["ok": true, "message": "Erledigt.", "account": Self.konto(2, "sam", "Sam")]
            }
            return Self.konto(2, "sam", "Sam")
        }
        if weg.hasSuffix("/install") {
            return ["job": ["id": "demo", "status": "queued", "message": "Installation läuft …"] as [String: Any]]
        }
        if weg == "/api/updates/scan" || (weg.hasPrefix("/api/updates/") && weg.hasSuffix("/apply")) {
            return ["job": ["id": "demo", "status": "queued", "message": "Wird vorbereitet …"] as [String: Any]]
        }
        if weg.hasPrefix("/api/resilience/backups/"), weg.hasSuffix("/verify") {
            return ["verification": ["status": "ok", "message": "Sicherung ist in Ordnung."] as [String: Any]]
        }
        let meldungen: [(String, String)] = [
            ("/restart", "Neustart ausgelöst."), ("/stop", "Dienst gestoppt."), ("/start", "Dienst gestartet."),
            ("/pause", "Downloads pausiert."), ("/resume", "Downloads laufen weiter."), ("/request", "Wunsch angelegt."),
            ("/grab", "Release wird geladen."), ("/scan", "Suche nach Updates gestartet."), ("/execute", "Erledigt."),
        ]
        let text = meldungen.first { weg.hasSuffix($0.0) }?.1 ?? "Erledigt."
        return ["ok": true, "message": text]
    }

    // MARK: - Dateien

    private static func datei(_ pfad: String, _ groesse: Int, _ art: String, vor tagen: Int) -> [String: Any] {
        ["path": pfad, "name": String(pfad.split(separator: "/").last ?? ""), "folder": false, "size": groesse,
         "modified": Int(Date().timeIntervalSince1970) - tagen * 86_400, "kind": art, "locked": false]
    }

    private static func ordner(_ pfad: String, _ titel: String? = nil, haupt: Bool? = nil, fest: Bool = false) -> [String: Any] {
        let name = String(pfad.split(separator: "/").last ?? "")
        var werte: [String: Any] = ["path": pfad, "name": name, "title": titel ?? name, "folder": true, "kind": "ordner",
                                    "modified": Int(Date().timeIntervalSince1970) - 86_400, "locked": fest]
        if let haupt { werte["main"] = haupt; werte["writable"] = haupt }
        return werte
    }

    private func dateien(_ pfad: String) -> [String: Any] {
        guard !pfad.isEmpty else {
            return ["path": "", "title": "Dateien", "writable": false, "free": 1_250_000_000_000, "total": 2_000_000_000_000, "trash": 2,
                    "entries": [Self.ordner("Meine Dateien", haupt: true, fest: true), Self.ordner("Filme", haupt: true, fest: true),
                                Self.ordner("serien", "Serien", haupt: true, fest: true), Self.ordner("musik", "Musik", haupt: true, fest: true),
                                Self.ordner("downloads", "Downloads", haupt: true, fest: true), Self.ordner("backups", haupt: false, fest: true)]]
        }
        return ["path": pfad, "title": pfad, "writable": true,
                "entries": [Self.ordner("\(pfad)/Rezepte"), Self.ordner("\(pfad)/Urlaub"),
                            Self.datei("\(pfad)/Einkaufsliste.txt", 640, "text", vor: 0),
                            Self.datei("\(pfad)/Mietvertrag.pdf", 1_840_000, "pdf", vor: 40),
                            Self.datei("\(pfad)/Strand.mov", 184_000_000, "video", vor: 120),
                            Self.datei("\(pfad)/Wanderkarte.zip", 22_500_000, "archiv", vor: 200)]]
    }

    // MARK: - Dienste

    struct Dienst {
        let name: String
        let titel: String
        let text: String
        let kategorie: String
        let icon: String
        let port: Int
        var zustand = "running"
        var gesundheit = "healthy"
        var geschuetzt = false
        var manuell = false

        var json: [String: Any] {
            [
                "id": "demo-\(name)", "name": name, "display_name": titel, "description": text, "category": kategorie,
                "icon": icon, "image": "example/\(name):latest", "project": kategorie == "Medien" ? "medien" : name,
                "state": zustand, "status": zustand == "running" ? "Up 3 days" : "Exited (0) 2 hours ago",
                "health": gesundheit, "can_control": !geschuetzt, "protected": geschuetzt, "manually_stopped": manuell,
                "launch_port": port, "launch_scheme": "http", "launch_path": "/", "proxy_port": port + 10_000,
                "ports": [["ip": "0.0.0.0", "private": port, "public": port, "type": "tcp"] as [String: Any]],
                "sso": name == "seerr" ? "seerr" as Any : NSNull() as Any,
            ]
        }
    }

    static let dienste: [Dienst] = [
        Dienst(name: "jellyfin", titel: "Jellyfin", text: "Filme und Serien streamen", kategorie: "Medien", icon: "play", port: 8096),
        Dienst(name: "seerr", titel: "Seerr", text: "Wünsche für Filme und Serien", kategorie: "Medien", icon: "sparkles", port: 5055),
        Dienst(name: "radarr", titel: "Radarr", text: "Filme automatisch besorgen", kategorie: "Medien", icon: "film", port: 7878),
        Dienst(name: "sonarr", titel: "Sonarr", text: "Serien automatisch besorgen", kategorie: "Medien", icon: "tv", port: 8989),
        Dienst(name: "bazarr", titel: "Bazarr", text: "Untertitel nachladen", kategorie: "Medien", icon: "captions", port: 6767, gesundheit: "unhealthy"),
        Dienst(name: "sabnzbd", titel: "SABnzbd", text: "Downloads aus dem Usenet", kategorie: "Medien", icon: "download", port: 8080),
        Dienst(name: "navidrome", titel: "Navidrome", text: "Eigene Musikbibliothek", kategorie: "Medien", icon: "music", port: 4533),
        Dienst(name: "immich", titel: "Immich", text: "Fotos und Videos sichern", kategorie: "Dateien", icon: "eye", port: 2283),
        Dienst(name: "nextcloud", titel: "Nextcloud", text: "Dateien und Kalender", kategorie: "Dateien", icon: "cloud", port: 8443),
        Dienst(name: "paperless", titel: "Paperless", text: "Dokumente durchsuchbar ablegen", kategorie: "Dateien", icon: "file", port: 8000),
        Dienst(name: "homeassistant", titel: "Home Assistant", text: "Licht, Heizung, Sensoren", kategorie: "Zuhause", icon: "home", port: 8123),
        Dienst(name: "adguard", titel: "AdGuard Home", text: "Werbung im ganzen Netz blocken", kategorie: "Netzwerk", icon: "shield", port: 3000),
        Dienst(name: "uptime", titel: "Uptime Kuma", text: "Erreichbarkeit überwachen", kategorie: "Netzwerk", icon: "activity", port: 3001,
               zustand: "exited", gesundheit: "", manuell: true),
        Dienst(name: "homarr", titel: "Homarr", text: "Startseite mit Kacheln", kategorie: "System", icon: "grid", port: 7575,
               zustand: "exited", gesundheit: "", manuell: true),
        Dienst(name: "portainer", titel: "Portainer", text: "Container verwalten", kategorie: "System", icon: "box", port: 9443,
               zustand: "exited", gesundheit: "", manuell: true),
        Dienst(name: "vaultwarden", titel: "Vaultwarden", text: "Passwörter sicher teilen", kategorie: "System", icon: "key", port: 8222),
        Dienst(name: "authentik", titel: "Authentik", text: "Eine Anmeldung für alles", kategorie: "System", icon: "lock", port: 9000, geschuetzt: true),
        Dienst(name: "gallien-hub", titel: "Gallien Hub", text: "Diese Zentrale", kategorie: "System", icon: "hub", port: 1111, geschuetzt: true),
    ]

    // MARK: - Messwerte

    private func messwerte() -> [String: Any] {
        let t = Date().timeIntervalSince1970
        let cpu = 14 + 6 * sin(t / 9)
        return [
            "ts": jetzt, "cpu_percent": cpu, "power_watts": 6.4 + 2 * sin(t / 7), "load": [0.82, 0.74, 0.69],
            "memory": ["percent": 41.6, "used": Int64(13.3 * 1_073_741_824), "total": Int64(32 * 1_073_741_824), "available": Int64(18.7 * 1_073_741_824)],
            "disks": [
                "items": [
                    platte("root", "System", "/", 38.2, 1_000),
                    platte("data", "Daten", "/mnt/data", 71.4, 8_000),
                ],
                "root": platte("root", "System", "/", 38.2, 1_000),
                "data": platte("data", "Daten", "/mnt/data", 71.4, 8_000),
            ],
            "network": ["rx_rate": 2_400_000 + 800_000 * sin(t / 5), "tx_rate": 310_000.0],
            "host": ["hostname": "homeserver", "os": "Ubuntu 24.04 LTS", "cpu_model": "AMD Ryzen 7 5700G", "cpu_cores": 16,
                     "reboot_required": false],
            "temperature": 47.0, "uptime": 3 * 86_400 + 5 * 3_600,
        ]
    }

    private func platte(_ id: String, _ name: String, _ mount: String, _ prozent: Double, _ gb: Int64) -> [String: Any] {
        let gesamt = gb * 1_000_000_000
        let belegt = Int64(Double(gesamt) * prozent / 100)
        return ["id": id, "name": name, "mount": mount, "mounted": true, "percent": prozent, "used": belegt,
                "free": gesamt - belegt, "total": gesamt, "filesystem": "ext4"]
    }

    private func verlauf(_ bereich: String, von: Int? = nil, bis: Int? = nil) -> [String: Any] {
        var (anzahl, schritt): (Int, Int) = switch bereich {
        case "1h": (60, 60)
        case "7d": (168, 3_600)
        case "30d": (360, 7_200)
        default: (288, 300)
        }
        var start = jetzt - anzahl * schritt
        if let von, let bis, bis > von {
            anzahl = 240
            schritt = max(10, (bis - von) / anzahl)
            start = von
        }
        let punkte: [[String: Any]] = (0..<anzahl).map { i -> [String: Any] in
            let x = Double(i)
            let welle = sin(x / Double(anzahl) * .pi * 4)
            let spitze = i % 37 == 0 ? 22.0 : 0
            let leistung: Double = 7 + 2.5 * welle + spitze / 2
            return ["ts": start + i * schritt,
                    "cpu": max(3, 13 + 7 * welle + spitze + Double((i * 7) % 5)),
                    "memory": 39 + 4 * sin(x / Double(anzahl) * .pi * 2),
                    "temperature": 44 + 5 * welle + spitze / 4,
                    "power": leistung, "power_max": leistung + 2 + spitze / 2]
        }
        return ["points": punkte, "range": bereich, "bucket": schritt]
    }

    // MARK: - Downloads

    private func downloads() -> [String: Any] {
        [
            "available": true, "configured": true,
            "queue": [
                "count": 2, "speed": "38.4 M", "speed_kbps": 39_321.0, "time_left": "0:04:12", "size_left": "9.6 GB",
                "paused": false, "status": "Downloading", "disk_free_gb": 2_288.0,
                "jobs": [
                    ["id": "a", "title": "Leuchtfeuer", "subtitle": "S3 E4 · Nebelhorn", "target": ["source": "sonarr", "arr_id": 36],
                     "name": "Leuchtfeuer.S03E04.German.DL.1080p.WEB.h264", "category": "tv", "status": "Downloading",
                     "percentage": 64.0, "size_left": "1.2 GB", "time_left": "0:00:31"],
                    ["id": "c", "name": "Der.stille.Hafen.2025.German.DL.2160p.UHD.BluRay.x265", "category": "movies", "status": "Queued",
                     "percentage": 0.0, "size_left": "8.4 GB", "time_left": "0:03:41"],
                ],
            ],
            "processing": [
                ["id": "b", "title": "Polarnacht", "subtitle": "S4 E1 · Eisgang", "name": "Polarnacht.S04E01.German.DL.1080p.WEB.h264",
                 "phase": "extracting", "label": "Wird entpackt", "progress": 62.0, "target": ["source": "sonarr", "arr_id": 21]],
            ],
            "history": [
                ["name": "Leuchtfeuer.S03E03.German.DL.1080p.WEB.h264", "status": "Completed", "category": "tv", "size": "1.9 GB", "completed": jetzt - 1_500],
                ["name": "Sternenstaub.2024.German.DL.1080p.BluRay.x264", "status": "Completed", "category": "movies", "size": "11.2 GB", "completed": jetzt - 14_000],
                ["name": "Nordwind.S01E07.German.720p.HDTV", "status": "Failed", "category": "tv", "size": "0.8 GB", "completed": jetzt - 52_000],
            ],
        ]
    }

    // MARK: - Zentrale

    private func ereignisse() -> [String: Any] {
        [
            "events": [
                ["id": 41, "severity": "warning", "title": "Bazarr antwortet nicht", "detail": "Der Gesundheitscheck schlägt seit 12 Minuten fehl.",
                 "source": "Container", "state": "open", "first_seen": jetzt - 720, "last_seen": jetzt - 60,
                 "action": ["type": "container", "label": "Neu starten", "operation": "restart", "container_id": "demo-bazarr"]],
                ["id": 40, "severity": "warning", "title": "Daten-Festplatte zu 71 % voll", "detail": "Bei diesem Tempo ist sie in etwa 9 Wochen voll.",
                 "source": "Speicher", "state": "open", "first_seen": jetzt - 86_000, "last_seen": jetzt - 300,
                 "action": ["type": "navigate", "label": "Speicher ansehen"]],
                ["id": 38, "severity": "info", "title": "Sicherung erfolgreich geprüft", "detail": "Alle 214 Dateien sind lesbar.",
                 "source": "Backup", "state": "resolved", "first_seen": jetzt - 190_000, "last_seen": jetzt - 190_000],
            ],
            "summary": ["open": 2, "critical": 0, "warning": 2, "info": 0],
        ]
    }

    private func autopilot() -> [String: Any] {
        ["rules": [
            ["id": "restart-unhealthy", "name": "Gestörte Dienste neu starten", "description": "Startet einen Dienst neu, wenn sein Gesundheitscheck 10 Minuten lang fehlschlägt.", "automatic": true, "risk": "low"],
            ["id": "pause-disk-full", "name": "Downloads bei voller Platte anhalten", "description": "Pausiert SABnzbd, wenn weniger als 50 GB frei sind.", "automatic": true, "risk": "low"],
            ["id": "retry-requests", "name": "Hängende Wünsche erneut senden", "description": "Schickt Wünsche nach 24 Stunden ohne Fortschritt erneut an Radarr oder Sonarr.", "automatic": false, "risk": "low"],
        ]]
    }

    // MARK: - Medien

    private func wunsch(_ id: Int, _ titel: String, _ jahr: Int, _ typ: String, _ stufe: (String, String, String, Int), retry: Bool = false) -> [String: Any] {
        [
            "request_id": id, "arr_id": id * 3, "tmdb_id": 9_000 + id, "title": titel, "year": jahr, "media_type": typ,
            "source": typ == "tv" ? "sonarr" : "radarr", "requested_by": id % 2 == 0 ? "Alex" : "Sam", "requested_at": jetzt - id * 40_000,
            "can_retry": retry, "can_search": stufe.3 < 5,
            "fix": stufe.0 == "failed"
                ? (["operation": "replace", "label": "Anderen Release laden",
                    "detail": "Der hängende Download fliegt raus, Radarr sucht Ersatz."] as [String: Any]) as Any
                : NSNull() as Any,
            "stage": ["key": stufe.0, "label": stufe.1, "detail": stufe.2, "tone": stufe.0 == "available" ? "success" : stufe.0 == "missing" ? "warning" : stufe.0 == "failed" ? "danger" : "active", "step": stufe.3],
            "targets": typ == "tv" ? [["id": "season:3", "label": "Staffel 3"], ["id": "series", "label": "Ganze Serie"]] : [["id": "movie", "label": "Film"]],
        ]
    }

    private func medien() -> [String: Any] {
        [
            "items": [
                wunsch(12, "Leuchtfeuer", 2023, "tv", ("downloading", "Wird geladen", "Folge 4 von 8 · noch 4 Minuten", 3)),
                wunsch(11, "Der stille Hafen", 2025, "movie", ("downloading", "In der Warteschlange", "Startet nach dem laufenden Download.", 3)),
                wunsch(10, "Nordwind", 2022, "tv", ("missing", "Nichts Passendes gefunden", "Kein Release erfüllt 1080p mit deutscher Tonspur.", 2), retry: true),
                wunsch(9, "Sternenstaub", 2024, "movie", ("available", "In Jellyfin", "Seit heute Morgen bereit.", 5)),
                wunsch(8, "Die Glasstadt", 2021, "movie", ("available", "In Jellyfin", "Seit 3 Tagen bereit.", 5)),
                wunsch(7, "Polarnacht", 2020, "tv", ("available", "In Jellyfin", "Alle 3 Staffeln da.", 5)),
                wunsch(6, "Kupferberg", 2019, "movie", ("failed", "Import fehlgeschlagen", "Die Datei war beschädigt.", 3), retry: true),
            ],
            "services": ["radarr": ["configured": true, "available": true], "sonarr": ["configured": true, "available": true],
                         "seerr": ["configured": true, "available": true]],
            "summary": ["total": 7, "attention": 2, "downloading": 2, "available": 3],
        ]
    }

    private func qualitaet() -> [String: Any] {
        [
            "items": [
                ["key": "radarr-8", "title": "Die Glasstadt", "year": 2021, "media_type": "movie", "source": "radarr", "arr_id": 24,
                 "needs_upgrade": true, "reasons": ["Nur 720p", "Keine deutsche Tonspur"], "targets": [["id": "movie", "label": "Film"]]],
                ["key": "sonarr-7", "title": "Polarnacht", "year": 2020, "media_type": "tv", "source": "sonarr", "arr_id": 21,
                 "partial": true, "reasons": ["Staffel 2: 3 Folgen fehlen"], "targets": [["id": "season:2", "label": "Staffel 2"]]],
            ],
            "settings": ["minimum_resolution": 1080, "require_german": true],
            "summary": ["total": 148, "findings": 2, "upgrade": 1, "missing": 0, "partial": 1],
        ]
    }

    private func suche(_ begriff: String) -> [String: Any] {
        let titel = ["Leuchtfeuer", "Leuchtende Tage", "Das Leuchten im Wald", "Lichtjahre"]
        let treffer: [[String: Any]] = titel.enumerated().map { i, name -> [String: Any] in
                ["tmdb_id": 7_000 + i, "media_type": i % 2 == 0 ? "tv" : "movie", "title": name, "year": "\(2018 + i)",
                 "overview": "Eine erfundene Geschichte für den Vorführmodus.", "known": i == 0]
            }
        return ["results": treffer]
    }

    private func releases() -> [String: Any] {
        func release(_ n: Int, _ titel: String, _ aufl: String, _ quelle: String, _ gb: Double, erlaubt: Bool, empfohlen: Bool = false, gruende: [String] = []) -> [String: Any] {
            ["token": "demo-\(n)", "title": titel, "allowed": erlaubt, "recommended": empfohlen,
             "quality": ["resolution_label": aufl, "source": quelle],
             "languages": [["code": "DE", "label": "Deutsch", "flag": "🇩🇪"], ["code": "EN", "label": "Englisch", "flag": "🇬🇧"]],
             "rejections": gruende, "protocol": "usenet", "size": Int64(gb * 1_073_741_824), "age_hours": Double(n * 30),
             "indexer": n % 2 == 0 ? "Indexer A" : "Indexer B", "custom_format_score": erlaubt ? 120 - n * 10 : -50]
        }
        return ["results": [
            release(1, "Nordwind.S01.German.DL.1080p.WEB.h264-DEMO", "1080p", "WEB", 14.2, erlaubt: true, empfohlen: true),
            release(2, "Nordwind.S01.German.DL.2160p.WEB.h265-DEMO", "2160p", "WEB", 31.8, erlaubt: true),
            release(3, "Nordwind.S01.720p.HDTV.x264-DEMO", "720p", "HDTV", 6.1, erlaubt: false, gruende: ["Unter 1080p", "Keine deutsche Tonspur"]),
        ]]
    }

    private func zuletzt() -> [String: Any] {
        ["entries": [
            ["container_name": "jellyfin", "display_name": "Jellyfin", "ts": jetzt - 1_200],
            ["container_name": "immich", "display_name": "Immich", "ts": jetzt - 9_000],
            ["container_name": "paperless", "display_name": "Paperless", "ts": jetzt - 30_000],
            ["container_name": "homeassistant", "display_name": "Home Assistant", "ts": jetzt - 90_000],
        ]]
    }

    // MARK: - Verwaltung

    private func sicherungen() -> [String: Any] {
        let punkte: [[String: Any]] = (0..<5).map { i -> [String: Any] in
            ["id": "punkt-\(i)", "name": "hub-\(i == 0 ? "manual" : "auto")-2026121\(7 - i)", "type": "hub", "path": "/backups/hub",
             "size": 48_000_000 + i * 1_200_000, "age_seconds": Double(i * 86_400 + 4_000), "readable": true,
             "verification": i < 3 ? (["status": "ok", "checked_at": jetzt - i * 86_400] as [String: Any]) as Any : NSNull() as Any]
        }
        return [
            "points": punkte,
            "summary": ["count": 5, "verified": 3, "score": 100, "status": "ready", "checks": [
                ["key": "points", "ok": true, "label": "Sicherungspunkte gefunden"],
                ["key": "fresh", "ok": true, "label": "Letzte Sicherung jünger als 48 Stunden"],
                ["key": "disk", "ok": true, "label": "Externe Festplatte eingebunden"],
                ["key": "verified", "ok": true, "label": "Integrität in den letzten 30 Tagen geprüft"],
            ]],
            "schedule": ["enabled": true, "interval_hours": 24, "retention": 7],
        ]
    }

    private func titel(_ film: Bool) -> [String: Any] {
        var daten: [String: Any] = [
            "source": film ? "radarr" : "sonarr", "arr_id": 7, "media_type": film ? "movie" : "tv", "tmdb_id": 4242,
            "title": film ? "Nordlicht" : "Leuchtfeuer", "year": 2024, "runtime": film ? 118 : 52,
            "overview": "Eine Leuchtturmwärterin entdeckt, dass das Licht, das sie jede Nacht entzündet, mehr lenkt als nur Schiffe.",
            "genres": ["Drama", "Mystery"], "network": "Demo TV", "status": "continuing", "monitored": true,
            "quality_profile_id": 4, "quality_profiles": [["id": 4, "name": "HD-1080p"], ["id": 6, "name": "Ultra-HD"]],
            "size_bytes": 48_000_000_000, "next_airing": "2027-03-02T20:15:00Z",
            "jellyfin": ["id": "0123456789abcdef0123456789abcdef", "played": false, "started": true, "percent": 35.0],
        ]
        if film {
            daten["has_file"] = true
            daten["file"] = ["id": 1, "quality": "WEBDL-1080p", "resolution": 1080, "size": 6_400_000_000, "languages": ["Deutsch", "Englisch"]]
            return daten
        }
        daten["seasons"] = (1...3).map { n -> [String: Any] in
            let folgen = (1...8).map { e -> [String: Any] in
                let gesendet = n < 3
                let da = gesendet && !(n == 2 && e > 6)
                return ["id": n * 100 + e, "season": n, "episode": e, "title": "Kapitel \(e)",
                        "air_date": gesendet ? "202\(3 + n)-0\(min(e, 9))-1\(e % 9)T20:15:00Z" : "2027-03-0\(min(e, 9))T20:15:00Z",
                        "aired": gesendet, "has_file": da, "monitored": true,
                        "jellyfin": da ? ["id": "0123456789abcdef0123456789abcdef", "played": n == 1, "started": n == 1, "percent": n == 1 ? 100.0 : 0.0] as [String: Any] : NSNull(),
                        "file": da ? ["quality": "WEBDL-1080p", "size": 2_100_000_000] as [String: Any] : NSNull()]
            }
            return ["season": n, "label": "Staffel \(n)", "monitored": true, "aired": n < 3 ? 8 : 0, "total": 8,
                    "present": n == 1 ? 8 : n == 2 ? 6 : 0, "missing": n == 2 ? 2 : 0, "upcoming": n == 3 ? 8 : 0,
                    "next_air_date": n == 3 ? "2027-03-02T20:15:00Z" as Any : NSNull(), "size_bytes": n == 3 ? 0 : 16_000_000_000,
                    "episodes": folgen]
        }
        return daten
    }

    private func iso(_ sekunden: TimeInterval) -> String {
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime]
        return format.string(from: Date().addingTimeInterval(sekunden))
    }

    private func laeuftGerade() -> [String: Any] {
        ["available": true, "sessions": [
            ["id": "demo1", "user": "Alex", "device": "Wohnzimmer-TV", "client": "Jellyfin Android TV", "kind": "episode",
             "title": "Nordlicht", "subtitle": "S2 E4 · Polarnacht", "progress": 37.5, "paused": false,
             "ends_at": iso(31 * 60), "method": "Transcode",
             "transcode": ["video": "h264", "audio": "direkt", "hardware": "vaapi", "reasons": ["Videoformat kann das Gerät nicht"]]],
        ] as [[String: Any]]]
    }

    private func kalender() -> [String: Any] {
        ["items": [
            ["date": iso(3 * 3600), "kind": "episode", "title": "Nordlicht", "subtitle": "S2 E5 · Eisgang", "premiere": false,
             "has_file": false, "source": "sonarr", "arr_id": 1],
            ["date": iso(26 * 3600), "kind": "episode", "title": "Hafenstadt", "subtitle": "S3 E1 · Ankunft", "premiere": true,
             "has_file": false, "source": "sonarr", "arr_id": 2],
            ["date": iso(4 * 86400), "kind": "movie", "title": "Der lange Sommer", "subtitle": "Digital", "premiere": false,
             "has_file": false, "source": "radarr", "arr_id": 3],
        ] as [[String: Any]]]
    }

    private func aufraeumen() -> [String: Any] {
        ["users": ["Alex", "Sam"],
         "items": [
            ["source": "radarr", "arr_id": 3, "tmdb_id": 3, "media_type": "movie", "title": "Der lange Sommer", "size_bytes": 41_000_000_000,
             "watched_by": ["Alex", "Sam"], "started_by": [], "in_jellyfin": true, "suggestion": "watched"],
            ["source": "sonarr", "arr_id": 2, "tmdb_id": 2, "media_type": "tv", "title": "Hafenstadt", "size_bytes": 96_000_000_000,
             "watched_by": [], "started_by": ["Sam"], "in_jellyfin": true],
         ] as [[String: Any]],
         "summary": ["total_bytes": 137_000_000_000, "suggested_bytes": 41_000_000_000, "suggested": 1]]
    }

    private func liveLeistung() -> [String: Any] {
        let jetzt = Date().timeIntervalSince1970.rounded(.down)
        let verlauf: [[String: Any]] = (0..<120).map { schritt -> [String: Any] in
            let t = jetzt - Double(119 - schritt)
            return ["t": t, "w": 6.2 + 2.4 * sin(t / 9) + 1.1 * sin(t / 2.3), "c": 14 + 9 * sin(t / 11)]
        }
        return [
            "available": true, "ts": jetzt, "power_watts": 6.4 + 2 * sin(jetzt / 7), "cpu_percent": 18.5,
            "history": verlauf,
            "top": [["name": "Jellyfin", "container": "jellyfin", "detail": "wandelt um", "cpu": 11.8 + 3 * sin(jetzt / 5)],
                    ["name": "Musik-Aufgabe", "container": "probelauf-b", "detail": "probelauf-b", "cpu": 3.4],
                    ["name": "Schreibt auf die Platte", "detail": "kworker/u8:3-events_power_efficient", "cpu": 1.2]] as [[String: Any]],
        ]
    }

    private func platten() -> [String: Any] {
        ["disks": [
            ["name": "sda", "model": "Demo SSD 512", "size": Int64(512_110_190_592), "transport": "sata", "rotational": false,
             "mounts": ["/", "/boot"], "io_errors_24h": 0, "fs_errors": 0, "examples": [], "smart": true, "smart_failed": false,
             "temp": 38, "temp_limit": 70, "power_on_hours": 14_210, "state": "ok", "problems": []],
            ["name": "sdb", "model": "Demo USB 4TB", "size": Int64(4_000_787_030_016), "transport": "usb", "rotational": true,
             "mounts": ["/mnt/data"], "io_errors_24h": 0, "fs_errors": 0, "examples": [], "smart": false, "smart_failed": false,
             "temp_limit": 55, "state": "ok", "problems": []],
        ]]
    }

    private func sicherheit() -> [String: Any] {
        let eintraege: [[String: Any]] = [
            ["ts": "", "at": jetzt - 600, "ok": true, "user": "alex", "ip": "100.64.0.2", "source": "authentik", "internal": true],
            ["ts": "", "at": jetzt - 7_200, "ok": false, "user": "alex", "ip": "192.168.1.20", "source": "authentik", "internal": true],
            ["ts": "", "at": jetzt - 86_000, "ok": true, "user": "admin", "ip": "192.168.1.20", "source": "ssh", "internal": true],
        ]
        return ["available": true, "checked": jetzt, "authentik_available": true, "logins": eintraege,
                "failed_24h": ["authentik": 1, "ssh": 0],
                "devices": [["ip": "100.64.0.1", "host": "server", "online": true, "known": true],
                            ["ip": "100.64.0.2", "host": "iphone", "online": true, "known": true],
                            ["ip": "100.64.0.3", "host": "tablet", "online": false, "known": false, "first_seen": jetzt - 3_600]]]
    }

    private func wiederherstellung() -> [String: Any] {
        let apps = [("Jellyfin", "jellyfin"), ("Navidrome", "navidrome"), ("Sonarr", "sonarr"), ("Gallien Hub", "hub")]
        var punkte: [[String: Any]] = []
        for (name, gruppe) in apps {
            for tag in 0..<3 {
                punkte.append(["id": "\(gruppe)_\(tag).db", "app": name, "group": gruppe, "date": "", "safety": false,
                               "size": Int64(48_000_000 + tag * 1_000_000), "modified": jetzt - 3_600 * (20 + 24 * tag),
                               "container": gruppe, "restorable": true])
            }
        }
        return ["points": punkte, "ready": true]
    }

    private func einstellungen() -> [String: Any] {
        ["file": "/home/demo/docker-compose.yml", "service": "demo", "display_name": "Demo", "editable": true, "hash": "demo",
         "image": "example/demo:latest", "build": false, "restart": "unless-stopped",
         "environment": [["key": "TZ", "value": "Europe/Berlin", "secret": false, "empty": false],
                         ["key": "API_KEY", "value": NSNull(), "secret": true, "empty": false],
                         ["key": "PUID", "value": "1000", "secret": false, "empty": false]],
         "env_editable": true, "env_files": [], "ports": ["8080:80"], "ports_editable": true, "network_mode": "",
         "volumes": ["./config:/config", "/mnt/data/medien:/data"], "protected": false,
         "block": "demo:\n  image: example/demo:latest\n  restart: unless-stopped\n  ports:\n    - \"8080:80\"\n", "block_editable": true]
    }

    private func serverHelfer() -> [String: Any] {
        [
            "ready": true,
            "status": [
                "ts": jetzt, "kernel": "6.8.0-51-generic", "uptime": 1_036_800, "reboot_required": false,
                "updates": ["count": 7, "security": 2], "failed_units": [], "data_mounted": true,
                "root_disk": ["total": Int64(240 * 1_073_741_824), "used": Int64(96 * 1_073_741_824), "free": Int64(144 * 1_073_741_824)],
                "docker_space": ["types": ["Images": ["size": "18.4GB", "reclaimable": "6.2GB (33%)"]]],
                "services": [["name": "docker", "state": "active"], ["name": "tailscaled", "state": "active"],
                             ["name": "ssh", "state": "active"], ["name": "gallien-app-signal", "state": "active"]],
            ],
            "running": NSNull(),
            "last": ["task": "docker-cleanup", "ok": true, "by": "Alex", "finished": jetzt - 7_200,
                     "output": "Unbenutzte Images und Build-Reste entfernt.\nimage prune: Total reclaimed space: 4.1GB"],
            "tasks": [["id": "reboot", "label": "Server neu starten"], ["id": "system-update", "label": "Systemupdates installieren"],
                      ["id": "docker-cleanup", "label": "Docker aufräumen"], ["id": "journal-cleanup", "label": "Systemprotokolle kürzen"],
                      ["id": "mount-data", "label": "Datenplatte einhängen"], ["id": "restart-unit", "label": "Systemdienst neu starten", "needs_arg": true]],
        ]
    }

    private func aktualisierungen() -> [String: Any] {
        let eintraege: [[String: Any]] = Self.dienste.prefix(10).enumerated().map { i, dienst -> [String: Any] in
            ["key": dienst.name, "name": dienst.titel, "image": "example/\(dienst.name):latest", "state": dienst.zustand,
             "available": [0, 3, 7].contains(i), "managed": true, "protected": dienst.geschuetzt, "slug": dienst.name, "checked_at": jetzt - 3_600]
        }
        return ["items": eintraege, "schedule": ["enabled": true, "interval_hours": 24, "last_scan": jetzt - 3_600],
                "summary": ["total": eintraege.count, "available": 3, "managed": eintraege.count, "checked": eintraege.count]]
    }

    private func katalog() -> [String: Any] {
        func app(_ slug: String, _ name: String, _ text: String, _ kategorie: String, _ icon: String, _ port: Int, installiert: Bool = false) -> [String: Any] {
            var werte: [String: Any] = ["slug": slug, "name": name, "tagline": text, "category": kategorie, "icon": icon, "default_port": port,
                                        "image": "example/\(slug):latest", "description": "\(name): \(text). Wird mit sicheren Standardwerten eingerichtet und ist danach über Tailscale erreichbar."]
            werte["installed"] = installiert ? (["port": port] as [String: Any]) as Any : NSNull() as Any
            werte["present"] = NSNull()
            return werte
        }
        return ["apps": [
            app("audiobookshelf", "Audiobookshelf", "Hörbücher und Podcasts", "Medien", "music", 13378),
            app("mealie", "Mealie", "Rezepte sammeln und planen", "Zuhause", "file", 9925),
            app("freshrss", "FreshRSS", "Nachrichten aus allen Quellen", "Lesen", "radio", 8081, installiert: true),
            app("syncthing", "Syncthing", "Ordner zwischen Geräten abgleichen", "Dateien", "folder", 8384),
            app("stirling", "Stirling PDF", "PDFs bearbeiten, ohne Cloud", "Dateien", "file", 8085),
            app("homepage", "Homepage", "Startseite für den Browser", "System", "layout", 3005),
        ], "used_ports": [8096, 5055, 7878]]
    }

    private func netzwerk() -> [String: Any] {
        let geraete: [(String, String, Bool, Int)] = [
            ("192.168.2.21", "iPhone von Alex", true, 18_400), ("192.168.2.22", "iPad", true, 6_100),
            ("192.168.2.30", "Fernseher Wohnzimmer", true, 41_200), ("192.168.2.31", "Konsole", false, 2_300),
            ("192.168.2.40", "Laptop", true, 12_800), ("192.168.2.50", "Drucker", false, 310),
        ]
        return [
            "devices": geraete.map { g -> [String: Any] in ["ip": g.0, "name": g.1, "online": g.2, "queries": g.3, "blocked": g.3 / 9,
                                      "last_seen": jetzt - (g.2 ? 60 : 40_000), "last_domain": g.2 ? "example.org" as Any : NSNull() as Any] },
            "platforms": [["name": "Streaming", "count": 31_200], ["name": "Apple-Dienste", "count": 18_900],
                          ["name": "Werbung (blockiert)", "count": 9_400], ["name": "Updates", "count": 2_100]],
            "summary": ["devices": 6, "online": 4, "queries": 81_110, "blocked": 9_012],
        ]
    }

    private func landkarte() -> [String: Any] {
        let knoten: [[String: Any]] = Self.dienste.map { d -> [String: Any] in
            ["id": d.name, "name": d.titel, "category": d.kategorie, "state": d.zustand, "health": d.gesundheit, "project": d.kategorie]
        }
        let kanten: [[String: Any]] = [
            ["source": "seerr", "target": "radarr"], ["source": "seerr", "target": "sonarr"],
            ["source": "radarr", "target": "sabnzbd"], ["source": "sonarr", "target": "sabnzbd"],
            ["source": "bazarr", "target": "jellyfin"], ["source": "radarr", "target": "jellyfin"],
        ]
        return ["nodes": knoten, "edges": kanten]
    }

    private func protokoll() -> [String: Any] {
        ["entries": [
            ["id": 5, "ts": jetzt - 600, "username": "alex", "action": "restart", "target": "jellyfin", "detail": "Jellyfin neu gestartet"],
            ["id": 4, "ts": jetzt - 7_200, "username": "sam", "action": "media_request", "target": "Der stille Hafen", "detail": "Film angefragt"],
            ["id": 3, "ts": jetzt - 40_000, "username": "alex", "action": "backup_create", "target": "gallien-hub", "detail": "Hub-Sicherung erstellt"],
            ["id": 2, "ts": jetzt - 90_000, "username": "alex", "action": "stop", "target": "uptime", "detail": "Uptime Kuma gestoppt"],
        ]]
    }
}
