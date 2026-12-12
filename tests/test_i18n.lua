-- Internationalisation: every language is complete, placeholders match, formats and plurals.
local I18n = require("grimmory_ink/i18n")
local util = require("grimmory_ink/util")
local Layout = require("grimmory_ink/layout")
local Draw = require("grimmory_ink/draw")

local LANGS = { "fr", "pt", "es", "it", "de", "zh", "ja" }

--- Reads every .lua file of the plugin (not the translations) and returns the English message ids.
local function source_ids()
    local ids, seen = {}, {}
    local function add(id)
        if not seen[id] then seen[id] = true; ids[#ids + 1] = id end
    end
    local pipe = io.popen("find grimmory-ink.koplugin -name '*.lua' -not -path '*/i18n/*' -not -name '_meta.lua'")
    for path in pipe:lines() do
        local f = io.open(path, "r")
        local src = f:read("*a")
        f:close()
        for id in src:gmatch("[^%w_]_%(\"(.-)\"%)") do add(id) end
        for id in src:gmatch("T%(\"(.-)\"") do add(id) end
        for one, many in src:gmatch("nlabel%(ctx, [^,]+, \"(.-)\", \"(.-)\"%)") do add(one); add(many) end
    end
    pipe:close()
    return ids
end

local function placeholders(s)
    local found = {}
    for n in s:gmatch("%%(%d)") do found[#found + 1] = n end
    table.sort(found)
    return table.concat(found, ",")
end

local function with_language(code, fn)
    local saved_src, saved_fb = I18n.language_source, I18n.fallback
    I18n.language_source = function() return code end
    local ok, err = pcall(fn)
    I18n.language_source, I18n.fallback = saved_src, saved_fb
    if not ok then error(err, 0) end
end

test("i18n: the source contains the strings we expect to translate", function()
    local ids = source_ids()
    truthy(#ids > 100, "found " .. #ids .. " message ids")
end)

for _, code in ipairs(LANGS) do
    test("i18n " .. code .. ": every message id is translated, no stale entries", function()
        local lang = require("grimmory_ink/i18n/" .. code)
        local ids = source_ids()
        local wanted = {}
        for _, id in ipairs(ids) do
            wanted[id] = true
            local tr = lang.strings[id]
            truthy(tr and tr ~= "", "missing translation: " .. id)
        end
        for id in pairs(lang.strings) do
            truthy(wanted[id], "stale translation (not used by the code): " .. id)
        end
    end)

    test("i18n " .. code .. ": placeholders %1 %2 %3 are kept", function()
        local lang = require("grimmory_ink/i18n/" .. code)
        for id, tr in pairs(lang.strings) do
            eq(placeholders(tr), placeholders(id), code .. ": " .. id)
        end
    end)

    test("i18n " .. code .. ": formats are complete", function()
        local f = require("grimmory_ink/i18n/" .. code).format
        truthy(f.decimal and f.kb and f.mb and f.percent)
        truthy(f.percent:find("%%d"), "percent format has %d")
    end)
end

test("i18n: normalizes KOReader language codes", function()
    eq(I18n.normalize("fr"), "fr")
    eq(I18n.normalize("pt_BR"), "pt")
    eq(I18n.normalize("pt_PT"), "pt")
    eq(I18n.normalize("zh_CN"), "zh")
    eq(I18n.normalize("zh_CN.utf8"), "zh")
    eq(I18n.normalize("zh_TW"), "en", "Traditional Chinese is not shipped")
    eq(I18n.normalize("ja"), "ja")
    eq(I18n.normalize("it_IT"), "it")
    eq(I18n.normalize("de"), "de")
    eq(I18n.normalize("es"), "es")
    eq(I18n.normalize("C"), "en")
    eq(I18n.normalize(nil), "en")
    eq(I18n.normalize("nl_NL"), "en")
end)

test("i18n: translate follows the language, falls back to English", function()
    with_language("fr", function()
        eq(I18n.translate("Cancel"), "Annuler")
        eq(I18n.translate("A string nobody translated"), "A string nobody translated")
    end)
    with_language("ja", function() eq(I18n.translate("Search"), "検索") end)
    with_language("zh_CN", function() eq(I18n.translate("Search"), "搜索") end)
    with_language("C", function() eq(I18n.translate("Search"), "Search") end)
    with_language("en_US", function() eq(I18n.translate("Search"), "Search") end)
    eq(I18n.translate("Search"), "Search", "no language source = English")
end)

test("i18n: a language we do not ship uses KOReader's own translation when it has one", function()
    with_language("nl_NL", function()
        I18n.fallback = function(id) return id == "Cancel" and "Annuleren" or id end
        eq(I18n.translate("Cancel"), "Annuleren")
        eq(I18n.translate("Search"), "Search")
    end)
    with_language("en_US", function()
        I18n.fallback = function() return "SHOULD NOT BE USED" end
        eq(I18n.translate("Cancel"), "Cancel", "English never asks KOReader")
    end)
end)

test("i18n: plural rule per language (0 is singular in French and Portuguese)", function()
    with_language("fr", function() eq(I18n.is_singular(0), true); eq(I18n.is_singular(1), true); eq(I18n.is_singular(2), false) end)
    with_language("pt_BR", function() eq(I18n.is_singular(0), true); eq(I18n.is_singular(2), false) end)
    with_language("de", function() eq(I18n.is_singular(0), false); eq(I18n.is_singular(1), true) end)
    with_language("ja", function() eq(I18n.is_singular(5), true) end)
    eq(I18n.is_singular(0), false, "English: 0 books")
end)

test("i18n: sizes and percentages follow the language", function()
    eq(util.format_size_kb(2400), "2.3 MB")
    eq(util.format_percent(62), "62%")
    with_language("fr", function()
        eq(util.format_size_kb(2400), "2,3 Mo")
        eq(util.format_size_kb(512), "512 Ko")
        eq(util.format_size_kb(0), "0 Ko")
        eq(util.format_percent(62), "62 %")
    end)
    with_language("de", function() eq(util.format_size_kb(2400), "2,3 MB"); eq(util.format_percent(5), "5 %") end)
    with_language("ja", function() eq(util.format_size_kb(2400), "2.3 MB"); eq(util.format_percent(5), "5%") end)
end)

test("i18n: layouts render in every language without leaving English words behind", function()
    for _, code in ipairs(LANGS) do
        with_language(code, function()
            local d = Draw.new(1072, 1448)
            local ctx = {
                d = d, _ = I18n.translate, T = util.template, status = { time = "09:41", battery = 74, online = true },
                online = true, active = "home", cover_path = function() end, is_local = function() return false end,
                percent = function() end, supported = function() return true end,
            }
            Layout.home(ctx, { reading = {}, reading_pcts = {}, recent = {}, shelves = { { id = 1, name = "X", bookCount = 1 } },
                local_count = 2, local_size_kb = 2000 })
            local labels = {}
            for _, op in ipairs(d.ops) do if op.k == "text" and op.text then labels[op.text] = true end end
            local same_in_language = { it = { Home = true } } -- "Home" is also the Italian word
            for _, english in ipairs({ "Continue reading", "Recently added", "Shelves", "Library", "Settings", "Search", "Home" }) do
                if not (same_in_language[code] and same_in_language[code][english]) then
                    truthy(not labels[english] and not labels[english:upper()], code .. ": still English: " .. english)
                end
            end
        end)
    end
end)

test("i18n: plural labels in French (0 and 1 singular, 2 plural) and Japanese (no plural)", function()
    local function label(code, n)
        local out
        with_language(code, function()
            local d = Draw.new(1072, 1448)
            local ctx = { d = d, _ = I18n.translate, T = util.template, status = {}, online = true, active = "shelves",
                cover_path = function() end, is_local = function() return false end, percent = function() end,
                supported = function() return true end }
            Layout.shelves(ctx, { shelves = { { id = 1, name = "S", bookCount = n } } })
            for _, op in ipairs(d.ops) do if op.k == "text" and op.text and op.text:find(tostring(n), 1, true) and op.align == "right" then out = op.text end end
        end)
        return out
    end
    eq(label("fr", 0), "0 livre")
    eq(label("fr", 1), "1 livre")
    eq(label("fr", 2), "2 livres")
    eq(label("en", 0), "0 books")
    eq(label("en", 1), "1 book")
    eq(label("ja", 3), "3 冊")
end)
