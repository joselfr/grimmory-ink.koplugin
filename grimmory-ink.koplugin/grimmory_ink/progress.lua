--- Synchronises reading progress with Grimmory.
--
-- Progress is a percentage from 0 to 100. Each format has its own block in
-- the request (cbxProgress, pdfProgress, epubProgress) in addition to fileProgress.
-- When offline or on a network error, the upload is queued and replayed
-- when the network comes back. No dependency on KOReader.

local util = require("grimmory_ink/util")

local Progress = {}
Progress.__index = Progress

local FINISHED_AT = 98       -- % from which a book is considered finished
local AHEAD_THRESHOLD = 1.0  -- minimum gap (in %) before offering to resume at the server position
local MIN_STEP = 0.05        -- do not resend an almost identical progress

function Progress.new(opts)
    assert(opts.client and opts.store, "missing dependencies")
    local self = setmetatable({}, Progress)
    self.client = opts.client
    self.store = opts.store
    self.now = opts.now or os.time
    return self
end

--- Builds the body of PUT /app/books/{id}/progress.
-- @param info  { file_id, file_type }  (recorded at download time)
-- @param snap  { percent (0-100), page (optionnel) }
function Progress.build_payload(info, snap)
    local pct = util.round(util.clamp(snap.percent or 0, 0, 100), 2)
    local payload = { fileProgress = { bookFileId = info.file_id, progressPercent = pct } }
    local page = snap.page and math.max(1, math.floor(snap.page)) or nil
    if info.file_type == "CBX" then
        payload.cbxProgress = { page = page or 1, percentage = pct }
    elseif info.file_type == "PDF" then
        payload.pdfProgress = { page = page or 1, percentage = pct }
    elseif info.file_type == "EPUB" then
        payload.epubProgress = { percentage = pct }
    end
    return payload
end

--- True if the server position is clearly ahead of the local position.
function Progress.remote_is_ahead(local_percent, remote_percent)
    if not remote_percent then
        return false
    end
    return remote_percent - (local_percent or 0) >= AHEAD_THRESHOLD
end

function Progress.is_finished(percent)
    return (percent or 0) >= FINISHED_AT
end

local function retryable(e)
    return e and (e.kind == "network" or e.kind == "server")
end

--- Sends a book's progress, or queues it.
-- @param online  false: queue without trying the network
-- @return "sent" | "queued" | "skipped" | "rejected", err
function Progress:record(book_id, snap, online)
    local dl = self.store:get_download(book_id)
    if not dl or not dl.file_id then
        return "skipped"
    end
    local last = self.store:last_pushed(book_id)
    if last and math.abs((last.percent or 0) - snap.percent) < MIN_STEP and last.page == snap.page
        and not self.store:queued(book_id) then
        return "skipped"
    end
    if not online then
        self.store:queue_progress(book_id, { snap = snap, ts = self.now() })
        return "queued"
    end
    local res, e = self.client:update_progress(book_id, Progress.build_payload(dl, snap))
    if res then
        self.store:unqueue_progress(book_id)
        self.store:set_last_pushed(book_id, { percent = snap.percent, page = snap.page })
        self.store:update_download(book_id, { finished = Progress.is_finished(snap.percent) })
        self.store:set_sync_status(true, "ok")
        return "sent"
    end
    self.store:set_sync_status(false, (e and e.message) or "failure")
    if retryable(e) then
        self.store:queue_progress(book_id, { snap = snap, ts = self.now() })
        return "queued", e
    end
    -- Definitive refusal (body rejected, access denied): no point retrying in a loop.
    self.store:unqueue_progress(book_id)
    return "rejected", e
end

--- Replays the queue. Stops at the first network error.
-- @return sent, remaining, err
function Progress:flush()
    local sent = 0
    for _, item in ipairs(self.store:queue_list()) do
        local outcome, e = self:record(item.id, item.entry.snap, true)
        if outcome == "queued" then
            return sent, self.store:queue_size(), e
        end
        if outcome == "sent" then
            sent = sent + 1
        end
    end
    return sent, self.store:queue_size(), nil
end

--- Progress known by the server: { percent, status, page } | nil, err.
function Progress:pull(book_id)
    local res, e = self.client:book_progress(book_id)
    if not res then
        return nil, e
    end
    -- The format-specific block (cbx/pdf/epub) gives a real percentage from 0 to 100. The general
    -- `readProgress` field may be a fraction (0 to 1) when the progress comes from the KOReader sync.
    local block = res.cbxProgress or res.pdfProgress or res.epubProgress or {}
    -- otherwise: the KOReader sync (fraction from 0 to 1, hence x100), then the general field
    local kosync = res.koreaderProgress and tonumber(res.koreaderProgress.percentage)
    return {
        percent = tonumber(block.percentage) or (kosync and kosync * 100) or tonumber(res.readProgress),
        status = res.readStatus,
        page = block.page,
    }
end

return Progress
