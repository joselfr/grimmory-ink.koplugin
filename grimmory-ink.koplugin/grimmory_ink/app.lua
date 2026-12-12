--- UI controller: navigation, data loading, actions.
--- No dependency on KOReader: everything that touches the device is injected.
--
-- Dependencies (d):
--   library, store, progress, settings   plugin modules
--   size()          -> screen width, height in pixels
--   gettext         translation (default: identity)
--   platform {
--     status()        -> { time, battery, online }
--     is_online()    -> bool
--     run_online(fn) runs fn when Wi-Fi is on (may ask for it)
--     schedule(delay, fn)
--     repaint()      requests a screen refresh
--     force_repaint() repaints immediately (during blocking work)
--     open_file(path) opens a book in the reader
--     close()        closes the screen
--     choose_dir(current, on_confirm)
--     show_login()   login form
--     logout()       erases username and password
--     books_dir()    -> download folder
--     cover_dir      cover cache folder
--     disk()         -> { used, total } in bytes, or nil
--     log            { warn, err }
--   }
--   dialogs { info(text, timeout), confirm(text, ok_text, ok_cb), input(title, hint, cb),
--             text(title, body), image(path) }

local Draw = require("grimmory_ink/draw")
local Layout = require("grimmory_ink/layout")
local Progress = require("grimmory_ink/progress")
local util = require("grimmory_ink/util")

local App = {}
App.__index = App

function App.new(d)
    local self = setmetatable({}, App)
    self.lib, self.store, self.progress, self.settings = d.library, d.store, d.progress, d.settings
    self.size = d.size
    self._ = d.gettext or function(s) return s end
    self.p = d.platform
    self.dialogs = d.dialogs
    self.log = d.platform.log or { warn = function() end, err = function() end }
    self.view = nil
    self.history = {}
    self.overlay = nil
    self._list = nil
    self.cover_queue = {}
    self.cover_failed = {}
    self.cover_pump_scheduled = false
    return self
end

function App:T(str, ...)
    return util.template(self._(str), ...)
end

----------------------------------------------------------------------
-- Rendu
----------------------------------------------------------------------

function App:invalidate()
    self._list = nil
    self.p.repaint()
end

--- Navigation tab highlighted by "ordinary" screens.
local function tab_of(v)
    if v.search then return "search" end
    if v.downloads then return "home" end
    if v.shelf then return "shelves" end
    local by_name = { home = "home", library = "library", shelves = "shelves", settings = "settings" }
    return by_name[v.name] or "home"
end

--- A book or series page keeps the tab of the screen it came from. We walk back through the history
--- to the first "ordinary" screen (a loop, not recursion: book -> series -> book).
function App:active_tab()
    local v = self.view
    local i = #self.history
    while v and (v.name == "book" or v.name == "series") do
        v = self.history[i]
        i = i - 1
    end
    if not v then
        return "library"
    end
    return tab_of(v)
end

function App:context(d)
    local lib = self.lib
    local cover_dir = self.p.cover_dir
    return {
        d = d, _ = self._, T = function(str, ...) return util.template(str, ...) end,
        status = self.p.status(),
        online = self.p.is_online(),
        active = self:active_tab(),
        cover_path = function(id)
            local path = string.format("%s/%s.jpg", cover_dir, tostring(id))
            return lib.fs.exists(path) and path or nil
        end,
        is_local = function(book) return lib:is_local(book) end,
        percent = function(book) return util.visible_percent(lib:percent(book)) end,
        supported = function(book) return lib:supported(book) end,
    }
end

--- Display list of the current screen (cached until the next invalidate).
function App:list()
    if self._list then
        return self._list
    end
    local w, h, dpi = self.size()
    local d = Draw.new(w, h, dpi)
    local v = self.view or { name = "home" }
    local ok, err = pcall(function()
        local ctx = self:context(d)
        if v.name == "home" then
            Layout.home(ctx, self:home_data())
        elseif v.name == "library" or v.name == "downloads" then
            Layout.library(ctx, v)
        elseif v.name == "book" then
            Layout.book(ctx, v)
        elseif v.name == "series" then
            Layout.series(ctx, v)
        elseif v.name == "shelves" then
            Layout.shelves(ctx, v)
        elseif v.name == "settings" then
            v.items = self:settings_items()
            v.connected = self:configured()
            Layout.settings(ctx, v)
        end
        if self.overlay then
            if self.overlay.kind == "download" then
                Layout.overlay_download(ctx, self.overlay)
            else
                Layout.overlay_busy(ctx, self.overlay.text)
            end
        end
    end)
    if not ok then
        self.log.err("Grimmory: layout error:", err)
        self._error = tostring(err)
    end
    self._list = d
    self:queue_covers(d.meta.cover_ids)
    -- the effective page may have been clamped by the layout
    if d.meta.page and v.page then v.page = d.meta.page end
    return d
end

----------------------------------------------------------------------
-- Covers: downloaded in the background, a small batch at a time
----------------------------------------------------------------------

function App:queue_covers(ids)
    self.cover_queue = {}
    local seen = {}
    for _i, id in ipairs(ids or {}) do
        if not seen[id] and not self.cover_failed[id] then
            seen[id] = true
            self.cover_queue[#self.cover_queue + 1] = id
        end
    end
    if #self.cover_queue > 0 and not self.cover_pump_scheduled then
        self.cover_pump_scheduled = true
        self.p.schedule(0.2, function() self:pump_covers() end)
    end
end

function App:pump_covers()
    self.cover_pump_scheduled = false
    if not self.p.is_online() then
        return
    end
    local fetched = 0
    while #self.cover_queue > 0 and fetched < 3 do
        local id = table.remove(self.cover_queue, 1)
        local path, err = self.lib:ensure_cover({ id = id }, self.p.cover_dir)
        if path then
            fetched = fetched + 1
        else
            self.cover_failed[id] = true
            self.log.warn("Grimmory: couverture", id, err and err.message)
            if err and err.kind == "network" then
                self.cover_queue = {} -- the network is down: no point insisting
            end
        end
    end
    if fetched > 0 then
        self:invalidate()
    end
    if #self.cover_queue > 0 then
        self.cover_pump_scheduled = true
        self.p.schedule(0.1, function() self:pump_covers() end)
    end
end

----------------------------------------------------------------------
-- Navigation
----------------------------------------------------------------------

function App:configured()
    local c = self.settings:get("base_url", "") ~= "" and self.settings:get("username", "") ~= ""
        and self.settings:get("password", "") ~= ""
    return c
end

--- Shows `text` while `fn()` runs (network work blocks the interface).
function App:busy(text, fn)
    self.overlay = { kind = "busy", text = text }
    self._list = nil
    self.p.force_repaint()
    local ok, a, b, c = pcall(fn)
    self.overlay = nil
    self._list = nil
    if not ok then
        self.log.err("Grimmory:", a)
        self.dialogs.info(self._("An internal error occurred."))
        return nil
    end
    return a, b, c
end

function App:error_text(e)
    local _ = self._
    if not e then return _("An error occurred.") end
    self.log.warn("Grimmory:", e.kind, e.code, e.message)
    local messages = {
        config = _("Incomplete settings: enter the server, username and password."),
        network = _("Server unreachable. Check the Wi-Fi and the address."),
        auth = _("Login refused. Check the username and password."),
        not_found = _("Item not found on the server."),
        server = _("The server hit an error."),
        decode = _("Unreadable server response."),
        io = _("Cannot write to the device. Check the free space."),
        offline = _("Offline: nothing is cached for this list yet."),
        unsupported = _("KOReader does not support this file format."),
    }
    return messages[e.kind] or _("Unexpected server response.")
end

--- Loads data with a waiting message and falls back to the offline cache.
-- loader(offline) -> items, meta | nil, err
function App:load(label, loader)
    local offline = not self.p.is_online()
    if offline then
        local items, meta = loader(true)
        if items then return items, meta end
        return nil, meta
    end
    local items, meta = self:busy(label, function() return loader(false) end)
    return items, meta
end

function App:go(view, push)
    if push and self.view then
        self.history[#self.history + 1] = self.view
    end
    if view.name == "home" then
        self:refresh_home()
    end
    self.view = view
    self:invalidate()
end

function App:start()
    if not self:configured() then
        self.view = { name = "settings", page = 1 }
        self:invalidate()
        self.dialogs.info(self._("Enter the server, username and password first."), 4)
        return
    end
    self.history = {}
    self:go({ name = "home" })
end

function App:back()
    local prev = table.remove(self.history)
    if prev then
        self.view = prev
        self:invalidate()
    else
        self:go({ name = "home" })
    end
end

function App:nav(to)
    self.history = {}
    if to == "home" then
        self:go({ name = "home" })
    elseif to == "library" then
        self:show_library("all")
    elseif to == "shelves" then
        self:show_shelves()
    elseif to == "search" then
        self.dialogs.input(self._("Search"), self._("title, author…"), function(q)
            q = tostring(q or ""):gsub("^%s+", ""):gsub("%s+$", "")
            if q ~= "" then self:search(q) end
        end)
    elseif to == "settings" then
        self:go({ name = "settings", page = 1 })
    end
end

local function sorted_by(items, field)
    table.sort(items, function(a, b)
        return (a[field] or ""):lower() < (b[field] or ""):lower()
    end)
    return items
end

--- Library: tab "all" | "series" | "authors".
function App:show_library(tab)
    local _ = self._
    local items, meta
    if tab == "series" then
        items, meta = self:load(_("Loading series…"), function(off) return self.lib:series(off) end)
        if items then sorted_by(items, "seriesName") end
    elseif tab == "authors" then
        items, meta = self:load(_("Loading authors…"), function(off) return self.lib:authors(off) end)
        if items then sorted_by(items, "name") end
    else
        items, meta = self:load(_("Loading books…"), function(off)
            return self.lib:books({ sort = "title", dir = "asc" }, off)
        end)
    end
    if not items then
        self.dialogs.info(self:error_text(meta))
        return
    end
    self:go({ name = "library", tab = tab, items = items, page = 1 })
end

function App:show_shelves()
    local items, meta = self:load(self._("Loading shelves…"), function(off) return self.lib:shelves(off) end)
    if not items then
        self.dialogs.info(self:error_text(meta))
        return
    end
    -- libraries are shown first; if loading them fails, the shelves are still shown
    local libs = self:load(self._("Loading libraries…"), function(off) return self.lib:libraries(off) end)
    local all = {}
    for _i, l in ipairs(libs or {}) do all[#all + 1] = l end
    for _i, s in ipairs(items) do all[#all + 1] = s end
    self:go({ name = "shelves", shelves = all })
end

--- Standalone book list (author, shelf, search, offline) with a back arrow.
function App:show_books(title, loader, extra)
    local items, meta = self:load(self._("Loading…"), loader)
    if not items then
        self.dialogs.info(self:error_text(meta))
        return
    end
    local view = { name = "library", tab = "all", items = items, page = 1, title = title, hide_tabs = true,
        back = { t = "back" }, empty = self._("No books.") }
    for k, v in pairs(extra or {}) do view[k] = v end
    self:go(view, true)
end

function App:search(q)
    self:show_books(self:T("Search: %1", q), function(off)
        return self.lib:books({ search = q, sort = "title", dir = "asc" }, off)
    end, { search = true })
end

--- Books on the device, as entries usable like any other.
function App:downloaded_books()
    local books = {}
    for _i, b in ipairs(self.lib:downloaded()) do
        books[#books + 1] = {
            id = b.id, title = b.title, authors = b.authors, primaryFileType = b.file_type,
            primaryFileId = nil, primaryFileName = b.path, fileSizeKb = (b.size or 0) / 1024,
        }
    end
    return books
end

function App:show_downloads()
    self:go({ name = "library", tab = "all", items = self:downloaded_books(), page = 1, title = self._("On device"),
        hide_tabs = true, back = { t = "back" }, empty = self._("No books on the device."), downloads = true }, true)
end

----------------------------------------------------------------------
-- Home screen data
----------------------------------------------------------------------

local function age_text(self, ts)
    local mins = math.floor((os.time() - ts) / 60)
    if mins < 1 then return self._("just now") end
    if mins < 60 then return self:T("%1 min ago", mins) end
    if mins < 24 * 60 then return self:T("%1 h ago", math.floor(mins / 60)) end
    return self:T("%1 d ago", math.floor(mins / 1440))
end

function App:sync_text()
    local pending = self.store:queue_size()
    if pending > 0 then
        return self:T("%1 waiting to be sent", pending)
    end
    local st = self.store:sync_status()
    if st and st.ok then
        return self:T("Synced · %1", age_text(self, st.ts))
    end
    return ""
end

--- Home screen data, computed once then reused until `self._home = nil`
--- (covers arriving must not trigger new requests).
function App:home_data()
    if self._home then
        return self._home
    end
    local lib = self.lib
    local offline = not self.p.is_online()
    local data = { sync_text = self:sync_text() }
    -- books in progress: up to 8 (the layout shows as many as the screen has room for);
    -- a 9th signals there are more
    local reading = lib:books_page({ status = { "READING" }, sort = "lastReadTime", dir = "desc", size = 9 }, offline) or {}
    data.reading, data.reading_pcts = {}, {}
    data.reading_more = #reading > 8
    for i = 1, math.min(#reading, 8) do
        local b = reading[i]
        data.reading[i] = b
        data.reading_pcts[b.id] = util.visible_percent(lib:percent(b))
        -- Grimmory's exact progress costs one request per book: only for the first row
        if not offline and i <= 4 then
            -- always Grimmory's progress (format block); on failure, the list value
            local remote = self.progress:pull(b.id)
            if remote then data.reading_pcts[b.id] = util.visible_percent(remote.percent) end
        end
    end
    data.recent = lib:books_page({ sort = "addedOn", dir = "desc", size = 24 }, offline) or {}
    data.shelves = lib:shelves(offline) or {}
    local downloaded = lib:downloaded()
    data.local_count = #downloaded
    data.local_size_kb = lib:storage_used() / 1024
    if offline then
        data.local_books, data.cloud_books, data.queue = {}, {}, {}
        for _i, b in ipairs(downloaded) do
            data.local_books[#data.local_books + 1] = { id = b.id, title = b.title, authors = b.authors, primaryFileType = b.file_type,
                primaryFileName = b.path, fileSizeKb = (b.size or 0) / 1024 }
        end
        for _i, b in ipairs(data.recent) do
            if not lib:is_local(b) then data.cloud_books[#data.cloud_books + 1] = b end
        end
        for _i, q in ipairs(self.store:queue_list()) do
            local dl = self.store:get_download(q.id)
            data.queue[#data.queue + 1] = { id = q.id, title = dl and dl.title or tostring(q.id) }
        end
    end
    self._home = data
    return data
end

--- Recomputes the home screen data with a waiting message.
function App:refresh_home()
    self._home = nil
    if self.p.is_online() then
        self:busy(self._("Loading…"), function() return self:home_data() end)
    end
end

----------------------------------------------------------------------
-- Book page, series
----------------------------------------------------------------------

local function strip_html(text)
    text = text:gsub("<[^>]+>", " "):gsub("&nbsp;", " "):gsub("&amp;", "&"):gsub("&quot;", '"'):gsub("&#39;", "'"):gsub("%s+", " ")
    return (text:gsub("^%s+", ""):gsub("%s+$", ""))
end

function App:show_book(book)
    local view = { name = "book", book = book, ext = self.lib:extension(book):upper(), back_label = self._("Library") }
    local dl = self.store:get_download(book.id)
    view.finished = dl and dl.finished or false
    view.status = book.readStatus
    -- progress: always Grimmory's (format block), otherwise the list value
    view.pct = util.visible_percent(self.lib:percent(book))
    if self.p.is_online() then
        local remote = self.progress:pull(book.id)
        if remote then
            view.pct = util.visible_percent(remote.percent)
            view.status = remote.status or view.status
        end
    end
    if self.p.is_online() then
        local detail = self:busy(self._("Loading book details…"), function()
            local d = self.lib.client:get_book(book.id)
            return d
        end)
        if detail then
            if detail.description and detail.description ~= "" then
                view.summary = util.utf8_truncate(strip_html(detail.description), 700)
                view.full_summary = strip_html(detail.description)
            else
                view.summary = self._("No summary for this book.")
            end
            view.tags = {}
            for i = 1, math.min(3, #(detail.categories or {})) do view.tags[#view.tags + 1] = detail.categories[i] end
        end
    else
        view.summary = self._("Summary unavailable offline.")
    end
    self:go(view, true)
end

function App:show_series(series)
    local books, meta = self:load(self._("Loading series…"), function(off)
        return self.lib:series_books(series.seriesName, off)
    end)
    if not books then
        self.dialogs.info(self:error_text(meta))
        return
    end
    local next_book
    for _i, b in ipairs(books) do
        local p = self.lib:percent(b)
        if p and p > 0 and not Progress.is_finished(p) then next_book = b break end
    end
    if not next_book then
        for _i, b in ipairs(books) do
            if b.readStatus ~= "READ" then next_book = b break end
        end
    end
    self:go({ name = "series", series = series, books = books, page = 1, next_book = next_book or books[1] }, true)
end

----------------------------------------------------------------------
-- Opening a book (the core of the specification)
----------------------------------------------------------------------

function App:launch(path)
    self.p.close(true)
    self.p.open_file(path)
end

--- Downloads the book while showing the progress window; returns the path or nil.
function App:download(book, opening)
    local _ = self._
    local steps = {
        { label = _("Connected to Grimmory"), state = "done" },
        { label = _("Downloading the book"), state = "active" },
        { label = opening and _("Opening the book") or _("Saving"), state = "todo" },
    }
    self.overlay = { kind = "download", book = book, title = self:T("Opening “%1”", book.title or "?"),
        subtitle = string.format("%s · %s", util.join_authors(book.authors), util.format_size_kb(book.fileSizeKb)),
        steps = steps, progress = 0, caption = "" }
    self._list = nil
    self.p.force_repaint()
    local total_kb = tonumber(book.fileSizeKb) or 0
    local last_step = -1
    local ok, path, extra = pcall(function()
        return self.lib:ensure_local(book, function(bytes)
            if total_kb <= 0 then return end
            local frac = math.min(1, bytes / (total_kb * 1024))
            local step = math.floor(frac * 20) -- one repaint per 5% step
            if step ~= last_step then
                last_step = step
                self.overlay.progress = frac
                self.overlay.caption = self:T("%1 of %2", util.format_size_kb(bytes / 1024), util.format_size_kb(total_kb))
                    .. "  ·  " .. util.format_percent(frac * 100)
                self._list = nil
                self.p.force_repaint()
            end
        end)
    end)
    self.overlay = nil
    self._list = nil
    if not ok then
        self.log.err("Grimmory:", path)
        self.dialogs.info(_("An internal error occurred."))
        self:invalidate()
        return nil
    end
    if not path then
        self:invalidate()
        self.dialogs.info(self:error_text(extra))
        return nil
    end
    return path
end

function App:open_book(book)
    local supported, ext = self.lib:supported(book)
    if not supported then
        self.dialogs.info(self:T("KOReader does not support the .%1 format.", ext))
        return
    end
    if self.lib:is_local(book) then
        return self:launch(self.lib:path_for(book))
    end
    local function fetch_and_open()
        local path = self:download(book, true)
        if path then self:launch(path) end
    end
    if self.p.is_online() then
        fetch_and_open()
    else
        self.p.run_online(function() self:guard(fetch_and_open)() end)
    end
end

function App:download_only(book)
    local function fetch()
        local path = self:download(book, false)
        if path then
            self.dialogs.info(self:T("“%1” is available offline.", book.title or "?"), 3)
            self:invalidate()
        end
    end
    if self.p.is_online() then fetch() else self.p.run_online(function() self:guard(fetch)() end) end
end

--- Runs `fn` while catching errors: a bug shows a message instead of crashing KOReader.
function App:guard(fn)
    return function(...)
        local ok, err = pcall(fn, ...)
        if not ok then
            self.overlay = nil
            self._list = nil
            self.log.err("Grimmory:", err)
            self.dialogs.info(self._("An internal error occurred."))
            self.p.repaint()
        end
    end
end

----------------------------------------------------------------------
-- Actions
----------------------------------------------------------------------

function App:remove_local(book)
    self.dialogs.confirm(self:T("Remove “%1” from the device?", book.title or "?"), self._("Remove"), self:guard(function()
        self.lib:remove_local(book.id)
        self._home = nil
        if self.view and self.view.downloads then
            self.view.items = self:downloaded_books()
        elseif self.view and self.view.name == "book" then
            self:back() -- the page of a removed book goes back to the list
            if self.view and self.view.downloads then self.view.items = self:downloaded_books() end
        end
        self:invalidate()
        self.dialogs.info(self._("Book removed from the device."), 2)
    end))
end

function App:mark_read(book)
    self.p.run_online(function()
        self:guard(function()
            local ok, e = self:busy(self._("Updating…"), function() return self.lib.client:set_status(book.id, "READ") end)
            if not ok then
                self.dialogs.info(self:error_text(e))
                return
            end
            self.store:update_download(book.id, { finished = true })
            self.store:cache_clear()
            book.readStatus = "READ"
            book.readProgress = 100
            if self.view and self.view.name == "book" and self.view.book and self.view.book.id == book.id then
                self.view.finished = true
                self.view.status = "READ"
                self.view.pct = 100
            end
            self._home = nil -- the home screen (in progress, recent) must reflect the new status
            self:invalidate()
            self.dialogs.info(self:T("“%1” is marked as read.", book.title or "?"), 3)
        end)()
    end)
end

function App:mark_series(series)
    self.dialogs.confirm(self:T("Mark all %1 volumes of “%2” as read?", series.bookCount or 0, series.seriesName or "?"),
        self._("Mark"), function()
            self.p.run_online(function()
                self:guard(function()
                    local books = self.view and self.view.books or {}
                    local done, failed = 0, 0
                    self:busy(self._("Updating the series…"), function()
                        for _i, b in ipairs(books) do
                            if b.readStatus ~= "READ" then
                                local ok = self.lib.client:set_status(b.id, "READ")
                                if ok then done = done + 1; b.readStatus = "READ"; b.readProgress = 100 else failed = failed + 1 end
                            end
                        end
                    end)
                    self.store:cache_clear()
                    self._home = nil
                    self:invalidate()
                    self.dialogs.info(self:T("%1 volume(s) marked as read.", done) .. (failed > 0 and (" " .. self:T("%1 failure(s).", failed)) or ""), 4)
                end)()
            end)
        end)
end

function App:sync_now()
    local pending = self.store:queue_size()
    if pending == 0 then
        self.dialogs.info(self._("No progress waiting to be sent."), 3)
        return
    end
    self.p.run_online(function()
        self:guard(function()
            local sent, remaining, e = self:busy(self._("Sending progress…"), function() return self.progress:flush() end)
            if sent == nil then return end
            self._home = nil
            self:invalidate()
            if remaining == 0 then
                self.dialogs.info(self:T("Progress sent (%1 book(s)).", sent), 3)
            else
                self.dialogs.info(self:T("%1 sent, %2 pending. %3", sent, remaining, self:error_text(e)))
            end
        end)()
    end)
end

function App:show_summary(view)
    local text = view.full_summary or view.summary
    if text and text ~= "" then
        self.dialogs.text(view.book.title or "?", text)
    end
end

function App:show_cover(book)
    self.p.run_online(function()
        self:guard(function()
            local path, e = self:busy(self._("Loading cover…"), function()
                return self.lib:ensure_cover(book, self.p.cover_dir)
            end)
            if not path then
                self.dialogs.info(self:error_text(e))
                return
            end
            self.dialogs.image(path)
        end)()
    end)
end

function App:remove_finished()
    self.dialogs.confirm(self._("Remove all finished books from the device?"), self._("Remove"), self:guard(function()
        local count, freed = self.lib:remove_finished()
        self._home = nil
        self:invalidate()
        self.dialogs.info(self:T("%1 book(s) removed, %2 freed.", count, util.format_size_kb(freed / 1024)))
    end))
end

function App:status_text()
    local _ = self._
    local pending = self.store:queue_size()
    local status = self.store:sync_status()
    local lines = { self:T("Progress waiting to be sent: %1", pending) }
    if status then
        lines[#lines + 1] = (status.ok and _("Last sync succeeded: ") or (_("Last sync failed: ") .. tostring(status.message) .. " — "))
            .. os.date("%d/%m %H:%M", status.ts)
    else
        lines[#lines + 1] = _("No sync has been done yet.")
    end
    lines[#lines + 1] = self:T("Books on the device: %1 (%2)", #self.lib:downloaded(), util.format_size_kb(self.lib:storage_used() / 1024))
    lines[#lines + 1] = self:T("Folder: %1", self.p.books_dir())
    return table.concat(lines, "\n")
end

----------------------------------------------------------------------
-- Settings
----------------------------------------------------------------------

function App:settings_items()
    local _ = self._
    local s = self.settings
    local downloaded = self.lib:downloaded()
    local used = self.lib:storage_used()
    local disk = self.p.disk and self.p.disk()
    local percent = (disk and disk.total and disk.total > 0) and (used / disk.total * 100) or 0
    local url = s:get("base_url", "")
    local items = {
        { kind = "section", text = _("Server"), h = 34 },
        { kind = "row", label = _("Address"), value = url ~= "" and url:gsub("^https?://", "") or _("not set"), h = 42, action = { t = "login" } },
        { kind = "row", label = _("Username"), value = s:get("username", "") ~= "" and s:get("username", "") or _("not set"), h = 42, action = { t = "login" } },
        { kind = "section", text = _("Sync"), h = 34 },
        { kind = "check", label = _("Reading progress"), on = s:get("sync_progress", true), h = 42, action = { t = "toggle", key = "sync_progress", default = true } },
        { kind = "row", label = _("Sync status"), value = self:sync_text() ~= "" and self:sync_text() or _("view"), h = 42, action = { t = "sync_status" } },
        { kind = "section", text = _("Opening"), h = 34 },
        { kind = "check", label = _("Open Grimmory at start"), on = s:get("show_at_startup", true), h = 42, action = { t = "toggle", key = "show_at_startup", default = true } },
        { kind = "section", text = _("Downloads"), h = 34 },
        { kind = "row", label = _("Download"), value = _("only when opening"), h = 42 },
        { kind = "row", label = _("Folder"), value = self.p.books_dir(), h = 42, action = { t = "choose_dir" } },
        { kind = "storage", h = 104, percent = percent,
          text = self:T("%1 used · %2 book(s)", util.format_size_kb(used / 1024), #downloaded) },
        { kind = "button", label = _("KOReader menu"), h = 56, action = { t = "menu" } },
        { kind = "button", label = _("Clear the catalogue cache"), h = 56, action = { t = "clear_cache" } },
        { kind = "button", label = _("Sign out"), h = 56, action = { t = "logout" } },
    }
    return items
end

----------------------------------------------------------------------
-- Touches
----------------------------------------------------------------------

function App:tap(px, py)
    local d = self:list()
    local action, hit = d:hit_at(px, py)
    if action then
        self:dispatch(action, px, py)
        return true
    end
    return false
end

--- Opens KOReader's menu (settings, search, etc.) on top of Grimmory.
function App:open_koreader_menu()
    if self.p.open_menu then
        self.p.open_menu()
    end
end

function App:swipe(direction, pos)
    local v = self.view
    if not v then return end
    -- swipe down from the top of the screen: KOReader's menu (the usual gesture)
    if direction == "south" and pos and pos.y and pos.y < select(2, self.size()) * 0.12 then
        self:open_koreader_menu()
        return
    end
    local pages = self._list and self._list.meta.page_count or 1
    if direction == "west" and (v.page or 1) < pages then
        v.page = (v.page or 1) + 1
        self:invalidate()
    elseif direction == "east" and (v.page or 1) > 1 then
        v.page = v.page - 1
        self:invalidate()
    end
end

function App:dispatch(a, px, py)
    self:guard(function()
        local t = a.t
        if t == "nav" then
            self:nav(a.to)
        elseif t == "tab" then
            self:show_library(a.to)
        elseif t == "page" then
            local v = self.view
            v.page = (v.page or 1) + a.d
            self:invalidate()
        elseif t == "back" then
            self:back()
        elseif t == "reading_all" then
            self:show_books(self._("Reading"), function(off)
                return self.lib:books({ status = { "READING" }, sort = "lastReadTime", dir = "desc" }, off)
            end)
        elseif t == "menu" then
            self:open_koreader_menu()
        elseif t == "quit" then
            self.p.close()
        elseif t == "book" then
            self:show_book(a.book)
        elseif t == "open" then
            self:open_book(a.book)
        elseif t == "series" then
            self:show_series(a.series)
        elseif t == "author" then
            local name = a.author.name
            self:show_books(name, function(off)
                return self.lib:books({ authors = { name }, sort = "seriesName", dir = "asc" }, off)
            end, { author = true })
        elseif t == "shelf" then
            local shelf = a.shelf
            self:show_books(shelf.name, function(off)
                if shelf.library then return self.lib:library_books(shelf, off) end
                return self.lib:shelf_books(shelf, off)
            end, { shelf = shelf })
        elseif t == "downloads" then
            self:show_downloads()
        elseif t == "wifi" then
            self.p.run_online(function() self._home = nil; self:invalidate() end)
        elseif t == "sync" then
            self:sync_now()
        elseif t == "cover" then
            self:show_cover(a.book)
        elseif t == "summary" then
            self:show_summary(self.view)
        elseif t == "remove" then
            self:remove_local(a.book)
        elseif t == "offline" then
            self:download_only(a.book)
        elseif t == "mark_read" then
            self:mark_read(a.book)
        elseif t == "mark_series" then
            self:mark_series(a.series)
        elseif t == "remove_finished" then
            self:remove_finished()
        elseif t == "letter" then
            self:jump_to_letter(py)
        elseif t == "toggle" then
            self.settings:set(a.key, not self.settings:get(a.key, a.default))
            self.settings:flush()
            self:invalidate()
        elseif t == "login" then
            self.p.show_login()
        elseif t == "choose_dir" then
            self.p.choose_dir(self.p.books_dir(), function(path)
                self.settings:set("books_dir", path)
                self.settings:flush()
                self:invalidate()
            end)
        elseif t == "clear_cache" then
            self.store:cache_clear()
            self.dialogs.info(self._("Cache cleared."), 2)
        elseif t == "sync_status" then
            self.dialogs.info(self:status_text())
        elseif t == "logout" then
            self.dialogs.confirm(self._("Erase the username and password from this device?"), self._("Sign out"), function()
                self.p.logout()
                self:invalidate()
                self.dialogs.info(self._("Signed out."), 2)
            end)
        end
    end, a)()
end

--- Jumps to the touched letter in the A-Z index of the authors list.
function App:jump_to_letter(py)
    local meta = self._list and self._list.meta
    if not meta or not meta.letter_page or not meta.index_h then return end
    local idx = math.floor((py / self._list.s - meta.index_top) / meta.index_h) + 1 -- pixels -> mock-up units
    local letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
    idx = util.clamp(idx, 1, 26)
    for i = idx, 26 do
        local page = meta.letter_page[letters:sub(i, i)]
        if page then
            self.view.page = page
            self:invalidate()
            return
        end
    end
end

return App
