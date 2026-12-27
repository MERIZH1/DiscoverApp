"""Kuenstlicher Discover-Server fuer die Simulator-Tests. Alle Daten sind erfunden."""
import functools, json, math, os, re, struct, time, zlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, unquote, urlparse

PORT = 8765
FIXTURE = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "fixture.m4a"), "rb").read()
VIDEO = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "fixture.mp4"), "rb").read()
BASE = f"http://127.0.0.1:{PORT}"
LIKED = set()   # Herz im Player: gelikte Songs
REMOTE = {}     # Test „anderes Gerät spielt“: Stand, den /api/sync/wait meldet
SPECIAL = {}    # Test Sonderdesign: was /api/special meldet
ANHANG = {}     # Test Sonderdesign: Anhang der Playlist (Nachricht, Video)
LIVE = {"an": False, "songs": [], "comm": 0}    # Test Live-Set (Auto-DJ): Songs als [Nummer, Anfang, Ende], verschickte Sekunden
LIVE_MP3 = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "live.mp3"), "rb").read()      # 3 s, 256 kbit/s, feste Rahmen
LIVE_GANZ = 10800 * 32000
ZAEHLER = {}    # Test „sparsam im Hintergrund“: Aufrufe je Weg
REIHENFOLGE = {}  # Test Ziehen und Ablegen: Playlist-URI -> Song-Nummern in der aktuellen Reihenfolge


def live_folge(ab):
    """Songs des Live-Sets ab Nummer „ab“ in der Liste, wie sie der Server schickt."""
    return [{"uri": f"ytlive:dj-set-test:{a}:{b}", "name": f"Set-Song {n}", "artist": f"Kuenstler {n}", "image": f"/cover/{n}.png",
             "duration_ms": (b - a) * 1000, "lauf": {"grund": "DJ-Set"}} for n, a, b in LIVE["songs"][ab:]]


def live_antwort(ab, **mehr):
    t = live_folge(ab)
    return {"ok": True, "sitzung": "dj-set-test", "live": True, "aktuell": t[0], "tracks": t[1:], "ersetzen": True, **mehr}


def special_look():
    """Aussehen fürs Sonderdesign im Test: ci/special.json, sonst neutrale Sterne."""
    p = os.path.join(os.path.dirname(os.path.abspath(__file__)), "special.json")
    if os.path.exists(p):
        with open(p, encoding="utf-8") as f:
            return json.load(f)
    return {"symbol": "star.fill", "colors": ["#ffd60a", "#ffffff", "#ffe680"], "accent": "#ffd60a",
            "count": 14, "burst": "star.fill", "rain": True}


@functools.lru_cache(maxsize=None)
def png(seed):
    size = 300
    r, g, b = (seed * 53) % 200 + 40, (seed * 97) % 200 + 40, (seed * 151) % 200 + 40
    rows = b"".join(
        b"\0" + bytes(c for x in range(size) for c in (r, (g + y // 3) % 256, (b + x // 3) % 256))
        for y in range(size))

    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(rows, 1)) + chunk(b"IEND", b""))


def wav(secs=180, rate=8000):
    data = b"\0\0" * (secs * rate)
    return (b"RIFF" + struct.pack("<I", 36 + len(data)) + b"WAVEfmt "
            + struct.pack("<IHHIIHH", 16, 1, 1, rate, rate * 2, 2, 16)
            + b"data" + struct.pack("<I", len(data)) + data)


def lauter_ton(secs=30, rate=44100):
    """Stereo, abwechselnd leise und voll ausgesteuert: Der Begrenzer (Pegel.swift) muss eingreifen."""
    sek = b"".join(struct.pack("<hh", *[int((32000 if i > rate // 2 else 6000) * math.sin(i * f)) for f in (0.03, 0.05)])
                   for i in range(rate))
    data = sek * secs
    return (b"RIFF" + struct.pack("<I", 36 + len(data)) + b"WAVEfmt "
            + struct.pack("<IHHIIHH", 16, 1, 2, rate, rate * 4, 4, 16)
            + b"data" + struct.pack("<I", len(data)) + data)


AUDIO = wav()
LAUT = lauter_ton()


def hls():
    """Playlist fuer ci/fixture.m4a (Sinuston), aufgebaut wie Discovers /api/yt/hls."""
    d = FIXTURE
    pos = init = 0
    while True:
        size, kind = struct.unpack(">I4s", d[pos:pos + 8])
        if kind == b"moov":
            init = pos + size
        if kind == b"sidx":
            break
        pos += size
    ts = struct.unpack(">I", d[pos + 16:pos + 20])[0]
    if d[pos + 8] == 0:
        first = struct.unpack(">I", d[pos + 24:pos + 28])[0]
        table = pos + 28
    else:
        first = struct.unpack(">Q", d[pos + 28:pos + 36])[0]
        table = pos + 36
    count = struct.unpack(">H", d[table + 2:table + 4])[0]
    off = pos + size + first
    lines = ["#EXTM3U", "#EXT-X-VERSION:7", "#EXT-X-TARGETDURATION:11", "#EXT-X-MEDIA-SEQUENCE:0",
             "#EXT-X-PLAYLIST-TYPE:VOD", "#EXT-X-INDEPENDENT-SEGMENTS", f'#EXT-X-MAP:URI="/seg",BYTERANGE="{init}@0"']
    for i in range(count):
        ref, dur, _ = struct.unpack(">III", d[table + 4 + i * 12:table + 16 + i * 12])
        lines += [f"#EXTINF:{dur / ts:.5f},", f"#EXT-X-BYTERANGE:{ref & 0x7fffffff}@{off}", "/seg"]
        off += ref & 0x7fffffff
    return "\n".join(lines + ["#EXT-X-ENDLIST", ""]).encode()


def track(i):
    return {"uri": f"spotify:track:test{i}", "name": f"Song {i}", "artist": f"Kuenstler {i % 9 + 1}",
            "artists": [{"name": f"Kuenstler {i % 9 + 1}", "uri": f"spotify:artist:test{i % 9 + 1}"}],
            "album": f"Album {i % 20 + 1}", "image": f"/cover/{i % 40 + 1}.png", "duration_ms": 180000,
            "downloaded": True, "navidromeId": f"test{i}"}


def playlist(i):
    return {"uri": f"spotify:playlist:test{i}", "name": f"Playlist {i}", "image": f"/cover/{i % 40 + 1}.png"}


def item(i):
    return dict(playlist(i), sub=f"Beschreibung {i}", type="playlist")


def stations():
    return [{"id": f"s{i}", "name": f"Sender {i}", "url": BASE + "/audio.wav",
             "favicon": f"/cover/{i}.png", "country": "Testland"} for i in range(1, 9)]


PING = {"aus": False}


def route(path, q):
    if path == "/api/ping":
        return {"ok": True}
    if path == "/api/profiles":
        return {"profiles": [{"id": "test", "name": "Test", "color": "#1db954", "country": "DE", "is_admin": True}]}
    if path == "/api/playlists":
        off, lim = int(q.get("offset", ["0"])[0]), int(q.get("limit", ["50"])[0])
        alle = [{"uri": "spotify:collection:tracks", "name": "Liked Songs", "image": "/cover/7.png"}] +                [playlist(i) for i in range(1, 301)]
        items = alle[off:off + lim]
        more = off + lim < len(alle)
        return {"items": items, "next_offset": off + lim if more else None, "has_more": more}
    if path == "/api/home":
        return {"greeting": "Guten Abend", "user_name": "Maximilian", "country": "DE",
                "quick": [item(i) for i in range(1, 7)],
                "sections": [{"title": f"Rubrik {s}", "subtitle": None, "uri": None,
                              "items": [item(s * 20 + i) for i in range(12)]} for s in range(1, 7)]}
    if path.startswith("/api/album/"):
        return {"name": "Album", "tracks": [track(i) for i in range(1, 13)], "release_date": "2013-09-16",
                "release_precision": "DAY", "year": "2013", "album_type": "album",
                "artists": [{"name": "Kuenstler 2", "uri": "spotify:artist:test2"}],
                "copyright": ["(C) 2013 Testlabel", "(P) 2013 Testlabel"]}
    if path.startswith("/api/playlist/") and "probe" in path:
        # Playlist mit Kapiteln (Feld „section“)
        d = {"name": "Sonderkarte",
             "tracks": [dict(track(i), section=f"Kapitel {(i - 1) // 4 + 1}") for i in range(1, 13)]}
        if ANHANG:
            d["anhang"] = ANHANG
        return d
    if path.startswith("/api/playlist/"):
        uri = unquote(path[len("/api/playlist/"):])
        return {"name": "Playlist", "tracks": [track(i) for i in REIHENFOLGE.get(uri, range(1, 101))]}
    if path == "/api/search/youtube":
        if not q.get("q", [""])[0].startswith("Cover"):
            return {"zeigen": False, "tracks": []}
        def video(n, name, voll):
            return {"uri": f"yt:testvideo{n:02d}", "videoId": f"testvideo{n:02d}", "name": name, "artist": "Kuenstler 9", "album": "",
                    "image": f"/cover/{n}.png", "duration_ms": 181000, "art": "Live", "voll": voll}
        return {"zeigen": True, "direkt": True, "tracks": [video(1, "Cover aus dem Studio", True), video(2, "Anderer Mitschnitt", False)]}
    if path == "/api/search":
        if q.get("q", [""])[0].startswith("Buch"):
            return {"tracks": [], "artists": [], "albums": [], "playlists": [],
                    "shows": [{"uri": "spotify:show:buch1", "name": "Testbuch", "image": "/cover/4.png"}]}
        if q.get("q", [""])[0].startswith("Lokal"):
            lokal = {"uri": "navidrome:test50", "name": "Lokaler Song", "artist": "Kuenstler 2", "album": "Album 3",
                     "image": "/cover/3.png", "duration_ms": 180000, "navidromeId": "test50"}
            return {"tracks": [lokal], "playlists": [], "albums": [],
                    "artists": [{"uri": "spotify:artist:test2", "name": "Kuenstler 2", "image": "/cover/2.png"}]}
        if q.get("q", [""])[0] == "Album 3":
            return {"tracks": [], "artists": [], "albums": [], "playlists": [],
                    "local_albums": [{"uri": "navialbum:test3", "name": "Album 3", "image": "/cover/3.png"}]}
        if q.get("q", [""])[0].startswith("Tot"):
            return {"tracks": [dict(track(1), name="Toter Song", navidromeId="")], "artists": [], "albums": [], "playlists": []}
        return {"tracks": [track(i) for i in range(1, 11)],
                "artists": [{"uri": f"spotify:artist:test{i}", "name": f"Kuenstler {i}",
                             "image": f"/cover/{i}.png"} for i in range(1, 6)],
                "playlists": [dict(playlist(i), artist=None, owner="Test", desc="") for i in range(1, 7)]}
    if path.startswith("/api/podcast/"):
        return {"show": {"name": "Podcast"}, "episodes": []}
    if path.startswith("/api/artist/"):
        rel = [{"uri": "spotify:artist:test%d" % i, "name": "Kuenstler %d" % i, "image": "/cover/%d.png" % (i + 10)}
               for i in range(3, 9)]
        rels = [{"uri": "spotify:album:test%d" % i, "name": "Album %d" % i, "image": "/cover/%d.png" % (i + 20),
                 "year": str(2010 + i), "type": "album" if i < 4 else "single"} for i in range(1, 7)]
        return {"uri": "spotify:artist:test2", "name": "Kuenstler 2", "image": "/cover/2.png", "followers": 1000,
                "avatar": "/cover/2.png", "header_image": "/cover/1.png", "monthly_listeners": 1234567,
                "color": "#3d5474", "bio": "Erfundene Bio fuer den Test. " * 8, "about_image": "/cover/2.png",
                "related": rel, "discog_popular": rels[:4], "discog_albums": rels[:3], "discog_singles": rels[3:],
                "top_tracks": [track(i) for i in range(1, 8)], "albums": rels}
    if path == "/api/me/settings":
        return {"normalize_volume": True}
    if path == "/api/lauf/status" and LIVE["an"]:
        return {"ok": True, "frei": True, "house": True, "house_covers": ["/cover/1.png", "/cover/2.png", "/cover/3.png"]}
    if path == "/test/zaehler":
        return dict(ZAEHLER)
    if path == "/api/sync/wait" and q.get("hinten"):
        # wie der Server: im Hintergrund lange warten, den Stand schreibt er selbst fort
        time.sleep(min(20, float(q.get("timeout", ["20"])[0])))
        return {"commands": [], "state": None, "wait": True, "herz": True}
    if path in ("/api/sync/wait", "/api/sync/state"):
        if not REMOTE:
            return {"commands": [], "state": None, "wait": False, "herz": True}
        now = time.time() * 1000
        return {"commands": [], "state": {**REMOTE, "owner_seen_at": now, "updated_at": now}, "wait": False}
    if path == "/api/special":
        return SPECIAL
    if path == "/api/lyrics":
        zeilen = [f"[{i * 3 // 60:02d}:{i * 3 % 60:02d}.00] Probezeile {i + 1}" + (" mit etwas mehr Text zum Umbrechen" if i % 4 == 2 else "")
                  for i in range(40)]
        return {"lyrics": "", "synced": "\n".join(zeilen), "source": "Probe", "instrumental": False}
    if path == "/api/liked/check":
        return {"liked": {u: u in LIKED for u in q.get("uris", [""])[0].split(",") if u}}
    if path == "/api/radio-livestream/favorites":
        return {"items": stations()}
    return {}


class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):
        print(self.command, self.path[:80], args[1] if len(args) > 1 else "", flush=True)

    def send(self, body, ctype="application/json", code=200, extra=None):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        for k, v in (extra or {}).items():
            self.send_header(k, v)
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def do_GET(self):
        u = urlparse(self.path)
        m = re.fullmatch(r"/cover/(\d+)\.png", u.path)
        if m:
            return self.send(png(int(m.group(1))), "image/png", extra={"Cache-Control": "max-age=86400"})
        if u.path == "/special/video.mp4":
            r = re.fullmatch(r"bytes=(\d+)-(\d*)", self.headers.get("Range", ""))
            if r:
                a = int(r.group(1))
                b = min(int(r.group(2) or len(VIDEO) - 1), len(VIDEO) - 1)
                return self.send(VIDEO[a:b + 1], "video/mp4", 206, {
                    "Accept-Ranges": "bytes", "Content-Range": f"bytes {a}-{b}/{len(VIDEO)}"})
            return self.send(VIDEO, "video/mp4", extra={"Accept-Ranges": "bytes"})
        if u.path == "/api/ping" and PING["aus"]:
            return self.send(b"{}", code=503)
        if u.path == "/live.mp3":
            # wie der Server: volle Länge ansagen, 25 s sofort, dann im Takt der Musik
            r = re.fullmatch(r"bytes=(\d+)-(\d*)", self.headers.get("Range", ""))
            a = int(r.group(1)) if r else 0
            b = min(int(r.group(2)), LIVE_GANZ - 1) if r and r.group(2) else LIVE_GANZ - 1
            print("LIVE", self.headers.get("Range"), "ab Sekunde", a // 32000, flush=True)
            self.send_response(206 if r else 200)
            for k, v in {"Content-Type": "audio/mpeg", "Accept-Ranges": "bytes", "Content-Length": str(b - a + 1),
                         "Connection": "close", **({"Content-Range": f"bytes {a}-{b}/{LIVE_GANZ}"} if r else {})}.items():
                self.send_header(k, v)
            self.end_headers()
            self.close_connection = True
            if b - a > 100000:
                ZAEHLER["live ab"] = a // 32000
            pos, t0 = a, time.time()
            try:
                while pos <= b:
                    if (pos - a) / 32000 > 25 + time.time() - t0:
                        time.sleep(0.2)
                        continue
                    i = pos % len(LIVE_MP3)
                    s = LIVE_MP3[i:i + min(32768, b + 1 - pos)]
                    self.wfile.write(s)
                    pos += len(s)
                    if b - a > 100000 and pos < LIVE_GANZ - 32000 * 60:
                        LIVE["comm"] = max(LIVE["comm"], pos // 32000)
            except OSError:
                pass
            return
        if u.path == "/dead.wav":
            return self.send(b"{}", code=502)
        if u.path == "/hls.m3u8":
            return self.send(hls(), "application/vnd.apple.mpegurl")
        if u.path == "/seg":
            r = re.fullmatch(r"bytes=(\d+)-(\d+)", self.headers.get("Range", ""))
            a, b = int(r.group(1)), int(r.group(2))
            return self.send(FIXTURE[a:b + 1], "audio/mp4", 206, {
                "Accept-Ranges": "bytes", "Content-Range": f"bytes {a}-{b}/{len(FIXTURE)}"})
        if u.query == "neu=1":
            ZAEHLER["neuer Song als Datei"] = 1
        if u.path == "/api/loudness/neuerSong07":
            ZAEHLER["neuer Song Lautheit"] = 1
            time.sleep(0.5)
            return self.send(json.dumps({"lufs": -16.0, "gain": 1.7783} if "warte=1" in u.query
                                        else {"lufs": None, "gain": 1.0}).encode())
        if u.path in ("/audio.wav", "/laut.wav"):
            ton = LAUT if u.path == "/laut.wav" else AUDIO
            r = re.fullmatch(r"bytes=(\d+)-(\d*)", self.headers.get("Range", ""))
            if r:
                a = int(r.group(1))
                b = min(int(r.group(2) or len(ton) - 1), len(ton) - 1)
                return self.send(ton[a:b + 1], "audio/wav", 206, {
                    "Accept-Ranges": "bytes", "Content-Range": f"bytes {a}-{b}/{len(ton)}"})
            return self.send(ton, "audio/wav", extra={"Accept-Ranges": "bytes"})
        k = u.path + ("?hinten" if "hinten=1" in u.query else "")
        ZAEHLER[k] = ZAEHLER.get(k, 0) + 1
        self.send(json.dumps(route(unquote(u.path), parse_qs(u.query))).encode())

    do_HEAD = do_GET

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        k = "POST " + urlparse(self.path).path
        ZAEHLER[k] = ZAEHLER.get(k, 0) + 1
        if urlparse(self.path).path == "/api/bglog":
            print("BGLOG", f"{time.time():.3f}", body[:220].decode("utf-8", "replace"), flush=True)
        if urlparse(self.path).path == "/api/sync/state":
            d = json.loads(body or b"{}")
            if d.get("playing"):
                ZAEHLER["stelle " + str((d.get("track") or {}).get("name", ""))] = int(d.get("position") or 0)
                ZAEHLER["beginn " + str((d.get("track") or {}).get("name", ""))] = int(d.get("live_start") or 0)
                ZAEHLER["laenge " + str((d.get("track") or {}).get("name", ""))] = int(d.get("duration") or 0)
        if urlparse(self.path).path == "/test/live":
            LIVE.update(an=bool(json.loads(body or b"{}").get("an")), songs=[[1, 0, 180], [2, 180, 380], [3, 380, 560], [4, 560, 760], [5, 760, 960]], comm=0)
            return self.send(b'{"ok": true}')
        if urlparse(self.path).path == "/api/house/start":
            print("HOUSE start", body[:200].decode(), flush=True)
            ZAEHLER["live gewuenscht"] = int(bool(json.loads(body or b"{}").get("live")))
            return self.send(json.dumps({**live_antwort(0), "tracks": live_folge(0)}).encode())
        if urlparse(self.path).path in ("/api/house/weiter", "/api/house/next", "/api/house/feedback"):
            d = json.loads(body or b"{}")
            print("HOUSE", self.path, body[:200].decode(), flush=True)
            ab = int((d.get("aktuell") or d.get("uri") or ":::").split(":")[2] or 0)
            i = next((j for j, s in enumerate(LIVE["songs"]) if s[1] == ab), 0)
            if self.path.endswith("weiter"):                 # neuer Song an der nächsten freien Stelle
                p, n = LIVE["comm"] // 5 * 5 + 5, max(s[0] for s in LIVE["songs"])
                ZAEHLER["live neu ab"], ZAEHLER["live weg bei"] = p, int(d.get("pos") or 0)
                LIVE["songs"][i][2] = p
                LIVE["songs"][i + 1:] = [[n + k, p + 200 * (k - 1), p + 200 * k] for k in range(1, 6)]
                return self.send(json.dumps(live_antwort(i + 1, vorher_ende=p)).encode())
            if self.path.endswith("feedback"):               # neuer Plan: der laufende Song endet 20 s später, danach andere
                e, n = LIVE["songs"][i][2] + 20, max(s[0] for s in LIVE["songs"])
                ZAEHLER["live " + str(d.get("aktion"))] = 1
                LIVE["songs"][i][2] = e
                LIVE["songs"][i + 1:] = [[n + k, e + 200 * (k - 1), e + 200 * k] for k in range(1, 6)]
            return self.send(json.dumps(live_antwort(i)).encode())
        if urlparse(self.path).path == "/api/stream-url" and b"ytlive:dj-set-test" in body:
            ab = int(re.search(rb"ytlive:dj-set-test:(\d+):", body).group(1))
            s = next((x for x in LIVE["songs"] if x[1] == ab), LIVE["songs"][0])
            return self.send(json.dumps({"ok": True, "url": "/live.mp3", "source": "youtube", "videoId": "dj-set-test", "duration": s[2] - s[1],
                                         "live": {"vid": "dj-set-test", "start": s[1], "end": s[2], "total": 10800, "chapters": [],
                                                  "einzeln": True}}).encode())
        if urlparse(self.path).path == "/test/special":
            d = json.loads(body or b"{}")
            an = bool(d.get("on"))
            SPECIAL.clear()
            ANHANG.clear()
            if an:
                # Eigene ID je Einschalten: Was das Gerät schon gezeigt hat, gilt dann nicht mehr
                SPECIAL.update({"id": f"test-extras-{int(time.time())}" if d.get("extras") else "test",
                                "end": time.time() + 3600,
                                "app": special_look(), "greeting": "Probe-Gruß",
                                "card": {"kicker": "Probe", "title": "Sonderkarte", "sub": "Nur im Test",
                                         "uri": "ytpl:probe", "image": "/cover/12.png"}})
            if an and d.get("intro"):
                # Vorspann: Feuerwerk zur Form, zwei Fotos, Kalender mit Abriss, Zeit seit gut einem Jahr, Video,
                # dann die Playlist; jedes Tippen sprüht
                SPECIAL["app"] = {**special_look(), "taps": True}
                SPECIAL["intro"] = {"image": "/cover/12.png", "since": time.time() - 400 * 86400, "title": "Probe-Zeit",
                                    "since_text": "seit der Probe", "form": "star.fill", "compare": ["Probe-Vergleich."],
                                    "uri": "ytpl:probe", "autoplay": True, "again_min": 60,
                                    "images": ["/cover/12.png", "/cover/3.png"], "video": "/special/video.mp4",
                                    "brief": ["Probe-Zeile eins.", "Probe-Zeile zwei, etwas länger als die erste.",
                                              "Probe-Unterschrift"]}
            if an and d.get("autoplay"):
                SPECIAL["card"]["autoplay"] = True
            if an and d.get("anhang"):
                ANHANG.update({"message": {"title": "Probe-Nachricht", "text": "Bleibt in der Playlist."},
                               "video": {"title": "Probe-Video", "text": "", "url": "/special/video.mp4"}})
            if an and d.get("extras"):
                # Nachricht beim Öffnen, Einblendung in 4 s mit Video
                SPECIAL.update({
                    "message": {"title": "Probe-Nachricht", "text": "Erste Zeile.\nZweite Zeile.",
                                "button": "Playlist abspielen", "uri": "ytpl:probe"},
                    "notice": {"at": time.time() + 4, "title": "Probe-Einblendung", "text": "Tippen spielt das Video",
                               "video": "/special/video.mp4"}})
            print("SPECIAL", an, flush=True)
            return self.send(b'{"ok": true}')
        if urlparse(self.path).path == "/api/special/seen":
            what = json.loads(body or b"{}").get("what")
            SPECIAL.pop(what, None)
            print("SPECIAL seen", what, flush=True)
            return self.send(b'{"ok": true}')
        if urlparse(self.path).path == "/test/ping":       # Server „nicht erreichbar“ spielen
            PING["aus"] = bool(json.loads(body or b"{}").get("aus"))
            return self.send(b'{"ok": true}')
        if urlparse(self.path).path == "/test/remote":
            REMOTE.clear()
            REMOTE.update(json.loads(body or b"{}"))
            print("REMOTE", REMOTE.get("device_name"), flush=True)
            return self.send(b'{"ok": true}')
        if urlparse(self.path).path == "/api/playlist/move":
            # wie der Server: Song vor den ersten vorhandenen aus „vor“, sonst ans Ende
            d = json.loads(body or b"{}")
            uri = d.get("playlist_uri", "")
            liste = list(REIHENFOLGE.get(uri, range(1, 101)))
            nr = lambda u: int(u.rsplit("test", 1)[1]) if "test" in u else None
            song = nr(d.get("track_uri", ""))
            if song not in liste:
                return self.send(json.dumps({"ok": False, "error": "Song nicht in der Playlist"}).encode())
            liste.remove(song)
            ziel = next((liste.index(nr(u)) for u in d.get("vor") or [] if nr(u) in liste), len(liste))
            liste.insert(ziel, song)
            REIHENFOLGE[uri] = liste
            print("MOVE", uri, song, "->", ziel, flush=True)
            return self.send(b'{"ok": true}')
        if urlparse(self.path).path == "/api/liked":
            d = json.loads(body or b"{}")
            uri, an = d.get("uri", ""), bool(d.get("liked", True))
            (LIKED.add if an else LIKED.discard)(uri)
            print("LIKED", "+" if an else "-", uri, flush=True)
            return self.send(json.dumps({"ok": True, "uri": uri, "liked": an}).encode())
        if urlparse(self.path).path == "/api/stream-url" and b"Toter Song" in body:
            return self.send(json.dumps({"ok": True, "url": "/dead.wav", "source": "youtube", "duration": 180}).encode())
        if urlparse(self.path).path == "/api/stream-url" and b'"Song 4"' in body:
            # leiser Song, liegt als Datei vor: Die App hebt ihn an und begrenzt
            return self.send(json.dumps({"ok": True, "url": "/laut.wav", "source": "youtube", "videoId": "leiserSong1",
                                         "duration": 30, "lufs": -16.0, "gain": 1.7783}).encode())
        if urlparse(self.path).path == "/api/stream-url" and b'"Song 7"' in body:
            # leiser Song, zum ersten Mal gehört: Die Lautheit kommt erst auf Nachfrage (/api/loudness?warte=1)
            return self.send(json.dumps({"ok": True, "url": "/laut.wav?neu=1", "hls": "/hls.m3u8", "source": "youtube",
                                         "videoId": "neuerSong07", "duration": 30}).encode())
        if urlparse(self.path).path == "/api/stream-url":
            return self.send(json.dumps({"ok": True, "url": "/audio.wav", "hls": "/hls.m3u8", "source": "youtube",
                                         "duration": 60}).encode())
        self.send(b"{}")


ThreadingHTTPServer(("127.0.0.1", PORT), H).serve_forever()
