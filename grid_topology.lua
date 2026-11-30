-- grid_topology.lua — which cell touches which, for square and hexagonal
-- grids, with optional wrapped edges and missing cells.
--
-- Pure logic, no KOReader dependency: generators and solvers ask a topology
-- for neighbours instead of hard-coding "the 4 (or 8) cells around".
--
--   local Topology = require("grid_topology")
--   local t = Topology.new{ kind = "hex", rows = 7, cols = 7, wrap = false }
--   for _, nb in ipairs(t:neighbours(r, c)) do ... nb.r, nb.c, nb.dir ... end
--
-- Kinds:
--   "square"  4 directions: 1 N, 2 E, 3 S, 4 W
--   "king"    8 directions: 1 N, 2 NE, 3 E, 4 SE, 5 S, 6 SW, 7 W, 8 NW
--   "hex"     6 directions of pointy-top hexagons in offset rows:
--             1 E, 2 SE, 3 SW, 4 W, 5 NW, 6 NE
--             Even rows (2, 4, ...) sit half a cell to the right of odd rows.
--             A wrapped hex grid needs an even number of rows, or the row
--             shift would not line up across the seam: new() rejects it.
--
-- Options:
--   wrap = true   the right edge touches the left one, the bottom the top.
--   mask = { [index] = true, ... }  the cells that exist (index = (r-1)*cols+c);
--                 nil means every cell of the rows×cols rectangle. A missing
--                 cell is never a neighbour and never listed by cells().
--
-- Directions are numbered clockwise so that opposite(d) is d + n/2.

local Topology = {}
Topology.__index = Topology

local DELTAS = {
    square = { { -1, 0 }, { 0, 1 }, { 1, 0 }, { 0, -1 } },
    king   = { { -1, 0 }, { -1, 1 }, { 0, 1 }, { 1, 1 },
               { 1, 0 }, { 1, -1 }, { 0, -1 }, { -1, -1 } },
}

-- Hex offsets: [shifted row?][dir] = { dr, dc }. A shifted (even) row's
-- upper and lower neighbours are its own column and the one to the right;
-- an unshifted (odd) row's, the one to the left and its own.
local HEX = {
    [false] = { { 0, 1 }, { 1, 0 }, { 1, -1 }, { 0, -1 }, { -1, -1 }, { -1, 0 } },
    [true]  = { { 0, 1 }, { 1, 1 }, { 1, 0 }, { 0, -1 }, { -1, 0 }, { -1, 1 } },
}

Topology.KINDS = { "square", "king", "hex" }

function Topology.new(opts)
    local kind = opts.kind or "square"
    assert(kind == "square" or kind == "king" or kind == "hex", "unknown grid kind " .. tostring(kind))
    local rows, cols = opts.rows, opts.cols or opts.rows
    assert(rows and rows >= 1 and cols and cols >= 1, "rows and cols must be positive")
    if kind == "hex" and opts.wrap and rows % 2 == 1 then
        error("a wrapped hex grid needs an even number of rows")
    end
    local self = setmetatable({
        kind = kind, rows = rows, cols = cols,
        wrap = opts.wrap and true or false,
        mask = opts.mask,
        ndirs = kind == "square" and 4 or kind == "king" and 8 or 6,
    }, Topology)
    return self
end

function Topology:index(r, c)
    return (r - 1) * self.cols + c
end

function Topology:coords(i)
    return math.floor((i - 1) / self.cols) + 1, (i - 1) % self.cols + 1
end

-- Whether (r, c) is a cell of this grid (inside the rectangle and not masked out).
function Topology:has(r, c)
    if r < 1 or r > self.rows or c < 1 or c > self.cols then return false end
    return self.mask == nil or self.mask[(r - 1) * self.cols + c] == true
end

function Topology:opposite(d)
    local h = self.ndirs / 2
    return d > h and d - h or d + h
end

-- The cell one step from (r, c) in direction d, or nil. With wrap, a step
-- off one edge comes back on the opposite one.
function Topology:step(r, c, d)
    local delta
    if self.kind == "hex" then
        delta = HEX[r % 2 == 0][d]
    else
        delta = DELTAS[self.kind][d]
    end
    if not delta then return nil end
    local nr, nc = r + delta[1], c + delta[2]
    if self.wrap then
        nr = (nr - 1) % self.rows + 1
        nc = (nc - 1) % self.cols + 1
        if nr == r and nc == c then return nil end
    end
    if not self:has(nr, nc) then return nil end
    return nr, nc
end

-- List of { r =, c =, dir = } for each existing neighbour of (r, c), in
-- direction order. On a tiny wrapped grid two directions may reach the same
-- cell; it is listed once, under its first direction.
function Topology:neighbours(r, c)
    local out, seen = {}, {}
    for d = 1, self.ndirs do
        local nr, nc = self:step(r, c, d)
        if nr then
            local k = (nr - 1) * self.cols + nc
            if not seen[k] then
                seen[k] = true
                out[#out + 1] = { r = nr, c = nc, dir = d }
            end
        end
    end
    return out
end

-- Every existing cell, row by row: list of { r =, c = }.
function Topology:cells()
    local out = {}
    for r = 1, self.rows do
        for c = 1, self.cols do
            if self:has(r, c) then out[#out + 1] = { r = r, c = c } end
        end
    end
    return out
end

function Topology:count()
    local n = 0
    for r = 1, self.rows do
        for c = 1, self.cols do
            if self:has(r, c) then n = n + 1 end
        end
    end
    return n
end

-- ---------------------------------------------------------------------------
-- Board shapes: a mask builder for "plateaux à forme". Each returns a mask
-- table usable as opts.mask, or nil for the full rectangle.
-- ---------------------------------------------------------------------------

-- Distance in steps between two cells of a hex grid (offset rows as above).
function Topology.hexDistance(r1, c1, r2, c2)
    local function cube(r, c)
        local row0, col0 = r - 1, c - 1
        local x = col0 - (row0 - row0 % 2) / 2
        return x, row0
    end
    local x1, z1 = cube(r1, c1)
    local x2, z2 = cube(r2, c2)
    local dx, dz = x1 - x2, z1 - z2
    return math.max(math.abs(dx), math.abs(dz), math.abs(dx + dz))
end

-- "hexagon" is meant for hex grids: the cells within reach of the middle
-- cell, on an odd number of rows.
Topology.SHAPES = { "rectangle", "cross", "ring", "diamond", "hexagon" }

function Topology.shapeMask(shape, rows, cols)
    if shape == nil or shape == "rectangle" then return nil end
    local mask = {}
    local mr, mc = (rows + 1) / 2, (cols + 1) / 2
    if shape == "hexagon" then
        local cr, cc = math.floor(mr), math.floor(mc)
        local radius = math.min(cr - 1, cc - 1, rows - cr, cols - cc)
        for r = 1, rows do
            for c = 1, cols do
                if Topology.hexDistance(r, c, cr, cc) <= radius then
                    mask[(r - 1) * cols + c] = true
                end
            end
        end
        return mask
    end
    for r = 1, rows do
        for c = 1, cols do
            local keep
            if shape == "cross" then
                -- Arms one third of the side wide; corners cut off.
                local tr, tc = math.floor(rows / 3), math.floor(cols / 3)
                keep = not ((r <= tr or r > rows - tr) and (c <= tc or c > cols - tc))
            elseif shape == "ring" then
                -- A hole of about a third of the side in the middle.
                local hr, hc = math.max(1, math.floor(rows / 3)), math.max(1, math.floor(cols / 3))
                -- Same parity as the side, so the hole sits in the middle.
                if (rows - hr) % 2 == 1 then hr = hr + 1 end
                if (cols - hc) % 2 == 1 then hc = hc + 1 end
                local r0, c0 = math.floor((rows - hr) / 2) + 1, math.floor((cols - hc) / 2) + 1
                keep = not (r >= r0 and r < r0 + hr and c >= c0 and c < c0 + hc)
            elseif shape == "diamond" then
                keep = math.abs(r - mr) / mr + math.abs(c - mc) / mc <= 1.0 + 1e-9
            else
                error("unknown shape " .. tostring(shape))
            end
            if keep then mask[(r - 1) * cols + c] = true end
        end
    end
    return mask
end

return Topology
