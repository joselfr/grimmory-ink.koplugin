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

`make kotest` replays a full scenario in the desktop KOReader on a virtual screen and saves a
screenshot of every screen (home, library grid, series, authors, book page, shelves, offline...) in
its work folder (`/tmp/grimmory-kotest/out`). They are not shipped in this repository because they
show the covers of a real library: run it against your own server to see them.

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
