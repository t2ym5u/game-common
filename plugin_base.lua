local DataStorage     = require("datastorage")
local LuaSettings     = require("luasettings")
local UIManager       = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local _               = require("i18n")
local StatsExporter   = require("stats_exporter")
local GamesMenu       = require("games_menu")
local T               = require("ffi/util").template

-- ---------------------------------------------------------------------------
-- PluginBase — shared plugin lifecycle for all game plugins
--
-- Subclasses must set:
--   name        (string)  — unique plugin id, used as settings file name
--   menu_text   (string)  — label shown in Tools → Games
--   menu_hint   (string)  — unused since 1.9.0 (every game is listed under
--                           Tools → Games, see games_menu.lua); kept so the
--                           subclasses that still set it need no change
--
-- `name` must match the plugin's directory basename: since KOReader 2026.03
-- (PR #15096) PluginLoader overwrites plugin_module.name with the directory
-- name unconditionally, so anything else here is silently discarded.
--
-- Subclasses must implement:
--   :createScreen()       — return a new ScreenBase subclass instance
--
-- Subclasses may set:
--   party_mode  (boolean) — the game also has a mode for several players
--                           around one reader. It is then listed twice under
--                           Tools → Games: as itself in its own category, and
--                           as "<menu_text> · multiplayer" under Party & quiz.
--                           :createScreen() reads self.launch_mode ("solo" or
--                           "party") to know which one was picked; a screen
--                           that lets the player switch mode sets
--                           plugin.launch_mode too, so "Recently played"
--                           follows the mode last played.
--   duo_mode    (boolean) — the game also has a mode for two players with a
--                           reader each (see duo.lua), listed a third time
--                           as "<menu_text> · two readers" under Two
--                           readers; launch_mode is then "duo".
--   duo_menu_text (string) — the label of that entry, when the two-reader
--                           game has a name of its own.
--
-- Subclasses may override:
--   :addToMainMenu(menu_items)  — for extra menu entries
-- ---------------------------------------------------------------------------

local PluginBase = WidgetContainer:extend{
    name        = "game",
    menu_text   = _("Game"),
    menu_hint   = "tools",
    party_mode  = false,
    duo_mode    = false,
    launch_mode = "solo",
    is_doc_only = false,
}

-- ---------------------------------------------------------------------------
-- Settings
-- ---------------------------------------------------------------------------

-- Stable plugin id.
--
-- self.name is NOT stable: ReaderUI/FileManager:registerModule() rewrites it
-- to "reader"..name / "filemanager"..name right after the instance is built,
-- so anything reading self.name after :init() sees a different string
-- depending on where the game was launched from. Capture it once, at init
-- time, and key settings and stats on that instead.
function PluginBase:getPluginId()
    if not self.plugin_id then
        self.plugin_id = self.name
    end
    return self.plugin_id
end

function PluginBase:ensureSettings()
    if not self.settings_file then
        self.settings_file = DataStorage:getSettingsDir() .. "/" .. self:getPluginId() .. ".lua"
    end
    if not self.settings then
        self.settings = LuaSettings:open(self.settings_file)
    end
end

-- ---------------------------------------------------------------------------
-- Writing the settings file
--
-- saveState / saveSetting change the settings in memory at once, and write
-- the file a few seconds later, once for any number of changes. A write is
-- a full dump of the file (seen history included), a backup and an fsync:
-- measured 2026-11-24 on the emulator, 0.5 ms for a 9x9 grid with notes up
-- to 7 ms with a 3 000-item seen history, i.e. ~13-170 ms of CPU a move on a
-- Kobo, before the flash write itself. Games saved after every move.
--
-- The file is still written whenever it matters: when the game closes
-- (closeScreen), and on KOReader's FlushSettings event, which it sends
-- before suspend, power-off, USB mass storage, exit, and to a widget it
-- closes. A crash loses at most FLUSH_DELAY seconds of play.
-- ---------------------------------------------------------------------------

PluginBase.FLUSH_DELAY = 3

function PluginBase:_requestFlush()
    self._flush_dirty = true
    if self._flush_pending then return end
    self._flush_pending = function()
        self._flush_pending = nil
        self:flushSettings()
    end
    UIManager:scheduleIn(self.FLUSH_DELAY, self._flush_pending)
end

-- Write now whatever is waiting. Safe to call at any time.
function PluginBase:flushSettings()
    if self._flush_pending then
        UIManager:unschedule(self._flush_pending)
        self._flush_pending = nil
    end
    if self._flush_dirty and self.settings then
        self._flush_dirty = false
        self.settings:flush()
    end
end

-- KOReader broadcasts FlushSettings to the file manager or reader and their
-- modules (this plugin). Returns nothing, so the event goes on to the others.
function PluginBase:onFlushSettings()
    self:flushSettings()
end

function PluginBase:saveState(data, key)
    self:ensureSettings()
    self.settings:saveSetting(key or "state", data)
    self:_requestFlush()
end

function PluginBase:loadState(key)
    self:ensureSettings()
    return self.settings:readSetting(key or "state")
end

function PluginBase:saveSetting(key, value)
    self:ensureSettings()
    self.settings:saveSetting(key, value)
    self:_requestFlush()
end

function PluginBase:getSetting(key, default)
    self:ensureSettings()
    local v = self.settings:readSetting(key)
    if v == nil then return default end
    return v
end

-- ---------------------------------------------------------------------------
-- Game language (games with content in several languages)
--
-- By default a game follows KOReader's interface language. A language picked
-- in the game's own menu (setLang) holds as long as KOReader's language stays
-- the one it was picked under ("lang_ko"); once KOReader changes language,
-- the game follows it again. A choice saved before 1.15.0 has no "lang_ko"
-- and is dropped: games either ignored KOReader altogether (seven word games
-- started in English whatever its language) or kept English for good after
-- it was tried once.
--
-- supported: the languages the game has content for (default fr, en); when
-- KOReader's language is not among them, `fallback` if given, else English
-- if supported, else the first one. key: the setting holding the choice
-- (default "lang"; a multiplayer mode with its own language passes its own,
-- e.g. "party_lang"); KOReader's language at that time is kept in key.."_ko".
-- ---------------------------------------------------------------------------

local function koreaderLang()
    return (G_reader_settings and G_reader_settings:readSetting("language") or "en"):sub(1, 2)
end

function PluginBase:getLang(supported, fallback, key)
    key = key or "lang"
    supported = supported or { "fr", "en" }
    local ok = {}
    for _i, l in ipairs(supported) do ok[l] = true end
    local ko = koreaderLang()
    local saved = self:getSetting(key)
    if saved and ok[saved] and self:getSetting(key .. "_ko") == ko then return saved end
    if ok[ko] then return ko end
    if fallback and ok[fallback] then return fallback end
    return ok.en and "en" or supported[1]
end

function PluginBase:setLang(lang, key)
    key = key or "lang"
    self:saveSetting(key, lang)
    self:saveSetting(key .. "_ko", koreaderLang())
end

-- ---------------------------------------------------------------------------
-- Menu registration
-- ---------------------------------------------------------------------------

-- Deliberately no Dispatcher:registerAction() here. Exposing each game as a
-- gesture action would put one entry per installed plugin into KOReader's
-- action picker -- around 60 of them on a full install -- which buries the
-- actions a reader actually reaches for. Games are launched from the Tools
-- menu instead — all of them from its one "Games" entry (games_menu.lua),
-- grouped by category, rather than one Tools entry each.
-- Dashboard registers the one action that does make sense: open the
-- games' home screen.

function PluginBase:init()
    self:ensureSettings()
    self.ui.menu:registerToMainMenu(self)
end

-- Timestamp field of the game_stats.lua row that each mode's menu entry
-- sorts "Recently played" by (last_played is kept for Dashboard).
local MODE_FIELD = { solo = "last_solo_played", party = "last_party_played", duo = "last_duo_played" }

function PluginBase:addToMainMenu(menu_items)
    local id = self:getPluginId()
    if not self.party_mode and not self.duo_mode then
        GamesMenu.add(menu_items, {
            id     = id,
            label  = self.menu_text,
            launch = function() self:showGame() end,
        })
        return
    end
    GamesMenu.add(menu_items, {
        id          = id,
        label       = self.menu_text,
        stats_field = MODE_FIELD.solo,
        launch      = function() self:showGame("solo") end,
    })
    if self.party_mode then
        GamesMenu.add(menu_items, {
            id          = id .. ":party",
            label       = T(_("%1 · multiplayer"), self.menu_text),
            category    = "party",
            stats_id    = id,
            stats_field = MODE_FIELD.party,
            launch      = function() self:showGame("party") end,
        })
    end
    if self.duo_mode then
        GamesMenu.add(menu_items, {
            id          = id .. ":duo",
            label       = self.duo_menu_text or T(_("%1 · two readers"), self.menu_text),
            category    = "duo",
            stats_id    = id,
            stats_field = MODE_FIELD.duo,
            launch      = function() self:showGame("duo") end,
        })
    end
end

-- ---------------------------------------------------------------------------
-- KOReader >= 2026.07 plugin management (PluginLoader, PR #15240)
--
-- :stopPlugin() is called before the plugin directory is deleted, and
-- :deletePluginSettings() when the user asks for the settings to go too.
-- PluginLoader removes self.settings_file itself, so all that is left here is
-- this plugin's row in the shared game_stats.lua -- otherwise a deleted game
-- keeps showing up in Dashboard's stats forever.
-- ---------------------------------------------------------------------------

function PluginBase:stopPlugin()
    -- Write now: a write still pending would recreate the settings file
    -- after PluginLoader has deleted it.
    self:flushSettings()
    if self.screen then
        UIManager:close(self.screen)
        self.screen = nil
    end
end

function PluginBase:deletePluginSettings()
    StatsExporter:remove(self:getPluginId())
end

-- ---------------------------------------------------------------------------
-- Screen lifecycle
-- ---------------------------------------------------------------------------

-- mode: "solo" or "party", only meaningful when self.party_mode is set.
function PluginBase:showGame(mode)
    if self.screen then return end
    if mode then
        self.launch_mode = mode
    elseif self.launch_mode == "duo" then
        -- Callers that pass no mode (Dashboard's tiles) mean the game
        -- itself: the two-reader mode is only ever opened by its own entry.
        self.launch_mode = "solo"
    end
    self._session_start = os.time()
    self._session_paused_at = nil
    -- A save this version cannot read (its format changed, a file cut
    -- short) used to raise here at every launch: the game could no longer
    -- be opened at all. The error is logged, and the player may drop the
    -- saved game and start afresh.
    local ok, screen = pcall(self.createScreen, self)
    if not ok then
        self._session_start = nil
        local logger = require("logger")
        logger.warn(self:getPluginId() .. ": could not open the game:", screen)
        self:offerFreshStart(screen)
        return
    end
    self.screen = screen
    UIManager:show(self.screen)
end

-- The saved game's keys: "state" (loadState's default) and every
-- "<mode>_state" (party_state, duo_state...).
function PluginBase:savedGameKeys()
    self:ensureSettings()
    local keys = {}
    for k in pairs(self.settings.data or {}) do
        if type(k) == "string" and (k == "state" or k:match("_state$")) then keys[#keys + 1] = k end
    end
    table.sort(keys)
    return keys
end

function PluginBase:offerFreshStart(err)
    local ConfirmBox = require("ui/widget/confirmbox")
    UIManager:show(ConfirmBox:new{
        text = _("This game could not be opened: its saved game may come from another version.") .. "\n\n"
            .. _("Delete the saved game and start a new one? Settings and statistics are kept."),
        ok_text = _("New game"),
        ok_callback = function()
            for _i, k in ipairs(self:savedGameKeys()) do self.settings:delSetting(k) end
            self:flushSettings()
            local ok, screen = pcall(self.createScreen, self)
            if not ok then
                require("logger").warn(self:getPluginId() .. ": still cannot open the game:", screen)
                local InfoMessage = require("ui/widget/infomessage")
                UIManager:show(InfoMessage:new{
                    text = _("This game could not be opened.") .. "\n" .. tostring(screen):sub(1, 200),
                })
                return
            end
            self._session_start = os.time()
            self.screen = screen
            UIManager:show(self.screen)
        end,
    })
    return err
end

-- The reader sleeps with the game open: the play time does not count it.
function PluginBase:pauseSession()
    if self._session_start and not self._session_paused_at then
        self._session_paused_at = os.time()
    end
end

function PluginBase:resumeSession()
    if self._session_start and self._session_paused_at then
        self._session_start = self._session_start + math.max(0, os.time() - self._session_paused_at)
    end
    self._session_paused_at = nil
end

function PluginBase:onScreenClosed()
    self:resumeSession()
    local elapsed = self._session_start and (os.time() - self._session_start) or 0
    self._session_start = nil
    local id  = self:getPluginId()
    local cur = StatsExporter:get(id) or {}
    local rec = {
        sessions    = (cur.sessions or 0) + 1,
        last_played = os.time(),
        time_played = (cur.time_played or 0) + elapsed,
    }
    if self.party_mode or self.duo_mode then
        rec[MODE_FIELD[self.launch_mode] or MODE_FIELD.solo] = rec.last_played
    end
    StatsExporter:record(id, rec)
    self.screen = nil
end

-- Stub — subclasses must implement this and return a Screen instance.
function PluginBase:createScreen()
    error(self:getPluginId() .. ": createScreen() not implemented")
end

return PluginBase
