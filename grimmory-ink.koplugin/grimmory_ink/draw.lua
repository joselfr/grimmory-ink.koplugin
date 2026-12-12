--- Display list: a screen is described by drawing operations and
--- touch regions, in mock-up coordinates (536 units wide),
--- then scaled to the device. No dependency on KOReader:
--- the real rendering is done by grimmory_ink/screen.lua, tests read the list.
--
-- Gris : 0 = noir, 1 = blanc.

local Draw = {}
Draw.__index = Draw

Draw.WIDTH = 536 -- reference width (the mock-ups)

Draw.INK = 0
Draw.TEXT2 = 0.27   -- #444
Draw.MUTED = 0.4    -- #666
Draw.HAIR = 0.81    -- #cfcfcf
Draw.SOFT = 0.94    -- #efefef
Draw.WHITE = 1

local function round(v)
    return math.floor(v + 0.5)
end

Draw.MIN_WIDTH = 400  -- narrowest logical width the layouts are designed for
Draw.MAX_WIDTH = 600  -- widest in portrait: beyond that everything is zoomed so elements do not get tiny
Draw.MIN_HEIGHT = 560 -- shortest logical height: in landscape the width grows (more columns) instead

--- @param w,h  screen size in pixels
--- @param dpi  screen density (optional). One mock-up unit is then 1/150 inch, so elements keep
---             the same physical size on every device (Kindle PW3, 300 dpi: 2 px per unit, 536 wide)...
---             except on big screens, where they are zoomed so the logical width stays <= MAX_WIDTH
---             (a tablet would otherwise show a small column of tiny elements), without letting the
---             logical height fall under MIN_HEIGHT (landscape). Without dpi, the width is mapped
---             onto 536 units. The layouts adapt to `mw` and `mh`.
function Draw.new(w, h, dpi)
    local self = setmetatable({}, Draw)
    self.w, self.h = w, h
    local s = (dpi and dpi > 0) and dpi / 150 or w / Draw.WIDTH
    s = math.max(s, w / Draw.MAX_WIDTH)      -- not wider than MAX_WIDTH...
    s = math.min(s, h / Draw.MIN_HEIGHT)     -- ...unless the screen would become too short
    s = math.min(s, w / Draw.MIN_WIDTH)      -- never narrower than MIN_WIDTH
    self.s = s                    -- mock-up -> pixel scale
    self.mw = w / s               -- screen width in mock-up units
    self.mh = h / s               -- screen height in mock-up units
    self.ops = {}
    self.hits = {}
    self.meta = {}
    return self
end

--- Rectangle in pixels from mock-up units (aligned edges, no gaps).
function Draw:rect(x, y, w, h)
    local x0, y0 = round(x * self.s), round(y * self.s)
    return x0, y0, round((x + w) * self.s) - x0, round((y + h) * self.s) - y0
end

function Draw:px(v)
    return round(v * self.s)
end

local function push(self, op)
    self.ops[#self.ops + 1] = op
    return op
end

function Draw:fill(x, y, w, h, color)
    local px, py, pw, ph = self:rect(x, y, w, h)
    return push(self, { k = "fill", x = px, y = py, w = pw, h = ph, color = color })
end

--- Outline of `bw` units (at least 1 pixel).
function Draw:stroke(x, y, w, h, bw, color, radius)
    local px, py, pw, ph = self:rect(x, y, w, h)
    return push(self, { k = "stroke", x = px, y = py, w = pw, h = ph, bw = math.max(1, round(bw * self.s)),
        color = color, radius = radius and self:px(radius) or 0 })
end

--- Text. The renderer handles truncation, line wrapping and alignment.
-- opts : size (px maquette), bold, serif, color, align ("left"|"center"|"right"),
--        valign ("middle"|"top"), lines (maximum number of lines, default 1)
function Draw:text(x, y, w, h, str, opts)
    opts = opts or {}
    local px, py, pw, ph = self:rect(x, y, w, h)
    return push(self, {
        k = "text", x = px, y = py, w = pw, h = ph, text = tostring(str or ""),
        size = (opts.size or 14) * self.s, bold = opts.bold or false, serif = opts.serif or false,
        color = opts.color or Draw.INK, align = opts.align or "left", valign = opts.valign or "middle",
        lines = opts.lines or 1,
    })
end

--- Image (cover) stretched into the rectangle.
function Draw:image(x, y, w, h, path)
    local px, py, pw, ph = self:rect(x, y, w, h)
    return push(self, { k = "image", x = px, y = py, w = pw, h = ph, path = path })
end

--- KOReader icon (resources/icons/mdlight/<name>.svg).
function Draw:icon(x, y, w, h, name)
    local px, py, pw, ph = self:rect(x, y, w, h)
    return push(self, { k = "icon", x = px, y = py, w = pw, h = ph, name = name })
end

--- Inverts black/white inside the rectangle (active tab, filled button).
function Draw:invert(x, y, w, h)
    local px, py, pw, ph = self:rect(x, y, w, h)
    return push(self, { k = "invert", x = px, y = py, w = pw, h = ph })
end

--- Disc (filled) or ring.
function Draw:circle(cx, cy, r, color, ring)
    return push(self, { k = "circle", cx = round(cx * self.s), cy = round(cy * self.s), r = round(r * self.s),
        color = color, ring = ring and math.max(1, round(ring * self.s)) or nil })
end

--- Thick segment (check mark, cloud).
function Draw:line(x1, y1, x2, y2, bw, color)
    return push(self, { k = "line", x1 = round(x1 * self.s), y1 = round(y1 * self.s), x2 = round(x2 * self.s),
        y2 = round(y2 * self.s), bw = math.max(1, round(bw * self.s)), color = color })
end

--- Touch region. Regions added last have priority (windows on top).
function Draw:hit(x, y, w, h, action)
    local px, py, pw, ph = self:rect(x, y, w, h)
    self.hits[#self.hits + 1] = { x = px, y = py, w = pw, h = ph, action = action }
end

--- Action located at point (px, py) in pixels, or nil.
function Draw:hit_at(px, py)
    for i = #self.hits, 1, -1 do
        local h = self.hits[i]
        if px >= h.x and px < h.x + h.w and py >= h.y and py < h.y + h.h then
            return h.action, h
        end
    end
end

--- Removes existing touch regions (a modal window hides what is below).
function Draw:clear_hits()
    self.hits = {}
end

return Draw
