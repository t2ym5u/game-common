# Changelog

## [1.26.0] - 2026-12-09

### Changed
- `timer.lua`: sub-second clock. In KOReader the Timer reads `ui/time`
  (CLOCK_BOOTTIME where the kernel has it, else CLOCK_MONOTONIC) instead of
  `os.time()`: a countdown ends within a tick of its length instead of up to
  a second early or late, and a wall-clock change no longer moves it.
  Falls back to `os.time()` outside KOReader; `Timer.now` can be replaced by
  specs. Saves stay compatible (old whole-second `elapsed` loads; new ones
  may be fractional); `format()`/`formatLong()` still show whole seconds.
  New `Timer:untilNextSecond()` to schedule a once-a-second tick in step
  with the clock.
- `board_zoom.lua`: with frozen strips the view moves by whole cells, so a
  drag shorter than half a cell did nothing. What a drag does not use is
  now kept, per axis, and added to the next drag (swipe or slow drag), so
  short drags add up; it is dropped when the view moves on that axis, by a
  drag against the board's end, by any other gesture, the zoom toggled or
  `reveal()`.

## [1.25.0] - 2026-12-09

### Added
- `board_zoom.lua`: `frozen` strips on any side: `frozen(big)` returns
  left, top, right, bottom (Tents: right and bottom; Magnets: all four).
  A right or bottom strip shows the copy's own end and scrolls along with
  the board on the other axis. A strip is kept while the strips of its axis
  take at most half the view (left and top first).
- `board_zoom.lua`: `reveal(i)` for boards whose cells have a single index
  (Havannah), given a `locate(big, i)`.
- `board_zoom.lua`: `opts.setting = { get, set }` keeps the choice where the
  plugin has no `getSetting` (the sudoku variants' own settings file).
- `board_zoom.lua` is shipped verbatim by sudoku-common too (`shared` in both
  version files); its three strings moved from `i18n.lua` into the module
  (`STRINGS`, checked by `scripts/dev/check_i18n.sh`).

### Changed
- `board_zoom.lua`: with frozen strips (and a `locate`), the view moves by
  whole cells. With a strip frozen at the start of an axis (left, top) its
  room ends on a cell edge too, a little past the board's end (left blank,
  the dashes stopping with the board); otherwise the last stop is the
  board's end.
- `board_zoom.lua`: what the magnified copy refreshes itself (a widget whose
  own tap handler calls `refresh()`) repaints the view through the screen.

### Fixed
- `board_zoom.lua`: a nonogram row half scrolled under the frozen corner left
  a sliver of its clue (a thin line) under that corner; the view now never
  stops half way through a row or column when clues are frozen.

## [1.24.0] - 2026-12-09

### Added
- `board_zoom.lua`: a zoom for boards whose cells are under 7 mm (Go
  19×19, Slitherlink 20×20, Minesweeper Expert...). A screen attaches it to
  its board widget in `buildLayout` (`BoardZoom.attach(screen, widget,
  { cell, build, share?, locate?, frozen? })`); boards with bigger cells get
  nothing and draw exactly as before. Zoomed, the board's rectangle shows
  part of the board drawn by a larger copy of the game's own widget (cells
  about 8 mm: x1.5 to x3 in quarter steps), taps, long presses and the
  game's own hit tests go to that copy, translated, and a drag (swipe or
  slow pan) moves the view with the finger; grey dashes mark the sides
  where the board goes on, and `frozen` strips (nonogram clues) stay in
  view. It paints through an off-screen buffer of the board's size and
  skips circles out of view, so a zoomed paint costs about what a normal
  one does. The choice is kept per game (plugin setting `board_zoom`).
- ScreenBase adds "Zoom in on the board" / "Show the whole board" to the
  title-bar menu, before "Display", when the screen has a `board_zoom`,
  and its Hint moves a zoomed view onto the hinted cell.
- `puzzle_stats.lua`: records of a single-player puzzle, kept in the game's
  own settings (`puzzle_records`): puzzles solved, Daily Challenges solved,
  best time and count per size and level, current and best streak of days
  with a solve (local calendar days). A puzzle solved with a hint taken or
  the solution shown does not count, nor one in a multiplayer mode.
- A screen reports how a solved puzzle went with `:solveRecord()` (nil while
  it is not solved; `{ size, level }`, time from its Timer by default).
  ScreenBase then counts it once, on the move that solves it (from
  `updateStatus`; a solved save reopened is not counted again), treats every
  `onNewGame` as a new puzzle (`:newPuzzle()` for other paths, or
  `:puzzleKey()`), and adds "Records" before "Rules" in the title-bar menu.
  `:markAssisted()` keeps a puzzle a reveal filled in out of the records.
  A size or level may be `{ msgid, args... }`, formatted once translated.
- A Daily Challenge solved (built by `onDailyGame`, or `daily` returned by
  the game) is written to `game_stats.lua`: `daily_day` in the game's row,
  and the `_daily_challenge` row keeps the streak of days with a Daily
  Challenge solved across every game. The Dashboard reads both.
- The records screen's strings live in `puzzle_stats.lua` (sudoku-common
  ships a verbatim copy); `scripts/dev/check_i18n.sh` checks them.
- `game_display.lua`: one "Display" setting for every game, reachable from
  each game's title-bar menu ("Display", before "Rules") and kept in
  KOReader's own settings (`G_reader_settings`, key `game_common_display`),
  so a change made in one game applies to all, the sudoku family included:
  - text size normal / large / extra large (x1.25 / x1.5): the status line,
    the action bar and number pad buttons, the letter keyboard, and the
    digits and notes GridWidgetBase sizes for its cells (larger within the
    cell: less padding around the glyph);
  - grid lines thin / thick: the screen paints its layout with KOReader's
    `Size.line.*` thickened (lines of 1-3 px double, wider borders grow by
    half), so every board that draws its lines from `Size.line` follows;
    `GridWidgetBase:lineWidth(w)` / `HexWidgetBase:lineWidth(w)` scale a
    board's own widths;
  - landscape controls on the right (as before) or on the left, for
    left-handed readers: `buildLandscapeLayout` mirrors the board | controls
    row.
  A change rebuilds the open game at once (`ScreenBase:applyDisplay()`; a
  screen sizing text of its own overrides `onDisplayChanged()`, one with
  nothing to show for it sets `display_menu = false`). The defaults draw
  exactly what was drawn before (renders compared byte for byte).
  sudoku-common ships a verbatim copy; `scripts/dev/check_i18n.sh` checks
  its strings.

### Fixed
- `KeyboardWidget:setKeyColor` clears the key before repainting it: its
  rounded corners came out darker than on a full repaint.
- Two duplicate entries removed from the translation table (same text,
  same translations; found by luacheck).

## [1.23.0] - 2026-12-09

### Added
- `ScreenBase:repaintPart(widget[, mode])`: repaints one widget (a clock)
  and refreshes its rectangle only, without a flash, instead of the whole
  screen's widget tree. For anything that changes every second.
- `ScreenBase:onSuspend` / `onResume`: a game's timers (`Timer`) and its
  play time stop while the reader sleeps (`Timer.suspendAll` /
  `Timer.resumeAll`, `PluginBase:pauseSession` / `resumeSession`). A puzzle
  left open overnight no longer shows eight more hours.
- `KeyboardWidget`: `keyboard:setKeyColor(key, color)` recolors one letter
  key in place (nil for a plain key): that key alone is rebuilt, repainted
  and refreshed, instead of rebuilding the keyboard (26+ Buttons). The built
  keyboard also lists its keys in `key_buttons`. Hangman uses it.

### Fixed
- A game whose saved game cannot be read any more (its format changed, a
  file cut short) no longer fails to open at every launch: the error is
  logged and the player is offered to delete the saved game and start a
  new one, settings and statistics kept.

## [1.22.1] - 2026-12-09

### Fixed
- The category table knows the games released on 2026-11-30 (Dot, Irregular,
  Odd-Even and XV Sudoku, Chinese Checkers, Havannah, Y): the Dashboard
  files them under their category without reading their own declaration.

## [1.22.0] - 2026-11-30

### Added
- `DailySeed.pick(key, list[, day])`: the item of the list for today, one
  after the other from day to day, the same on every device, drawing
  nothing from math.random.
- `ScreenBase:dailyPick(list)`: while a Daily Challenge is being built,
  the day's board from the list (nil otherwise), so a game with several
  boards can give everyone the same one that day.

## [1.21.0] - 2026-11-30

### Added
- `grid_topology.lua`: which cell touches which, for square (4), king (8)
  and hexagonal (6) grids, with optional wrapped edges and missing cells
  (`mask`), plus board shapes (`shapeMask`: cross, ring, diamond, hexagon)
  and `hexDistance`. Generators and solvers ask it for neighbours instead of
  hard-coding them.
- `hex_grid.lua`: geometry and drawing of a board of pointy-top hexagons in
  offset rows: fitting layout, cell centres, the cell under a tap, corners
  and edges, polygon fill, cell outline, thick segments.
- `hex_widget_base.lua`: the hexagonal counterpart of `GridWidgetBase`
  (sizing to a box, tap and long-press to a cell, holes of shaped boards
  ignored, refresh).

## [1.20.0] - 2026-11-24

### Added
- `ScreenBase:schedule(delay, fn)` and `:cancelScheduled()`: a deferred
  action (the AI's move, a card flip-back, a countdown tick) runs only while
  the screen is still shown and no new game has cancelled it. With
  `UIManager:scheduleIn` it ran anyway: Othello's AI could move twice after
  "New game", and a missed pair in Memory flipped back cards of the next
  grid. `closeScreen()` cancels everything pending.

### Changed
- `saveState` / `saveSetting` keep the change in memory and write the
  settings file 3 seconds later, once for any number of changes, instead of
  after every move (a full dump, a backup and an fsync each time: about
  13-170 ms of CPU a move on a Kobo, measured on the emulator). The file is
  written at once when the game closes, when the plugin is uninstalled, and
  on KOReader's FlushSettings event (suspend, power-off, USB, exit).

## [1.19.1] - 2026-11-24

### Fixed
- `game_categories.lua` lists Letter Pyramid under Words. The table is
  generated from `.github/scripts/categories.json` by update_manifest.py,
  which rewrote it on every run since Letter Pyramid's release, and
  build_release.sh then packed that uncommitted copy into every zip. No
  change in any game: Letter Pyramid passes its category itself.

## [1.19.0] - 2026-11-24

### Added
- With the Dashboard installed, the title bar's close icon becomes a house:
  it saves and closes the game, then opens the Dashboard (`goHome()`). The
  game's session is recorded first, so the Dashboard's Resume card is
  current. Without the Dashboard the close icon stays; the Back key always
  just closes.

## [1.18.0] - 2026-11-24

### Added
- A status line cut off with "…" (in portrait it keeps one line) opens in
  full when tapped: hints such as "The tile at R3C4 is locked the wrong way.
  Tap Hint again to unlock it." rarely fit a portrait line, French ones even
  less. A tap on a line that is whole does nothing.

## [1.17.0] - 2026-11-18

### Fixed
- `GridWidgetBase:refresh(parent)` takes the screen holding the board.
  UIManager only repaints top-level widgets, so a board that marked itself
  dirty refreshed its old pixels: a change showed only when something else
  repainted the screen (Flip in chess, Undo in binairo). With the screen,
  the screen is repainted and only the board's rectangle refreshed; without
  it, the board is marked as before.
- Hints repaint the board through the screen.

## [1.16.0] - 2026-11-10

### Added
- `duo.lua`: games for two players with a reader each, readers that never
  talk to each other. One player starts a game and reads its five-digit
  code aloud (four digits of seed and variant, one check digit that refuses
  any single wrong digit); the other types it in, and both readers build the
  same game from it with `Duo.rng`, a Park-Miller generator that draws the
  same numbers on every LuaJIT and Lua. `Duo.newGameDialog` is the shared
  Start / Join dialog, with an optional role choice.
- New category "Two readers" (FR « À deux liseuses »), between Party & quiz
  and Utilities.
- `PluginBase.duo_mode` / `duo_menu_text`: a game with a two-reader mode
  gets a third Tools → Games entry, under Two readers, opened with
  launch_mode "duo"; a caller that asks for no mode (Dashboard) always gets
  the game itself, never that mode. `ScreenBase:showModeRules` takes a
  `duo` pair of rules too, with one button per other mode.

## [1.15.0] - 2026-11-09

### Added
- PluginBase:getLang(supported, fallback) / setLang(lang): a game with
  content in several languages follows KOReader's language by default; a
  language picked in the game holds while KOReader keeps the language it was
  picked under, then the game follows KOReader again. A choice saved by an
  older version (without "lang_ko") is dropped. An optional key lets a
  multiplayer mode keep its own language ("party_lang") under the same rule.

## [1.14.0] - 2026-11-04

### Fixed
- A game no longer crashes ("attempt to call method 'getGutter'", or
  'getControlsWidth') when an outdated plugin is installed alongside. Lua
  caches shared modules by name for every plugin at once, so an old plugin
  that loaded its ancient `screen_base.lua` first handed it to every game.
  New `module_guard.lua`, run by each plugin's main.lua around everything it
  loads: any shared module that an older or unknown plugin left in the
  cache is replaced by the plugin's own copy; between up-to-date plugins the
  newest copy wins whatever the load order. `i18n` is swapped with the
  strings other plugins added to it carried over.

### Added
- `game_common_version.lua`: this copy's version and module list, read by
  `module_guard.lua`. Bump its `version` with every release (a spec checks
  it against this changelog) and list new modules in it.

## [1.13.0] - 2026-11-04

### Added
- `ScreenBase.landscape_controls_ratio`: share of the screen width given to
  the controls side panel in landscape (default 0.36, unchanged). Keyboard
  games raise it — Wordle and Cryptogram to 0.45, Hangman and Word Ladder
  to 0.5 — so the ten-key rows of `keyboard_widget` get wider keys; other
  games are unaffected.

### Fixed – translations
- Removed the orphaned "Home button → Dashboard" entry: only Dashboard
  uses that string and it ships its own (different) translation, so the
  two disagreed in the table every plugin shares.

## [1.12.0] - 2026-11-04

### Added
- `gen_progress.lua`: "Generating puzzle…" progress bar around a blocking
  generation or search, shown only once the work has run past 200 ms.
  Promoted from the copies vendored in tracks, heyawake and mosaic (same
  API); `run` now also takes a title and returns the work's results.

## [1.11.1] - 2026-11-03

### Changed
- `game_categories.lua` regenerated: Score sheets and Random draw under
  Party & quiz; Calculator, Unit converter, Stopwatch & timer, Calendar
  and Quick reference under Utilities.

## [1.11.0] - 2026-11-03

### Added
- `seen_history.lua`: what the player has already been shown (words, cards,
  questions…), remembered in the plugin's settings across sessions. Draws
  prefer unseen content and only repeat once a pool is used up; a fully
  seen pool starts a new cycle without forgetting other pools.

### Fixed
- `keyboard_widget.lua`: every key uses one font size, the largest at which
  all keys fit, with thinner inner padding. On narrow keys (the landscape
  side panel of Wordle, Hangman, Cryptogram, Word Ladder) Button used to
  shrink only the wide letters (W, M…) or wrap them, so keys looked uneven.

## [1.10.0] - 2026-11-02

### Added
- **"· multiplayer" mode** for games played by several people around one
  reader laid on the table. A `PluginBase` subclass that sets
  `party_mode = true` is listed twice under Tools → Games: as itself in its
  own category, and as "<name> · multiplayer" ("· à plusieurs") under
  Party & quiz. `createScreen()` reads `self.launch_mode` ("solo"/"party").
  Each mode has its own "Recently played" timestamp (`last_solo_played`,
  `last_party_played`); `last_played` is still written every session.
- `games_menu.lua` entries may carry `category`, `stats_id` and
  `stats_field`.
- `party.lua`: player or team names (remembered), player count picker,
  scores (award, rounds, ranking with shared ranks, status line,
  save/restore), "Who found it?" dialog and scoreboard.
- `ScreenBase:showModeRules()` / `makeModeRulesButtonConfig()`: the rules of
  the mode being played, with one button to read the other mode's rules.
  `showRules()` takes an optional title and extra button.
- Shared labels for these (Mode, Solo, Multiplayer, Team %1, Team names,
  Player names, Who found it?, Scores, …) in fr/es/de.

### Removed
- Boggle Party from `game_categories.lua`: it is now Boggle's multiplayer
  mode ("Boggle · multiplayer").

## [1.9.1] - 2026-11-02

### Fixed
- Chess Puzzles, Klotski, Mahjong and Peg Solitaire, released alongside 1.9.0,
  were missing from `game_categories.lua` and showed under "Other".

## [1.9.0] - 2026-11-02

### Changed
- Every game is now listed under one **Tools → Games** entry, by category
  (Logic puzzles, Sudoku, Word games, …), with **Recently played** on top,
  instead of adding its own Tools entry: with a hundred games installed the
  Tools menu ran to ten pages. `PluginBase:addToMainMenu()` hands the game to
  the new `games_menu.lua`; `menu_hint` is no longer used.

### Added
- `game_categories.lua`: which category each plugin of the fleet belongs to,
  generated by `update_manifest.py` from `.github/scripts/categories.json` —
  the same table PluginManager's catalogue is grouped by. Read by the Games
  menu and by Dashboard.
- Shared labels "Games", "Recently played" and the category names (fr/es/de).

## [1.8.0] - 2026-10-30

### Added
- `getRoundOverButtons()` may return a list of rows instead of one row, so a
  game can stack "Next round" over "New game" when the narrow landscape side
  panel can't fit them side by side. A single row works as before.

## [1.7.0] - 2026-10-30

### Added
- Daily Challenge for every puzzle: `DailySeed.run(key, fn)` runs a generator
  under a seed made of today's date and the game's id, so every device builds
  the same grid all day (LuaJIT's PRNG is the same everywhere).
  `math.randomseed` is a no-op meanwhile, since some generators reseed from the
  clock, and the clock reseeds it afterwards. `ScreenBase:onDailyGame()` and
  `makeDailyButtonConfig()` put it in the title-bar menu, right after
  "New game". New shared label "Daily Challenge" (fr/es/de).

### Fixed
- `Timer:serialize()` stopped the clock. Games save after every move, so in
  every game that did not restart it the clock froze at the first move and the
  "Solved! Time" showed only the time to that move. It now reads the clock and
  leaves it running.

## [1.6.0] - 2026-10-30

### Added
- Shared controls on `ScreenBase`, so every game's bottom controls look and
  size the same: `getGutter()`, `getControlsWidth()`, `buildActionBar()`,
  `buildNumberPad()`, `joinStatus()` (with `STATUS_SEP`, " · ") and
  `getBoardBudget()`, which says how much room the board has once the title bar
  and the controls are placed. See "Screen layout" in the README.
- `GridWidgetBase` takes `max_size`, the board side in pixels, overriding
  `size_ratio`, so a screen can give its board all the room it has.
- Menu labels shared across the fleet, with fr/es/de: "Language: %1",
  "Opponent: %1", "Players: %1", "Show solution", "Hide solution". The README's
  "Screen layout" section now describes the menu order every game follows.
- Round-over action bar: `ScreenBase:isRoundOver()`, `getRoundOverButtons()`
  and `refreshActionBar()`. Once a round is won or lost, the action bar shows
  "New game" in place of the game's actions, so the next round no longer has to
  be started from the title-bar menu. `buildActionBar` now returns a small
  wrapper (`self.action_bar`) whose `getButtonById` still works;
  `buildActionBar({})` is a bar that stays empty until the round is over, for
  games whose only control is a keyboard.
- `KeyboardWidget.build` takes `key_height`, so word games can give their
  keys a finger-sized height instead of the Button's natural ~6 mm.

### Changed
- The status line (`self.status_text`) wraps in landscape, where the controls
  are a narrow side panel, instead of being cut off with "…". It only breaks
  between " · " parts (a part too long for one line wraps between its words,
  never inside one). Portrait keeps a single line.
- `KeyboardWidget` follows KOReader's language when no `layout` is given:
  AZERTY in French, QWERTZ in German, QWERTY otherwise (`layoutForLanguage()`,
  plus `ROWS_QWERTZ`). It used to follow the game's word list, which defaults
  to English, so a French device showed QWERTY. Word games no longer pass a
  layout.

### Fixed
- `ScreenBase:onHint` saved with no data, which `PluginBase:saveState`
  stores as nil: every applied hint wiped the saved game. It now saves
  `serializeState()`, like `closeScreen`, and refreshes the action bar, since
  a hint can fill the last cell.
- `GridWidgetBase` number and note fonts were never fitted to the cell. The
  size search measured text with the cell width as the cut-off, so the width
  test always passed, and took `y_bottom - y_top` as the ink height, which is
  negative for digits -- so every size was accepted and the largest one won,
  then scaled up again by DPI. Digits now fit their cell on every screen.


## [1.5.0] - 2026-09-30

### Added
- `PluginBase:getPluginId()` -- the plugin's stable id, captured at init time.
- `PluginBase:stopPlugin()` and `PluginBase:deletePluginSettings()`, the hooks
  KOReader 2026.07 calls when a plugin is deleted from the device (PR #15240).
  The first closes an open game screen, the second drops the game's row from
  the shared `game_stats.lua` so a deleted game stops showing up in Dashboard.
- `StatsExporter:remove()`.

### Fixed
- Play statistics were recorded under a key no tool could match.
  `ReaderUI`/`FileManager:registerModule()` rewrite a plugin instance's `name`
  to `reader<id>` / `filemanager<id>` immediately after it is built, so every
  game's stats were split across two rows and neither one carried the plugin's
  actual id. Settings and stats are now keyed on `getPluginId()`, and rows
  written under the old keys are merged back on first read.

## [1.3.0] - 2026-09-30

### Added
- `hint.lua` — the machinery behind the Hint button. Boards differ far more
  than they look (grids of digits, grids of booleans, rectangles, bridges), so
  a board describes itself once through a spec table and gets `findHint` and
  `applyHint` for free via `Hint.install`.
- `ScreenBase:onHint()` — drives the two-tap reveal: the first tap names the
  cell that is about to give, the second acts on it. A cell contradicting the
  solution always takes priority over revealing a fresh one, and is emptied
  rather than solved.

## [1.2.7] - 2026-07-29

### Added
- `keyboard_widget.lua`: shared on-screen letter keyboard (QWERTY/AZERTY,
  optional ⌫/↵ special keys, optional per-key background coloring). Used by
  `wordle`, `crossword`, `cryptogram`, `arrowwords`, and `wordladder`,
  replacing each plugin's own hand-rolled `ButtonTable`-based keyboard.

### Changed
- `grid_widget_base.lua`: added a `max_value` option so the auto-sized
  number font is measured against the widest string the widget will
  actually paint (e.g. `n*n` for a fill-the-grid game) instead of always
  assuming a single digit, which could overflow into neighboring cells on
  larger grids. Used by `hidato` and `numbrix`.

## [1.2.6] - 2026-07-17

### Fixed
- `i18n.lua`: restore `sudokukiller.koplugin`'s one FR string here. That
  plugin is sudoku_common-family (vendors its own `common/`), not
  game-common-family, so it has no reliable `package.path` to this module —
  the 1.2.5 migration wrongly moved it out to a local `i18n_fr.lua` and
  called `i18n.extend()` at plugin load time, which crashed on load and
  dropped the plugin from KOReader's Tools menu entirely.

## [1.2.5] - 2026-07-17

### Changed
- `i18n.lua`: added an `extend(tbl)` API so each plugin can merge its own
  translations in from a local `i18n_fr.lua`, called via
  `require("i18n").extend(lrequire("i18n_fr"))` in `main.lua`.
- Moved ~35 plugins' plugin-specific translation strings out of the shared
  table into each plugin's own repo (e.g. `dice.koplugin`, `dashboard.koplugin`,
  `boggle.koplugin`, `balance.koplugin`, ...). Only strings genuinely shared
  by several plugins remain here.

## [1.2.4] - 2026-07-17

### Added
- `i18n.lua`: added French translations for `dice.koplugin` UI strings.

## [1.2.3] - 2026-07-17

### Removed
- `chess_pieces.lua` and `chess_pieces_img/*.png`, moved out to
  `echecs.koplugin` and `coursdechecs.koplugin` as vendored, duplicated files.
  They were only ever used by those two plugins — keeping them here meant
  every other game-common consumer's shared-library fetch pulled chess PNGs
  it would never use. Same rationale as the sudoku-common family's vendored,
  diverged files.

## [1.2.2] - 2026-07-17

### Fixed
- `chess_pieces.lua` and `chess_pieces_img/*.png` have been in this repo since
  the initial commit, but manifest.json's `common.files` list never included
  them, so PluginManager's `ensureCommon()` never fetched them onto real
  devices. echecs/coursdechecs always fell back to pixel-art piece rendering
  there, while local checkouts (which have every file on disk regardless of
  the manifest) always rendered the real piece images. No code here changed;
  this tag exists purely to bump the version so devices already on 1.2.1
  redownload once the manifest is corrected.

## [1.2.0] - 2026-07-10

### Added
- `stats_exporter.lua`: cross-plugin play-session tracker. Records sessions, last_played
  and time_played for each plugin automatically via plugin_base.
- `daily_seed.lua`: deterministic daily seed (Park-Miller LCG) for puzzle-of-the-day modes.
- `plugin_base.lua`: auto-records session count and time to stats_exporter on screen close.
- `i18n.lua`: added translations for Dashboard UI strings, Binairo, and time-format helpers.

## [1.1.0] - 2026-07-08

### Added
- `i18n.lua`: drop-in replacement for `require("gettext")` with 350+ FR translations.
  Auto-detects KOReader language setting; falls back to gettext for unknown languages.
  Add `de`, `es`, … keys to any entry to support more languages without touching plugin code.
- All modules (`screen_base`, `menu_helper`, `plugin_base`, `settings_dialog`, `undo_stack`)
  now use `require("i18n")` — buttons, menus, and status messages translate automatically.
- `screen_base.lua`: `makeRulesButtonConfig` uses `_.lang()` from the i18n module.

## [1.0.0] - 2025-11-01

### Added
- Initial release (split from koreader-plugins monorepo)
