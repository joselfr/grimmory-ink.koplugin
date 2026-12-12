--[[--
Test driver for the Grimmory plugin: plays a scenario in a real KOReader
(desktop, virtual screen sized like the Paperwhite 3) and takes screenshots.
Only used for tests.

Environment variables: KOTEST_OUT (output folder).
No write is ever sent to the server: update_progress and set_status are
replaced by recorders.
]]--

local Device = require("device")
local Event = require("ui/event")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local lfs = require("libs/libkoreader-lfs")
local json = require("json")

local OUT = os.getenv("KOTEST_OUT") or "/tmp"
local Test = WidgetContainer:extend{ name = "kotest", is_doc_only = false }

local started = false
local failures = 0

local function log(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
    local f = io.open(OUT .. "/kotest.log", "a")
    if f then
        f:write(os.date("%H:%M:%S "), table.concat(parts, " "), "\n")
        f:close()
    end
end

local function check(label, cond, detail)
    log((cond and "OK    " or "FAIL  ") .. label .. (detail and ("  -- " .. tostring(detail)) or ""))
    if not cond then failures = failures + 1 end
end

local function fm() return require("apps/filemanager/filemanager").instance end
local function reader() return require("apps/reader/readerui").instance end

--- Closes KOReader's small information windows (e.g. colour rendering on first launch).
local function dismiss_popups()
    local stack = UIManager._window_stack
    for i = #stack, 1, -1 do
        local w = stack[i].widget
        if w and w.text ~= nil and w.item_table == nil and w.buttons == nil and w.title == nil and w.file_chooser == nil
            and w.document == nil and w.app == nil then
            UIManager:close(w)
        end
    end
end

local function shot(name)
    dismiss_popups()
    UIManager:forceRePaint()
    Device.screen:shot(string.format("%s/%s.png", OUT, name))
    log("capture", name)
    -- a layout error is caught by the application (the screen stays usable): we report it
    local g = fm() and fm()["grimmory-ink"]
    local a = g and g.screen and g.screen.app
    if a and a._error then
        check("no layout error on " .. name, false, a._error)
        a._error = nil
    end
end


--- Current Grimmory application (screen open, opened if needed).
local function app()
    local g = fm() and fm()["grimmory-ink"]
    if g and not g.screen then g:openLibrary() end
    return g and g.screen and g.screen.app, g
end

--- Actually taps the first touch region whose action satisfies `pred`: exercises the real regions.
local function tap(pred)
    local a = app()
    local list = a:list()
    for i = #list.hits, 1, -1 do
        local h = list.hits[i]
        if h.action and pred(h.action) then
            a:tap(h.x + math.floor(h.w / 2), h.y + math.floor(h.h / 2))
            return true, h.action
        end
    end
    return false
end

local function covers_idle()
    local a = app()
    return a and #a.cover_queue == 0 and not a.cover_pump_scheduled
end

local function run_steps(steps)
    local i = 0
    local function nxt()
        i = i + 1
        local step = steps[i]
        if not step then return end
        local function run()
            local ok, err = xpcall(step.fn, debug.traceback)
            if not ok then
                failures = failures + 1
                log("ERROR in step '" .. step.name .. "': " .. tostring(err))
            end
            nxt()
        end
        UIManager:scheduleIn(step.delay or 1, function()
            if not step.wait_until then return run() end
            local waited = 0
            local function tick()
                local ok, ready = pcall(step.wait_until)
                if (ok and ready) or waited >= (step.timeout or 60) then
                    if not (ok and ready) then log("timeout for step '" .. step.name .. "'") end
                    return run()
                end
                waited = waited + 2
                UIManager:scheduleIn(2, tick)
            end
            tick()
        end)
    end
    nxt()
end

local function patch_writes()
    local Client = require("grimmory_ink/client")
    Client.update_progress = function(_, book_id, payload)
        log("PUT progress (blocked)", book_id, json.encode(payload))
        _G.KOTEST_PUTS = (_G.KOTEST_PUTS or 0) + 1
        _G.KOTEST_LAST_PUT = payload
        return true
    end
    Client.set_status = function(_, book_id, status)
        log("PUT status (blocked)", book_id, status)
        return true
    end
end

--- Captures the download window during the transfer (the first time it goes past 30%).
local function watch_download_overlay()
    local GrimmoryScreen = require("grimmory_ink/screen")
    if GrimmoryScreen._kotest_patched then return end
    GrimmoryScreen._kotest_patched = true
    local orig = GrimmoryScreen.refresh_now
    GrimmoryScreen.refresh_now = function(self)
        orig(self)
        local ov = self.app and self.app.overlay
        if ov and ov.kind == "download" and (ov.progress or 0) >= 0.3 and not _G.KOTEST_OVERLAY_SHOT then
            _G.KOTEST_OVERLAY_SHOT = true
            shot("08_download")
            log("download progress displayed:", ov.caption)
        end
    end
end

local function close_reader()
    local r = reader()
    local file = r.document and r.document.file
    r:onClose()
    r:showFileManager(file)
end

--- Opens a book picked from the cached catalogue, turns pages, closes it, checks the progress.
local function cycle(tag, type_, max_kb, expect_key)
    local state = {}
    return {
        { name = tag .. ": choice and opening", delay = 2, fn = function()
            local a, g = app()
            local items = g:getStack().library:books({ sort = "title", dir = "asc" }, true)
            local best
            for _, b in ipairs(items or {}) do
                local ext = (b.primaryFileName or ""):match("%.(%w+)$")
                if b.primaryFileType == type_ and ext ~= "cbr" and (b.fileSizeKb or 1e12) <= max_kb
                    and (not best or b.fileSizeKb < best.fileSizeKb) then
                    best = b
                end
            end
            check(tag .. ": a candidate book", best ~= nil, best and (best.title .. " (" .. best.fileSizeKb .. " KB)"))
            if not best then state.skip = true return end
            a:open_book(best)
        end },
        { name = tag .. " : lecteur", delay = 3, timeout = 120, wait_until = function() return state.skip or reader() ~= nil end,
          fn = function()
            if state.skip then return end
            local r = reader()
            check(tag .. ": the reader opened", r ~= nil and r.document ~= nil)
            if not (r and r.document) then state.skip = true return end
            UIManager:scheduleIn(0.1, function() end)
            local snap = r["grimmory-ink"]:snapshot()
            check(tag .. ": readable position with page number", snap ~= nil and type(snap.page) == "number", snap and (snap.percent .. "% p." .. tostring(snap.page)))
            for _ = 1, 3 do r:handleEvent(Event:new("GotoViewRel", 1)) end
        end },
        { name = tag .. ": closing", delay = 4, fn = function()
            if state.skip then return end
            local snap = reader()["grimmory-ink"]:snapshot()
            check(tag .. ": the position advanced", snap ~= nil and snap.percent > 0, snap and snap.percent)
            _G.KOTEST_PUTS = 0
            close_reader()
        end },
        { name = tag .. ": progress sent", delay = 5, fn = function()
            if state.skip then return end
            check(tag .. ": one upload on closing (write blocked)", (_G.KOTEST_PUTS or 0) == 1, _G.KOTEST_PUTS)
            local p = _G.KOTEST_LAST_PUT
            check(tag .. ": body with fileProgress and " .. expect_key, p and p.fileProgress and p[expect_key], p and json.encode(p))
        end },
    }
end

local function scenario()
    local steps = {
        { name = "plugin loaded", delay = 2, fn = function()
            local g = fm()["grimmory-ink"]
            check("the Grimmory plugin is loaded in the file manager", g ~= nil)
            patch_writes()
            watch_download_overlay()
        end },

        -- 1. Automatic opening at start, like SimpleUI
        { name = "automatic start", delay = 2, timeout = 40, wait_until = function()
            local g = fm()["grimmory-ink"]
            return g and g.screen and g.screen.app and g.screen.app.view ~= nil
        end, fn = function()
            local g = fm()["grimmory-ink"]
            check("the Grimmory screen opens by itself at start", g.screen ~= nil)
            check("the home view is displayed", g.screen.app.view and g.screen.app.view.name == "home")
            check("at start, the file manager under Grimmory has not listed its folder", fm().file_chooser._grimmory_ink_lazy == true)
            shot("01_home")
        end },
        { name = "KOReader menu", delay = 1, fn = function()
            check("tap on the status bar", tap(function(a) return a.t == "menu" end))
        end },
        { name = "KOReader menu open", delay = 2, fn = function()
            local m = fm().menu
            check("KOReader's menu opens on top of Grimmory", m and m.menu_container ~= nil)
            shot("01b_koreader_menu")
            if m and m.onCloseFileManagerMenu then m:onCloseFileManagerMenu() end
        end },
        { name = "menu closed", delay = 1, fn = function()
            check("after the menu closes, Grimmory is still displayed", fm()["grimmory-ink"].screen ~= nil)
        end },
        { name = "home covers", delay = 2, timeout = 60, wait_until = covers_idle, fn = function()
            shot("02_home_covers")
        end },

        -- 2. Library: grid, series, authors
        { name = "library", delay = 1, fn = function()
            check("tap on the Library tab", tap(function(a) return a.t == "nav" and a.to == "library" end))
        end },
        { name = "grid", delay = 2, timeout = 90, wait_until = covers_idle, fn = function()
            local v = app().view
            check("book grid displayed (all books)", v.name == "library" and v.tab == "all" and #v.items >= 100, v.name .. " " .. #v.items)
            shot("03_library_grid")
        end },
        { name = "next page", delay = 1, fn = function()
            check("tap on the next page arrow", tap(function(a) return a.t == "page" and a.d == 1 end))
        end },
        { name = "grid page 2", delay = 2, timeout = 60, wait_until = covers_idle, fn = function()
            check("moved to page 2", app().view.page == 2, app().view.page)
            shot("04_grid_page2")
            tap(function(a) return a.t == "page" and a.d == -1 end)
        end },
        { name = "series", delay = 1, fn = function()
            check("tap on the Series tab", tap(function(a) return a.t == "tab" and a.to == "series" end))
        end },
        { name = "series list", delay = 2, timeout = 60, wait_until = covers_idle, fn = function()
            check("series displayed", app().view.tab == "series" and #app().view.items >= 1, #app().view.items)
            shot("05_series")
        end },
        { name = "authors", delay = 1, fn = function()
            check("tap on the Authors tab", tap(function(a) return a.t == "tab" and a.to == "authors" end))
        end },
        { name = "authors list", delay = 2, fn = function()
            check("authors displayed", app().view.tab == "authors" and #app().view.items >= 1, #app().view.items)
            shot("06_authors")
        end },
        { name = "series detail", delay = 1, fn = function()
            tap(function(a) return a.t == "tab" and a.to == "series" end)
        end },
        { name = "tap series", delay = 2, fn = function()
            check("tap on a series", tap(function(a) return a.t == "series" end))
        end },
        { name = "series detail shown", delay = 2, timeout = 60, wait_until = covers_idle, fn = function()
            check("series detail displayed", app().view.name == "series" and #app().view.books >= 1, app().view.name)
            shot("07_series_detail")
        end },
        { name = "tap on a volume", delay = 1, fn = function()
            check("tap on a volume in the series detail (the crash path)", tap(function(a) return a.t == "book" end))
        end },
        { name = "volume page", delay = 2, timeout = 60, wait_until = covers_idle, fn = function()
            check("volume page displayed", app().view.name == "book", app().view.name)
            check("the active tab stays Library", app():active_tab() == "library", app():active_tab())
            shot("07b_volume_page")
            tap(function(a) return a.t == "back" end)
            tap(function(a) return a.t == "back" end)
        end },

        -- 3. Book page, then download and reading
        { name = "book page", delay = 1, fn = function()
            local a = app()
            a:nav("library")
        end },
        { name = "tap on 1984", delay = 2, fn = function()
            check("tap on the book 1984", tap(function(a) return a.t == "book" and a.book.title == "1984" end))
        end },
        { name = "book page capture", delay = 2, timeout = 60, wait_until = covers_idle, fn = function()
            check("book page displayed", app().view.name == "book", app().view.name)
            check("the summary was loaded", app().view.summary ~= nil, app().view.summary and app().view.summary:sub(1, 40))
            shot("09_book_page")
        end },
        { name = "open", delay = 1, fn = function()
            check("tap on the main button", tap(function(a) return a.t == "open" end))
        end },
        { name = "reader open", delay = 3, timeout = 120, wait_until = function() return reader() ~= nil end, fn = function()
            local r = reader()
            check("the reader opened after the download", r ~= nil and r.document ~= nil)
            if r and r.document then
                check("file in the plugin download folder", r.document.file:find("/books/", 1, true) ~= nil)
                check("file really present", lfs.attributes(r.document.file, "mode") == "file", lfs.attributes(r.document.file, "size"))
                check("the book is recognised as coming from Grimmory", r["grimmory-ink"]:currentBookId() ~= nil, r["grimmory-ink"]:currentBookId())
                local snap = r["grimmory-ink"]:snapshot()
                check("position lisible (pourcentage)", snap ~= nil and type(snap.percent) == "number", snap and snap.percent)
            end
            check("the Grimmory screen is closed during reading", fm() == nil or not (fm()["grimmory-ink"] and fm()["grimmory-ink"].screen))
        end },
        { name = "turn pages", delay = 2, fn = function()
            for _ = 1, 4 do reader():handleEvent(Event:new("GotoViewRel", 1)) end
        end },
        { name = "EPUB closing", delay = 3, fn = function()
            local snap = reader()["grimmory-ink"]:snapshot()
            check("the position advanced", snap ~= nil and snap.percent > 0, snap and snap.percent)
            _G.KOTEST_PUTS = 0
            close_reader()
        end },
        { name = "back from reading", delay = 3, timeout = 40, wait_until = function()
            local g = fm() and fm()["grimmory-ink"]
            return g and g.screen and g.screen.app and g.screen.app.view ~= nil
        end, fn = function()
            check("the progress was sent (write blocked) on closing", (_G.KOTEST_PUTS or 0) == 1, _G.KOTEST_PUTS)
            local p = _G.KOTEST_LAST_PUT
            check("EPUB body: epubProgress + fileProgress", p and p.epubProgress and p.fileProgress and p.epubProgress.percentage > 0, p and json.encode(p))
            check("the Grimmory screen reopens after reading (like SimpleUI)", fm()["grimmory-ink"].screen ~= nil)
            check("after reading, the file manager under Grimmory has not listed its folder", fm().file_chooser._grimmory_ink_lazy == true)
            shot("10_back_from_reading")
        end },
    }

    for _, s in ipairs(cycle("cbz", "CBX", 60 * 1024, "cbxProgress")) do steps[#steps + 1] = s end
    for _, s in ipairs(cycle("pdf", "PDF", 60 * 1024, "pdfProgress")) do steps[#steps + 1] = s end

    local tail = {
        -- 4. Shelves, search, offline, on device, settings
        { name = "shelves", delay = 3, fn = function()
            app():nav("shelves")
        end },
        { name = "shelves capture", delay = 2, fn = function()
            check("shelves displayed", app().view.name == "shelves" and #app().view.shelves >= 1, #app().view.shelves)
            shot("11_shelves")
        end },
        { name = "search", delay = 1, fn = function()
            app():search("Orwell")
        end },
        { name = "results", delay = 2, timeout = 40, wait_until = covers_idle, fn = function()
            check("search results", app().view.search == true and #app().view.items >= 1, #app().view.items)
            shot("12_search")
        end },
        { name = "on device", delay = 1, fn = function()
            app():nav("home")
        end },
        { name = "tap on device", delay = 2, fn = function()
            check("tap on the On device row", tap(function(a) return a.t == "downloads" end))
        end },
        { name = "downloaded capture", delay = 2, timeout = 20, wait_until = covers_idle, fn = function()
            check("three books on the device (EPUB, CBZ, PDF)", #app().view.items == 3, #app().view.items)
            shot("13_on_device")
        end },
        { name = "offline", delay = 1, fn = function()
            _G.KOTEST_ORIG_ONLINE = NetworkMgr.isOnline
            NetworkMgr.isOnline = function() return false end
            app():nav("home")
        end },
        { name = "offline capture", delay = 2, fn = function()
            check("offline home displayed", app().view.name == "home")
            shot("14_offline")
            NetworkMgr.isOnline = _G.KOTEST_ORIG_ONLINE
        end },
        { name = "settings", delay = 1, fn = function()
            app():nav("settings")
        end },
        { name = "settings capture", delay = 2, fn = function()
            check("settings displayed", app().view.name == "settings")
            shot("15_settings")
        end },
        { name = "quit", delay = 1, fn = function()
            check("no close cross in the interface", not tap(function(a) return a.t == "quit" end))
            app():dispatch({ t = "quit" })
        end },
        { name = "back to the file manager", delay = 2, fn = function()
            check("the screen is closed, the file manager is visible", fm() ~= nil and fm()["grimmory-ink"].screen == nil)
            check("after leaving, the file manager is filled", fm().file_chooser._grimmory_ink_lazy == nil and #(fm().file_chooser.item_table or {}) > 0, #(fm().file_chooser.item_table or {}))
            shot("16_file_manager_after_quit")
        end },

        { name = "end", delay = 1, fn = function()
            -- KOReader menu's "Exit" closes the file manager: Grimmory must not stay alone on screen
            local g = fm()["grimmory-ink"]
            g:openLibrary()
            fm().menu:exitOrRestart()
            local left = false
            for _, w in ipairs(UIManager._window_stack) do
                if w.widget and w.widget.app then left = true end
            end
            check("exiting KOReader also closes the Grimmory screen (the stack empties)", g.screen == nil and not left)
            log(string.format("DONE: %d failure(s)", failures))
            local f = io.open(OUT .. "/DONE", "w")
            if f then f:write(failures == 0 and "ok" or "fail"); f:close() end
            UIManager:quit(failures == 0 and 0 or 1)
        end },
    }
    for _, s in ipairs(tail) do steps[#steps + 1] = s end

    run_steps(steps)
end

function Test:init()
    if started or not self.ui.menu then return end
    if self.ui.document then return end
    started = true
    log("kotest started")
    UIManager:scheduleIn(3, function()
        local ok, err = xpcall(scenario, debug.traceback)
        if not ok then
            log("ERROR scenario:", err)
            local f = io.open(OUT .. "/DONE", "w")
            if f then f:write("error"); f:close() end
            UIManager:quit(2)
        end
    end)
end

return Test
