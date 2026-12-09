-- Spec for timer.lua. Self-contained: only requires files from this directory,
-- so it runs from game-common's own repo and from the monorepo alike.
local DIR = debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])") or "./"
package.path = DIR .. "?.lua;" .. package.path

local Timer = require("timer")

describe("Timer", function()

    local real_time = os.time
    local now
    before_each(function()
        now = 1000
        os.time = function() return now end -- luacheck: ignore
    end)
    after_each(function() os.time = real_time end) -- luacheck: ignore

    it("keeps running after serialize()", function()
        local t = Timer:new()
        t:start()
        now = now + 30
        local data = t:serialize()
        assert.are.equal(30, data.elapsed)
        assert.is_true(data.was_running)
        assert.is_true(t:isRunning())
        now = now + 15
        assert.are.equal(45, t:getElapsed())
    end)

    it("resumes from a save", function()
        local t = Timer:new()
        t:start()
        now = now + 20
        local data = t:serialize()
        local u = Timer:new()
        now = now + 500 -- time spent with the game closed does not count
        u:load(data)
        now = now + 5
        assert.are.equal(25, u:getElapsed())
    end)

    it("stays stopped when saved stopped", function()
        local t = Timer:new()
        t:start()
        now = now + 10
        t:stop()
        local u = Timer:new()
        u:load(t:serialize())
        now = now + 10
        assert.is_false(u:isRunning())
        assert.are.equal(10, u:getElapsed())
    end)

end)

-- os.time() keeps going while the reader sleeps: ScreenBase calls
-- Timer.suspendAll / resumeAll on Suspend / Resume (game-common 1.23.0).
describe("Timer across a sleep", function()
    local real_time = os.time
    local now
    before_each(function()
        now = 5000
        os.time = function() return now end -- luacheck: ignore
    end)
    after_each(function()
        Timer.resumeAll()
        os.time = real_time -- luacheck: ignore
    end)

    it("does not count the time the reader slept", function()
        local t = Timer:new()
        t:start()
        now = now + 60
        Timer.suspendAll()
        now = now + 8 * 3600
        Timer.resumeAll()
        now = now + 10
        assert.are.equal(70, t:getElapsed())
        assert.is_true(t:isRunning())
    end)

    it("leaves a stopped timer stopped, and one the game stopped meanwhile", function()
        local stopped, running = Timer:new(), Timer:new()
        running:start()
        Timer.suspendAll()
        running:stop()          -- e.g. the game ended while asleep
        Timer.resumeAll()
        assert.is_false(stopped:isRunning())
        assert.is_false(running:isRunning())
    end)

    it("pauses a timer resumed from a save", function()
        local t = Timer:new()
        t:load({ elapsed = 100, was_running = true })
        Timer.suspendAll()
        now = now + 1000
        Timer.resumeAll()
        assert.are.equal(100, t:getElapsed())
    end)

    it("is harmless when called twice", function()
        local t = Timer:new()
        t:start()
        Timer.suspendAll()
        Timer.suspendAll()
        now = now + 50
        Timer.resumeAll()
        Timer.resumeAll()
        now = now + 5
        assert.are.equal(5, t:getElapsed())
    end)
end)

-- Sub-second clock (after game-common 1.25.0): in KOReader Timer.now reads ui/time
-- (BOOTTIME or MONOTONIC, microseconds); these specs inject a fine clock.
describe("Timer with a sub-second clock", function()
    local real_now = Timer.now
    local now
    before_each(function()
        now = 777.123
        Timer.now = function() return now end
    end)
    after_each(function()
        Timer.resumeAll()
        Timer.now = real_now
    end)

    -- What the countdowns do (taboo, quiz, ...): whole seconds left.
    local function left(t, total) return math.max(0, total - math.floor(t:getElapsed())) end

    it("ends a countdown of N s within 0.1 s of N", function()
        for _i, total in ipairs{ 1, 5, 60, 90 } do
            local t = Timer:new()
            t:start()
            local start = now
            while left(t, total) > 0 do now = now + 0.03 end
            local ended = now - start
            assert.is_true(ended >= total and ended < total + 0.1,
                           ("%d s countdown ended at %.3f s"):format(total, ended))
            t:stop()
        end
    end)

    it("shows every second once when ticks follow untilNextSecond", function()
        local t = Timer:new()
        t:start()
        local total, shown = 20, { 20 }
        local start = now
        while true do
            now = now + t:untilNextSecond() -- the next tick
            local l = left(t, total)
            if l ~= shown[#shown] then shown[#shown + 1] = l end
            if l == 0 then break end
            now = now + 0.25                -- a slow e-ink repaint
        end
        for i = 1, #shown do assert.are.equal(total - (i - 1), shown[i]) end
        assert.is_true(now - start < total + 0.1)
    end)

    it("untilNextSecond is 1 on a stopped timer and short after a part second", function()
        local t = Timer:new()
        assert.are.equal(1, t:untilNextSecond())
        t:start()
        now = now + 2.7
        local d = t:untilNextSecond()
        assert.is_true(d > 0.3 and d < 0.32)
    end)

    it("formats whole seconds, rounding down", function()
        local t = Timer:new()
        t:start()
        now = now + 59.99
        assert.are.equal("00:59", t:format())
        now = now + 3600
        assert.are.equal("01:00:59", t:formatLong())
        now = now + 0.01
        assert.are.equal("01:01:00", t:formatLong())
    end)

    it("loads old whole-second saves and new fractional ones", function()
        local t = Timer:new()
        t:load({ elapsed = 125, was_running = false })   -- written by game-common <= 1.25
        assert.are.equal(125, t:getElapsed())
        assert.are.equal("02:05", t:format())
        t:load({ elapsed = "42", was_running = true })   -- tolerated as before
        now = now + 0.5
        assert.are.equal(42.5, t:getElapsed())
        local saved = t:serialize()
        assert.are.equal(42.5, saved.elapsed)
        local u = Timer:new()
        u:load(saved)
        now = now + 0.25
        assert.are.equal(42.75, u:getElapsed())
        assert.are.equal("00:42", u:format())
        t:load({}) ; assert.are.equal(0, t:getElapsed())
    end)

    it("still leaves the sleep out", function()
        local t = Timer:new()
        t:start()
        now = now + 10.4
        Timer.suspendAll()
        now = now + 8 * 3600 + 0.7
        Timer.resumeAll()
        now = now + 0.35
        assert.is_true(math.abs(t:getElapsed() - 10.75) < 1e-9)
    end)
end)

describe("Timer clock choice", function()
    local SRC = DIR .. "timer.lua"
    local saved
    before_each(function() saved = package.loaded["ui/time"] end)
    after_each(function() package.loaded["ui/time"] = saved end)

    it("falls back to os.time() outside KOReader, read at each call", function()
        package.loaded["ui/time"] = nil
        local T = dofile(SRC)
        local real_time = os.time
        os.time = function() return 1234 end -- luacheck: ignore
        local v = T.now()
        os.time = real_time -- luacheck: ignore
        assert.are.equal(1234, v)
    end)

    it("falls back when ui/time is a stub without now/to_s", function()
        package.loaded["ui/time"] = { realtime = function() return 1 end }
        local T = dofile(SRC)
        local real_time = os.time
        os.time = function() return 99 end -- luacheck: ignore
        local v = T.now()
        os.time = real_time -- luacheck: ignore
        assert.are.equal(99, v)
    end)

    it("prefers BOOTTIME, else the monotonic clock, never realtime", function()
        local fts = 5500000
        local ui_time = {
            to_s     = function(x) return x / 1e6 end,
            realtime = function() error("wall clock read") end,
            now      = function() return fts end,
        }
        package.loaded["ui/time"] = ui_time
        assert.are.equal(5.5, dofile(SRC).now())
        ui_time.boottime_or_monotonic_coarse = function() return 7250000 end
        assert.are.equal(7.25, dofile(SRC).now())
    end)
end)
