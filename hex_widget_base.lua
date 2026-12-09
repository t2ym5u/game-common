local Geom           = require("ui/geometry")
local GestureRange   = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local UIManager      = require("ui/uimanager")

local HexGrid = require("hex_grid")
local GameDisplay = require("game_display")

-- ---------------------------------------------------------------------------
-- HexWidgetBase — base widget for a rows×cols board of hexagons (pointy
-- top, even rows shifted half a cell right: grid_topology's "hex" kind).
-- The hexagonal counterpart of GridWidgetBase: sizing, tap and long-press
-- to cell, refresh.
--
-- Constructor parameters:
--   rows, cols      (int)   board size (required)
--   max_width, max_height (px)  the box to fit in (ScreenBase:getBoardBudget)
--   has             (fn)    optional has(r, c): false for cells left out of
--                           a shaped board; taps there are ignored
--
-- After init: self.layout (see hex_grid.layout: s, hw, w, h...), self.dimen.
--
-- Subclasses implement :paintTo(bb, x, y), using self:cellCenter(r, c) +
-- (x, y), and may override :onCellTap(r, c) / :onCellHold(r, c) (the
-- defaults call self.onCellAction / self.onCellHoldAction when set).
-- ---------------------------------------------------------------------------

local HexWidgetBase = InputContainer:extend{
    rows       = 5,
    cols       = 5,
    max_width  = 300,
    max_height = 300,
    has        = nil,
}

function HexWidgetBase:init()
    self.layout = HexGrid.layout(self.rows, self.cols, self.max_width, self.max_height)
    self.dimen = Geom:new{ w = self.layout.w, h = self.layout.h }
    self.paint_rect = Geom:new{ x = 0, y = 0, w = self.layout.w, h = self.layout.h }
    self.ges_events = {
        Tap = {
            GestureRange:new{ ges = "tap", range = function() return self.paint_rect end },
        },
        HoldRelease = {
            GestureRange:new{ ges = "hold_release", range = function() return self.paint_rect end },
        },
    }
end

function HexWidgetBase:getSize()
    return self.dimen
end

-- Centre of (r, c) relative to the widget's top-left corner.
function HexWidgetBase:cellCenter(r, c)
    return HexGrid.center(self.layout, r, c)
end

-- The cell under a screen point, or nil.
function HexWidgetBase:getCellFromPoint(x, y)
    local rect = self.paint_rect
    return HexGrid.cellAt(self.layout, x - rect.x, y - rect.y, self.has)
end

function HexWidgetBase:onCellTap(r, c)
    if self.onCellAction then self.onCellAction(r, c) end
end

function HexWidgetBase:onCellHold(r, c)
    if self.onCellHoldAction then self.onCellHoldAction(r, c) end
end

function HexWidgetBase:onTap(_, ges)
    if not (ges and ges.pos) then return false end
    local r, c = self:getCellFromPoint(ges.pos.x, ges.pos.y)
    if not r then return false end
    self:onCellTap(r, c)
    return true
end

function HexWidgetBase:onHoldRelease(_, ges)
    if not (ges and ges.pos) then return false end
    local r, c = self:getCellFromPoint(ges.pos.x, ges.pos.y)
    if not r then return false end
    self:onCellHold(r, c)
    return true
end

-- Same contract as GridWidgetBase:refresh: pass the screen as `parent` so
-- it is repainted and only the board's rectangle refreshed.
function HexWidgetBase:refresh(parent)
    UIManager:setDirty(parent or self, function()
        local rect = self.paint_rect
        return "ui", Geom:new{ x = rect.x, y = rect.y, w = rect.w, h = rect.h }
    end)
end

-- A line width of the game's own scaled to the Display setting's grid lines
-- (Size.line.* is already scaled while the screen paints: see
-- GridWidgetBase:lineWidth).
function HexWidgetBase:lineWidth(w)
    return GameDisplay.lineWidth(w)
end

-- paintTo helper: remember where the board was painted (taps are relative
-- to it) and clear its rectangle.
function HexWidgetBase:beginPaint(bb, x, y, bg)
    self.paint_rect = Geom:new{ x = x, y = y, w = self.dimen.w, h = self.dimen.h }
    if bg then bb:paintRect(x, y, self.dimen.w, self.dimen.h, bg) end
end

return HexWidgetBase
