-- Spec for daily_seed.lua. Self-contained: only requires files from this
-- directory, so it runs from game-common's own repo and from the monorepo alike.
local DIR = debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])") or "./"
package.path = DIR .. "?.lua;" .. package.path

local DailySeed = require("daily_seed")

local function draws(n)
    local out = {}
    for i = 1, n do out[i] = math.random(1000000) end
    return table.concat(out, ",")
end

describe("DailySeed.run", function()

    it("draws the same sequence for the same key on the same day", function()
        local a, b
        DailySeed.run("nurikabe", function() a = draws(20) end)
        DailySeed.run("nurikabe", function() b = draws(20) end)
        assert.are.equal(a, b)
    end)

    it("draws a different sequence for another game", function()
        local a, b
        DailySeed.run("nurikabe", function() a = draws(20) end)
        DailySeed.run("tents", function() b = draws(20) end)
        assert.are_not.equal(a, b)
    end)

    it("ignores a generator reseeding from the clock", function()
        local a, b
        DailySeed.run("bridges", function() a = draws(20) end)
        DailySeed.run("bridges", function()
            math.randomseed(os.time() + math.random(1000))
            b = draws(20)
        end)
        local c
        DailySeed.run("bridges", function()
            math.random(1000)
            c = draws(20)
        end)
        -- The reseed is a no-op; only the one draw it made shifts the sequence.
        assert.are.equal(c, b)
        assert.are_not.equal(a, b)
    end)

    it("restores math.randomseed, even when the generator fails", function()
        local randomseed = math.randomseed
        assert.has_error(function()
            DailySeed.run("cave", function() error("boom") end)
        end)
        assert.are.equal(randomseed, math.randomseed)
        local seq
        DailySeed.run("cave", function() seq = draws(5) end)
        assert.are_not.equal(seq, draws(5))
    end)

end)

describe("DailySeed.pick", function()
    local LIST = { "square", "square_wrap", "hex" }

    it("is the same for a key and a day, and draws nothing from math.random", function()
        math.randomseed(42)
        local before = draws(3)
        math.randomseed(42)
        local a = DailySeed.pick("netwalk", LIST, 2026334)
        local b = DailySeed.pick("netwalk", LIST, 2026334)
        assert.are.equal(a, b)
        assert.are.equal(before, draws(3))
    end)

    it("goes through the whole list on consecutive days", function()
        local seen = {}
        for day = 2026334, 2026336 do seen[DailySeed.pick("netwalk", LIST, day)] = true end
        for _, id in ipairs(LIST) do assert.is_true(seen[id], id) end
    end)

    it("defaults to today, and keeps rotating across New Year", function()
        assert.is_not_nil(DailySeed.pick("x", LIST))
        assert.are_not.equal(DailySeed.pick("x", LIST, 2026365), DailySeed.pick("x", LIST, 2027001))
    end)
end)
