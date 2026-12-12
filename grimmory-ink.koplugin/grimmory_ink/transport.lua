--- KOReader HTTP transport (socket.http + ltn12 + socketutil).
-- This is the only layer tied to the device network: the Grimmory client only
-- knows the contract described in client.lua, which makes it testable
-- with a fake transport.

local http = require("socket.http")
local ltn12 = require("ltn12")
local socket = require("socket")
local socketutil = require("socketutil")
local logger = require("logger")

local Transport = {}

--- Request with an in-memory body (JSON, metadata).
function Transport.request(req)
    local chunks = {}
    local r = {
        url = req.url,
        method = req.method or "GET",
        headers = req.headers or {},
        sink = ltn12.sink.table(chunks),
    }
    if req.body then
        r.source = ltn12.source.string(req.body)
        r.headers["Content-Length"] = tostring(#req.body)
    end
    local timeouts = req.timeouts or {}
    socketutil:set_timeout(timeouts.block or socketutil.LARGE_BLOCK_TIMEOUT,
        timeouts.total or socketutil.LARGE_TOTAL_TIMEOUT)
    -- http.request returns 1, code, headers, status; on failure nil, message.
    local code, headers = socket.skip(1, http.request(r))
    socketutil:reset_timeout()
    logger.dbg("Grimmory:", r.method, socketutil.redact_request(r).url, "->", code)
    if type(code) ~= "number" then
        return { error = tostring(code) }
    end
    return { code = code, headers = headers, body = table.concat(chunks) }
end

--- Downloads a file to `req.path` (streamed to disk).
function Transport.download(req)
    local handle, io_err = io.open(req.path, "wb")
    if not handle then
        return { error = io_err or "cannot open the destination file" }
    end
    local file_sink = ltn12.sink.file(handle) -- closes the file at the end of the transfer
    local received = 0
    local sink = file_sink
    if req.on_progress then
        sink = function(chunk, err)
            if chunk and #chunk > 0 then
                received = received + #chunk
                req.on_progress(received)
            end
            return file_sink(chunk, err)
        end
    end
    local r = {
        url = req.url,
        method = "GET",
        headers = req.headers or {},
        sink = sink,
    }
    -- Short per-block timeout, generous total timeout: an EPUB can weigh several MB.
    socketutil:set_timeout(socketutil.FILE_BLOCK_TIMEOUT, 300)
    local code, headers = socket.skip(1, http.request(r))
    socketutil:reset_timeout()
    logger.dbg("Grimmory: download ->", code)
    if type(code) ~= "number" then
        os.remove(req.path)
        return { error = tostring(code) }
    end
    return { code = code, headers = headers }
end

return Transport
