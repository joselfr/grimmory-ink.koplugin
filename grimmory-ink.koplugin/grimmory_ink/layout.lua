--- Screen layouts (see the mock-ups). Each function fills a display list
--- `ctx.d` in mock-up units (536 wide) and returns `d`.
--- No dependency on KOReader.
--
-- ctx : {
--   d            Draw
--   _            gettext
--   T            text template ("%1")
--   status       { time, battery, online }
--   online       boolean
--   cover_path   function(book_id) -> chemin | nil
--   is_local     function(book) -> bool
--   percent      function(book) -> pourcentage visible | nil
--   supported    function(book) -> bool
--   active       active navigation tab: home | library | shelves | search | settings
-- }

local Draw = require("grimmory_ink/draw")
local I18n = require("grimmory_ink/i18n")
local util = require("grimmory_ink/util")

local INK, TEXT2, MUTED, HAIR, SOFT, WHITE = Draw.INK, Draw.TEXT2, Draw.MUTED, Draw.HAIR, Draw.SOFT, Draw.WHITE

local L = {}

local NAV_H = 64
local PAGER_H = 44
local HEADER_BOTTOM = 84 -- 28 status bar + 56 header
local PAD = 16

----------------------------------------------------------------------
-- Common elements
----------------------------------------------------------------------

--- Plural agreement (the singular rule depends on the language: 0 is singular in French).
local function nlabel(ctx, n, one, many)
    n = tonumber(n) or 0
    return ctx.T(I18n.is_singular(n) and ctx._(one) or ctx._(many), n)
end
local function nbooks(ctx, n) return nlabel(ctx, n, "%1 book", "%1 books") end
local function nvolumes(ctx, n) return nlabel(ctx, n, "%1 volume", "%1 volumes") end

--- First UTF-8 character of a string (a single byte is not enough for "Émile").
local function first_char(str)
    return tostring(str or ""):match("^[%z\1-\127\194-\244][\128-\191]*")
end

local function want_cover(ctx, id)
    local d = ctx.d
    d.meta.cover_ids = d.meta.cover_ids or {}
    if id and not ctx.cover_path(id) then
        d.meta.cover_ids[#d.meta.cover_ids + 1] = id
    end
end

local function status_bar(ctx)
    local d, st = ctx.d, ctx.status or {}
    d:text(PAD, 0, 120, 28, st.time or "", { size = 12, color = TEXT2 })
    if st.online ~= false then
        d:icon(d.mw - 104, 6, 16, 16, "wifi")
    end
    d:text(d.mw - 84, 0, 68, 28, st.battery and (tostring(st.battery) .. " %") or "", { size = 12, color = TEXT2, align = "right" })
    -- small arrow in the centre: swipe down to open the menu (like on the Kindle)
    local cx = d.mw / 2
    d:line(cx - 9, 10, cx, 18, 2, TEXT2)
    d:line(cx, 18, cx + 9, 10, 2, TEXT2)
    d:hit(0, 0, d.mw, 28, { t = "menu" }) -- touching the status bar opens KOReader's menu
end

--- Header: title on the left, secondary text on the right; optional back arrow.
local function header(ctx, title, right, back)
    local d = ctx.d
    if back then
        d:icon(6, 34, 44, 44, "chevron.left")
        d:hit(0, 28, 90, 56, back)
        d:text(50, 28, 300, 54, title, { size = 16, bold = true, color = TEXT2 })
    else
        d:text(PAD, 28, 300, 54, title, { size = 24, bold = true, serif = true })
        if right and right ~= "" then
            d:text(d.mw - 306, 28, 262, 54, right, { size = 13, color = TEXT2, align = "right" })
        end
    end
    d:fill(0, HEADER_BOTTOM - 2, d.mw, 2, INK)
end

--- Offline banner; returns the new y where content starts.
local function offline_banner(ctx)
    local d, _ = ctx.d, ctx._
    if ctx.online then
        return HEADER_BOTTOM
    end
    d:fill(0, HEADER_BOTTOM, d.mw, 44, INK)
    d:text(PAD, HEADER_BOTTOM, d.mw - 156, 44, _("Wi-Fi is off. Books already on the device remain readable."),
        { size = 13, color = WHITE, lines = 2 })
    d:fill(d.mw - 100, HEADER_BOTTOM + 6, 84, 32, WHITE)
    d:text(d.mw - 100, HEADER_BOTTOM + 6, 84, 32, _("Turn on"), { size = 14, bold = true, align = "center" })
    d:hit(d.mw - 100, HEADER_BOTTOM + 6, 84, 32, { t = "wifi" })
    return HEADER_BOTTOM + 44
end

--- Bottom navigation bar, active tab in solid black.
local function nav_bar(ctx)
    local d, _ = ctx.d, ctx._
    local y = d.mh - NAV_H
    d:fill(0, y, d.mw, 2, INK)
    local tabs = {
        { id = "home", label = _("Home"), icon = "home" },
        { id = "library", label = _("Library"), icon = "book.opened" },
        { id = "shelves", label = _("Shelves"), icon = "appbar.filebrowser" },
        { id = "search", label = _("Search"), icon = "appbar.search" },
        { id = "settings", label = _("Settings"), icon = "appbar.settings" },
    }
    local w = d.mw / #tabs
    for i, tab in ipairs(tabs) do
        local x = (i - 1) * w
        d:icon(x + w / 2 - 12, y + 10, 24, 24, tab.icon)
        d:text(x, y + 36, w, 20, tab.label, { size = 11, bold = ctx.active == tab.id, align = "center" })
        if ctx.active == tab.id then
            d:invert(x, y + 2, w, NAV_H - 2)
        end
        d:hit(x, y, w, NAV_H, { t = "nav", to = tab.id })
    end
end

local function chrome(ctx, title, right, back)
    status_bar(ctx)
    header(ctx, title, right, back)
    local y = offline_banner(ctx)
    nav_bar(ctx)
    ctx.d.meta.content_from = #ctx.d.ops + 1 -- operations from here on are the screen's content
    return y
end

local function section_label(ctx, x, y, text)
    ctx.d:text(x, y, 400, 20, util.upper(text), { size = 12, bold = true, color = TEXT2 })
end

local function progress_bar(d, x, y, w, h, pct)
    d:stroke(x, y, w, h, 1.5, INK)
    local filled = (w - 3) * util.clamp(pct or 0, 0, 100) / 100
    if filled > 0 then
        d:fill(x + 1.5, y + 1.5, filled, h - 3, INK)
    end
end

local function button(ctx, x, y, w, h, label, primary, action, size)
    local d = ctx.d
    if primary then
        d:fill(x, y, w, h, INK)
        d:text(x, y, w, h, label, { size = size or 15, bold = true, color = WHITE, align = "center" })
    else
        d:stroke(x, y, w, h, 2, INK)
        d:text(x + 6, y, w - 12, h, label, { size = size or 14, bold = true, align = "center" })
    end
    if action then
        d:hit(x, y, w, h, action)
    end
end

--- "Cloud" badge (book not on the device yet).
local function cloud_badge(d, cx, cy)
    d:circle(cx, cy, 11, WHITE)
    d:circle(cx, cy, 11, INK, 1.5)
    d:circle(cx - 3.5, cy + 0.5, 3.2, INK)
    d:circle(cx + 1.5, cy - 1.5, 4.2, INK)
    d:circle(cx + 5, cy + 1.5, 2.6, INK)
    d:fill(cx - 6, cy + 0.5, 12, 3.6, INK)
end

--- "Finished" badge.
local function done_badge(d, cx, cy)
    d:circle(cx, cy, 11, INK)
    d:line(cx - 5, cy, cx - 1.5, cy + 4, 2, WHITE)
    d:line(cx - 1.5, cy + 4, cx + 5, cy - 4, 2, WHITE)
end

--- Cover: image if available, otherwise a placeholder with the title.
-- opts : cloud, done, progress (pourcentage), tap (action)
local function cover(ctx, x, y, w, h, book, opts)
    local d = ctx.d
    opts = opts or {}
    local path = book and book.id and ctx.cover_path(book.id)
    if path then
        d:image(x, y, w, h, path)
    else
        d:fill(x, y, w, h, SOFT)
        want_cover(ctx, book and book.id)
        if book and book.title and w >= 40 then
            d:text(x + 5, y + 5, w - 10, h - 10, book.title,
                { size = math.max(9, math.min(14, w / 8)), bold = true, serif = true, lines = 5, valign = "top" })
        end
    end
    d:stroke(x, y, w, h, 1.5, INK)
    if opts.progress and opts.progress > 0 then
        d:fill(x, y + h - 7, w, 7, WHITE)
        d:fill(x, y + h - 7, w, 1.5, INK)
        d:fill(x, y + h - 5.5, w * util.clamp(opts.progress, 0, 100) / 100, 5.5, INK)
    end
    if opts.done then
        done_badge(d, x + w - 14, y + 14)
    elseif opts.cloud then
        cloud_badge(d, x + w - 14, y + 14)
    end
    if opts.tap then
        d:hit(x, y, w, h, opts.tap)
    end
end

local function book_flags(ctx, book)
    local is_local = ctx.is_local(book)
    local pct = ctx.percent(book)
    return {
        cloud = not is_local,
        done = book.readStatus == "READ" and is_local,
        progress = is_local and pct or nil,
    }
end

--- Page bar, centred; `y` defaults to just above the navigation bar.
local function pager(ctx, page, pages, y)
    local d, _ = ctx.d, ctx._
    y = y or (d.mh - NAV_H - PAGER_H)
    local cx = d.mw / 2
    d:fill(0, y, d.mw, 1, HAIR)
    d:icon(cx - 100, y + 8, 28, 28, "chevron.left")
    d:text(cx - 68, y, 136, PAGER_H, ctx.T(_("Page %1 of %2"), page, pages), { size = 14, color = TEXT2, align = "center" })
    d:icon(cx + 72, y + 8, 28, 28, "chevron.right")
    if page > 1 then d:hit(cx - 148, y, 100, PAGER_H, { t = "page", d = -1 }) end
    if page < pages then d:hit(cx + 48, y, 100, PAGER_H, { t = "page", d = 1 }) end
end

--- Right chevron of a row, aligned on the right edge.
local function chevron(d, y, dx)
    d:icon(d.mw - 44 - (dx or 0), y, 20, 20, "chevron.right")
end

--- Number of columns of `min_w` units (plus `gap`) that fit in the width, at least `min_cols`.
local function columns(d, min_w, gap, min_cols)
    return math.max(min_cols or 2, math.floor((d.mw - 2 * PAD + gap) / (min_w + gap)))
end

----------------------------------------------------------------------
-- Accueil
----------------------------------------------------------------------

function L.home(ctx, data)
    local d, _ = ctx.d, ctx._
    local y = chrome(ctx, "Grimmory", data.sync_text, nil) + 12
    d.meta.page_count = 1
    if not ctx.online then
        return L.home_offline(ctx, data, y)
    end
    local limit = d.mh - NAV_H - 4 -- bottom of the usable area, above the nav bar

    local reading, recent = data.reading or {}, data.recent or {}
    local cgap = 10
    -- Continue reading: mosaic of books in progress, with their Grimmory progress
    local cols = columns(d, 100, cgap, 3)
    local rcw = (d.mw - 2 * PAD - (cols - 1) * cgap) / cols
    local rch = rcw * 1.5
    local R_HEAD, R_ROW_EXTRA = 28, 16 + 28 + 10 -- section label; bar + title under a cover
    -- Recently added: smaller covers
    local n = columns(d, 70, cgap, 3)
    local cw = (d.mw - 2 * PAD - (n - 1) * cgap) / n
    local ch = cw * 1.5
    local C_HEAD, C_ROW = 28, ch + 4 + 30 + 12
    -- Shelves: rows of 44
    local shelf_rows = {}
    for i, sh in ipairs(data.shelves or {}) do
        if i > 6 then break end
        shelf_rows[#shelf_rows + 1] = { label = sh.name, info = nbooks(ctx, sh.bookCount or 0), action = { t = "shelf", shelf = sh } }
    end
    local device_row = {
        label = _("On device"),
        info = ctx.T(_("%1 · %2"), nbooks(ctx, data.local_count or 0), util.format_size_kb(data.local_size_kb)),
        action = { t = "downloads" },
    }
    local S_HEAD, S_ROW = 22, 44

    -- Height budget. The first row of "Continue reading" always comes first (its covers shrink on a
    -- short screen); then every extra block is added while it fits, in this order: "On device" row,
    -- first row of "Recently added", more shelves, a second row of "Continue reading", more
    -- recent rows (the screen is filled, never overflowed).
    local reading_h = (#reading == 0) and (80 + 14) or (rch + R_ROW_EXTRA)
    local free = limit - y - (R_HEAD + reading_h)
    local rows_r, rows_c, rows_s, with_device = 1, 0, 0, false
    local function take(cost)
        if free >= cost then free = free - cost; return true end
        return false
    end
    local shelves_started = false
    local function shelf_cost() return shelves_started and S_ROW or (S_HEAD + S_ROW) end
    if take(shelf_cost()) then shelves_started, with_device = true, true end
    if take(C_HEAD + C_ROW) then rows_c = 1 end
    while shelves_started and rows_s < #shelf_rows and take(shelf_cost()) do rows_s = rows_s + 1 end
    while rows_r < 2 and #reading > cols * rows_r and take(rch + R_ROW_EXTRA) do rows_r = rows_r + 1 end
    while rows_c > 0 and #recent > n * rows_c and rows_c < 4 and take(C_ROW) do rows_c = rows_c + 1 end

    section_label(ctx, PAD, y, _("Continue reading"))
    if data.reading_more then
        d:text(d.mw - 286, y - 2, 238, 22, _("See all"), { size = 13, bold = true, align = "right" })
        d:hit(d.mw - 286, y - 6, 270, 30, { t = "reading_all" })
    end
    y = y + R_HEAD
    if #reading == 0 then
        d:text(PAD + 16, y, d.mw - 2 * PAD - 32, 80, _("Nothing in progress. Pick a book in the library."),
            { size = 15, color = TEXT2, align = "center", lines = 2 })
        y = y + 80 + 14
    else
        -- Short screen: shrink the covers (never below 40 %) so the mosaic stays above the nav bar.
        local shrink = math.max(0.4, math.min(1, (limit - y - R_ROW_EXTRA) / rch))
        local cw2, ch2 = rcw * shrink, rch * shrink
        for r = 0, rows_r - 1 do
            for i = 1, cols do
                local rb = reading[r * cols + i]
                if not rb then break end
                local x = PAD + (i - 1) * (rcw + cgap)
                local flags = book_flags(ctx, rb)
                cover(ctx, x + (rcw - cw2) / 2, y, cw2, ch2, rb, { cloud = flags.cloud, tap = { t = "book", book = rb } })
                local pct = data.reading_pcts and data.reading_pcts[rb.id]
                progress_bar(d, x, y + ch2 + 4, rcw, 8, pct or 0)
                d:text(x, y + ch2 + 16, rcw - 34, 28, rb.title or "?", { size = 12, lines = 2, valign = "top" })
                d:text(x + rcw - 36, y + ch2 + 16, 36, 16, pct and util.format_percent(pct) or "",
                    { size = 12, bold = true, align = "right" })
            end
            y = y + ch2 + R_ROW_EXTRA
        end
    end

    -- Recently added (as many rows as there is room for)
    if rows_c > 0 then
        section_label(ctx, PAD, y, _("Recently added"))
        y = y + C_HEAD
        for r = 0, rows_c - 1 do
            for i = 1, n do
                local book = recent[r * n + i]
                if book then
                    local x = PAD + (i - 1) * (cw + cgap)
                    local flags = book_flags(ctx, book)
                    cover(ctx, x, y, cw, ch, book, { cloud = flags.cloud, done = flags.done, tap = { t = "book", book = book } })
                    d:text(x, y + ch + 4, cw, 30, book.title or "?", { size = 11, lines = 2, valign = "top" })
                end
            end
            y = y + C_ROW
        end
    end

    -- Shelves: the favourite shelves, then "On device"
    if with_device then
        section_label(ctx, PAD, y, _("Shelves"))
        y = y + S_HEAD
        local rows = {}
        for i = 1, rows_s do rows[#rows + 1] = shelf_rows[i] end
        rows[#rows + 1] = device_row
        for _i, r in ipairs(rows) do
            d:text(PAD, y, d.mw - PAD - 200, 44, r.label, { size = 16 })
            d:text(d.mw - 286, y, 238, 44, r.info, { size = 14, color = TEXT2, align = "right" })
            chevron(d, y + 12)
            d:fill(PAD, y + 43, d.mw - 2 * PAD, 1, HAIR)
            d:hit(0, y, d.mw, 44, r.action)
            y = y + 44
        end
    end
    return d
end

--- Offline home: books on the device, books that need Wi-Fi, pending uploads.
function L.home_offline(ctx, data, y)
    local d, _ = ctx.d, ctx._
    section_label(ctx, PAD, y, _("Available offline"))
    y = y + 26
    local qy = d.mh - NAV_H - 12 - 150 -- the "waiting to be sent" box sits above the nav bar
    local locals = data.local_books or {}
    local n_cloud = math.min(#(data.cloud_books or {}), 3)
    -- covers shrink on a short screen (never below half size) to leave room for the rest
    local ch = math.max(63, math.min(126, qy - y - 30 - (n_cloud > 0 and 24 + 30 * n_cloud or 0)))
    local cw = ch / 1.5
    local per_row = math.max(2, math.min(4, math.floor((d.mw - 2 * PAD + 20) / (cw + 20))))
    for i = 1, math.min(#locals, per_row) do
        local b = locals[i]
        local x = PAD + (i - 1) * (cw + 20)
        cover(ctx, x, y, cw, ch, b, { done = false, tap = { t = "book", book = b } })
        d:text(x, y + ch + 4, cw + 10, 18, b.title or "?", { size = 12, bold = true })
    end
    if #locals == 0 then
        d:text(PAD, y, d.mw - 2 * PAD, 60, _("No books on the device. Turn on Wi-Fi to open one."),
            { size = 14, color = TEXT2, lines = 2 })
    end
    y = y + ch + 30

    -- books that need Wi-Fi: only the rows that fit above the box
    local room = math.floor((qy - 6 - y - 24) / 30)
    local shown = math.min(n_cloud, room)
    if shown > 0 then
        section_label(ctx, PAD, y, _("Need Wi-Fi"))
        y = y + 24
        for i = 1, shown do
            local b = data.cloud_books[i]
            d:text(PAD + 34, y, d.mw - PAD - 34 - 150, 30, b.title or "?", { size = 14, color = TEXT2 })
            d:text(d.mw - 156, y, 140, 30, _("Wi-Fi required"), { size = 12, color = TEXT2, align = "right" })
            d:fill(PAD, y + 29, d.mw - 2 * PAD, 1, HAIR)
            cloud_badge(d, PAD + 12, y + 15)
            y = y + 30
        end
    end

    d:stroke(PAD, qy, d.mw - 2 * PAD, 150, 2, INK)
    d:text(PAD + 12, qy + 8, d.mw - 2 * PAD - 24, 24, _("Waiting to be sent to the server"), { size = 15, bold = true })
    local q = data.queue or {}
    for i = 1, math.min(#q, 3) do
        d:text(PAD + 12, qy + 34 + (i - 1) * 22, d.mw - 2 * PAD - 24, 22,
            ctx.T(_("Progress of “%1”"), q[i].title or "?"), { size = 14, color = TEXT2 })
    end
    if #q == 0 then
        d:text(PAD + 12, qy + 34, d.mw - 2 * PAD - 24, 22, _("Nothing pending."), { size = 14, color = TEXT2 })
    end
    d:text(PAD + 12, qy + 108, math.min(300, d.mw - 2 * PAD - 12 - 150), 34, _("Sent automatically as soon as Wi-Fi is back."), { size = 12, color = TEXT2, lines = 2 })
    button(ctx, d.mw - PAD - 148, qy + 106, 136, 34, _("Sync"), false, { t = "sync" }, 13)
    return d
end

----------------------------------------------------------------------
-- Library: All books | Series | Authors
----------------------------------------------------------------------

local function library_tabs(ctx, active, y)
    local d, _ = ctx.d, ctx._
    local tabs = { { "all", _("All books") }, { "series", _("Series") }, { "authors", _("Authors") } }
    local w = d.mw / 3
    for i, tab in ipairs(tabs) do
        local x = (i - 1) * w
        d:text(x, y, w, 48, tab[2], { size = 15, bold = active == tab[1], align = "center" })
        if active == tab[1] then
            d:invert(x, y, w, 48)
        elseif i > 1 then
            d:fill(x, y + 4, 1, 40, HAIR)
        end
        d:hit(x, y, w, 48, { t = "tab", to = tab[1] })
    end
    d:fill(0, y + 48, d.mw, 2, INK)
    return y + 50
end

local GRID_ROW = 233 -- height of a row of the grid (cover 162 + title + author)

--- Rows and columns of the grid, and the scale `k` of a cell (cover included). Cells grow with the
--- column width (up to 1.6x: big screens get bigger covers, not just more of them) and shrink,
--- at most to 55 %, on a very short screen rather than overflowing. `pitch` is the height of a
--- row: the leftover height is spread between the rows.
local function grid_dims(ctx, top)
    local d = ctx.d
    local avail = d.mh - NAV_H - PAGER_H - top - 8
    local cols = columns(d, 150, 0, 2)
    local col_w = (d.mw - 2 * PAD) / cols
    -- the number of rows is set by the base size; cells then grow to use the leftover height
    local rows = math.max(1, math.floor(avail / GRID_ROW))
    if rows >= 3 then
        -- tall screen: fewer rows of bigger covers rather than many small ones
        rows = math.max(2, math.floor(avail / (GRID_ROW * math.min(1.3, (col_w - 12) / 108))))
    end
    local k = math.min(1.6, (col_w - 12) / 108, avail / rows / GRID_ROW)
    k = math.max(0.55, math.min(k, avail / GRID_ROW))
    if avail < GRID_ROW then k = math.max(0.55, avail / GRID_ROW) end
    local pitch = math.max(GRID_ROW * k, avail / rows)
    return cols * rows, rows, cols, k, pitch
end

--- Grid of books (as many columns as fit) with pagination.
local function book_grid(ctx, books, page, top, empty_text)
    local d, _ = ctx.d, ctx._
    local per_page, rows, cols, k, pitch = grid_dims(ctx, top)
    local pages = math.max(1, math.ceil(#books / per_page))
    page = util.clamp(page or 1, 1, pages)
    d.meta.page_count, d.meta.page = pages, page
    if #books == 0 then
        d:text(PAD, top + 40, d.mw - 2 * PAD, 80, empty_text or _("No books."), { size = 16, color = TEXT2, align = "center", lines = 3 })
        return
    end
    local col_w = (d.mw - 2 * PAD) / cols
    for i = 0, per_page - 1 do
        local book = books[(page - 1) * per_page + i + 1]
        if not book then break end
        local col, row = i % cols, math.floor(i / cols)
        local cw = 108 * k
        local x = PAD + col * col_w + (col_w - cw) / 2
        local y = top + 8 + row * pitch
        local flags = book_flags(ctx, book)
        local flag_supported = ctx.supported(book)
        cover(ctx, x, y, cw, 162 * k, book, { cloud = flags.cloud, done = flags.done, progress = flags.progress,
            tap = { t = "book", book = book } })
        if k > 0.8 then
            d:text(x, y + 167 * k, cw, 32, book.title or "?", { size = 13, bold = true, lines = 2, valign = "top", color = flag_supported and INK or MUTED })
            d:text(x, y + 200 * k, cw, 16, flag_supported and util.join_authors(book.authors) or _("unreadable format"),
                { size = 12, color = TEXT2 })
        else
            d:text(x, y + 167 * k, cw, 18, book.title or "?", { size = 12, bold = true, color = flag_supported and INK or MUTED })
        end
    end
    pager(ctx, page, pages)
end

local function stacked_covers(ctx, x, y, w, h, step, ids, books_by_id)
    local d = ctx.d
    for i = math.min(#ids, 3), 1, -1 do
        local id = ids[i]
        local fake = { id = id, title = "" }
        cover(ctx, x + (i - 1) * step, y, w, h, fake, {})
    end
end

local function series_rows(ctx, series, page, top)
    local d, _ = ctx.d, ctx._
    local avail = d.mh - NAV_H - PAGER_H - top - 4
    local per_page = math.max(1, math.floor(avail / 88))
    local pages = math.max(1, math.ceil(#series / per_page))
    page = util.clamp(page or 1, 1, pages)
    d.meta.page_count, d.meta.page = pages, page
    if #series == 0 then
        d:text(PAD, top + 40, d.mw - 2 * PAD, 60, _("No series."), { size = 16, color = TEXT2, align = "center" })
        return
    end
    for i = 0, per_page - 1 do
        local s = series[(page - 1) * per_page + i + 1]
        if not s then break end
        local y = top + 4 + i * 88
        local ids = {}
        for _j, cb in ipairs(s.coverBooks or {}) do ids[#ids + 1] = cb.bookId end
        stacked_covers(ctx, PAD, y + 12, 44, 64, 18, ids)
        local tx = PAD + 100
        local tw = d.mw - tx - 44
        d:text(tx, y + 6, tw, 26, s.seriesName or "?", { size = 18, bold = true, serif = true })
        d:text(tx, y + 32, tw, 18, ctx.T(_("%1 · %2"), util.join_authors(s.authors), nvolumes(ctx, s.bookCount or 0)), { size = 13, color = TEXT2 })
        local pct = (s.bookCount and s.bookCount > 0) and ((s.booksRead or 0) / s.bookCount * 100) or 0
        local bar_w = math.max(80, math.min(280, d.mw - tx - PAD - 110))
        progress_bar(d, tx, y + 56, bar_w, 7, pct)
        d:text(tx + bar_w + 10, y + 52, 100, 16, ctx.T(_("%1 of %2 read"), s.booksRead or 0, s.bookCount or 0), { size = 12, color = TEXT2 })
        chevron(d, y + 34)
        d:fill(PAD, y + 87, d.mw - 2 * PAD, 1, HAIR)
        d:hit(0, y, d.mw, 88, { t = "series", series = s })
    end
    pager(ctx, page, pages)
end

--- Authors: section letters, rows with initials, A-Z index.
local function author_rows(ctx, authors, page, top)
    local d, _ = ctx.d, ctx._
    local avail = d.mh - NAV_H - PAGER_H - top
    -- flattened list: letter headers and rows
    local items, last = {}, nil
    for _i, a in ipairs(authors) do
        local letter = util.upper(first_char(a.name) or "?")
        if letter ~= last then
            items[#items + 1] = { header = letter }
            last = letter
        end
        items[#items + 1] = { author = a }
    end
    -- pages: split when the available height is exceeded (never a lone letter at the bottom)
    local pages, cur, h = {}, {}, 0
    local letter_page = {}
    local function flush()
        if #cur > 0 then pages[#pages + 1] = cur end
        cur, h = {}, 0
    end
    for idx, it in ipairs(items) do
        local ih = it.header and 26 or 52
        local need = ih + ((it.header and items[idx + 1]) and 52 or 0)
        if h + need > avail and #cur > 0 then flush() end
        cur[#cur + 1] = it
        h = h + ih
        if it.header then letter_page[it.header] = #pages + 1 end
    end
    flush()
    page = util.clamp(page or 1, 1, math.max(1, #pages))
    local total = math.max(1, #pages)
    d.meta.page_count, d.meta.page, d.meta.letter_page = total, page, letter_page
    if #authors == 0 then
        d:text(PAD, top + 40, d.mw - 2 * PAD, 60, _("No authors."), { size = 16, color = TEXT2, align = "center" })
        return
    end
    local y = top
    for _i, it in ipairs(pages[page] or {}) do
        if it.header then
            d:text(PAD, y, 100, 26, it.header, { size = 16, bold = true, serif = true, valign = "middle" })
            d:fill(PAD, y + 24, d.mw - 2 * PAD - 24, 2, INK)
            y = y + 26
        else
            local a = it.author
            d:circle(PAD + 19, y + 26, 19, INK, 2)
            d:text(PAD, y + 7, 38, 38, util.upper((first_char(a.name) or "?") .. (first_char((a.name or ""):match("%s(%S[^%s]*)$")) or "")),
                { size = 14, bold = true, align = "center" })
            d:text(PAD + 50, y + 4, d.mw - PAD - 50 - 76, 26, a.name or "?", { size = 17 })
            d:text(PAD + 50, y + 28, d.mw - PAD - 50 - 76, 18, nbooks(ctx, a.bookCount or 0), { size = 13, color = TEXT2 })
            chevron(d, y + 16, 24)
            d:fill(PAD, y + 51, d.mw - 2 * PAD - 24, 1, HAIR)
            d:hit(0, y, d.mw - 28, 52, { t = "author", author = a })
            y = y + 52
        end
    end
    -- A-Z index on the right edge
    local letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
    local ih = (avail - 12) / 26
    for i = 1, 26 do
        local l = letters:sub(i, i)
        local has = letter_page[l] ~= nil
        d:text(d.mw - 24, top + 6 + (i - 1) * ih, 20, ih, l, { size = 11, bold = has, color = has and INK or HAIR, align = "center" })
    end
    d:hit(d.mw - 28, top, 28, avail, { t = "letter" })
    d.meta.index_top, d.meta.index_h = top + 6, ih
    pager(ctx, page, total)
end

--- Library screen. view = { tab = "all"|"series"|"authors", items = {...}, page = n, title, empty }.
function L.library(ctx, view)
    local d, _ = ctx.d, ctx._
    local right
    if view.tab == "all" then
        right = nbooks(ctx, #view.items)
    elseif view.tab == "series" then
        right = nlabel(ctx, #view.items, "%1 series", "%1 series")
    else
        right = nlabel(ctx, #view.items, "%1 author", "%1 authors")
    end
    local top = chrome(ctx, view.title or _("Library"), right, view.back)
    if view.hide_tabs then
        top = top + 4
    else
        top = library_tabs(ctx, view.tab, top)
    end
    if view.tab == "series" then
        series_rows(ctx, view.items, view.page, top)
    elseif view.tab == "authors" then
        author_rows(ctx, view.items, view.page, top)
    else
        book_grid(ctx, view.items, view.page, top, view.empty)
    end
    return d
end

----------------------------------------------------------------------
-- Book page
----------------------------------------------------------------------

function L.book(ctx, view)
    local d, _ = ctx.d, ctx._
    local b = view.book
    local top = chrome(ctx, view.back_label or _("Library"), nil, { t = "back" })
    local y = top + 14
    -- The cover shrinks (down to half size) when the screen is short, so that the summary and the
    -- buttons keep their room: header + cover + state box + summary (40) + buttons + nav bar.
    local fixed = top + 14 + 14 + 74 + 10 + 40 + 6 + 114 + 12 + NAV_H
    local ch = util.clamp(d.mh - fixed, 96, 192 * util.clamp(d.mw / 536, 1, 1.4))
    local cw = ch * 2 / 3
    local roomy = ch >= 160
    cover(ctx, PAD, y, cw, ch, b, { tap = { t = "cover", book = b } })
    local tx = PAD + cw + 16
    local tw = d.mw - tx - PAD
    -- The title takes 1 to 3 lines (about 16 units per character... ~22 characters per 360 units).
    local title_lines = math.min(roomy and 3 or 2, math.max(1, math.ceil(#(b.title or "?") / math.max(8, tw / 16.4))))
    d:text(tx, y, tw, title_lines * 32, b.title or "?", { size = 26, bold = true, serif = true, lines = title_lines, valign = "top" })
    local ay = y + title_lines * 32 + 8
    d:text(tx, ay, tw, 22, util.join_authors(b.authors), { size = 16 })
    if b.seriesName and b.seriesName ~= "" then
        local n = b.seriesNumber
        local suffix = (n and n > 0) and (" · " .. ctx.T(_("volume %1"), n == math.floor(n) and math.floor(n) or n)) or ""
        d:text(tx, ay + 26, tw, 20, b.seriesName .. suffix, { size = 14, color = TEXT2 })
    end
    local cx = tx
    for _i, tag in ipairs(roomy and view.tags or {}) do
        local w = math.min(tw, 16 + #tag * 7)
        if cx + w > d.mw - PAD then break end
        d:stroke(cx, y + ch - 50, w, 24, 1.5, INK)
        d:text(cx, y + ch - 50, w, 24, tag, { size = 12, align = "center" })
        cx = cx + w + 6
    end
    d:text(tx, y + ch - 20, tw, 20, string.format("%s · %s", view.ext or "", util.format_size_kb(b.fileSizeKb)),
        { size = 13, color = TEXT2 })

    -- state
    y = y + ch + 14
    d:stroke(PAD, y, d.mw - 2 * PAD, 74, 2, INK)
    local is_local = ctx.is_local(b)
    if is_local then
        d:circle(PAD + 24, y + 22, 11, INK)
        d:line(PAD + 19, y + 22, PAD + 22.5, y + 26, 2, WHITE)
        d:line(PAD + 22.5, y + 26, PAD + 29, y + 18, 2, WHITE)
        d:text(PAD + 46, y + 8, d.mw - 2 * PAD - 60, 28, _("On the device."), { size = 14, bold = true })
    else
        cloud_badge(d, PAD + 24, y + 22)
        d:text(PAD + 46, y + 6, d.mw - 2 * PAD - 60, 32, _("Not on the device yet. It will be downloaded when you open it."),
            { size = 13, lines = 2 })
    end
    local pct = view.pct
    local is_read = view.status == "READ"
    if is_read then
        progress_bar(d, PAD + 12, y + 50, d.mw - 2 * PAD - 160, 8, 100)
        d:text(d.mw - PAD - 140, y + 44, 130, 20, _("Finished"), { size = 12, bold = true, color = TEXT2, align = "right" })
    elseif pct then
        progress_bar(d, PAD + 12, y + 50, d.mw - 2 * PAD - 160, 8, pct)
        d:text(d.mw - PAD - 140, y + 44, 130, 20, ctx.T(_("%1 read"), util.format_percent(pct)),
            { size = 12, color = TEXT2, align = "right" })
    else
        d:text(PAD + 12, y + 44, d.mw - 2 * PAD - 24, 22, view.status == "READING" and _("Reading") or _("Not read yet"),
            { size = 13, color = TEXT2 })
    end

    -- summary
    y = y + 74 + 10
    local btn_top = d.mh - NAV_H - 12 - 114
    local sum_h = btn_top - y - 6
    if sum_h >= 30 then -- on a very short screen the summary gives way to the buttons
        d:text(PAD, y, d.mw - 2 * PAD, sum_h, view.summary or _("Summary: tap to load."),
            { size = 15, color = 0.13, lines = math.max(1, math.floor(sum_h / 22)), valign = "top" })
        d:hit(PAD, y, d.mw - 2 * PAD, sum_h, { t = "summary" })
    end

    -- boutons
    local supported, bad = ctx.supported(b)
    local read_label
    if not supported then
        read_label = _("Cannot read")
    elseif not is_local then
        read_label = ctx.T(_("Download and read (%1)"), util.format_size_kb(b.fileSizeKb))
    elseif pct and not view.finished and not is_read then
        read_label = ctx.T(_("Resume at %1"), util.format_percent(pct))
    else
        read_label = _("Read")
    end
    button(ctx, PAD, btn_top, d.mw - 2 * PAD, 56, read_label, true, { t = "open", book = b }, 18)
    local half = (d.mw - 2 * PAD - 10) / 2
    button(ctx, PAD, btn_top + 66, half, 48, is_local and _("Remove from device") or _("Make available offline"), false,
        { t = is_local and "remove" or "offline", book = b }, 14)
    button(ctx, PAD + half + 10, btn_top + 66, half, 48, is_read and _("Marked as read") or _("Mark as read"), false, { t = "mark_read", book = b }, 14)
    return d
end

----------------------------------------------------------------------
-- Series detail
----------------------------------------------------------------------

function L.series(ctx, view)
    local d, _ = ctx.d, ctx._
    local s = view.series
    local top = chrome(ctx, _("Series"), nil, { t = "back" })
    local y = top + 14
    local ids = {}
    for _i, cb in ipairs(s.coverBooks or {}) do ids[#ids + 1] = cb.bookId end
    for i = math.min(#ids, 3), 1, -1 do
        cover(ctx, PAD + (i - 1) * 25, y, 70, 105, { id = ids[i], title = "" }, {})
    end
    local tx = PAD + 130
    local tw = d.mw - tx - PAD
    d:text(tx, y, tw, 64, s.seriesName or "?", { size = 26, bold = true, serif = true, lines = 2, valign = "top" })
    d:text(tx, y + 66, tw, 20, ctx.T(_("%1 · %2"), util.join_authors(s.authors), nvolumes(ctx, s.bookCount or 0)), { size = 14 })
    local pct = (s.bookCount and s.bookCount > 0) and ((s.booksRead or 0) / s.bookCount * 100) or 0
    progress_bar(d, tx, y + 92, tw - 90, 8, pct)
    d:text(tx + tw - 84, y + 88, 84, 16, ctx.T(_("%1 of %2 read"), s.booksRead or 0, s.bookCount or 0), { size = 12, color = TEXT2, align = "right" })

    y = y + 105 + 14
    -- the second button ("Mark the whole series as read") is dropped on a short screen
    local two_buttons = d.mh >= 600
    local btn_top = d.mh - NAV_H - 12 - (two_buttons and 110 or 56)
    local avail = btn_top - PAGER_H - (y + 22)
    -- on a very short screen the list of volumes gives way to the buttons
    local per_page = avail >= 84 and math.floor(avail / 84) or 0
    if per_page > 0 then
        d:text(PAD, y, 300, 18, util.upper(_("Volumes")), { size = 12, bold = true, color = TEXT2 })
    end
    y = y + 22
    local books = view.books or {}
    local pages = math.max(1, math.ceil(#books / math.max(1, per_page)))
    local page = util.clamp(view.page or 1, 1, pages)
    d.meta.page_count, d.meta.page = pages, page
    for i = 0, per_page - 1 do
        local b = books[(page - 1) * per_page + i + 1]
        if not b then break end
        local ry = y + i * 84
        local n = b.seriesNumber
        d:circle(PAD + 14, ry + 42, 14, INK, 2)
        d:text(PAD, ry + 28, 28, 28, n and tostring(n == math.floor(n) and math.floor(n) or n) or "", { size = 14, bold = true, align = "center" })
        cover(ctx, PAD + 40, ry + 9, 44, 66, b, {})
        local rtw = d.mw - PAD - 96 - 44
        d:text(PAD + 96, ry + 12, rtw, 28, b.title or "?", { size = 17, bold = true, serif = true })
        local bp = ctx.percent(b)
        local state
        if ctx.is_local(b) then
            state = bp and ctx.T(_("Reading · %1 · on device"), util.format_percent(bp)) or _("On device")
        else
            state = ctx.T(_("Downloads on open · %1"), util.format_size_kb(b.fileSizeKb))
        end
        d:text(PAD + 96, ry + 42, rtw, 20, state, { size = 13, color = TEXT2 })
        if not ctx.is_local(b) then cloud_badge(d, d.mw - PAD - 18, ry + 42) end
        d:fill(PAD, ry + 83, d.mw - 2 * PAD, 1, HAIR)
        d:hit(0, ry, d.mw, 84, { t = "book", book = b })
    end
    if pages > 1 and per_page > 0 then
        pager(ctx, page, pages, btn_top - PAGER_H)
    end
    local next_book = view.next_book
    local label = next_book and ctx.T(_("Resume: volume %1"), next_book.seriesNumber and (next_book.seriesNumber == math.floor(next_book.seriesNumber) and math.floor(next_book.seriesNumber) or next_book.seriesNumber) or "1")
        or _("Read")
    button(ctx, PAD, btn_top, d.mw - 2 * PAD, 56, label, true, next_book and { t = "open", book = next_book } or nil, 17)
    if two_buttons then
        button(ctx, PAD, btn_top + 66, d.mw - 2 * PAD, 44, _("Mark the whole series as read"), false, { t = "mark_series", series = s }, 14)
    end
    return d
end

----------------------------------------------------------------------
-- Shelves
----------------------------------------------------------------------

function L.shelves(ctx, view)
    local d, _ = ctx.d, ctx._
    local top = chrome(ctx, _("Shelves"), _("Synced with Grimmory"), nil) + 8
    local shelves = view.shelves or {}
    local y = top
    local function block(title, list, icon)
        if #list == 0 then return end
        section_label(ctx, PAD, y, title)
        y = y + 22
        for _i, s in ipairs(list) do
            if y + 52 > d.mh - NAV_H then return end
            d:icon(PAD, y + 14, 24, 24, icon)
            d:text(PAD + 36, y, d.mw - PAD - 36 - 170, 52, s.name or "?", { size = 17 })
            if s.bookCount then
                d:text(d.mw - 206, y, 150, 52, nbooks(ctx, s.bookCount), { size = 14, color = TEXT2, align = "right" })
            end
            chevron(d, y + 16)
            d:fill(PAD, y + 51, d.mw - 2 * PAD, 1, HAIR)
            d:hit(0, y, d.mw, 52, { t = "shelf", shelf = s })
            y = y + 52
        end
        y = y + 10
    end
    local libraries, classic, magic = {}, {}, {}
    for _i, s in ipairs(shelves) do
        if s.library then
            libraries[#libraries + 1] = s
        elseif s.magic then
            magic[#magic + 1] = s
        else
            classic[#classic + 1] = s
        end
    end
    block(_("Libraries"), libraries, "book.opened")
    block(_("My shelves"), classic, "appbar.filebrowser")
    block(_("Magic shelves"), magic, "appbar.filebrowser")
    if #shelves == 0 then
        d:text(PAD, top + 40, d.mw - 2 * PAD, 80, _("No shelves."), { size = 16, color = TEXT2, align = "center" })
    end
    d.meta.page_count = 1
    return d
end

----------------------------------------------------------------------
-- Settings
----------------------------------------------------------------------

function L.settings(ctx, view)
    local d, _ = ctx.d, ctx._
    local top = chrome(ctx, _("Settings"), view.connected and _("Connected") or _("Not connected"), nil)
    local avail = d.mh - NAV_H - PAGER_H - top
    local items = view.items
    -- pagination by height
    local pages, cur, h = {}, {}, 0
    for _i, it in ipairs(items) do
        if h + it.h > avail and #cur > 0 then
            pages[#pages + 1] = cur
            cur, h = {}, 0
        end
        cur[#cur + 1] = it
        h = h + it.h
    end
    if #cur > 0 then pages[#pages + 1] = cur end
    local total = math.max(1, #pages)
    local page = util.clamp(view.page or 1, 1, total)
    d.meta.page_count, d.meta.page = total, page
    local y = top + 4
    for _i, it in ipairs(pages[page] or {}) do
        if it.kind == "section" then
            d:text(PAD, y + 8, 400, 20, util.upper(it.text), { size = 12, bold = true, color = TEXT2 })
        elseif it.kind == "row" then
            d:text(PAD, y, d.mw / 2 - 18, it.h, it.label, { size = 16 })
            d:text(d.mw / 2 - 38, y, d.mw / 2 + 22, it.h, it.value or "", { size = 14, color = TEXT2, align = "right" })
            d:fill(PAD, y + it.h - 1, d.mw - 2 * PAD, 1, HAIR)
            if it.action then d:hit(0, y, d.mw, it.h, it.action) end
        elseif it.kind == "check" then
            d:stroke(PAD, y + 10, 22, 22, 2, INK)
            if it.on then d:icon(PAD + 1, y + 11, 20, 20, "check") end
            d:text(PAD + 36, y, d.mw - 2 * PAD - 36, it.h, it.label, { size = 16 })
            d:fill(PAD, y + it.h - 1, d.mw - 2 * PAD, 1, HAIR)
            d:hit(0, y, d.mw, it.h, it.action)
        elseif it.kind == "storage" then
            d:stroke(PAD, y + 4, d.mw - 2 * PAD, it.h - 8, 2, INK)
            d:text(PAD + 12, y + 10, d.mw - 2 * PAD - 24, 22, _("Storage"), { size = 15, bold = true })
            progress_bar(d, PAD + 12, y + 38, d.mw - 2 * PAD - 24, 10, it.percent or 0)
            d:text(PAD + 12, y + 52, d.mw - 2 * PAD - 12 - 150, 34, it.text, { size = 13, color = TEXT2, lines = 2 })
            button(ctx, d.mw - PAD - 140, y + 54, 128, 34, _("Remove finished"), false, { t = "remove_finished" }, 12)
        elseif it.kind == "button" then
            button(ctx, PAD, y + 4, d.mw - 2 * PAD, it.h - 8, it.label, false, it.action, 14)
        end
        y = y + it.h
    end
    pager(ctx, page, total)
    return d
end

----------------------------------------------------------------------
-- Windows above the screen
----------------------------------------------------------------------

--- "Opening = downloading" window with steps and a progress bar.
-- ov : { title, subtitle, steps = { {label, state = "done"|"active"|"todo"} }, progress, caption }
function L.overlay_download(ctx, ov)
    local d, _ = ctx.d, ctx._
    d:clear_hits()
    local h = 330
    local x, y, w = 36, math.max(8, (d.mh - h) / 2 - 25), d.mw - 72
    d:fill(x, y, w, h, WHITE)
    d:stroke(x, y, w, h, 3, INK)
    cover(ctx, x + 20, y + 20, 56, 84, ov.book, {})
    d:text(x + 90, y + 18, w - 110, 56, ov.title or "", { size = 19, bold = true, serif = true, lines = 2, valign = "top" })
    d:text(x + 90, y + 76, w - 110, 22, ov.subtitle or "", { size = 14, color = TEXT2 })
    local sy = y + 122
    for _i, st in ipairs(ov.steps or {}) do
        if st.state == "done" then
            d:circle(x + 32, sy + 12, 12, INK)
            d:line(x + 26.5, sy + 12, x + 30.5, sy + 16, 2, WHITE)
            d:line(x + 30.5, sy + 16, x + 38, sy + 7, 2, WHITE)
        elseif st.state == "active" then
            d:circle(x + 32, sy + 12, 12, INK, 2.5)
        else
            d:circle(x + 32, sy + 12, 12, MUTED, 1.5)
        end
        d:text(x + 56, sy, w - 76, 24, st.label, { size = 15, bold = st.state == "active", color = st.state == "todo" and MUTED or INK })
        if st.state == "active" and ov.progress then
            progress_bar(d, x + 56, sy + 28, w - 80, 14, ov.progress * 100)
            d:text(x + 56, sy + 44, w - 80, 18, ov.caption or "", { size = 13, color = TEXT2 })
            sy = sy + 40
        end
        sy = sy + 36
    end
    return d
end

--- Small "Loading..." window.
function L.overlay_busy(ctx, text)
    local d = ctx.d
    d:clear_hits()
    local w, h = math.min(360, d.mw - 32), 88
    local x, y = (d.mw - w) / 2, d.mh / 2 - h / 2
    d:fill(x, y, w, h, WHITE)
    d:stroke(x, y, w, h, 3, INK)
    d:text(x + 12, y, w - 24, h, text, { size = 17, bold = true, align = "center", lines = 2 })
    return d
end

L.PAGER_H = PAGER_H
L.NAV_H = NAV_H
L.HEADER_BOTTOM = HEADER_BOTTOM

return L
