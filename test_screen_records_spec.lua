-- Spec for ScreenBase's records hook (see screen_base.lua "Records"): a
-- screen that defines solveRecord() has its solved puzzles counted from
-- updateStatus, once each, every onNewGame starts a new puzzle, the Daily
-- Challenge is reported, and the title-bar menu gets "Records".
local DIR = debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])") or "./"

describe("ScreenBase records", function()
    local saved = {}
    local stats_rows

    local function stub()
        return setmetatable({}, {
            __index = function(t, k) local s = stub(); rawset(t, k, s); return s end,
            __call  = function(_, a, b) if b ~= nil then return b end return a end,
        })
    end
    local function stubSearcher(name)
        return function() return stub() end, name
    end
    local function class(base)
        base = base or {}
        base.__index = base
        function base:extend(t) t = t or {}; t.__index = t; return setmetatable(t, self) end
        return base
    end

    setup(function()
        saved.path = package.path
        package.path = DIR .. "?.lua;" .. package.path
        saved.loaded = {}
        for k, v in pairs(package.loaded) do saved.loaded[k] = v end
        for _, m in ipairs({ "screen_base", "puzzle_stats", "daily_seed", "timer" }) do package.loaded[m] = nil end
        package.loaded["device"] = { screen = {
            getWidth  = function() return 758 end,
            getHeight = function() return 1024 end,
        }, hasKeys = function() return false end }
        package.loaded["ui/widget/container/inputcontainer"] = class()
        package.loaded["ui/widget/widget"] = class()
        package.loaded["ui/uimanager"] = setmetatable({}, { __index = function() return function() end end })
        package.loaded["i18n"] = setmetatable({ lang = function() return "en" end, extend = function() end },
            { __call = function(_, s) return s end })
        package.loaded["ffi/util"] = { template = function(s) return s end }
        package.loaded["stats_exporter"] = {
            get = function(_, id) return stats_rows[id] end,
            record = function(_, id, data)
                local row = stats_rows[id] or {}
                for k, v in pairs(data) do row[k] = v end
                stats_rows[id] = row
            end,
        }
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

    before_each(function() stats_rows = {} end)

    local function plugin()
        local store = {}
        return {
            launch_mode = "solo",
            menu_text   = "Train Tracks",
            getPluginId = function() return "tracks" end,
            getSetting  = function(_, k) return store[k] end,
            ensureSettings = function() end,
            settings = {
                readSetting = function(_, k) return store[k] end,
                saveSetting = function(_, k, v) store[k] = v end,
                delSetting  = function(_, k) store[k] = nil end,
            },
            _requestFlush = function() end,
        }, store
    end

    -- A puzzle screen: onNewGame deals an unsolved board, play() solves it
    -- and redraws the status like every game does after a move.
    local function puzzleScreen(p, solved)
        local ScreenBase = require("screen_base")
        local Screen = ScreenBase:extend{}
        function Screen:onNewGame()
            self.board = { solved = false, timer = { getElapsed = function() return 61 end } }
            self:updateStatus()
        end
        function Screen:solveRecord()
            return self.board.solved and { size = "8×8", level = "Easy" } or nil
        end
        function Screen:play()
            self.board.solved = true
            self:updateStatus()
        end
        local s = setmetatable({ plugin = p }, { __index = Screen })
        s.board = { solved = solved or false }
        s:updateStatus()    -- buildLayout's
        s:watchSolves()     -- ScreenBase:init's
        return s
    end

    it("counts a puzzle solved from updateStatus, once", function()
        local p, store = plugin()
        local s = puzzleScreen(p)
        s:play()
        s:updateStatus("Solved!")
        assert.are.equal(1, store.puzzle_records.solved)
    end)

    it("does not count the solved save a game reopens on", function()
        local p, store = plugin()
        puzzleScreen(p, true)
        assert.is_nil(store.puzzle_records)
    end)

    it("starts a new puzzle on every onNewGame", function()
        local p, store = plugin()
        local s = puzzleScreen(p)
        s:play()
        s:onNewGame()
        s:play()
        assert.are.equal(2, store.puzzle_records.solved)
        assert.are.equal(61, store.puzzle_records.best["8×8|Easy"].t)
    end)

    it("reports the Daily Challenge built by onDailyGame, not the next game", function()
        local p, store = plugin()
        local s = puzzleScreen(p)
        s:onDailyGame()
        s:play()
        local PuzzleStats = require("puzzle_stats")
        assert.are.equal(PuzzleStats.today(), stats_rows.tracks.daily_day)
        assert.are.equal(1, store.puzzle_records.daily)
        stats_rows = {}
        s:onNewGame()
        s:play()
        assert.is_nil(stats_rows.tracks)
        assert.are.equal(1, store.puzzle_records.daily)
    end)

    it("does not count a puzzle a reveal filled in (markAssisted)", function()
        local p, store = plugin()
        local s = puzzleScreen(p)
        s:markAssisted()
        s:play()          -- the reveal made the board read as solved
        assert.is_nil(store.puzzle_records)
        s:onNewGame()
        s:play()          -- the next one is the player's
        assert.are.equal(1, store.puzzle_records.solved)
    end)

    it("adds Records to the menu before Rules, in solo only", function()
        local p = plugin()
        local s = puzzleScreen(p)
        local items = s:withRecordsItem({ { text = "New game" }, { text = "Rules" } })
        assert.are.same({ "New game", "Records", "Rules" }, { items[1].text, items[2].text, items[3].text })
        items = s:withRecordsItem({ { text = "New game" } })
        assert.are.equal("Records", items[2].text)
        p.launch_mode = "party"
        assert.are.equal(1, #s:withRecordsItem({ { text = "New game" } }))
    end)

    it("leaves games without solveRecord alone", function()
        local ScreenBase = require("screen_base")
        local p, store = plugin()
        local s = setmetatable({ plugin = p, onNewGame = nil }, { __index = ScreenBase })
        s:watchSolves()
        s:updateStatus()
        assert.are.equal(1, #s:withRecordsItem({ { text = "Rules" } }))
        assert.is_nil(store.puzzle_records)
        assert.is_nil(store.puzzle_current)
    end)
end)
