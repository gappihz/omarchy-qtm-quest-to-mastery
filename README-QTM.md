# QTM: Quest To Mastery

WoW-style quest objective tracker for **Omarchy** (`omarchy-shell`, Quickshell). Kind `bar-widget`. id `qtm.quest-to-mastery`. Version `1.2.0`. MIT. **Local only — nothing is sent out.**

## 1. Starting it up

```bash
# install + enable
omarchy plugin add <git-url-of-this-repo> --enable
# or local folder:
omarchy plugin validate ~/.config/omarchy/plugins/qtm.quest-to-mastery
omarchy plugin add file://$PWD --enable --yes
omarchy plugin enable qtm.quest-to-mastery
omarchy restart shell            # or: omarchy-shell shell rescanPlugins
```

- Directory: `~/.config/omarchy/plugins/qtm.quest-to-mastery`.
- Entry point `BarWidget.qml`; `TrackerOverlay.qml`; `QuestLogic.js`; `manifest.json`; `i18n/`. MIT `LICENSE`; `README.md`; `README-QTM.md`. No network; no shell on untrusted data; `Text.PlainText`.
- Bar placement `barWidget.defaultSection: centerEnd`, `allowMultiple: true`. `omarchy bar move` / `omarchy plugin enable qtm.quest-to-mastery <placement>`.
- Click `Lv 1 <Character> · <N> Quests` to open. `omarchy-shell qtm.quest-to-mastery toggle`. Other `ShellIpc` (concrete args): `open`,`close`,`show`,`hide`,`toggle`,`journal`,`characters`,`history`,`resetXp`,`clearQuests`,`startFresh`,`cancelQuest(id:string)`,`exportReport()`,`createCharacter(name:string)`,`deleteCharacter(id:string)`,`renameCharacter(id:string,name:string)`,`switchCharacter(id:string)`,`trackQuest(id:string)`,`untrackQuest(id:string)`,`toggleTrack(id:string)`,`setTrackerPosition(position:string)`.
- Disable/remove (data kept): `omarchy plugin disable qtm.quest-to-mastery` / `omarchy plugin remove qtm.quest-to-mastery`.

## 2. Creating a character

Any number of **characters** / quest-logs ("alts"). Each has own `id`,`name`,`level`,`totalXp`,`xpIntoLevel`,`xpToNext`,`quests`,`history`,`completed`,`tracked`. Only one active.

1. Quests page → **Characters** tab.
2. **Add character** (name; blank → `Character N`). `createCharacter`. `●/○` **switch**. **Rename**. `✕` **delete** (not last; per-char `startFresh`/`resetXp`/`clearQuests`/`cancel`; `startFresh` keeps append-only `completed`). `ShellIpc` equivalents.
3. `startFresh`: quests+history+XP reset, **`completed` kept**. `resetXp`. `clearQuests`. `cancelQuest` no XP. Level curve `100*1.25^(L-1)`, no cap; `MIN_XP=5`,`MAX_XP=100`; explicit `xp` `5..100`; auto `5+floor(proseLen/10)`,`XP_PER_CHARS=10`. `requireLevel` blocks completion until `level>=N` but does **not** block tracking.

## 3. Tracking a quest

- Every quest card (Quest Log + **Upcoming**) has **Track**→**Untrack**; disabled when 5 already tracked & not tracked. `root.trackedCap=5`.
- Floating **Quest tracker:** overlay (`TrackerOverlay.qml`, `PanelWindow`, `WlrLayer.Top`, no keyboard focus, `exclusionMode:Ignore`). **Focused monitor**; one visible. `shown` when `tracked.length>0` & focused & !fullscreen. **`visible:false` unmaps**; hidden on real fullscreen (`hasFullscreen` + `fullscreen & 2`, **not** maximized 1) on that monitor; `Hyprland.refreshToplevels()`. `margins` clear bar.
- Collapsed title `[:15] + ...`; click → full objectives only; one at a time; **Tips Link:** safe http(s); `[:15]`; `Logic.trackerLinks`. `✕`. No description/XP. Bottom-anchored grows up. 60% scroll. `requireLevel` on panel cards, not floating. Per-character `tracked[]`. Auto-untrack on complete/cancel/clear/startFresh/character removal. 
- **Position** (top, beside `N remaining`, small unboxed Dropdown): `right` (default), `top-left`, `top-right`, `bottom-left`, `bottom-right`. Persisted `tracker.position`. `setTrackerPosition`. No tracker tab. 
- **Opaque/translucent**: automatic. `idleOpacity=0.4`, opaque on hover; `card.opacity`; `card.color=popups.background`; no idle border. **No hardcoded hex**. `Qt.darker`/`Commons.Util.alpha`. `barText` `Lv %1 %2 · %3 Quests`. 

## 4. JSON structure to input quests

Journal → **Add quests from JSON**, or **Load from file…** (`~`, absolute/relative path; `JSON.parse`, never executed, no network). `parseQuestsJson`. `Text.PlainText`; no markup; `requireLevel`. 

Minimal quest:
```json
{ "title": "Ship the plugin", "objectives": ["Validate", "Publish"], "xp": 10, "requireLevel": 1 }
```
Accepted shapes:
```json
{ "title": "...", "description": "...", "objectives": ["..."], "xp": 10, "requireLevel": 1 }
[ { "title": "..." }, { "title": "..." } ]
{ "quests": [ { "title": "..." } ] }
```
Fields:
- `title` (required; fallback `name`, else first description line; empty→dropped; `MAX_TITLE=200`).
- `description` (`description`, `details`, `objective`; `MAX_DESCRIPTION=8000`).
- `objectives` (`string[]`, or string one-per-line; strip `- * [ ] xX `; `MAX_OBJECTIVES=100`,`MAX_OBJECTIVE=500`; `objective` string fallback).
- `xp` (positive int `5..100`; `reward` alias; invalid→auto). 
- `requireLevel` int≥1 (`0`/missing=no gate; aliases `requiredLevel`,`level`,`minLevel`). 
- `id` (`[A-Za-z0-9._:-]`,≤64; missing/invalid→generated; colliding→regenerated).
- `createdAt`. Unknown keys dropped. `MAX_QUESTS=500`, `MAX_JSON_BYTES=256*1024`. No-valid→error. 
Only **http/https** links extracted (`extractUrls`/`linksFor`, ≤2048, de-duped, cap 50; tracker cap 5) rendered separately; `Qt.openUrlExternally` on click; no `RichText`. No shell on untrusted data. 

**Prototype-pollution safe**; `cleanText` strips controls/bidi; `sanitizeTracked`; `normalizeTracker`; `normalizeState` v1→v3; `ShellIpc` concrete. 

## 5. Journal history + completed + export

- **Quest Journal**: add title/description/objectives/optional `xp`/`requireLevel`, JSON import. 
- **Journal history**: cap last **50 shown**; `history` ≤2000; `recentHistory`. **All completed quests kept** append-only `completed` (`MAX_COMPLETED`); never trimmed; `startFresh` keeps. `quests-cleared`, `quest-cancelled`, `quest-completed`, `quest-added`, `xp-reset`, `level-up`. 
- **Export JSON report to `~/Downloads`** (`XDG_DOWNLOAD_DIR`, created): `quest-tracker-<character>-report-<UTC>.json`. `exportReport`: version, character, XP, `quests`, **all `completed`**, `history`, `exportedAt`. `History`→**Export JSON report** / `omarchy-shell qtm.quest-to-mastery exportReport`. 

## 6. Where data lives + nothing sent out

- **Local only.** State `~/.local/state/omarchy/quest-tracker/state.json` (`XDG_STATE_HOME`, atomic writes, `watchChanges`). `mkdir`. `~/Downloads`. `~/Documents` copies are docs only. 
- **No network**; no telemetry; no analytics; no external fonts/images; no markup; no shell on untrusted data. Only outbound action = `Qt.openUrlExternally(http(s))` **when you click a link**. `Process` only `mkdir`. No `curl`/`wget`/`sh -c`. `ShellIpc` target `qtm.quest-to-mastery`. No API keys. 
- **State v3** `{version:3,activeCharacter,tracker:{position},characters:[...]}`; `tracked[]`; v1/v2 migrate. Bounded. Theme-adaptive (`qs.Commons.Color`/`Style`); no hardcoded hex; `Text.PlainText`. 
- Helpers `reset-quest-xp.sh`, `start-fresh.sh`. Tests `node tests/questlogic.test.js` (46). 

## 7. Share to the community

`omarchy plugin validate ~/.config/omarchy/plugins/qtm.quest-to-mastery` → VALID. `schemaVersion:1`, `id`,`name`,`version`,`author`,`license`,`description`,`kinds`,`entryPoints`,`barWidget`, `kind:bar-widget`, `entryPoints.barWidget:BarWidget.qml`, safe relative paths, no symlinks, `LICENSE`, `README`, `i18n`, `allowMultiple`. Public GitHub + `omarchy plugin add ... --enable`; marketplace `plugins.omarchy.org`. See `~/Documents/QTM-Quest-To-Mastery-PUBLISH-OMARCHY-MARKETPLACE.md`. Marketplace validates listing, **not** plugin security; **unsandboxed**. No network inside.
