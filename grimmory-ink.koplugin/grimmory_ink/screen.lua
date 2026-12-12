--- Full-screen widget of the plugin: replays the display list (grimmory_ink/draw.lua)
--- onto KOReader's frame buffer and forwards touches to the controller.

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local IconWidget = require("ui/widget/iconwidget")
local ImageWidget = require("ui/widget/imagewidget")
local InputContainer = require("ui/widget/container/inputcontainer")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local logger = require("logger")

local Screen = Device.screen

local GrimmoryScreen = InputContainer:extend{
    name = "grimmory_screen",
    covers_fullscreen = true, -- KOReader does not need to repaint what is underneath
    app = nil,
}

function GrimmoryScreen:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self.ges_events = {
        Tap = { GestureRange:new{ ges = "tap", range = self.dimen } },
        Swipe = { GestureRange:new{ ges = "swipe", range = self.dimen } },
    }
    self._painted_list = nil
end

----------------------------------------------------------------------
-- Rendu
----------------------------------------------------------------------

local function gray(v)
    return Blitbuffer.Color8(math.floor(v * 255 + 0.5))
end

local function font_file(serif, bold)
    if serif then
        return bold and "NotoSerif-Bold.ttf" or "NotoSerif-Regular.ttf"
    end
    return bold and "NotoSans-Bold.ttf" or "NotoSans-Regular.ttf"
end

--- One mock-up unit equals `size_px` pixels; Font:getFace expects "dp".
local function face_for(op)
    local unit = Screen:scaleBySize(100) / 100
    return Font:getFace(font_file(op.serif, op.bold), math.max(6, op.size / unit))
end

local function free_widget(op)
    if op._w then
        pcall(function() op._w:free() end)
        op._w = nil
    end
end

function GrimmoryScreen:free_list(list)
    if not list then return end
    for _, op in ipairs(list.ops) do
        free_widget(op)
    end
end

local function paint_text(bb, x, y, op)
    if op.text == "" then return end
    if not op._w then
        local face = face_for(op)
        if op.lines > 1 then
            op._w = TextBoxWidget:new{
                text = op.text, face = face, width = op.w, alignment = op.align, fgcolor = gray(op.color),
                height = math.min(op.h, math.ceil(face.size * 1.45 * op.lines)), height_adjust = true,
                height_overflow_show_ellipsis = true, line_height = 0.1,
                -- TextBoxWidget paints its own background: white by default, black for light text (offline banner).
                bgcolor = op.color > 0.5 and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE,
            }
        else
            op._w = TextWidget:new{
                text = op.text, face = face, fgcolor = gray(op.color), max_width = op.w, padding = 0,
            }
        end
    end
    local size = op._w:getSize()
    local ox = 0
    if op.align == "center" then
        ox = math.floor((op.w - size.w) / 2)
    elseif op.align == "right" then
        ox = op.w - size.w
    end
    local oy = op.valign == "top" and 0 or math.floor((op.h - size.h) / 2)
    op._w:paintTo(bb, x + op.x + math.max(0, ox), y + op.y + math.max(0, oy))
end

local function paint_image(bb, x, y, op, placeholder)
    if not op._w and not op._failed then
        local ok, widget = pcall(function()
            return ImageWidget:new{
                file = op.path, width = op.w, height = op.h, stretch_limit_percentage = 25,
                file_do_cache = true,
            }
        end)
        if ok then op._w = widget else op._failed = true end
    end
    if op._w then
        local ok, err = pcall(function() op._w:paintTo(bb, x + op.x, y + op.y) end)
        if not ok then
            logger.warn("Grimmory: image illisible", op.path, err)
            op._failed = true
            free_widget(op)
        end
    end
    if op._failed then
        bb:paintRect(x + op.x, y + op.y, op.w, op.h, gray(0.94))
    end
end

local function paint_icon(bb, x, y, op)
    if not op._w then
        local ok, widget = pcall(function()
            return IconWidget:new{ icon = op.name, width = op.w, height = op.h }
        end)
        if not ok then return end
        op._w = widget
    end
    op._w:paintTo(bb, x + op.x, y + op.y)
end

local function paint_line(bb, x, y, op)
    local dx, dy = op.x2 - op.x1, op.y2 - op.y1
    local steps = math.max(math.abs(dx), math.abs(dy), 1)
    local half = math.floor(op.bw / 2)
    for i = 0, steps do
        local px = op.x1 + dx * i / steps
        local py = op.y1 + dy * i / steps
        bb:paintRect(x + math.floor(px) - half, y + math.floor(py) - half, op.bw, op.bw, gray(op.color))
    end
end

function GrimmoryScreen:paintTo(bb, x, y)
    bb:paintRect(x, y, self.dimen.w, self.dimen.h, Blitbuffer.COLOR_WHITE)
    local ok, list = pcall(function() return self.app and self.app:list() end)
    if not ok then
        logger.err("Grimmory: affichage impossible:", list)
        return
    end
    if not list then return end
    if self._painted_list ~= list then
        self:free_list(self._painted_list)
        self._painted_list = list
    end
    for _, op in ipairs(list.ops) do
        local k = op.k
        if k == "fill" then
            bb:paintRect(x + op.x, y + op.y, op.w, op.h, gray(op.color))
        elseif k == "stroke" then
            bb:paintBorder(x + op.x, y + op.y, op.w, op.h, op.bw, gray(op.color), op.radius)
        elseif k == "text" then
            paint_text(bb, x, y, op)
        elseif k == "image" then
            paint_image(bb, x, y, op)
        elseif k == "icon" then
            paint_icon(bb, x, y, op)
        elseif k == "invert" then
            bb:invertRect(x + op.x, y + op.y, op.w, op.h)
        elseif k == "circle" then
            bb:paintCircle(x + op.cx, y + op.cy, op.r, gray(op.color), op.ring)
        elseif k == "line" then
            paint_line(bb, x, y, op)
        end
    end
end

--- Requests a screen refresh.
function GrimmoryScreen:refresh(kind)
    UIManager:setDirty(self, kind or "ui")
end

--- Repaints immediately (during blocking work: downloads, requests).
function GrimmoryScreen:refresh_now()
    UIManager:setDirty(self, "ui")
    UIManager:forceRePaint()
end

----------------------------------------------------------------------
-- Gestes
----------------------------------------------------------------------

function GrimmoryScreen:onTap(_arg, ges)
    if self.app then
        self.app:tap(ges.pos.x, ges.pos.y)
    end
    return true
end

function GrimmoryScreen:onSwipe(_arg, ges)
    if self.app then
        self.app:swipe(ges.direction, ges.pos)
    end
    return true
end

function GrimmoryScreen:onShow()
    UIManager:setDirty(self, "full")
end

function GrimmoryScreen:onCloseWidget()
    self:free_list(self._painted_list)
    self._painted_list = nil
    -- the next display starts from clean memory
    UIManager:setDirty(nil, "full")
end

return GrimmoryScreen
