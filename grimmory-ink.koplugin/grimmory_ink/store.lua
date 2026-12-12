--- Persistent local state of the plugin: downloaded books, progress upload
--- queue, last sync status and catalogue cache.
--
-- Two key/value stores are injected (see settings.lua in production,
-- an in-memory table in tests):
--   kv     : important data (downloads, upload queue) -> grimmory.lua
--   cache  : catalogue snapshots, safe to delete -> grimmory_ink_cache.lua
-- Chaque stockage expose get(key, default), set(key, value), flush().
-- Book ids are converted to strings to be used as keys.

local Store = {}
Store.__index = Store

local MAX_CACHE_ENTRIES = 40 -- safeguard: maximum number of snapshots kept

function Store.new(kv, cache, now)
    return setmetatable({ kv = kv, cache = cache, now = now or os.time }, Store)
end

local function key(id)
    return tostring(id)
end

----------------------------------------------------------------------
-- Downloaded books
----------------------------------------------------------------------

function Store:downloads()
    return self.kv:get("downloads", {})
end

function Store:get_download(book_id)
    return self:downloads()[key(book_id)]
end

function Store:set_download(book_id, entry)
    local all = self:downloads()
    all[key(book_id)] = entry
    self.kv:set("downloads", all)
    self.kv:flush()
end

function Store:remove_download(book_id)
    local all = self:downloads()
    all[key(book_id)] = nil
    self.kv:set("downloads", all)
    self.kv:flush()
end

--- Finds the Grimmory book matching a local file: id, entry.
function Store:find_by_path(path)
    for id, entry in pairs(self:downloads()) do
        if entry.path == path then
            return tonumber(id) or id, entry
        end
    end
    return nil
end

--- Updates a few fields of an existing download (does not create it).
function Store:update_download(book_id, fields)
    local entry = self:get_download(book_id)
    if not entry then
        return
    end
    for k, v in pairs(fields) do
        entry[k] = v
    end
    self:set_download(book_id, entry)
end

----------------------------------------------------------------------
-- Progress upload queue
----------------------------------------------------------------------

function Store:queue()
    return self.kv:get("progress_queue", {})
end

function Store:queue_progress(book_id, entry)
    local q = self:queue()
    q[key(book_id)] = entry
    self.kv:set("progress_queue", q)
    self.kv:flush()
end

function Store:unqueue_progress(book_id)
    local q = self:queue()
    q[key(book_id)] = nil
    self.kv:set("progress_queue", q)
    self.kv:flush()
end

function Store:queued(book_id)
    return self:queue()[key(book_id)]
end

--- List ordered by date: { { id = , entry = }, ... }.
function Store:queue_list()
    local list = {}
    for id, entry in pairs(self:queue()) do
        list[#list + 1] = { id = tonumber(id) or id, entry = entry }
    end
    table.sort(list, function(a, b)
        return (a.entry.ts or 0) < (b.entry.ts or 0)
    end)
    return list
end

function Store:queue_size()
    local n = 0
    for _ in pairs(self:queue()) do
        n = n + 1
    end
    return n
end

--- Last progress confirmed by the server for this book: { percent, page }.
function Store:last_pushed(book_id)
    return self.kv:get("last_pushed", {})[key(book_id)]
end

function Store:set_last_pushed(book_id, value)
    local all = self.kv:get("last_pushed", {})
    all[key(book_id)] = value
    self.kv:set("last_pushed", all)
    self.kv:flush()
end

--- Result of the last sync attempt: { ok, message, ts }.
function Store:set_sync_status(ok, message)
    self.kv:set("sync_status", { ok = ok, message = message, ts = self.now() })
    self.kv:flush()
end

function Store:sync_status()
    return self.kv:get("sync_status")
end

----------------------------------------------------------------------
-- Catalogue cache
----------------------------------------------------------------------

function Store:cache_get(cache_key)
    local all = self.cache:get("snapshots", {})
    return all[cache_key]
end

function Store:cache_put(cache_key, items)
    local all = self.cache:get("snapshots", {})
    all[cache_key] = { items = items, ts = self.now() }
    -- Evict the oldest snapshots beyond the limit.
    local keys = {}
    for k in pairs(all) do
        keys[#keys + 1] = k
    end
    if #keys > MAX_CACHE_ENTRIES then
        table.sort(keys, function(a, b)
            return all[a].ts < all[b].ts
        end)
        for i = 1, #keys - MAX_CACHE_ENTRIES do
            all[keys[i]] = nil
        end
    end
    self.cache:set("snapshots", all)
    self.cache:flush()
end

function Store:cache_clear()
    self.cache:set("snapshots", {})
    self.cache:flush()
end

return Store
