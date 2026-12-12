-- UI controller: navigation, loading, opening a book, actions.
local H = require("helpers")
local json = require("json")
local App = require("grimmory_ink/app")
local Client = require("grimmory_ink/client")
local Library = require("grimmory_ink/library")
local Progress = require("grimmory_ink/progress")
local Store = require("grimmory_ink/store")

local BOOKS = {
    H.book(1, { title = "Foundation", seriesName = "Foundation Cycle", seriesNumber = 1, readProgress = 62, readStatus = "READING" }),
    H.book(2, { title = "Dune", authors = { "Frank Herbert" } }),
    H.book(3, { title = "A comic", primaryFileType = "CBX", primaryFileName = "bd.cbr" }),
}

local function routes()
    return {
        { method = "GET", pattern = "/api/v1/app/series/.-/books", respond = function()
            return H.page({ H.book(11, { title = "Volume 2", seriesNumber = 2 }), H.book(10, { title = "Volume 1", seriesNumber = 1, readProgress = 40 }) })
        end },
        { method = "GET", pattern = "/api/v1/app/series", respond = function()
            return H.page({ { seriesName = "Zebra", bookCount = 2, booksRead = 1, coverBooks = { { bookId = 91 } } },
                { seriesName = "Alpha", bookCount = 3, booksRead = 0, coverBooks = { { bookId = 92 }, { bookId = 93 } } } })
        end },
        { method = "GET", pattern = "/api/v1/app/authors", respond = function()
            return H.page({ { id = 1, name = "Isaac Asimov", bookCount = 3 }, { id = 2, name = "Alice", bookCount = 1 } })
        end },
        { method = "GET", pattern = "/api/v1/libraries", respond = function()
            return H.ok({ { id = 1, name = "BD", paths = { { path = "/x" } } }, { id = 2, name = "Books" } })
        end },
        { method = "GET", pattern = "/api/v1/app/filter-options", respond = function()
            return H.ok({ libraries = { { name = "1:BD", count = 75 }, { name = "2:Livres", count = 6 } } })
        end },
        { method = "GET", pattern = "/api/v1/app/shelves/magic", respond = function() return H.ok({}) end },
        { method = "GET", pattern = "/api/v1/app/shelves", respond = function() return H.ok({ { id = 4, name = "To read", bookCount = 2 } }) end },
        { method = "GET", pattern = "/api/v1/app/books/%d+$", respond = function()
            return H.ok({ id = 1, description = "<p>A &amp; summary</p>", categories = { "Science fiction", "Novel", "Classic", "Other" } })
        end },
        { method = "GET", pattern = "/api/v1/app/books%?", respond = function(req)
            if req.url:find("search=", 1, true) then return H.page({ BOOKS[2] }) end
            return H.page(BOOKS)
        end },
        { method = "GET", pattern = "/download", respond = function() return { code = 200, headers = {}, size = 4000000 } end },
        { method = "GET", pattern = "/thumbnail", respond = function() return { code = 200, headers = {}, size = 900 } end },
        { method = "PUT", pattern = "/status", respond = function() return { code = 200, headers = {}, body = "" } end },
        { method = "PUT", pattern = "/progress", respond = function() return { code = 200, headers = {}, body = "" } end },
    }
end

local function setup(opts)
    opts = opts or {}
    local fs = H.fs()
    local server = H.server(opts.routes or routes(), fs)
    local kv, cache = H.kv(), H.kv()
    if opts.configured ~= false then
        kv:set("base_url", "https://srv.test"); kv:set("username", "reader"); kv:set("password", "x")
    end
    local store = Store.new(kv, cache, function() return H.NOW end)
    local client = Client.new{ base_url = "https://srv.test", username = "reader", password = "secret",
        transport = server.transport, json = json, now = function() return H.NOW end, fs = fs }
    local lib = Library.new{ client = client, store = store, fs = fs, books_dir = "/books/Grimmory", now = function() return H.NOW end,
        is_supported = function(ext) return ext ~= "cbr" end }
    local progress = Progress.new{ client = client, store = store, now = function() return H.NOW end }
    local c = { server = server, store = store, fs = fs, lib = lib, settings = kv, opened = {}, infos = {}, confirms = {},
        online = opts.online ~= false, online_runs = 0, scheduled = {}, repaints = 0, overlays = {}, closed = 0 }
    local dialogs = {
        info = function(text, timeout) c.infos[#c.infos + 1] = text end,
        confirm = function(text, ok_text, cb) c.confirms[#c.confirms + 1] = { text = text, ok = cb } end,
        input = function(title, hint, cb) c.input_cb = cb; c.input_title = title end,
        text = function(title, body) c.text_shown = { title, body } end,
        image = function(path) c.image_shown = path end,
    }
    local app
    local platform = {
        open_menu = function() c.menu_opened = (c.menu_opened or 0) + 1 end,
        status = function() return { time = "09:41", battery = 80, online = c.online } end,
        is_online = function() return c.online end,
        run_online = function(fn) c.online_runs = c.online_runs + 1; if c.grant ~= false then c.online = true; fn() end end,
        schedule = function(_, fn) c.scheduled[#c.scheduled + 1] = fn end,
        repaint = function() c.repaints = c.repaints + 1 end,
        force_repaint = function()
            if app.overlay and app.overlay.kind == "download" then
                c.overlays[#c.overlays + 1] = { progress = app.overlay.progress, caption = app.overlay.caption }
            end
        end,
        open_file = function(path) c.opened[#c.opened + 1] = path end,
        close = function() c.closed = c.closed + 1 end,
        choose_dir = function(cur, cb) cb("/mnt/us/Autre") end,
        show_login = function() c.login_shown = true end,
        logout = function() c.logged_out = true end,
        books_dir = function() return "/books/Grimmory" end,
        cover_dir = "/cache/covers",
        log = { warn = function() end, err = function(_, e) c.errors = (c.errors or 0) + 1 end },
    }
    app = App.new{ library = lib, store = store, progress = progress, settings = kv, size = function() return 1072, 1448 end,
        platform = platform, dialogs = dialogs }
    c.app = app
    --- Runs the scheduled tasks (covers).
    function c.run_scheduled()
        local guard = 0
        while #c.scheduled > 0 and guard < 50 do
            guard = guard + 1
            table.remove(c.scheduled, 1)()
        end
    end
    --- Taps the first region whose action satisfies pred.
    function c.tap(pred)
        local list = app:list()
        for i = #list.hits, 1, -1 do
            local h = list.hits[i]
            if pred(h.action) then
                return app:tap(h.x + math.floor(h.w / 2), h.y + math.floor(h.h / 2))
            end
        end
        error("no matching touch region")
    end
    return c
end

local function info_has(c, fragment)
    for _, t in ipairs(c.infos) do
        if t:find(fragment, 1, true) then return true end
    end
    return false
end

test("start not configured: settings and message", function()
    local c = setup({ configured = false })
    c.app:start()
    eq(c.app.view.name, "settings")
    truthy(info_has(c, "Enter the server, username and password first"))
end)

test("start: home loaded (in progress, recent, shelves)", function()
    local c = setup()
    c.app:start()
    eq(c.app.view.name, "home")
    local data = c.app:home_data()
    eq(data.reading[1].title, "Foundation")
    eq(#data.recent, 3)
    eq(data.shelves[1].name, "To read")
    truthy(#c.app:list().hits > 5)
end)

test("home: data is not reloaded on every repaint", function()
    local c = setup()
    c.app:start()
    c.app:list()
    local calls = #c.server.calls
    c.app:invalidate(); c.app:list(); c.app:invalidate(); c.app:list()
    eq(#c.server.calls, calls)
end)

test("navigation: library, series, sorted authors", function()
    local c = setup()
    c.app:start()
    c.tap(function(a) return a.t == "nav" and a.to == "library" end)
    eq(c.app.view.tab, "all")
    eq(#c.app.view.items, 3)
    c.tap(function(a) return a.t == "tab" and a.to == "series" end)
    eq(c.app.view.tab, "series")
    eq(c.app.view.items[1].seriesName, "Alpha")
    c.tap(function(a) return a.t == "tab" and a.to == "authors" end)
    eq(c.app.view.items[1].name, "Alice")
end)

test("book page: cleaned summary and at most three categories", function()
    local c = setup()
    c.app:start()
    c.app:nav("library")
    c.tap(function(a) return a.t == "book" and a.book.title == "Foundation" end)
    eq(c.app.view.name, "book")
    eq(c.app.view.summary, "A & summary")
    eq(c.app.view.tags, { "Science fiction", "Novel", "Classic" })
    eq(c.app.view.ext, "EPUB")
end)

test("back: returns to the previous list", function()
    local c = setup()
    c.app:start()
    c.app:nav("library")
    c.tap(function(a) return a.t == "book" end)
    c.tap(function(a) return a.t == "back" end)
    eq(c.app.view.name, "library")
end)

test("open a cloud book: progress window, download then opening", function()
    local c = setup()
    c.app:start()
    local book = BOOKS[2]
    c.app:open_book(book)
    eq(c.server:count("/download"), 1)
    eq(#c.opened, 1)
    eq(c.opened[1], "/books/Grimmory/Frank Herbert - Dune [2].epub")
    eq(c.closed, 1, "the Grimmory screen is closed before reading")
    truthy(#c.overlays >= 1, "the progress window was shown")
    eq(c.overlays[1].progress, 0)
    eq(c.app.overlay, nil)
end)

test("open a book already local: no download", function()
    local c = setup()
    c.lib:ensure_local(BOOKS[2])
    local before = c.server:count("/download")
    c.app:open_book(BOOKS[2])
    eq(c.server:count("/download"), before)
    eq(#c.opened, 1)
end)

test("unsupported format: message, no download", function()
    local c = setup()
    c.app:open_book(BOOKS[3])
    truthy(info_has(c, ".cbr"))
    eq(c.server:count("/download"), 0)
    eq(#c.opened, 0)
end)

test("offline and book missing: Wi-Fi is requested before downloading", function()
    local c = setup({ online = false })
    c.grant = false
    c.app:open_book(BOOKS[2])
    eq(c.online_runs, 1)
    eq(c.server:count("/download"), 0)
    eq(#c.opened, 0)
end)

test("offline then Wi-Fi granted: download then opening", function()
    local c = setup({ online = false })
    c.app:open_book(BOOKS[2])
    eq(c.server:count("/download"), 1)
    eq(#c.opened, 1)
end)

test("download error: message and no opening", function()
    local c = setup({ routes = { { pattern = "/download", respond = function() return { code = 500, headers = {} } end } } })
    c.app:open_book(BOOKS[2])
    truthy(info_has(c, "error"))
    eq(#c.opened, 0)
    eq(c.app.overlay, nil)
end)

test("make available offline: downloads without opening", function()
    local c = setup()
    c.app:start()
    c.app:download_only(BOOKS[2])
    eq(c.lib:is_local(BOOKS[2]), true)
    eq(#c.opened, 0)
    truthy(info_has(c, "available offline"))
end)

test("remove a book: confirmation then deletion", function()
    local c = setup()
    c.lib:ensure_local(BOOKS[2])
    c.app:start()
    c.app:remove_local(BOOKS[2])
    eq(c.lib:is_local(BOOKS[2]), true, "nothing before the confirmation")
    c.confirms[1].ok()
    eq(c.lib:is_local(BOOKS[2]), false)
end)

test("on device: list, then removal updates the list", function()
    local c = setup()
    c.lib:ensure_local(BOOKS[2]); c.lib:ensure_local(BOOKS[1])
    c.app:start()
    c.tap(function(a) return a.t == "downloads" end)
    eq(c.app.view.downloads, true)
    eq(#c.app.view.items, 2)
    c.app:remove_local(BOOKS[2])
    c.confirms[1].ok()
    eq(#c.app.view.items, 1)
end)

test("covers: downloaded in batches in the background then screen repainted", function()
    local c = setup()
    c.app:start()
    c.app:list()
    truthy(#c.scheduled >= 1, "a cover task is scheduled")
    local repaints = c.repaints
    c.run_scheduled()
    truthy(c.fs.files["/cache/covers/1.jpg"] ~= nil)
    truthy(c.repaints > repaints)
    eq(#c.app.cover_queue, 0)
end)

test("covers: a failure is not retried in a loop", function()
    local c = setup({ routes = { { pattern = "/api/v1/app/books%?", respond = function() return H.page(BOOKS) end },
        { pattern = "/thumbnail", respond = function() return { code = 404, headers = {} } end },
        { pattern = "/api/v1/app/shelves", respond = function() return H.ok({}) end } } })
    c.app:start()
    c.app:list()
    c.run_scheduled()
    local calls = c.server:count("/thumbnail")
    c.app:invalidate(); c.app:list(); c.run_scheduled()
    eq(c.server:count("/thumbnail"), calls)
end)

test("search: the input opens the results", function()
    local c = setup()
    c.app:start()
    c.tap(function(a) return a.t == "nav" and a.to == "search" end)
    eq(c.input_title, "Search")
    c.input_cb("  Dune ")
    eq(c.app.view.search, true)
    eq(#c.app.view.items, 1)
    truthy(c.server:last("/api/v1/app/books?").url:find("search=Dune", 1, true))
end)

test("author and shelf: open a filtered list", function()
    local c = setup()
    c.app:start()
    c.app:nav("library")
    c.tap(function(a) return a.t == "tab" and a.to == "authors" end)
    c.tap(function(a) return a.t == "author" and a.author.name == "Alice" end)
    truthy(c.server:last("/api/v1/app/books?").url:find("authors=Alice", 1, true))
    c.app:nav("shelves")
    c.tap(function(a) return a.t == "shelf" end)
    truthy(c.server:last("/api/v1/app/books?").url:find("shelfId=4", 1, true))
end)

test("series: sorted detail and volume to resume", function()
    local c = setup()
    c.app:start()
    c.app:nav("library")
    c.tap(function(a) return a.t == "tab" and a.to == "series" end)
    c.tap(function(a) return a.t == "series" end)
    eq(c.app.view.name, "series")
    eq(c.app.view.books[1].title, "Volume 1")
    eq(c.app.view.next_book.title, "Volume 1", "the started volume is resumed")
end)

test("mark as read: status sent, cache cleared", function()
    local c = setup()
    c.app:start()
    c.lib:ensure_local(BOOKS[2])
    c.app:nav("library")
    c.app:mark_read(BOOKS[2])
    eq(json.decode(c.server:last("/status").body), { status = "READ" })
    eq(c.store:get_download(2).finished, true)
    eq(c.store:cache_get("books?dir=asc&sort=title"), nil)
end)

test("mark a series as read: confirmation then one call per volume", function()
    local c = setup()
    c.app:start()
    c.app:nav("library")
    c.tap(function(a) return a.t == "tab" and a.to == "series" end)
    c.tap(function(a) return a.t == "series" end)
    c.tap(function(a) return a.t == "mark_series" end)
    eq(c.server:count("/status"), 0)
    c.confirms[#c.confirms].ok()
    eq(c.server:count("/status"), 2)
    truthy(info_has(c, "2 volume(s) marked as read"))
end)

test("sync: sends the queue", function()
    local c = setup()
    c.lib:ensure_local(BOOKS[2])
    c.store:queue_progress(2, { snap = { percent = 30 }, ts = H.NOW })
    c.app:start()
    c.app:sync_now()
    eq(c.store:queue_size(), 0)
    truthy(info_has(c, "Progress sent"))
end)

test("sync: nothing pending", function()
    local c = setup()
    c.app:sync_now()
    truthy(info_has(c, "No progress waiting to be sent"))
end)

test("swipe: changes page in the grid", function()
    local c = setup()
    local many = {}
    for i = 1, 20 do many[i] = H.book(i) end
    c.app.view = { name = "library", tab = "all", items = many, page = 1 }
    c.app:list()
    c.app:swipe("west")
    eq(c.app.view.page, 2)
    c.app:swipe("east")
    eq(c.app.view.page, 1)
    c.app:swipe("east")
    eq(c.app.view.page, 1)
end)

test("A-Z index: jumps to the letter's page", function()
    local c = setup()
    local authors = {}
    for i = 1, 60 do authors[i] = { id = i, name = string.format("%s Nom%02d", string.char(65 + (i - 1) % 26), i), bookCount = 1 } end
    table.sort(authors, function(a, b) return a.name < b.name end)
    c.app.view = { name = "library", tab = "authors", items = authors, page = 1 }
    local list = c.app:list()
    truthy(list.meta.page_count > 2)
    local _, hit = list:hit_at(1060, math.floor((list.meta.index_top + list.meta.index_h * 24.5) * list.s))
    eq(hit.action.t, "letter")
    c.app:dispatch(hit.action, hit.x, hit.y + math.floor(list.meta.index_h * 24.5 * list.s) - hit.y + math.floor(list.meta.index_top * list.s) - math.floor(list.meta.index_top * list.s) + 1)
    truthy(c.app.view.page >= 1)
end)

test("settings: toggle, sign out with confirmation", function()
    local c = setup()
    c.app:start()
    c.app:nav("settings")
    eq(c.settings:get("sync_progress", true), true)
    c.tap(function(a) return a.t == "toggle" and a.key == "sync_progress" end)
    eq(c.settings:get("sync_progress", true), false)
    c.tap(function(a) return a.t == "page" and a.d == 1 end) -- the sign-out button is on page 2
    c.tap(function(a) return a.t == "logout" end)
    eq(c.logged_out, nil)
    c.confirms[#c.confirms].ok()
    eq(c.logged_out, true)
end)

test("settings: folder change and open at start", function()
    local c = setup()
    c.app:start()
    c.app:nav("settings")
    c.tap(function(a) return a.t == "choose_dir" end)
    eq(c.settings:get("books_dir"), "/mnt/us/Autre")
    c.tap(function(a) return a.t == "toggle" and a.key == "show_at_startup" end)
    eq(c.settings:get("show_at_startup", true), false)
end)

test("quit action: closes the screen", function()
    local c = setup()
    c.app:start()
    c.app:dispatch({ t = "quit" })
    eq(c.closed, 1)
end)

test("an internal error is caught: message, no crash", function()
    local c = setup()
    c.app:start()
    c.lib.series = function() error("boum") end
    c.app:nav("library")
    c.tap(function(a) return a.t == "tab" and a.to == "series" end)
    truthy(info_has(c, "internal error"))
    eq(c.app.overlay, nil)
end)

test("authentication error: dedicated message", function()
    local c = setup({ routes = { { pattern = "/api/v1/app/", respond = function() return { code = 403, headers = {} } end } } })
    c.app:start()
    c.app:nav("library")
    truthy(info_has(c, "Login refused"))
end)

test("offline: home uses the cache and the list of local books", function()
    local c = setup()
    c.app:start()                      -- fills the cache online
    c.lib:ensure_local(BOOKS[2])
    c.online = false
    c.server.down = true
    c.app:nav("home")
    local data = c.app:home_data()
    eq(#data.local_books, 1)
    eq(data.local_books[1].title, "Dune")
    truthy(#data.cloud_books >= 1)
    truthy(#c.app:list().ops > 20)
end)

test("active tab: a page keeps the tab of the list it came from", function()
    local c = setup()
    c.app:start()
    c.app:nav("shelves")
    c.tap(function(a) return a.t == "shelf" end)
    eq(c.app:active_tab(), "shelves")
    c.tap(function(a) return a.t == "book" end)
    eq(c.app:active_tab(), "shelves")
end)

test("crash regression: book -> series -> book does not loop on the active tab", function()
    local c = setup()
    c.app:start()
    c.app:nav("library")
    c.tap(function(a) return a.t == "tab" and a.to == "series" end)
    c.tap(function(a) return a.t == "series" end)          -- series detail
    eq(c.app:active_tab(), "library")
    c.tap(function(a) return a.t == "book" end)              -- page of a volume (the crash case)
    eq(c.app.view.name, "book")
    eq(c.app:active_tab(), "library")
    local list = c.app:list()                                 -- displaying must not crash
    truthy(#list.ops > 10)
    eq(c.app._error, nil)
end)

test("a page opened from home keeps the Home tab", function()
    local c = setup()
    c.app:start()
    c.tap(function(a) return a.t == "book" end)
    eq(c.app:active_tab(), "home")
end)

test("book page: progress comes from the server's format block, not the general field", function()
    local c = setup({ routes = {
        { method = "GET", pattern = "/api/v1/app/books/%d+/progress", respond = function()
            return H.ok({ readProgress = 0.0055, readStatus = "READING", epubProgress = { percentage = 29.04 } })
        end },
        { method = "GET", pattern = "/api/v1/app/books/%d+$", respond = function() return H.ok({ id = 1, description = "x", categories = {} }) end },
        { method = "GET", pattern = "/api/v1/app/books%?", respond = function() return H.page(BOOKS) end },
        { method = "GET", pattern = "/api/v1/app/shelves", respond = function() return H.ok({}) end },
    } })
    c.app:start()
    c.app:show_book(H.book(209, { title = "The Skull Island", readProgress = 0.0055, readStatus = "READING" }))
    eq(c.app.view.pct, 29.04)
    eq(c.app.view.status, "READING")
end)

test("book page: Grimmory's progress wins, even with a local progress waiting", function()
    local c = setup({ routes = {
        { method = "GET", pattern = "/api/v1/app/books/%d+/progress", respond = function() return H.ok({ readProgress = 30, epubProgress = { percentage = 30 } }) end },
        { method = "GET", pattern = "/api/v1/app/books/%d+$", respond = function() return H.ok({ id = 2, categories = {} }) end },
        { method = "GET", pattern = "/api/v1/app/books%?", respond = function() return H.page(BOOKS) end },
        { method = "GET", pattern = "/api/v1/app/shelves", respond = function() return H.ok({}) end },
    } })
    c.lib:ensure_local(BOOKS[2])
    c.store:queue_progress(2, { snap = { percent = 44 }, ts = H.NOW })
    c.app:start()
    c.app:show_book(BOOKS[2])
    eq(c.app.view.pct, 30)
end)

test("shelves: libraries are listed with the shelves, and a tap lists their books", function()
    local c = setup()
    c.app:start()
    c.app:nav("shelves")
    local names = {}
    for _, s in ipairs(c.app.view.shelves) do names[#names + 1] = s.name end
    eq(names, { "BD", "Books", "To read" })
    c.tap(function(a) return a.t == "shelf" and a.shelf.library and a.shelf.name == "BD" end)
    truthy(c.server:last("/api/v1/app/books?").url:find("libraryId=1", 1, true))
    eq(c.app:active_tab(), "shelves")
end)

test("shelves: if the libraries fail to load, the shelves are still shown", function()
    local c = setup({ routes = {
        { method = "GET", pattern = "/api/v1/libraries", respond = function() return { code = 500, headers = {} } end },
        { method = "GET", pattern = "/api/v1/app/shelves/magic", respond = function() return H.ok({}) end },
        { method = "GET", pattern = "/api/v1/app/shelves", respond = function() return H.ok({ { id = 4, name = "To read", bookCount = 2 } }) end },
        { method = "GET", pattern = "/api/v1/app/books%?", respond = function() return H.page(BOOKS) end },
    } })
    c.app:start()
    c.app:nav("shelves")
    eq(#c.app.view.shelves, 1)
    eq(c.app.view.shelves[1].name, "To read")
end)

test("KOReader menu: status bar, swipe from the top, settings button", function()
    local c = setup()
    c.app:start()
    c.tap(function(a) return a.t == "menu" end)
    eq(c.menu_opened, 1)
    c.app:swipe("south", { x = 500, y = 40 })
    eq(c.menu_opened, 2)
    c.app:swipe("south", { x = 500, y = 900 })
    eq(c.menu_opened, 2, "a swipe down in the middle of the screen does not open it")
    c.app:nav("settings")
    c.app.view.page = 2
    c.app:list()
    local found
    for _, h in ipairs(c.app:list().hits) do if h.action.t == "menu" then found = true end end
    truthy(found)
end)

test("mark as read: the book page and home update immediately", function()
    local c = setup()
    c.app:start()
    c.app:nav("library")
    c.tap(function(a) return a.t == "book" and a.book.title == "Foundation" end)
    eq(c.app.view.status, "READING")
    c.app:home_data()
    c.app:mark_read(c.app.view.book)
    eq(c.app.view.status, "READ")
    eq(c.app.view.pct, 100)
    eq(c.app.view.finished, true)
    eq(c.app._home, nil, "home is reloaded")
    local found
    for _, op in ipairs(c.app:list().ops) do if op.k == "text" and op.text == "Finished" then found = true end end
    truthy(found, "the book page shows Finished")
end)
