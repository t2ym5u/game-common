-- ---------------------------------------------------------------------------
-- Timer — elapsed-time tracker for game sessions
--
-- Usage:
--   local Timer = require("timer")
--   local t = Timer:new()
--   t:start()
--   ...
--   print(t:format())   -- "04:37"
--   t:stop()
--   local data = t:serialize()
--   -- later:
--   t:load(data)
-- ---------------------------------------------------------------------------

local Timer = {}
Timer.__index = Timer

-- Every running timer, so that a sleep of the reader can pause them all
-- (Timer.suspendAll / resumeAll, called by ScreenBase on Suspend / Resume):
-- os.time() keeps going while the reader sleeps, and a puzzle left open
-- overnight used to show eight more hours. Weak keys: a timer nothing else
-- holds drops out by itself.
local running = setmetatable({}, { __mode = "k" })
local paused  = setmetatable({}, { __mode = "k" })

function Timer:new()
    return setmetatable({
        _elapsed  = 0,    -- accumulated seconds (before last start)
        _start_at = nil,  -- os.time() when last started, or nil if stopped
    }, self)
end

function Timer:start()
    paused[self] = nil
    if not self._start_at then
        self._start_at = os.time()
    end
    running[self] = true
end

function Timer:stop()
    paused[self] = nil
    running[self] = nil
    if self._start_at then
        self._elapsed  = self._elapsed + (os.time() - self._start_at)
        self._start_at = nil
    end
end

function Timer:reset()
    paused[self] = nil
    running[self] = nil
    self._elapsed  = 0
    self._start_at = nil
end

-- The reader goes to sleep: stop every running timer, remembering which.
function Timer.suspendAll()
    local list = {}
    for t in pairs(running) do list[#list + 1] = t end
    for _i, t in ipairs(list) do
        t:stop()
        paused[t] = true
    end
end

-- The reader wakes up: restart the timers suspendAll stopped (not one that
-- was stopped, reset or restarted by the game in between).
function Timer.resumeAll()
    local list = {}
    for t in pairs(paused) do list[#list + 1] = t end
    for _i, t in ipairs(list) do t:start() end
end

function Timer:isRunning()
    return self._start_at ~= nil
end

-- Returns total elapsed seconds (float).
function Timer:getElapsed()
    local total = self._elapsed
    if self._start_at then
        total = total + (os.time() - self._start_at)
    end
    return total
end

-- Returns "MM:SS" string.
function Timer:format()
    local secs  = math.floor(self:getElapsed())
    local m     = math.floor(secs / 60)
    local s     = secs % 60
    return string.format("%02d:%02d", m, s)
end

-- Returns "HH:MM:SS" for elapsed >= 1 hour, "MM:SS" otherwise.
function Timer:formatLong()
    local secs = math.floor(self:getElapsed())
    local h    = math.floor(secs / 3600)
    local m    = math.floor((secs % 3600) / 60)
    local s    = secs % 60
    if h > 0 then
        return string.format("%02d:%02d:%02d", h, m, s)
    end
    return string.format("%02d:%02d", m, s)
end

-- ---------------------------------------------------------------------------
-- Persistence
-- ---------------------------------------------------------------------------

-- Reads the clock without stopping it: games save after every move, and a
-- serialize() that stopped the timer froze it at the first move.
function Timer:serialize()
    return {
        elapsed     = self:getElapsed(),
        was_running = self._start_at ~= nil,
    }
end

function Timer:load(data)
    if type(data) ~= "table" then return end
    self._elapsed  = tonumber(data.elapsed) or 0
    self._start_at = nil
    running[self] = nil
    if data.was_running then
        self:start()
    end
end

return Timer
