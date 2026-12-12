--- Client for Grimmory's REST API (v3.x), with no dependency on KOReader.
--
-- Dependencies are injected so the client can be tested off-device:
--   opts.transport  { request(req) -> res, download(req) -> res }
--   opts.json       { encode(table) -> string, decode(string) -> table }
--   opts.store      (optional) { load() -> refresh_token|nil, save(refresh_token|nil) }
--   opts.now        (optional) clock function in seconds, default os.time
--   opts.fs         (optional) { rename, remove }, default os.rename / os.remove
--
-- Transport contract:
--   request({ method, url, headers, body }) -> { code, headers, body, error }
--   download({ url, headers, path })        -> { code, headers, error }
--   `code` is the HTTP status (number). On network failure: code = nil and
--   `error` holds the message.
--
-- All public methods return `result` or `nil, error`, where
-- `error` is { kind = "config"|"network"|"auth"|"not_found"|"server"|"http"|"decode"|"io",
--                code = <statut HTTP>, message = <texte technique> }.

local util = require("grimmory_ink/util")

local Client = {}
Client.__index = Client

local TOKEN_MARGIN = 60 -- seconds: a token expiring in less than a minute is renewed

local function make_error(kind, message, code)
    return { kind = kind, message = message, code = code }
end

function Client.new(opts)
    assert(opts and opts.transport, "transport requis")
    assert(opts.json, "json requis")
    local self = setmetatable({}, Client)
    self.base_url = util.normalize_base_url(opts.base_url)
    self.username = opts.username
    self.password = opts.password
    self.transport = opts.transport
    self.json = opts.json
    self.store = opts.store
    self.now = opts.now or os.time
    self.fs = opts.fs or { rename = os.rename, remove = os.remove }
    self.access_token = nil
    self.expires_at = nil
    self.refresh_token = self.store and self.store.load() or nil
    return self
end

----------------------------------------------------------------------
-- Jetons
----------------------------------------------------------------------

function Client:_apply_tokens(t)
    self.access_token = t.accessToken
    if t.refreshToken then
        self.refresh_token = t.refreshToken
        if self.store then
            self.store.save(self.refresh_token)
        end
    end
    local exp = tonumber(t.expires)
    if exp and exp > 1e11 then
        self.expires_at = exp / 1000 -- Grimmory returns a timestamp in milliseconds
    elseif exp then
        self.expires_at = self.now() + exp
    else
        self.expires_at = self.now() + 3600
    end
end

function Client:_forget_access_token()
    self.access_token = nil
    self.expires_at = nil
end

function Client:_forget_refresh_token()
    self.refresh_token = nil
    if self.store then
        self.store.save(nil)
    end
end

function Client:_token_is_fresh()
    return self.access_token ~= nil
        and self.expires_at ~= nil
        and (self.expires_at - self.now()) > TOKEN_MARGIN
end

--- Authentication with username / password.
function Client:login()
    if self.base_url == "" or not self.username or self.username == ""
        or not self.password or self.password == "" then
        return nil, make_error("config", "server, username or password missing")
    end
    local data, e = self:_call("POST", "/api/v1/auth/login", {
        body = { username = self.username, password = self.password },
    }, false)
    if not data then
        return nil, e
    end
    if type(data) ~= "table" or type(data.accessToken) ~= "string" then
        return nil, make_error("decode", "login response without accessToken")
    end
    self:_apply_tokens(data)
    return true
end

--- Renews the access token using the refresh token.
function Client:refresh()
    if not self.refresh_token then
        return nil, make_error("auth", "no refresh token")
    end
    local data, e = self:_call("POST", "/api/v1/auth/refresh", {
        body = { refreshToken = self.refresh_token },
    }, false)
    if type(data) ~= "table" or type(data.accessToken) ~= "string" then
        self:_forget_refresh_token()
        return nil, e or make_error("decode", "invalid refresh response")
    end
    self:_apply_tokens(data)
    return true
end

--- Guarantees a valid token: reuses the current one, otherwise refreshes, otherwise logs in again.
function Client:ensure_token(force)
    if not force and self:_token_is_fresh() then
        return true
    end
    if self.refresh_token then
        local ok = self:refresh()
        if ok then
            return true
        end
    end
    return self:login()
end

----------------------------------------------------------------------
-- Requests
----------------------------------------------------------------------

function Client:_headers(with_auth, extra)
    local headers = {
        ["Accept"] = "application/json",
        ["Accept-Encoding"] = "identity",
    }
    if with_auth and self.access_token then
        headers["Authorization"] = "Bearer " .. self.access_token
    end
    for k, v in pairs(extra or {}) do
        headers[k] = v
    end
    return headers
end

local function classify(res)
    if res.error or type(res.code) ~= "number" then
        return make_error("network", res.error or "no response from the server")
    end
    local code = res.code
    if code >= 200 and code < 300 then
        return nil
    elseif code == 401 or code == 403 then
        return make_error("auth", "access denied (HTTP " .. code .. ")", code)
    elseif code == 404 then
        return make_error("not_found", "not found (HTTP 404)", code)
    elseif code >= 500 then
        return make_error("server", "server error (HTTP " .. code .. ")", code)
    end
    return make_error("http", "unexpected response (HTTP " .. code .. ")", code)
end

--- Sends a JSON request and decodes the response. `with_auth` adds the token.
function Client:_call(method, path, opts, with_auth)
    opts = opts or {}
    local headers = self:_headers(with_auth)
    local body
    if opts.body ~= nil then
        body = self.json.encode(opts.body)
        headers["Content-Type"] = "application/json"
    end
    local res = self.transport.request({
        method = method,
        url = util.join_url(self.base_url, path, opts.query),
        headers = headers,
        body = body,
        timeouts = opts.timeouts, -- { block, total } in seconds, optional
    })
    local e = classify(res)
    if e then
        return nil, e, res
    end
    if res.body == nil or res.body == "" then
        return true, nil, res
    end
    local ok, data = pcall(self.json.decode, res.body)
    if not ok then
        return nil, make_error("decode", "unreadable JSON response"), res
    end
    return data, nil, res
end

--- Authenticated request with a single retry after a 401.
function Client:request(method, path, opts)
    local ok, e = self:ensure_token()
    if not ok then
        return nil, e
    end
    local data, err, res = self:_call(method, path, opts, true)
    if not data and err and err.kind == "auth" and res and res.code == 401 then
        self:_forget_access_token()
        local ok2, e2 = self:ensure_token(true)
        if not ok2 then
            return nil, e2
        end
        data, err = self:_call(method, path, opts, true)
    end
    return data, err
end

----------------------------------------------------------------------
-- Endpoints (voir docs/architecture.md)
----------------------------------------------------------------------

function Client:me()
    return self:request("GET", "/api/v1/app/users/me")
end

function Client:list_books(params)
    return self:request("GET", "/api/v1/app/books", { query = params })
end

function Client:get_book(book_id)
    return self:request("GET", "/api/v1/app/books/" .. util.urlencode(book_id))
end

function Client:list_series(params)
    return self:request("GET", "/api/v1/app/series", { query = params })
end

function Client:series_books(series_name, params)
    return self:request("GET", "/api/v1/app/series/" .. util.urlencode(series_name) .. "/books",
        { query = params })
end

function Client:list_authors(params)
    return self:request("GET", "/api/v1/app/authors", { query = params })
end

function Client:list_shelves(params)
    return self:request("GET", "/api/v1/app/shelves", { query = params })
end

function Client:list_magic_shelves(params)
    return self:request("GET", "/api/v1/app/shelves/magic", { query = params })
end

--- Reading progress of a book (percentage from 0 to 100, one block per format).
function Client:book_progress(book_id)
    return self:request("GET", "/api/v1/app/books/" .. util.urlencode(book_id) .. "/progress",
        { timeouts = { block = 8, total = 15 } })
end

--- Sends the progress (UpdateProgressRequest). Short timeouts: called when closing.
function Client:update_progress(book_id, payload)
    return self:request("PUT", "/api/v1/app/books/" .. util.urlencode(book_id) .. "/progress",
        { body = payload, timeouts = { block = 8, total = 15 } })
end

--- Changes the reading status: UNREAD, READING, READ...
function Client:set_status(book_id, status)
    return self:request("PUT", "/api/v1/app/books/" .. util.urlencode(book_id) .. "/status",
        { body = { status = status } })
end

--- Libraries (id, name, server paths). `app/libraries` returns a 500 error on some servers.
function Client:list_libraries()
    return self:request("GET", "/api/v1/libraries")
end

--- Filter options: counters per library, author, series...
function Client:filter_options()
    return self:request("GET", "/api/v1/app/filter-options")
end

function Client:magic_shelf_books(shelf_id, params)
    return self:request("GET", "/api/v1/app/shelves/magic/" .. util.urlencode(shelf_id) .. "/books",
        { query = params })
end

--- Walks through all pages returned by `fetch_page(query)` and returns the full list.
-- Accepts a paginated response ({content, hasNext}) or a plain array.
-- @param fetch_page   function(query) -> page | nil, err
-- @param params       query parameters (the `page` key is handled here)
-- @param max_pages    safeguard, 100 by default
function Client:paginate(fetch_page, params, max_pages)
    local query = util.shallow_copy(params)
    query.size = query.size or 50
    local items = {}
    for page = 0, (max_pages or 100) - 1 do
        query.page = page
        local res, e = fetch_page(query)
        if not res then
            return nil, e
        end
        if res.content then
            for _, item in ipairs(res.content) do
                items[#items + 1] = item
            end
            if not res.hasNext then
                break
            end
        else
            for _, item in ipairs(res) do -- plain array response: a single page
                items[#items + 1] = item
            end
            break
        end
    end
    return items
end

--- Variant by method name: "list_books" | "list_series" | "list_authors" | ...
function Client:fetch_all(method_name, params, max_pages)
    return self:paginate(function(query)
        return self[method_name](self, query)
    end, params, max_pages)
end

----------------------------------------------------------------------
-- Fichiers
----------------------------------------------------------------------

--- Downloads `path` to `dest_path` through a temporary `.part` file.
-- The final file only appears once the download is complete.
function Client:download(path, dest_path, opts)
    local ok, e = self:ensure_token()
    if not ok then
        return nil, e
    end
    local part = dest_path .. ".part"
    local function attempt()
        return self.transport.download({
            url = util.join_url(self.base_url, path, opts and opts.query),
            headers = self:_headers(true, { Accept = "*/*" }),
            path = part,
            on_progress = opts and opts.on_progress, -- function(bytes_received), optional
        })
    end
    local res = attempt()
    if res.code == 401 then
        self:_forget_access_token()
        local ok2, e2 = self:ensure_token(true)
        if not ok2 then
            self.fs.remove(part)
            return nil, e2
        end
        res = attempt()
    end
    local err = classify(res)
    if err then
        self.fs.remove(part)
        return nil, err
    end
    local renamed, rename_err = self.fs.rename(part, dest_path)
    if not renamed then
        self.fs.remove(part)
        return nil, make_error("io", rename_err or "cannot finalise the file")
    end
    return dest_path
end

--- Downloads a book's main file. `on_progress(bytes)` is called during the transfer.
function Client:download_book(book_id, dest_path, on_progress)
    return self:download("/api/v1/books/" .. util.urlencode(book_id) .. "/download", dest_path,
        { on_progress = on_progress })
end

--- Downloads the cover thumbnail (JPEG). The token is required.
function Client:download_thumbnail(book_id, dest_path)
    return self:download("/api/v1/media/book/" .. util.urlencode(book_id) .. "/thumbnail", dest_path)
end

return Client
