-- Minimal JSON for tests outside KOReader (which provides its own `json` module).
local M = {}

local function utf8_char(cp)
    if cp < 0x80 then
        return string.char(cp)
    elseif cp < 0x800 then
        return string.char(0xC0 + math.floor(cp / 0x40), 0x80 + cp % 0x40)
    end
    return string.char(0xE0 + math.floor(cp / 0x1000), 0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
end

local escapes = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }

local function skip_ws(s, i)
    return s:find("[^ \t\r\n]", i) or #s + 1
end

local decode_value

local function decode_string(s, i)
    local out = {}
    i = i + 1
    while true do
        local c = s:sub(i, i)
        if c == "" then
            error("unterminated string")
        elseif c == '"' then
            return table.concat(out), i + 1
        elseif c == "\\" then
            local n = s:sub(i + 1, i + 1)
            if n == "u" then
                out[#out + 1] = utf8_char(tonumber(s:sub(i + 2, i + 5), 16))
                i = i + 6
            else
                out[#out + 1] = escapes[n] or error("invalid escape")
                i = i + 2
            end
        else
            out[#out + 1] = c
            i = i + 1
        end
    end
end

decode_value = function(s, i)
    i = skip_ws(s, i)
    local c = s:sub(i, i)
    if c == "{" then
        local obj = {}
        i = skip_ws(s, i + 1)
        if s:sub(i, i) == "}" then
            return obj, i + 1
        end
        while true do
            i = skip_ws(s, i)
            local key
            key, i = decode_string(s, i)
            i = skip_ws(s, i)
            assert(s:sub(i, i) == ":", "':' attendu")
            obj[key], i = decode_value(s, i + 1)
            i = skip_ws(s, i)
            local d = s:sub(i, i)
            i = i + 1
            if d == "}" then
                return obj, i
            end
            assert(d == ",", "',' attendue")
        end
    elseif c == "[" then
        local arr = {}
        i = skip_ws(s, i + 1)
        if s:sub(i, i) == "]" then
            return arr, i + 1
        end
        while true do
            arr[#arr + 1], i = decode_value(s, i)
            i = skip_ws(s, i)
            local d = s:sub(i, i)
            i = i + 1
            if d == "]" then
                return arr, i
            end
            assert(d == ",", "',' attendue")
        end
    elseif c == '"' then
        return decode_string(s, i)
    elseif s:sub(i, i + 3) == "true" then
        return true, i + 4
    elseif s:sub(i, i + 4) == "false" then
        return false, i + 5
    elseif s:sub(i, i + 3) == "null" then
        return nil, i + 4
    end
    local num = s:match("^-?%d+%.?%d*[eE]?[+-]?%d*", i)
    assert(num and num ~= "", "invalid JSON value at position " .. i)
    return tonumber(num), i + #num
end

function M.decode(s)
    local v, i = decode_value(s, 1)
    assert(skip_ws(s, i) == #s + 1, "data after the JSON value")
    return v
end

local function encode_string(v)
    return '"' .. v:gsub('[%c"\\]', function(c)
        local map = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }
        return map[c] or string.format("\\u%04x", c:byte())
    end) .. '"'
end

function M.encode(v)
    local t = type(v)
    if t == "nil" then
        return "null"
    elseif t == "boolean" or t == "number" then
        return tostring(v)
    elseif t == "string" then
        return encode_string(v)
    elseif t == "table" then
        if #v > 0 or next(v) == nil then
            local parts = {}
            for _, item in ipairs(v) do
                parts[#parts + 1] = M.encode(item)
            end
            return "[" .. table.concat(parts, ",") .. "]"
        end
        local keys = {}
        for k in pairs(v) do
            keys[#keys + 1] = k
        end
        table.sort(keys)
        local parts = {}
        for _, k in ipairs(keys) do
            parts[#parts + 1] = encode_string(k) .. ":" .. M.encode(v[k])
        end
        return "{" .. table.concat(parts, ",") .. "}"
    end
    error("type non encodable : " .. t)
end

return M
