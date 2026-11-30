-- Spec for grid_topology.lua and hex_grid.lua. Self-contained: only requires
-- files from this directory.
local DIR = debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])") or "./"
package.path = DIR .. "?.lua;" .. package.path

local Topology = require("grid_topology")
local HexGrid  = require("hex_grid")

local function key(r, c) return r * 1000 + c end

-- Every neighbour relation goes both ways, and step(step(p, d), opposite(d))
-- comes back to p.
local function checkSymmetry(t)
    for _, p in ipairs(t:cells()) do
        local nbs = t:neighbours(p.r, p.c)
        for _, nb in ipairs(nbs) do
            assert.is_true(t:has(nb.r, nb.c))
            local back = {}
            for _, b in ipairs(t:neighbours(nb.r, nb.c)) do back[key(b.r, b.c)] = true end
            assert.is_true(back[key(p.r, p.c)],
                ("%s %dx%d: (%d,%d) -> (%d,%d) not mutual"):format(t.kind, t.rows, t.cols, p.r, p.c, nb.r, nb.c))
            local br, bc = t:step(nb.r, nb.c, t:opposite(nb.dir))
            if not (t.wrap and (t.rows <= 2 or t.cols <= 2)) then
                assert.are.same({ p.r, p.c }, { br, bc })
            end
        end
    end
end

describe("grid_topology", function()

    it("gives the classic neighbour counts in the middle and on the edges", function()
        local sq = Topology.new{ kind = "square", rows = 5, cols = 5 }
        assert.are.equal(4, #sq:neighbours(3, 3))
        assert.are.equal(2, #sq:neighbours(1, 1))
        local k = Topology.new{ kind = "king", rows = 5, cols = 5 }
        assert.are.equal(8, #k:neighbours(3, 3))
        assert.are.equal(3, #k:neighbours(5, 5))
        local h = Topology.new{ kind = "hex", rows = 5, cols = 5 }
        assert.are.equal(6, #h:neighbours(3, 3))
        assert.are.equal(6, #h:neighbours(2, 3))
        -- (1,1): odd row, unshifted: E and SE only.
        assert.are.equal(2, #h:neighbours(1, 1))
        -- (2,5): shifted row at the right edge: W, NW, SW.
        assert.are.equal(3, #h:neighbours(2, 5))
    end)

    it("is symmetric for every kind, with and without wrap and masks", function()
        for _, kind in ipairs(Topology.KINDS) do
            for _, wrap in ipairs({ false, true }) do
                for _, size in ipairs({ { 4, 4 }, { 6, 5 }, { 8, 7 } }) do
                    checkSymmetry(Topology.new{ kind = kind, rows = size[1], cols = size[2], wrap = wrap })
                end
            end
            for _, shape in ipairs(Topology.SHAPES) do
                local mask = Topology.shapeMask(shape, 7, 7)
                checkSymmetry(Topology.new{ kind = kind, rows = 7, cols = 7, mask = mask })
            end
        end
    end)

    it("wraps: every cell has the full neighbourhood", function()
        for _, kind in ipairs(Topology.KINDS) do
            local t = Topology.new{ kind = kind, rows = 6, cols = 6, wrap = true }
            for _, p in ipairs(t:cells()) do
                assert.are.equal(t.ndirs, #t:neighbours(p.r, p.c))
            end
        end
    end)

    it("refuses a wrapped hex grid with an odd number of rows", function()
        assert.has_error(function() Topology.new{ kind = "hex", rows = 5, cols = 6, wrap = true } end)
    end)

    it("index and coords are inverse", function()
        local t = Topology.new{ kind = "hex", rows = 4, cols = 7 }
        for _, p in ipairs(t:cells()) do
            local r, c = t:coords(t:index(p.r, p.c))
            assert.are.same({ p.r, p.c }, { r, c })
        end
    end)

    it("masked cells are neither listed nor neighbours", function()
        local mask = Topology.shapeMask("ring", 9, 9)
        local t = Topology.new{ kind = "square", rows = 9, cols = 9, mask = mask }
        assert.is_false(t:has(5, 5))
        assert.are.equal(81 - 9, t:count())
        for _, nb in ipairs(t:neighbours(4, 5)) do
            assert.is_false(nb.r == 5 and nb.c == 5)
        end
    end)

    it("shapes keep a connected board of a sensible size", function()
        for _, shape in ipairs(Topology.SHAPES) do
            for _, n in ipairs({ 5, 7, 9 }) do
                local kind = shape == "hexagon" and "hex" or "square"
                local t = Topology.new{ kind = kind, rows = n, cols = n,
                                        mask = Topology.shapeMask(shape, n, n) }
                local cells = t:cells()
                assert.is_true(#cells >= n * n * 0.45, shape .. " " .. n .. " too small: " .. #cells)
                -- Connected: a flood fill reaches every cell.
                local seen, stack, reached = { [key(cells[1].r, cells[1].c)] = true }, { cells[1] }, 1
                while #stack > 0 do
                    local p = table.remove(stack)
                    for _, nb in ipairs(t:neighbours(p.r, p.c)) do
                        if not seen[key(nb.r, nb.c)] then
                            seen[key(nb.r, nb.c)] = true
                            reached = reached + 1
                            stack[#stack + 1] = nb
                        end
                    end
                end
                assert.are.equal(#cells, reached, shape .. " " .. n .. " is not connected")
            end
        end
    end)

    it("a hexagon shape of radius R has 3R(R+1)+1 cells", function()
        for _, n in ipairs({ 5, 7, 9 }) do
            local R = (n - 1) / 2
            local t = Topology.new{ kind = "hex", rows = n, cols = n, mask = Topology.shapeMask("hexagon", n, n) }
            assert.are.equal(3 * R * (R + 1) + 1, t:count())
        end
    end)

    it("hex distance is 1 exactly between neighbours", function()
        local t = Topology.new{ kind = "hex", rows = 6, cols = 6 }
        for _, p in ipairs(t:cells()) do
            for _, q in ipairs(t:cells()) do
                local adj = false
                for _, nb in ipairs(t:neighbours(p.r, p.c)) do
                    if nb.r == q.r and nb.c == q.c then adj = true end
                end
                assert.are.equal(adj, Topology.hexDistance(p.r, p.c, q.r, q.c) == 1)
            end
        end
    end)
end)

describe("hex_grid", function()

    it("fits the board in the box it was given", function()
        for _, sz in ipairs({ { 5, 5, 600, 600 }, { 9, 7, 700, 500 }, { 12, 12, 758, 760 } }) do
            local L = HexGrid.layout(sz[1], sz[2], sz[3], sz[4])
            assert.is_true(L.w <= sz[3] and L.h <= sz[4], ("%dx%d in %dx%d: %dx%d"):format(sz[1], sz[2], sz[3], sz[4], L.w, L.h))
            -- And not wastefully: one more pixel of radius would not fit.
            local wu = HexGrid.SQRT3 * (sz[2] + 0.5)
            local hu = 2 + 1.5 * (sz[1] - 1)
            assert.is_true((L.s + 1) * wu + 2 > sz[3] or (L.s + 1) * hu + 2 > sz[4])
        end
    end)

    it("neighbours in the topology are neighbours on screen, in their direction", function()
        local t = Topology.new{ kind = "hex", rows = 6, cols = 6 }
        local L = HexGrid.layout(6, 6, 600, 600)
        for _, p in ipairs(t:cells()) do
            local px, py = HexGrid.center(L, p.r, p.c)
            for _, nb in ipairs(t:neighbours(p.r, p.c)) do
                local nx, ny = HexGrid.center(L, nb.r, nb.c)
                local ux, uy = HexGrid.direction(nb.dir)
                assert.is_true(math.abs(nx - (px + ux * 2 * L.hw)) < 1e-6)
                assert.is_true(math.abs(ny - (py + uy * 2 * L.hw)) < 1e-6)
            end
        end
    end)

    it("finds the cell under a point, and nothing outside the board", function()
        local L = HexGrid.layout(7, 6, 500, 500)
        for r = 1, 7 do
            for c = 1, 6 do
                local cx, cy = HexGrid.center(L, r, c)
                assert.are.same({ r, c }, { HexGrid.cellAt(L, cx, cy) })
                -- Points well inside the hexagon, all round.
                for k = 0, 11 do
                    local a = k * math.pi / 6
                    local x, y = cx + math.cos(a) * L.s * 0.8, cy + math.sin(a) * L.s * 0.8
                    assert.are.same({ r, c }, { HexGrid.cellAt(L, x, y) })
                end
            end
        end
        assert.is_nil(HexGrid.cellAt(L, -5, -5))
        assert.is_nil(HexGrid.cellAt(L, L.w + 10, L.h / 2))
        -- The notch left of a shifted row is outside every hexagon.
        local cx, cy = HexGrid.center(L, 2, 1)
        assert.is_nil(HexGrid.cellAt(L, cx - L.hw - 2, cy))
        -- A masked-out cell is not reported.
        local r2, c2 = HexGrid.cellAt(L, cx, cy, function(r, c) return not (r == 2 and c == 1) end)
        assert.is_nil(r2)
        assert.is_nil(c2)
    end)

    it("each edge joins the two corners facing its direction", function()
        local s = 20
        for d = 1, 6 do
            local e = HexGrid.EDGE[d]
            local x1, y1 = HexGrid.corner(0, 0, s, e[1])
            local x2, y2 = HexGrid.corner(0, 0, s, e[2])
            local mx, my = (x1 + x2) / 2, (y1 + y2) / 2
            local ux, uy = HexGrid.direction(d)
            -- The edge's midpoint lies on the ray towards the neighbour.
            local len = math.sqrt(mx * mx + my * my)
            assert.is_true(math.abs(mx / len - ux) < 1e-9 and math.abs(my / len - uy) < 1e-9)
        end
    end)

    it("fills a hexagon with about its area, inside its bounding box", function()
        local painted, minx, maxx, miny, maxy = 0, math.huge, -math.huge, math.huge, -math.huge
        local bb = { paintRect = function(_, x, y, w, h)
            painted = painted + w * h
            minx, maxx = math.min(minx, x), math.max(maxx, x + w)
            miny, maxy = math.min(miny, y), math.max(maxy, y + h)
        end }
        local s = 40
        HexGrid.fillPolygon(bb, HexGrid.points(100, 100, s), 0)
        local area = 3 * math.sqrt(3) / 2 * s * s
        assert.is_true(math.abs(painted - area) / area < 0.03)
        assert.is_true(minx >= 100 - s * 0.866 - 1 and maxx <= 100 + s * 0.866 + 1)
        assert.is_true(miny >= 100 - s - 1 and maxy <= 100 + s + 1)
    end)
end)
