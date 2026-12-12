--- Persistent plugin settings (KOReader's `settings/grimmory_ink.lua` file).
local DataStorage = require("datastorage")
local LuaSettings = require("luasettings")

local Settings = {}
Settings.__index = Settings

function Settings.open(path)
    local self = setmetatable({}, Settings)
    self.store = LuaSettings:open(path or (DataStorage:getSettingsDir() .. "/grimmory_ink.lua"))
    return self
end

function Settings:get(key, default)
    local value = self.store:readSetting(key)
    if value == nil then
        return default
    end
    return value
end

function Settings:set(key, value)
    if value == nil then
        self.store:delSetting(key)
    else
        self.store:saveSetting(key, value)
    end
end

function Settings:flush()
    self.store:flush()
end

return Settings
