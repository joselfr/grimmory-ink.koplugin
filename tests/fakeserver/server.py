#!/usr/bin/env python3
"""Fake Grimmory server, for screenshots and demos. Standard library only (+ ImageMagick for covers).

    python3 tests/fakeserver/server.py [--port 18080] [--cache DIR] [--slow KBPS]

Serves the routes Grimmory Ink uses (see docs/architecture.md) with an invented catalogue
(`catalog.py`): login, books (filters, sort, pagination), series, authors, shelves, libraries,
covers, downloads (valid EPUB / CBZ / PDF files), progress and status. Login: any user, password
"demo". Nothing is persisted: reading progress lives in memory.
"""
import argparse
import hashlib
import io
import json
import os
import random
import subprocess
import sys
import threading
import time
import zipfile
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, unquote, urlparse

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import catalog as C  # noqa: E402

SERIF_BOLD = "/usr/share/fonts/noto/NotoSerif-Bold.ttf"
SANS_BOLD = "/usr/share/fonts/noto/NotoSans-Bold.ttf"
if not os.path.exists(SERIF_BOLD):
    SERIF_BOLD = "/usr/share/fonts/TTF/DejaVuSerif-Bold.ttf"
if not os.path.exists(SANS_BOLD):
    SANS_BOLD = "/usr/share/fonts/TTF/DejaVuSans-Bold.ttf"

KIND_EXT = {"EPUB": "epub", "CBX": "cbz", "PDF": "pdf"}
KIND_KB = {"EPUB": 3600, "CBX": 62000, "PDF": 9000}


# ---------------------------------------------------------------------------------------------
# Catalogue
# ---------------------------------------------------------------------------------------------

def build_books():
    books, next_id = [], 1

    def add(title, authors, kind, pal, motif, blurb, cats, series=None, number=None, vol_title=None):
        nonlocal next_id
        status, pct = C.STATE.get((series or title, number), (None, None))
        file_id = 1000 + next_id
        ext = KIND_EXT[kind]
        kb = KIND_KB[kind] + (next_id * 137) % 900
        books.append({
            "id": next_id, "title": title, "authors": authors, "seriesName": series, "seriesNumber": number,
            "readStatus": status, "readProgress": pct, "primaryFileId": file_id, "primaryFileType": kind,
            "primaryFileName": f"{title}.{ext}", "fileSizeKb": kb, "pageCount": 48 if kind == "CBX" else None,
            "coverUpdatedOn": "2026-11-01T10:00:00Z", "lastReadTime": None, "addedOn": None,
            "description": f"<p>{blurb}</p>" + (f"<p>Volume {number}: {vol_title}.</p>" if number and kind == "CBX" else ""),
            "categories": cats, "palette": pal, "motif": motif, "libraryId": 1 if kind == "CBX" else 2,
        })
        next_id += 1

    for (name, authors, kind, pal, motif, blurb, vols, cats) in C.SERIES:
        for i, vt in enumerate(vols, 1):
            title = vt if kind == "EPUB" else f"{name}, vol. {i}: {vt}"
            add(title, authors, kind, pal, motif, blurb, cats, series=name, number=i, vol_title=vt)
    for (title, author, kind, pal, motif, blurb, cats) in C.STANDALONE:
        add(title, [author], kind, pal, motif, blurb, cats)

    # Recently added: one day apart, spread over the series (round-robin) so the home screen is varied
    base = time.mktime((2026, 12, 10, 9, 0, 0, 0, 0, -1))
    groups = {}
    for idx, b in enumerate(books):
        groups.setdefault(b["seriesName"] or b["title"], []).append(idx)
    keys = sorted(groups, key=lambda k: hashlib.md5(k.encode()).hexdigest())
    order = []
    while any(groups.values()):
        for k in keys:
            if groups[k]:
                order.append(groups[k].pop(0))
    for rank, idx in enumerate(order):
        books[idx]["addedOn"] = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(base - rank * 86400))
    now = time.time()
    for rank, key in enumerate(C.LAST_READ_ORDER):
        for b in books:
            if (b["seriesName"] or b["title"], b["seriesNumber"]) == key:
                b["lastReadTime"] = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(now - (rank + 1) * 5400))
    return books


BOOKS = build_books()
BY_ID = {b["id"]: b for b in BOOKS}
PROGRESS = {}  # id -> last PUT body (in memory)


def public(b):
    """Book as listed by the API (no description, like the real server's summaries)."""
    skip = {"description", "categories", "palette", "motif"}
    return {k: v for k, v in b.items() if k not in skip}


def shelf_books(shelf_id):
    for s in C.SHELVES:
        if s["id"] == shelf_id:
            return [b for b in BOOKS if (b["seriesName"] or b["title"]) in s["titles"]]
    return []


def magic_books(shelf_id):
    return [b for b in BOOKS if b["primaryFileType"] == "CBX" and not b["readStatus"]]


def series_list():
    out = []
    for (name, authors, kind, pal, motif, blurb, vols, cats) in C.SERIES:
        vs = sorted((b for b in BOOKS if b["seriesName"] == name), key=lambda b: b["seriesNumber"])
        out.append({
            "seriesName": name, "bookCount": len(vs), "booksRead": sum(1 for b in vs if b["readStatus"] == "READ"),
            "seriesTotal": len(vs), "authors": authors,
            "coverBooks": [{"bookId": b["id"], "seriesNumber": b["seriesNumber"]} for b in vs[:3]],
        })
    return sorted(out, key=lambda s: s["seriesName"].lower())


def authors_list():
    counts = {}
    for b in BOOKS:
        for a in b["authors"]:
            counts[a] = counts.get(a, 0) + 1
    return [{"id": i + 1, "name": n, "bookCount": c} for i, (n, c) in enumerate(sorted(counts.items()))]


# ---------------------------------------------------------------------------------------------
# Covers (ImageMagick) and files
# ---------------------------------------------------------------------------------------------

def motif_draw(motif, w, h, accent):
    d = []
    if motif == "sun":
        d += ["-fill", accent, "-draw", f"circle {w*0.5},{h*0.58} {w*0.5},{h*0.58+62}"]
    elif motif == "moon":
        d += ["-fill", accent, "-draw", f"circle {w*0.62},{h*0.52} {w*0.62},{h*0.52+55}",
              "-fill", "rgba(20,20,40,0.35)", "-draw", f"circle {w*0.72},{h*0.48} {w*0.72},{h*0.48+48}"]
    elif motif == "stars":
        for (x, y, r) in [(0.2, 0.45, 3), (0.75, 0.4, 4), (0.5, 0.55, 5), (0.3, 0.62, 3), (0.85, 0.6, 2), (0.15, 0.3, 2)]:
            d += ["-fill", accent, "-draw", f"circle {w*x},{h*y} {w*x+r},{h*y}"]
        d += ["-fill", accent, "-draw", f"circle {w*0.5},{h*0.55} {w*0.5+22},{h*0.55}"]
    elif motif == "tower":
        d += ["-fill", "rgba(0,0,0,0.55)", "-draw", f"polygon {w*0.44},{h*0.8} {w*0.48},{h*0.45} {w*0.52},{h*0.45} {w*0.56},{h*0.8}",
              "-fill", accent, "-draw", f"polygon {w*0.47},{h*0.45} {w*0.5},{h*0.40} {w*0.53},{h*0.45}",
              "-fill", "rgba(255,240,180,0.35)", "-draw", f"polygon {w*0.5},{h*0.43} {w*0.05},{h*0.36} {w*0.05},{h*0.5}"]
    elif motif == "waves":
        for i, y in enumerate((0.62, 0.7, 0.78)):
            d += ["-fill", f"rgba(255,255,255,{0.12 + 0.06 * i})", "-draw",
                  f"polygon 0,{h*y} {w*0.25},{h*(y-0.04)} {w*0.5},{h*y} {w*0.75},{h*(y-0.04)} {w},{h*y} {w},{h} 0,{h}"]
        d += ["-fill", accent, "-draw", f"polygon {w*0.5},{h*0.42} {w*0.5},{h*0.6} {w*0.7},{h*0.6}"]
    elif motif == "hills":
        d += ["-fill", accent, "-draw", f"circle {w*0.7},{h*0.48} {w*0.7},{h*0.48+34}"]
    if motif != "none":
        d += ["-fill", "rgba(0,0,0,0.22)", "-draw",
              f"polygon 0,{h*0.82} {w*0.2},{h*0.72} {w*0.45},{h*0.8} {w*0.7},{h*0.68} {w},{h*0.78} {w},{h} 0,{h}",
              "-fill", "rgba(0,0,0,0.30)", "-draw",
              f"polygon 0,{h*0.9} {w*0.3},{h*0.82} {w*0.6},{h*0.9} {w},{h*0.84} {w},{h} 0,{h}"]
    return d


def make_cover(path, b):
    w, h = 300, 450
    c1, c2, accent = C.PALETTES[b["palette"]]
    cmd = ["magick", "-size", f"{w}x{h}", f"gradient:{c1}-{c2}"] + motif_draw(b["motif"], w, h, accent)
    title = b["seriesName"] if b["seriesName"] and b["primaryFileType"] == "CBX" else b["title"]
    cmd += ["(", "-background", "none", "-fill", "#fffbe8", "-font", SERIF_BOLD, "-pointsize", "34",
            "-size", "250x", "-gravity", "center", f"caption:{title}", ")",
            "-gravity", "north", "-geometry", "+0+26", "-composite"]
    if b["seriesNumber"]:
        cmd += ["-gravity", "south", "-font", SANS_BOLD, "-pointsize", "20", "-fill", accent,
                "-annotate", "+0+52", f"VOL. {b['seriesNumber']}"]
    cmd += ["-gravity", "south", "-font", SANS_BOLD, "-pointsize", "15", "-fill", "#fffbe8",
            "-annotate", "+0+20", " & ".join(b["authors"]).upper(), "-quality", "86", path]
    subprocess.run(cmd, check=True)


def comic_page(path, n):
    cmd = ["magick", "-size", "900x1350", "xc:#fdfbf5", "-fill", "none", "-stroke", "#222", "-strokewidth", "6"]
    for (x, y, ww, hh) in [(40, 40, 820, 380), (40, 460, 400, 420), (480, 460, 380, 420), (40, 920, 820, 390)]:
        cmd += ["-draw", f"rectangle {x},{y} {x+ww},{y+hh}"]
    cmd += ["-stroke", "none", "-fill", "#444", "-font", SANS_BOLD, "-pointsize", "44", "-gravity", "center",
            "-annotate", "+0+0", f"page {n}", "-quality", "80", path]
    subprocess.run(cmd, check=True)


def build_epub(b, size_kb, cover_path):
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w") as z:
        z.writestr(zipfile.ZipInfo("mimetype"), "application/epub+zip")  # stored, first
        z.writestr("META-INF/container.xml",
                   '<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
                   '<rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>'
                   '</rootfiles></container>')
        manifest, spine, nav = [], [], []
        for i, (ctitle, paras) in enumerate(C.CHAPTERS, 1):
            body = "".join(f"<p>{p}</p>" for p in paras)
            z.writestr(f"OEBPS/ch{i}.xhtml",
                       '<?xml version="1.0" encoding="utf-8"?><html xmlns="http://www.w3.org/1999/xhtml"><head>'
                       f"<title>{ctitle}</title></head><body><h2>{ctitle}</h2>{body}</body></html>")
            manifest.append(f'<item id="c{i}" href="ch{i}.xhtml" media-type="application/xhtml+xml"/>')
            spine.append(f'<itemref idref="c{i}"/>')
            nav.append(f'<li><a href="ch{i}.xhtml">{ctitle}</a></li>')
        z.writestr("OEBPS/nav.xhtml",
                   '<?xml version="1.0" encoding="utf-8"?><html xmlns="http://www.w3.org/1999/xhtml" '
                   'xmlns:epub="http://www.idpf.org/2007/ops"><head><title>Contents</title></head><body>'
                   f'<nav epub:type="toc"><ol>{"".join(nav)}</ol></nav></body></html>')
        z.write(cover_path, "OEBPS/cover.jpg")
        z.writestr("OEBPS/content.opf",
                   '<?xml version="1.0" encoding="utf-8"?><package xmlns="http://www.idpf.org/2007/opf" version="3.0" '
                   'unique-identifier="id"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
                   f'<dc:identifier id="id">fake-{b["id"]}</dc:identifier><dc:title>{b["title"]}</dc:title>'
                   f'<dc:creator>{b["authors"][0]}</dc:creator><dc:language>en</dc:language>'
                   '<meta property="dcterms:modified">2026-12-01T00:00:00Z</meta>'
                   '<meta name="cover" content="cover"/></metadata><manifest>'
                   '<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>'
                   '<item id="cover" href="cover.jpg" media-type="image/jpeg" properties="cover-image"/>'
                   f'{"".join(manifest)}</manifest><spine>{"".join(spine)}</spine></package>')
        # padding so the transfer lasts long enough to show a progress bar
        pad = max(0, size_kb * 1024 - 20000)
        zi = zipfile.ZipInfo("OEBPS/media/pad.bin")
        z.writestr(zi, random.Random(b["id"]).randbytes(pad))
    return buf.getvalue()


def build_cbz(b, cache):
    pages = []
    for n in range(1, 5):
        p = os.path.join(cache, f"page{n}.jpg")
        if not os.path.exists(p):
            comic_page(p, n)
        pages.append(p)
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", zipfile.ZIP_STORED) as z:
        for n, p in enumerate(pages, 1):
            z.write(p, f"{n:02d}.jpg")
    return buf.getvalue()


def build_pdf(b, cache):
    out = os.path.join(cache, "sample.pdf")
    if not os.path.exists(out):
        pages = []
        for n in (1, 2):
            p = os.path.join(cache, f"page{n}.jpg")
            if not os.path.exists(p):
                comic_page(p, n)
            pages.append(p)
        subprocess.run(["magick"] + pages + [out], check=True)
    with open(out, "rb") as f:
        return f.read()


# ---------------------------------------------------------------------------------------------
# HTTP
# ---------------------------------------------------------------------------------------------

class Handler(BaseHTTPRequestHandler):
    server_version = "FakeGrimmory/1"
    cache = "/tmp/fake-grimmory"
    slow_kbps = 700

    def log_message(self, fmt, *args):
        if os.environ.get("FAKE_VERBOSE"):
            sys.stderr.write("[fake] " + fmt % args + "\n")

    # -- helpers
    def send_json(self, obj, code=200):
        data = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def send_empty(self, code=200):
        self.send_response(code)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def page(self, items, q):
        size = int(q.get("size", ["50"])[0])
        page = int(q.get("page", ["0"])[0])
        chunk = items[page * size:(page + 1) * size]
        pages = max(1, -(-len(items) // size))
        self.send_json({"content": chunk, "page": page, "size": size, "totalElements": len(items),
                        "totalPages": pages, "hasNext": page + 1 < pages})

    def read_body(self):
        n = int(self.headers.get("Content-Length") or 0)
        return json.loads(self.rfile.read(n) or b"{}") if n else {}

    # -- routes
    def do_POST(self):
        path = urlparse(self.path).path
        body = self.read_body()
        if path == "/api/v1/auth/login":
            if body.get("password") != "demo":
                return self.send_json({"message": "bad credentials"}, 401)
            return self.send_json({"accessToken": "fake-access", "refreshToken": "fake-refresh",
                                   "expires": int((time.time() + 7200) * 1000), "isDefaultPassword": False})
        if path == "/api/v1/auth/refresh":
            return self.send_json({"accessToken": "fake-access", "refreshToken": "fake-refresh",
                                   "expires": int((time.time() + 7200) * 1000)})
        self.send_json({"message": "not found"}, 404)

    def do_PUT(self):
        path = urlparse(self.path).path
        body = self.read_body()
        parts = path.strip("/").split("/")
        if len(parts) >= 6 and parts[:4] == ["api", "v1", "app", "books"] and parts[5] in ("progress", "status"):
            bid = int(parts[4])
            if parts[5] == "progress":
                PROGRESS[bid] = body
            elif bid in BY_ID:
                BY_ID[bid]["readStatus"] = body.get("status")
            return self.send_empty()
        self.send_json({"message": "not found"}, 404)

    def do_GET(self):
        u = urlparse(self.path)
        path, q = u.path, parse_qs(u.query)
        parts = [unquote(p) for p in path.strip("/").split("/")]

        if path == "/api/v1/app/users/me":
            return self.send_json({"username": "reader", "id": 1})
        if path == "/api/v1/libraries":
            return self.send_json([{**l, "paths": [{"path": "/library"}]} for l in C.LIBRARIES])
        if path == "/api/v1/app/filter-options":
            counts = {l["id"]: sum(1 for b in BOOKS if b["libraryId"] == l["id"]) for l in C.LIBRARIES}
            return self.send_json({"libraries": [{"name": f"{l['id']}:{l['name']}", "count": counts[l["id"]]} for l in C.LIBRARIES]})
        if path == "/api/v1/app/shelves":
            return self.send_json([{"id": s["id"], "name": s["name"], "bookCount": len(shelf_books(s["id"]))} for s in C.SHELVES])
        if path == "/api/v1/app/shelves/magic":
            return self.send_json([{"id": s["id"], "name": s["name"], "bookCount": len(magic_books(s["id"]))} for s in C.MAGIC_SHELVES])
        if parts[:5] == ["api", "v1", "app", "shelves", "magic"] and len(parts) == 7 and parts[6] == "books":
            return self.page([public(b) for b in magic_books(int(parts[5]))], q)
        if path == "/api/v1/app/series":
            return self.page(series_list(), q)
        if parts[:4] == ["api", "v1", "app", "series"] and len(parts) == 6 and parts[5] == "books":
            vs = sorted((b for b in BOOKS if b["seriesName"] == parts[4]), key=lambda b: b["seriesNumber"])
            return self.page([public(b) for b in vs], q)
        if path == "/api/v1/app/authors":
            return self.page(authors_list(), q)
        if path == "/api/v1/app/books":
            return self.page([public(b) for b in self.filtered_books(q)], q)
        if parts[:4] == ["api", "v1", "app", "books"] and len(parts) == 5:
            b = BY_ID.get(int(parts[4]))
            if not b:
                return self.send_json({"message": "not found"}, 404)
            return self.send_json({**public(b), "description": b["description"], "categories": b["categories"]})
        if parts[:4] == ["api", "v1", "app", "books"] and len(parts) == 6 and parts[5] == "progress":
            b = BY_ID.get(int(parts[4]))
            if not b:
                return self.send_json({"message": "not found"}, 404)
            pct = b["readProgress"] or 0
            sent = PROGRESS.get(b["id"], {})
            key = {"EPUB": "epubProgress", "CBX": "cbxProgress", "PDF": "pdfProgress"}[b["primaryFileType"]]
            block = sent.get(key) or {"percentage": pct, **({"page": max(1, round(pct / 100 * 48))} if b["primaryFileType"] != "EPUB" else {})}
            return self.send_json({"readProgress": block["percentage"], key: block, "readStatus": b["readStatus"]})
        if parts[:4] == ["api", "v1", "media", "book"] and len(parts) == 6 and parts[5] == "thumbnail":
            return self.send_cover(int(parts[4]))
        if parts[:3] == ["api", "v1", "books"] and len(parts) == 5 and parts[4] == "download":
            return self.send_download(int(parts[3]))
        self.send_json({"message": "not found: " + path}, 404)

    def filtered_books(self, q):
        out = list(BOOKS)
        if q.get("status"):
            out = [b for b in out if b["readStatus"] in q["status"]]
        if q.get("authors"):
            out = [b for b in out if any(a in q["authors"] for a in b["authors"])]
        if q.get("series"):
            out = [b for b in out if b["seriesName"] in q["series"]]
        if q.get("libraryId"):
            out = [b for b in out if str(b["libraryId"]) in q["libraryId"]]
        if q.get("shelfId"):
            ids = {b["id"] for b in shelf_books(int(q["shelfId"][0]))}
            out = [b for b in out if b["id"] in ids]
        if q.get("search"):
            s = q["search"][0].lower()
            out = [b for b in out if s in b["title"].lower() or any(s in a.lower() for a in b["authors"])
                   or s in (b["seriesName"] or "").lower()]
        key = q.get("sort", ["addedOn"])[0]
        rev = q.get("dir", ["desc"])[0] == "desc"
        if key == "title":
            out.sort(key=lambda b: b["title"].lower(), reverse=rev)
        elif key == "seriesName":
            out.sort(key=lambda b: ((b["seriesName"] or "~").lower(), b["seriesNumber"] or 0), reverse=rev)
        else:
            out.sort(key=lambda b: b.get(key) or "", reverse=rev)
        return out

    def send_cover(self, bid):
        b = BY_ID.get(bid)
        if not b:
            return self.send_json({"message": "not found"}, 404)
        path = os.path.join(self.cache, f"cover-{bid}.jpg")
        if not os.path.exists(path):
            make_cover(path, b)
        with open(path, "rb") as f:
            data = f.read()
        self.send_response(200)
        self.send_header("Content-Type", "image/jpeg")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def send_download(self, book_id):
        b = BY_ID.get(book_id)
        if not b:
            return self.send_json({"message": "not found"}, 404)
        kind = b["primaryFileType"]
        if kind == "EPUB":
            cover = os.path.join(self.cache, f"cover-{b['id']}.jpg")
            if not os.path.exists(cover):
                make_cover(cover, b)
            data = build_epub(b, min(b["fileSizeKb"], 4200), cover)
        elif kind == "CBX":
            data = build_cbz(b, self.cache)
        else:
            data = build_pdf(b, self.cache)
        self.send_response(200)
        self.send_header("Content-Type", "application/octet-stream")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        chunk = 64 * 1024
        for i in range(0, len(data), chunk):
            self.wfile.write(data[i:i + chunk])
            self.wfile.flush()
            if self.slow_kbps:
                time.sleep(chunk / 1024 / self.slow_kbps)


def make_server(port=18080, cache="/tmp/fake-grimmory", slow_kbps=700):
    os.makedirs(cache, exist_ok=True)
    Handler.cache, Handler.slow_kbps = cache, slow_kbps
    return ThreadingHTTPServer(("127.0.0.1", port), Handler)


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=18080)
    ap.add_argument("--cache", default="/tmp/fake-grimmory")
    ap.add_argument("--slow", type=int, default=700, help="download speed in KB/s (0 = unlimited)")
    a = ap.parse_args()
    srv = make_server(a.port, a.cache, a.slow)
    print(f"fake Grimmory on http://127.0.0.1:{a.port} (user: any, password: demo), {len(BOOKS)} books", flush=True)
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass
