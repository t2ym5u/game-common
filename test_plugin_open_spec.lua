-- PluginBase:showGame with a saved game this version cannot read: the
-- screen's creation used to raise at every launch, so the game could no
-- longer be opened at all (audit 2026-12-08). And the play time leaves out
-- the time the reader slept with the game open.
local DIR = debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])") or "./"

local shown, confirms, warned = {}, {}, {}
local UIManager = {
    show = function(_, w) shown[#shown + 1] = w end,
    scheduleIn = function() end, unschedule = function() end, close = function() end,
}
local function stub(name, value)
    package.preload[name] = function() return value end
end
local function class(tag)
    return { new = function(_, o) o = o or {}; o.tag = tag; if tag == "confirm" then confirms[#confirms + 1] = o end; return o end }
end
stub("datastorage", { getSettingsDir = function() return "/tmp" end })
stub("luasettings", { open = function() return {} end })
stub("ui/uimanager", UIManager)
stub("ui/widget/container/widgetcontainer", {
    extend = function(self, o) o = o or {}; o.__index = o; return setmetatable(o, { __index = self }) end,
})
stub("ui/widget/confirmbox", class("confirm"))
stub("ui/widget/infomessage", class("info"))
stub("logger", { warn = function(...) warned[#warned + 1] = table.concat({ ... }, " ") end })
stub("i18n", setmetatable({ lang = function() return "en" end }, { __call = function(_, s) return s end }))
local recorded
stub("stats_exporter", { get = function() return nil end, record = function(_, _, rec) recorded = rec end })
stub("games_menu", {})
stub("ffi/util", { template = function(s) return s end })

local PluginBase = dofile(DIR .. "plugin_base.lua")

local function newPlugin(data, create)
    local p = setmetatable({ name = "testgame" }, { __index = PluginBase })
    p.ensureSettings = function() end
    p.settings = {
        data = data,
        readSetting = function(_, k) return data[k] end,
        saveSetting = function(_, k, v) data[k] = v end,
        delSetting = function(_, k) data[k] = nil end,
        flush = function() end,
    }
    p.createScreen = create
    return p
end

describe("PluginBase:showGame", function()
    before_each(function() shown, confirms, warned = {}, {}, {} end)

    it("opens the game when its screen builds", function()
        local p = newPlugin({}, function() return { tag = "screen" } end)
        p:showGame()
        assert.are.equal("screen", shown[1].tag)
        assert.are.equal(shown[1], p.screen)
    end)

    it("offers a new game instead of failing when the saved game cannot be read", function()
        local data = { state = { old = true }, party_state = { x = 1 }, difficulty = "hard" }
        local p = newPlugin(data, function(self)
            if self.settings:readSetting("state") then error("bad save") end
            return { tag = "screen" }
        end)
        p:showGame()
        assert.is_nil(p.screen)
        assert.are.equal(1, #confirms)
        assert.truthy(warned[1]:find("bad save", 1, true))
        confirms[1].ok_callback()
        assert.is_nil(data.state)
        assert.is_nil(data.party_state)
        assert.are.equal("hard", data.difficulty)   -- settings are kept
        assert.are.equal("screen", p.screen.tag)
    end)

    it("keeps the saved game when the player declines", function()
        local data = { state = { old = true } }
        local p = newPlugin(data, function() error("bad save") end)
        p:showGame()
        assert.is_table(data.state)
        assert.is_nil(p.screen)
    end)
end)

describe("PluginBase play time", function()
    local real_time = os.time
    local now
    before_each(function()
        now = 10000
        os.time = function() return now end -- luacheck: ignore
    end)
    after_each(function() os.time = real_time end) -- luacheck: ignore

    it("leaves out the time the reader slept", function()
        local p = newPlugin({}, function() return {} end)
        p:showGame()
        now = now + 120
        p:pauseSession()
        now = now + 8 * 3600
        p:resumeSession()
        now = now + 30
        p:onScreenClosed()
        assert.are.equal(150, recorded.time_played)
    end)

    it("counts a game closed while asleep up to the sleep", function()
        local p = newPlugin({}, function() return {} end)
        p:showGame()
        now = now + 40
        p:pauseSession()
        now = now + 1000
        p:onScreenClosed()
        assert.are.equal(40, recorded.time_played)
    end)
end)
