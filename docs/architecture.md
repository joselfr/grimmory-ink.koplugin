# Architecture

KOReader plugin for a **Grimmory v3.5.1** server, targeting a Kindle Paperwhite 3
(KOReader v2026.07.1, LuaJIT).

## Layers

```
grimmory-ink.koplugin/
├── _meta.lua              name and description (no `name` key, it is obsolete)
├── main.lua               KOReader glue: menu, reader events, login dialog, start-up
└── grimmory_ink/
    ├── app.lua            UI controller: views, navigation, data loading, actions
    ├── layout.lua         screen layouts, written into a display list
    ├── draw.lua           display list (drawing operations + touch regions)
    ├── screen.lua         KOReader widget: replays the display list, forwards touches
    ├── library.lua        catalogue + offline cache, local state, download on open
    ├── progress.lua       progress upload / queue / read
    ├── store.lua          persistent state: downloads, upload queue, catalogue cache
    ├── client.lua         Grimmory REST client (tokens, pagination, files)
    ├── transport.lua      KOReader HTTP (socket.http, ltn12, socketutil)
    ├── settings.lua       persistent settings (LuaSettings)
    ├── i18n.lua           language detection and translation lookup
    ├── i18n/<lang>.lua    one translation table per language (fr pt es it de zh ja)
    └── util.lua           URL encoding, display formats, file names
tests/                     LuaJIT tests: fake server, fake files, no KOReader needed
tests/ko/                  full scenario played in the real desktop KOReader
```

**Splitting rule.** Only `main.lua`, `screen.lua`, `transport.lua` and `settings.lua`
`require` KOReader modules. Everything else receives its dependencies at construction time
(transport, JSON, file system, clock, platform callbacks, dialogs) and therefore runs on the PC
with `make test`.

## The UI: a display list

The screens are not built from KOReader's `Menu`. Each screen is a **display list**: a sequence
of drawing operations (`fill`, `stroke`, `text`, `image`, `icon`, `circle`, `line`, `invert`)
and **touch regions**, expressed in mock-up units and scaled to the device.

**Screen sizes.** One mock-up unit is 1/150 inch (`dpi / 150` pixels), so elements keep the same
physical size on every screen; on the Paperwhite 3 (300 dpi) that is 2 px per unit, i.e. the
original 536 × 724 units. The logical width `d.mw` is kept between 400 and 700 units (beyond that
the content is zoomed rather than stretched) and `d.mh` follows the aspect ratio. Layouts never
use absolute x positions: they anchor on `d.mw` (right edge, centre) and size themselves from
`d.mh`. The number of columns follows the width, and on a short screen the covers shrink or the
least important blocks (recently added, shelves, summary, second button) give way. The
`screen size` tests in `tests/test_layout.lua` render every screen on nine sizes and check that
nothing leaves the display or covers the navigation bar.

1. `app.lua` decides which view is shown and loads its data.
2. `layout.lua` turns the view and its data into a display list (`draw.lua`).
3. `screen.lua` replays the list on KOReader's frame buffer and maps a touch to the action of
   the topmost region under the finger.

Because the display list is plain data, the layouts are unit-tested without KOReader, and the
real rendering is checked with screenshots in the desktop KOReader (`make kotest`).

Views: home, library (all / series / authors), shelves & libraries, search, book page, series
detail, on-device list, settings, plus two overlays (download progress, busy). A five-tab
navigation bar (Home, Library, Shelves, Search, Settings) is drawn at the bottom. A book or
series page keeps the tab of the screen it came from.

## Start-up and leaving

- **Auto-open.** At KOReader start (and when a reader closes) the Grimmory screen is stacked on
  the next tick, before the file manager is first painted. The file manager is built **without
  listing its folder** (deferred listing, the technique SimpleUI uses): if it shows for a
  split second it is empty instead of showing the file list. The listing is filled in if
  Grimmory cannot open or when the Grimmory screen is closed.
- **KOReader menu.** Swiping down from the top of the screen, or tapping the status bar, opens
  KOReader's own menu on top of Grimmory.
- **Exiting.** KOReader quits when its window stack is empty, so the Grimmory screen closes as
  soon as the file manager closes (`Grimmory:onCloseWidget`). Without it, *Exit* in KOReader's
  menu would leave the Grimmory screen alone on the stack and KOReader would never stop.

## Transport contract

```
request({ method, url, headers, body, timeouts })  -> { code, headers, body, error }
download({ url, headers, path, on_progress })      -> { code, headers, error }
```

`code` is the HTTP status; on a network failure it is absent and `error` holds the message.
Client errors are classified: `config`, `network`, `auth`, `not_found`, `server`, `http`,
`decode`, `io` (and `unsupported`, `offline` on the library side).

## Authentication

- `POST /api/v1/auth/login` → `{accessToken, refreshToken, expires, isDefaultPassword}`.
  `expires` is a timestamp in **milliseconds**; the token lives for 2 h.
- `POST /api/v1/auth/refresh` `{refreshToken}`.
- The access token stays in memory; only the refresh token is persisted. It is renewed 60 s
  before it expires, retried once after a 401, and the client falls back to a login if the
  refresh is refused.
- The password is stored in clear text in `settings/grimmory_ink.lua` (see "Open points").

## Routes used

| Use | Route | Notes |
|---|---|---|
| Books | `GET /api/v1/app/books` | Pages of **at most 50**. `sort` ∈ addedOn, title, seriesName, lastReadTime; `dir` asc/desc; filters `status[]`, `authors[]`, `series[]`, `shelfId`, `libraryId`, `search`. |
| Series | `GET /api/v1/app/series` | `bookCount`, `booksRead`, `seriesTotal`, `authors[]`, `coverBooks`. |
| Books of a series | `GET /api/v1/app/series/{name}/books` | Paginated. |
| Authors | `GET /api/v1/app/authors` | `bookCount`. The `authors=` filter of `/app/books` gives the books. |
| Shelves | `GET /api/v1/app/shelves`, `/shelves/magic` | Plain arrays; books through `shelfId` or `/shelves/magic/{id}/books`. |
| Libraries | `GET /api/v1/libraries` | Names; counters come from `GET /api/v1/app/filter-options` (`"id:Name"` entries). |
| Detail / summary | `GET /api/v1/app/books/{id}` | `description` (HTML), `categories`. |
| Download | `GET /api/v1/books/{id}/download` | No partial resume (`Range` is ignored). |
| Cover | `GET /api/v1/media/book/{id}/thumbnail` | **Token required**. |
| Progress | `GET`/`PUT /api/v1/app/books/{id}/progress` | See below. |
| Status | `PUT /api/v1/app/books/{id}/status` `{status}` | `READ`, `READING`, `UNREAD`... |

Not used: `GET /api/v1/app/libraries` (returns **HTTP 500** on the tested server),
`/app/books/continue-reading` and `/recently-added` (they return a single item; `/app/books`
with a sort and a filter is used instead).

## Download on open

`Library:ensure_local` downloads the main file into
`<KOReader home>/Grimmory/Author - Title [id].ext` through a `.part` file renamed at the end: a
book only appears locally when it is complete. The format is checked **before** downloading
(`DocumentRegistry:hasProvider`). The book entry (`file_id`, `file_type`, path, size) is
remembered so the Grimmory book can be found again from a file opened in the reader.

## Progress

A percentage from **0 to 100** (KOReader's `getLastPercent()` is a 0-1 fraction and is
converted). Body of the `PUT`:

- always `fileProgress { bookFileId, progressPercent }`;
- CBX: `cbxProgress { page, percentage }`; PDF: `pdfProgress { page, percentage }`;
  EPUB: `epubProgress { percentage }` (no CFI).

**Reading it back** (what the screens display, always Grimmory's value): the percentage of the
format block (`cbx/pdf/epubProgress`) wins; otherwise the KOReader sync value
(`koreaderProgress.percentage`, a 0-1 fraction, multiplied by 100); otherwise the general
`readProgress` field.

Events: `onCloseDocument` and `onSuspend` send the progress (or queue it when offline);
`onNetworkConnected` replays the queue; `onReaderReady` reads the server position and offers
"Resume at X%" if it is at least 1% ahead of the local position, unless a more recent local
position is waiting to be sent. A definitive refusal by the server (400, 403) is not queued
again.

## Tests

Three levels, from the fastest to the most realistic:

1. `make test`: client, library, progress, layouts and controller with fake components.
2. `make kotest`: runs the **real desktop KOReader** (`koreader-bin`, same version as the
   Kindle) on a virtual `Xvfb` screen of 1072 × 1448 at 300 ppi, with a throw-away data folder
   (`KO_HOME`). The `tests/ko/kotest.koplugin` driver plays the scenario against **the real
   server** and takes screenshots. `update_progress` and `set_status` are replaced by
   recorders: no write is ever sent.
3. Trying it on the device.

The `kotest` scenario covers: plugin loading, auto-open at start, the KOReader menu on top of
Grimmory, library grid and paging, series, authors, series detail, a volume page (the path of a
past crash), book page, real download then opening of an **EPUB**, a **CBZ comic** and a
**PDF**, position with page number, progress upload on close (body checked), resume at the
server position, return to Grimmory after reading, shelves, search, the on-device list,
offline home, settings, and exiting KOReader.

## Open points

1. **Display speed on the Paperwhite 3** (e-ink refresh, many text widgets per repaint) is only
   judged by use; the desktop run does not measure it.
2. **Progress writes are not validated against the server by the test suite**: the body matches
   the OpenAPI schema and is checked against a fake server and in the real KOReader, but the
   scenario never sends a `PUT`.
3. **Clear-text password** on the device: keeping only the refresh token would be better.
4. **EPUB without CFI**: the position sent is a percentage; Grimmory's web reader may not land
   exactly on the same spot.
5. **List screens show the general progress field**: only the book page and the home mosaic ask
   the server for the exact format-block percentage (one request per book).
6. **`.cbr` files**: KOReader declares a reader, but real support on the Kindle is not verified.
7. The download window has **no cancel button** yet.
