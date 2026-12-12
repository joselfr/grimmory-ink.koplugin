local Client = require("grimmory_ink/client")
local json = require("json")

--- Fake transport: `handler(req)` returns the response; all calls are logged.
local function fake_transport(handler)
    local t = { calls = {} }
    function t.request(req)
        t.calls[#t.calls + 1] = req
        return handler(req)
    end
    function t.download(req)
        t.calls[#t.calls + 1] = req
        return handler(req)
    end
    return t
end

local function ok(data)
    return { code = 200, headers = {}, body = json.encode(data) }
end

local NOW = 1800000000 -- realistic fake clock (the server returns milliseconds)
local function tokens(access, refresh, lifetime_s)
    return { accessToken = access, refreshToken = refresh, expires = (NOW + lifetime_s) * 1000, isDefaultPassword = false }
end

local function new_client(transport, extra)
    local opts = {
        base_url = "https://srv.test/",
        username = "reader",
        password = "secret",
        transport = transport,
        json = json,
        now = function() return NOW end,
    }
    for k, v in pairs(extra or {}) do
        opts[k] = v
    end
    return Client.new(opts)
end

local function header(req, name)
    return req.headers[name]
end

test("login succeeded: keeps the tokens and saves the refresh token", function()
    local saved
    local t = fake_transport(function(req)
        eq(req.method, "POST")
        eq(req.url, "https://srv.test/api/v1/auth/login")
        eq(json.decode(req.body), { username = "reader", password = "secret" })
        eq(header(req, "Authorization"), nil)
        return ok(tokens("A1", "R1", 7200))
    end)
    local c = new_client(t, { store = { load = function() return nil end, save = function(v) saved = v end } })
    truthy(c:login())
    eq(c.access_token, "A1")
    eq(saved, "R1")
end)

test("login without credentials: configuration error, no network call", function()
    local t = fake_transport(function() error("must not be called") end)
    local c = new_client(t, { password = "" })
    local res, e = c:login()
    eq(res, nil)
    eq(e.kind, "config")
    eq(#t.calls, 0)
end)

test("login refused (401): authentication error", function()
    local t = fake_transport(function() return { code = 401, headers = {}, body = "" } end)
    local _, e = new_client(t):login()
    eq(e.kind, "auth")
    eq(e.code, 401)
end)

test("network error: kind = network", function()
    local t = fake_transport(function() return { error = "connection refused" } end)
    local _, e = new_client(t):login()
    eq(e.kind, "network")
    eq(e.message, "connection refused")
end)

test("authenticated request: implicit login then Bearer header", function()
    local t = fake_transport(function(req)
        if req.url:find("/auth/login") then
            return ok(tokens("A1", "R1", 7200))
        end
        eq(header(req, "Authorization"), "Bearer A1")
        eq(req.url, "https://srv.test/api/v1/app/books?page=0&series=Foundation%20Cycle&size=2")
        return ok({ content = {}, hasNext = false })
    end)
    local res = new_client(t):list_books({ page = 0, size = 2, series = { "Foundation Cycle" } })
    eq(res.hasNext, false)
    eq(#t.calls, 2)
end)

test("a valid token is reused without logging in again", function()
    local logins = 0
    local t = fake_transport(function(req)
        if req.url:find("/auth/login") then
            logins = logins + 1
            return ok(tokens("A1", "R1", 7200))
        end
        return ok({ content = {} })
    end)
    local c = new_client(t)
    c:list_series({}); c:list_authors({}); c:me()
    eq(logins, 1)
end)

test("token close to expiry: refreshed before the request", function()
    local refreshed = false
    local t = fake_transport(function(req)
        if req.url:find("/auth/refresh") then
            refreshed = true
            eq(json.decode(req.body), { refreshToken = "R1" })
            return ok(tokens("A2", "R2", 7200))
        end
        return ok({ content = {} })
    end)
    local c = new_client(t)
    c:_apply_tokens(tokens("A1", "R1", 30)) -- expires in 30 s: below the 60 s margin
    c:list_series({})
    truthy(refreshed, "refresh called")
    eq(c.access_token, "A2")
end)

test("a 401 triggers a refresh then a single retry", function()
    local booklist_calls = 0
    local t = fake_transport(function(req)
        if req.url:find("/auth/refresh") then
            return ok(tokens("A2", "R2", 7200))
        end
        booklist_calls = booklist_calls + 1
        if header(req, "Authorization") == "Bearer A1" then
            return { code = 401, headers = {}, body = "" }
        end
        eq(header(req, "Authorization"), "Bearer A2")
        return ok({ content = { { id = 1 } } })
    end)
    local c = new_client(t)
    c:_apply_tokens(tokens("A1", "R1", 7200))
    local res = c:list_books({})
    eq(res.content[1].id, 1)
    eq(booklist_calls, 2)
end)

test("refresh refused: falls back to login and forgets the old refresh token", function()
    local saved = "R1"
    local t = fake_transport(function(req)
        if req.url:find("/auth/refresh") then
            return { code = 401, headers = {}, body = "" }
        end
        if req.url:find("/auth/login") then
            return ok(tokens("A3", "R3", 7200))
        end
        return ok({ content = {} })
    end)
    local c = new_client(t, { store = { load = function() return saved end, save = function(v) saved = v end } })
    truthy(c:list_series({}))
    eq(c.access_token, "A3")
    eq(saved, "R3")
end)

test("login with an empty response: decode error, no crash", function()
    local t = fake_transport(function() return { code = 200, headers = {}, body = "" } end)
    local res, e = new_client(t):login()
    eq(res, nil)
    eq(e.kind, "decode")
end)

test("erreur HTTP 500 : kind = server", function()
    local t = fake_transport(function(req)
        if req.url:find("/auth/login") then return ok(tokens("A1", "R1", 7200)) end
        return { code = 500, headers = {}, body = "" }
    end)
    local res, e = new_client(t):list_series({})
    eq(res, nil)
    eq(e.kind, "server")
end)

test("invalid JSON response: kind = decode", function()
    local t = fake_transport(function(req)
        if req.url:find("/auth/login") then return ok(tokens("A1", "R1", 7200)) end
        return { code = 200, headers = {}, body = "<html>not json</html>" }
    end)
    local _, e = new_client(t):me()
    eq(e.kind, "decode")
end)

test("the series name is encoded in the path", function()
    local seen
    local t = fake_transport(function(req)
        if req.url:find("/auth/login") then return ok(tokens("A1", "R1", 7200)) end
        seen = req.url
        return ok({ content = {} })
    end)
    new_client(t):series_books("The Lord of the Rings / Volume 1", { size = 5 })
    eq(seen, "https://srv.test/api/v1/app/series/The%20Lord%20of%20the%20Rings%20%2F%20Volume%201/books?size=5")
end)

test("fetch_all walks through all pages and stops on hasNext = false", function()
    local pages_asked = {}
    local t = fake_transport(function(req)
        if req.url:find("/auth/login") then return ok(tokens("A1", "R1", 7200)) end
        local page = tonumber(req.url:match("page=(%d+)"))
        pages_asked[#pages_asked + 1] = page
        return ok({ content = { { n = page * 2 }, { n = page * 2 + 1 } }, hasNext = page < 2 })
    end)
    local items = new_client(t):fetch_all("list_series", { size = 2 })
    eq(#items, 6)
    eq(pages_asked, { 0, 1, 2 })
end)

test("fetch_all respects the max_pages safeguard", function()
    local n = 0
    local t = fake_transport(function(req)
        if req.url:find("/auth/login") then return ok(tokens("A1", "R1", 7200)) end
        n = n + 1
        return ok({ content = { { id = n } }, hasNext = true })
    end)
    local items = new_client(t):fetch_all("list_authors", {}, 3)
    eq(#items, 3)
end)

test("fetch_all propagates a page error", function()
    local t = fake_transport(function(req)
        if req.url:find("/auth/login") then return ok(tokens("A1", "R1", 7200)) end
        return { code = 500, headers = {}, body = "" }
    end)
    local items, e = new_client(t):fetch_all("list_books", {})
    eq(items, nil)
    eq(e.kind, "server")
end)

--- Fake file system: records the operations.
local function fake_fs()
    local fs = { renamed = {}, removed = {} }
    function fs.rename(from, to) fs.renamed[#fs.renamed + 1] = { from, to }; return true end
    function fs.remove(path) fs.removed[#fs.removed + 1] = path; return true end
    return fs
end

test("download: writes to a .part file then renames the final file", function()
    local t = fake_transport(function(req)
        if req.url:find("/auth/login") then return ok(tokens("A1", "R1", 7200)) end
        eq(req.url, "https://srv.test/api/v1/books/42/download")
        eq(req.path, "/tmp/livre.epub.part")
        eq(header(req, "Authorization"), "Bearer A1")
        return { code = 200, headers = {} }
    end)
    local fs = fake_fs()
    local path = new_client(t, { fs = fs }):download_book(42, "/tmp/livre.epub")
    eq(path, "/tmp/livre.epub")
    eq(fs.renamed, { { "/tmp/livre.epub.part", "/tmp/livre.epub" } })
    eq(fs.removed, {})
end)

test("download: a failure removes the partial file and renames nothing", function()
    local t = fake_transport(function(req)
        if req.url:find("/auth/login") then return ok(tokens("A1", "R1", 7200)) end
        return { code = 404, headers = {} }
    end)
    local fs = fake_fs()
    local path, e = new_client(t, { fs = fs }):download_book(42, "/tmp/livre.epub")
    eq(path, nil)
    eq(e.kind, "not_found")
    eq(fs.renamed, {})
    eq(fs.removed, { "/tmp/livre.epub.part" })
end)

test("download: network failure during the transfer", function()
    local t = fake_transport(function(req)
        if req.url:find("/auth/login") then return ok(tokens("A1", "R1", 7200)) end
        return { error = "timeout" }
    end)
    local fs = fake_fs()
    local _, e = new_client(t, { fs = fs }):download_book(7, "/tmp/x.epub")
    eq(e.kind, "network")
    eq(fs.removed, { "/tmp/x.epub.part" })
end)

test("download_thumbnail: right path and token required", function()
    local seen
    local t = fake_transport(function(req)
        if req.url:find("/auth/login") then return ok(tokens("A1", "R1", 7200)) end
        seen = req
        return { code = 200, headers = {} }
    end)
    new_client(t, { fs = fake_fs() }):download_thumbnail(9, "/tmp/c.jpg")
    eq(seen.url, "https://srv.test/api/v1/media/book/9/thumbnail")
    eq(header(seen, "Authorization"), "Bearer A1")
end)

test("download: a 401 triggers a new login then retries", function()
    local downloads = 0
    local t = fake_transport(function(req)
        if req.url:find("/auth/refresh") then return { code = 401, headers = {}, body = "" } end
        if req.url:find("/auth/login") then return ok(tokens("A" .. (downloads + 1), "R1", 7200)) end
        downloads = downloads + 1
        if downloads == 1 then return { code = 401, headers = {} } end
        return { code = 200, headers = {} }
    end)
    local fs = fake_fs()
    local path = new_client(t, { fs = fs }):download_book(5, "/tmp/y.epub")
    eq(path, "/tmp/y.epub")
    eq(downloads, 2)
end)
