-- hex_grid.lua — geometry and drawing of a rows×cols board of pointy-top
-- hexagons in offset rows (even rows shifted half a cell right), the layout
-- grid_topology.lua's "hex" kind describes.
--
-- Pure arithmetic apart from the drawing helpers, which only call
-- bb:paintRect, so a spec can paint into a stand-in buffer.
--
--   local HexGrid = require("hex_grid")
--   local L = HexGrid.layout(rows, cols, max_w, max_h)   -- fits the box
--   local cx, cy = HexGrid.center(L, r, c)               -- widget-local px
--   local r, c = HexGrid.cellAt(L, x, y)                 -- or nil
--   HexGrid.paintCell(bb, x + cx, y + cy, L.s, fill, line, lw)
--
-- Layout fields: s (circumradius), hw (half width = s·√3/2), w, h (size of
-- the whole board in pixels), ox, oy (top-left of the first hexagon's
-- bounding box), rows, cols, shifted (true when an even row exists, so the
-- board is half a cell wider).

local HexGrid = {}

local SQRT3 = math.sqrt(3)
HexGrid.SQRT3 = SQRT3

-- Largest hexagons that fit rows×cols in max_w × max_h, with `margin` pixels
-- all round (default 1, so the outline is not clipped).
function HexGrid.layout(rows, cols, max_w, max_h, margin)
    margin = margin or 1
    local shifted = rows >= 2
    -- Width: cols hexagons (2·hw each) plus half a hexagon for shifted rows.
    -- Height: first hexagon 2s, then 1.5s per further row.
    local wu = SQRT3 * (cols + (shifted and 0.5 or 0))   -- in units of s
    local hu = 2 + 1.5 * (rows - 1)
    local s = math.min((max_w - 2 * margin) / wu, (max_h - 2 * margin) / hu)
    s = math.max(4, math.floor(s))
    local hw = s * SQRT3 / 2
    return {
        rows = rows, cols = cols, s = s, hw = hw, shifted = shifted,
        ox = margin, oy = margin,
        w = math.ceil(wu * s) + 2 * margin,
        h = math.ceil(hu * s) + 2 * margin,
    }
end

-- Centre of cell (r, c), relative to the board's top-left corner.
function HexGrid.center(L, r, c)
    local shift = (r % 2 == 0) and L.hw or 0
    return L.ox + L.hw + (c - 1) * 2 * L.hw + shift,
           L.oy + L.s + (r - 1) * 1.5 * L.s
end

-- Whether point (x, y) lies inside the hexagon of circumradius s centred at
-- (cx, cy).
local function inside(x, y, cx, cy, s)
    local dx, dy = math.abs(x - cx), math.abs(y - cy)
    local hw = s * SQRT3 / 2
    if dx > hw or dy > s then return false end
    -- Upper slanted edge: from (0, s) to (hw, s/2).
    return dy <= s - dx / SQRT3 + 1e-9
end
HexGrid.inside = inside

-- The cell under (x, y), board-relative, or nil when the point is outside
-- every hexagon. `has(r, c)` optionally rules out missing cells.
function HexGrid.cellAt(L, x, y, has)
    local r0 = math.floor((y - L.oy) / (1.5 * L.s)) + 1
    for r = r0 - 1, r0 + 1 do
        if r >= 1 and r <= L.rows then
            local shift = (r % 2 == 0) and L.hw or 0
            local c0 = math.floor((x - L.ox - shift) / (2 * L.hw)) + 1
            for c = c0 - 1, c0 + 1 do
                if c >= 1 and c <= L.cols and (not has or has(r, c)) then
                    local cx, cy = HexGrid.center(L, r, c)
                    if inside(x, y, cx, cy, L.s) then return r, c end
                end
            end
        end
    end
    return nil
end

-- Corner k (1..6) of a hexagon, clockwise from the top: the corner between
-- directions NW and NE is 1, between NE and E is 2, and so on. The edge
-- facing direction d (grid_topology hex numbering: 1 E, 2 SE, 3 SW, 4 W,
-- 5 NW, 6 NE) runs from corner EDGE[d][1] to EDGE[d][2].
local CORNER = {
    { 0, -1 }, { 1, -0.5 }, { 1, 0.5 }, { 0, 1 }, { -1, 0.5 }, { -1, -0.5 },
}
HexGrid.EDGE = { { 2, 3 }, { 3, 4 }, { 4, 5 }, { 5, 6 }, { 6, 1 }, { 1, 2 } }

function HexGrid.corner(cx, cy, s, k)
    local d = CORNER[k]
    return cx + d[1] * s * SQRT3 / 2, cy + d[2] * s
end

-- Flat list { x1, y1, ..., x6, y6 } of a hexagon's corners.
function HexGrid.points(cx, cy, s)
    local pts = {}
    for k = 1, 6 do
        local x, y = HexGrid.corner(cx, cy, s, k)
        pts[#pts + 1] = x
        pts[#pts + 1] = y
    end
    return pts
end

-- Unit vector from a hexagon's centre towards its neighbour in direction d.
local DIR_ANGLE = { 0, 60, 120, 180, 240, 300 }   -- degrees, y pointing down
function HexGrid.direction(d)
    local a = math.rad(DIR_ANGLE[d])
    return math.cos(a), math.sin(a)
end

-- ---------------------------------------------------------------------------
-- Drawing: everything is scanline fills through bb:paintRect, since the
-- blitbuffer has no polygon primitive.
-- ---------------------------------------------------------------------------

-- Even-odd scanline fill of a polygon (may be concave).
function HexGrid.fillPolygon(bb, pts, color)
    local npts = #pts / 2
    local ymin, ymax = math.huge, -math.huge
    for k = 2, #pts, 2 do
        if pts[k] < ymin then ymin = pts[k] end
        if pts[k] > ymax then ymax = pts[k] end
    end
    local xs = {}
    for y = math.floor(ymin), math.ceil(ymax) - 1 do
        local sy = y + 0.5
        local cnt = 0
        for k = 1, npts do
            local x1, y1 = pts[2 * k - 1], pts[2 * k]
            local j = (k % npts) + 1
            local x2, y2 = pts[2 * j - 1], pts[2 * j]
            if (y1 <= sy and y2 > sy) or (y2 <= sy and y1 > sy) then
                cnt = cnt + 1
                xs[cnt] = x1 + (sy - y1) * (x2 - x1) / (y2 - y1)
            end
        end
        if cnt >= 2 then
            for k = cnt + 1, #xs do xs[k] = nil end
            table.sort(xs)
            for k = 1, cnt - 1, 2 do
                local xa = math.floor(xs[k] + 0.5)
                local xb = math.floor(xs[k + 1] + 0.5)
                if xb > xa then bb:paintRect(xa, y, xb - xa, 1, color) end
            end
        end
    end
end

-- One cell: an outline `lw` pixels thick (measured across the edge) in
-- `line`, filled with `fill`. Neighbouring cells share their edges, so the
-- grid line between two cells is lw thick, not 2·lw: the outline is drawn
-- as half inside each cell.
function HexGrid.paintCell(bb, cx, cy, s, fill, line, lw)
    lw = lw or 1
    local half = lw / 2
    HexGrid.fillPolygon(bb, HexGrid.points(cx, cy, s + half / 0.866), line)
    HexGrid.fillPolygon(bb, HexGrid.points(cx, cy, s - half / 0.866), fill)
end

-- A thick straight segment from (x1, y1) to (x2, y2), as a filled quad.
function HexGrid.paintSegment(bb, x1, y1, x2, y2, width, color)
    local dx, dy = x2 - x1, y2 - y1
    local len = math.sqrt(dx * dx + dy * dy)
    if len < 1e-6 then return end
    local nx, ny = -dy / len * width / 2, dx / len * width / 2
    HexGrid.fillPolygon(bb, { x1 + nx, y1 + ny, x2 + nx, y2 + ny,
                              x2 - nx, y2 - ny, x1 - nx, y1 - ny }, color)
end

-- The edge of hexagon (cx, cy, s) facing direction d, drawn `width` thick,
-- e.g. a region border or a wall.
function HexGrid.paintEdge(bb, cx, cy, s, d, width, color)
    local e = HexGrid.EDGE[d]
    local x1, y1 = HexGrid.corner(cx, cy, s, e[1])
    local x2, y2 = HexGrid.corner(cx, cy, s, e[2])
    -- Extend a little past the corners so neighbouring edges join cleanly.
    local ex, ey = (x2 - x1) * 0.08, (y2 - y1) * 0.08
    HexGrid.paintSegment(bb, x1 - ex, y1 - ey, x2 + ex, y2 + ey, width, color)
end

return HexGrid
