--[[--
Screenshot driver for Grimmory Ink: walks through the screens against the fake server
(tests/fakeserver) in a real KOReader on a virtual screen, and saves a picture of each.
Only used for documentation (`make screenshots`).

Environment: SHOTS_OUT (output folder), SHOTS_SET ("all" or "short": only the first screens).
]]--

local Device = require("device")
local Event = require("ui/event")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")

local OUT = os.getenv("SHOTS_OUT") or "/tmp"
local SET = os.getenv("SHOTS_SET") or "all"
local Shots = WidgetContainer:extend{ name = "shots", is_doc_only = false }

local started = false
local problems = 0

local function log(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
    local f = io.open(OUT .. "/shots.log", "a")
    if f then
        f:write(os.date("%H:%M:%S "), table.concat(parts, " "), "\n")
        f:close()
    end
end

local function fm() return require("apps/filemanager/filemanager").instance end
local function reader() return require("apps/reader/readerui").instance end

--- Closes KOReader's small information windows (colour rendering notice, etc.).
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
    local g = fm() and fm()["grimmory-ink"]
    local a = g and g.screen and g.screen.app
    if a and a._error then
        problems = problems + 1
        log("LAYOUT ERROR on " .. name, a._error)
        a._error = nil
    end
end

local function app()
    local g = fm() and fm()["grimmory-ink"]
    if g and not g.screen then g:openLibrary() end
    return g and g.screen and g.screen.app, g
end

local function covers_idle()
    local a = app()
    return a and #a.cover_queue == 0 and not a.cover_pump_scheduled
end

--- Taps the first touch region satisfying `pred` (the real regions, like a finger).
local function tap(pred)
    local a = app()
    local list = a:list()
    for i = #list.hits, 1, -1 do
        local h = list.hits[i]
        if h.action and pred(h.action) then
            a:tap(h.x + math.floor(h.w / 2), h.y + math.floor(h.h / 2))
            return true
        end
    end
    problems = problems + 1
    log("no touch region found for the requested action")
    return false
end

local function find_book(title)
    local _, g = app()
    for _i, b in ipairs(g:getStack().library:books({ sort = "title", dir = "asc" }, true) or {}) do
        if b.title == title then return b end
    end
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
                problems = problems + 1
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
                waited = waited + 1
                UIManager:scheduleIn(1, tick)
            end
            tick()
        end)
    end
    nxt()
end

--- Captures the download window while the transfer is running (first time it goes past 30 %).
local function watch_download_overlay()
    local GrimmoryScreen = require("grimmory_ink/screen")
    if GrimmoryScreen._shots_patched then return end
    GrimmoryScreen._shots_patched = true
    local orig = GrimmoryScreen.refresh_now
    GrimmoryScreen.refresh_now = function(self)
        orig(self)
        local ov = self.app and self.app.overlay
        if ov and ov.kind == "download" and (ov.progress or 0) >= 0.3 and not _G.SHOTS_OVERLAY_DONE then
            _G.SHOTS_OVERLAY_DONE = true
            shot("07_download")
        end
    end
end

local function scenario()
    local steps = {
        { name = "start", delay = 2, timeout = 40, wait_until = function()
            local g = fm()["grimmory-ink"]
            return g and g.screen and g.screen.app and g.screen.app.view ~= nil
        end, fn = function() watch_download_overlay() end },
        { name = "home", delay = 2, timeout = 60, wait_until = covers_idle, fn = function() shot("01_home") end },
        { name = "library", delay = 1, fn = function() app():nav("library") end },
        { name = "grid", delay = 2, timeout = 60, wait_until = covers_idle, fn = function() shot("02_library") end },
    }
    local more = {
        { name = "series tab", delay = 1, fn = function() tap(function(a) return a.t == "tab" and a.to == "series" end) end },
        { name = "series", delay = 2, timeout = 60, wait_until = covers_idle, fn = function() shot("03_series") end },
        { name = "authors tab", delay = 1, fn = function() tap(function(a) return a.t == "tab" and a.to == "authors" end) end },
        { name = "authors", delay = 2, fn = function() shot("04_authors") end },
        { name = "series tab again", delay = 1, fn = function() tap(function(a) return a.t == "tab" and a.to == "series" end) end },
        { name = "tap a series", delay = 2, fn = function()
            tap(function(a) return a.t == "series" and a.series.seriesName == "Captain Marrow" end)
        end },
        { name = "series detail", delay = 2, timeout = 60, wait_until = covers_idle, fn = function() shot("05_series_detail") end },
        { name = "back to library", delay = 1, fn = function() app():nav("library") end },
        { name = "book page", delay = 2, fn = function()
            local b = find_book("The Glass Meridian")
            if not b then problems = problems + 1 log("book not found") return end
            app():dispatch({ t = "book", book = b })
        end },
        { name = "book page shown", delay = 2, timeout = 60, wait_until = covers_idle, fn = function() shot("06_book_page") end },
        { name = "open the book", delay = 1, fn = function() tap(function(a) return a.t == "open" end) end },
        { name = "reader", delay = 3, timeout = 120, wait_until = function() return reader() ~= nil end, fn = function()
            for _ = 1, 3 do reader():handleEvent(Event:new("GotoViewRel", 1)) end
        end },
        { name = "reading page", delay = 3, fn = function() shot("08_reading") end },
        { name = "close the book", delay = 1, fn = function()
            local r = reader()
            local file = r.document and r.document.file
            r:onClose()
            r:showFileManager(file)
        end },
        { name = "back home", delay = 3, timeout = 40, wait_until = function()
            local g = fm() and fm()["grimmory-ink"]
            return g and g.screen and g.screen.app and g.screen.app.view ~= nil
        end, fn = function() app():nav("home") end },
        { name = "home after reading", delay = 2, timeout = 60, wait_until = covers_idle, fn = function() shot("09_home_after_reading") end },
        { name = "shelves", delay = 1, fn = function() app():nav("shelves") end },
        { name = "shelves shown", delay = 2, fn = function() shot("10_shelves") end },
        { name = "search", delay = 1, fn = function() app():search("tide") end },
        { name = "results", delay = 2, timeout = 40, wait_until = covers_idle, fn = function() shot("11_search") end },
        { name = "offline", delay = 1, fn = function()
            _G.SHOTS_ONLINE = NetworkMgr.isOnline
            NetworkMgr.isOnline = function() return false end
            app():nav("home")
        end },
        { name = "offline shown", delay = 2, fn = function()
            shot("12_offline")
            NetworkMgr.isOnline = _G.SHOTS_ONLINE
        end },
        { name = "settings", delay = 1, fn = function() app():nav("settings") end },
        { name = "settings shown", delay = 2, fn = function() shot("13_settings") end },
    }
    if SET ~= "short" then
        for _, s in ipairs(more) do steps[#steps + 1] = s end
    end
    steps[#steps + 1] = { name = "end", delay = 1, fn = function()
        log(string.format("DONE: %d problem(s)", problems))
        local f = io.open(OUT .. "/DONE", "w")
        if f then f:write(problems == 0 and "ok" or "problems"); f:close() end
        local g = fm() and fm()["grimmory-ink"]
        if g and g.screen then g:closeScreen() end
        UIManager:quit(0)
    end }
    run_steps(steps)
end

function Shots:init()
    if started or not self.ui.menu then return end
    if self.ui.document then return end
    started = true
    log("shots started")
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

return Shots
