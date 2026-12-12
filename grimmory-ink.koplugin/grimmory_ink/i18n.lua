--- Internationalisation of the plugin's own strings (no dependency on KOReader).
--
-- KOReader has no per-plugin translation mechanism (its .po files are global), so the
-- translations ship with the plugin: one table per language in grimmory_ink/i18n/<code>.lua,
-- keyed by the English source string.
--
-- The UI language follows KOReader's language. `I18n.language_source` returns KOReader's
-- current language code ("fr", "pt_BR", "zh_CN", "ja", ...); main.lua sets it. Without it the
-- plugin is in English. Supported: English (source), French, Portuguese, Spanish, Italian,
-- German, Simplified Chinese, Japanese. Any other language falls back to KOReader's own
-- translation of the English string when it has one, then to English.

local I18n = {}

-- Called to get KOReader's language code; nil = English.
I18n.language_source = nil
-- Called with an English string to get KOReader's own translation (optional).
I18n.fallback = nil

local SUPPORTED = { fr = true, pt = true, es = true, it = true, de = true, zh = true, ja = true }

local ENGLISH = {
    singular = function(n) return n == 1 end,
    format = { decimal = ".", kb = "KB", mb = "MB", percent = "%d%%" },
    strings = {},
}

local cache = {}

--- Maps a KOReader language code to a supported language, or "en".
-- "pt_BR.utf8" -> "pt", "zh_CN" -> "zh". Traditional Chinese (zh_TW, zh_HK) is not translated.
function I18n.normalize(code)
    code = tostring(code or ""):lower():gsub("%..*$", ""):gsub("@.*$", "")
    local lang, region = code:match("^(%a+)[_%-]?(%a*)")
    if not lang then
        return "en"
    end
    if lang == "zh" and (region == "tw" or region == "hk" or region == "mo" or region == "hant") then
        return "en"
    end
    return SUPPORTED[lang] and lang or "en"
end

--- Current language code ("en" when unknown).
function I18n.language()
    return I18n.normalize(I18n.language_source and I18n.language_source() or nil)
end

local function load(lang)
    if lang == "en" then
        return ENGLISH
    end
    if cache[lang] == nil then
        local ok, tbl = pcall(require, "grimmory_ink/i18n/" .. lang)
        cache[lang] = ok and type(tbl) == "table" and tbl or false
    end
    return cache[lang] or ENGLISH
end

local function is_english(code)
    code = tostring(code or ""):lower()
    return code == "" or code == "c" or code == "posix" or code:match("^en") ~= nil
end

--- Translates an English source string into the current language.
function I18n.translate(msgid)
    local raw = I18n.language_source and I18n.language_source() or nil
    local lang = I18n.normalize(raw)
    local tr = load(lang).strings[msgid]
    if tr and tr ~= "" then
        return tr
    end
    if lang == "en" and I18n.fallback and not is_english(raw) then
        -- a language we do not ship (or Traditional Chinese): use what KOReader already knows
        return I18n.fallback(msgid)
    end
    return msgid
end

--- True when a count is written with the singular form in the current language.
function I18n.is_singular(n)
    return load(I18n.language()).singular(tonumber(n) or 0)
end

--- Number and unit formats of the current language: { decimal, kb, mb, percent }.
function I18n.format()
    return load(I18n.language()).format
end

--- Language codes the plugin ships.
function I18n.supported()
    local list = { "en" }
    for code in pairs(SUPPORTED) do list[#list + 1] = code end
    table.sort(list)
    return list
end

--- Test helper: forget the loaded language tables.
function I18n._reset()
    cache = {}
end

return I18n
