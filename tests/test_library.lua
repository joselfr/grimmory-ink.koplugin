local H = require("helpers")
local json = require("json")
local Client = require("grimmory_ink/client")
local Library = require("grimmory_ink/library")
local Store = require("grimmory_ink/store")

--- Assembles a test library: fake server, fake files, in-memory storage.
local function setup(routes, opts)
    opts = opts or {}
    local fs = H.fs()
    local server = H.server(routes, fs)
    local kv, cache = H.kv(), H.kv()
    local store = Store.new(kv, cache, function() return H.NOW end)
    local client = Client.new{
        base_url = "https://srv.test", username = "reader", password = "secret",
        transport = server.transport, json = json, now = function() return H.NOW end, fs = fs,
    }
    local lib = Library.new{
        client = client, store = store, fs = fs, books_dir = "/books/Grimmory", now = function() return H.NOW end,
        is_supported = opts.is_supported or function(ext) return ext ~= "cbr" end,
    }
    return lib, server, store, fs
end

local function books_route(items)
    return { method = "GET", pattern = "/api/v1/app/books%?", respond = function() return H.page(items) end }
end

test("books: keeps only the useful fields and caches", function()
    local lib, server, store = setup({ books_route({ H.book(1), H.book(2) }) })
    local items, meta = lib:books({ sort = "title", dir = "asc" })
    eq(#items, 2)
    eq(meta.source, "network")
    eq(items[1].description, nil)
    eq(items[1].isbn13, nil)
    eq(items[1].title, "Book 1")
    truthy(store:cache_get("books?dir=asc&sort=title"), "snapshot in cache")
end)

test("books: walks through all pages", function()
    local pages = { H.page({ H.book(1), H.book(2) }, true), H.page({ H.book(3) }, false) }
    local n = 0
    local lib = setup({ { method = "GET", pattern = "/api/v1/app/books%?", respond = function() n = n + 1; return pages[n] end } })
    eq(#lib:books({}), 3)
end)

test("books: falls back to the cache when the server is unreachable", function()
    local lib, server = setup({ books_route({ H.book(1) }) })
    lib:books({ sort = "title" })
    server.down = true
    local items, meta = lib:books({ sort = "title" })
    eq(#items, 1)
    eq(meta.source, "cache")
    eq(meta.stale, true)
    eq(meta.cached_at, H.NOW)
end)

test("books: no cache fallback on an authentication error", function()
    local lib, server = setup({ { pattern = "/api/v1/app/books", respond = function() return { code = 403, headers = {}, body = "" } end } })
    lib.store:cache_put("books?sort=title", { { id = 1 } })
    local items, e = lib:books({ sort = "title" })
    eq(items, nil)
    eq(e.kind, "auth")
end)

test("books: offline mode = cache only, no network call", function()
    local lib, server = setup({ books_route({ H.book(1) }) })
    lib:books({})
    local calls = #server.calls
    local items, meta = lib:books({}, true)
    eq(#items, 1)
    eq(meta.source, "cache")
    eq(#server.calls, calls)
end)

test("books: offline without cache = 'offline' error", function()
    local lib = setup({})
    local items, e = lib:books({}, true)
    eq(items, nil)
    eq(e.kind, "offline")
end)

test("series_books: sorted by volume number", function()
    local lib = setup({ { method = "GET", pattern = "/api/v1/app/series/.-/books", respond = function()
        return H.page({ H.book(3, { seriesNumber = 3 }), H.book(1, { seriesNumber = 1 }), H.book(2, { seriesNumber = 2 }) })
    end } })
    local items = lib:series_books("Foundation Cycle")
    eq({ items[1].id, items[2].id, items[3].id }, { 1, 2, 3 })
end)

test("shelves: regular shelves then magic ones, with the magic flag", function()
    local lib = setup({
        { method = "GET", pattern = "/api/v1/app/shelves/magic", respond = function() return H.ok({ { id = 9, name = "Recent", bookCount = 4 } }) end },
        { method = "GET", pattern = "/api/v1/app/shelves", respond = function() return H.ok({ { id = 1, name = "To read", bookCount = 12 } }) end },
    })
    local items = lib:shelves()
    eq(#items, 2)
    eq(items[1].magic, false)
    eq(items[2].magic, true)
    eq(items[2].name, "Recent")
end)

test("path_for: safe name author - title [id].ext in the download folder", function()
    local lib = setup({})
    local path = lib:path_for(H.book(7, { title = 'The "Title": special/?', authors = { "A. B" }, primaryFileName = "x.EPUB" }))
    eq(path, "/books/Grimmory/A. B - The _Title__ special__ [7].epub")
end)

test("ensure_local: downloads into the folder then records the book", function()
    local lib, server, store, fs = setup({ { method = "GET", pattern = "/api/v1/books/5/download", respond = function() return { code = 200, headers = {}, size = 4096 } end } })
    local book = H.book(5)
    eq(lib:is_local(book), false)
    local path, downloaded = lib:ensure_local(book)
    eq(downloaded, true)
    eq(fs.files[path], 4096)
    eq(fs.files[path .. ".part"], nil)
    eq(lib:is_local(book), true)
    local entry = store:get_download(5)
    eq(entry.file_id, 1005)
    eq(entry.file_type, "EPUB")
    eq(entry.size, 4096)
    eq(entry.downloaded_at, H.NOW)
end)

test("ensure_local: a book already present is not downloaded again", function()
    local lib, server = setup({ { pattern = "/download", respond = function() return { code = 200, headers = {} } end } })
    local book = H.book(5)
    lib:ensure_local(book)
    local calls = server.count("/download")
    local _, downloaded = lib:ensure_local(book)
    eq(downloaded, false)
    eq(server.count("/download"), calls)
end)

test("ensure_local: if the file disappeared, the book is downloaded again", function()
    local lib, server, store, fs = setup({ { pattern = "/download", respond = function() return { code = 200, headers = {} } end } })
    local book = H.book(5)
    local path = lib:ensure_local(book)
    fs.files[path] = nil
    eq(lib:is_local(book), false)
    local _, downloaded = lib:ensure_local(book)
    eq(downloaded, true)
end)

test("ensure_local: unsupported format, no network call", function()
    local lib, server = setup({})
    local path, e = lib:ensure_local(H.book(8, { primaryFileName = "bd.cbr", primaryFileType = "CBX" }))
    eq(path, nil)
    eq(e.kind, "unsupported")
    eq(#server.calls, 0)
end)

test("ensure_local: server error, nothing is recorded", function()
    local lib, server, store, fs = setup({ { pattern = "/download", respond = function() return { code = 500, headers = {} } end } })
    local path, e = lib:ensure_local(H.book(5))
    eq(path, nil)
    eq(e.kind, "server")
    eq(store:get_download(5), nil)
    eq(fs.files["/books/Grimmory/Author 5 - Book 5 [5].epub.part"], nil)
end)

test("ensure_local: folder not accessible", function()
    local lib, server, store, fs = setup({})
    fs.mkdir_fails = true
    local _, e = lib:ensure_local(H.book(5))
    eq(e.kind, "io")
    eq(#server.calls, 0)
end)

test("remove_local: deletes the file and the entry", function()
    local lib, server, store, fs = setup({ { pattern = "/download", respond = function() return { code = 200, headers = {} } end } })
    local book = H.book(5)
    local path = lib:ensure_local(book)
    lib:remove_local(5)
    eq(fs.files[path], nil)
    eq(store:get_download(5), nil)
end)

test("downloaded: forgets books whose file disappeared, most recent first", function()
    local lib, server, store, fs = setup({ { pattern = "/download", respond = function() return { code = 200, headers = {} } end } })
    local t = H.NOW
    lib.now = function() t = t + 10; return t end
    local p1 = lib:ensure_local(H.book(1))
    local p2 = lib:ensure_local(H.book(2))
    local p3 = lib:ensure_local(H.book(3))
    fs.files[p2] = nil
    local list = lib:downloaded()
    eq({ list[1].id, list[2].id }, { 3, 1 })
    eq(store:get_download(2), nil)
end)

test("remove_finished: removes only finished books", function()
    local lib, server, store, fs = setup({ { pattern = "/download", respond = function() return { code = 200, headers = {}, size = 1000 } end } })
    lib:ensure_local(H.book(1)); lib:ensure_local(H.book(2))
    store:update_download(1, { finished = true })
    local count, freed = lib:remove_finished()
    eq(count, 1)
    eq(freed, 1000)
    eq(store:get_download(1), nil)
    truthy(store:get_download(2))
end)

test("percent: always Grimmory's progress, even if a local progress is waiting to be sent", function()
    local lib, server, store = setup({})
    local book = H.book(5, { readProgress = 10 })
    eq(lib:percent(book), 10)
    store:queue_progress(5, { snap = { percent = 42 }, ts = H.NOW })
    eq(lib:percent(book), 10)
end)

test("ensure_cover: downloads the thumbnail once then reuses it", function()
    local lib, server, store, fs = setup({ { pattern = "/thumbnail", respond = function() return { code = 200, headers = {}, size = 900 } end } })
    local path = lib:ensure_cover(H.book(4), "/cache/covers")
    eq(path, "/cache/covers/4.jpg")
    eq(lib:ensure_cover(H.book(4), "/cache/covers"), "/cache/covers/4.jpg")
    eq(server.count("/thumbnail"), 1)
end)

test("store: the cache evicts the oldest snapshots", function()
    local kv, cache = H.kv(), H.kv()
    local t = 0
    local store = Store.new(kv, cache, function() t = t + 1; return t end)
    for i = 1, 45 do store:cache_put("k" .. i, { i }) end
    eq(store:cache_get("k1"), nil)
    truthy(store:cache_get("k45"))
    local n = 0
    for _ in pairs(cache:get("snapshots")) do n = n + 1 end
    eq(n, 40)
end)

test("store: find_by_path finds the book of a local file", function()
    local store = Store.new(H.kv(), H.kv())
    store:set_download(12, { path = "/books/x.epub", file_id = 1 })
    eq((store:find_by_path("/books/x.epub")), 12)
    eq(store:find_by_path("/books/autre.epub"), nil)
end)

test("libraries: id and name only, counters from filter-options, empty libraries hidden", function()
    local lib, server = setup({
        { method = "GET", pattern = "/api/v1/libraries", respond = function()
            return H.ok({ { id = 1, name = "BD", paths = { { id = 1, path = "/books/bd" } }, watch = true },
                { id = 2, name = "Books", paths = { { path = "/books/ebooks" } } }, { id = 5, name = "Unsorted" } })
        end },
        { method = "GET", pattern = "/api/v1/app/filter-options", respond = function()
            return H.ok({ libraries = { { name = "1:BD", count = 75 }, { name = "2:Livres", count = 6 } } })
        end },
    })
    local items = lib:libraries()
    eq(#items, 2)
    eq(items[1], { id = 1, name = "BD", bookCount = 75, library = true })
    eq(items[2].bookCount, 6)
    eq(items[1].paths, nil, "server paths are not kept")
end)

test("libraries: if the counters are unavailable, the list is still shown", function()
    local lib = setup({ { method = "GET", pattern = "/api/v1/libraries", respond = function() return H.ok({ { id = 1, name = "BD" } }) end } })
    local items = lib:libraries()
    eq(#items, 1)
    eq(items[1].bookCount, nil)
end)

test("books of a library: libraryId filter", function()
    local lib, server = setup({ { method = "GET", pattern = "/api/v1/app/books%?", respond = function() return H.page({ H.book(1) }) end } })
    lib:library_books({ id = 3, name = "Manga" })
    truthy(server:last("/api/v1/app/books?").url:find("libraryId=3", 1, true))
end)
