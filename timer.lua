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

-- The clock, in seconds (a float). os.time() counts whole seconds, so a
-- countdown read from it ended up to a second early or late and a tick could
-- skip a displayed second. In KOReader, ui/time gives microseconds:
--   * CLOCK_BOOTTIME where the kernel has it (Linux 2.6.39+), else
--     CLOCK_MONOTONIC(_COARSE, 1-10 ms resolution): neither jumps when the
--     wall clock is set (NTP, the user, a time zone change), unlike os.time().
--   * BOOTTIME keeps counting through a suspend and a standby, MONOTONIC does
--     not. A suspend is cut out by suspendAll/resumeAll either way. A standby
--     (the CPU sleeping between two ticks, autostandby) is real time a
--     countdown must count: BOOTTIME does; the kernels without it (Kobo Aura,
--     2.6.35) cannot standby, so MONOTONIC loses nothing there.
-- Elsewhere (busted specs, a KOReader without ui/time or with a stub that
-- lacks these functions) it falls back to os.time(), read at each call so
-- specs can stub it. Specs may also replace Timer.now with their own clock.
-- Only differences of this clock are used: its origin is never saved.
local function pickClock()
    local ok, time = pcall(require, "ui/time")
    if ok and type(time) == "table" and type(time.to_s) == "function" then
        local read = time.boottime_or_monotonic_coarse or time.now
        if type(read) == "function" and type(read()) == "number" then
            local to_s = time.to_s
            return function() return to_s(read()) end
        end
    end
    return function() return os.time() end
end
Timer.now = pickClock()

-- Every running timer, so that a sleep of the reader can pause them all
-- (Timer.suspendAll / resumeAll, called by ScreenBase on Suspend / Resume):
-- the clock may keep going while the reader sleeps, and a puzzle left open
-- overnight used to show eight more hours. Weak keys: a timer nothing else
-- holds drops out by itself.
local running = setmetatable({}, { __mode = "k" })
local paused  = setmetatable({}, { __mode = "k" })

function Timer:new()
    return setmetatable({
        _elapsed  = 0,    -- accumulated seconds (before last start), a float
        _start_at = nil,  -- Timer.now() when last started, or nil if stopped
    }, self)
end

function Timer:start()
    paused[self] = nil
    if not self._start_at then
        self._start_at = Timer.now()
    end
    running[self] = true
end

function Timer:stop()
    paused[self] = nil
    running[self] = nil
    if self._start_at then
        self._elapsed  = self._elapsed + (Timer.now() - self._start_at)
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

-- Returns total elapsed seconds (float, sub-second in KOReader). A countdown
-- shows `total - math.floor(t:getElapsed())`: whole seconds, reaching 0
-- exactly when `total` seconds have gone by.
function Timer:getElapsed()
    local total = self._elapsed
    if self._start_at then
        total = total + (Timer.now() - self._start_at)
    end
    return total
end

-- Seconds until the whole-second count (math.floor(getElapsed())) next goes
-- up, plus a few ms so a tick scheduled with it lands just past the change:
-- `schedule(t:untilNextSecond(), tick)` keeps a once-a-second display in
-- step with the clock instead of drifting by each repaint's duration.
-- 1 when the timer is stopped.
function Timer:untilNextSecond()
    if not self._start_at then return 1 end
    local e = self:getElapsed()
    return math.floor(e) + 1 - e + 0.01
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

-- Reads old saves (whole seconds) and new ones (a float) alike; a save read
-- by an older timer.lua is fine too (it only does tonumber(elapsed)).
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
