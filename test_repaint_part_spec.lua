-- ScreenBase:repaintPart (a clock ticking every second repaints itself, not
-- the whole screen) and ScreenBase:onSuspend / onResume (timers and play
-- time stop while the reader sleeps). game-common 1.23.0, audit 2026-12-08.
local DIR = debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])") or "./"

describe("ScreenBase:repaintPart and sleep", function()
    local saved = {}
    local dirty, repainted, topmost, filled

    local function stub()
        return setmetatable({}, {
            __index = function(t, k) local s = stub(); rawset(t, k, s); return s end,
            __call  = function(_, a, b) if b ~= nil then return b end return a end,
        })
    end
    local function stubSearcher(name) return function() return stub() end, name end
    local function class(base)
        base = base or {}
        base.__index = base
        function base:extend(t) t = t or {}; t.__index = t; return setmetatable(t, self) end
        function base:new(o) return setmetatable(o or {}, self) end
        return base
    end
    local Geom = class()
    function Geom:combine(b)
        local x, y = math.min(self.x, b.x), math.min(self.y, b.y)
        return Geom:new{ x = x, y = y, w = math.max(self.x + self.w, b.x + b.w) - x,
                         h = math.max(self.y + self.h, b.y + b.h) - y }
    end

    setup(function()
        saved.path = package.path
        package.path = DIR .. "?.lua;" .. package.path
        saved.loaded = {}
        for k, v in pairs(package.loaded) do saved.loaded[k] = v end
        for _i, k in ipairs({ "screen_base", "timer" }) do package.loaded[k] = nil end
        package.loaded["device"] = { screen = {
            getWidth = function() return 758 end, getHeight = function() return 1024 end,
            bb = { paintRect = function(_, x, y, w, h) filled = { x, y, w, h } end },
        }, hasKeys = function() return false end }
        package.loaded["ui/widget/container/inputcontainer"] = class()
        package.loaded["ui/widget/widget"] = class()
        package.loaded["ui/geometry"] = Geom
        package.loaded["ui/gesturerange"] = class()
        package.loaded["ui/uimanager"] = setmetatable({
            setDirty = function(_, w, f) dirty[#dirty + 1] = { w = w, f = f } end,
            widgetRepaint = function(_, w, x, y) repainted[#repainted + 1] = { w = w, x = x, y = y } end,
            getTopmostVisibleWidget = function() return topmost end,
        }, { __index = function() return function() end end })
        local searchers = package.searchers or package.loaders
        searchers[#searchers + 1] = stubSearcher
    end)

    teardown(function()
        local searchers = package.searchers or package.loaders
        for i = #searchers, 1, -1 do
            if searchers[i] == stubSearcher then table.remove(searchers, i) end
        end
        for k in pairs(package.loaded) do
            if saved.loaded[k] == nil then package.loaded[k] = nil end
        end
        for k, v in pairs(saved.loaded) do package.loaded[k] = v end
        package.path = saved.path
    end)

    before_each(function() dirty, repainted, filled = {}, {}, nil end)

    local function screen()
        local ScreenBase = require("screen_base")
        local s = setmetatable({ dimen = { x = 0, y = 0, w = 758, h = 1024 } }, { __index = ScreenBase })
        topmost = s
        return s
    end

    it("repaints only the clock and refreshes its rectangle, without a flash", function()
        local s = screen()
        local clock = { dimen = Geom:new{ x = 20, y = 900, w = 200, h = 40 } }
        s:repaintPart(clock)
        assert.are.equal(1, #repainted)
        assert.are.equal(clock, repainted[1].w)
        assert.are.same({ 20, 900, 200, 40 }, filled)
        assert.are.equal(1, #dirty)
        assert.is_nil(dirty[1].w)                 -- not the whole screen's tree
        local mode, rect = dirty[1].f()
        assert.are.equal("fast", mode)
        assert.are.same({ 20, 900, 200, 40 }, { rect.x, rect.y, rect.w, rect.h })
    end)

    it("repaints the whole screen while the clock has never been painted", function()
        local s = screen()
        s:repaintPart({})
        assert.are.equal(0, #repainted)
        assert.are.equal(s, dirty[1].w)
    end)

    it("waits while a menu or dialog is on top", function()
        local s = screen()
        topmost = {}
        s:repaintPart({ dimen = Geom:new{ x = 0, y = 0, w = 10, h = 10 } })
        assert.are.equal(0, #repainted)
        assert.are.equal(0, #dirty)
    end)

    it("stops the game's timers and play time while the reader sleeps", function()
        local Timer = require("timer")
        local real_time, now = os.time, 1000
        os.time = function() return now end -- luacheck: ignore
        local s = screen()
        local paused, resumed = 0, 0
        s.plugin = { pauseSession = function() paused = paused + 1 end,
                     resumeSession = function() resumed = resumed + 1 end }
        local t = Timer:new()
        t:start()
        now = now + 10
        assert.is_nil(s:onSuspend())
        now = now + 3600
        assert.is_nil(s:onResume())
        now = now + 5
        local elapsed = t:getElapsed()
        t:stop()
        os.time = real_time -- luacheck: ignore
        assert.are.equal(15, elapsed)
        assert.are.equal(1, paused)
        assert.are.equal(1, resumed)
    end)
end)
