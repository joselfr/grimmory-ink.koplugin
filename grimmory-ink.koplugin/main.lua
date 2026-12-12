--[[--
Grimmory Ink: a touch-friendly, e-ink-first front end for a Grimmory server, for KOReader.

- Home screen when KOReader starts (like SimpleUI): continue reading,
  recently added, grid library (all / series / authors), shelves, settings.
- A book is only downloaded when you open it.
- Reading progress is sent on close and on suspend, queued when offline,
  and the server position is offered for resuming when a book is opened.

Voir docs/architecture.md.

@module koplugin.GrimmoryInk
--]]--

local ConfirmBox = require("ui/widget/confirmbox")
local DataStorage = require("datastorage")
local Device = require("device")
local Dispatcher = require("dispatcher")
local DocumentRegistry = require("document/documentregistry")
local Event = require("ui/event")
local ImageViewer = require("ui/widget/imageviewer")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local MultiInputDialog = require("ui/widget/multiinputdialog")
local NetworkMgr = require("ui/network/manager")
local TextViewer = require("ui/widget/textviewer")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local json = require("json")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local util = require("util")
local T = require("ffi/util").template
local GetText = require("gettext")
local I18n = require("grimmory_ink/i18n")

-- The plugin ships its own translations (see grimmory_ink/i18n.lua) and follows KOReader's language.
I18n.language_source = function() return GetText.current_lang end
I18n.fallback = function(msgid) return GetText(msgid) end
local function _(msgid) return I18n.translate(msgid) end

local App = require("grimmory_ink/app")
local Client = require("grimmory_ink/client")
local GrimmoryScreen = require("grimmory_ink/screen")
local GrimmoryUtil = require("grimmory_ink/util")
local Library = require("grimmory_ink/library")
local Progress = require("grimmory_ink/progress")
local Settings = require("grimmory_ink/settings")
local Store = require("grimmory_ink/store")
local Transport = require("grimmory_ink/transport")

----------------------------------------------------------------------
-- Deferred listing of the file manager (SimpleUI technique)
--
-- When the Grimmory screen is about to cover the file manager (KOReader start, return
-- from reading), the file manager is built WITHOUT listing its folder: if it shows up for a
-- split second it is empty instead of displaying the file list. The listing is done if
-- Grimmory is left.
----------------------------------------------------------------------

local lazy = { pending = false }

local function wantsGrimmoryFirst()
    local ok, res = pcall(function()
        local st = Settings.open()
        return st:get("show_at_startup", true) and st:get("base_url", "") ~= ""
            and st:get("username", "") ~= "" and st:get("password", "") ~= ""
    end)
    return ok and res
end

do
    local ok, FileChooser = pcall(require, "ui/widget/filechooser")
    if ok and FileChooser and not FileChooser._grimmory_patched then
        FileChooser._grimmory_patched = true
        local orig_init = FileChooser.init
        FileChooser.init = function(fc)
            if lazy.pending and fc.name == "filemanager" then
                lazy.pending = false
                fc._grimmory_ink_lazy = true
                fc.refreshPath = function() end -- hides the class method during construction
                local ok_init, err = pcall(orig_init, fc)
                fc.refreshPath = nil             -- the class method takes over again
                if not ok_init then error(err, 0) end
                return
            end
            return orig_init(fc)
        end
        -- any real navigation (folder change) fills the list
        local orig_change = FileChooser.changeToPath
        FileChooser.changeToPath = function(fc, ...)
            fc._grimmory_ink_lazy = nil
            return orig_change(fc, ...)
        end
    end
    -- at KOReader start: the first file manager will be covered
    lazy.pending = wantsGrimmoryFirst()
end

--- Fills the file manager if it was built empty.
local function materializeListing()
    local ok, FileManager = pcall(require, "apps/filemanager/filemanager")
    local fc = ok and FileManager.instance and FileManager.instance.file_chooser
    if fc and fc._grimmory_ink_lazy then
        fc._grimmory_ink_lazy = nil
        fc:refreshPath()
    end
end

local Grimmory = WidgetContainer:extend{
    name = "grimmory-ink", -- KOReader names a plugin after its folder: ui["grimmory-ink"]
    is_doc_only = false,
}

----------------------------------------------------------------------
-- Initialisation
----------------------------------------------------------------------

--- This plugin used to be called "grimmory" and kept its settings in settings/grimmory.lua (a name other
--- Grimmory plugins can use too). Its own file is now settings/grimmory_ink.lua; the first time, the old
--- one is copied over so the connection survives. The old file is left untouched.
local function adoptLegacySettings(dir)
    local new, old = dir .. "/grimmory_ink.lua", dir .. "/grimmory.lua"
    if lfs.attributes(new, "mode") == "file" or lfs.attributes(old, "mode") ~= "file" then
        return
    end
    local src = io.open(old, "rb")
    if not src then return end
    local data = src:read("*a")
    src:close()
    local dst = io.open(new, "wb")
    if not dst then return end
    dst:write(data)
    dst:close()
    logger.info("Grimmory Ink: settings copied from", old)
end

function Grimmory:init()
    adoptLegacySettings(DataStorage:getSettingsDir())
    self.settings = Settings.open()
    self.cache_settings = Settings.open(DataStorage:getSettingsDir() .. "/grimmory_ink_cache.lua")
    self.store = Store.new(self.settings, self.cache_settings)
    self.stack = nil
    self.screen = nil
    self.ui.menu:registerToMainMenu(self)
    Dispatcher:registerAction("grimmory_ink_open", {
        category = "none", event = "GrimmoryInkOpen", title = _("Open Grimmory"), general = true,
    })
    -- Home screen at KOReader start and when returning from reading (like SimpleUI).
    if not self.ui.document and self.settings:get("show_at_startup", true) then
        -- nextTick: the Grimmory screen is stacked before the file manager is first painted
        UIManager:nextTick(function()
            if not self.screen and self:isConfigured() then
                self:openLibrary()
            else
                materializeListing()
            end
        end)
    end
end

--- Download folder: setting, otherwise <KOReader home folder>/Grimmory.
function Grimmory:booksDir()
    local configured = self.settings:get("books_dir")
    if configured and configured ~= "" then
        return configured
    end
    -- Device.home_dir is /mnt/us on a Kindle, $HOME on the desktop (a hard-coded /mnt/us path
    -- cannot be created on a PC).
    local home = G_reader_settings:readSetting("home_dir") or Device.home_dir or "/mnt/us"
    return home .. "/Grimmory"
end

function Grimmory:isConfigured()
    return self.settings:get("base_url", "") ~= "" and self.settings:get("username", "") ~= ""
        and self.settings:get("password", "") ~= ""
end

local function koreaderFs()
    return {
        exists = function(path) return lfs.attributes(path, "mode") == "file" end,
        size = function(path) return lfs.attributes(path, "size") or 0 end,
        mkdir_p = function(path)
            if lfs.attributes(path, "mode") == "directory" then
                return true
            end
            util.makePath(path)
            if lfs.attributes(path, "mode") == "directory" then
                return true
            end
            return nil, "cannot create " .. path
        end,
        remove = function(path) return os.remove(path) end,
    }
end

--- Builds (or rebuilds if the credentials changed) the client, library and progress.
function Grimmory:getStack()
    local base_url = GrimmoryUtil.normalize_base_url(self.settings:get("base_url", ""))
    local username = self.settings:get("username", "")
    local password = self.settings:get("password", "")
    local books_dir = self:booksDir()
    local key = table.concat({ base_url, username, password, books_dir }, "\n")
    if self.stack and self.stack.key == key then
        return self.stack
    end
    local settings = self.settings
    local client = Client.new{
        base_url = base_url,
        username = username,
        password = password,
        transport = Transport,
        json = json,
        store = {
            load = function() return settings:get("refresh_token") end,
            save = function(token)
                settings:set("refresh_token", token)
                settings:flush()
            end,
        },
    }
    local library = Library.new{
        client = client,
        store = self.store,
        fs = koreaderFs(),
        books_dir = books_dir,
        is_supported = function(ext)
            return DocumentRegistry:hasProvider("x." .. ext)
        end,
    }
    local progress = Progress.new{ client = client, store = self.store }
    self.stack = { key = key, client = client, library = library, progress = progress }
    return self.stack
end

----------------------------------------------------------------------
-- Dialog windows
----------------------------------------------------------------------

local dialogs = {
    info = function(text, timeout)
        UIManager:show(InfoMessage:new{ text = text, timeout = timeout })
    end,
    confirm = function(text, ok_text, ok_callback)
        UIManager:show(ConfirmBox:new{ text = text, ok_text = ok_text, ok_callback = ok_callback })
    end,
    input = function(title, hint, callback)
        local dialog
        dialog = InputDialog:new{
            title = title,
            input_hint = hint,
            buttons = {
                {
                    { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
                    {
                        text = _("Search"),
                        is_enter_default = true,
                        callback = function()
                            local value = dialog:getInputText()
                            UIManager:close(dialog)
                            callback(value)
                        end,
                    },
                },
            },
        }
        UIManager:show(dialog)
        dialog:onShowKeyboard()
    end,
    text = function(title, body)
        UIManager:show(TextViewer:new{ title = title, text = body })
    end,
    image = function(path)
        UIManager:show(ImageViewer:new{ file = path, fullscreen = true, with_title_bar = false })
    end,
}

----------------------------------------------------------------------
-- Main screen
----------------------------------------------------------------------

function Grimmory:closeScreen()
    if self.screen then
        UIManager:close(self.screen)
        self.screen = nil
    end
end

function Grimmory:buildApp(stack, screen)
    local Screen = Device.screen
    return App.new{
        library = stack.library,
        store = self.store,
        progress = stack.progress,
        settings = self.settings,
        gettext = _,
        size = function() return Screen:getWidth(), Screen:getHeight(), Screen:getDPI() end,
        platform = {
            status = function()
                local battery
                local power = Device:getPowerDevice()
                if power and power.getCapacity then
                    local ok, level = pcall(power.getCapacity, power)
                    if ok then battery = level end
                end
                return { time = os.date("%H:%M"), battery = battery, online = NetworkMgr:isOnline() }
            end,
            is_online = function() return NetworkMgr:isOnline() end,
            run_online = function(fn) NetworkMgr:runWhenOnline(fn) end,
            schedule = function(delay, fn) UIManager:scheduleIn(delay, fn) end,
            repaint = function() screen:refresh() end,
            force_repaint = function() screen:refresh_now() end,
            open_file = function(path)
                require("apps/reader/readerui"):showReader(path)
            end,
            -- opening = true: we are going to read, no need to list the file manager
            open_menu = function()
                local menu = self.ui and self.ui.menu
                if menu and menu.onShowMenu then menu:onShowMenu() end
            end,
            close = function(opening)
                self:closeScreen()
                if not opening then materializeListing() end
            end,
            choose_dir = function(current, on_confirm)
                require("ui/downloadmgr"):new{ onConfirm = on_confirm }:chooseDir(current)
            end,
            show_login = function() self:showLoginDialog() end,
            logout = function()
                self.settings:set("password", nil)
                self.settings:set("refresh_token", nil)
                self.settings:flush()
                self.stack = nil
            end,
            books_dir = function() return self:booksDir() end,
            cover_dir = DataStorage:getDataDir() .. "/cache/grimmory_covers",
            disk = function()
                local usage = util.diskUsage(self:booksDir()) or util.diskUsage(DataStorage:getDataDir())
                if usage and usage.total and usage.total > 0 then
                    return { total = usage.total * 1024, used = (usage.used or 0) * 1024 }
                end
            end,
            log = logger,
        },
        dialogs = dialogs,
    }
end

function Grimmory:openLibrary()
    local ok, err = pcall(function()
        self:closeScreen()
        local stack = self:getStack()
        local screen = GrimmoryScreen:new{}
        screen.app = self:buildApp(stack, screen)
        self.screen = screen
        UIManager:show(screen)
        -- the white screen is painted first; loading (network) happens on the next tick
        UIManager:nextTick(function()
            if self.screen == screen then
                local ok2, err2 = pcall(function() screen.app:start() end)
                if not ok2 then
                    logger.err("Grimmory: cannot start:", err2)
                    self:closeScreen()
                    UIManager:show(InfoMessage:new{ text = _("An internal error occurred.") })
                end
            end
        end)
    end)
    if not ok then
        logger.err("Grimmory: cannot open:", err)
        self:closeScreen()
        materializeListing()
        UIManager:show(InfoMessage:new{ text = _("An internal error occurred.") })
    end
end

function Grimmory:onGrimmoryInkOpen()
    self:openLibrary()
    return true
end

----------------------------------------------------------------------
-- Connection
----------------------------------------------------------------------

function Grimmory:showLoginDialog()
    local dialog
    dialog = MultiInputDialog:new{
        title = _("Connect to Grimmory"),
        fields = {
            { text = self.settings:get("base_url", ""), hint = "https://server" },
            { text = self.settings:get("username", ""), hint = _("Username") },
            { hint = _("Password (leave empty to keep it)"), text_type = "password" },
        },
        buttons = {
            {
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function() UIManager:close(dialog) end,
                },
                {
                    text = _("Save"),
                    is_enter_default = true,
                    callback = function()
                        local fields = dialog:getFields()
                        local base_url = GrimmoryUtil.normalize_base_url(fields[1])
                        local username = util.trim(fields[2] or "")
                        local password = fields[3] or ""
                        if not GrimmoryUtil.is_valid_base_url(base_url) then
                            UIManager:show(InfoMessage:new{
                                text = _("The address must start with http:// or https://"),
                            })
                            return
                        end
                        self.settings:set("base_url", base_url)
                        self.settings:set("username", username)
                        if password ~= "" then
                            self.settings:set("password", password)
                        end
                        self.settings:set("refresh_token", nil) -- start from a clean session
                        self.settings:flush()
                        self.stack = nil
                        UIManager:close(dialog)
                        UIManager:show(InfoMessage:new{ text = _("Settings saved."), timeout = 2 })
                        if self.screen then
                            UIManager:nextTick(function() self:openLibrary() end) -- restarts with the new credentials
                        end
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

----------------------------------------------------------------------
-- Reading progress
----------------------------------------------------------------------

--- Current position in the open book: { percent (0-100), page } or nil.
function Grimmory:snapshot()
    local ui = self.ui
    local doc = ui and ui.document
    if not doc then
        return nil
    end
    local has_pages = doc.info and doc.info.has_pages
    local ok, fraction, page = pcall(function()
        if has_pages then
            return ui.paging:getLastPercent(), tonumber(ui.paging:getLastProgress())
        end
        return ui.rolling:getLastPercent(), nil
    end)
    if not ok or type(fraction) ~= "number" then
        return nil
    end
    return {
        percent = GrimmoryUtil.round(GrimmoryUtil.clamp(fraction * 100, 0, 100), 2),
        page = page,
    }
end

--- Does the open document come from Grimmory? Returns the book id.
function Grimmory:currentBookId()
    local doc = self.ui and self.ui.document
    if not doc or not doc.file then
        return nil
    end
    return (self.store:find_by_path(doc.file))
end

function Grimmory:pushCurrent(reason)
    if not self.settings:get("sync_progress", true) then
        return
    end
    local id = self:currentBookId()
    if not id then
        return
    end
    local snap = self:snapshot()
    if not snap then
        return
    end
    local stack = self:getStack()
    local outcome, e = stack.progress:record(id, snap, NetworkMgr:isOnline())
    logger.dbg("Grimmory: progression", reason, id, snap.percent, outcome, e and e.kind)
end

function Grimmory:offerRemotePosition(book_id)
    if not NetworkMgr:isOnline() or self.store:queued(book_id) then
        return -- offline, or local position more recent than the server's
    end
    local stack = self:getStack()
    local remote = stack.progress:pull(book_id)
    if not remote or not remote.percent then
        return
    end
    local snap = self:snapshot()
    if not Progress.remote_is_ahead(snap and snap.percent or 0, remote.percent) then
        return
    end
    UIManager:show(ConfirmBox:new{
        text = T(_("The server is at %1. Resume from there?"), GrimmoryUtil.format_percent(remote.percent)),
        ok_text = _("Resume"),
        cancel_text = _("Stay here"),
        ok_callback = function()
            self.ui:handleEvent(Event:new("GotoPercent", remote.percent))
        end,
    })
end

function Grimmory:onReaderReady()
    if not self.settings:get("sync_progress", true) then
        return
    end
    local id = self:currentBookId()
    if not id then
        return
    end
    UIManager:nextTick(function()
        local ok, err = pcall(self.offerRemotePosition, self, id)
        if not ok then
            logger.warn("Grimmory: cannot read the server position:", err)
        end
    end)
end

--- The file manager is closing (Exit / Restart in KOReader's menu, or a book being opened):
--- the Grimmory screen must close too, otherwise it stays alone in the window stack and KOReader does not exit.
function Grimmory:onCloseWidget()
    self:closeScreen()
end

function Grimmory:onCloseDocument()
    -- the file manager about to reappear will be covered by Grimmory: deferred listing
    lazy.pending = wantsGrimmoryFirst()
    local ok, err = pcall(self.pushCurrent, self, "fermeture")
    if not ok then
        logger.warn("Grimmory: cannot send progress:", err)
    end
end

function Grimmory:onSuspend()
    local ok, err = pcall(self.pushCurrent, self, "veille")
    if not ok then
        logger.warn("Grimmory: cannot send progress:", err)
    end
end

function Grimmory:onNetworkConnected()
    if self.store:queue_size() == 0 or not self.settings:get("sync_progress", true) then
        return
    end
    UIManager:nextTick(function()
        local ok, err = pcall(function()
            if self:isConfigured() then
                self:getStack().progress:flush()
            end
        end)
        if not ok then
            logger.warn("Grimmory: cannot resume the upload:", err)
        end
    end)
end

function Grimmory:onFlushSettings()
    self.settings:flush()
end

----------------------------------------------------------------------
-- Menu
----------------------------------------------------------------------

function Grimmory:addToMainMenu(menu_items)
    menu_items.grimmory_ink = {
        text = "Grimmory Ink", -- product name: not translated
        sorting_hint = "tools",
        sub_item_table = {
            {
                text = _("Open Grimmory"),
                callback = function() self:openLibrary() end,
            },
            {
                text = _("Server connection"),
                keep_menu_open = true,
                callback = function() self:showLoginDialog() end,
            },
            {
                text = _("Open at KOReader start"),
                keep_menu_open = true,
                checked_func = function() return self.settings:get("show_at_startup", true) end,
                callback = function()
                    self.settings:set("show_at_startup", not self.settings:get("show_at_startup", true))
                    self.settings:flush()
                end,
            },
        },
    }
end

return Grimmory
