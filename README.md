# Grimmory Ink

A KOReader plugin (`grimmory-ink.koplugin`) that turns a jailbroken Kindle (developed on a Paperwhite 3) into a front end
for a Grimmory server. It opens on its own at
KOReader start, like SimpleUI, with a touch-friendly UI drawn for e-ink.

## What it does

- **Home screen**: a mosaic of everything you are reading (with the progress stored on
  Grimmory), recently added books, shelves and the books on the device.
- **Library** with three views: *All books* (cover grid), *Series* and *Authors* (A-Z index).
  **Shelves** and **libraries** are listed on their own tab, plus a search.
- **Download on open**: a book is only downloaded when you open it (or when you explicitly ask
  for it with *Make available offline*). A progress window shows the transfer.
- **Progress sync**: sent when you close the book and when the device suspends, queued when
  offline and replayed when Wi-Fi is back. When you open a book, the plugin offers to resume at
  the position stored on the server if it is ahead of the local one.
- **Offline**: the catalogue is cached, books already on the device stay readable, the others
  are marked with a cloud.
- **Book page**: cover, summary, tags, mark as read, remove from the device.
- **KOReader stays one swipe away**: swipe down from the top (or tap the status bar) to open its
  menu on top of Grimmory.

## Screenshots

<table>
<tr><td align="center"><img src="docs/screenshots/home.png" width="240" alt="Home: reading progress, recent books, shelves"><br><sub>Home: reading progress, recent books, shelves</sub></td><td align="center"><img src="docs/screenshots/library.png" width="240" alt="Library: cover grid"><br><sub>Library: cover grid</sub></td><td align="center"><img src="docs/screenshots/series.png" width="240" alt="Series, with volumes read"><br><sub>Series, with volumes read</sub></td></tr>
<tr><td align="center"><img src="docs/screenshots/series-detail.png" width="240" alt="Series detail, resume where you stopped"><br><sub>Series detail, resume where you stopped</sub></td><td align="center"><img src="docs/screenshots/book-page.png" width="240" alt="Book page: summary, tags, state"><br><sub>Book page: summary, tags, state</sub></td><td align="center"><img src="docs/screenshots/download.png" width="240" alt="Downloaded only when you open it"><br><sub>Downloaded only when you open it</sub></td></tr>
<tr><td align="center"><img src="docs/screenshots/shelves.png" width="240" alt="Libraries and shelves"><br><sub>Libraries and shelves</sub></td><td align="center"><img src="docs/screenshots/authors.png" width="240" alt="Authors, A-Z index"><br><sub>Authors, A-Z index</sub></td><td align="center"><img src="docs/screenshots/offline.png" width="240" alt="Offline: what you can still read"><br><sub>Offline: what you can still read</sub></td></tr>
</table>

The layout adapts to the screen: on a bigger, taller screen (here a 1200 × 2000 Android tablet) it
shows more rows and bigger covers instead of stretching the same content.

<table>
<tr><td align="center"><img src="docs/screenshots/tablet-home.png" width="240" alt="Android tablet: home"><br><sub>Android tablet: home</sub></td><td align="center"><img src="docs/screenshots/tablet-library.png" width="240" alt="Android tablet: library"><br><sub>Android tablet: library</sub></td></tr>
</table>

Every title, author, cover and text in these pictures is invented: they are taken against a fake
Grimmory server (`tests/fakeserver`) by `make screenshots`, not against a real library.

## Languages

The UI follows **KOReader's language**: English, French, Portuguese, Spanish, Italian, German,
Simplified Chinese and Japanese. Any other language falls back to English (or to KOReader's own
translation for the few strings it already knows). Titles, authors and shelf names come from
Grimmory and are shown as the server sends them. See [`docs/i18n.md`](docs/i18n.md) to add a
language.

## Target

- Kindle Paperwhite 3, firmware 5.16.2.1.1, KOReader v2026.07.1 (any KOReader with the
  `WidgetContainer`/`InputContainer` API should work).
- Samsung Galaxy Tab A7 (Android, KOReader for Android): the layout adapts to the screen size and
  density, so it is not tied to the Paperwhite.
- Grimmory v3.5.1 (REST API `app/*`).

## Installation

- **From KOReader**, with a plugin store such as [Storefront](https://github.com/ultimatejimmy/storefront.koplugin)
  (once the repository is listed there): search for *Grimmory Ink*.
- **From a release**: download `grimmory-ink.koplugin.zip` from the
  [Releases](../../releases) page and extract it into KOReader's `plugins/` folder
  (`koreader/plugins/` on a Kindle or Kobo, `/sdcard/koreader/plugins/` on Android).
- **From the sources**, with the Kindle mounted over USB and KOReader closed:

```sh
make install        # copies the plugin to $KINDLE (default /run/media/$USER/Kindle) and verifies it
```

`make zip` builds `dist/grimmory-ink.koplugin.zip`.

Grimmory Ink uses its own names everywhere (plugin folder, Lua module folder `grimmory_ink/`,
settings in `settings/grimmory_ink.lua`), so it can be installed next to other Grimmory plugins. If
you used the earlier version of this plugin, its `settings/grimmory.lua` is copied once to the new
file so your connection is kept (the old file is left untouched). Remove the old
`koreader/plugins/grimmory.koplugin` folder from the device if it is the earlier version of this
plugin, otherwise both would run.

Then, in KOReader: **Tools → Grimmory Ink → Server connection**, enter the address, username and
password. The plugin then opens at every KOReader start (this can be switched off in the
plugin's settings). A gesture can also be bound to the **Open Grimmory** action.

## Development

```sh
make check          # syntax of every Lua file
make test           # unit tests (LuaJIT, fake server, no KOReader needed), incl. translations
make kotest         # full scenario in the REAL desktop KOReader (virtual screen), writes blocked
KOTEST_LANG=ja make kotest   # same, with KOReader set to another language
```

`make screenshots` plays a scenario against a **fake Grimmory server** (`tests/fakeserver/server.py`,
standard library plus ImageMagick for the generated covers) with an invented catalogue, and saves a
picture of every screen. You can also run the server by hand and point the plugin at it
(`python3 tests/fakeserver/server.py --port 18080`, then `http://127.0.0.1:18080`, any user,
password `demo`) to try the plugin without a Grimmory instance.

Test credentials go in `.env` (never committed, see `.env.example`). `make kotest` needs
KOReader for desktop and `xvfb`, and talks to the real server **read-only**: the progress and
status writes are replaced by recorders.

The architecture, the routes used and the open points are described in
[`docs/architecture.md`](docs/architecture.md).

## Status

Feature complete and used on a Kindle Paperwhite 3. Validated in the desktop KOReader (same
version as the Kindle) on a virtual 1072 × 1448 screen against a real server: lists, download
then opening of an EPUB, a comic (CBZ) and a PDF, progress, resume at the server position,
offline mode, KOReader menu and exit.

Open points: see the end of [`docs/architecture.md`](docs/architecture.md).

## License

[MIT](LICENSE). Grimmory Ink is an independent project and is not affiliated with, or endorsed by,
the Grimmory project; it only talks to a Grimmory server through its public REST API.
