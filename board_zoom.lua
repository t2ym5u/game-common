-- board_zoom.lua — a magnified view of a board whose cells are too small to
-- tap reliably (Go 19×19, Slitherlink 20×20, Minesweeper Expert...).
--
-- A finger pad covers 8-10 mm; on the Kobo Aura (212 dpi) those boards have
-- cells of 4-5 mm, so a tap often lands on the neighbour. With the zoom on,
-- the board's rectangle shows part of the board magnified, so that a cell
-- is about ZOOM_MM wide, drawn by a second, larger copy of the game's own
-- widget. A tap in the view goes to that copy, translated: the game's own
-- gestures (tap, long press, taps on edges) work unchanged and act on the
-- same board. Dragging on the board (a swipe or a slow drag) moves the view,
-- the board following the finger. A grey dashed edge marks each side where
-- the board goes on. Clue strips (nonograms, Tents, Magnets) can stay in
-- view on any side: `frozen`; the view then moves by whole cells, so a clue
-- is never cut in half against a frozen corner, and short drags add up.
--
-- Only boards whose cells are under TARGET_MM get it: attach() returns nil
-- for the others and changes nothing, so small boards draw and behave
-- exactly as before. With the zoom off, a large board draws exactly as
-- before too: the widget's own paintTo / onGesture run.
--
-- Usage, in a screen's buildLayout, right after building the board widget:
--
--   local BoardZoom = require("board_zoom")
--   local function makeWidget(scale)          -- scale 1: the board on screen
--       return MyBoardWidget:new{ board = self.board,
--                                 size = math.floor(size * scale), ... }
--   end
--   self.board_widget = makeWidget(1)
--   BoardZoom.attach(self, self.board_widget, {
--       cell   = self.board_widget.cell, -- the touch-target pitch in pixels
--       build  = makeWidget,             -- the magnified copy, built when first shown
--       share  = { "suggestion" },       -- optional: widget fields the screen sets
--                                        -- after building it, copied before painting
--       locate = function(big, r, c) return x, y, w, h end, -- optional, see reveal()
--       frozen = function(big) return left, top, right, bottom end, -- optional strips
--                                        -- kept in view (nil or 0: none on that side)
--       setting = { get = fn(), set = fn(on) }, -- optional: where the choice is
--                                        -- kept, when the plugin has no getSetting
--   })
--
-- ScreenBase then adds "Zoom in on the board" / "Show the whole board" to the
-- title-bar menu (screen.board_zoom), and its Hint moves the view onto the
-- hinted cell. The choice is kept per game (plugin setting "board_zoom");
-- the view's position is kept while the screen is open.
--
-- Cost: the view is painted into an off-screen buffer of the board's size
-- and copied in, so pixel work is bounded by the board's rectangle whatever
-- the scale: drawing outside the buffer is clipped by the blitbuffer. A paint
-- still walks every cell of the game's widget (a few hundred clipped calls;
-- one walk per part with frozen strips), and paintCircle, which clips pixel
-- by pixel, is skipped for circles entirely outside the view.

local Blitbuffer = require("ffi/blitbuffer")
local Device     = require("device")
local Event      = require("ui/event")
local Geom       = require("ui/geometry")
local UIManager  = require("ui/uimanager")

local BoardZoom = {}
BoardZoom.__index = BoardZoom

-- Boards whose cells are under TARGET_MM get the zoom (7 mm: the usual
-- minimum touch target of touch-UI guidelines); zoomed, a cell is about
-- ZOOM_MM (a finger pad), the scale rounded up to a quarter, within
-- MIN_SCALE..MAX_SCALE.
BoardZoom.TARGET_MM = 7
BoardZoom.ZOOM_MM   = 8
BoardZoom.MIN_SCALE = 1.5
BoardZoom.MAX_SCALE = 3
BoardZoom.SETTING   = "board_zoom"

-- Translations, kept here rather than in game-common's i18n.lua because
-- sudoku-common ships this module too and has no i18n table of its own;
-- scripts/dev/check_i18n.sh checks them with the rest.
local STRINGS = {
    ["Zoom in on the board"] = { fr = "Agrandir le plateau", es = "Ampliar el tablero", de = "Spielfeld vergrößern" },
    ["Show the whole board"] = { fr = "Voir tout le plateau", es = "Ver todo el tablero", de = "Ganzes Spielfeld zeigen" },
    ["Drag the board to see the rest of it."] = { fr = "Faites glisser le plateau pour voir le reste.", es = "Arrastre el tablero para ver el resto.", de = "Spielfeld ziehen, um den Rest zu sehen." },
}
BoardZoom.STRINGS = STRINGS

local extended = false
local function tr()
    local _ = require("i18n")
    if not extended and type(_.extend) == "function" then
        extended = true
        _.extend(STRINGS)
    end
    return _
end

local function mmToPx(mm, dpi)
    dpi = dpi or (Device.screen and Device.screen.getDPI and Device.screen:getDPI()) or 160
    return mm * dpi / 25.4
end

-- The touch target in pixels on this screen (58 px on the Kobo Aura).
function BoardZoom.targetPx(dpi)
    return mmToPx(BoardZoom.TARGET_MM, dpi)
end

-- The magnification for a board whose cells are cell_px wide: nil when they
-- are already big enough, else what brings them to ZOOM_MM.
function BoardZoom.scaleFor(cell_px, dpi)
    if type(cell_px) ~= "number" or cell_px <= 0 or cell_px >= BoardZoom.targetPx(dpi) then
        return nil
    end
    local s = math.ceil(4 * mmToPx(BoardZoom.ZOOM_MM, dpi) / cell_px) / 4
    return math.min(BoardZoom.MAX_SCALE, math.max(BoardZoom.MIN_SCALE, s))
end

local function clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

-- ---------------------------------------------------------------------------
-- Attach
-- ---------------------------------------------------------------------------

-- Returns the zoom object (also screen.board_zoom), or nil when the board's
-- cells are big enough; screen.board_zoom is cleared then, so a layout rebuilt
-- for a smaller board loses the menu entry.
function BoardZoom.attach(screen, widget, opts)
    screen.board_zoom = nil
    local scale = BoardZoom.scaleFor(opts.cell, opts.dpi)
    if not scale then return nil end

    -- Kept on the screen, so a rebuilt layout (rotation, Display, new size)
    -- keeps the view where it was, as a share of the room to move in.
    local pos = screen._board_zoom_pos
    if not pos then
        pos = { fx = 0, fy = 0 }
        screen._board_zoom_pos = pos
    end
    local plugin = screen.plugin
    local on
    if opts.setting then
        on = opts.setting.get()
    else
        on = plugin and plugin.getSetting and plugin:getSetting(BoardZoom.SETTING, false)
    end

    local self = setmetatable({
        screen = screen,
        widget = widget,
        build  = opts.build,
        share  = opts.share,
        locate = opts.locate,
        frozen = opts.frozen,
        scale  = scale,
        cell   = opts.cell,
        pos    = pos,
        on     = on and true or false,
        setting = opts.setting,
    }, BoardZoom)

    local own_paint, own_gesture = widget.paintTo, widget.onGesture
    widget.paintTo = function(w, bb, x, y)
        if self.on then return self:paintTo(bb, x, y) end
        return own_paint(w, bb, x, y)
    end
    widget.onGesture = function(w, ev)
        if self.on then return self:onGesture(ev) end
        return own_gesture(w, ev)
    end

    screen.board_zoom = self
    return self
end

local function sizeOf(w)
    local d = w.dimen or (w.getSize and w:getSize())
    return d.w, d.h
end

-- A frozen strip is kept while the strips on its axis take at most half the
-- view; the first side's strip wins (left over right, top over bottom).
local function keep(a, b, v)
    a, b = math.floor(tonumber(a) or 0), math.floor(tonumber(b) or 0)
    if a < 0 or a > v / 2 then a = 0 end
    if b < 0 or a + b > v / 2 then b = 0 end
    return a, b
end

-- The magnified copy of the widget, built the first time it is needed, and
-- the strips it keeps in view (clamped to half the view, or dropped).
function BoardZoom:big()
    local big = self._big
    if not big then
        big = self.build(self.scale)
        self._big = big
        -- The copy is never on screen: what it refreshes itself (a widget
        -- whose own tap handler calls refresh()) is the view.
        big.refresh = function() self:refresh() end
        local fl, ft, fr, fb
        if self.frozen then fl, ft, fr, fb = self.frozen(big) end
        local vw, vh = sizeOf(self.widget)
        self.fl, self.fr = keep(fl, fr, vw)
        self.ft, self.fb = keep(ft, fb, vh)
        -- With strips kept in view the view moves by whole cells (snap()).
        self.snapping = self.locate ~= nil and (self.fl + self.ft + self.fr + self.fb) > 0
    end
    return big
end

-- The offset (along x, or y when `vertical`) that puts the edge of cell k
-- (0 = the first) at the start of the moving part of the view.
function BoardZoom:cellEdge(k, vertical)
    local big = self:big()
    if vertical then
        local _x, y = self.locate(big, k + 1, 1)
        return y - self.ft
    end
    local x = self.locate(big, 1, k + 1)
    return x - self.fl
end

-- The cell edge nearest to `o` (nearest at or after it when `up`).
function BoardZoom:snap(o, vertical, up)
    local big = self:big()
    local x0, y0, w, h = self.locate(big, 1, 1)
    local first = vertical and (y0 - self.ft) or (x0 - self.fl)
    local pitch = vertical and h or w
    if not (pitch and pitch > 0) then return o end
    local k = (o - first) / pitch
    k = up and math.ceil(k) or math.floor(k + 0.5)
    local e = self:cellEdge(k, vertical)
    -- The pitch is rounded: step to the next edge when this one falls short.
    if up and e < o then e = self:cellEdge(k + 1, vertical) end
    return e
end

-- The view's size (the board widget's own) and the room it has to move in.
-- Moving by whole cells with a strip frozen at the start of an axis (left,
-- top), the room ends on a cell edge too, so that the last stop does not cut
-- a cell against that strip: it may go a little past the board's end (blank
-- there). Without one, the last stop is the board's end itself.
function BoardZoom:extent()
    local vw, vh = sizeOf(self.widget)
    local bw, bh = sizeOf(self:big())
    local mx, my = math.max(0, bw - vw), math.max(0, bh - vh)
    if self.snapping then
        if mx > 0 and self.fl > 0 then mx = math.max(mx, math.floor(self:snap(mx, false, true) + 0.5)) end
        if my > 0 and self.ft > 0 then my = math.max(my, math.floor(self:snap(my, true, true) + 0.5)) end
    end
    return vw, vh, mx, my
end

-- Offsets of the view inside the magnified board, in its pixels.
function BoardZoom:offsets()
    local mx, my = select(3, self:extent())
    return math.floor(self.pos.fx * mx + 0.5), math.floor(self.pos.fy * my + 0.5), mx, my
end

-- Returns true when the view moved.
function BoardZoom:setOffsets(ox, oy)
    local mx, my = select(3, self:extent())
    local old_x, old_y = self:offsets()
    if self.snapping then
        ox, oy = self:snap(ox, false), self:snap(oy, true)
    end
    ox, oy = clamp(math.floor(ox + 0.5), 0, mx), clamp(math.floor(oy + 0.5), 0, my)
    self.pos.fx = mx > 0 and ox / mx or 0
    self.pos.fy = my > 0 and oy / my or 0
    return ox ~= old_x or oy ~= old_y
end

-- A point of the view (relative to its top-left corner) in the magnified
-- copy's own coordinates (its top-left corner at 0, 0). Frozen strips do
-- not move: a right or bottom strip shows the copy's own right or bottom end.
function BoardZoom:viewToBig(vx, vy)
    local ox, oy = self:offsets()
    local vw, vh = sizeOf(self.widget)
    local bw, bh = sizeOf(self:big())
    local x = (vx < self.fl and vx) or (self.fr > 0 and vx >= vw - self.fr and vx - vw + bw) or vx + ox
    local y = (vy < self.ft and vy) or (self.fb > 0 and vy >= vh - self.fb and vy - vh + bh) or vy + oy
    return x, y
end

-- ---------------------------------------------------------------------------
-- Paint
-- ---------------------------------------------------------------------------

-- paintCircle sets its pixels one by one, each clipped: skip the circles the
-- buffer cannot show. Everything else is forwarded to the real buffer.
local function clippedTarget(tmp, vw, vh)
    local proxy = {}
    setmetatable(proxy, { __index = function(t, k)
        -- A cdata raises on a field it does not have: answer nil instead.
        local ok, v = pcall(function() return tmp[k] end)
        if not ok then return nil end
        if type(v) ~= "function" then return v end
        local f = function(s, ...)
            if s == t then return v(tmp, ...) end
            return v(s, ...)
        end
        rawset(t, k, f)
        return f
    end })
    proxy.paintCircle = function(_, cx, cy, r, ...)
        if cx + r < 0 or cy + r < 0 or cx - r >= vw or cy - r >= vh then return end
        return tmp:paintCircle(cx, cy, r, ...)
    end
    return proxy
end

-- One axis of a view with frozen strips: { view position, length, position
-- in the magnified copy } of the start strip, the moving part and the end
-- strip (v: the view's length, b: the copy's, f0/f1: the strips, o: the
-- offset). The moving part never shows the copy's end strip (the room may
-- run past it when the view moves by whole cells).
local function bands(v, b, f0, f1, o)
    local mid = v - f0 - f1
    if f1 > 0 then mid = math.max(0, math.min(mid, b - f1 - f0 - o)) end
    return {
        { 0,      f0,  0 },
        { f0,     mid, f0 + o },
        { v - f1, f1,  b - f1 },
    }
end

-- Paints the part of `big` at (bx, by) of its own coordinates into the
-- rectangle (x, y, w, h) of tmp, through a buffer of its own (a
-- blitbuffer viewport does not clip its fills to itself).
local function paintPart(big, tmp, x, y, w, h, bx, by)
    if w <= 0 or h <= 0 then return end
    local part = Blitbuffer.new(w, h, tmp:getType())
    part:fill(Blitbuffer.COLOR_WHITE)
    big:paintTo(clippedTarget(part, w, h), -bx, -by)
    tmp:blitFrom(part, x, y, 0, 0, w, h)
    part:free()
end

function BoardZoom:paintTo(bb, x, y)
    local w = self.widget
    local vw, vh = sizeOf(w)
    -- The widget is where its own paintTo would have put it: refresh() and
    -- the gesture ranges read this.
    w.paint_rect = Geom:new{ x = x, y = y, w = vw, h = vh }
    if w.dimen then w.dimen.x, w.dimen.y = x, y end

    local big = self:big()
    if self.share then
        for _i, k in ipairs(self.share) do big[k] = w[k] end
    end
    local ox, oy, mx, my = self:offsets()
    local fl, ft, fr, fb = self.fl, self.ft, self.fr, self.fb

    local tmp = Blitbuffer.new(vw, vh, bb:getType())
    tmp:fill(Blitbuffer.COLOR_WHITE)
    if fl == 0 and ft == 0 and fr == 0 and fb == 0 then
        big:paintTo(clippedTarget(tmp, vw, vh), -ox, -oy)
    else
        -- Up to 3 × 3 parts: the frozen strips, their corners, the board.
        local bw, bh = sizeOf(big)
        local cols = bands(vw, bw, fl, fr, ox)
        local rows = bands(vh, bh, ft, fb, oy)
        for _i, row in ipairs(rows) do
            for _j, col in ipairs(cols) do
                paintPart(big, tmp, col[1], row[1], col[2], row[2], col[3], row[3])
            end
        end
    end
    -- Past the board's end (the room of a view moving by whole cells) the
    -- dashes stop with the board.
    local bw, bh = sizeOf(big)
    self:paintEdges(tmp, vw, vh, ox > 0, ox < mx, oy > 0, oy < my, math.min(vw, bw - ox), math.min(vh, bh - oy))
    bb:blitFrom(tmp, x, y, 0, 0, vw, vh)
    tmp:free()
end

-- Grey dashes along each side of the view where the board goes on (inside
-- the frozen strips). Real edges keep the board's own border, so the two
-- never look alike. end_w, end_h: where the board ends in the view, when
-- the view runs past it (by default the view's own size).
function BoardZoom:paintEdges(bb, vw, vh, left, right, top, bottom, end_w, end_h)
    local t    = math.max(3, math.floor(math.min(vw, vh) / 150))
    local dash = 3 * t
    local gap  = 2 * t
    local c    = Blitbuffer.COLOR_DARK_GRAY
    local fl, ft = self.fl or 0, self.ft or 0
    local xe = (end_w or vw) - (self.fr or 0)
    local ye = (end_h or vh) - (self.fb or 0)
    local function hline(y0)
        for x0 = fl, xe - 1, dash + gap do bb:paintRect(x0, y0, math.min(dash, xe - x0), t, c) end
    end
    local function vline(x0)
        for y0 = ft, ye - 1, dash + gap do bb:paintRect(x0, y0, t, math.min(dash, ye - y0), c) end
    end
    if top    then hline(ft) end
    if bottom then hline(ye - t) end
    if left   then vline(fl) end
    if right  then vline(xe - t) end
end

-- ---------------------------------------------------------------------------
-- Gestures
-- ---------------------------------------------------------------------------

local function inside(r, p)
    return r and p and p.x >= r.x and p.y >= r.y and p.x < r.x + r.w and p.y < r.y + r.h
end

-- Repaints the screen, refreshing the board's rectangle only (a board widget
-- is not a window: marking it dirty alone would show nothing).
function BoardZoom:refresh()
    local r = self.widget.paint_rect or self.widget.dimen
    local g = Geom:new{ x = r.x or 0, y = r.y or 0, w = r.w, h = r.h }
    UIManager:setDirty(self.screen, function() return "ui", g end)
end

-- Moves the board with the finger: a drag of dx to the right shows what was
-- to the left. Returns true when the view moved.
--
-- Moving by whole cells (frozen strips), a drag shorter than half a cell
-- does not move the view: what it did not use is kept, per axis, and added
-- to the next drag, so several short drags add up. It is dropped when the
-- view moves on that axis, past the board's end (a drag against the edge),
-- and by any other gesture (tap, hold...), the zoom toggled or reveal().
function BoardZoom:panBy(dx, dy)
    local carry = self._carry
    if carry then dx, dy = dx + carry[1], dy + carry[2] end
    local ox, oy, mx, my = self:offsets()
    local moved = self:setOffsets(ox - dx, oy - dy)
    local nx, ny = self:offsets()
    local cx = nx == ox and ox - clamp(ox - dx, 0, mx) or 0
    local cy = ny == oy and oy - clamp(oy - dy, 0, my) or 0
    self._carry = (cx ~= 0 or cy ~= 0) and { cx, cy } or nil
    if moved then self:refresh() end
    return moved
end

function BoardZoom:onGesture(ev)
    local r = self.widget.paint_rect
    if not (ev and ev.pos and r) then return false end
    local g = ev.ges
    if g == "swipe" then
        -- pos is where the finger went down, end_pos where it left.
        if not inside(r, ev.pos) then return false end
        local e = ev.end_pos or ev.pos
        self:panBy(e.x - ev.pos.x, e.y - ev.pos.y)
        return true
    elseif g == "pan" then
        if not self._pan_from then
            if not inside(r, ev.start_pos or ev.pos) then return false end
            self._pan_from = ev.start_pos or ev.pos
        end
        return true
    elseif g == "pan_release" then
        local from = self._pan_from
        self._pan_from = nil
        if not from then return false end
        self:panBy(ev.pos.x - from.x, ev.pos.y - from.y)
        return true
    end
    -- Any other gesture ends a series of short drags.
    self._carry = nil
    if not inside(r, ev.pos) then return false end
    -- Everything else (tap, hold, hold_release...) goes to the magnified
    -- copy, placed at 0, 0 and given the point in its own coordinates.
    local big = self:big()
    local t = {}
    for k, v in pairs(ev) do t[k] = v end
    local function map(p)
        if not p then return nil end
        local bx, by = self:viewToBig(p.x - r.x, p.y - r.y)
        return Geom:new{ x = bx, y = by, w = 0, h = 0 }
    end
    t.pos, t.start_pos, t.end_pos = map(ev.pos), map(ev.start_pos), map(ev.end_pos)
    local bw, bh = sizeOf(big)
    big.paint_rect = Geom:new{ x = 0, y = 0, w = bw, h = bh }
    big:handleEvent(Event:new("Gesture", t))
    -- A tap on the board never falls through to what lies under it.
    return true
end

-- ---------------------------------------------------------------------------
-- Toggle, menu, hint
-- ---------------------------------------------------------------------------

function BoardZoom:setOn(on)
    on = on and true or false
    if on == self.on then return end
    self.on = on
    self._pan_from = nil
    self._carry = nil
    local plugin = self.screen.plugin
    if self.setting then
        self.setting.set(on)
    elseif plugin and plugin.saveSetting then
        plugin:saveSetting(BoardZoom.SETTING, on)
    end
    -- Either way the screen repaints the board's rectangle; zoomed out, the
    -- widget's own paintTo places itself again.
    self:refresh()
    if on and not self.screen._board_zoom_told and self.screen.showMessage then
        self.screen._board_zoom_told = true
        self.screen:showMessage(tr()("Drag the board to see the rest of it."), 3)
    end
end

function BoardZoom:toggle()
    self:setOn(not self.on)
end

-- The title-bar menu entry (ScreenBase:withZoomItem).
function BoardZoom:menuItem()
    local _ = tr()
    return {
        text     = self.on and _("Show the whole board") or _("Zoom in on the board"),
        callback = function() self:toggle() end,
    }
end

-- Moves the view so the cell (r, c) shows, centred, when it is not in view
-- already (a hint pointing at it). Its place in the magnified copy comes from
-- opts.locate(big, r, c) -> x, y, w, h, else from HexWidgetBase's
-- cellCenter or GridWidgetBase's getCellRect. A board whose cells have a
-- single index (Havannah, Y) passes it alone: reveal(i), locate(big, i).
-- Does not repaint: the caller does. Returns true when the view moved.
function BoardZoom:reveal(r, c)
    if not self.on or not r or (not c and not self.locate) then return false end
    local big = self:big()
    local x, y, w, h
    if self.locate then
        x, y, w, h = self.locate(big, r, c)
    elseif big.cellCenter and big.layout and big.layout.hw then
        local cx, cy = big:cellCenter(r, c)
        local s = 2 * big.layout.hw
        x, y, w, h = cx - s / 2, cy - s / 2, s, s
    elseif big.getCellRect then
        local ok, rect = pcall(big.getCellRect, big, r, c)
        local pr = big.paint_rect or { x = 0, y = 0 }
        if ok and rect then x, y, w, h = rect.x - pr.x, rect.y - pr.y, rect.w, rect.h end
    end
    if not x then return false end
    local vw, vh = self:extent()
    local ox, oy = self:offsets()
    local fl, ft = self.fl, self.ft
    local xe, ye = vw - self.fr, vh - self.fb
    -- The cell's place in the view, frozen strips aside.
    local sx, sy = x - ox, y - oy
    if sx >= fl and sy >= ft and sx + w <= xe and sy + h <= ye then return false end
    self._carry = nil
    return self:setOffsets(x + w / 2 - (fl + xe) / 2, y + h / 2 - (ft + ye) / 2)
end

return BoardZoom
