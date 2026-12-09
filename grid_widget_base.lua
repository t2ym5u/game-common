local Blitbuffer      = require("ffi/blitbuffer")
local Device          = require("device")
local Font            = require("ui/font")
local GestureRange    = require("ui/gesturerange")
local Geom            = require("ui/geometry")
local InputContainer  = require("ui/widget/container/inputcontainer")
local RenderText      = require("ui/rendertext")
local UIManager       = require("ui/uimanager")
local GameDisplay     = require("game_display")

local Screen = Device.screen

-- ---------------------------------------------------------------------------
-- Drawing helpers (exported alongside the class)
-- ---------------------------------------------------------------------------

local function drawLine(bb, x, y, w, h, color)
    bb:paintRect(x, y, w, h, color or Blitbuffer.COLOR_BLACK)
end

local function drawDiagonalLine(bb, x, y, length, dx, dy, color, thickness)
    color     = color     or Blitbuffer.COLOR_BLACK
    thickness = thickness or 1
    length    = math.max(0, length)
    for step = 0, length do
        local px = math.floor(x + dx * step)
        local py = math.floor(y + dy * step)
        bb:paintRect(px, py, thickness, thickness, color)
    end
end

local function drawCenteredText(bb, text, face, cx, cy, color)
    RenderText:renderUtf8Text(bb, cx, cy, face, text, true, false, color or Blitbuffer.COLOR_BLACK)
end

-- ---------------------------------------------------------------------------
-- GridWidgetBase — base widget for any square-cell grid game
--
-- Constructor parameters:
--   cols          (int)    — number of columns (required)
--   rows          (int)    — number of rows (defaults to cols)
--   size_ratio    (float)  — fraction of min(screen_w, screen_h) to use (default 0.82)
--   max_size      (int)    — side in pixels; overrides size_ratio when set
--   max_value     (int)    — largest number ever painted with number_face
--                            (default 9). Set this to e.g. n*n for a
--                            fill-the-grid game so the auto-sized font is
--                            measured against the real digit count instead
--                            of assuming a single digit, which would
--                            otherwise overflow into neighboring cells.
--
-- Subclasses must implement:
--   :paintTo(bb, x, y)
--
-- Subclasses may override:
--   :onCellTap(row, col)       — called when a cell is tapped
--   :onCellHold(row, col)      — called when a cell is long-pressed
--
-- Subclasses may call:
--   :getCellRect(row, col)     — returns {x, y, w, h} of a cell in paint coords
--   :refresh()
--   :lineWidth(w)              — a line width of the game's own (e.g. a
--                                share of the cell) scaled to the Display
--                                setting's grid lines. Not for Size.line.*:
--                                the screen already scales those while the
--                                board paints (game_display.lua withLines)
-- ---------------------------------------------------------------------------

local GridWidgetBase = InputContainer:extend{
    cols       = 9,
    rows       = nil,    -- defaults to cols
    size_ratio = 0.82,
    max_value  = 9,
}

function GridWidgetBase:init()
    local cols      = self.cols or 9
    local rows      = self.rows or cols
    self.cols       = cols
    self.rows       = rows

    local min_dim  = math.min(Screen:getWidth(), Screen:getHeight())
    self.size      = math.floor(min_dim * (self.size_ratio or 0.82))
    -- A screen that knows how much room it has (ScreenBase:getBoardBudget)
    -- passes it here instead of relying on a fixed ratio of the screen.
    if self.max_size then
        self.size = math.max(cols, math.floor(self.max_size))
    end
    self.cell_w    = self.size / cols
    self.cell_h    = self.size / rows
    self.cell_w_px = math.ceil(self.size / cols)
    self.cell_h_px = math.ceil(self.size / rows)

    self.dimen      = Geom:new{ w = self.size, h = self.size }
    self.paint_rect = Geom:new{ x = 0, y = 0, w = self.size, h = self.size }

    self:_initFonts()

    self.ges_events = {
        Tap = {
            GestureRange:new{
                ges   = "tap",
                range = function() return self.paint_rect end,
            }
        },
        HoldRelease = {
            GestureRange:new{
                ges   = "hold_release",
                range = function() return self.paint_rect end,
            }
        },
    }
end

-- Auto-size number and note fonts to fit within a single cell.
-- Uses binary search to minimise Font:getFace() calls (O(log n) vs O(n)).
-- Larger text (Display setting, game_display.lua) takes its room from the
-- margin around the glyph: the padding is divided by the text scale and the
-- safety step off the fitted size is dropped. At the default scale (1) the
-- sizes are exactly the ones before the setting existed.
function GridWidgetBase:_initFonts()
    local cell_w = self.cell_w
    local cell_h = self.cell_h
    local min_cell = math.min(cell_w, cell_h)
    local scale = GameDisplay.cellTextScale()
    local big   = scale > 1

    local function bsearchFont(font_name, lo, hi, max_w, max_h, sample)
        local best = lo
        while lo <= hi do
            local mid = math.floor((lo + hi) / 2)
            local face = Font:getFace(font_name, mid)
            -- Measure unbounded: with max_w as the limit sizeUtf8Text cuts the
            -- text at max_w, so the width test could never fail. y_top and
            -- y_bottom are ink above and below the baseline, both positive,
            -- so the ink height is their sum (their difference is negative
            -- for digits and let every size through).
            local m    = RenderText:sizeUtf8Text(0, Screen:getWidth(), face, sample, true, false)
            if m.x <= max_w and (m.y_top + m.y_bottom) <= max_h then
                best = mid
                lo   = mid + 1
            else
                hi   = mid - 1
            end
        end
        return best
    end

    -- Measure against the widest string the widget will actually paint
    -- (see max_value doc above) instead of assuming a single digit.
    local number_sample = string.rep("8", #tostring(self.max_value or 9))

    -- Main number font: fits in the full cell (keep same -2 safety margin)
    local num_padding = big and math.max(1, math.floor(min_cell / (9 * scale)))
                            or math.max(2, math.floor(min_cell / 9))
    local num_safety  = math.max(1, math.floor(min_cell / 20))
    local max_nw = math.max(1, math.floor(cell_w - 2 * num_padding - num_safety))
    local max_nh = math.max(1, math.floor(cell_h - 2 * num_padding - num_safety))
    local num_hi = math.max(10, math.floor(min_cell))
    local num_size = math.max(10, bsearchFont("cfont", 10, num_hi, max_nw, max_nh, number_sample) - (big and 0 or 2))
    self.number_face    = Font:getFace("cfont", num_size)
    self.number_padding = num_padding

    -- Small note font: fits in a cell third (for candidate annotations).
    -- Notes are always single digits (1..9 candidates), regardless of
    -- max_value, so this one keeps measuring against "8".
    local mini_w = cell_w / 3
    local mini_h = cell_h / 3
    local min_mini = math.min(mini_w, mini_h)
    local note_padding = math.max(1, math.floor(min_mini / (8 * scale)))
    local note_safety  = math.max(1, math.floor(min_mini / 18))
    local max_mw = math.max(1, math.floor(mini_w - 2 * note_padding - note_safety))
    local max_mh = math.max(1, math.floor(mini_h - 2 * note_padding - note_safety))
    local note_hi = math.max(8, math.floor(min_mini))
    local note_size = math.max(8, bsearchFont("smallinfofont", 8, note_hi, max_mw, max_mh, "8") - (big and 0 or 1))
    self.note_face    = Font:getFace("smallinfofont", note_size)
    self.note_padding = note_padding
end

function GridWidgetBase:lineWidth(w)
    return GameDisplay.lineWidth(w)
end

-- ---------------------------------------------------------------------------
-- Coordinate helpers
-- ---------------------------------------------------------------------------

function GridWidgetBase:getCellFromPoint(x, y)
    local rect    = self.paint_rect
    local local_x = x - rect.x
    local local_y = y - rect.y
    if local_x < 0 or local_y < 0 or local_x > rect.w or local_y > rect.h then
        return nil
    end
    local col = math.min(self.cols, math.floor(local_x / self.cell_w) + 1)
    local row = math.min(self.rows, math.floor(local_y / self.cell_h) + 1)
    if row < 1 or col < 1 then return nil end
    return row, col
end

function GridWidgetBase:getCellRect(row, col)
    local rect = self.paint_rect
    return {
        x = rect.x + math.floor((col - 1) * self.cell_w),
        y = rect.y + math.floor((row - 1) * self.cell_h),
        w = self.cell_w_px,
        h = self.cell_h_px,
    }
end

-- ---------------------------------------------------------------------------
-- Gesture handlers
-- ---------------------------------------------------------------------------

function GridWidgetBase:onTap(_, ges)
    if not (ges and ges.pos) then return false end
    local row, col = self:getCellFromPoint(ges.pos.x, ges.pos.y)
    if not row then return false end
    if self.onCellTap then self:onCellTap(row, col) end
    return true
end

function GridWidgetBase:onHoldRelease(_, ges)
    if not (ges and ges.pos) then return false end
    local row, col = self:getCellFromPoint(ges.pos.x, ges.pos.y)
    if not row then return false end
    if self.onCellHold then self:onCellHold(row, col) end
    return true
end

-- ---------------------------------------------------------------------------
-- Refresh
-- ---------------------------------------------------------------------------

-- `parent` is the screen holding the board. UIManager only repaints
-- top-level widgets: marking the board itself dirty refreshes the old pixels,
-- so a change shows only if something else repaints the screen. With the
-- screen, it is repainted and only the board's rectangle is refreshed.
function GridWidgetBase:refresh(parent)
    local geom = self._dirty_geom
    if not geom then
        local rect = self.paint_rect
        geom = Geom:new{ x = rect.x, y = rect.y, w = rect.w, h = rect.h }
        self._dirty_geom = geom
    end
    UIManager:setDirty(parent or self, function()
        return "ui", geom
    end)
end

return {
    GridWidgetBase   = GridWidgetBase,
    drawLine         = drawLine,
    drawDiagonalLine = drawDiagonalLine,
    drawCenteredText = drawCenteredText,
}
