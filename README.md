# QTM: Quest To Mastery — Omarchy shell plugin

## Preview

![QTM: Quest To Mastery](QTM%20Preview.png)

Preview snapshot `QTM Preview.png` (marketplace `preview.png`, same image).

A **WoW-style quest objective tracker** for the **Omarchy shell** (`omarchy-shell`, Quickshell). Kind: **`bar-widget`**. version `1.1.0`. id: `qtm.quest-to-mastery`. License: **MIT**. **Multiple characters / quest-logs ("alts")** + **journal-history cap + JSON export** (see below).

> The bar widget shows the **active character** `Lv X Name · N Quests` on a subtle **off-white/darker highlight**. Click it for the quest log. `allowMultiple`. **Fully theme-adaptive** — colors come from the Omarchy shell theme (`qs.Commons.Color`/`Style`); no hardcoded palette. All 50 Omarchy languages via `Commons.Translations` + `i18n/en.json`. Motion uses `Style.duration`. **Unsandboxed, no network, nothing shell-executed with untrusted data, `Text.PlainText` everywhere.**

## Install

```bash
omarchy plugin add <git-url-of-this-repo> --enable     # + optional placement
# or, from a local folder:
omarchy plugin validate ./quest-tracker
# omarchy plugin add file://$PWD --enable --yes
```

Once enabled it sits in the bar (`centerEnd`, right of `omarchy.weather`, per `barWidget.defaultSection`; override at `omarchy plugin enable qtm.quest-to-mastery <placement>` / `omarchy bar move`). Shell hot-reloads `~/.config/omarchy/plugins/`; force `omarchy-shell shell rescanPlugins`; `omarchy restart shell`.

**Removal:** `omarchy plugin disable qtm.quest-to-mastery` / `omarchy plugin remove qtm.quest-to-mastery`. (Removal doesn't delete your quest data.)

## Use

**Minimized bar:** `N · Lv X` (+ highlight). **Click** → quest log popup (keyboard + mouse via `PanelKeyCatcher`).

### Quest Log
- per-quest **checkbox** → complete → **XP**; `Logic.canComplete` blocks completion until **`requireLevel ≤ level`**.
- **`[:30]` truncation + `...`, click to expand** → full **title + description + objectives**; **darker objectives**; **http(s) URLs auto-extracted as separate clickable links** (`Qt.openUrlExternally`, only `http/https`, no `RichText`, no auto-load); **Requires Lv N**.
- **Cancel quest** (`cancelQuest`, `omarchy-shell qtm.quest-to-mastery cancelQuest <id>`) — removes, no XP.
- **Upcoming quest** section: `requireLevel > level` quests → **opacity ~0.55 faded preview**, expandable, **not completable**, cancel allowed.

### Quest Journal
Separate page. **Title + description/objectives** (one per line), optional **XP**, optional **Require Level**. Plus **JSON import** (paste **or load `.json` file path**, `~` ok): 
- **Clear** resets the form; nothing shell-executed.
- **Journal history** page + persistent `history` (`quest-added`, `quest-completed`, `quest-cancelled`, `quest-abandoned`, `level-up`, `xp-reset`, `quests-cleared`).

### JSON — add quests (no schema ceremony; real JSON, no comments)

Only `title` required.

**Single**
```json
{ "title": "Ship the plugin", "description": "Package + validate + publish", "objectives": ["validate", "README", "LICENSE"], "xp": 25, "requireLevel": 1 }
```
**Array**
```json
[
  { "title": "First quest", "xp": 10 },
  { "title": "Second quest", "objectives": ["step 1", "step 2"], "requireLevel": 1 },
  { "title": "Third quest" }
]
```
Also accepts `{ "quests": [ ... ] }`. `objectives` = `["a","b"]` **or** one-per-line string. Aliases: `name`, `details`, `objective`, `reward`. Optional `id`, `createdAt`. Unknown keys dropped. Bounds: ≤256 KB, ≤500 quests, `xp` int 5–100, `requireLevel` int ≥1 (omit/0 = no gate), control/bidi stripped, `__proto__` rejected, invalid entries skipped, **`JSON.parse`, no comments**. **`xp` auto** = `5 + floor((description+objectives chars)/10)`, min 5, cap 100; title not counted; `requireLevel` not counted. **`requireLevel` optional.**

## XP + leveling

- Each completion = XP (`Logic.xpForQuest`). **Forever leveling, no cap.** `xpToNext = 100 * 1.25^(level-1)` integer. **L1→2 = 100, L2→3 = 125, L3→4 = 156, …** `applyXp` rolls multiple levels, recomputes `xpToNext`, records `level-up`. **`requireLevel` gates completion; doesn't add XP.**
- Level + `xpIntoLevel/xpToNext` + progress bar shown; minimized `N · Lv X`.

## Reset / start fresh

**Honest: resetting your own data doesn't require root; `sudo` is supported and re-drops to `$SUDO_USER`, but isn't required.** `sudo` may not include `~/.local/bin` in `secure_path` → full path.

```bash
omarchy-shell qtm.quest-to-mastery resetXp        # XP/level=1, keep quests; drops level-ups; verify
omarchy-shell qtm.quest-to-mastery clearQuests    # delete active character's quests only; keeps XP + completed
omarchy-shell qtm.quest-to-mastery startFresh     # no quests + no history + XP reset; KEEPS completed
```
Shipped scripts (in this repo) + convenience symlinks on a machine that has them:
```bash
# shipped in-repo:
sudo ./reset-quest-xp.sh ; ./reset-quest-xp.sh verify     # XP reset + verify
sudo ./start-fresh.sh    ; ./start-fresh.sh verify        # delete all quests + XP reset + verify

# convenience PATH symlink (LOCAL convenience, NOT shipped by `omarchy plugin add`):
sudo ~/.local/bin/quest-tracker-reset-xp ; sudo ~/.local/bin/quest-tracker-start-fresh
```
**XP-reset verify:** `level==1 && totalXp==0 && xpIntoLevel==0 && xpToNext==100`. **Start-fresh verify:** `quests.length==0` + XP reset. Blunt fallback `sudo rm -f ~/.local/state/omarchy/quest-tracker/state.json; omarchy restart shell`. Reset keeps quests unless `clearQuests`/`startFresh`. XP reset ≠ `omarchy plugin remove`. `~/.local/bin` symlinks are **not** created by `omarchy plugin add`.

## Persistence

`$XDG_STATE_HOME/omarchy/quest-tracker/state.json` (default `~/.local/state/omarchy/quest-tracker/state.json`), `atomicWrites`, `JSON`, **never inside the plugin dir** (would hot-reload). `version:2,activeCharacter,characters[{id,name,level,totalXp,xpIntoLevel,xpToNext,quests[],history[],completed[]}]`; **legacy v1 single-character auto-migrated**. `history` capped 50 *shown*, full retained; `completed` append-only. **User-owned; `omarchy plugin remove` doesn't delete it.** Not inside a symlinked/`/usr/share` plugin. No network.

## `omarchy-shell` IPC (`ShellIpc`, target `qtm.quest-to-mastery`)

`open`/`close`/`show`/`hide`/`toggle`, `journal`, `characters`, `resetXp`, `clearQuests`, `startFresh`, `cancelQuest(id:string)`, `exportReport`, `createCharacter(name)`, `deleteCharacter(id)`, `renameCharacter(id,name)`, `switchCharacter(id)`.

## Layout / safety

`manifest.json` `schemaVersion:1` `kinds:["bar-widget"]` `entryPoints.barWidget` `barWidget.defaultSection:centerEnd`, no `omarchy.*`, no symlinks, safe relative paths. `QtQuick.Controls` + Omarchy `qs.Ui` (`BarWidget`,`WidgetButton`,`KeyboardPanel`,`PanelKeyCatcher`,`Button`,`TextField`,`ShellIpc`,`Panel` kit). `strings.t/tn`. `i18n/en.json`. **Plugin UI Safety + Motion + Translations** per Omarchy guide; `textFormat:PlainText`, bounded/validated data, no shelling untrusted, no `<img>` auto-load, `Style.duration`, regression tests.

## Dev / test

```bash
omarchy plugin validate .
node tests/questlogic.test.js     # 31 passing
qmllint -I /usr/share/omarchy/shell BarWidget.qml   # /usr/lib/qt6/bin/qmllint
```

`QuestLogic.js` pure (`.pragma library`) — XP/leveling `xpToNextForLevel`/`applyXp`, `normalizeQuest`, `parseQuestsJson`, `canComplete`/`requiredLevel`, `xpForQuest`, `extractUrls`/`linksFor`, `truncate`, `historyEntry`, **`makeCharacter`/`normalizeCharacter`, `normalizeState` (v1→v2 migration), `recentHistory` (cap 50), `exportReport`/`exportFilename`**.

## Files

```
manifest.json  BarWidget.qml  QuestLogic.js  i18n/en.json
reset-quest-xp.sh  start-fresh.sh  tests/questlogic.test.js  README.md  LICENSE
```


## Multiple characters / quest-logs ("alts")

Any number of **characters**, each a **named** independent quest-log: own **name, level, XP, active quests, history, append-only `completed`. ONE active. Bar shows active `Lv X Name · N Quests`. **`allowMultiple`.**

- **`Characters`** page (app): **create** (`createCharacter(name)`), **rename** (`renameCharacter`), **switch** (`switchCharacter`), **delete** (`deleteCharacter`; **can't delete the last**). Each starts **fresh Lv 1**. `omarchy-shell qtm.quest-to-mastery createCharacter <name>|deleteCharacter <id>|renameCharacter <id> <name>|switchCharacter <id>|characters`.
- **`resetXp`/`clearQuests`/`startFresh`/`cancelQuest`/`completeQuest`/`addQuest`** act on the **active** character. **`deleteCharacter` removes a whole character** (quests+history+`completed`+XP; not transferred; last can't be deleted; `exportReport` first if you want to keep `completed`). Per-character leveling. **Alt** `Lv1 GameDev · 105 Quests` + `Lv2 Backend · 212 Quests`, etc.

## Journal history cap + JSON export

- **Journal history display capped to last 50** (`HISTORY_DISPLAY_CAP=50`, `Logic.recentHistory`; newest first). **Full `history` retained** in persistence; **nothing dropped**. (`history` types: `quest-added`,`quest-completed`,`quest-cancelled`,`quest-abandoned`,`level-up`,`xp-reset`,`quests-cleared`.)
- **ALL recorded completed quests kept** in append-only **`completed`** (per character), **never trimmed**, **not cleared** by `resetXp`/`clearQuests`/`startFresh`. 
- **`startFresh`** resets quests+history+XP **but keeps `completed`.** (`start-fresh.sh` blunt `sudo rm` fallback removes everything; `deleteCharacter` removes a whole character incl. `completed`.)
- **Export report as JSON** → **`~/Downloads`** (`$XDG_DOWNLOAD_DIR` fallback `~/Downloads`, `mkdir -p`), always. **Naming convention:** `quest-tracker-<character-slug>-report-<YYYY-MM-DDTHHMMSSZ>.json`. 
  - Button **History → Export JSON report**; `omarchy-shell qtm.quest-to-mastery exportReport` returns the path.
  - `schema:"omarchy-quest-tracker.report/v1"`, `exportedAt`, `character{id,name,level,totalXp,xpIntoLevel,xpToNext}`, `counts{activeQuests,completedQuests,historyEvents}`, `activeQuests`, **`completedQuests` (ALL)**, `history`.

## Floating QTM: Quest To Mastery (WoW-style overlay)

A per-screen **layer-shell overlay** (`TrackerOverlay.qml`, `PanelWindow`, `WlrLayer.Top`, **no keyboard focus**, `exclusionMode: Ignore`) shows your **tracked quests on the focused monitor**. Exactly one instance is visible: it appears on whichever monitor is currently focused.

- **Track / Untrack:** each quest card in the **Quest Log** has a **Track** button that turns into **Untrack** when tracked, and is **disabled** once **5** quests are tracked. Locked / **Upcoming** (`requireLevel`) quests can be tracked; expanded view still shows **Requires Lv N**. Untrack also from the floating card's `✕`. Tracked list is **per character**; switching characters swaps it. **Auto-untrack** on complete / cancel / clear / startFresh / character removal.
- **Up to 5** tracked quests per character (`Logic.MAX_TRACKED`). Order = order tracked.
- **Collapsed** shows the **small `Quest tracker:` header + separator** and each **title truncated to `[:15] + ...`**. **Click a title** to expand **only that quest's full objectives**; one open at a time. Expanding on a **bottom** corner grows **upward**; top corners grow down; `right` grows symmetrically. Capped height (**60%** of screen) **scrolls**. **No description / XP** in the card — title + objectives + **Tips Link:**. **http(s) links** (`Logic.trackerLinks`, cap 5, safe extraction, `Text.PlainText`, `Qt.openUrlExternally`, no markup) are clickable; nothing shell-executed. `requireLevel` shown when locked.
- **Opaque or translucent:** automatic — translucent at rest, **fully opaque on hover**. No persisted setting. Fully **theme-adaptive**; **no hardcoded hex**. Same accent palette; objectives = `Qt.darker(subtext, 1.08)`.
- **Position** (persisted `tracker.position`, default **`right`**, `Logic.normalizeTrackerPosition`): panel **Dropdown** on the Quests page. Options: `right`, `top-left`, `top-right`, `bottom-left`, `bottom-right`. Corners offset from screen edge by `Style.gapsOut`; the bar edge offset by `bar.barSize + gap`.
- **Hidden in fullscreen:** unmapped (`visible:false`, **not** opacity 0) on any **real fullscreen** app on that monitor — `Hyprland.monitorFor(screen).activeWorkspace.hasFullscreen` + `lastIpcObject.fullscreen & 2`, **not** maximized (mode 1). Refreshed on Hyprland raw events (`fullscreen`, `openwindow`, `closewindow`, `movewindowv2`, `activewindowv2`, `workspacev2`, `focusedmonv2`, `changefloatingmode`) + `Hyprland.refreshToplevels()`. Fullscreen hides on **that monitor only**; reappears on exit. Still visible when the bar popup is open; popup (Overlay layer) draws above.
- **State v3:** per-character `tracked[]` (ids, unique, capped 5, pruned to existing quests) + top-level `tracker{position}`. **v1/v2 migrate** automatically (`Logic.normalizeState`, `STATE_VERSION=3`); unknown/missing values bounded. `stateFile.watchChanges:true` so per-monitor instances stay in sync.
- **ShellIpc** (`ShellIpc`, concrete types): `trackQuest(id: string)`, `untrackQuest(id: string)`, `toggleTrack(id: string)`, `setTrackerPosition(position: string)`. e.g. `omarchy-shell qtm.quest-to-mastery toggleTrack <questId>`. No network; no shell on untrusted data; `ShellIpc` args concrete.
- `Text.PlainText`; title truncation `Logic.truncate(..., Logic.TRACKER_TITLE_LIMIT=15)`; `Logic.TRACKER_LINK_LIMIT=5`.

