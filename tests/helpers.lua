-- Shared test tools: fake Grimmory server, fake files, fake storage.
local json = require("json")
local unpack = table.unpack or unpack -- LuaJIT (Lua 5.1) only has `unpack`

local H = {}

H.NOW = 1800000000

--- In-memory key/value storage (same interface as grimmory_ink/settings.lua).
function H.kv()
    local t = {}
    return {
        data = t,
        get = function(_, k, d) local v = t[k]; if v == nil then return d end; return v end,
        set = function(_, k, v) t[k] = v end,
        flush = function() end,
    }
end

--- Fake file system: `files[path] = size`.
function H.fs()
    local fs = { files = {}, dirs = {}, mkdir_fails = false }
    function fs.exists(path) return fs.files[path] ~= nil end
    function fs.size(path) return fs.files[path] or 0 end
    function fs.mkdir_p(path)
        if fs.mkdir_fails then return nil, "disque plein" end
        fs.dirs[path] = true
        return true
    end
    function fs.remove(path) fs.files[path] = nil; return true end
    function fs.rename(from, to)
        if fs.files[from] == nil then return nil, "absent" end
        fs.files[to] = fs.files[from]; fs.files[from] = nil
        return true
    end
    return fs
end

local function ok(data)
    return { code = 200, headers = {}, body = json.encode(data) }
end
H.ok = ok

--- Fake server: `routes` is a list of { method, pattern, respond(req, captures...) }.
-- Requests are logged in `server.calls`. Login is handled automatically.
function H.server(routes, fs)
    local server = { calls = {}, routes = routes or {}, down = false }
    local function handle(req)
        server.calls[#server.calls + 1] = req
        if server.down then
            return { error = "connection refused" }
        end
        if req.url:find("/api/v1/auth/login", 1, true) then
            return ok({ accessToken = "TOK", refreshToken = "REF", expires = (H.NOW + 7200) * 1000 })
        end
        for _, r in ipairs(server.routes) do
            if (not r.method or r.method == (req.method or "GET")) then
                local captures = { req.url:match(r.pattern) }
                if #captures > 0 or req.url:find(r.pattern, 1, true) then
                    return r.respond(req, unpack(captures))
                end
            end
        end
        return { code = 404, headers = {}, body = "" }
    end
    server.transport = {
        request = function(req) return handle(req) end,
        download = function(req)
            local res = handle(req)
            if res.code == 200 and fs then
                fs.files[req.path] = res.size or 2048
            end
            return res
        end,
    }
    -- Usable with `.` or `:`: the pattern is always the last argument.
    function server.count(...)
        local pattern = select(select("#", ...), ...)
        local n = 0
        for _, c in ipairs(server.calls) do
            if c.url:find(pattern, 1, true) then n = n + 1 end
        end
        return n
    end
    function server.last(...)
        local pattern = select(select("#", ...), ...)
        for i = #server.calls, 1, -1 do
            if server.calls[i].url:find(pattern, 1, true) then return server.calls[i] end
        end
    end
    return server
end

--- A test book.
function H.book(id, extra)
    local b = {
        id = id, title = "Book " .. id, authors = { "Author " .. id }, seriesName = nil,
        readStatus = nil, readProgress = nil, primaryFileId = 1000 + id, primaryFileType = "EPUB",
        primaryFileName = "book" .. id .. ".epub", fileSizeKb = 2048, coverUpdatedOn = "2026-01-01T00:00:00Z",
        addedOn = "2026-01-01T00:00:00Z", description = "must not be kept", isbn13 = "x",
    }
    for k, v in pairs(extra or {}) do b[k] = v end
    return b
end

function H.page(items, has_next)
    return ok({ content = items, page = 0, size = 50, totalElements = #items, totalPages = 1, hasNext = has_next or false })
end

return H
