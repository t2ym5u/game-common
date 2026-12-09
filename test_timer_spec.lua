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
