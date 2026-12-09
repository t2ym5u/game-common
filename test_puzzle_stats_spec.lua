-- Spec for puzzle_stats.lua: records of a single-player puzzle (solves, best
-- times, streaks) and the Daily Challenge reported to the Dashboard.
local DIR = debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])") or "./"

local stats_rows = {}
local function stub(name, value)
    package.loaded[name] = nil
    package.preload[name] = function() return value end
end
stub("stats_exporter", {
    get = function(_, id) return stats_rows[id] end,
    record = function(_, id, data)
        local row = stats_rows[id] or {}
        for k, v in pairs(data) do row[k] = v end
        stats_rows[id] = row
    end,
})
stub("i18n", setmetatable({ lang = function() return "en" end, extend = function() end },
    { __call = function(_, s) return s end }))
stub("ffi/util", { template = function(s, ...)
    local args = { ... }
    return (s:gsub("%%(%d)", function(i) return tostring(args[tonumber(i)]) end))
end })

local PuzzleStats = dofile(DIR .. "puzzle_stats.lua")

-- A plugin whose settings live in a table (PluginBase's getSetting /
-- saveSetting shape), counting the writes it asks for.
local function newPlugin(id)
    local store, flushes = {}, { n = 0 }
    local p = { launch_mode = "solo" }
    p.getPluginId = function() return id or "tracks" end
    p.getSetting = function(_, k) return store[k] end
    p.ensureSettings = function() end
    p.settings = {
        readSetting = function(_, k) return store[k] end,
        saveSetting = function(_, k, v) store[k] = v end,
        delSetting  = function(_, k) store[k] = nil end,
    }
    p._requestFlush = function() flushes.n = flushes.n + 1 end
    return p, store, flushes
end

-- A screen whose puzzle is solved when `solved` is set.
local function newScreen(plugin, opts)
    opts = opts or {}
    local hints = 0
    local s = {
        plugin = plugin,
        solved = opts.solved or false,
        board = {
            showing = false,
            isShowingSolution = function(b) return b.showing end,
            getHintsUsed = function() return hints end,
            timer = { getElapsed = function() return opts.time or 95 end },
        },
    }
    s.useHint = function() hints = hints + 1 end
    s.solveRecord = function(self)
        if not self.solved then return nil end
        return { size = "8×8", level = "Hard" }
    end
    return s
end

local function day(y, m, d) return PuzzleStats.dayNumber{ year = y, month = m, day = d } end

describe("PuzzleStats days", function()
    it("counts one a day across month, year and leap-day boundaries", function()
        assert.are.equal(day(2026, 12, 31) + 1, day(2027, 1, 1))
        assert.are.equal(day(2028, 2, 28) + 1, day(2028, 2, 29))
        assert.are.equal(day(2028, 2, 29) + 1, day(2028, 3, 1))
        assert.are.equal(day(2026, 3, 28) + 1, day(2026, 3, 29)) -- EU DST change
    end)

    it("reads a level's date and DailySeed's seed as the same day", function()
        assert.are.equal(day(2026, 12, 9), PuzzleStats.dayOfDate("2026-12-09"))
        assert.are.equal(day(2026, 12, 9), PuzzleStats.dayOfSeed(2026343))
        assert.are.equal(day(2027, 1, 1), PuzzleStats.dayOfSeed(2027001))
        assert.is_nil(PuzzleStats.dayOfDate("yesterday"))
    end)

    it("keeps a streak the day after, and breaks it after a day without", function()
        assert.are.equal(4, PuzzleStats.liveStreak(100, 4, 100))
        assert.are.equal(4, PuzzleStats.liveStreak(100, 4, 101))
        assert.are.equal(0, PuzzleStats.liveStreak(100, 4, 102))
        assert.are.equal(0, PuzzleStats.liveStreak(nil, nil, 102))
    end)
end)

describe("PuzzleStats.apply", function()
    it("counts solves, keeps the best time per size and level", function()
        local rec, r = PuzzleStats.apply(nil, { size = "8×8", level = "Hard", time = 120 }, 10)
        assert.are.equal(1, rec.solved)
        assert.is_false(r.new_best) -- a first time is no record yet
        rec, r = PuzzleStats.apply(rec, { size = "8×8", level = "Hard", time = 150 }, 10)
        assert.is_false(r.new_best)
        rec, r = PuzzleStats.apply(rec, { size = "8×8", level = "Hard", time = 90.4 }, 10)
        assert.is_true(r.new_best)
        rec = PuzzleStats.apply(rec, { size = "6×6", level = "Easy" }, 10) -- no clock
        assert.are.equal(4, rec.solved)
        assert.are.same({ size = "8×8", level = "Hard", n = 3, t = 90 }, rec.best["8×8|Hard"])
        assert.are.same({ size = "6×6", level = "Easy", n = 1 }, rec.best["6×6|Easy"])
    end)

    it("counts streaks in days with a solve", function()
        local rec = PuzzleStats.apply(nil, {}, 10)
        rec = PuzzleStats.apply(rec, {}, 10)       -- same day
        assert.are.equal(1, rec.streak)
        rec = PuzzleStats.apply(rec, {}, 11)
        rec = PuzzleStats.apply(rec, {}, 12)
        assert.are.equal(3, rec.streak)
        rec = PuzzleStats.apply(rec, {}, 11)       -- clock moved back
        assert.are.equal(3, rec.streak)
        assert.are.equal(12, rec.day)
        rec = PuzzleStats.apply(rec, {}, 15)       -- a gap
        assert.are.equal(1, rec.streak)
        assert.are.equal(3, rec.best_streak)
    end)

    it("sorts best times by size, then level", function()
        local rec
        for _, i in ipairs({ { "10×10", "Easy" }, { "6×6", "Hard" }, { "6×6", "Easy" }, { "8×8", "Medium" } }) do
            rec = PuzzleStats.apply(rec, { size = i[1], level = i[2], time = 60 }, 1)
        end
        local order = {}
        for _, b in ipairs(PuzzleStats.sortedBest(rec)) do order[#order + 1] = b.size .. " " .. b.level end
        assert.are.same({ "6×6 Easy", "6×6 Hard", "8×8 Medium", "10×10 Easy" }, order)
    end)

    it("formats a label given as { msgid, args } once translated", function()
        local rec = PuzzleStats.apply(nil, { size = { "%1 disks", 5 }, time = 30 }, 1)
        rec = PuzzleStats.apply(rec, { size = { "%1 disks", 3 }, time = 20 }, 1)
        local rows = PuzzleStats.rows(rec, 1)
        assert.are.same({ "3 disks", "00:20 (1)" }, rows[6])
        assert.are.same({ "5 disks", "00:30 (1)" }, rows[7])
        assert.is_table(rec.best["%1 disks/5|"])
    end)

    it("lists readable rows", function()
        local rec = PuzzleStats.apply(nil, { size = "8×8", level = "Hard", time = 75 }, 20)
        local rows = PuzzleStats.rows(rec, 20)
        assert.are.same({ "Puzzles solved", "1" }, rows[1])
        assert.are.same({ "Current streak", "1 day" }, rows[2])
        assert.are.same({ "8×8 · Hard", "01:15 (1)" }, rows[6])
        assert.are.same({ "No puzzle solved yet.", "" }, PuzzleStats.rows({}, 20)[1])
        assert.are.equal("1:02:03", PuzzleStats.formatTime(3723))
    end)
end)

describe("PuzzleStats.observe", function()
    before_each(function() stats_rows = {} end)

    it("counts a puzzle once, on the move that solves it", function()
        local p, store = newPlugin()
        local s = newScreen(p)
        PuzzleStats.observe(s)                 -- opened unsolved
        PuzzleStats.observe(s)
        assert.is_nil(store.puzzle_records)
        s.solved = true
        PuzzleStats.observe(s)
        PuzzleStats.observe(s)                 -- the status is redrawn
        assert.are.equal(1, store.puzzle_records.solved)
        assert.are.equal(95, store.puzzle_records.best["8×8|Hard"].t)
        s.solved = false                       -- undo the last move...
        PuzzleStats.observe(s)
        s.solved = true                        -- ...and solve it again
        PuzzleStats.observe(s)
        assert.are.equal(1, store.puzzle_records.solved)
        -- closed and opened again: still one
        local s2 = newScreen(p, { solved = true })
        PuzzleStats.observe(s2)
        assert.are.equal(1, store.puzzle_records.solved)
    end)

    it("does not count a save that was already solved", function()
        local p, store = newPlugin()
        local s = newScreen(p, { solved = true })
        PuzzleStats.observe(s)
        PuzzleStats.observe(s)
        assert.is_nil(store.puzzle_records)
    end)

    it("counts the next puzzle after newPuzzle()", function()
        local p, store = newPlugin()
        local s = newScreen(p)
        PuzzleStats.observe(s)
        s.solved = true
        PuzzleStats.observe(s)
        PuzzleStats.newPuzzle(s)
        s.solved = false
        PuzzleStats.observe(s)
        s.solved = true
        PuzzleStats.observe(s)
        assert.are.equal(2, store.puzzle_records.solved)
    end)

    it("does not count a puzzle solved with a hint or the solution shown", function()
        local p, store = newPlugin()
        local s = newScreen(p)
        s.useHint()
        PuzzleStats.observe(s)
        s.solved = true
        PuzzleStats.observe(s)
        assert.is_nil(store.puzzle_records)

        PuzzleStats.newPuzzle(s)
        s = newScreen(p)
        PuzzleStats.observe(s)
        s.board.showing = true                 -- shown, then hidden again
        PuzzleStats.observe(s)
        s.board.showing = false
        -- closed and opened again: the board forgot, the settings did not
        s = newScreen(p)
        PuzzleStats.observe(s)
        s.solved = true
        PuzzleStats.observe(s)
        assert.is_nil(store.puzzle_records)
    end)

    it("records nothing in a multiplayer mode", function()
        local p, store = newPlugin()
        p.launch_mode = "party"
        local s = newScreen(p)
        PuzzleStats.observe(s)
        s.solved = true
        PuzzleStats.observe(s)
        assert.is_nil(store.puzzle_records)
    end)

    it("reports a Daily Challenge solved, with a streak across games", function()
        local today = PuzzleStats.today()
        stats_rows[PuzzleStats.DAILY_ROW] = { day = today - 1, streak = 2, best = 2 }
        local p, store = newPlugin("tracks")
        local s = newScreen(p)
        PuzzleStats.observe(s)
        PuzzleStats.markDaily(s)
        s.solved = true
        PuzzleStats.observe(s)
        assert.are.equal(1, store.puzzle_records.daily)
        assert.are.equal(today, stats_rows.tracks.daily_day)
        assert.are.same({ day = today, streak = 3, best = 3 }, stats_rows[PuzzleStats.DAILY_ROW])
        -- a second game's daily the same day: same streak
        local p2 = newPlugin("binairo")
        local s2 = newScreen(p2)
        PuzzleStats.observe(s2)
        PuzzleStats.markDaily(s2)
        s2.solved = true
        PuzzleStats.observe(s2)
        assert.are.equal(3, stats_rows[PuzzleStats.DAILY_ROW].streak)
        assert.are.equal(today, stats_rows.binairo.daily_day)
    end)

    it("forgets the Daily Challenge mark when a new puzzle starts", function()
        local p = newPlugin("tracks")
        local s = newScreen(p)
        PuzzleStats.observe(s)
        PuzzleStats.markDaily(s)
        PuzzleStats.newPuzzle(s)
        PuzzleStats.observe(s)
        s.solved = true
        PuzzleStats.observe(s)
        assert.is_nil(stats_rows.tracks)
    end)

    it("takes daily and assisted from the game when it says", function()
        local p, store = newPlugin("klotski")
        local s = newScreen(p)
        s.solveRecord = function(self)
            return self.solved and { size = "", level = "Expert", daily = 500, assisted = false } or nil
        end
        PuzzleStats.observe(s)
        s.solved = true
        PuzzleStats.observe(s)
        assert.are.equal(500, stats_rows.klotski.daily_day)
        assert.are.equal(1, store.puzzle_records.solved)
    end)

    it("writes the settings through the deferred flush only, and nothing per move", function()
        local p, _, flushes = newPlugin()
        local s = newScreen(p)
        for _i = 1, 20 do PuzzleStats.observe(s) end
        assert.are.equal(0, flushes.n)
        s.solved = true
        PuzzleStats.observe(s)
        assert.is_true(flushes.n >= 1 and flushes.n <= 2)
    end)

    it("ignores what was noted for another puzzle (puzzleKey) and keeps slots apart", function()
        local p, store = newPlugin()
        local s = newScreen(p)
        s.key = "A"
        s.puzzleKey = function(self) return self.key end
        PuzzleStats.observe(s)
        s.solved = true
        PuzzleStats.observe(s)                 -- A counted
        assert.are.equal(1, store.puzzle_records.solved)
        -- regenerated in place, without newPuzzle(): B is another puzzle
        s.key, s.solved = "B", false
        PuzzleStats.observe(s)
        s.solved = true
        PuzzleStats.observe(s)
        assert.are.equal(2, store.puzzle_records.solved)
        -- a second slot (sudoku's daily) has marks of its own
        s.recordsSlot = function() return "daily" end
        s.key, s.solved = "C", false
        s.useHint()
        PuzzleStats.observe(s)
        assert.is_true(store.puzzle_current_daily.assisted)
        assert.is_true(store.puzzle_current.recorded)
    end)

    it("works on a sudoku variant's plugin (settings, no getSetting)", function()
        local p, store = newPlugin()
        p.getSetting, p.getPluginId = nil, nil
        p.settings_file = "/kobo/settings/sudoku.lua"
        assert.are.equal("sudoku", PuzzleStats.pluginId(p))
        local s = newScreen(p)
        PuzzleStats.observe(s)
        PuzzleStats.markDaily(s, 42)
        s.solved = true
        PuzzleStats.observe(s)
        assert.are.equal(1, store.puzzle_records.solved)
        assert.are.equal(42, stats_rows.sudoku.daily_day)
    end)
end)
