-- game_display.lua — the "Display" settings shared by every game: text size,
-- grid line weight, and the side of the controls in landscape (left-handed
-- readers).
--
-- VERBATIM COPY in sudoku-common (listed in both libraries' `shared`): edit
-- game-common's and copy it over, never one alone.
--
-- One preference for the whole fleet, kept in KOReader's own settings
-- (G_reader_settings, key "game_common_display"), not in a game's settings
-- file: a change made from one game's menu applies to every game, the sudoku
-- family included, it costs no file read (KOReader holds its settings in
-- memory) and KOReader writes it with its own settings. Missing fields mean
-- the defaults, which are exactly the look of the fleet before this setting
-- existed: every helper below returns its input untouched at the defaults.
--
--   { text = "normal" | "large" | "xlarge",
--     lines = "normal" | "thick",
--     controls = "right" | "left" }
--
-- How it reaches the games (nothing to do in a game built on the shared
-- layers):
--   * ScreenBase / sudoku BaseScreen add "Display" to the title-bar menu
--     (menuItem), and rebuild the open game's layout when it changes
--     (screen:applyDisplay());
--   * text: the status line (statusFace), the action bar and number pad
--     buttons (scaleButtonRows), the letter keyboard (fontSize), and the
--     digits/letters GridWidgetBase and the sudoku board widget size for
--     their cells (cellTextScale: less padding, within the cell);
--   * lines: the screen paints its layout under withLines(), which thickens
--     KOReader's Size.line.thin / medium / thick while the board is drawn, so
--     every board that draws its lines from Size.line (most of them) follows
--     without a change of its own. New code may ask lineWidth(w) instead;
--   * landscape side: buildLandscapeLayout passes its content through
--     placeControls(), which mirrors the board | controls row.

local GameDisplay = {}

GameDisplay.KEY = "game_common_display"

local DEFAULTS = { text = "normal", lines = "normal", controls = "right" }
GameDisplay.DEFAULTS = DEFAULTS

local TEXT_SCALE = { normal = 1, large = 1.25, xlarge = 1.5 }
local LINE_SCALE = { normal = 1, thick = 1.5 }
GameDisplay.TEXT_SCALE = TEXT_SCALE
GameDisplay.LINE_SCALE = LINE_SCALE

-- Button's own label size (ui/widget/button.lua), the base of the scaled one.
local BUTTON_FONT_SIZE = 20

-- Translations of the dialog. Kept here rather than in game-common's
-- i18n.lua because sudoku-common ships this module too and has no i18n table
-- of its own; scripts/dev/check_i18n.sh checks them with the rest.
local STRINGS = {
    ["Display"]                      = { fr = "Affichage", es = "Pantalla", de = "Anzeige" },
    ["Display · every game"]         = { fr = "Affichage · tous les jeux", es = "Pantalla · todos los juegos", de = "Anzeige · alle Spiele" },
    ["Normal text"]                  = { fr = "Texte normal", es = "Texto normal", de = "Normaler Text" },
    ["Large text"]                   = { fr = "Grand texte", es = "Texto grande", de = "Großer Text" },
    ["Extra large text"]             = { fr = "Très grand texte", es = "Texto muy grande", de = "Sehr großer Text" },
    ["Thin grid lines"]              = { fr = "Traits fins", es = "Líneas finas", de = "Dünne Linien" },
    ["Thick grid lines"]             = { fr = "Traits épais", es = "Líneas gruesas", de = "Dicke Linien" },
    ["Landscape: controls on the right"] = { fr = "Paysage : commandes à droite", es = "Horizontal: controles a la derecha", de = "Querformat: Bedienung rechts" },
    ["Landscape: controls on the left"]  = { fr = "Paysage : commandes à gauche", es = "Horizontal: controles a la izquierda", de = "Querformat: Bedienung links" },
}
GameDisplay.STRINGS = STRINGS

local extended = false
local function tr()
    local _ = require("i18n")
    if not extended and type(_.extend) == "function" then
        extended = true
        _.extend(STRINGS)
    end
    return _
end
GameDisplay.tr = tr

-- ---------------------------------------------------------------------------
-- The preference
-- ---------------------------------------------------------------------------

local function stored()
    local s = G_reader_settings and G_reader_settings:readSetting(GameDisplay.KEY)
    return type(s) == "table" and s or {}
end

-- The current settings, every field filled in (unknown values read as the
-- default, so a value from a newer version never breaks an older one).
function GameDisplay.get()
    local s = stored()
    return {
        text     = TEXT_SCALE[s.text]  and s.text  or DEFAULTS.text,
        lines    = LINE_SCALE[s.lines] and s.lines or DEFAULTS.lines,
        controls = (s.controls == "left" or s.controls == "right") and s.controls or DEFAULTS.controls,
    }
end

-- Changes one field and writes KOReader's settings. A default value is
-- removed rather than stored, so an untouched reader keeps no key at all.
function GameDisplay.set(field, value)
    if not G_reader_settings then return end
    local s = {}
    for k, v in pairs(stored()) do s[k] = v end
    s[field] = (value ~= DEFAULTS[field]) and value or nil
    if next(s) == nil then
        G_reader_settings:delSetting(GameDisplay.KEY)
    else
        G_reader_settings:saveSetting(GameDisplay.KEY, s)
    end
    if G_reader_settings.flush then G_reader_settings:flush() end
end

-- ---------------------------------------------------------------------------
-- Text
-- ---------------------------------------------------------------------------

function GameDisplay.textScale()
    return TEXT_SCALE[GameDisplay.get().text]
end

-- A font size (as given to Font:getFace) scaled to the text setting.
function GameDisplay.fontSize(size)
    local s = GameDisplay.textScale()
    if s == 1 then return size end
    return math.floor(size * s + 0.5)
end

-- The status line's face: KOReader's "smallinfofont", larger when asked.
function GameDisplay.statusFace()
    local Font = require("ui/font")
    local s = GameDisplay.textScale()
    if s == 1 then return Font:getFace("smallinfofont") end
    return Font:getFace("smallinfofont", GameDisplay.fontSize(Font.sizemap.smallinfofont or 22))
end

-- Text drawn in a cell is already as large as the cell allows, minus a
-- margin. Larger text takes it from that margin: the padding around the
-- glyph is divided by this, and the safety step taken off the fitted size
-- is dropped (see GridWidgetBase:_initFonts). 1 at the default.
function GameDisplay.cellTextScale()
    return GameDisplay.textScale()
end

-- ButtonTable rows with every button's label scaled. The same table at the
-- default; otherwise shallow copies (ids and callbacks kept), so a game's
-- own specs never carry a size into a later rebuild.
function GameDisplay.scaleButtonRows(rows)
    if GameDisplay.textScale() == 1 then return rows end
    local out = {}
    for i, row in ipairs(rows) do
        local new_row = {}
        for j, spec in ipairs(row) do
            local copy = {}
            for k, v in pairs(spec) do copy[k] = v end
            copy.font_size = GameDisplay.fontSize(spec.font_size or BUTTON_FONT_SIZE)
            new_row[j] = copy
        end
        out[i] = new_row
    end
    return out
end

-- ---------------------------------------------------------------------------
-- Lines
-- ---------------------------------------------------------------------------

function GameDisplay.lineScale()
    return LINE_SCALE[GameDisplay.get().lines]
end

-- A line width in pixels scaled to the line setting. With thick lines the
-- thin ones (KOReader's Size.line: 1 and 2 px on a Kobo Aura; the 1 px
-- line fades on e-ink) double, so cell and box lines stay apart; borders
-- already bold (more than 3 px, a share of the cell) grow by half only, so
-- they do not swallow the cell's content.
function GameDisplay.lineWidth(w)
    local k = GameDisplay.lineScale()
    if k == 1 or type(w) ~= "number" or w <= 0 then return w end
    if w <= 3 then return math.max(2, math.ceil(w * 2)) end
    return math.ceil(w * k)
end

-- Runs fn(...) with KOReader's Size.line.thin / medium / thick scaled to the
-- line setting, and puts them back (also when fn raises). The boards read
-- these while they paint, so the screens paint their whole layout through
-- this; KOReader's own widgets (title bar, buttons) take their sizes when
-- they are built, not when painted, and do not change. Nested calls scale
-- once. At the default, fn is simply called.
local active = false
function GameDisplay.withLines(fn, ...)
    if GameDisplay.lineScale() == 1 or active then return fn(...) end
    local line = require("ui/size").line
    local thin, medium, thick = line.thin, line.medium, line.thick
    local lw = GameDisplay.lineWidth
    line.thin, line.medium, line.thick = lw(thin), lw(medium), lw(thick)
    active = true
    local ok, err = pcall(fn, ...)
    active = false
    line.thin, line.medium, line.thick = thin, medium, thick
    if not ok then error(err, 0) end
end

-- ---------------------------------------------------------------------------
-- Landscape: side of the controls
-- ---------------------------------------------------------------------------

function GameDisplay.controlsLeft()
    return GameDisplay.get().controls == "left"
end

-- The landscape content, board | gap | controls in a HorizontalGroup (maybe
-- inside one single-child container), mirrored in place when the controls
-- go on the left. Content that is not such a row is returned unchanged.
function GameDisplay.placeControls(content)
    if not GameDisplay.controlsLeft() then return content end
    local HorizontalGroup = require("ui/widget/horizontalgroup")
    local w = content
    for _i = 1, 3 do
        if type(w) ~= "table" then break end
        if getmetatable(w) == HorizontalGroup then
            local n = #w
            if n >= 2 and not w._display_mirrored then
                for i = 1, math.floor(n / 2) do
                    w[i], w[n + 1 - i] = w[n + 1 - i], w[i]
                end
                w._display_mirrored = true
                if w.resetLayout then w:resetLayout() end
            end
            break
        end
        if #w ~= 1 then break end
        w = w[1]
    end
    return content
end

-- ---------------------------------------------------------------------------
-- The dialog
-- ---------------------------------------------------------------------------

local CHOICES = {
    { field = "text", values = {
        { "normal", "Normal text" }, { "large", "Large text" }, { "xlarge", "Extra large text" } } },
    { field = "lines", values = {
        { "normal", "Thin grid lines" }, { "thick", "Thick grid lines" } } },
    { field = "controls", rows = true, values = {
        { "right", "Landscape: controls on the right" }, { "left", "Landscape: controls on the left" } } },
}
GameDisplay.CHOICES = CHOICES

-- One tap picks a value: it is saved and on_change() runs (the screen
-- rebuilds itself). The current value of each row carries a check mark.
function GameDisplay.show(on_change)
    local _ = tr()
    local ButtonDialog = require("ui/widget/buttondialog")
    local UIManager    = require("ui/uimanager")
    local cur = GameDisplay.get()
    local dlg
    local buttons = {}
    for _i, choice in ipairs(CHOICES) do
        local row = {}
        for _j, v in ipairs(choice.values) do
            local value, label = v[1], v[2]
            local btn = {
                text = (cur[choice.field] == value and "✓ " or "") .. _(label),
                callback = function()
                    UIManager:close(dlg)
                    if cur[choice.field] == value then return end
                    GameDisplay.set(choice.field, value)
                    if on_change then on_change() end
                end,
            }
            -- The two landscape labels are long: one per row.
            if choice.rows then buttons[#buttons + 1] = { btn } else row[#row + 1] = btn end
        end
        if #row > 0 then buttons[#buttons + 1] = row end
    end
    dlg = ButtonDialog:new{ title = _("Display · every game"), buttons = buttons }
    UIManager:show(dlg)
    return dlg
end

-- The title-bar menu entry: { text, callback }.
function GameDisplay.menuItem(on_change)
    local _ = tr()
    return { text = _("Display"), callback = function() GameDisplay.show(on_change) end }
end

-- items (a title-bar menu: { text, callback } list) with "Display" added
-- before "Rules", or at the end, unless already listed.
function GameDisplay.withMenuItem(items, on_change)
    local _ = tr()
    local entry = GameDisplay.menuItem(on_change)
    local at = #items + 1
    for i, item in ipairs(items) do
        if item.text == entry.text then return items end
        if item.text == _("Rules") then at = i end
    end
    local out = {}
    for i, item in ipairs(items) do
        if i == at then out[#out + 1] = entry end
        out[#out + 1] = item
    end
    if at > #items then out[#out + 1] = entry end
    return out
end

return GameDisplay
