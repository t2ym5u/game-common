-- ---------------------------------------------------------------------------
-- keyboard_widget — shared on-screen letter keyboard
--
-- Bordered, evenly spaced keys shaped like a physical keyboard (QWERTY,
-- AZERTY or QWERTZ, following KOReader's language by default), with optional ⌫ (pinned at the end of the top row) and ↵
-- (pinned at the end of the home row, next to L/M) special keys, and
-- optional per-key background coloring (e.g. Wordle's
-- correct/present/absent feedback). keyboard:setKeyColor(key, color)
-- recolors one key in place, without rebuilding the keyboard.
-- ---------------------------------------------------------------------------

local Blitbuffer      = require("ffi/blitbuffer")
local Button          = require("ui/widget/button")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device          = require("device")
local Font            = require("ui/font")
local GameDisplay     = require("game_display")
local Geom            = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan  = require("ui/widget/horizontalspan")
local RenderText      = require("ui/rendertext")
local Size            = require("ui/size")
local UIManager       = require("ui/uimanager")
local VerticalGroup   = require("ui/widget/verticalgroup")
local VerticalSpan    = require("ui/widget/verticalspan")

local KeyboardWidget = {}

local ROWS_QWERTY = {
    {"Q","W","E","R","T","Y","U","I","O","P"},
    {"A","S","D","F","G","H","J","K","L"},
    {"Z","X","C","V","B","N","M"},
}
local ROWS_AZERTY = {
    {"A","Z","E","R","T","Y","U","I","O","P"},
    {"Q","S","D","F","G","H","J","K","L","M"},
    {"W","X","C","V","B","N"},
}

local ROWS_QWERTZ = {
    {"Q","W","E","R","T","Z","U","I","O","P"},
    {"A","S","D","F","G","H","J","K","L"},
    {"Y","X","C","V","B","N","M"},
}

KeyboardWidget.ROWS_QWERTY = ROWS_QWERTY
KeyboardWidget.ROWS_AZERTY = ROWS_AZERTY
KeyboardWidget.ROWS_QWERTZ = ROWS_QWERTZ

local ROWS_BY_LAYOUT = {
    qwerty = ROWS_QWERTY,
    azerty = ROWS_AZERTY,
    qwertz = ROWS_QWERTZ,
}

-- The layout follows the language KOReader's own UI is set to, not the
-- language of a game's word list: the player's hands know the keyboard of
-- their device, and someone on a French device playing English words still
-- looks for A at top left.
local LAYOUT_BY_LANGUAGE = {
    fr = "azerty",
    de = "qwertz",
}

function KeyboardWidget.layoutForLanguage(lang)
    if not lang then
        lang = G_reader_settings and G_reader_settings:readSetting("language") or "en"
    end
    return LAYOUT_BY_LANGUAGE[lang:sub(1, 2)] or "qwerty"
end

-- Special keys (⌫/↵) are rendered wider than a letter key.
local SPECIAL_UNITS = 1.4

local function isSpecial(k)
    return k == "⌫" or k == "↵"
end

-- Button's own face and size for its label (ui/widget/button.lua).
local KEY_FONT_FACE = "cfont"
local KEY_FONT_SIZE = 20
-- Thin inner padding: a key holds one glyph, so the room goes to the letter.
local KEY_PADDING = Size.padding.tiny

-- The largest font size (at most Button's default) at which every key of
-- `rows` fits a key of `key_w` px. On narrow keys (a landscape side panel)
-- Button would otherwise shrink only the wide letters (W, M…), or wrap them
-- onto two lines, leaving keys of mixed sizes and heights.
local function keyFontSize(rows, key_w, special_w)
    local pad = 2 * (KEY_PADDING + Size.border.button)
    -- Larger text (Display setting) starts higher, still within the key.
    for size = GameDisplay.fontSize(KEY_FONT_SIZE), 8, -1 do
        local face = Font:getFace(KEY_FONT_FACE, size)
        local fits = true
        for _, row in ipairs(rows) do
            for _, k in ipairs(row) do
                local w = RenderText:sizeUtf8Text(0, 10000, face, k, true, true).x
                if w > (isSpecial(k) and special_w or key_w) - pad then
                    fits = false
                    break
                end
            end
            if not fits then break end
        end
        if fits then return size end
    end
    return 8
end

-- opts:
--   width      (required) total keyboard width in px
--   layout     "qwerty", "azerty" or "qwertz"; default: from KOReader's
--              language (layoutForLanguage)
--   backspace  true to append ⌫ at the end of the top row
--   enter      true to append ↵ at the end of the home row (next to L/M)
--   onKey      function(key_string) -- called on any key tap, incl. ⌫/↵
--   keyColor   optional function(key_string) -> Blitbuffer color or nil;
--              only consulted for plain letter keys (not ⌫/↵)
--   key_height optional key height in px (default: the Button's natural
--              height, ~6 mm -- short of a finger; screens pass
--              Screen:scaleBySize(52), close to KOReader's own keyboard)
function KeyboardWidget.build(opts)
    local width     = opts.width
    local base_rows = ROWS_BY_LAYOUT[opts.layout or KeyboardWidget.layoutForLanguage()]
                      or ROWS_QWERTY
    local onKey     = opts.onKey
    local keyColor  = opts.keyColor

    local rows = {}
    for i, row in ipairs(base_rows) do
        local r = {}
        for _, k in ipairs(row) do r[#r + 1] = k end
        rows[i] = r
    end
    if opts.backspace then table.insert(rows[1], "⌫") end
    if opts.enter     then table.insert(rows[2], "↵") end

    -- Find the key width that lets every row fit within `width`, so all
    -- letter keys stay the same size across rows regardless of how many
    -- keys (and how many wide special keys) a given row has.
    local gap = Size.span.horizontal_small
    local key_w
    for _, row in ipairs(rows) do
        local units = 0
        for _, k in ipairs(row) do
            units = units + (isSpecial(k) and SPECIAL_UNITS or 1)
        end
        local avail = width - gap * (#row - 1)
        local w = math.floor(avail / units)
        if not key_w or w < key_w then key_w = w end
    end
    local special_w = math.floor(key_w * SPECIAL_UNITS)
    local font_size = keyFontSize(rows, key_w, special_w)

    local vgroup = VerticalGroup:new{ align = "center" }
    local key_buttons = {}
    for i, row in ipairs(rows) do
        if i > 1 then
            table.insert(vgroup, VerticalSpan:new{ width = Size.span.vertical_default })
        end

        local items = {}
        for j, k in ipairs(row) do
            local special = isSpecial(k)
            local bg = (not special and keyColor) and keyColor(k) or nil
            local button = Button:new{
                text       = k,
                width      = special and special_w or key_w,
                height     = opts.key_height,
                text_font_size = font_size,
                bordersize = Size.border.button,
                radius     = Size.radius.button,
                margin     = 0,
                padding    = KEY_PADDING,
                background = bg,
                callback   = function() onKey(k) end,
            }
            key_buttons[k] = button
            table.insert(items, button)
            if j < #row then
                table.insert(items, HorizontalSpan:new{ width = gap })
            end
        end
        local hgroup = HorizontalGroup:new(items)
        table.insert(vgroup, CenterContainer:new{
            dimen = Geom:new{ w = width, h = hgroup:getSize().h },
            hgroup,
        })
    end
    vgroup.key_buttons = key_buttons
    vgroup.setKeyColor = KeyboardWidget.setKeyColor
    return vgroup
end

-- keyboard:setKeyColor(key, color): gives letter key `key` the background
-- `color` (a Blitbuffer color, or nil for a plain key, as keyColor returns),
-- in place. Rebuilding the keyboard for one key meant 26+ Buttons, each
-- measuring its label, on every tap. Only that key is rebuilt, repainted
-- where it was and refreshed ("ui"); a key not painted yet just shows the
-- color at the next paint. The screen must be the top window (it is when the
-- tap came from the keyboard). Returns true when the color changed; false
-- for an unknown key, ⌫/↵ (never colored), or the color it already has.
-- Blitbuffer colors are cdata whose __eq fails on nil: never compare one
-- with nil through ==.
local function sameColor(a, b)
    if rawequal(a, nil) or rawequal(b, nil) then return rawequal(a, b) end
    return a == b
end

function KeyboardWidget.setKeyColor(keyboard, key, color)
    local button = keyboard.key_buttons and keyboard.key_buttons[key]
    if not button or isSpecial(key) or sameColor(button.background, color) then return false end
    local d = button[1] and button[1].dimen
    local rect = d and d.x and Geom:new{ x = d.x, y = d.y, w = d.w, h = d.h }
    -- Button:init draws the background into its frame (colored keys lose
    -- their black border), the way setText rebuilds a Button.
    button.background = color
    if button.label_widget and button.label_widget.free then button.label_widget:free() end
    button:init()
    if rect then
        -- Cleared first: repainted over itself, the key's anti-aliased rounded
        -- corners came out darker than a full repaint (about 40 pixels a key).
        local bb = Device.screen.bb
        if bb and bb.paintRect then bb:paintRect(rect.x, rect.y, rect.w, rect.h, Blitbuffer.COLOR_WHITE) end
        UIManager:widgetRepaint(button, rect.x, rect.y)
        UIManager:setDirty(nil, function() return "ui", rect end)
    end
    return true
end

return KeyboardWidget
