-- Spec for KeyboardWidget, with KOReader's widgets stubbed: setKeyColor
-- recolors one key in place (Hangman used to rebuild its whole layout, 26+
-- Buttons, to shade one key), repaints only that key and refreshes its
-- rectangle.
local DIR = debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])") or "./"

describe("KeyboardWidget", function()
    local saved = {}
    local inits, repaints, dirty, freed, cleared
    local KeyboardWidget

    local function class(base)
        base = base or {}
        base.__index = base
        function base:extend(t) t = t or {}; t.__index = t; return setmetatable(t, self) end
        function base:new(o)
            o = setmetatable(o or {}, self)
            if o.init then o:init() end
            return o
        end
        return base
    end

    setup(function()
        saved.path = package.path
        package.path = DIR .. "?.lua;" .. package.path
        saved.loaded = {}
        for k, v in pairs(package.loaded) do saved.loaded[k] = v end
        package.loaded["keyboard_widget"] = nil

        -- A Button that, like KOReader's, builds its frame in init from
        -- `background` (a colored key has no black border).
        local Button = class()
        function Button:init()
            inits[#inits + 1] = self
            self.label_widget = { free = function(lw) freed[#freed + 1] = lw end }
            self.frame = { background = self.background or "white",
                           color = self.background or "black" }
            self[1] = self.frame
        end
        package.loaded["ui/widget/button"] = Button
        package.loaded["ffi/blitbuffer"] = { COLOR_WHITE = "white" }
        package.loaded["device"] = { screen = { bb = {
            paintRect = function(_, x, y, w, h, c) cleared[#cleared + 1] = { x, y, w, h, c } end,
        } } }
        local Group = class()
        function Group:getSize() return { w = 100, h = 10 } end
        package.loaded["ui/widget/container/centercontainer"] = class()
        package.loaded["ui/widget/horizontalgroup"] = Group
        package.loaded["ui/widget/horizontalspan"] = class()
        package.loaded["ui/widget/verticalgroup"] = class()
        package.loaded["ui/widget/verticalspan"] = class()
        package.loaded["ui/font"] = { getFace = function() return {} end }
        package.loaded["ui/geometry"] = class()
        package.loaded["ui/rendertext"] = { sizeUtf8Text = function() return { x = 8 } end }
        package.loaded["ui/size"] = {
            padding = { tiny = 1 }, border = { button = 1 }, radius = { button = 2 },
            span = { horizontal_small = 2, vertical_default = 2 },
        }
        package.loaded["ui/uimanager"] = {
            widgetRepaint = function(_, w, x, y) repaints[#repaints + 1] = { w = w, x = x, y = y } end,
            setDirty = function(_, w, fn)
                local mode, rect = fn()
                dirty[#dirty + 1] = { w = w, mode = mode, rect = rect }
            end,
        }
        KeyboardWidget = require("keyboard_widget")
    end)

    teardown(function()
        for k in pairs(package.loaded) do
            if saved.loaded[k] == nil then package.loaded[k] = nil end
        end
        for k, v in pairs(saved.loaded) do package.loaded[k] = v end
        package.path = saved.path
    end)

    before_each(function()
        inits, repaints, dirty, freed, cleared = {}, {}, {}, {}, {}
    end)

    local function build(opts)
        opts = opts or {}
        opts.width  = 700
        opts.layout = "qwerty"
        opts.onKey  = opts.onKey or function() end
        return KeyboardWidget.build(opts)
    end

    -- Simulates the first paint of `button` at (x, y).
    local function paint(button, x, y)
        button[1].dimen = { x = x, y = y, w = 60, h = 50 }
    end

    it("builds one button per key, colored by keyColor", function()
        local kb = build{ backspace = true, keyColor = function(k) return k == "E" and "grey" or nil end }
        assert.are.equal(27, #inits)
        assert.are.equal("grey", kb.key_buttons.E.background)
        assert.is_nil(kb.key_buttons.Q.background)
        assert.is_not_nil(kb.key_buttons["⌫"])
    end)

    it("recolors one painted key in place and refreshes only its rectangle", function()
        local kb = build()
        local e = kb.key_buttons.E
        paint(e, 120, 800)
        inits = {}
        assert.is_true(kb:setKeyColor("E", "grey"))
        -- Only that key was rebuilt, with the new background.
        assert.are.same({ e }, inits)
        assert.are.equal("grey", e.background)
        assert.are.equal("grey", e.frame.background)
        assert.are.equal(1, #freed)
        -- Repainted where it was; the refresh covers that key alone.
        assert.are.equal(1, #repaints)
        assert.are.equal(e, repaints[1].w)
        assert.are.equal(120, repaints[1].x)
        assert.are.equal(800, repaints[1].y)
        -- whitened first: repainted over itself, the rounded corners darkened
        assert.are.equal(1, #cleared)
        assert.are.same({ 120, 800 }, { cleared[1][1], cleared[1][2] })
        assert.are.equal(1, #dirty)
        assert.is_nil(dirty[1].w)
        assert.are.equal("ui", dirty[1].mode)
        assert.are.same({ x = 120, y = 800, w = 60, h = 50 }, dirty[1].rect)
    end)

    it("back to a plain key with nil", function()
        local kb = build{ keyColor = function() return "grey" end }
        paint(kb.key_buttons.A, 0, 0)
        assert.is_true(kb:setKeyColor("A", nil))
        assert.is_nil(kb.key_buttons.A.background)
        assert.are.equal("white", kb.key_buttons.A.frame.background)
    end)

    it("does nothing for the same color, an unknown key or a special key", function()
        local kb = build{ backspace = true, enter = true,
                          keyColor = function(k) return k == "E" and "grey" or nil end }
        inits = {}
        assert.is_false(kb:setKeyColor("E", "grey"))
        assert.is_false(kb:setKeyColor("é", "grey"))
        assert.is_false(kb:setKeyColor("⌫", "grey"))
        assert.is_false(kb:setKeyColor("↵", "grey"))
        assert.are.equal(0, #inits)
        assert.are.equal(0, #repaints)
        assert.are.equal(0, #dirty)
    end)

    it("an unpainted key takes the color without a repaint", function()
        local kb = build()
        assert.is_true(kb:setKeyColor("Z", "grey"))
        assert.are.equal("grey", kb.key_buttons.Z.background)
        assert.are.equal(0, #repaints)
        assert.are.equal(0, #dirty)
    end)
end)
