-- Layouts: we read the display list (operations and touch regions), without KOReader.
local Draw = require("grimmory_ink/draw")
local Layout = require("grimmory_ink/layout")
local util = require("grimmory_ink/util")

local function ctx_for(opts)
    opts = opts or {}
    local d = Draw.new(opts.w or 1072, opts.h or 1448, opts.dpi)
    local covers = opts.covers or {}
    return {
        d = d, _ = function(s) return s end, T = util.template,
        status = { time = "09:41", battery = 74, online = opts.online ~= false },
        online = opts.online ~= false,
        active = opts.active or "home",
        cover_path = function(id) return covers[id] end,
        is_local = function(b) return b.is_local == true end,
        percent = function(b) return util.visible_percent(b.readProgress) end,
        supported = function(b) return b.ext ~= "cbr", b.ext end,
    }, d
end

local function texts(d)
    local out = {}
    for _, op in ipairs(d.ops) do
        if op.k == "text" and op.text ~= "" then out[#out + 1] = op.text end
    end
    return out
end

local function has_text(d, wanted)
    for _, t in ipairs(texts(d)) do
        if t == wanted then return true end
    end
    return false
end

local function actions(d, t)
    local out = {}
    for _, h in ipairs(d.hits) do
        if h.action.t == t then out[#out + 1] = h.action end
    end
    return out
end

local function books(n, extra)
    local list = {}
    for i = 1, n do
        local b = { id = i, title = "Livre " .. i, authors = { "Auteur " .. i }, ext = "epub", fileSizeKb = 2048 }
        for k, v in pairs(extra or {}) do b[k] = v end
        list[i] = b
    end
    return list
end

test("scale: 536 mock-up units = the screen width", function()
    local d = Draw.new(1072, 1448)
    eq(d.s, 2)
    eq(d.mh, 724)
    local x, y, w, h = d:rect(10, 20, 100, 50)
    eq({ x, y, w, h }, { 20, 40, 200, 100 })
end)

test("touch regions: the last one added has priority", function()
    local d = Draw.new(536, 724)
    d:hit(0, 0, 100, 100, { t = "bas" })
    d:hit(10, 10, 20, 20, { t = "haut" })
    eq(d:hit_at(15, 15).t, "haut")
    eq(d:hit_at(80, 80).t, "bas")
    eq(d:hit_at(300, 300), nil)
    d:clear_hits()
    eq(d:hit_at(15, 15), nil)
end)

test("home: sections, bottom nav and touch regions", function()
    local ctx, d = ctx_for()
    Layout.home(ctx, { reading = { { id = 7, title = "Foundation", authors = { "Asimov" }, readProgress = 62 } }, reading_pcts = { [7] = 62 },
        recent = books(5), shelves = { { id = 1, name = "To read", bookCount = 12 } }, local_count = 2, local_size_kb = 5000 })
    truthy(has_text(d, "Grimmory"))
    truthy(has_text(d, "CONTINUE READING"))
    truthy(has_text(d, "RECENTLY ADDED"), "upper case")
    truthy(has_text(d, "SHELVES"))
    truthy(has_text(d, "Foundation"))
    eq(#actions(d, "nav"), 5)
    eq(#actions(d, "book") >= 6, true)
    truthy(has_text(d, "12 books"))
    truthy(has_text(d, "On device"))
    eq(#actions(d, "downloads"), 1)
    eq(#actions(d, "quit"), 0, "no close cross")
end)

test("accueil : rien en cours", function()
    local ctx, d = ctx_for()
    Layout.home(ctx, { recent = {}, shelves = {}, local_count = 0, local_size_kb = 0 })
    truthy(has_text(d, "Nothing in progress. Pick a book in the library."))
    truthy(has_text(d, "0 books · 0 KB"))
end)

test("home: a missing cover is requested, an available one is drawn", function()
    local ctx, d = ctx_for({ covers = { [1] = "/c/1.jpg" } })
    Layout.home(ctx, { recent = books(2), shelves = {}, local_count = 0, local_size_kb = 0 })
    local images = 0
    for _, op in ipairs(d.ops) do if op.k == "image" then images = images + 1 end end
    eq(images, 1)
    eq(d.meta.cover_ids, { 2 })
end)

test("offline home: banner, sections and upload queue", function()
    local ctx, d = ctx_for({ online = false })
    Layout.home(ctx, { sync_text = "", recent = {}, local_books = books(2), cloud_books = books(1), queue = { { title = "1984" } },
        local_count = 2, local_size_kb = 100 })
    truthy(has_text(d, "Wi-Fi is off. Books already on the device remain readable."))
    truthy(has_text(d, "AVAILABLE OFFLINE"))
    truthy(has_text(d, "NEED WI-FI"))
    truthy(has_text(d, "Progress of “1984”"))
    eq(#actions(d, "wifi"), 1)
    eq(#actions(d, "sync"), 1)
end)

test("library: 3-column grid, 6 books per page, pagination", function()
    local ctx, d = ctx_for({ active = "library" })
    Layout.library(ctx, { tab = "all", items = books(20), page = 1 })
    eq(d.meta.page_count, 4) -- 20 books / 6 per page
    eq(#actions(d, "book"), 6)
    truthy(has_text(d, "20 books"))
    truthy(has_text(d, "Page 1 of 4"))
    eq(#actions(d, "page"), 1) -- page 1: only "next"
    eq(actions(d, "page")[1].d, 1)
    eq(#actions(d, "tab"), 3)
end)

test("library: last page, and an out-of-range page is brought back within limits", function()
    local ctx, d = ctx_for({ active = "library" })
    Layout.library(ctx, { tab = "all", items = books(20), page = 99 })
    eq(d.meta.page, 4)
    eq(#actions(d, "book"), 2)
    eq(actions(d, "page")[1].d, -1)
end)

test("library: singular agreement (1 book vs 0 books)", function()
    local ctx, d = ctx_for({ active = "library" })
    Layout.library(ctx, { tab = "all", items = books(1), page = 1 })
    truthy(has_text(d, "1 book"))
end)

test("library: cloud book, local book and unreadable book", function()
    local ctx, d = ctx_for({ active = "library" })
    Layout.library(ctx, { tab = "all", page = 1, items = {
        { id = 1, title = "Nuage", authors = { "A" }, ext = "epub" },
        { id = 2, title = "Local", authors = { "B" }, ext = "epub", is_local = true, readProgress = 40 },
        { id = 3, title = "Rar", authors = { "C" }, ext = "cbr" },
    } })
    local circles = 0
    for _, op in ipairs(d.ops) do if op.k == "circle" then circles = circles + 1 end end
    truthy(circles >= 4, "cloud badges drawn")
    truthy(has_text(d, "unreadable format"))
end)

test("series: rows, progress and regions", function()
    local ctx, d = ctx_for({ active = "library" })
    local series = {}
    for i = 1, 8 do
        series[i] = { seriesName = "Series " .. i, bookCount = 3, booksRead = 1, authors = { "X" }, coverBooks = { { bookId = i * 10 } } }
    end
    Layout.library(ctx, { tab = "series", items = series, page = 1 })
    eq(d.meta.page_count, 2) -- 5 rows per page
    eq(#actions(d, "series"), 5)
    truthy(has_text(d, "1 of 3 read"))
    truthy(has_text(d, "X · 3 volumes"))
    eq(d.meta.cover_ids[1], 10)
end)

test("authors: section letters, A-Z index and page jump", function()
    local ctx, d = ctx_for({ active = "library" })
    local authors = {}
    for _, name in ipairs({ "Abel Baker", "Alice", "Bruno", "Émile", "Zoé" }) do
        authors[#authors + 1] = { id = #authors + 1, name = name, bookCount = 1 }
    end
    Layout.library(ctx, { tab = "authors", items = authors, page = 1 })
    truthy(has_text(d, "A"))
    truthy(has_text(d, "É"), "accented section letter")
    truthy(has_text(d, "AB"), "initials")
    truthy(has_text(d, "1 book"))
    truthy(d.meta.letter_page["Z"] ~= nil)
    eq(#actions(d, "letter"), 1)
    eq(#actions(d, "author"), 5)
end)

test("authors: a letter is never alone at the bottom of a page", function()
    local ctx, d = ctx_for({ active = "library", h = 700 })
    local authors = {}
    for i = 1, 40 do authors[i] = { id = i, name = string.char(64 + (i % 26) + 1) .. "uteur" .. i, bookCount = i } end
    table.sort(authors, function(a, b) return a.name < b.name end)
    Layout.library(ctx, { tab = "authors", items = authors, page = 1 })
    truthy(d.meta.page_count > 1)
    for page = 1, d.meta.page_count do
        local c, dd = ctx_for({ active = "library", h = 700 })
        Layout.library(c, { tab = "authors", items = authors, page = page })
        -- each page shows at least one author
        truthy(#actions(dd, "author") >= 1, "page " .. page)
    end
end)

test("book page: cloud state, download button and actions", function()
    local ctx, d = ctx_for({ active = "library" })
    local b = { id = 5, title = "Foundation", authors = { "Isaac Asimov" }, ext = "epub", fileSizeKb = 2048, seriesName = "Cycle", seriesNumber = 1 }
    Layout.book(ctx, { book = b, ext = "EPUB", tags = { "Science fiction" }, summary = "A summary." })
    truthy(has_text(d, "Foundation"))
    truthy(has_text(d, "Isaac Asimov"))
    truthy(has_text(d, "Cycle · volume 1"))
    truthy(has_text(d, "Science fiction"))
    truthy(has_text(d, "Not on the device yet. It will be downloaded when you open it."))
    truthy(has_text(d, "Download and read (2.0 MB)"))
    truthy(has_text(d, "Make available offline"))
    truthy(has_text(d, "A summary."))
    eq(#actions(d, "open"), 1)
    eq(#actions(d, "offline"), 1)
    eq(#actions(d, "mark_read"), 1)
    eq(#actions(d, "back"), 1)
    eq(#actions(d, "summary"), 1)
    eq(#actions(d, "cover"), 1)
end)

test("book page: the author is placed below the title depending on its length", function()
    local function author_y(title)
        local ctx, d = ctx_for()
        Layout.book(ctx, { book = { id = 1, title = title, authors = { "An Author" }, ext = "epub" }, ext = "EPUB" })
        for _, op in ipairs(d.ops) do
            if op.k == "text" and op.text == "An Author" then return op.y end
        end
    end
    truthy(author_y("Short") < author_y("A title much longer than the width available for a single line"))
end)

test("local book in progress: Resume at x% and removal", function()
    local ctx, d = ctx_for()
    local b = { id = 5, title = "Livre", authors = {}, ext = "epub", is_local = true, readProgress = 62 }
    Layout.book(ctx, { book = b, ext = "EPUB", pct = 62 })
    truthy(has_text(d, "Resume at 62%"))
    truthy(has_text(d, "Remove from device"))
    eq(#actions(d, "remove"), 1)
end)

test("book page: unreadable format", function()
    local ctx, d = ctx_for()
    Layout.book(ctx, { book = { id = 5, title = "BD", authors = {}, ext = "cbr" }, ext = "CBR" })
    truthy(has_text(d, "Cannot read"))
end)

test("series detail: numbered volumes, pagination and resume button", function()
    local ctx, d = ctx_for({ active = "library" })
    local tomes = {}
    for i = 1, 10 do tomes[i] = { id = i, title = "Tome " .. i, authors = {}, seriesNumber = i, ext = "epub", fileSizeKb = 1024 } end
    local s = { seriesName = "Cycle", bookCount = 10, booksRead = 3, authors = { "A" }, coverBooks = {} }
    Layout.series(ctx, { series = s, books = tomes, page = 1, next_book = tomes[4] })
    truthy(d.meta.page_count > 1)
    truthy(has_text(d, "Resume: volume 4"))
    truthy(has_text(d, "Mark the whole series as read"))
    truthy(has_text(d, "3 of 10 read"))
    truthy(has_text(d, "A · 10 volumes"))
    eq(#actions(d, "mark_series"), 1)
    truthy(#actions(d, "book") >= 1)
end)

test("shelves: regular then magic", function()
    local ctx, d = ctx_for({ active = "shelves" })
    Layout.shelves(ctx, { shelves = { { id = 1, name = "To read", bookCount = 12 }, { id = 2, name = "Recent", bookCount = 1, magic = true } } })
    truthy(has_text(d, "MY SHELVES"))
    truthy(has_text(d, "MAGIC SHELVES"))
    truthy(has_text(d, "12 books"))
    truthy(has_text(d, "1 book"))
    eq(#actions(d, "shelf"), 2)
end)

test("settings: sections, checkboxes and pagination", function()
    local ctx, d = ctx_for({ active = "settings" })
    local items = {}
    for i = 1, 14 do
        items[#items + 1] = { kind = "check", label = "Option " .. i, on = i % 2 == 0, h = 42, action = { t = "toggle", key = "k" .. i } }
    end
    Layout.settings(ctx, { items = items, page = 1, connected = true })
    truthy(d.meta.page_count > 1)
    truthy(has_text(d, "Connected"))
    truthy(#actions(d, "toggle") >= 1)
end)

test("download window: steps, progress, and it hides the regions below", function()
    local ctx, d = ctx_for()
    Layout.home(ctx, { recent = books(2), shelves = {}, local_count = 0, local_size_kb = 0 })
    local before = #d.hits
    truthy(before > 0)
    Layout.overlay_download(ctx, { book = { id = 1, title = "X" }, title = "Opening “X”", subtitle = "A · 2 MB", progress = 0.4,
        caption = "1 MB of 2 MB", steps = { { label = "Connection", state = "done" }, { label = "Download", state = "active" }, { label = "Opening", state = "todo" } } })
    eq(#d.hits, 0)
    truthy(has_text(d, "Opening “X”"))
    truthy(has_text(d, "1 MB of 2 MB"))
end)

test("smaller screen: the layout adapts to the height", function()
    local ctx, d = ctx_for({ w = 600, h = 800, active = "library" })
    Layout.library(ctx, { tab = "all", items = books(30), page = 1 })
    truthy(d.mh > 700 and d.mh < 760)
    truthy(d.meta.page_count >= 1)
end)

test("util: accented upper case, plural, zero size", function()
    eq(util.upper("étagères à lire ç œuvre"), "ÉTAGÈRES À LIRE Ç ŒUVRE")
    eq(util.upper("benötigen größe"), "BENÖTIGEN GRÖßE", "German; ß is left alone")
    eq(util.upper("niño señor ação coração"), "NIÑO SEÑOR AÇÃO CORAÇÃO")
    eq(util.upper("più città Äpfel"), "PIÙ CITTÀ ÄPFEL")
    eq(util.upper("5 ÷ 2 ü"), "5 ÷ 2 Ü", "the division sign is not a letter")
    eq(util.upper("日本語 abc"), "日本語 ABC", "CJK is untouched")
    eq(util.format_size_kb(0), "0 KB")
    eq(util.format_size_kb(nil), "?")
end)

test("book page: no empty bar for an unstarted book, Reading if the status says so", function()
    local function bars(d) local n = 0; for _, op in ipairs(d.ops) do if op.k == "stroke" and op.h <= 20 then n = n + 1 end end; return n end
    local ctx, d = ctx_for()
    Layout.book(ctx, { book = { id = 1, title = "A", authors = {}, ext = "epub" }, ext = "EPUB", pct = nil, status = "UNREAD" })
    truthy(has_text(d, "Not read yet"))
    local ctx2, d2 = ctx_for()
    Layout.book(ctx2, { book = { id = 1, title = "A", authors = {}, ext = "epub" }, ext = "EPUB", pct = nil, status = "READING" })
    truthy(has_text(d2, "Reading"))
    local ctx3, d3 = ctx_for()
    Layout.book(ctx3, { book = { id = 1, title = "A", authors = {}, ext = "epub" }, ext = "EPUB", pct = 29.04, status = "READING" })
    truthy(has_text(d3, "29% read"))
    truthy(bars(d3) > bars(d), "a progress bar only appears when there is progress")
end)

test("shelves: the Libraries section comes first, with the counters", function()
    local ctx, d = ctx_for({ active = "shelves" })
    Layout.shelves(ctx, { shelves = { { id = 1, name = "BD", bookCount = 75, library = true }, { id = 2, name = "Livres", bookCount = 1, library = true },
        { id = 7, name = "Favoris", bookCount = 3 } } })
    truthy(has_text(d, "LIBRARIES"))
    truthy(has_text(d, "MY SHELVES"))
    truthy(has_text(d, "75 books"))
    truthy(has_text(d, "1 book"))
    eq(#actions(d, "shelf"), 3)
    local y_lib, y_shelf
    for _, op in ipairs(d.ops) do
        if op.k == "text" and op.text == "LIBRARIES" then y_lib = op.y end
        if op.k == "text" and op.text == "MY SHELVES" then y_shelf = op.y end
    end
    truthy(y_lib < y_shelf, "libraries are above the shelves")
end)

test("status bar: a centred arrow indicates the swipe down", function()
    local ctx, d = ctx_for()
    Layout.home(ctx, { recent = {}, shelves = {}, local_books = {}, cloud_books = {} })
    local n = 0
    for _, op in ipairs(d.ops) do
        if op.k == "line" and op.y1 < 20 * d.s and math.abs((op.x1 + op.x2) / 2 - d.w / 2) < 12 * d.s then n = n + 1 end
    end
    eq(n, 2)
end)

test("home: reading mosaic, progress under each cover, everything fits on screen", function()
    local ctx, d = ctx_for({ active = "home" })
    local reading, pcts = {}, {}
    for i = 1, 4 do reading[i] = { id = 100 + i, title = "Reading " .. i, authors = { "A" } }; pcts[100 + i] = 10 * i end
    local recent = {}
    for i = 1, 5 do recent[i] = { id = 200 + i, title = "Recent " .. i, authors = {} } end
    Layout.home(ctx, { reading = reading, reading_pcts = pcts, reading_more = true, recent = recent,
        shelves = { { id = 1, name = "To read", bookCount = 3 } }, local_count = 2, local_size_kb = 2000 })
    for i = 1, 4 do truthy(has_text(d, "Reading " .. i)) end
    truthy(has_text(d, "10%")); truthy(has_text(d, "40%"))
    truthy(has_text(d, "See all"))
    eq(#actions(d, "reading_all"), 1)
    -- no content goes below the navigation bar
    local nav_top = d.mh - 64
    for _, op in ipairs(d.ops) do
        if op.k == "text" and op.text and (op.text == "On device" or op.text == "To read") then
            truthy(op.y + op.h <= nav_top * d.s + 1, "row \"" .. op.text .. "\" visible above the navigation")
        end
    end
end)

----------------------------------------------------------------------
-- Every screen size: nothing leaves the screen, nothing covers the navigation bar
----------------------------------------------------------------------

local SCREENS = {
    { "Kindle PW3 (300 dpi)", 1072, 1448, 300 },
    { "desktop window", 941, 1146, 160 },
    { "short desktop window", 941, 566, 160 },
    { "Kindle basic (167 dpi)", 600, 800, 167 },
    { "small e-reader (212 dpi)", 758, 1024, 212 },
    { "Kobo Libra (300 dpi)", 1264, 1680, 300 },
    { "tablet (224 dpi)", 1200, 1920, 224 },
    { "no density known", 800, 1000, nil },
    { "landscape", 1448, 1072, 300 },
}

local function full_data()
    local reading, pcts, recent = {}, {}, {}
    for i = 1, 8 do reading[i] = { id = 100 + i, title = "A rather long reading title " .. i, authors = { "A" } }; pcts[100 + i] = 10 * i end
    for i = 1, 12 do recent[i] = { id = 200 + i, title = "Recent " .. i, authors = {} } end
    return { reading = reading, reading_pcts = pcts, reading_more = true, recent = recent,
        shelves = { { id = 1, name = "To read", bookCount = 3 } }, local_count = 2, local_size_kb = 2000,
        local_books = books(6, { is_local = true }), cloud_books = books(5),
        queue = { { title = "One" }, { title = "Two" }, { title = "Three" } } }
end

local function render_all(opts)
    local out = {}
    local function add(name, fn)
        local ctx, d = ctx_for(opts)
        local ok, err = pcall(fn, ctx)
        out[#out + 1] = { name = name, d = d, ok = ok, err = err }
    end
    local series = { seriesName = "Une très longue série", authors = { "Auteur" }, bookCount = 12, booksRead = 3,
        coverBooks = { { bookId = 1 }, { bookId = 2 }, { bookId = 3 } } }
    local many_series, many_authors = {}, {}
    for i = 1, 40 do
        many_series[i] = { seriesName = "Series " .. i, authors = { "A" }, bookCount = 5, booksRead = 2, coverBooks = {} }
        many_authors[i] = { name = "Author " .. i, bookCount = i }
    end
    add("home", function(ctx) Layout.home(ctx, full_data()) end)
    add("home (empty)", function(ctx) Layout.home(ctx, { reading = {}, recent = {}, shelves = {} }) end)
    add("library grid", function(ctx) Layout.library(ctx, { tab = "all", items = books(40), page = 1 }) end)
    add("library series", function(ctx) Layout.library(ctx, { tab = "series", items = many_series, page = 1 }) end)
    add("library authors", function(ctx) Layout.library(ctx, { tab = "authors", items = many_authors, page = 1 }) end)
    add("book (cloud)", function(ctx)
        Layout.book(ctx, { book = { id = 7, title = "A long book title that needs several lines to be displayed", authors = { "Auteur" },
            seriesName = "Série", seriesNumber = 2, ext = "epub", fileSizeKb = 4096 }, tags = { "SF", "Aventure", "Classique" },
            ext = "epub", summary = "Résumé", pct = 40 })
    end)
    add("series detail", function(ctx) Layout.series(ctx, { series = series, books = books(12), page = 1 }) end)
    add("shelves", function(ctx)
        local shelves = {}
        for i = 1, 14 do shelves[i] = { id = i, name = "Shelf " .. i, bookCount = i } end
        Layout.shelves(ctx, { shelves = shelves })
    end)
    add("settings", function(ctx)
        local items = {}
        for i = 1, 12 do items[i] = { kind = "row", label = "Option " .. i, value = "valeur", h = 52 } end
        Layout.settings(ctx, { items = items, connected = true, page = 1 })
    end)
    add("download window", function(ctx)
        Layout.home(ctx, full_data())
        Layout.overlay_download(ctx, { book = { id = 1, title = "T" }, title = "Titre", subtitle = "epub",
            steps = { { label = "a", state = "done" }, { label = "b", state = "active" }, { label = "c", state = "todo" } },
            progress = 0.4, caption = "40 %" })
    end)
    add("busy window", function(ctx) Layout.overlay_busy(ctx, "Loading...") end)
    return out
end

for _, scr in ipairs(SCREENS) do
    local name, w, h, dpi = scr[1], scr[2], scr[3], scr[4]
    test("screen size " .. name .. ": no screen leaves the display or covers the navigation bar", function()
        for _, online in ipairs({ true, false }) do
            for _, r in ipairs(render_all({ w = w, h = h, dpi = dpi, online = online })) do
                local where = string.format("%s%s", r.name, online and "" or " (offline)")
                truthy(r.ok, where .. ": " .. tostring(r.err))
                local d = r.d
                truthy(d.mw >= 399 and d.mh >= 559, where .. ": logical size " .. d.mw .. " x " .. d.mh)
                truthy(d.mw <= 601 or d.mh <= 561, where .. ": too wide for its height, " .. d.mw .. " x " .. d.mh)
                local nav_top = (d.mh - 64) * d.s
                local overlay = r.name:find("window")
                for i, op in ipairs(d.ops) do
                    if op.x and op.w then
                        truthy(op.x >= -1 and op.x + op.w <= d.w + 1, string.format("%s: op %d (%s) leaves the width", where, i, op.k))
                        truthy(op.y >= -1 and op.y + op.h <= d.h + 1, string.format("%s: op %d (%s) leaves the height", where, i, op.k))
                        if not overlay and d.meta.content_from and i >= d.meta.content_from then
                            truthy(op.y + op.h <= nav_top + 1, string.format("%s: op %d (%s %s) covers the navigation bar",
                                where, i, op.k, tostring(op.text or "")))
                        end
                    end
                end
            end
        end
    end)
end

test("big screen (tablet 1200x2000, 240 dpi): the home fills the height, the grid gets bigger covers", function()
    local function count(d, k) local n = 0 for _, op in ipairs(d.ops) do if op.k == k then n = n + 1 end end return n end
    local ctx, d = ctx_for({ w = 1200, h = 2000, dpi = 240 })
    local data = full_data()
    data.recent = {}
    for i = 1, 24 do data.recent[i] = { id = 300 + i, title = "Recent " .. i, authors = {} } end
    data.shelves = {}
    for i = 1, 5 do data.shelves[i] = { id = i, name = "Shelf " .. i, bookCount = i } end
    Layout.home(ctx, data)
    eq(d.mw, 600)
    truthy(#actions(d, "book") >= 12, "more than a single row of books: " .. #actions(d, "book"))
    -- the content goes down to the bottom of the usable area, no big empty space
    local low = 0
    for i = d.meta.content_from, #d.ops do
        local op = d.ops[i]
        if op.y and op.h then low = math.max(low, op.y + op.h) end
    end
    truthy(low > (d.mh - 64 - 160) * d.s, "less than one row of covers left empty: " .. low / d.s .. " of " .. d.mh)

    -- grid: the covers grow with the columns (108 units on a Kindle)
    local ctx2, d2 = ctx_for({ w = 1200, h = 2000, dpi = 240, active = "library" })
    Layout.library(ctx2, { tab = "all", items = books(60), page = 1 })
    local widest = 0
    for _, h in ipairs(d2.hits) do
        if h.action.t == "book" then widest = math.max(widest, h.w / d2.s) end
    end
    truthy(widest > 140, "cover width " .. widest)

    -- Kindle: the grid keeps its 6 books per page
    local ctx3, d3 = ctx_for({ w = 1072, h = 1448, dpi = 300, active = "library" })
    Layout.library(ctx3, { tab = "all", items = books(20), page = 1 })
    eq(#actions(d3, "book"), 6)
end)
