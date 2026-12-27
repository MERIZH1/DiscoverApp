# Changelog

Der oberste Abschnitt wird automatisch in die SideStore-Quelle uebernommen
(`versionDescription`), damit du im SideStore siehst, was neu ist.

## v1.1.81 — DJ-Set, das auf dich hört
- „House & Dance“ mischt das Set jetzt, während du hörst: Drückst du einen Song weg, wechselt die Richtung. Nach einem Herz oder „Mehr davon“ kommt Ähnliches.
- Jeder Song im Set hat seine eigene Zeitleiste.

## v1.1.80 — Herz im DJ-Set
- „House & Dance“ kann fertig gemischte DJ-Sets spielen. Herz, „Mehr davon“ und „Weniger davon“ gelten dabei dem Song, der gerade läuft.

## v1.1.79 — Warteschlange als Bogen
- Die Warteschlange ist jetzt ein Bogen wie am PC: Der laufende Song liegt in der Mitte, die anderen rücken nach außen ein. Wischen dreht ihn, Antippen spielt den Song, nach 6 Sekunden geht es zum laufenden zurück.
- Die zwei Pfeile oben zeigen die kommenden Songs als Liste zum Verschieben und Löschen.
- Nichts scheint mehr hinter Symbolen durch: Der Inhalt läuft hinter Mini-Player und Tab-Leiste ins Dunkle, halbe Fenster sind dicht.
- Der Hinweis „Server nicht erreichbar“ schiebt die Seite nach unten, statt Titel und Suchfeld zu verdecken.

## v1.1.78 — Leise Songs lauter, laute unverändert
- Leise Songs werden angehoben, schon beim ersten Hören. Leiser gestellt wird nichts mehr.

## v1.1.77 — Alle Songs gleich laut
- Leise Aufnahmen (z. B. aus der BBC Live Lounge) spielt die App jetzt so laut wie die anderen Songs, laute etwas leiser. Ein Begrenzer verhindert, dass angehobene Songs verzerren.
- „Lautstärke normalisieren“ in den Einstellungen wirkt damit auch am iPhone, vorher tat der Schalter dort nichts.
- Beim Überblenden startet der nächste Song gleich mit deinem Klang (Equalizer, voller Klang, Lautstärke) statt erst nach dem Wechsel.

## v1.1.73 — Liquid Glass wie in Apples Apps
- Der Mini-Player sitzt an der Tab-Leiste wie in Apples Musik-App und rutscht beim Scrollen in die Leiste. Der Ring um Play zeigt den Fortschritt.
- Die Suche nutzt Apples eigenes Suchfeld, die Filter schweben darunter.
- Kennt Spotify einen Song nicht (z. B. ein Cover aus der BBC Live Lounge), zeigt die Suche ihn von YouTube ganz oben in „Songs“, auch ohne Enter. „Alle anzeigen“ öffnet die ganze Songliste.
- Titelleisten, Zurück-Knopf und Fenster sind Apples eigene. Der Inhalt läuft unter den Leisten durch.
- Glas gibt es nur noch für Knöpfe und Leisten, die über dem Inhalt schweben. Play, Zurück und Weiter im Player sind groß und ohne Rahmen.
- Beim Scrollen in Playlists läuft der Farbverlauf mit weg, der Name steht dann oben in der Leiste.
- Behoben: Fand ein Song keinen Ton, lud der Player endlos. Und wer während des Ladens auf Pause drückte, hörte den Song trotzdem.
- Ecken haben überall dieselben drei Stufen. Alben in der Suche haben eckige statt runde Cover.
- Der Schalter „iOS 26.5 Design“ in den Einstellungen entfällt.

## v1.1.72 — Player mit Cover-Hintergrund und großem Songtext
- Hinter dem Player liegt jetzt das weichgezeichnete Cover, das Cover selbst ist größer.
- „Songtext“ zeigt den Text groß an Stelle des Covers und läuft mit, Regler und Knöpfe bleiben sichtbar. Zeile antippen springt dorthin, Hochwischen auf dem Cover öffnet ihn auch.
- Aufgeräumt: gleiche Titelzeile auf allen Seiten, gleiche Überschriften und Zeilenabstände, ein Zeichen für geladene Songs, Lieblingssongs heißen überall gleich, der Mini-Player ist über Listen besser lesbar.

## v1.1.71 — Weniger Akku im Hintergrund
- Läuft Musik bei gesperrtem Handy, meldet die App deinem Server nur noch, wenn sich etwas ändert (vorher etwa 24 Anfragen je Minute). Steuern vom PC geht weiter sofort.
- Der Sperrbildschirm bekommt Titel und Stelle nur noch bei Änderungen statt zweimal je Sekunde.
- Die App notiert, wie viel Akku sie im Hintergrund braucht.

## v1.1.70 — Mehr Rohdaten für „Für dich“
- Zu jedem Song merkt sich dein Server jetzt auch die Lautstärke beim Start und worüber du hörst (Kopfhörer, Auto, Lautsprecher). Auch sofort Weitergedrücktes wird notiert, zählt aber nicht als gehört.

## v1.1.69 — „Für dich“ versteht dich besser
- „Für dich“ reagiert jetzt auch, wenn du einen Song erst später weiterdrückst („genug davon“), und deutet frühes Wegdrücken je nach Song anders.
- Neu in den Einstellungen unter „Dieses Gerät“: „Wetter am Standort“. Ist es an, richtet sich „Für dich“ nach dem Wetter bei dir. Es geht nur der ungefähre Ort an deinen Server, und nur beim Öffnen der App.

## v1.1.68 — Einstellungen aufgeräumt
- Die Einstellungen sind wie am PC in Gruppen sortiert: Profil, Klang, Wiedergabe, Darstellung, Dieses Gerät. Das Land wählst du jetzt aus einer Liste.
- Technisches (Spotify-Cookie, Auto-Download, Konsole, Server, Profile) sehen nur noch Admins.

## v1.1.67 — Voller Klang bei leiser Lautstärke
- Hörst du leise, hebt die App Bass, Höhen, Breite und Raum an, damit Songs nicht flach klingen. Je leiser, desto mehr, laut gehört bleibt alles unverändert. Standardmäßig an. Der Schalter in den Einstellungen gilt für das gerade verbundene Gerät (Kopfhörer, Auto, Lautsprecher) und wird je Gerät gemerkt.

## v1.1.65 — Zuordnung einer Playlist
- Über einer Playlist steht jetzt wie am PC, wie viele Songs sicher eine Quelle haben, z. B. „195 sicher · 5 unsicher · 2 ohne Quelle“. Tipp darauf zeigt die Songs ohne Quelle und die unsicheren, Tipp auf einen Song öffnet „Match von Hand fixen“. Ist alles sicher, verschwindet die Zeile.

## v1.1.62 — Genauere Hörspur
- Die App merkt sich bei jedem Song, wie du reagierst: weiter- oder zurückgedrückt, gespult, pausiert, Lautstärke, Herz, Playlist, Künstlerseite, Songtext, Warteschlange, Zufall und Wiederholen. Daraus lernt „Für dich“, was wirklich passt.

## v1.1.61 — Große Bibliothek ruhiger
- Beim Öffnen der Bibliothek bleibt die ganze Liste stehen, während sie sich im Hintergrund auffrischt. Vorher schrumpfte sie kurz auf 50 Playlists und wuchs dann wieder.

## v1.1.60 — Probleme melden sich selbst
- Die App meldet dem Server, wie lange ein Song bis zum ersten Ton braucht und welche Songs nicht losgingen (mit Grund). Admins sehen das am PC unter „Probleme“.

## v1.1.59 — Herz statt Rückfrage
- Statt der Frage „Behalten?“ am Songende: Ist ein neuer Song zu gut der Hälfte gehört, erscheint im Mini-Player ein pulsierendes Herz. Antippen legt ihn in die Lieblingssongs. Im großen Player pulsiert das Herz neben dem Titel.

## v1.1.58 — Für dich lernt genauer
- „Für dich“ merkt sich jetzt auch, wenn du zurückspulst, vorspulst oder einen Song wiederholst.

## v1.1.57 — Für dich
- Neue Karte „Für dich“ auf der Startseite: plant Song für Song neu. Was du zu Ende hörst, davon kommt mehr; was du früh wegdrückst, davon weniger. Ab und zu probiert sie etwas Neues aus.

## v1.1.56 — Charts, Einfach hören reagiert schneller
- Neue Karte „Charts“ auf der Startseite: was diese Woche auf 1LIVE, 1LIVE DIGGI, SWR3, DASDING und Radio Regenbogen lief.
- Drückst du bei „Einfach hören“ einen Song in den ersten 30 Sekunden weg, wird der Rest sofort neu geplant. Nach zwei weggedrückten Songs in Folge geht es in eine ganz andere Richtung.

## v1.1.55 — House & Dance, Weiterhören
- Neue Karte „House & Dance“ auf der Startseite: neue Songs aus der House- und Dance-Ecke, ab und zu ein bekannter dazwischen.
- „Einfach hören“, „Nur Neues“ und „House & Dance“ machen nach einer Unterbrechung beim selben Song weiter. Hast du länger als 5 Minuten etwas anderes gehört, beginnt der Song von vorn; war er fast zu Ende, kommt gleich der nächste.

## v1.1.54 — Kleinigkeiten
- Kleine Verbesserungen im Hintergrund.

## v1.1.53 — Kleinigkeiten
- Kleine Verbesserungen im Hintergrund.

## v1.1.52 — Kleinigkeiten
- Kleine Verbesserungen im Hintergrund.

## v1.1.51 — Ruhigere Karten, Symbol erzwingen
- Das Play-Zeichen in den Karten auf der Startseite pulsiert nur noch, wenn gerade keine Musik läuft.
- Tippst du in den Einstellungen auf ein App-Logo, setzt die App das Symbol auf dem Home-Bildschirm jetzt immer neu, auch wenn iOS meint, es sei schon richtig.

## v1.1.50 — App-Logo
- Die tanzenden Balken in den Karten auf der Startseite haben jetzt die Farben deines gewählten App-Logos.
- Das Symbol auf dem Home-Bildschirm wechselt zuverlässiger: Klappt der Wechsel nicht sofort, holt die App ihn beim nächsten Öffnen nach. Am PC geänderte Logos übernimmt die App beim Öffnen.

## v1.1.49 — Neue Karten auf der Startseite
- „Keine Ahnung, was du hören sollst?“ und „Nur Neues“ sind jetzt Karten in der Farbe ihrer Cover, mit drei aufgefächerten Covern und einem Griff rechts, dessen Play-Zeichen pulsiert. Spielt der Modus gerade, tanzen dort die Balken aus dem Logo.

## v1.1.48 — Nur Neues
- Neuer Knopf **„Nur Neues“** auf der Startseite unter „Keine Ahnung, was du hören sollst?“: spielt nur Songs, die du noch nie gehört hast, passend zu dem, was du sonst hörst. Lernt mit jedem Song, welche Richtungen dir gefallen.

## v1.1.47 — N auch unten
- Das grüne **N** für neue Songs steht jetzt auch in der Player-Leiste unten vor dem Titel, nicht nur im großen Player.

## v1.1.46 — Neue Songs genauer
- Bei neuen Songs aus „Keine Ahnung, was du hören sollst?“ merkt sich die App jetzt genau, wie du sie hörst: wo du vorspulst, pausierst und weiterschaltest. Ausgewertet wird das später. Zweimal hintereinander übersprungene neue Songs pausieren das Neue nicht mehr.

## v1.1.45 — Grünes N
- Neue Songs aus „Keine Ahnung, was du hören sollst?“ haben im Player jetzt ein grünes **N** direkt vor dem Titel (wie das „E“ bei expliziten Songs), statt „NEU“ neben YouTube.

## v1.1.44 — „Behalten?“ sofort
- Hörst du einen neuen Song aus „Keine Ahnung, was du hören sollst?“ bis zum Ende, fragt die App jetzt direkt danach, ob du ihn behalten willst, statt einige Songs später.

## v1.1.43 — Einfach hören läuft weiter
- Behoben: Nach sehr langem Hören konnte „Keine Ahnung, was du hören sollst?“ keine Songs mehr finden und blieb stehen. Der Server sucht dann weiter, die App fragt nicht mehr ohne Pause nach.

## v1.1.42 — Neu für dich
- **Neu:** Spielt „Keine Ahnung, was du hören sollst?“ einen Song, den du noch nie gehört hast, steht im Player neben „YouTube“ ein grünes **NEU**. Oben steht wie bisher, warum er kommt („neu, ähnlich wie …“). Neue Songs kommen jetzt etwas öfter, etwa jeder vierte.

## v1.1.41 — Aufgeräumt
- Die Karte „Dein Jahr“ zeigt unter der Hörzeit nur noch die Zahl der Songs.

## v1.1.40 — Begrüßung
- Spät abends und nachts heißt es auf der Startseite jetzt „Guten Abend“ statt „Gute Nacht“.

## v1.1.39 — Reihenfolge ändern
- **Neu:** In deinen Playlists oben rechts der Knopf mit den zwei Pfeilen: Songs an den Griffen rechts an eine neue Stelle ziehen. Jede Änderung wird sofort gespeichert, auch bei Spotify. Läuft die Playlist gerade (ohne Shuffle), kommt danach der Song, der jetzt darunter steht. Am PC geht es direkt in der Liste: Song mit der Maus greifen und ziehen.

## v1.1.38 — Übergänge
- **Neu:** In den Einstellungen heißt „Crossfade“ jetzt „Übergang zwischen Songs“: **Lückenlos** (der nächste Song beginnt genau, wenn der alte endet, Stille am Ende und Anfang fällt weg), **Weich überblenden** (2–12 Sekunden) oder **Automix** (blendet so lange, wie der alte Song ausklingt, sonst nach Tempo kürzer oder länger). Die Einstellung gilt je Profil, auch am PC. Wer Crossfade schon an hatte, behält es als „Weich überblenden“.

## v1.1.37 — Kleinigkeiten
- Kleinere Verbesserungen im Hintergrund.

## v1.1.36 — Mehr davon, weniger davon
- **Neu:** Läuft ein Song aus „Entdecken“, „Neues wie …“ oder den Empfehlungen, stehen im Player neben dem Quellen-Symbol zwei kleine Knöpfe: **+** heißt „mehr davon“ (dieser Künstler und diese Richtung kommen öfter in deinen Entdecken-Mixen), **−** heißt „weniger davon“ (der Song kommt nicht wieder und wird übersprungen, nach zweimal auch der Künstler nicht). Nochmal tippen nimmt es zurück. Gilt auch am PC.

## v1.1.35 — Neues entdecken
- **Neu:** Unter den Empfehlungen einer Playlist gibt es den Schalter „Nur Unbekanntes“: Dann stehen dort nur Songs, die du noch nie gehört hast und die in keiner deiner Playlists stehen. Die Einstellung gilt auch in der Weboberfläche und im Programm.
- **Neu auf der Startseite:** „Entdecken“ (30 Songs, die du noch nie gehört hast, jeden Montag neu) vorne bei „Aus deinem Hörverhalten“, und ab Montag „Neues in deinen Richtungen“ mit einem Mix je Musikrichtung, die du hörst.

## v1.1.34 — Dein Jahr
- **Neu:** Ab 1. Dezember steht auf der Startseite eine goldene Karte „Dein Jahr 2026“: wie viele Stunden du gehört hast, wie viele Songs, wen am meisten. Ein Tipp öffnet die Übersicht mit Top-Songs, Top-Künstler*innen und Monat für Monat, ▶ spielt deine Playlist „Dein 2026“. Ganze Konzerte zählen bei der Hörzeit mit, aber nicht als Song.
- **Einfacher:** Der Knopf „Keine Ahnung, was du hören sollst?“ hat keine Unterzeile mehr.

## v1.1.33 — Weitere Fassungen in der Suche
- **Neu:** Suchst du nach einem Song (z. B. „klingande jubel“), steht unter den Songs der Abschnitt „Auf YouTube“ mit weiteren Fassungen: Remixe, Live-Auftritte, Akustik, offizielle Videos, auch von fremden Kanälen. Jede Zeile zeigt Art und Länge und spielt genau dieses Video. Bei einer reinen Künstlersuche erscheint der Abschnitt nicht.

## v1.1.32 — Falsche Fassung mit einem Tipp
- **Neu:** Im Player steht neben „YouTube“ ein kleiner Knopf ⇄: Läuft die falsche Fassung (Studio statt Live, Cover statt Original), spielt ein Tipp sofort die nächstbeste Fassung desselben Songs. Die abgelehnte kommt für diesen Song nie wieder, die neue Wahl bleibt gespeichert. Auch im Song-Menü unter „Mehr“.
- **Neu:** Ist eine Zuordnung unsicher, ist der Knopf orange mit Fragezeichen.

## v1.1.31 — Match fixen, das wirklich fixt
- **Besser:** „Match von Hand fixen“ zeigt oben das Video, das gerade zugeordnet ist, darunter die anderen Treffer mit Kanal, Länge und Art (Song, Video, Live). Mit ▶ hörst du jeden Treffer kurz vor, ins Suchfeld kannst du auch einen YouTube-Link einfügen. Vorher war die Liste bei schon zugeordneten Songs leer.
- **Behoben:** „Match automatisch fixen“ fand oft wieder dasselbe falsche Video. Jetzt merkt sich der Server jedes abgelehnte Video und nimmt es für diesen Song nie wieder. Gibt es keinen anderen Treffer, steht das da und das Fenster zum Fixen von Hand geht auf.

## v1.1.30 — Mitwachsendes Cover
- **Neu:** Tippst du auf eine Playlist, ein Album oder den Mini-Player, wächst das Cover in die neue Seite bzw. in den Player hinein und beim Zurückgehen wieder an seinen Platz (Startseite, Suche, Bibliothek). Mit „Bewegung reduzieren“ in den iPhone-Einstellungen wird stattdessen nur überblendet.

## v1.1.29 — Einfach hören
- **Neu:** Der Knopf „Keine Ahnung, was du hören sollst?“ oben auf der Startseite: Ein Tipp, und es läuft die Musik, die du sonst hörst, passend zur Tageszeit, ab und zu mit etwas Neuem dazwischen. Oben im Player steht, warum ein Song kommt; im Menü gibt es „Mehr davon“, „Weniger davon“ und „Nie um diese Zeit“. Der Knopf erscheint, sobald der Modus auf dem Server freigeschaltet ist.

## v1.1.28 — Update schließt die App, Hörstatistik vollständig
- **Bugfix:** Nach „Installieren“ eines Updates geht die App wieder von selbst zu und die Installation startet sofort. Vorher wartete sie, bis du die App im App-Umschalter weggewischt hast. Die Wiedergabe hält dabei an, die Warteschlange bleibt erhalten.
- **Bugfix:** Songs aus dem Vorpuffer, offline gespeicherte Songs, Songs von Navidrome und Songs nach einer Überblendung zählen jetzt in der Hörstatistik. Vorher fehlten sie dort.

## v1.1.27 — Aufgeräumte Menüs, Logo ohne Kachel
- **Neu:** Song- und Playlist-Menüs sind wie am PC geordnet: oben Einreihen, dann Radio und „Künstler*in/Album anzeigen“ direkt (kein Untermenü „Gehe zu“ mehr), Seltenes unter „Mehr“, Löschen rot ganz unten. „Senden an Profil“ steckt jetzt in „Teilen“.
- **Neu:** Im Playlist-Menü kannst du abonnieren bzw. das Abo beenden.
- **Neu:** Ladebild und Logo-Auswahl zeigen das Logo ohne Hintergrund. Das Symbol auf dem Home-Bildschirm behält seinen Grund (iOS verlangt das).

## v1.1.26 — Neues App-Logo zum Auswählen
- **Neu:** Das App-Symbol ist jetzt ein Equalizer in Regenbogenfarben. Unter Einstellungen → Darstellung → „App-Logo“ wählst du aus 13 Varianten (z.B. Pastell, Grün, Sonnenuntergang). Die Wahl gilt für dein Profil, also auch in der PWA und im Programm am PC. Beim Wechsel zeigt iOS kurz einen Hinweis.

## v1.1.23 — Gerätewechsel
- **Bugfix:** Spielt ein anderes Gerät, leuchtet in den Listen dessen Song grün und wechselt mit. Vorher blieb die Markierung auf dem Song stehen, der zuletzt auf dem iPhone lief.
- **Bugfix:** Holst du die Wiedergabe aufs iPhone, geht es an der richtigen Stelle weiter (vorher fehlten bis zu drei Sekunden), und die Hörstatistik zählt für dieselbe Playlist statt für „Wiedergabe“.

## v1.1.22 — Vorbereitung für Sonderdesigns
- **Intern:** Ein Sonderdesign vom Server kann jetzt mehr mitbringen. Ohne Eintrag auf dem Server bleibt alles wie gewohnt.
- **Intern:** Der Weiter-Knopf im Player hat eine Kennung für die automatischen Tests.

## v1.1.21 — Kapitel in Playlists
- **Neu:** Playlists können in Kapitel unterteilt sein, zum Beispiel nach Jahren. Vor dem ersten Song eines Kapitels steht dann eine Überschrift.
- **Intern:** Ein Sonderdesign vom Server kann eine eigene Begrüßung und eine große Karte oben auf der Startseite mitbringen.

## v1.1.18 — Vorbereitung für besondere Tage
- **Intern:** Die App kann für einen Tag ein Sonderdesign vom Server zeigen. Ohne Eintrag auf dem Server bleibt alles wie gewohnt.

## v1.1.17 — Player passt wieder
- **Bugfix:** Steht im Player oben das andere Gerät, wird das Cover kleiner. Vorher ragte der Player über den Bildschirm und der Zu-Knopf fehlte.

## v1.1.16 — Mehrere Geräte gleichzeitig
- **Bugfix:** Der Player geht wieder auf, auch wenn gerade der PC spielt. Der PC steht dann oben im Player, mit eigenen Knöpfen für Zurück, Pause und Weiter.
- **Neu:** Schalter „Gleichzeitig auf mehreren Geräten“ in der Geräteauswahl. Ist er an, hält ein Song am iPhone den PC nicht mehr an, und die Leiste zeigt deinen eigenen Song. Der Schalter gilt für alle Geräte deines Profils.

## v1.1.15 — Herz im Player
- **Neu:** Im großen Player steht neben dem Songtitel ein Herz. Ein Tipp legt den laufenden Song in deine Liked Songs, ein zweiter nimmt ihn wieder raus. Klappt auch bei lokalen Songs und YouTube-Funden, der Server sucht dafür den passenden Spotify-Song.
- **Neu:** Liked Songs steht wieder ganz oben in der Bibliothek.

## v1.1.14 — Unterbrechungen wie bei anderen Musik-Apps
- **Bugfix:** Nach Anruf, Siri, Kontrollzentrum oder einer anderen App passt die Anzeige wieder zur Wiedergabe, nach kurzen Unterbrechungen spielt die Musik weiter. Kopfhörer raus = Pause.
- **Neu:** Jeder Song kann „Stereo räumlich“ aus dem Kontrollzentrum nutzen.

## v1.1.13 — Geräte reagieren sofort
- **Verbessert:** Befehle von anderen Geräten (Pause, Weiter, Hier abspielen) kommen sofort an statt nach bis zu einer Sekunde. Die App fragt den Server dafür nur noch alle 12 Sekunden statt jede Sekunde, das schont den Akku.
- **Bugfix:** Kein dunkler Streifen mehr oben im Titelbild der Künstlerseite.

## v1.1.12 — Titelbild bis ganz oben
- **Bugfix:** Das Titelbild auf Künstlerseiten reicht jetzt bis unter die Statusleiste, oben bleibt kein farbiger Streifen mehr.

## v1.1.11 — Künstlerseiten wie bei Spotify
- **Neu:** Künstlerseiten mit großem Titelbild, monatlichen Hörer*innen, Beliebt, Veröffentlichungen, „Fans mögen auch“ und „Über“.
- **Neu:** Alben zeigen Art, Jahr und Dauer oben und das genaue Erscheinungsdatum mit Copyright unter den Songs.
- **Neu:** Nach einer Pause bleibt die App eine Weile erreichbar. „Auf iPhone abspielen“ vom PC kommt so auch bei gesperrtem iPhone an. Einstellbar unter Gerät (Sync), Standard 30 Minuten.
- **Neu:** Geräte lassen sich in der Geräteliste umbenennen (nach links wischen). Der Name gilt überall.
- **Verbessert:** Schläft ein Gerät, steht das in der Liste. Der Befehl wartet 2 Minuten, bis du Discover dort öffnest.

## v1.1.10 — Ruhigere Oberfläche
- **Verbessert:** Bibliotheks-Reiter, Songtexte und Hinweise ohne Emojis, schlicht wie der Rest der App.
- **Verbessert (Server):** Die Startseite erscheint sofort, auch nach längerer Pause. Neue Inhalte lädt der Server im Hintergrund.
- **Bugfix (Server):** Songs, die nur mit Namen in einer Playlist landeten, bekommen ihr Cover und Album nachgetragen.

## v1.1.9 — Künstler und Alben als echte Seiten
- **Verbessert:** „Gehe zu Künstler/Album“ öffnet eine richtige Seite im aktuellen Tab. Die Tab-Leiste bleibt sichtbar, Zurück führt zur vorigen Seite. Aus dem großen Player heraus schließt der sich vorher.
- **Verbessert:** Der Knopf für neue Empfehlungen steht genau über den Plus-Knöpfen.

## v1.1.8 — Cover, die zuverlässig laden
- **Bugfix:** Cover in Listen bleiben nicht mehr leer, wenn Spotifys Bildserver kurz hängt. Jedes Bild bekommt drei Versuche mit 10 s Zeitlimit statt eines Versuchs mit 60 s.
- **Verbessert (Server):** „Zuletzt“ zeigt wieder Künstlerbilder, die Lieblingssongs sind wieder gefüllt.
- **Verbessert (Server):** Die Suche stellt exakte Treffer nach oben und Karaoke- oder Tribute-Fassungen nach unten. Fehlt das Original bei Spotify, kommt es von YouTube Music.

## v1.1.7 — Immer nur ein Gerät spielt
- **Bugfix:** Startet ein Song am iPhone, stoppt der PC, und umgekehrt.
- **Verbessert:** Play am iPhone setzt die Wiedergabe hier fort, wenn das andere Gerät steht.
- **Verbessert:** Die Suche liefert die vollen Listen von Spotify und zeigt wieder Künstler.
- **Verbessert:** Songs, die Spotify ausblendet, stehen oben, wenn sie auf dem Server liegen.

## v1.1.6 — Menüs, die überall hinführen
- **Bugfix:** „Gehe zu Künstler“ und „Gehe zu Album“ gehen jetzt auch bei lokalen Songs und YouTube-Funden auf.
- **Bugfix:** „Auf dem PC weiterspielen“ kommt zuverlässig an und steigt an der richtigen Stelle ein.
- **Bugfix:** Hörbücher zeigen den richtigen Titel und einen Hinweis statt einer leeren Seite.
- **Bugfix:** Die Begrüßung folgt deiner Uhrzeit.
- **Neu:** Songs in Warteschlange und Verlauf haben dasselbe Menü wie überall sonst.
- **Neu:** Mosaik-Cover für Statistik-Playlists, Platzhalter statt leerer Cover.
- **Verbessert:** Federnde Animationen, Symbolwechsel und weiche Übergänge beim Laden.
- **Verbessert:** Deezer ist entfernt, Downloads laufen über YouTube.

## v1.1.4 — Ehrlicher Player
- **Bugfix:** Spielt ein Song nicht, zeigt der Hauptknopf nicht mehr Pause.
- **Verbessert:** Solange kein Ton kommt, zeigen die Knöpfe Laden.

## v1.1.3 — Modus-Knöpfe zwischen Geräten
- **Bugfix:** Spielt ein anderes Gerät, gelten Shuffle und Wiederholen dort.
- **Bugfix:** Per Fernbedienung gesetzte Modi bleiben nach einem Neustart erhalten.

## v1.1.2 — Songs starten sofort
- **Verbessert:** Neue YouTube-Songs starten über HLS statt über die Rohdatei, die iOS sekundenlang abtastet. Die doppelte Songlänge fällt damit weg.
- **Verbessert:** Der Player wartet nicht mehr auf Vorrat, bevor er losspielt.
- **Verbessert:** Shuffle und Wiederholen zeigen ihren Zustand mit Punkt, getöntem Glas, Hinweis und Haptik.

## v1.1.0 — Flüssiger und näher an Spotify
- **Neu:** Gebaut für iOS 27, läuft weiter ab iOS 26.
- **Neu:** Künstler-Streifen über der Tastatur in der Suche.
- **Verbessert:** Cover werden im Hintergrund vorbereitet, Listen scrollen deutlich flüssiger.
- **Verbessert:** Zeilen reagieren beim Antippen, Platzhalter ersetzen den Lade-Kreisel, Ladefehler bieten einen neuen Versuch.
- **Bugfix:** Zurück zu einer Playlist behält Liste und Scrollstand.
- **Bugfix:** Shuffle bleibt an, wenn ein Song oder Play angetippt wird.
- **Bugfix:** Abgerissene Sender verbinden sich neu, Songnummern ab 100 brechen nicht mehr um.

## v2.36 — Profilfarbe wählbar (wie auf der Webseite)
- **Neu:** In den Einstellungen unter „Profil" lässt sich jetzt die Profilfarbe wählen (Hellblau/Orange/Rot/Gelb) — dieselben Farben wie in der Web-App, gespeichert auf dem Server.
- **Verbessert:** Das Account-Avatar nutzt jetzt überall die Profilfarbe als Verlauf (vorher fest goldfarben), inklusive Profilauswahl und Konto-Menü — passend zur Web-Oberfläche.

## v2.35 — Echte Umlaute in der Oberfläche
- Vereinzelte Behelfsschreibweisen (ae/oe/ue/ss) in UI-Texten durch echte Umlaute ersetzt (z.B. „Ungültige", „hinzufügen", „nächste", „Lautstärke", „Läuft zusätzlich", „zulässt … nötig"). Rein kosmetisch, keine Funktionsänderung.

## v2.34 — Update-Dialog nur noch in Discover selbst
- **Bugfix:** Der Installations-Dialog konnte über einer anderen App (z.B. TikTok) aufpoppen, weil der Versions-Check asynchron ist und erst zurückkam, als Discover schon im Hintergrund war. Jetzt erscheint er nur, wenn Discover gerade die aktive App im Vordergrund ist — sonst wird beim nächsten echten Öffnen erneut angeboten.

## v2.33 — Apple-Watch-App wieder entfernt
- Die Watch-App ist vorerst raus: Der Signier-Dienst (Signulous) unterstützt offiziell nur iOS/tvOS, keine Apple Watch — eine eingebettete Watch-App lässt sich darüber nicht aufs Gerät bringen und blockierte sogar die normale Installation der iPhone-App. Der iPhone-Teil ist unverändert und läuft wie gewohnt.

## v2.32 — Watch-App-Installation repariert (Info.plist)
- **Bugfix:** Die eingebettete Watch-App hatte durch die Projekt-Generierung eine unvollständige Info.plist (ohne `WKApplication`/`WKCompanionAppBundleIdentifier`) — dadurch lehnte iOS die ganze Installation ab (App-Updates ab v2.29 kamen nicht durch). Jetzt korrekt gesetzt.

## v2.31 — Update: nur noch ein Dialog (Apples Installations-Dialog)
- **Verbessert:** Der eigene „Neue Version verfügbar?"-Dialog ist weg. Bei einem neuen Build öffnet die App jetzt direkt Apples Installations-Dialog — ein Schritt statt zwei. Pro Version wird das automatisch nur einmal angeboten (manuell jederzeit über die Konsole → APP-VERSION).

## v2.30 — Update-Installation: keine Endlosschleife mehr
- **Bugfix:** Nach „Installieren" hielt sich die App nicht zurück und fragte beim Zurückkehren aus dem Apple-Installations-Dialog sofort wieder „Neue Version verfügbar?". Ein erneutes Tippen brach den laufenden Download ab → die Installation kam nie durch. Jetzt verstummt die Abfrage, sobald die Installation gestartet ist.

## v2.29 — Apple-Watch-App (Fernbedienung + Queue + Playlists)
- **Neu:** Eine Apple-Watch-App als Fernbedienung fürs iPhone — gespiegelt über WatchConnectivity (kein LTE/Netz auf der Watch nötig).
  - **Now Playing:** Cover, Titel/Künstler, Fortschritt, Play/Pause, Vor/Zurück, Shuffle & Repeat.
  - **Warteschlange:** „Als Nächstes" ansehen und antippen, um direkt dorthin zu springen.
  - **Playlists:** deine Bibliothek durchblättern und mit einem Tipp auf der Watch starten.
- Steuert die Wiedergabe auf dem iPhone (das iPhone bleibt die Tonquelle/Lockscreen-Audio).

## v2.28 — Liquid Glass voll ausgereizt (iOS 26)
- **Neu:** Mindest-iOS auf 26 angehoben → die App nutzt jetzt das echte Liquid-Glass-System von iOS 26 statt einer Material-Nachbildung.
- **Verbessert:** Die Icon-Gruppe oben im Player (Sleep-Timer, Ambient, Geräte, „…") liegt jetzt in einem `GlassEffectContainer` und verschmilzt flüssig zu einer Glas-Fläche, statt als einzelne Blasen zu schweben.
- **Verbessert:** Bei aktivem Liquid Glass bekommt auch die untere Tab-Leiste das native durchscheinende Glas-Design (vorher immer schwarz). Über den Schalter „Liquid Glass" in den Einstellungen abschaltbar.

## v2.27 — Update-Prompt auch beim Entsperren + nicht mehr nervig
- **Verbessert:** Die App prueft jetzt nicht nur beim Start auf neue Versionen, sondern bei **jedem Entsperren** (Zurueck-in-den-Vordergrund) — ein neues Update wird also fast sofort angeboten.
- **Verbessert:** Tippst du beim Prompt auf „Spaeter", fragt die App beim **naechsten Entsperren nochmal**. Lehnst du **zweimal** ab, gibt sie fuer **diese** Version Ruhe — erst ab der **naechsten neuen** Version fragt sie wieder.

## v2.26 — In-App-Updates + Rollback ueber eigenen Signier-Server
- **Neu:** Beim Start prueft die App, ob eine neuere signierte Version bereitsteht, und fragt „Neue Version verfuegbar — installieren?". Ein Tipp installiert sie per OTA ueber deinen eigenen Server (kein App Store, kein Dashboard).
- **Neu:** In der Konsole unter „APP-VERSION" siehst du die installierte Version, kannst aktualisieren und auf eine der letzten 5 Versionen **zurueckspringen** (Rollback). Daten bleiben (gleiche Bundle-ID).

## v2.25 — Doppelte Dauer endgueltig behoben (zweite Stelle)
- **Bugfix-Nachzug:** In v2.24 sprang die Dauer trotzdem zurueck auf doppelt, weil eine zweite Funktion (`syncDuration`, laeuft alle 0,5s) den korrigierten Wert wieder ueberschrieb. Jetzt respektiert auch sie die bekannte Track-Laenge -> Leiste bleibt korrekt, Vorspulen funktioniert.

## v2.24 — Doppelte Songdauer / kaputtes Vorspulen behoben
- **Bugfix:** Bei manchen Songs zeigte die Leiste die doppelte Laenge (z.B. 6:20 statt 3:10) und Vorspulen blieb haengen. Ursache: Apples Media-Stack verzaehlt sich bei Audiodateien mit eingebettetem Cover-Bild und meldet die doppelte Dauer. Die App nimmt jetzt die bekannte Track-Laenge, wenn der Player offensichtlich daneben liegt -> korrekte Leiste + Seeking. (Server/Datei waren immer korrekt.)

## v2.23 — Wiedergabe haengt nicht mehr bei unspielbaren Songs
- **Bugfix:** Wenn ein Song auch nach dem automatischen Neuversuch nicht abspielbar ist (toter Match, unspielbares Format), springt die App jetzt automatisch zum naechsten Song — vorher blieb der Player haengen ("wackelte" und tat nichts).
- Greift zusammen mit dem Server-Fix (aktuelles yt-dlp -> echte Audiospur statt 360p-Video), der die eigentliche Ursache behebt.

## v2.22 — Robustheit: Song ohne Stream haengt nicht mehr
- **Bugfix:** Bekommt ein einzelner Song keine Stream-URL (Server-Schluckauf, kaputter YT-Match), springt der Player nach ~1s automatisch zum naechsten Song statt einzufrieren. Bei zu vielen Fehlern in Folge (Server komplett down) pausiert er sauber statt endlos zu skippen.
- **Brown/Dark Noise minimal leiser** — Pegel an die (server-normalisierten) Ambient-Sounds angeglichen.

## v2.21 — Mehrfachauswahl: Songs zusammen zur Playlist
- In **Suche, Playlist und Empfehlungen** oben rechts den Auswahl-Button (Haken-Symbol) antippen → Songs ankreuzen → unten **„Zu Playlist hinzufuegen (N)"**.
- Funktioniert auch fuer **lokale Navidrome-Songs** (werden beim Hinzufuegen zu Spotify-Treffern aufgeloest, sonst lokal eingefuegt).
- Langer Druck loest die Auswahl NICHT aus — nur der Button.

## v2.20 — Konsole-Feinschliff + 2 Bugfixes
- **Bugfix:** Lokalen (Navidrome-)Song zu einer Playlist hinzufuegen ging schief → wird jetzt automatisch zum passenden Spotify-Track aufgeloest und hinzugefuegt.
- **Bugfix:** Server-Logs blieben leer (das Sekunden-Sync-Polling flutete das Log-Fenster) → jetzt 2000 Zeilen Tiefe, Aktivitaet ist wieder sichtbar.
- **HW-Monitor live:** Ressourcen aktualisieren sich laufend (CPU/RAM in Echtzeit).
- **Speicher:** zeigt jetzt auch externe Platten unter /mnt (sofern in den Container gemountet).
- **Profil zum Admin befoerdern** (Krone) — fehlte komplett.
- **Verlauf erklaert sich:** gruene Eintraege zeigen „✓ Wieder alle Dienste erreichbar".
- **Benachrichtigungen pro Dienst waehlbar** (Spotify/Deezer/Navidrome/YouTube) + Meldung, wenn der **ganze Server wieder online** ist.

## v2.19 — Profile verwalten
- Konsole: Profile **auflisten, anlegen und loeschen** direkt aus der App (Admin).

## v2.18 — Server steuern aus der Konsole
- **Smart-Cache (Auto-Download)** direkt einstellbar: an/aus + Schwellen (ab X Sekunden gehoert / ODER X-mal abgespielt).
- **Server-Konfiguration** als Info-Anzeige (Navidrome/Deemix/Spotify-User + ob Passwort/Webhook gesetzt sind).

## v2.17 — Benachrichtigung bei Server-Problemen
- Die App meldet sich per **lokaler Mitteilung**, wenn ein Dienst ausfaellt (Spotify/Deezer/Navidrome/YouTube) — im Vordergrund sofort, im Hintergrund wann iOS es zulaesst (kein Push-Server noetig).
- Schalter in der Konsole („Benachrichtigungen") zum An-/Abschalten.

## v2.16 — Konsole: Speicher, Notfall, Logs teilen
- **Speicherplatz** mit Balken + Warnfarbe (orange ab 75%, rot ab 90%).
- **Notfall: alle Dienste neustarten** auf einen Knopf (inkl. Discover, mit „wieder online"-Bestaetigung).
- **Server-Logs teilen/exportieren** (Teilen-Symbol in der Log-Ansicht) — fuer wenn du sie mir schicken willst.

## v2.15 — Konsole 2.0
- **Server-Logs in Klartext** — die Konsole zeigt jetzt, was der Server tut, verstaendlich aufbereitet + farbcodiert (gruen ok / orange Warnung / rot Fehler). Debuggen ohne SSH.
- **Alle Playlists synchronisieren** auf Knopfdruck (statt auf den Nacht-Sync zu warten).
- **Statistik**: Abos, Radios, Navidrome-Songs, gecachte Playlists/Empfehlungen.
- **Ressourcen**: CPU/RAM der Kern-Container.
- **Login-Daten-Alter**: zeigt wie alt Spotify-/Deezer-/YouTube-Cookies sind (alt = Vorbote von Aussetzern).
- **Einzelne Caches gezielt leeren** (Playlists / Home / Empfehlungen) statt alles.

## v2.14 — Such-Tastatur + Bibliothek-Refresh
- Suche: Tastatur verschwindet beim Antippen eines Songs (auch bei „letzte Suche" / Genre-Kachel) und beim Scrollen durch die Ergebnisse.
- Bibliothek: Pull-to-Refresh (frische Playlists + Radios runterziehen).

## v2.13 — Pull-to-Refresh + mehr Feedback
- Playlists/Alben: nach unten ziehen laedt frisch von Spotify (umgeht den Cache → stale/Phantom-Eintraege verschwinden) + neue Empfehlungen.
- Mehr sichtbare Rueckmeldung: „Gesendet an X", Empfehlung hinzufuegen / zur Warteschlange melden jetzt Erfolg/Fehler.

## v2.12 — Entfernen-Feedback + Recs neu
- Song aus Playlist entfernen meldet jetzt klar Erfolg/Fehler (globaler Toast) statt stumm.
- Nach erfolgreichem Entfernen werden die Playlist-Empfehlungen neu geladen
  (Server-Empfehlungs-Cache wird bei Add/Remove invalidiert).

## v2.11 — „Gehe zu"-Menue
- Song-Menue: „Künstler anzeigen" + „Album anzeigen" sind jetzt im Untermenue „Gehe zu" gebuendelt (wie „Teilen") → Künstler / Album.

## v2.10 — Kein stilles Scheitern mehr
- Globales Toast-System: Aktionen (Radio erstellen/loeschen/als Playlist speichern, Album/Playlist speichern, synchronisieren, kopieren, Cache-Reset) melden jetzt **Erfolg ODER Fehler** — statt bei einem Problem einfach nichts zu tun.
- Song-Radio auf einem lokalen/YouTube-Treffer sagt jetzt klar „konnte nicht erstellt werden" (Radio braucht einen Spotify-Song).

## v2.9 — Parity mit der Webseite
- Song-Menue: „Auf Spotify oeffnen" + „Falsch gespielt – Cache zuruecksetzen"; bei lokalen Songs jetzt „Kuenstler + Name kopieren" statt der (sinnlosen) Spotify-/YouTube-Links.
- Radio-Menue: Radio loeschen (auch per Langdruck in der Bibliothek) + „Als Spotify-Playlist speichern".
- Navidrome-Album: „Als Playlist speichern" (Reihenfolge bleibt).
- Playlist-Menue: „Link kopieren", „Auf Spotify oeffnen", „Jetzt synchronisieren".
- Suche: Genre-Kacheln (Stoebern) auf der Startseite — Pop, Hip-Hop, Dance, Rock, Latin, R&B.

## v2.8 — Lokale Suche (Navidrome)
- Suche: neue „Lokal"-Pille + Navidrome-Treffer — Songs („Auf dem Server") und Alben („Alben auf dem Server"), in „Alle" und unter „Lokal".
- Lokale Songs streamen direkt aus der Bibliothek (Quellen-Badge im Player zeigt „Bibliothek"); Navidrome-Alben oeffnen sich mit erhaltener Reihenfolge.

## v2.7 — Radios sichtbar + Wiedergabe herholen
- Song-Radios tauchten nicht in der Bibliothek auf (die App lud `/api/radio-playlists` nie) → Filterpille „📻 Radios" blieb leer. Werden jetzt geladen und angezeigt.
- Neu erstelltes Song-Radio erscheint sofort in der Liste und startet mit Namen im Player.
- Remote/Connect: Wiedergabe laesst sich jetzt **aufs eigene Geraet holen** (im Geraete-Picker das eigene Geraet antippen). Vorher ging nur Wegschieben — die Wiedergabe blieb am PC.

## v2.6 — Song-Radio repariert
- „Song-Radio starten" tat in der App nichts: die erzeugte Radio-Playlist (radio-name:/radio-id:/radio:) wurde am falschen Endpoint geladen. Wird jetzt korrekt aufgeloest — Radio aus einem Song (und das Oeffnen gespeicherter Radios) funktioniert.

## v2.5 — Debug-Konsole
- Konsole (Account → Konsole) → neue Sektion „Debug/Wartung": Discover-Server (und andere Dienste wie deemix/navidrome/jellyfin) neustarten + Caches leeren — falls mal was haengt
- Beim Discover-Neustart wartet die App, bis der Server wieder antwortet, und meldet „läuft wieder ✓"

## v2.4 — Einheitliches Playlist-Menue
- Langer Druck auf eine Playlist in der Bibliothek zeigt jetzt dasselbe Menue wie das „…" in der Playlist (Alle herunterladen, Playlist-Radio, kopieren, löschen)

## v2.3 — Songs umbenennen
- YouTube-Songs (auch in importierten Playlists) lassen sich umbenennen: Song-Menue → „Umbenennen" → Titel/Interpret aendern
- Funktioniert ueber beide Wege gleich — langer Druck UND das „…"-Menue nutzen dasselbe Menue

## v2.2 — Quellen-Badge zeigt die echte Quelle
- Das Badge zeigt jetzt, woher gerade gespielt wird: „Gespeichert" (gruen) wenn der Song aus der lokalen Server-Datei laeuft, „YouTube" nur noch beim echten Live-Stream

## v2.1 — YouTube-Wiedergabe robuster
- YT-Songs blieben morgens bei 0:00 haengen (abgelaufene Stream-URL) -> die App holt jetzt automatisch eine frische URL und spielt weiter
- Play musste manchmal 2x gedrueckt werden -> Wiedergabe startet jetzt zuverlaessig beim ersten Druck

## v2.0 — Playlist-Link-Import
- Playlist-Link in die Suche einfuegen + Enter -> wird importiert: Spotify-Playlist folgt deiner Bibliothek, YouTube/YT-Music-Playlist wird als eigene lokale Playlist abgelegt (Name = Quell-Playlist). Funktioniert auch fuer grosse Playlists.
- Einzelne YouTube-Songs landen weiterhin in „YouTube-Funde"

## v1.8 — Spotify-Link in der Suche
- Spotify-Link (Track / Playlist / Album / Künstler) in die Suche einfuegen -> Track spielt direkt, der Rest oeffnet sich in der jeweiligen Ansicht (genau wie der YouTube-Link-Import)

## v1.9 — Playlists loeschen
- Playlists koennen jetzt geloescht werden: Playlist-Ansicht → ⋯-Menue → „Playlist loeschen" (mit Rueckfrage). Wie auf Webseite/PWA. Laeuft serverseitig ueber spclient, am gedrosselten Spotify-Web-API vorbei.

## v1.7 — Ein Player statt zwei (Connect)
- Wenn auf einem anderen Geraet gespielt wird, zeigt jetzt EIN Mini-Player das aktive Geraet — kein zweiter Banner mehr obendrauf
- Connect-Symbol im Mini-Player -> Geraet wechseln (wie Spotify Connect); Play/Pause steuert das aktive Geraet
- Antippen im Remote-Modus oeffnet direkt die Geraete-Auswahl

## v1.6 — Glass-Feinschliff im Player
- Player-Kopf-Icons (Schliessen / Sleep-Timer / Geraet / Menue) jetzt als Glas-Kreise — konsistent zur Playlist-Ansicht (Back/Glocke)

## v1.5 — iOS-26-Look ab Werk
- Liquid Glass ist jetzt standardmaessig AN (auf iOS 26) — die App sieht ab Werk nach iOS 26 aus (per Einstellung abschaltbar)
- Such- + Filterfelder (Suche, Bibliothek, Radio) durchgaengig im Glass-Look mit adaptivem Text
- Auf iOS < 26 weiterhin solide Optik (kein Unterschied)

## v1.4 — Alle Playlists + Liquid-Glass-Pass
- Bibliothek laedt jetzt ALLE Playlists (paginiert + inkrementell) — brach vorher nach ~50 ab und lud beim Runterscrollen nicht nach
- Schnelleres Gefuehl: Seite 1 erscheint sofort, der Rest fuellt sich im Hintergrund
- Liquid Glass (iOS 26, optional per Einstellung) auf mehr Flaechen: Bibliotheks-Suche + Radio-Suche

## v1.3 — Suche & Player-Politur
- Suche: YouTube-Funde mit rotem "YT"-Badge gekennzeichnet
- Suche: Pfeil zum Einklappen der Tastatur (wie in der PWA)
- Suche: "Letzte Suchanfragen" jetzt mit Cover + Titel + Typ (wie auf der Webseite)
- Player: "Songtext"-Button symmetrisch zur Mitte ausgerichtet (passend zu AirPlay + Warteschlange)
- Mini-Player: beim Buffern zeigt er jetzt an, ob der Song von YouTube oder aus der Bibliothek laedt

## v1.2 — Radiosender hinzufuegen + EQ-Ruckler-Fix
- Radio: + oben rechts -> Sender suchen & zu den Favoriten hinzufuegen (ging vorher gar nicht)
- Fix: kurzer Ruckler/komischer Klang beim Songwechsel bei aktivem EQ — der Audio-Mix wird jetzt VOR dem Start gesetzt statt mitten rein

## v1.1 — Wiedergabe-Geraet wechseln + Playlist-Cleanup
- Wiedergabe-Geraet wechseln (Connect-Style): im Player aufs Lautsprecher-Symbol tippen -> ein anderes Geraet uebernimmt Song + Warteschlange an der aktuellen Position
- Songs aus Playlists entfernen — im Song-Menue, fuer eigene Spotify-Playlists + YouTube-Funde
- Playback-Fix: nicht-heruntergeladene Songs blieben in der App bei 0:00 haengen (WebM/Opus) -> Server liefert jetzt AAC/m4a

## v1.0 — Audit & Stabilisierung
- Fluessigeres Scrollen: Cover werden zwischengespeichert (kein Neu-Laden)
- Fix: Lockscreen-Cover laedt jetzt auch bei relativen Bild-URLs
- Sync schont Akku/Server (langsamer pollen wenn nichts laeuft)
- Admin-Konsole (Account → Konsole): Status der Dienste, Spotify-Cookie erneuern, Verlauf
- Sicherheits-Audit Backend: Pfad-Traversal-Schutz + Request-Limit
- Sync: Befehle ~1s statt ~5s, Play/Pause zurueck an Remote
- Geraete-Name selbst setzbar (Einstellungen → Geraet)
- Empfangene Songs werden als Toast angezeigt
- Songs an andere Nutzer senden (erreicht auch PWA)
- Synced/Karaoke-Lyrics, Playlist kopieren, Zu Playlist hinzufuegen
- Podcast-Downloads (richtige Endung + Fortschritt)
- Aufgeraeumt: alter WebView-Code entfernt; App nur Hochformat
