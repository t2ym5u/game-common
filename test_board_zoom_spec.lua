-- Spec for board_zoom.lua: which boards get the zoom and at what scale, the
-- mapping of a tap in the zoomed view to the magnified copy (offsets,
-- frozen strips, edges), the limits of panning, reveal(), and that a board
-- without the zoom, or with it off, runs its own paintTo / onGesture.
local DIR = debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])") or "./"

describe("BoardZoom", function()
    local saved = {}
    local BoardZoom, dirty, messages

    local Geom = {}
    Geom.__index = Geom
    function Geom:new(t) return setmetatable(t or {}, self) end

    setup(function()
        saved.path = package.path
        package.path = DIR .. "?.lua;" .. package.path
        saved.loaded = {}
        for k, v in pairs(package.loaded) do saved.loaded[k] = v end
        package.loaded["board_zoom"] = nil
        local function fakeBB(w, h)
            return {
                w = w, h = h, fills = 0,
                getType = function() return 1 end,
                fill = function(self) self.fills = self.fills + 1 end,
                free = function() end,
                paintRect = function() end,
                blitFrom = function(self, src, x, y) self.blit = { src = src, x = x, y = y } end,
                paintCircle = function(self) self.circles = (self.circles or 0) + 1 end,
            }
        end
        package.loaded["ffi/blitbuffer"] = { new = fakeBB, COLOR_WHITE = 0, COLOR_DARK_GRAY = 1 }
        package.loaded["device"] = { screen = { getDPI = function() return 212 end } }
        package.loaded["ui/event"] = { new = function(_, name, args) return { name = name, args = args } end }
        package.loaded["ui/geometry"] = Geom
        package.loaded["ui/uimanager"] = { setDirty = function(_, w, f) dirty[#dirty + 1] = { w = w, f = f } end }
        package.loaded["i18n"] = setmetatable({}, { __call = function(_, s) return s end })
        BoardZoom = require("board_zoom")
    end)

    teardown(function()
        for k in pairs(package.loaded) do
            if saved.loaded[k] == nil then package.loaded[k] = nil end
        end
        for k, v in pairs(saved.loaded) do package.loaded[k] = v end
        package.path = saved.path
    end)

    -- A board widget: `cell` px cells, n×n, `margin` px around the grid.
    local function widget(size)
        local w = { dimen = Geom:new{ w = size, h = size }, painted = 0, gestures = {} }
        function w.paintTo(self, _bb, x, y) self.painted = self.painted + 1; self.at = { x, y } end
        function w.onGesture(self, ev) self.gestures[#self.gestures + 1] = ev; return "own" end
        function w.handleEvent(self, ev) self.events = self.events or {}; self.events[#self.events + 1] = ev end
        return w
    end

    local function screen(settings)
        settings = settings or {}
        return {
            plugin = {
                getSetting  = function(_, k, d) if settings[k] == nil then return d end return settings[k] end,
                saveSetting = function(_, k, v) settings[k] = v end,
            },
            showMessage = function(_, m) messages[#messages + 1] = m end,
        }, settings
    end

    -- A 700 px board of 19 cells (36.8 px, 4.4 mm), magnified x2 to 1400 px.
    local function zoomed(opts)
        opts = opts or {}
        local scr, settings = screen({ board_zoom = opts.on ~= false })
        local w = widget(700)
        local built = {}
        local zoom = BoardZoom.attach(scr, w, {
            cell   = 700 / 19,
            build  = function(scale)
                local big = widget(math.floor(700 * scale))
                big.scale = scale
                built[#built + 1] = big
                return big
            end,
            share  = opts.share,
            frozen = opts.frozen,
            locate = opts.locate,
        })
        -- Painted once at (20, 100): the view knows where it is.
        w:paintTo({ getType = function() return 1 end, blitFrom = function() end }, 20, 100)
        return zoom, w, scr, settings, built
    end

    local function tap(w, x, y, ges)
        return w:onGesture({ ges = ges or "tap", pos = Geom:new{ x = x, y = y, w = 0, h = 0 } })
    end

    before_each(function()
        dirty, messages = {}, {}
    end)

    it("zooms only cells under 7 mm, to about 8 mm, in quarter steps from 1.5 to 3", function()
        local target = BoardZoom.targetPx(212)
        assert.is_true(math.abs(target - 58.43) < 0.01)
        assert.is_nil(BoardZoom.scaleFor(59, 212))
        assert.is_nil(BoardZoom.scaleFor(70, 212))
        assert.is_nil(BoardZoom.scaleFor(nil, 212))
        assert.are.equal(1.5, BoardZoom.scaleFor(58, 212))  -- 66.8 / 58 = 1.15: at least 1.5
        assert.are.equal(2, BoardZoom.scaleFor(37, 212))    -- Go 19×19: 1.81 -> 2
        assert.are.equal(2.25, BoardZoom.scaleFor(31, 212)) -- 2.15 -> 2.25
        assert.are.equal(3, BoardZoom.scaleFor(10, 212))
    end)

    it("leaves a board with big enough cells untouched", function()
        local scr = screen()
        scr.board_zoom = "stale"
        local w = widget(700)
        local own_paint, own_gesture = w.paintTo, w.onGesture
        assert.is_nil(BoardZoom.attach(scr, w, { cell = 70, build = function() error("built") end }))
        assert.is_nil(scr.board_zoom)
        assert.are.equal(own_paint, w.paintTo)
        assert.are.equal(own_gesture, w.onGesture)
    end)

    it("off, runs the widget's own paint and gestures", function()
        local zoom, w, scr, _settings, built = zoomed({ on = false })
        assert.are.equal(zoom, scr.board_zoom)
        assert.is_false(zoom.on)
        assert.are.equal(1, w.painted)
        assert.are.equal("own", tap(w, 30, 110))
        assert.are.equal(1, #w.gestures)
        assert.are.equal(0, #built)
    end)

    it("on, paints the magnified copy at its offsets, sharing the screen's fields", function()
        local zoom, w, _scr, _settings, built = zoomed({ share = { "suggestion" } })
        assert.are.equal(0, w.painted)
        assert.are.equal(1, #built)
        assert.are.equal(2, zoom.scale)
        assert.are.same({ x = 20, y = 100, w = 700, h = 700 }, { x = w.paint_rect.x, y = w.paint_rect.y,
            w = w.paint_rect.w, h = w.paint_rect.h })
        assert.are.same({ 0, 0 }, built[1].at)
        zoom.pos.fx, zoom.pos.fy = 1, 0.5
        w.suggestion = { r = 3, c = 4 }
        w:paintTo({ getType = function() return 1 end, blitFrom = function() end }, 20, 100)
        assert.are.same({ -700, -350 }, built[1].at)
        assert.are.same({ r = 3, c = 4 }, built[1].suggestion)
    end)

    it("maps a tap in the view to the magnified copy, offsets included", function()
        local zoom, w, _scr, _settings, built = zoomed()
        local big = built[1]
        assert.is_true(tap(w, 20, 100))                 -- the view's top-left pixel
        local ev = big.events[1]
        assert.are.equal("Gesture", ev.name)
        assert.are.same({ 0, 0 }, { ev.args.pos.x, ev.args.pos.y })
        assert.are.same({ 0, 0, 1400, 1400 }, { big.paint_rect.x, big.paint_rect.y, big.paint_rect.w, big.paint_rect.h })
        zoom:setOffsets(700, 700)                       -- bottom-right corner of the board
        tap(w, 20 + 699, 100 + 699, "hold_release")     -- the view's last pixel
        ev = big.events[2]
        assert.are.equal("hold_release", ev.args.ges)
        assert.are.same({ 1399, 1399 }, { ev.args.pos.x, ev.args.pos.y })
        -- A cell of the magnified copy is 2 × 36.8 px: the last one is 19.
        assert.are.equal(19, math.floor(ev.args.pos.x / (1400 / 19)) + 1)
        -- Off the view: not ours, and nothing reaches the copy.
        assert.is_false(tap(w, 19, 100))
        assert.is_false(tap(w, 20 + 700, 150))
        assert.are.equal(2, #big.events)
    end)

    it("keeps frozen strips in place while the rest moves", function()
        local zoom, w, _scr, _settings, built = zoomed({ frozen = function() return 100, 60 end })
        zoom:setOffsets(300, 200)
        assert.are.same({ 50, 30 }, { zoom:viewToBig(50, 30) })      -- corner
        assert.are.same({ 50, 260 }, { zoom:viewToBig(50, 60) })     -- left strip scrolls down only
        assert.are.same({ 400, 59 }, { zoom:viewToBig(100, 59) })    -- top strip scrolls across only
        assert.are.same({ 400, 260 }, { zoom:viewToBig(100, 60) })   -- the board
        tap(w, 20 + 100, 100 + 60)
        assert.are.same({ 400, 260 }, { built[1].events[1].args.pos.x, built[1].events[1].args.pos.y })
    end)

    it("drops a frozen strip wider than half the view", function()
        local zoom = zoomed({ frozen = function() return 351, 350 end })
        assert.are.equal(0, zoom.fl)
        assert.are.equal(350, zoom.ft)
    end)

    it("pans with the finger, within the board", function()
        local zoom, w = zoomed()
        local function off() local x, y = zoom:offsets(); return { x, y } end
        -- A swipe from right to left shows what lies to the right.
        assert.is_true(w:onGesture({ ges = "swipe", pos = Geom:new{ x = 600, y = 400 },
            end_pos = Geom:new{ x = 400, y = 350 } }))
        assert.are.same({ 200, 50 }, off())
        assert.are.equal(1, #dirty)
        assert.are.equal(zoom.screen, dirty[1].w)
        local mode, rect = dirty[1].f()
        assert.are.equal("ui", mode)
        assert.are.same({ 20, 100, 700, 700 }, { rect.x, rect.y, rect.w, rect.h })
        -- Far past the edge: stops at the board's end (1400 - 700).
        zoom:panBy(-5000, -5000)
        assert.are.same({ 700, 700 }, off())
        -- Already there: no move, no repaint.
        assert.is_false(zoom:panBy(-10, -10))
        assert.are.equal(2, #dirty)
        zoom:panBy(5000, 5000)
        assert.are.same({ 0, 0 }, off())
        -- A slow drag: pan events, then pan_release where the finger lifts.
        assert.is_true(w:onGesture({ ges = "pan", pos = Geom:new{ x = 500, y = 500 },
            start_pos = Geom:new{ x = 600, y = 600 } }))
        assert.is_true(w:onGesture({ ges = "pan", pos = Geom:new{ x = 400, y = 450 },
            start_pos = Geom:new{ x = 600, y = 600 } }))
        assert.is_true(w:onGesture({ ges = "pan_release", pos = Geom:new{ x = 300, y = 500 } }))
        assert.are.same({ 300, 100 }, off())
        -- A swipe that starts off the board is not ours.
        assert.is_false(w:onGesture({ ges = "swipe", pos = Geom:new{ x = 5, y = 5 },
            end_pos = Geom:new{ x = 400, y = 350 } }))
        assert.is_false(w:onGesture({ ges = "pan_release", pos = Geom:new{ x = 300, y = 500 } }))
    end)

    it("keeps the view's place, as a share of the room, across a rebuilt layout", function()
        local zoom = zoomed()
        zoom:setOffsets(350, 700)
        assert.are.same({ fx = 0.5, fy = 1 }, zoom.pos)
        local scr = zoom.screen
        local w2 = widget(600)
        local z2 = BoardZoom.attach(scr, w2, { cell = 600 / 19, build = function(s) return widget(math.floor(600 * s)) end })
        assert.are.equal(zoom.pos, z2.pos)
        assert.are.same({ 0.5, 1 }, { z2.pos.fx, z2.pos.fy })
        local ox, oy, mx, my = z2:offsets()
        assert.are.same({ 750, 750 }, { mx, my }) -- 600 × 2.25 = 1350, minus 600
        assert.are.same({ 375, 750 }, { ox, oy })
    end)

    it("reveals a cell out of view, centred, and leaves one in view alone", function()
        local zoom = zoomed({ locate = function(_big, r, c) return (c - 1) * 70, (r - 1) * 70, 70, 70 end })
        assert.is_false(zoom:reveal(2, 2))
        assert.is_false(zoom:reveal(10, 10))             -- 630..700: the view's last cell
        assert.is_true(zoom:reveal(12, 12))
        local ox, oy = zoom:offsets()
        assert.are.same({ 455, 455 }, { ox, oy })      -- 770 + 35 - 350
        assert.is_true(zoom:reveal(19, 1))               -- clamped at the edges
        ox, oy = zoom:offsets()
        assert.are.same({ 0, 700 }, { ox, oy })
        zoom:setOn(false)
        assert.is_false(zoom:reveal(1, 19))
    end)

    it("toggles from the menu, keeps the choice and says once how to move", function()
        local zoom, _w, _scr, settings = zoomed({ on = false })
        assert.are.equal("Zoom in on the board", zoom:menuItem().text)
        zoom:menuItem().callback()
        assert.is_true(zoom.on)
        assert.is_true(settings.board_zoom)
        assert.are.same({ "Drag the board to see the rest of it." }, messages)
        assert.are.equal("Show the whole board", zoom:menuItem().text)
        zoom:menuItem().callback()
        assert.is_false(settings.board_zoom)
        zoom:menuItem().callback()
        assert.are.equal(1, #messages)
        assert.are.equal(3, #dirty)
    end)
end)
