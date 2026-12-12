--- Library logic: catalogue (with offline cache), local state of books
--- and download on open. No dependency on KOReader.
--
-- Injected dependencies:
--   client        Grimmory client (grimmory_ink/client.lua)
--   store         persistent state (grimmory_ink/store.lua)
--   fs            { exists(path), size(path), mkdir_p(path), remove(path) }
--   books_dir     download folder
--   is_supported  function(extension) -> boolean  (can KOReader read this format?)
--   now           clock in seconds

local util = require("grimmory_ink/util")

local Library = {}
Library.__index = Library

local MAX_PAGES = 40 -- 40 pages of 50 = 2000 items per list, safeguard

-- Fields kept for display and cache (the server returns many more).
local BOOK_FIELDS = {
    "id", "title", "authors", "seriesName", "seriesNumber", "readStatus", "readProgress",
    "primaryFileId", "primaryFileType", "primaryFileName", "fileSizeKb",
    "coverUpdatedOn", "lastReadTime", "addedOn", "pageCount",
}

local function compact_book(b)
    local out = {}
    for _, k in ipairs(BOOK_FIELDS) do
        out[k] = b[k]
    end
    return out
end

local function compact_series(s)
    local covers = {}
    for i, cb in ipairs(s.coverBooks or {}) do
        if i > 3 then break end
        covers[i] = { bookId = cb.bookId, seriesNumber = cb.seriesNumber }
    end
    return {
        seriesName = s.seriesName, bookCount = s.bookCount, booksRead = s.booksRead,
        seriesTotal = s.seriesTotal, authors = s.authors, coverBooks = covers,
    }
end

local function compact_author(a)
    return { id = a.id, name = a.name, bookCount = a.bookCount }
end

local function compact_shelf(s, magic)
    return { id = s.id, name = s.name, bookCount = s.bookCount, magic = magic or false }
end

function Library.new(opts)
    assert(opts.client and opts.store and opts.fs and opts.books_dir, "missing dependencies")
    local self = setmetatable({}, Library)
    self.client = opts.client
    self.store = opts.store
    self.fs = opts.fs
    self.books_dir = opts.books_dir
    self.is_supported = opts.is_supported or function() return true end
    self.now = opts.now or os.time
    return self
end

----------------------------------------------------------------------
-- Catalogue with cache fallback
----------------------------------------------------------------------

--- Loads a list: network first, cache on network or server failure.
-- @param kind     cache key prefix ("books", "series"...)
-- @param params   parameters (part of the cache key)
-- @param loader   function() -> items | nil, err   (already compacted)
-- @param offline  true: do not touch the network, read the cache only
-- @return items, meta  where meta = { source = "network"|"cache", stale, cached_at }
function Library:_load(kind, params, loader, offline)
    local cache_key = kind .. "?" .. util.encode_query(params)
    if not offline then
        local items, e = loader()
        if items then
            self.store:cache_put(cache_key, items)
            return items, { source = "network" }
        end
        if e and (e.kind == "network" or e.kind == "server") then
            local snap = self.store:cache_get(cache_key)
            if snap then
                return snap.items, { source = "cache", stale = true, cached_at = snap.ts, error = e }
            end
        end
        return nil, e
    end
    local snap = self.store:cache_get(cache_key)
    if snap then
        return snap.items, { source = "cache", stale = true, cached_at = snap.ts }
    end
    return nil, { kind = "offline", message = "no cached data" }
end

local function compact_all(items, fn)
    local out = {}
    for i, it in ipairs(items) do
        out[i] = fn(it)
    end
    return out
end

--- Filtered/sorted books (`params`: libraryId, shelfId, status, authors, series, sort, dir...).
function Library:books(params, offline)
    params = params or {}
    return self:_load("books", params, function()
        local raw, e = self.client:fetch_all("list_books", params, MAX_PAGES)
        if not raw then
            return nil, e
        end
        return compact_all(raw, compact_book)
    end, offline)
end

--- A single page (recently added, in progress): at most `size` items.
function Library:books_page(params, offline)
    return self:_load("page", params, function()
        local res, e = self.client:list_books(params)
        if not res then
            return nil, e
        end
        return compact_all(res.content or {}, compact_book)
    end, offline)
end

function Library:series(offline)
    return self:_load("series", {}, function()
        local raw, e = self.client:fetch_all("list_series", {}, MAX_PAGES)
        if not raw then
            return nil, e
        end
        return compact_all(raw, compact_series)
    end, offline)
end

function Library:series_books(name, offline)
    return self:_load("series_books", { name = name }, function()
        local raw, e = self.client:paginate(function(q)
            return self.client:series_books(name, q)
        end, {}, MAX_PAGES)
        if not raw then
            return nil, e
        end
        local items = compact_all(raw, compact_book)
        table.sort(items, function(a, b)
            return (a.seriesNumber or 0) < (b.seriesNumber or 0)
        end)
        return items
    end, offline)
end

function Library:authors(offline)
    return self:_load("authors", {}, function()
        local raw, e = self.client:fetch_all("list_authors", {}, MAX_PAGES)
        if not raw then
            return nil, e
        end
        return compact_all(raw, compact_author)
    end, offline)
end

--- Regular shelves then magic shelves, in a single list.
function Library:shelves(offline)
    return self:_load("shelves", {}, function()
        local shelves, e = self.client:list_shelves({})
        if not shelves then
            return nil, e
        end
        local out = compact_all(shelves, function(s) return compact_shelf(s, false) end)
        local magic = self.client:list_magic_shelves({})
        for _, s in ipairs(magic or {}) do
            out[#out + 1] = compact_shelf(s, true)
        end
        return out
    end, offline)
end

--- Non-empty libraries with their book count. Only the id and name are kept
--- (the server also returns its folder paths, which are not needed here).
function Library:libraries(offline)
    return self:_load("libraries", {}, function()
        local libs, e = self.client:list_libraries()
        if not libs then
            return nil, e
        end
        local counts, have_counts = {}, false
        local options = self.client:filter_options()
        for _i, entry in ipairs(options and options.libraries or {}) do
            have_counts = true
            -- counters use the format "id:Name"
            local id = tonumber((entry.name or ""):match("^(%d+):"))
            if id then counts[id] = entry.count end
        end
        local out = {}
        for _i, l in ipairs(libs) do
            -- missing from the counters = empty (when counters are available)
            local count = counts[l.id]
            if have_counts and count == nil then count = 0 end
            if count == nil or count > 0 then
                out[#out + 1] = { id = l.id, name = l.name, bookCount = count, library = true }
            end
        end
        table.sort(out, function(a, b) return a.id < b.id end)
        return out
    end, offline)
end

function Library:library_books(library, offline)
    return self:books({ libraryId = library.id, sort = "title", dir = "asc" }, offline)
end

function Library:shelf_books(shelf, offline)
    if shelf.magic then
        return self:_load("magic_books", { id = shelf.id }, function()
            local raw, e = self.client:paginate(function(q)
                return self.client:magic_shelf_books(shelf.id, q)
            end, {}, MAX_PAGES)
            if not raw then
                return nil, e
            end
            return compact_all(raw, compact_book)
        end, offline)
    end
    return self:books({ shelfId = shelf.id, sort = "title", dir = "asc" }, offline)
end

----------------------------------------------------------------------
-- Local state of a book
----------------------------------------------------------------------

--- Extension of the main file: from its name, otherwise from its type.
function Library:extension(book)
    local ext = util.extension(book.primaryFileName)
    if ext then
        return ext
    end
    local by_type = { EPUB = "epub", PDF = "pdf", CBX = "cbz", FB2 = "fb2", MOBI = "mobi", AZW3 = "azw3" }
    return by_type[book.primaryFileType] or "bin"
end

--- True if KOReader can open this format. Otherwise, a readable reason.
function Library:supported(book)
    local ext = self:extension(book)
    if self.is_supported(ext) then
        return true
    end
    return false, ext
end

--- Local path (existing or planned) of a book's main file.
function Library:path_for(book)
    local dl = self.store:get_download(book.id)
    if dl then
        return dl.path
    end
    local author = book.authors and book.authors[1]
    local base = util.sanitize_filename((author and (author .. " - ") or "") .. (book.title or "livre"), 80)
    return string.format("%s/%s [%s].%s", self.books_dir, base, tostring(book.id), self:extension(book))
end

function Library:is_local(book)
    local dl = self.store:get_download(book.id)
    return dl ~= nil and self.fs.exists(dl.path)
end

--- Progress to display: always Grimmory's (list value; the book page and the home
--- screen replace it with the exact percentage from the format block).
function Library:percent(book)
    return tonumber(book.readProgress)
end

--- Downloads the book if it is not already on the device.
-- @return path, downloaded  (downloaded = true if a download took place)  | nil, err
function Library:ensure_local(book, on_progress)
    if self:is_local(book) then
        return self.store:get_download(book.id).path, false
    end
    local ok, reason = self:supported(book)
    if not ok then
        return nil, { kind = "unsupported", message = "format ." .. tostring(reason) .. " non pris en charge" }
    end
    local made, mkdir_err = self.fs.mkdir_p(self.books_dir)
    if not made then
        return nil, { kind = "io", message = mkdir_err or "download folder is not accessible" }
    end
    local path = self:path_for(book)
    local done, err = self.client:download_book(book.id, path, on_progress)
    if not done then
        return nil, err
    end
    self.store:set_download(book.id, {
        path = path,
        title = book.title,
        authors = book.authors,
        file_id = book.primaryFileId,
        file_type = book.primaryFileType,
        size = self.fs.size(path),
        downloaded_at = self.now(),
    })
    return path, true
end

function Library:remove_local(book_id)
    local dl = self.store:get_download(book_id)
    if dl then
        self.fs.remove(dl.path)
        self.store:remove_download(book_id)
    end
    return true
end

--- Books present on the device, most recent first. Forgets those whose file has disappeared.
function Library:downloaded()
    local list = {}
    for id, dl in pairs(self.store:downloads()) do
        if self.fs.exists(dl.path) then
            list[#list + 1] = {
                id = tonumber(id) or id, title = dl.title, authors = dl.authors, path = dl.path,
                size = dl.size, downloaded_at = dl.downloaded_at or 0, finished = dl.finished,
                file_type = dl.file_type,
            }
        else
            self.store:remove_download(id)
        end
    end
    table.sort(list, function(a, b)
        return a.downloaded_at > b.downloaded_at
    end)
    return list
end

function Library:storage_used()
    local total = 0
    for _, b in ipairs(self:downloaded()) do
        total = total + (b.size or 0)
    end
    return total
end

--- Removes books marked as finished from the device; returns the number removed and the bytes freed.
function Library:remove_finished()
    local count, freed = 0, 0
    for _, b in ipairs(self:downloaded()) do
        if b.finished then
            freed = freed + (b.size or 0)
            self:remove_local(b.id)
            count = count + 1
        end
    end
    return count, freed
end

--- Cover thumbnail: downloaded once, then reused.
function Library:ensure_cover(book, cover_dir)
    local path = string.format("%s/%s.jpg", cover_dir, tostring(book.id))
    if self.fs.exists(path) then
        return path
    end
    local made, mkdir_err = self.fs.mkdir_p(cover_dir)
    if not made then
        return nil, { kind = "io", message = mkdir_err or "cache folder is not accessible" }
    end
    local done, err = self.client:download_thumbnail(book.id, path)
    if not done then
        return nil, err
    end
    return path
end

return Library
