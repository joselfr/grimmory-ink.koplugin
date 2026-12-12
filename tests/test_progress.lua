local H = require("helpers")
local json = require("json")
local Client = require("grimmory_ink/client")
local Progress = require("grimmory_ink/progress")
local Store = require("grimmory_ink/store")

local function setup(routes)
    local fs = H.fs()
    local server = H.server(routes, fs)
    local store = Store.new(H.kv(), H.kv(), function() return H.NOW end)
    local client = Client.new{
        base_url = "https://srv.test", username = "reader", password = "secret",
        transport = server.transport, json = json, now = function() return H.NOW end, fs = fs,
    }
    local progress = Progress.new{ client = client, store = store, now = function() return H.NOW end }
    return progress, server, store
end

local function ok_put()
    return { method = "PUT", pattern = "/progress", respond = function() return { code = 200, headers = {}, body = "" } end }
end

local function with_book(store, id, file_type)
    store:set_download(id, { path = "/books/" .. id, file_id = 1000 + id, file_type = file_type or "EPUB" })
end

test("build_payload : CBX = fileProgress + cbxProgress with the page", function()
    local p = Progress.build_payload({ file_id = 11, file_type = "CBX" }, { percent = 21.6, page = 11 })
    eq(p, { fileProgress = { bookFileId = 11, progressPercent = 21.6 }, cbxProgress = { page = 11, percentage = 21.6 } })
end)

test("build_payload : PDF, and page defaults to 1", function()
    local p = Progress.build_payload({ file_id = 3, file_type = "PDF" }, { percent = 50 })
    eq(p.pdfProgress, { page = 1, percentage = 50 })
end)

test("build_payload : EPUB = pourcentage seul", function()
    local p = Progress.build_payload({ file_id = 4, file_type = "EPUB" }, { percent = 33.333 })
    eq(p, { fileProgress = { bookFileId = 4, progressPercent = 33.33 }, epubProgress = { percentage = 33.33 } })
end)

test("build_payload : clamps the percentage between 0 and 100", function()
    eq(Progress.build_payload({ file_id = 1, file_type = "EPUB" }, { percent = 140 }).fileProgress.progressPercent, 100)
    eq(Progress.build_payload({ file_id = 1, file_type = "EPUB" }, { percent = -3 }).fileProgress.progressPercent, 0)
end)

test("record online: sends the right body, remembers the progress and marks finished", function()
    local progress, server, store = setup({ ok_put() })
    with_book(store, 5, "CBX")
    eq(progress:record(5, { percent = 99, page = 40 }, true), "sent")
    local req = server:last("/api/v1/app/books/5/progress")
    eq(req.method, "PUT")
    eq(json.decode(req.body).cbxProgress, { page = 40, percentage = 99 })
    eq(store:last_pushed(5), { percent = 99, page = 40 })
    eq(store:get_download(5).finished, true)
    eq(store:sync_status().ok, true)
end)

test("record: a book that does not come from Grimmory is ignored", function()
    local progress, server = setup({})
    eq(progress:record(99, { percent = 10 }, true), "skipped")
    eq(#server.calls, 0)
end)

test("record: position almost identical to the last one sent = ignored", function()
    local progress, server, store = setup({ ok_put() })
    with_book(store, 5)
    progress:record(5, { percent = 40 }, true)
    local n = #server.calls
    eq(progress:record(5, { percent = 40.01 }, true), "skipped")
    eq(#server.calls, n)
end)

test("record offline: queued without any network call", function()
    local progress, server, store = setup({ ok_put() })
    with_book(store, 5)
    eq(progress:record(5, { percent = 12 }, false), "queued")
    eq(#server.calls, 0)
    eq(store:queue_size(), 1)
    eq(store:queued(5).snap.percent, 12)
end)

test("record: a network error queues the progress and records the failure", function()
    local progress, server, store = setup({ ok_put() })
    with_book(store, 5)
    server.down = true
    local outcome, e = progress:record(5, { percent = 12 }, true)
    eq(outcome, "queued")
    eq(e.kind, "network")
    eq(store:queue_size(), 1)
    eq(store:sync_status().ok, false)
end)

test("record: a definitive refusal (400) is not queued", function()
    local progress, server, store = setup({ { method = "PUT", pattern = "/progress", respond = function() return { code = 400, headers = {}, body = "" } end } })
    with_book(store, 5)
    local outcome, e = progress:record(5, { percent = 12 }, true)
    eq(outcome, "rejected")
    eq(e.kind, "http")
    eq(store:queue_size(), 0)
end)

test("flush: replays the queue in order and empties it", function()
    local progress, server, store = setup({ ok_put() })
    with_book(store, 1); with_book(store, 2)
    store:queue_progress(2, { snap = { percent = 20 }, ts = H.NOW + 5 })
    store:queue_progress(1, { snap = { percent = 10 }, ts = H.NOW })
    local sent, remaining = progress:flush()
    eq(sent, 2)
    eq(remaining, 0)
    local order = {}
    for _, c in ipairs(server.calls) do
        local id = c.url:match("/books/(%d+)/progress")
        if id then order[#order + 1] = id end
    end
    eq(order, { "1", "2" })
end)

test("flush: stops at the first network error and keeps the rest", function()
    local progress, server, store = setup({ ok_put() })
    with_book(store, 1); with_book(store, 2)
    store:queue_progress(1, { snap = { percent = 10 }, ts = H.NOW })
    store:queue_progress(2, { snap = { percent = 20 }, ts = H.NOW + 1 })
    server.down = true
    local sent, remaining, e = progress:flush()
    eq(sent, 0)
    eq(remaining, 2)
    eq(e.kind, "network")
end)

test("pull: reads the percentage, status and page from the server", function()
    local progress = setup({ { method = "GET", pattern = "/progress", respond = function()
        return H.ok({ readProgress = 21.6, readStatus = "READING", cbxProgress = { page = 11, percentage = 21.6 } })
    end } })
    eq(progress:pull(7), { percent = 21.6, status = "READING", page = 11 })
end)

test("pull: empty response = no progress", function()
    local progress = setup({ { method = "GET", pattern = "/progress", respond = function() return H.ok({}) end } })
    local r = progress:pull(7)
    eq(r.percent, nil)
end)

test("remote_is_ahead : 1% threshold", function()
    eq(Progress.remote_is_ahead(10, 10.5), false)
    eq(Progress.remote_is_ahead(10, 12), true)
    eq(Progress.remote_is_ahead(0, nil), false)
    eq(Progress.remote_is_ahead(nil, 5), true)
    eq(Progress.remote_is_ahead(50, 30), false)
end)

test("is_finished : from 98%", function()
    eq(Progress.is_finished(97.9), false)
    eq(Progress.is_finished(98), true)
end)

test("pull: the format block percentage wins over the general field (KOReader sync fraction)", function()
    local progress = setup({ { method = "GET", pattern = "/progress", respond = function()
        return H.ok({ readProgress = 0.0055, readStatus = "READING", epubProgress = { percentage = 29.0399 } })
    end } })
    local r = progress:pull(209)
    eq(r.percent, 29.0399)
    eq(r.status, "READING")
end)

test("pull: without a format block, falls back to the general field", function()
    local progress = setup({ { method = "GET", pattern = "/progress", respond = function() return H.ok({ readProgress = 12.5 }) end } })
    eq(progress:pull(1).percent, 12.5)
end)

test("pull: without a format block, the KOReader sync (fraction) is converted to a percentage", function()
    local progress = setup({ { method = "GET", pattern = "/progress", respond = function()
        return H.ok({ readProgress = 0.0055, koreaderProgress = { percentage = 0.0055 } })
    end } })
    eq(progress:pull(1).percent, 0.55)
end)
