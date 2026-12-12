--- Pure utility functions (no dependency on KOReader).
local I18n = require("grimmory_ink/i18n")

local M = {}

--- Percent-encodes a string for a URL (RFC 3986, unreserved characters are kept).
function M.urlencode(s)
    s = tostring(s)
    return (s:gsub("[^%w%-%._~]", function(c)
        return string.format("%%%02X", c:byte())
    end))
end

--- Builds a query string sorted by key. An array becomes a repeated key
--- (`status=A&status=B`). `nil` is ignored, booleans become true/false.
function M.encode_query(params)
    if not params then
        return ""
    end
    local keys = {}
    for k in pairs(params) do
        keys[#keys + 1] = k
    end
    table.sort(keys)
    local parts = {}
    for _, k in ipairs(keys) do
        local v = params[k]
        local name = M.urlencode(k)
        if type(v) == "table" then
            for _, item in ipairs(v) do
                parts[#parts + 1] = name .. "=" .. M.urlencode(tostring(item))
            end
        elseif v ~= nil then
            parts[#parts + 1] = name .. "=" .. M.urlencode(tostring(v))
        end
    end
    return table.concat(parts, "&")
end

--- Strips trailing `/` and surrounding whitespace from a base URL.
function M.normalize_base_url(url)
    url = tostring(url or ""):gsub("^%s+", ""):gsub("%s+$", "")
    url = url:gsub("/+$", "")
    return url
end

--- True if the URL starts with http:// or https:// and has a host.
function M.is_valid_base_url(url)
    return url:match("^https?://[^/%s]+") ~= nil
end

--- Assemble base + chemin + query.
function M.join_url(base, path, query)
    local url = M.normalize_base_url(base) .. path
    local q = M.encode_query(query)
    if q ~= "" then
        url = url .. "?" .. q
    end
    return url
end

function M.shallow_copy(t)
    local out = {}
    for k, v in pairs(t or {}) do
        out[k] = v
    end
    return out
end

--- Truncates a string to `max` bytes without splitting a UTF-8 character.
function M.utf8_truncate(s, max)
    if #s <= max then
        return s
    end
    local cut = max
    while cut > 0 do
        local b = s:byte(cut + 1)
        if b == nil or b < 0x80 or b >= 0xC0 then
            break
        end
        cut = cut - 1
    end
    return s:sub(1, cut)
end

--- Safe file name (FAT32, Kindle): removes / \ : * ? " < > | and control characters.
function M.sanitize_filename(name, max)
    name = tostring(name or ""):gsub("[%c/\\:%*%?\"<>|]", "_")
    name = name:gsub("%s+", " "):gsub("^[%s%.]+", ""):gsub("[%s%.]+$", "")
    name = M.utf8_truncate(name, max or 90)
    name = name:gsub("[%s%.]+$", "")
    if name == "" then
        name = "livre"
    end
    return name
end

--- Lower-case extension without the dot ("Book.CBZ" -> "cbz"), or nil.
function M.extension(filename)
    local ext = tostring(filename or ""):match("%.([%w]+)$")
    return ext and ext:lower() or nil
end

--- "2.4 MB", "512 KB" (units and decimal separator follow the language). "?" when unknown.
function M.format_size_kb(kb)
    kb = tonumber(kb)
    if not kb then
        return "?"
    end
    local f = I18n.format()
    if kb < 0.5 then
        return "0 " .. f.kb
    end
    if kb < 1024 then
        return string.format("%d %s", math.floor(kb + 0.5), f.kb)
    end
    local mb = kb / 1024
    local text = mb < 10 and string.format("%.1f", mb) or string.format("%d", math.floor(mb + 0.5))
    return text:gsub("%.", f.decimal) .. " " .. f.mb
end

--- Readable whole percentage: 62.4 -> "62%".
function M.format_percent(p)
    p = tonumber(p) or 0
    local n = math.floor(p + 0.5)
    if n == 0 and p > 0 then n = 1 end -- a non-zero progress never shows as "0%"
    return string.format(I18n.format().percent, n)
end

--- Progress to display: nil when negligible (< 0.1%) (the server sometimes returns 0.05).
function M.visible_percent(p)
    p = tonumber(p)
    if p and p >= 0.1 then
        return p
    end
    return nil
end

--- Rounds to `decimals` decimal places.
function M.round(n, decimals)
    local m = 10 ^ (decimals or 0)
    return math.floor(n * m + 0.5) / m
end

--- Clamps `n` between `lo` and `hi`.
function M.clamp(n, lo, hi)
    if n < lo then
        return lo
    elseif n > hi then
        return hi
    end
    return n
end

--- "A, B" from a list; empty string when there is nothing.
function M.join_authors(authors)
    if type(authors) ~= "table" or #authors == 0 then
        return ""
    end
    return table.concat(authors, ", ")
end

--- Upper-cases a UTF-8 string. Lua's string.upper leaves accented letters untouched, so the
--- Latin-1 letters (à..þ, covering French, Portuguese, Spanish, Italian, German) are mapped
--- here: U+00E0..U+00FE become U+00C0..U+00DE, except the division sign. Also handles œ.
function M.upper(str)
    str = tostring(str or ""):upper()
    return (str:gsub("[\195\197][\128-\191]", function(ch)
        local lead, trail = ch:byte(1), ch:byte(2)
        if lead == 195 and trail >= 0xA0 and trail <= 0xBE and trail ~= 0xB7 then
            return string.char(195, trail - 0x20)
        elseif lead == 197 and trail == 0x93 then
            return "\197\146" -- œ -> Œ
        end
    end))
end

--- Replaces %1, %2... in a template (minimal equivalent of ffi/util.template).
function M.template(str, ...)
    local args = { ... }
    return (str:gsub("%%(%d)", function(n)
        local v = args[tonumber(n)]
        return v ~= nil and tostring(v) or ""
    end))
end

return M
