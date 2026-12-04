#!/usr/bin/env python3
"""A tiny mock AudioBookShelf server for UI development and manual testing.

Implements just enough of the ABS REST API for Aura to exercise every screen:
login (JWT-style token pair), libraries, personalized shelves, item details
with chapters, podcast episodes, search, playback sessions streaming a
generated WAV tone, progress sync, and listening stats.

Run:  python3 tool/mock_abs_server.py [port]
Then log in from the app with any username/password at:
  * Android emulator: http://10.0.2.2:13378
  * iOS simulator:    http://127.0.0.1:13378

Auth-failure switch, for exercising the app's token-refresh paths by hand:
  curl http://127.0.0.1:13378/__mock/auth/expired    # 401s, refresh 401s   → app signs out to /login
  curl http://127.0.0.1:13378/__mock/auth/throttled  # 401s, refresh 429s   → app must STAY signed in
  curl http://127.0.0.1:13378/__mock/auth/down       # 401s, refresh 500s   → app must STAY signed in
  curl http://127.0.0.1:13378/__mock/auth/ok         # back to normal

No dependencies beyond the Python 3 standard library.
"""
import io
import json
import math
import struct
import sys
import time
import wave
import zlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 13378

# Flipped by GET /__mock/offline|online. When set, every real endpoint
# answers 503 — a deterministic stand-in for "server unreachable" that an
# integration test can toggle from inside the app's own process.
OFFLINE = {"on": False}

# Auth-failure simulation. "ok" serves normally; the others reject every
# authenticated call with 401 (as an expired access token would) and answer
# /auth/refresh with the status below — 401 is the only one that means the
# session is really gone.
AUTH_MODES = {"ok": None, "expired": 401, "revoked": 403, "throttled": 429, "down": 500}
auth_mode = "ok"

# ── Fixture data ─────────────────────────────────────────────────────────────

BOOKS = [
    # (id, title, author, narrator, genres, hue, chapters)
    ("bk1", "The Quantum Echoes", "Vera Lindqvist", "AI Synthesis 7",
     ["Sci-Fi & Cyberpunk", "Mystery"], 195),
    ("bk2", "Snow Crash", "Neal Stephenson", "Jonathan Davis",
     ["Sci-Fi & Cyberpunk"], 320),
    ("bk3", "Dune", "Frank Herbert", "Scott Brick",
     ["Sci-Fi & Cyberpunk", "Classic"], 25),
    ("bk4", "Neuromancer", "William Gibson", "Robertson Dean",
     ["Sci-Fi & Cyberpunk", "Dark Fantasy"], 270),
    ("bk5", "The Hollow Choir", "Maren Okafor", "Adjoa Andoh",
     ["Dark Fantasy", "Horror"], 0),
    # Second Stephenson title so the author-filtered view shows >1 result.
    ("bk6", "The Diamond Age", "Neal Stephenson", "Jennifer Wiltsie",
     ["Sci-Fi & Cyberpunk"], 210),
]


def author_id(name):
    return "aut-" + name.lower().replace(" ", "-")


# (id, name, [book ids])
SERIES = [
    ("ser1", "The Metaverse Saga", ["bk2", "bk6"]),
]
SERIES_BY_BOOK = {bid: name for _sid, name, ids in SERIES for bid in ids}
# bid -> structured ref as ABS returns it in expanded metadata.
SERIES_REF_BY_BOOK = {
    bid: {"id": sid, "name": name, "sequence": str(i + 1)}
    for sid, name, ids in SERIES
    for i, bid in enumerate(ids)
}

PODCASTS = [
    ("pc1", "Deep Signal", "Radio Antarktis", ["Technology"], 150),
]

BOOK_DURATION = 120.0  # seconds; short so manual testing is quick
CHAPTERS = [
    {"id": 0, "start": 0, "end": 40, "title": "Chapter 1 — The Static"},
    {"id": 1, "start": 40, "end": 80, "title": "Chapter 2 — Resonance"},
    {"id": 2, "start": 80, "end": 120, "title": "Chapter 3 — The Echo"},
]

# In-memory user progress, mutated by sync calls so resume works during a run.
# Several in-progress books (distinct lastUpdate) so "Continue Listening" can
# show its 3 most-recent, not-yet-finished titles in order; bk5 is finished
# (it must be excluded from Continue Listening).
progress_store = {
    "bk1": {"currentTime": 51.0, "progress": 51.0 / BOOK_DURATION, "lastUpdate": 1750000003000},
    "bk3": {"currentTime": 30.0, "progress": 30.0 / BOOK_DURATION, "lastUpdate": 1750000005000},
    "bk4": {"currentTime": 90.0, "progress": 90.0 / BOOK_DURATION, "lastUpdate": 1750000004000},
    "bk5": {"currentTime": BOOK_DURATION, "progress": 1.0, "lastUpdate": 1750000009000},
}


def media_progress(item_id, episode_id=None):
    p = progress_store.get(item_id, {"currentTime": 0, "progress": 0})
    return {
        "id": f"prog-{item_id}",
        "libraryItemId": item_id,
        "episodeId": episode_id,
        "duration": BOOK_DURATION,
        "progress": p["progress"],
        "currentTime": p["currentTime"],
        "isFinished": p["progress"] >= 0.99,
        "lastUpdate": p.get("lastUpdate", 1750000000000),
    }


def continue_listening_books():
    """In-progress (started, not finished) books, most-recent first."""
    started = [
        b for b in BOOKS
        if 0 < progress_store.get(b[0], {}).get("progress", 0) < 0.99
    ]
    started.sort(key=lambda b: progress_store[b[0]].get("lastUpdate", 0), reverse=True)
    return started


def book_item(book, minified=True):
    bid, title, author, narrator, genres, hue = book
    media = {
        "metadata": {
            "title": title,
            "authorName": author,
            "authors": [{"id": author_id(author), "name": author}],
            "narratorName": narrator,
            "seriesName": SERIES_BY_BOOK.get(bid, ""),
            "genres": genres,
            "description": f"<p><b>{title}</b> by {author} — unabridged "
                           f"audiobook edition, narrated by {narrator}.</p>",
            "publishedYear": "2024",
        },
        "coverPath": f"/covers/{bid}.png",
        "duration": BOOK_DURATION,
        "numTracks": 1,
    }
    if not minified:
        media["chapters"] = CHAPTERS
        # Expanded metadata carries the structured series refs (id + sequence).
        if bid in SERIES_REF_BY_BOOK:
            media["metadata"]["series"] = [SERIES_REF_BY_BOOK[bid]]
    return {
        "id": bid,
        "libraryId": "lib-books",
        "mediaType": "book",
        "addedAt": 1749000000000,
        "media": media,
    }


def podcast_item(pod, minified=True):
    pid, title, author, genres, hue = pod
    media = {
        "metadata": {"title": title, "author": author, "genres": genres,
                     "description": "A mock podcast feed."},
        "numEpisodes": 2,
    }
    if not minified:
        media["episodes"] = [
            {"id": f"{pid}-ep{n}", "libraryItemId": pid, "title": f"Episode {n}: Signal Test",
             "publishedAt": 1749000000000 + n * 86400000,
             "audioFile": {"duration": BOOK_DURATION}}
            for n in (1, 2)
        ]
    return {"id": pid, "libraryId": "lib-pods", "mediaType": "podcast",
            "addedAt": 1749000000000, "media": media}


def find_book(item_id):
    return next((b for b in BOOKS if b[0] == item_id), None)


def find_podcast(item_id):
    return next((p for p in PODCASTS if p[0] == item_id), None)


# ── Generated assets ─────────────────────────────────────────────────────────

def make_wav():
    """A 120s WAV: three distinct sine tones, one per 'chapter'."""
    rate = 22050
    buf = io.BytesIO()
    with wave.open(buf, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(rate)
        frames = bytearray()
        for second in range(int(BOOK_DURATION)):
            freq = [220, 330, 440][min(second // 40, 2)]
            for i in range(rate):
                t = i / rate
                sample = int(8000 * math.sin(2 * math.pi * freq * t))
                frames += struct.pack("<h", sample)
        w.writeframes(bytes(frames))
    return buf.getvalue()


def make_png(hue):
    """A 400x600 book-cover PNG (vertical two-tone gradient), stdlib only.

    Real-cover-ish gradients keep screenshots presentable; the old 64px
    solid squares looked flat once scaled up on tablets.
    """
    def hue_rgb(h_deg, value):
        h = (h_deg % 360) / 60.0
        c, x = value, int(value * (1 - abs(h % 2 - 1)))
        return [(c, x, 0), (x, c, 0), (0, c, x), (0, x, c), (x, 0, c), (c, 0, x)][int(h) % 6]

    width, height = 400, 600
    top = hue_rgb(hue, 210)
    bottom = hue_rgb(hue + 45, 60)
    raw = bytearray()
    for y in range(height):
        t = y / (height - 1)
        r = int(top[0] + (bottom[0] - top[0]) * t)
        g = int(top[1] + (bottom[1] - top[1]) * t)
        b = int(top[2] + (bottom[2] - top[2]) * t)
        raw += b"\x00" + bytes((r, g, b)) * width

    def chunk(tag, data):
        return (struct.pack(">I", len(data)) + tag + data +
                struct.pack(">I", zlib.crc32(tag + data)))
    return (b"\x89PNG\r\n\x1a\n" +
            chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)) +
            chunk(b"IDAT", zlib.compress(bytes(raw))) +
            chunk(b"IEND", b""))


WAV = make_wav()
COVERS = {bid: make_png(hue) for bid, *_rest, hue in
          [(b[0], b[5]) for b in BOOKS] + [(p[0], p[4]) for p in PODCASTS]}


# ── HTTP handler ─────────────────────────────────────────────────────────────

class Handler(BaseHTTPRequestHandler):
    # HTTP/1.1 keep-alive: clients like dio reuse connections; the HTTP/1.0
    # default (close per request) causes "connection reset" races.
    protocol_version = "HTTP/1.1"

    def _send(self, payload, status=200, content_type="application/json"):
        body = json.dumps(payload).encode() if isinstance(payload, (dict, list)) else payload
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    # Media serving with HTTP Range support. AVPlayer (iOS) refuses to
    # stream from servers that ignore Range headers (error -11850), so a
    # plain 200-with-full-body is not enough here.
    def _send_media(self, data, content_type):
        total = len(data)
        rng = self.headers.get("Range")
        if rng and rng.startswith("bytes="):
            spec = rng.split("=", 1)[1].split(",")[0].strip()
            start_s, _, end_s = spec.partition("-")
            if start_s:
                start = int(start_s)
                end = int(end_s) if end_s else total - 1
            else:  # suffix range: last N bytes
                start = max(0, total - int(end_s))
                end = total - 1
            end = min(end, total - 1)
            chunk = data[start:end + 1]
            self.send_response(206)
            self.send_header("Content-Range", f"bytes {start}-{end}/{total}")
        else:
            chunk = data
            self.send_response(200)
        self.send_header("Content-Type", content_type)
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Length", str(len(chunk)))
        self.end_headers()
        self.wfile.write(chunk)

    def _read_json(self):
        return json.loads(self._drain_body() or b"{}")

    # Always consume the request body, even in handlers that ignore it —
    # leftover bytes on a keep-alive connection get misparsed as the next
    # request line and poison the connection with 400s.
    def _drain_body(self):
        if not hasattr(self, "_body"):
            length = int(self.headers.get("Content-Length", 0))
            self._body = self.rfile.read(length)
        return self._body

    # Quiet logging: one line per request.
    def log_message(self, fmt, *args):
        print(f"[mock-abs] {args[0]}")

    # The auth-failure switch: flips the mode on /__mock/auth/<mode>, and
    # while a failure mode is active answers every authenticated call with a
    # 401 and /auth/refresh with that mode's status. Returns True when it has
    # already answered the request.
    def _auth_gate(self, path):
        global auth_mode
        if path.startswith("/__mock/auth/"):
            mode = path.rsplit("/", 1)[1]
            if mode not in AUTH_MODES:
                self._send({"error": f"unknown mode {mode}",
                            "modes": list(AUTH_MODES)}, 400)
                return True
            auth_mode = mode
            print(f"[mock-abs]   auth mode -> {mode}")
            return self._send({"authMode": mode}) or True
        if auth_mode == "ok" or path in ("/login", "/ping"):
            return False
        if path == "/auth/refresh":
            return self._send({"error": auth_mode}, AUTH_MODES[auth_mode]) or True
        return self._send({"error": "invalid or expired token"}, 401) or True

    def _offline_gate(self, path):
        """True (and responds) when the server is pretending to be down."""
        if OFFLINE["on"] and not path.startswith("/__mock/"):
            self._send({"error": "server offline (test control)"}, 503)
            return True
        return False

    def do_GET(self):
        path = self.path.split("?")[0]
        if self._auth_gate(path):
            return
        if self._offline_gate(path):
            return
        if path == "/__mock/offline":
            OFFLINE["on"] = True
            print("[mock-abs] OFFLINE — all endpoints now 503")
            return self._send({"offline": True})
        if path == "/__mock/online":
            OFFLINE["on"] = False
            print("[mock-abs] ONLINE again")
            return self._send({"offline": False})
        if path == "/ping":
            return self._send({"success": True})
        if path == "/api/me":
            return self._send(self._user())
        if path == "/api/libraries":
            return self._send({"libraries": [
                {"id": "lib-books", "name": "Audiobooks", "mediaType": "book", "displayOrder": 1},
                {"id": "lib-pods", "name": "Podcasts", "mediaType": "podcast", "displayOrder": 2},
            ]})
        if path == "/api/libraries/lib-books/personalized":
            return self._send([
                {"id": "continue-listening", "label": "Continue Listening", "type": "book",
                 "entities": [book_item(b) for b in continue_listening_books()]},
                {"id": "recently-added", "label": "Recent Books", "type": "book",
                 "entities": [book_item(b) for b in BOOKS]},
            ])
        if path == "/api/libraries/lib-pods/personalized":
            return self._send([
                {"id": "recently-added", "label": "Podcasts", "type": "podcast",
                 "entities": [podcast_item(p) for p in PODCASTS]},
            ])
        if path == "/api/libraries/lib-books/filterdata":
            # ABS exposes the facets the library can be filtered by; the app
            # uses `genres` to build the View-all filter sheet.
            genres = sorted({g for b in BOOKS for g in b[4]})
            return self._send({
                "genres": genres,
                "authors": [{"id": author_id(n), "name": n} for n in sorted({b[2] for b in BOOKS})],
                "narrators": sorted({b[3] for b in BOOKS}),
                "series": [{"id": s, "name": n} for s, n, _i in SERIES],
            })
        if path == "/api/libraries/lib-books/items":
            # ABS filter syntax: filter=genres.<b64url(genre)> | authors.<b64url(authorId)>
            # | narrators.<…> | series.<…> | progress.<b64url(in-progress|finished|not-started)>
            from urllib.parse import urlparse, parse_qs
            import base64
            qs = parse_qs(urlparse(self.path).query)
            books = list(BOOKS)
            filt = qs.get("filter", [None])[0]
            if filt and "." in filt:
                kind, _, encoded = filt.partition(".")
                value = base64.urlsafe_b64decode(encoded + "=" * (-len(encoded) % 4)).decode()
                if kind == "genres":
                    books = [b for b in books if value in b[4]]
                elif kind == "authors":
                    books = [b for b in books if author_id(b[2]) == value]
                elif kind == "narrators":
                    books = [b for b in books if b[3] == value]
                elif kind == "series":
                    ids = next((set(i) for s, _n, i in SERIES if s == value), set())
                    books = [b for b in books if b[0] in ids]
                    # Mirror real ABS: series-filtered minified items carry
                    # metadata.series as a single MAP (not a list) — this
                    # exact shape crashed the app's parser once.
                    results = []
                    for b in books:
                        item = book_item(b)
                        item["media"]["metadata"]["series"] = SERIES_REF_BY_BOOK[b[0]]
                        results.append(item)
                    return self._send({"results": results, "total": len(results)})
                elif kind == "progress":
                    def frac(b):
                        return progress_store.get(b[0], {}).get("progress", 0)
                    if value == "in-progress":
                        books = [b for b in books if 0 < frac(b) < 0.99]
                    elif value == "finished":
                        books = [b for b in books if frac(b) >= 0.99]
                    elif value == "not-started":
                        books = [b for b in books if frac(b) == 0]
            # Sort: ABS keys are media.metadata.title / .authorName, addedAt,
            # media.duration. addedAt/duration are uniform here, so they no-op.
            sort = qs.get("sort", ["media.metadata.title"])[0]
            desc = qs.get("desc", ["0"])[0] in ("1", "true")
            keyer = {
                "media.metadata.title": lambda b: b[1].lower(),
                "media.metadata.authorName": lambda b: b[2].lower(),
                "media.duration": lambda b: BOOK_DURATION,
                "addedAt": lambda b: 0,
            }.get(sort)
            if keyer:
                books.sort(key=keyer, reverse=desc)
            return self._send({"results": [book_item(b) for b in books], "total": len(books)})
        if path == "/api/libraries/lib-pods/items":
            return self._send({"results": [podcast_item(p) for p in PODCASTS], "total": len(PODCASTS)})
        if path.startswith("/api/libraries/") and path.endswith("/search"):
            from urllib.parse import urlparse, parse_qs
            q = parse_qs(urlparse(self.path).query).get("q", [""])[0].lower()
            # Mirror real ABS sectioning: book[] matches TITLES only; author
            # and narrator name matches come back in their own sections.
            hits = [book_item(b) for b in BOOKS if q in b[1].lower()]
            authors = [{"id": author_id(n), "name": n}
                       for n in sorted({b[2] for b in BOOKS}) if q in n.lower()]
            narrators = [{"name": n, "numBooks": sum(1 for b in BOOKS if b[3] == n)}
                         for n in sorted({b[3] for b in BOOKS}) if q in n.lower()]
            series = [{"series": {"id": sid, "name": name},
                       "books": [book_item(find_book(b)) for b in ids]}
                      for sid, name, ids in SERIES if q in name.lower()]
            return self._send({"book": [{"libraryItem": h} for h in hits],
                               "podcast": [], "authors": authors,
                               "narrators": narrators, "series": series})
        if path.startswith("/api/items/") and path.endswith("/cover"):
            item_id = path.split("/")[3]
            return self._send(COVERS.get(item_id, next(iter(COVERS.values()))), content_type="image/png")
        if path.startswith("/api/items/"):
            item_id = path.split("/")[3]
            book = find_book(item_id)
            if book:
                item = book_item(book, minified=False)
                item["userMediaProgress"] = media_progress(item_id)
                return self._send(item)
            pod = find_podcast(item_id)
            if pod:
                return self._send(podcast_item(pod, minified=False))
            return self._send({"error": "not found"}, 404)
        if path.startswith("/api/me/progress/"):
            return self._send(media_progress(path.split("/")[4]))
        if path == "/api/me/listening-stats":
            # Days relative to now so the activity chart is always populated.
            import datetime
            today = datetime.date.today()
            days = {
                (today - datetime.timedelta(days=d)).isoformat(): secs
                for d, secs in [(0, 1800), (1, 5400), (2, 2700), (3, 6300),
                                (4, 900), (6, 4500), (8, 3600), (10, 5400)]
            }
            return self._send({"totalTime": 34_500, "today": 1_800, "days": days})
        if path == "/audio/test.wav":
            return self._send_media(WAV, "audio/wav")
        return self._send({"error": f"unhandled GET {path}"}, 404)

    def do_POST(self):
        self._drain_body()
        path = self.path.split("?")[0]
        if self._offline_gate(path):
            return
        if self._auth_gate(path):
            return
        if path == "/login":
            return self._send({
                "user": self._user() | {
                    "accessToken": "mock-access-token",
                    "refreshToken": "mock-refresh-token",
                    "token": "mock-legacy-token",
                },
                "userDefaultLibraryId": "lib-books",
            })
        if path == "/auth/refresh":
            return self._send({"user": self._user() | {"accessToken": "mock-access-token-2"}})
        if path == "/logout":
            return self._send({})
        if "/play" in path:
            item_id = path.split("/")[3]
            episode_id = path.split("/play/")[1] if "/play/" in path else None
            book = find_book(item_id)
            title = book[1] if book else (find_podcast(item_id) or ["", "Episode"])[1]
            author = book[2] if book else "Mock"
            saved = progress_store.get(item_id, {"currentTime": 0})
            return self._send({
                "id": f"session-{item_id}",
                "libraryItemId": item_id,
                "episodeId": episode_id,
                "mediaType": "book" if book else "podcast",
                "displayTitle": title,
                "displayAuthor": author,
                "currentTime": saved["currentTime"] if episode_id is None else 0,
                "duration": BOOK_DURATION,
                "chapters": CHAPTERS if book else [],
                "audioTracks": [{
                    "index": 0, "startOffset": 0, "duration": BOOK_DURATION,
                    "contentUrl": "/audio/test.wav", "mimeType": "audio/wav",
                    "title": "test.wav",
                }],
            })
        if path.startswith("/api/session/") and path.endswith(("/sync", "/close")):
            body = self._read_json()
            session_id = path.split("/")[3]
            item_id = session_id.replace("session-", "")
            current = float(body.get("currentTime", 0))
            progress_store[item_id] = {
                "currentTime": current,
                "progress": min(current / BOOK_DURATION, 1.0),
                "lastUpdate": int(time.time() * 1000),
            }
            print(f"[mock-abs]   sync {item_id} -> {current:.1f}s")
            return self._send({})
        return self._send({"error": f"unhandled POST {path}"}, 404)

    def do_PATCH(self):
        self._drain_body()
        if self._offline_gate(self.path.split("?")[0]):
            return
        if self._auth_gate(self.path.split("?")[0]):
            return
        if self.path.startswith("/api/me/progress/"):
            body = self._read_json()
            item_id = self.path.split("/")[4]
            if "currentTime" in body:
                progress_store[item_id] = {
                    "currentTime": float(body["currentTime"]),
                    "progress": float(body.get("progress", 0)),
                    "lastUpdate": int(time.time() * 1000),
                }
                print(f"[mock-abs]   PROGRESS {item_id} -> "
                      f"{float(body['currentTime']):.1f}s "
                      f"(finished={body.get('isFinished')})")
            return self._send({})
        return self._send({"error": "unhandled PATCH"}, 404)

    def _user(self):
        # Per-instance user id: real ABS user ids are unique per server, and a
        # shared id across two mock instances (multi-server testing) would
        # falsely collide in the app's server registry.
        all_progress = [media_progress(i) for i in progress_store]
        return {"id": f"user-{PORT}", "username": "tester", "type": "admin",
                "mediaProgress": all_progress}


if __name__ == "__main__":
    print(f"[mock-abs] serving on http://0.0.0.0:{PORT}")
    ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()
