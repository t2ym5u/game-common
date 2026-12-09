-- puzzle_stats.lua — records of a single-player puzzle: puzzles solved, best
-- time per size and level, streak of days with a solve, and the Daily
-- Challenge reported back to the Dashboard.
--
-- VERBATIM COPY in sudoku-common (listed in both libraries' `shared`): edit
-- game-common's and copy it over, never one alone.
--
-- A game-common screen only says how a solved puzzle went
-- (ScreenBase does the rest, see screen_base.lua "Records"):
--
--   function MyScreen:solveRecord()
--       if not self.board:isSolved() then return nil end
--       return { size = T("%1×%1", self.board.n), level = self.board.difficulty }
--   end
--
-- size and level are shown through _(): an English msgid, a level id of
-- LEVEL_MSGID below ("easy", "hard"...), or { msgid, args... } for a label
-- formatted once translated ({ "%1 disks", 5 }).
--
-- What is stored:
--   * in the plugin's own settings, key "puzzle_records":
--       { solved = n, daily = n, day = <last day with a solve>,
--         streak = n, best_streak = n,
--         best = { ["<size>|<level>"] = { size, level, n, t } } }
--     `t` is the best time in seconds (absent for a game without a clock),
--     `n` the puzzles solved at that size and level;
--   * in the plugin's own settings, key "puzzle_current": what is known of
--     the puzzle being played, { daily = <day>, assisted = true }, cleared
--     when a new puzzle starts, and { recorded = true } once it is counted;
--   * in game_stats.lua (StatsExporter), only for a Daily Challenge solved:
--     the game's row gets `daily_day`, and the row "_daily_challenge" keeps
--     { day, streak, best } across every game (Dashboard's tile reads both).
--
-- Days are local calendar days (os.date), the same day numbers as the
-- Dashboard's (dashboard.koplugin/daily.lua): days since 1970, counted at
-- noon so a DST change never lands on midnight. A reader that does not know
-- its time zone counts in UTC; DailySeed draws the daily puzzles by the same
-- clock, so the two always agree.
--
-- Nothing is written per move: a solve changes the settings in memory, and
-- the plugin writes them with its next deferred flush (PluginBase.saveSetting).
-- The game_stats.lua row is written at once, once per Daily Challenge.

local PuzzleStats = {}

PuzzleStats.KEY       = "puzzle_records"
PuzzleStats.CURRENT   = "puzzle_current"
PuzzleStats.DAILY_ROW = "_daily_challenge"

-- Translations of the records screen. Kept here rather than in game-common's
-- i18n.lua because sudoku-common ships this module too and has no i18n table
-- of its own; scripts/dev/check_i18n.sh checks them with the rest.
local STRINGS = {
    ["Records"]                    = { fr = "Records", es = "Récords", de = "Rekorde" },
    ["Puzzles solved"]             = { fr = "Puzzles résolus", es = "Puzles resueltos", de = "Gelöste Rätsel" },
    ["Daily Challenges solved"]    = { fr = "Défis du jour résolus", es = "Desafíos diarios resueltos", de = "Gelöste tägliche Herausforderungen" },
    ["Current streak"]             = { fr = "Série en cours", es = "Racha actual", de = "Aktuelle Serie" },
    ["Best streak"]                = { fr = "Meilleure série", es = "Mejor racha", de = "Beste Serie" },
    ["1 day"]                      = { fr = "1 jour", es = "1 día", de = "1 Tag" },
    ["%1 days"]                    = { fr = "%1 jours", es = "%1 días", de = "%1 Tage" },
    ["Best time (puzzles solved)"] = { fr = "Meilleur temps (puzzles résolus)", es = "Mejor tiempo (puzles resueltos)", de = "Bestzeit (gelöste Rätsel)" },
    ["Solved by size and level"]   = { fr = "Résolus par taille et niveau", es = "Resueltos por tamaño y nivel", de = "Gelöst nach Größe und Stufe" },
    ["No puzzle solved yet."]      = { fr = "Aucun puzzle résolu pour l'instant.", es = "Aún no has resuelto ningún puzle.", de = "Noch kein Rätsel gelöst." },
    ["Not counted"]                = { fr = "Non comptés", es = "No cuentan", de = "Zählt nicht" },
    ["hint, solution shown"]       = { fr = "indice, solution vue", es = "pista, solución vista", de = "Tipp, Lösung gezeigt" },
}
PuzzleStats.STRINGS = STRINGS

local extended = false
local function tr()
    local _ = require("i18n")
    if not extended and type(_.extend) == "function" then
        extended = true
        _.extend(STRINGS)
    end
    return _
end
PuzzleStats.tr = tr

-- ---------------------------------------------------------------------------
-- Days
-- ---------------------------------------------------------------------------

-- `t` is an os.date("*t") table.
function PuzzleStats.dayNumber(t)
    local noon  = os.time{ year = t.year, month = t.month, day = t.day, hour = 12 }
    local epoch = os.time{ year = 1970, month = 1, day = 2, hour = 12 } - 86400
    return math.floor((noon - epoch) / 86400 + 0.5)
end

function PuzzleStats.today(now)
    return PuzzleStats.dayNumber(os.date("*t", now))
end

-- "2026-12-09" (the date level-bank games keep with a daily level) -> day.
function PuzzleStats.dayOfDate(s)
    local y, m, d = tostring(s or ""):match("^(%d%d%d%d)-(%d%d)-(%d%d)$")
    if not y then return nil end
    return PuzzleStats.dayNumber{ year = tonumber(y), month = tonumber(m), day = tonumber(d) }
end

-- DailySeed.today()'s value (year * 1000 + day of the year) -> day.
function PuzzleStats.dayOfSeed(seed)
    seed = tonumber(seed)
    if not seed then return nil end
    local y, yday = math.floor(seed / 1000), seed % 1000
    -- os.time normalises 1 January + (yday - 1) days.
    return PuzzleStats.dayNumber(os.date("*t", os.time{ year = y, month = 1, day = yday, hour = 12 }))
end

-- A streak as it stands on `today`: still alive the day after its last day,
-- broken (0) once a whole day went by without one.
function PuzzleStats.liveStreak(last_day, streak, today)
    if not last_day or not streak then return 0 end
    if today - last_day > 1 then return 0 end
    return streak
end

-- One more day with a solve: same day changes nothing, the next day adds
-- one, a gap starts again at 1. A day before the last one (the clock moved
-- back, yesterday's daily finished late) leaves the streak alone.
local function advance(last_day, streak, day)
    if not last_day or not streak or streak < 1 then return day, 1 end
    if day == last_day then return last_day, streak end
    if day == last_day + 1 then return day, streak + 1 end
    if day < last_day then return last_day, streak end
    return day, 1
end
PuzzleStats.advance = advance

-- ---------------------------------------------------------------------------
-- The records (pure)
-- ---------------------------------------------------------------------------

-- A size or level: a string, or { msgid, args... } for a label to format
-- once translated ({ "%1 disks", 5 }).
local function labelKey(l)
    if type(l) == "table" then
        local parts = {}
        for i = 1, #l do parts[i] = tostring(l[i]) end
        return table.concat(parts, "/")
    end
    return tostring(l or "")
end

function PuzzleStats.keyOf(info)
    if not info or (info.size == nil and info.level == nil) then return nil end
    return labelKey(info.size) .. "|" .. labelKey(info.level)
end

-- Adds one solve to `rec` (the stored table, or nil) and returns it with
-- what changed: { new_best = bool, streak = n }.
--   info: { size, level, time (seconds), daily = day or nil }
--   day:  the day of the solve
function PuzzleStats.apply(rec, info, day)
    rec = type(rec) == "table" and rec or {}
    rec.solved = (tonumber(rec.solved) or 0) + 1
    if info.daily then rec.daily = (tonumber(rec.daily) or 0) + 1 end
    rec.day, rec.streak = advance(tonumber(rec.day), tonumber(rec.streak), day)
    rec.best_streak = math.max(tonumber(rec.best_streak) or 0, rec.streak)
    local result = { new_best = false, streak = rec.streak }
    local key = PuzzleStats.keyOf(info)
    if key then
        rec.best = type(rec.best) == "table" and rec.best or {}
        local b = type(rec.best[key]) == "table" and rec.best[key] or { size = info.size, level = info.level }
        b.n = (tonumber(b.n) or 0) + 1
        local t = tonumber(info.time)
        if t and t > 0 then
            t = math.floor(t + 0.5)
            if not tonumber(b.t) or t < b.t then
                -- The first time at a size and level is no "new best" yet.
                result.new_best = tonumber(b.t) ~= nil
                b.t = t
            end
        end
        rec.best[key] = b
    end
    return rec, result
end

-- The Daily Challenge streak across every game: `row` is game_stats.lua's
-- "_daily_challenge" row (or nil), `day` the puzzle's day.
function PuzzleStats.applyDaily(row, day)
    row = type(row) == "table" and row or {}
    row.day, row.streak = advance(tonumber(row.day), tonumber(row.streak), day)
    row.best = math.max(tonumber(row.best) or 0, row.streak)
    return row
end

-- ---------------------------------------------------------------------------
-- Storage: the plugin's settings (PluginBase, or a sudoku variant's own)
-- ---------------------------------------------------------------------------

local function settingsOf(plugin)
    if plugin.ensureSettings then plugin:ensureSettings() end
    return plugin.settings
end

local function readSetting(plugin, key)
    if plugin.getSetting then return plugin:getSetting(key) end
    local s = settingsOf(plugin)
    return s and s:readSetting(key)
end

local function writeSetting(plugin, key, value)
    local s = settingsOf(plugin)
    if not s then return end
    if value == nil then s:delSetting(key) else s:saveSetting(key, value) end
    if plugin._requestFlush then plugin:_requestFlush() end
end

-- The plugin id, as game_stats.lua and the Dashboard know it.
function PuzzleStats.pluginId(plugin)
    if plugin.getPluginId then return plugin:getPluginId() end
    local f = plugin.settings_file
    return f and f:match("([^/\\]+)%.lua$") or plugin.name
end

function PuzzleStats.get(plugin)
    local rec = readSetting(plugin, PuzzleStats.KEY)
    return type(rec) == "table" and rec or {}
end

-- `key` (default "puzzle_current"): a game with several save slots keeps
-- one each (sudoku's Daily Challenge).
function PuzzleStats.current(plugin, key)
    local cur = readSetting(plugin, key or PuzzleStats.CURRENT)
    return type(cur) == "table" and cur or nil
end

function PuzzleStats.setCurrent(plugin, cur, key)
    key = key or PuzzleStats.CURRENT
    if cur and next(cur) == nil then cur = nil end
    if cur == nil and readSetting(plugin, key) == nil then return end
    writeSetting(plugin, key, cur)
end

-- Report today's (or `day`'s) Daily Challenge solved: the game's row in
-- game_stats.lua, and the streak row. Errors are swallowed: the records in
-- the plugin's settings matter more than the Dashboard's check mark.
function PuzzleStats.recordDaily(id, day)
    local ok, StatsExporter = pcall(require, "stats_exporter")
    if not ok or type(StatsExporter) ~= "table" then return end
    pcall(function()
        StatsExporter:record(PuzzleStats.DAILY_ROW, PuzzleStats.applyDaily(StatsExporter:get(PuzzleStats.DAILY_ROW), day))
        StatsExporter:record(id, { daily_day = day })
    end)
end

-- Record one solved puzzle. info: { size, level, time, assisted, daily }
-- (daily: the day of the Daily Challenge this puzzle is, or nil). An
-- assisted solve (a hint used, the solution shown) is not recorded.
-- Returns the result of apply(), or nil when nothing was recorded.
function PuzzleStats.record(plugin, info, now)
    if not plugin or type(info) ~= "table" or info.assisted then return nil end
    local day = PuzzleStats.today(now)
    local rec, result = PuzzleStats.apply(PuzzleStats.get(plugin), info, day)
    writeSetting(plugin, PuzzleStats.KEY, rec)
    if info.daily then PuzzleStats.recordDaily(PuzzleStats.pluginId(plugin), info.daily) end
    return result
end

-- ---------------------------------------------------------------------------
-- Watching a screen (game-common's ScreenBase and sudoku-common's BaseScreen)
--
-- screen:solveRecord() says whether the puzzle on screen is solved, and how:
-- nil while it is not, else { size, level, time, assisted, daily } -- time,
-- assisted and daily may be left out: time comes from the screen's or the
-- board's Timer, assisted from the board's hint count and the solution being
-- shown, daily from the Daily Challenge mark (markDaily).
--
-- observe() runs after every move (from updateStatus). A puzzle counts once,
-- on the move that solves it: the first look at a screen only notes whether
-- its puzzle is already solved (a solved save reopened is not solved again),
-- and "puzzle_current" remembers a puzzle counted until newPuzzle() (undo
-- the last move and solve it again: still one).
-- ---------------------------------------------------------------------------

local function timeOf(screen)
    local function elapsed(t)
        if type(t) == "table" and type(t.getElapsed) == "function" then return t:getElapsed() end
    end
    local board = type(screen.board) == "table" and screen.board or {}
    return elapsed(screen.timer) or elapsed(board.timer)
end

local function boardAssisted(board)
    if type(board) ~= "table" then return false end
    if type(board.getHintsUsed) == "function" and (tonumber(board:getHintsUsed()) or 0) > 0 then
        return true
    end
    return false
end

local function showingSolution(board)
    return type(board) == "table" and type(board.isShowingSolution) == "function"
        and board:isShowingSolution() and true or false
end

local function soloMode(plugin)
    local mode = plugin and plugin.launch_mode
    return mode == nil or mode == "solo"
end

-- What is known of the puzzle on screen ("puzzle_current"), in the slot
-- the screen names (screen:recordsSlot(), optional). A screen whose new
-- puzzles do not all go through one place gives screen:puzzleKey(), a
-- string naming the puzzle (its solution grid, say): what was noted for
-- another puzzle is then ignored.
local function slotKey(screen)
    local slot = type(screen.recordsSlot) == "function" and screen:recordsSlot() or nil
    return slot and (PuzzleStats.CURRENT .. "_" .. slot) or PuzzleStats.CURRENT
end

local function readCurrent(screen)
    local cur = PuzzleStats.current(screen.plugin, slotKey(screen))
    if cur and type(screen.puzzleKey) == "function" and cur.key ~= screen:puzzleKey() then
        return nil
    end
    return cur
end

local function writeCurrent(screen, cur)
    if cur and type(screen.puzzleKey) == "function" then cur.key = screen:puzzleKey() end
    PuzzleStats.setCurrent(screen.plugin, cur, slotKey(screen))
end

function PuzzleStats.observe(screen)
    local plugin = screen.plugin
    if type(screen.solveRecord) ~= "function" or not plugin or not soloMode(plugin) then return nil end
    local info = screen:solveRecord()
    if not info then
        screen._solve_seen = false
        -- A hint taken or the solution shown even once makes this puzzle
        -- assisted, also after the game is closed and opened again (boards
        -- do not save their hint count).
        if showingSolution(screen.board) or boardAssisted(screen.board) then
            local cur = readCurrent(screen) or {}
            if not cur.assisted then
                cur.assisted = true
                writeCurrent(screen, cur)
            end
        end
        return nil
    end
    if screen._solve_seen == nil then
        screen._solve_seen = true
        return nil
    end
    if screen._solve_seen then return nil end
    screen._solve_seen = true
    local cur = readCurrent(screen) or {}
    -- Already counted (solved, a move undone, solved again; or solved
    -- before the game was closed and opened again).
    if cur.recorded then return nil end
    if type(info) ~= "table" then info = {} end
    if info.time == nil then info.time = timeOf(screen) end
    if info.assisted == nil then
        info.assisted = cur.assisted or boardAssisted(screen.board)
    end
    if info.daily == nil then info.daily = cur.daily end
    if info.daily == false then info.daily = nil end
    writeCurrent(screen, { recorded = true })
    local result = PuzzleStats.record(plugin, info)
    screen._solve_result = result
    return result
end

-- A new puzzle replaces the one on screen.
function PuzzleStats.newPuzzle(screen)
    screen._solve_seen = nil
    screen._solve_result = nil
    if screen.plugin then PuzzleStats.setCurrent(screen.plugin, nil, slotKey(screen)) end
end

-- The player was helped on the puzzle on screen (a reveal that fills the
-- grid, which the board cannot tell from a solve): it will not count.
function PuzzleStats.markAssisted(screen)
    if not screen.plugin then return end
    local cur = readCurrent(screen) or {}
    if cur.assisted then return end
    cur.assisted = true
    writeCurrent(screen, cur)
end

-- The puzzle just built is the Daily Challenge of `day` (default today).
function PuzzleStats.markDaily(screen, day)
    if not screen.plugin then return end
    local cur = readCurrent(screen) or {}
    cur.daily = day or PuzzleStats.today()
    writeCurrent(screen, cur)
end

-- ---------------------------------------------------------------------------
-- The records screen
-- ---------------------------------------------------------------------------

function PuzzleStats.formatTime(secs)
    secs = math.floor(tonumber(secs) or 0)
    local h, m, s = math.floor(secs / 3600), math.floor(secs % 3600 / 60), secs % 60
    if h > 0 then return string.format("%d:%02d:%02d", h, m, s) end
    return string.format("%02d:%02d", m, s)
end

-- Level ids games keep (board.difficulty), and the English msgid shown.
local LEVEL_MSGID = {
    beginner = "Beginner", easy = "Easy", medium = "Medium", normal = "Normal",
    intermediate = "Intermediate", hard = "Hard", advanced = "Advanced",
    expert = "Expert", master = "Master",
}
PuzzleStats.LEVEL_MSGID = LEVEL_MSGID

local LEVEL_RANK = {
    beginner = 1, easy = 2, medium = 3, normal = 3, intermediate = 3,
    hard = 4, advanced = 5, expert = 6, master = 7,
}

-- The rows of best times, smallest size first, then by level.
function PuzzleStats.sortedBest(rec)
    local list = {}
    for _k, b in pairs(type(rec.best) == "table" and rec.best or {}) do
        if type(b) == "table" then list[#list + 1] = b end
    end
    local function num(s)
        if type(s) == "table" then return tonumber(s[2]) or math.huge end
        return tonumber(tostring(s or ""):match("%d+")) or math.huge
    end
    local function rank(l) return LEVEL_RANK[tostring(l or ""):lower()] or 99 end
    table.sort(list, function(a, b)
        local na, nb = num(a.size), num(b.size)
        if na ~= nb then return na < nb end
        local sa, sb = labelKey(a.size), labelKey(b.size)
        if sa ~= sb then return sa < sb end
        local ra, rb = rank(a.level), rank(b.level)
        if ra ~= rb then return ra < rb end
        return tostring(a.level) < tostring(b.level)
    end)
    return list
end

-- The rows for KeyValuePage: { key, value } pairs and "----" separators.
function PuzzleStats.rows(rec, today)
    local _ = tr()
    local T = require("ffi/util").template
    local function days(n) return n == 1 and _("1 day") or T(_("%1 days"), n) end
    local function label(l)
        if type(l) == "table" then
            local args = {}
            for i = 2, #l do args[#args + 1] = l[i] end
            return T(_(tostring(l[1])), (table.unpack or unpack)(args))
        end
        return _(tostring(l))
    end
    local rows = {}
    if (tonumber(rec.solved) or 0) == 0 then
        rows[#rows + 1] = { _("No puzzle solved yet."), "" }
    else
        rows[#rows + 1] = { _("Puzzles solved"), tostring(rec.solved) }
        if (tonumber(rec.daily) or 0) > 0 then
            rows[#rows + 1] = { _("Daily Challenges solved"), tostring(rec.daily) }
        end
        rows[#rows + 1] = { _("Current streak"), days(PuzzleStats.liveStreak(rec.day, rec.streak, today)) }
        rows[#rows + 1] = { _("Best streak"), days(tonumber(rec.best_streak) or 0) }
        local best = PuzzleStats.sortedBest(rec)
        if #best > 0 then
            -- A game without a clock (sudoku) lists counts only.
            local timed = false
            for _i, b in ipairs(best) do timed = timed or b.t ~= nil end
            rows[#rows + 1] = "----"
            rows[#rows + 1] = { timed and _("Best time (puzzles solved)") or _("Solved by size and level"), "" }
            for _i, b in ipairs(best) do
                local parts = {}
                if b.size and b.size ~= "" then parts[#parts + 1] = label(b.size) end
                if b.level and b.level ~= "" then
                    parts[#parts + 1] = LEVEL_MSGID[b.level] and _(LEVEL_MSGID[b.level]) or label(b.level)
                end
                local value = tostring(b.n or 0)
                if timed then
                    value = T("%1 (%2)", b.t and PuzzleStats.formatTime(b.t) or "—", b.n or 0)
                end
                rows[#rows + 1] = { table.concat(parts, " · "), value }
            end
        end
    end
    rows[#rows + 1] = "----"
    -- Why a puzzle the player finished may be missing.
    rows[#rows + 1] = { _("Not counted"), _("hint, solution shown") }
    return rows
end

function PuzzleStats.show(plugin, title)
    local _ = tr()
    local KeyValuePage = require("ui/widget/keyvaluepage")
    local UIManager = require("ui/uimanager")
    UIManager:show(KeyValuePage:new{
        title    = title and (title .. " · " .. _("Records")) or _("Records"),
        kv_pairs = PuzzleStats.rows(PuzzleStats.get(plugin), PuzzleStats.today()),
    })
end

-- The game menu's entry.
function PuzzleStats.menuItem(plugin, title)
    local _ = tr()
    return { text = _("Records"), callback = function() PuzzleStats.show(plugin, title) end }
end

return PuzzleStats
