-- Spec for game_display.lua: the "Display" settings shared by every game
-- (text size, grid lines, side of the landscape controls). The defaults must
-- leave everything exactly as before; the other values scale, mirror and
-- persist in KOReader's settings.
local DIR = debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])") or "./"

describe("GameDisplay", function()
    local saved = {}
    local GameDisplay, store, flushes, Size, HorizontalGroup

    local function class(base)
        base = base or {}
        base.__index = base
        function base:extend(t) t = t or {}; setmetatable(t, self); self.__index = self; return t end
        function base:new(t) t = self:extend(t); if t.init then t:init() end; return t end
        return base
    end

    setup(function()
        saved.path = package.path
        package.path = DIR .. "?.lua;" .. package.path
        saved.loaded = {}
        for k, v in pairs(package.loaded) do saved.loaded[k] = v end
        saved.grs = _G.G_reader_settings
        package.loaded["game_display"] = nil
        Size = { line = { thin = 1, medium = 2, thick = 3 } }
        package.loaded["ui/size"] = Size
        HorizontalGroup = class()
        function HorizontalGroup:resetLayout() self.reset = true end
        package.loaded["ui/widget/horizontalgroup"] = HorizontalGroup
        package.loaded["ui/font"] = {
            sizemap = { smallinfofont = 22 },
            getFace = function(_, name, size) return { name = name, size = size } end,
        }
        package.loaded["i18n"] = setmetatable({ lang = function() return "en" end, extend = function() end },
            { __call = function(_, s) return s end })
        GameDisplay = require("game_display")
    end)

    teardown(function()
        for k in pairs(package.loaded) do
            if saved.loaded[k] == nil then package.loaded[k] = nil end
        end
        for k, v in pairs(saved.loaded) do package.loaded[k] = v end
        package.path = saved.path
        _G.G_reader_settings = saved.grs
    end)

    before_each(function()
        store, flushes = {}, 0
        _G.G_reader_settings = {
            readSetting = function(_, k) return store[k] end,
            saveSetting = function(_, k, v) store[k] = v end,
            delSetting  = function(_, k) store[k] = nil end,
            flush       = function() flushes = flushes + 1 end,
        }
    end)

    it("defaults to today's look, and helpers return their input untouched", function()
        assert.are.same({ text = "normal", lines = "normal", controls = "right" }, GameDisplay.get())
        assert.are.equal(1, GameDisplay.textScale())
        assert.are.equal(20, GameDisplay.fontSize(20))
        assert.are.equal(1, GameDisplay.lineScale())
        assert.are.equal(3, GameDisplay.lineWidth(3))
        assert.is_nil(GameDisplay.statusFace().size) -- Font:getFace("smallinfofont"), no size
        local rows = { { { text = "A" } } }
        assert.are.equal(rows, GameDisplay.scaleButtonRows(rows))
        local row = HorizontalGroup:new{ "board", "gap", "controls" }
        GameDisplay.placeControls(row)
        assert.are.same({ "board", "gap", "controls" }, { row[1], row[2], row[3] })
    end)

    it("works without KOReader's settings (specs, early load)", function()
        _G.G_reader_settings = nil
        assert.are.equal("normal", GameDisplay.get().text)
        GameDisplay.set("text", "large") -- no error, nothing stored
        assert.are.equal("normal", GameDisplay.get().text)
    end)

    it("stores one shared key, drops default values, and flushes", function()
        GameDisplay.set("text", "large")
        assert.are.same({ text = "large" }, store[GameDisplay.KEY])
        assert.are.equal(1, flushes)
        GameDisplay.set("controls", "left")
        assert.are.same({ text = "large", controls = "left" }, store[GameDisplay.KEY])
        GameDisplay.set("text", "normal")
        GameDisplay.set("controls", "right")
        assert.is_nil(store[GameDisplay.KEY])
    end)

    it("reads an unknown value as the default", function()
        store[GameDisplay.KEY] = { text = "huge", lines = 7, controls = "top" }
        assert.are.same({ text = "normal", lines = "normal", controls = "right" }, GameDisplay.get())
    end)

    it("scales fonts and button labels, without touching the game's specs", function()
        GameDisplay.set("text", "large")
        assert.are.equal(25, GameDisplay.fontSize(20))
        assert.are.equal(28, GameDisplay.statusFace().size) -- 22 * 1.25 rounded
        local spec = { text = "Hint", id = "hint", callback = function() end }
        local spec2 = { text = "X", font_size = 16 }
        local out = GameDisplay.scaleButtonRows({ { spec, spec2 } })
        assert.are.equal(25, out[1][1].font_size)
        assert.are.equal(20, out[1][2].font_size)
        assert.are.equal("hint", out[1][1].id)
        assert.are.equal(spec.callback, out[1][1].callback)
        assert.is_nil(spec.font_size)
        GameDisplay.set("text", "xlarge")
        assert.are.equal(30, GameDisplay.fontSize(20))
    end)

    it("thickens Size.line only while painting, once when nested, and restores it on error", function()
        GameDisplay.set("lines", "thick")
        local seen, inner
        GameDisplay.withLines(function()
            seen = { Size.line.thin, Size.line.medium, Size.line.thick }
            GameDisplay.withLines(function() inner = Size.line.thin end)
        end)
        assert.are.same({ 2, 4, 6 }, seen) -- thin lines double
        assert.are.equal(2, inner)
        assert.are.same({ thin = 1, medium = 2, thick = 3 }, Size.line)
        assert.has_error(function()
            GameDisplay.withLines(function() error("boom") end)
        end)
        assert.are.same({ thin = 1, medium = 2, thick = 3 }, Size.line)
        assert.are.equal(4, GameDisplay.lineWidth(2))
        assert.are.equal(15, GameDisplay.lineWidth(10)) -- a bold border grows by half
        assert.are.equal(0, GameDisplay.lineWidth(0))
    end)

    it("mirrors the landscape row once, through single-child containers", function()
        GameDisplay.set("controls", "left")
        local row = HorizontalGroup:new{ "board", "gap", "controls" }
        local wrapped = { row }
        assert.are.equal(wrapped, GameDisplay.placeControls(wrapped))
        assert.are.same({ "controls", "gap", "board" }, { row[1], row[2], row[3] })
        assert.is_true(row.reset)
        GameDisplay.placeControls(wrapped) -- the same widget passed again stays mirrored
        assert.are.same({ "controls", "gap", "board" }, { row[1], row[2], row[3] })
        local other = { "a", "b" } -- not a HorizontalGroup: left alone
        GameDisplay.placeControls(other)
        assert.are.same({ "a", "b" }, other)
    end)

    it("adds Display before Rules, once", function()
        local items = { { text = "New game" }, { text = "Records" }, { text = "Rules" } }
        local out = GameDisplay.withMenuItem(items)
        assert.are.same({ "New game", "Records", "Display", "Rules" },
            { out[1].text, out[2].text, out[3].text, out[4].text })
        assert.are.equal(out, GameDisplay.withMenuItem(out))
        local no_rules = GameDisplay.withMenuItem({ { text = "New game" } })
        assert.are.equal("Display", no_rules[2].text)
    end)

    it("has fr/es/de for every string", function()
        for key, tr in pairs(GameDisplay.STRINGS) do
            for _, lang in ipairs({ "fr", "es", "de" }) do
                assert.is_string(tr[lang], key .. " " .. lang)
            end
        end
        for _, choice in ipairs(GameDisplay.CHOICES) do
            for _, v in ipairs(choice.values) do
                assert.is_table(GameDisplay.STRINGS[v[2]], v[2])
            end
        end
    end)

    it("is the same file in sudoku-common", function()
        local function read(p)
            local f = io.open(p, "rb"); if not f then return nil end
            local s = f:read("*a"); f:close(); return s
        end
        local other = read(DIR .. "../sudoku-common/game_display.lua")
        if other then assert.are.equal(read(DIR .. "game_display.lua"), other) end
    end)
end)
