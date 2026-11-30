# game-common

Shared library for all game plugins in this repository.

## Modules

| File | Purpose |
|---|---|
| `plugin_base.lua` | Base plugin class — settings, menu registration, screen lifecycle |
| `games_menu.lua` | The one **Tools → Games** entry every game joins (`GamesMenu.add`): recently played, then a submenu per category |
| `game_categories.lua` | Plugin id → category, **generated** from `.github/scripts/categories.json` by `update_manifest.py` — edit the JSON, not this file |
| `screen_base.lua` | Base full-screen widget — layout, status bar, close, portrait/landscape |
| `hint.lua` | Hint button machinery — `Hint.install(BoardClass, spec)` gives a board `findHint`/`applyHint`; `ScreenBase:onHint` drives the two-tap reveal |
| `grid_widget_base.lua` | Base grid board widget — sizing, fonts, tap + long-press, refresh |
| `grid_utils.lua` | Grid / table utilities — create, copy, shuffle, map, filter |
| `grid_topology.lua` | Neighbours of a cell on square (4), king (8) or hexagonal (6) grids, with wrapped edges and missing cells; board shapes (`shapeMask`) and `hexDistance`. Pure logic. |
| `hex_grid.lua` | Pointy-top hexagon boards in offset rows: `layout` (fit a box), `center`, `cellAt` (tap → cell), corners/edges, `fillPolygon`, `paintCell`, `paintEdge`, `paintSegment`. |
| `hex_widget_base.lua` | Base widget for hexagon boards — sizing to a box, tap / long-press to cell, refresh (hexagonal counterpart of `GridWidgetBase`). |
| `undo_stack.lua` | Generic undo stack with optional max size and serialization |
| `timer.lua` | Elapsed-time tracker with MM:SS formatting and persistence |
| `score_tracker.lua` | Current score + best score persistence via plugin settings |
| `menu_helper.lua` | Picker menu builder — difficulty, size, and generic option menus |
| `settings_dialog.lua` | Multi-section settings dialog (picker, toggle, action, info rows) |
| `i18n.lua` | Drop-in replacement for `gettext` — 350+ FR translations, falls back to KOReader gettext. Add `de`, `es`, … entries to extend. |
| `stats_exporter.lua` | Cross-plugin play tracker — records sessions, last_played, time_played per plugin. Read by Dashboard. |
| `daily_seed.lua` | Deterministic daily seed for puzzle-of-the-day modes. `DailySeed.today()` + `DailySeed.rng(seed)`; `DailySeed.run(key, fn)` runs a `math.random`-based generator under today's seed. |
| `duo.lua` | Games for two players with a reader each: `Duo.newCode` / `Duo.decode` (five digits: seed, variant, check digit), `Duo.rng(seed, salt)` (the same draws on every reader), `Duo.newGameDialog{ … }` (Start / Join, optional roles). |
| `party.lua` | A game's **· multiplayer** mode (several players around one reader): remembered player/team names, scores (plain serializable table), "Who found it?" buttons, scoreboard. Enable the mode with `party_mode = true` on the PluginBase subclass; rules per mode via `ScreenBase:makeModeRulesButtonConfig`. |
| `gen_progress.lua` | "Generating puzzle…" progress bar around a blocking generation: `GenProgress.run(function(on_progress) board:generate(on_progress) end)`; appears only after 200 ms. |
| `seen_history.lua` | Content already shown (words, cards, questions…), remembered across sessions: `SeenHistory.open(plugin, key):draw(pool, n)` / `:pick(pool)` prefer unseen items and only repeat once the pool is used up. |
| `module_guard.lua` | Loaded **by path** from every plugin's main.lua (never `require`d): drops any shared module an older or unknown plugin left in Lua's per-name cache, so a game never runs on modules older than its own; `i18n` is swapped with its strings carried over. Registry: `package.loaded.game_common_registry`. Verbatim copy in sudoku-common. |
| `game_common_version.lua` | This copy's version and module list, read by `module_guard.lua`. **Bump `version` with every release** and list every new module (a spec checks both). |

## How to use in a plugin

Each plugin's `main.lua` adds `game-common` to the Lua path via a `common/`
symlink that lives inside the plugin directory:

```
minesweeper.koplugin/
├── common/          ← symlink → ../../game-common
├── main.lua
├── screen.lua
├── board.lua
└── board_widget.lua
```

`main.lua` path setup (first lines):

```lua
local _dir = debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])") or "./"
package.path = _dir .. "?.lua;" .. _dir .. "common/?.lua;" .. package.path
```

Create the symlink once per plugin during development:

```sh
cd minesweeper.koplugin
ln -s ../../game-common common
```

For device deployment the build/release script should copy the `game-common/`
directory into each plugin as `common/` instead of using a symlink.

## Inheritance diagram

```
PluginBase (plugin_base.lua)
└── MyGamePlugin (main.lua)

ScreenBase (screen_base.lua)
└── MyGameScreen (screen.lua)
    ├── uses MenuHelper      (menu_helper.lua)
    ├── uses SettingsDialog  (settings_dialog.lua)
    └── uses UndoStack       (undo_stack.lua)

GridWidgetBase (grid_widget_base.lua)
└── MyBoardWidget (board_widget.lua)

(standalone helpers)
  Timer          (timer.lua)
  ScoreTracker   (score_tracker.lua)
  grid_utils     (grid_utils.lua)
```

## Screen layout

Every game lays out the same way, so the fleet looks like one app:

- title bar on top (`buildTitleBar`) -- its menu holds New game, size,
  difficulty, rules: anything not played every turn; its right icon is a
  house back to the Dashboard when that plugin is installed, close otherwise;
- the board, sized from `getBoardBudget(title_bar, controls)` (pass the result
  to `GridWidgetBase` as `max_size`);
- the controls under the board in portrait, beside it in landscape, all at
  `getControlsWidth()`: the status line, then an optional pad
  (`buildNumberPad`, for digits, values or colours), then the action bar
  (`buildActionBar`). Both are flat full-width ButtonTables -- don't use
  `shrink_unneeded_width`, it centres a cramped cluster of labels.
- status parts are joined with `joinStatus` (" · "): size · difficulty ·
  progress, e.g. "6×6 · Medium · Empty: 13". Gesture help belongs in the rules,
  not the status line.
- the title-bar menu reads the same in every game: "New game" first (followed,
  in a puzzle whose `onNewGame()` draws from `math.random`, by
  `makeDailyButtonConfig()`: "Daily Challenge", the same grid for everyone
  today at a given size and difficulty); then the
  settings as "Label: value" with the current value ("Size: 8×8",
  "Difficulty: Medium", "Language: EN", "Opponent: …", "Players: …"); then
  "Show solution" / "Hide solution"; then the game's own actions; "Rules"
  last. The labels have fr/es/de entries in `i18n.lua`.
- once a round is over (won, lost, solved), the action bar offers the next one:
  the screen overrides `isRoundOver()` (read it from the board, not from a flag,
  so a rebuild or a restored game shows the right bar) and calls
  `refreshActionBar()` after anything that can end or restart a round. The bar
  built last by `buildActionBar` then swaps its buttons for
  `getRoundOverButtons()` -- one full-width "New game" calling `onNewGame()` by
  default -- at the same height, so the board doesn't move.

`_skeleton.koplugin/screen.lua` and `cave.koplugin/screen.lua` are the
reference implementations.

## Minimal plugin skeleton

See `_skeleton.koplugin/` for a ready-to-copy starting point.

## Hints

`ScreenBase:onHint()` is shared, but boards are not: some keep a grid of
digits, some booleans, some rectangles or bridges. So a board describes itself
once and gets the rest for free:

```lua
Hint.install(BinairoBoard, {
    isEmpty     = function(v) return v == nil end,   -- 0 is a real value here
    getUser     = function(b, r, c) return b.cells[r] and b.cells[r][c] end,
    getSolution = function(b, r, c) return b.solution[r][c] end,
    isGiven     = function(b, r, c) return b.given[r] and b.given[r][c] end,
    setCell     = function(b, r, c, v) return b:setCellValue(r, c, v) end,
})
```

Two things are worth getting right in a spec:

- **`isEmpty`** decides what counts as an untouched cell. The default (nil, 0
  or false) is wrong wherever one of those is a real value — binairo's 0, for
  instance — and would make the module offer to "fill" cells the player has
  already answered.
- **`equals`** decides what counts as a mistake. Where a board has optional
  annotations (a nonogram X, a light-up dot, a star-battle dot), compare only
  the state that decides the puzzle, or the player gets told their perfectly
  correct notes are errors.

There is no deductive solver behind this, unlike sudoku-common's: the cell
offered is chosen by a neighbour-count heuristic (cells next to filled ones
read as the ones a player could plausibly work out), and the reveal comes from
the stored solution. The choice is deliberately deterministic — `ScreenBase`
tells "show me where" from "now fill it" by checking whether the target moved,
so a randomised pick would reset to step one on every tap and never reveal.
