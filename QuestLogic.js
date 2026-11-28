.pragma library

// Pure logic for the QTM: Quest To Mastery plugin: XP math, level curve, quest
// normalization, JSON import parsing, and history shaping. Kept free of QML
// so it can be unit-tested with `node` and reused by any view.

// ---- level curve ------------------------------------------------------------

// XP required to advance from `level` to `level + 1`. "Forever leveling":
// no level cap, and each level costs 1.25x the previous one. Level 1 -> 2
// needs 100, level 2 -> 3 needs 125, level 3 -> 4 needs 156, ... integer.
function xpToNextForLevel(level) {
    var l = Math.max(1, Math.floor(Number(level) || 1))
    var v = 100 * Math.pow(1.25, l - 1)
    if (!isFinite(v)) return MAX_XP_TO_NEXT
    // QML `int` is 32-bit; clamp so a (practically unreachable) huge level can't overflow.
    return Math.min(MAX_XP_TO_NEXT, Math.max(100, Math.floor(v)))
}

var MAX_XP_TO_NEXT = 0x7fffffff

// ---- XP per quest -----------------------------------------------------------

var MIN_XP = 5
var MAX_XP = 100
// One XP per N characters of quest prose when no explicit XP is given.
var XP_PER_CHARS = 10

function clamp(n, lo, hi) {
    return Math.max(lo, Math.min(hi, n))
}

// The "quest description" length that drives XP: the description body plus
// any objective lines, trimmed. Title is not counted (matches the ask).
function describedLength(q) {
    if (!q) return 0
    var len = String(q.description || "").trim().length
    var objectives = Array.isArray(q.objectives) ? q.objectives : []
    for (var i = 0; i < objectives.length; i++) {
        len += String(objectives[i] || "").trim().length
    }
    return len
}

// XP awarded for completing `q`. An explicit positive `xp` on the quest wins
// (JSON-authored quests can pin their own reward); otherwise XP scales with
// how much prose the quest carries, bounded so a huge paste can't farm.
function xpForQuest(q) {
    if (!q) return MIN_XP
    var explicit = Number(q.xp)
    if (isFinite(explicit) && explicit > 0) return clamp(Math.floor(explicit), MIN_XP, MAX_XP)
    return clamp(MIN_XP + Math.floor(describedLength(q) / XP_PER_CHARS), MIN_XP, MAX_XP)
}

// ---- XP application (pure) --------------------------------------------------

// Add `amount` XP to `state`, rolling levels. `state` is
// { level, totalXp, xpIntoLevel, xpToNext }. Returns a NEW state plus a list
// of level-up events (level reached, timestamp). Does not mutate `state`.
function applyXp(state, amount, at) {
    var gained = Math.max(0, Math.floor(Number(amount) || 0))
    var next = {
        level: Math.max(1, Math.floor(Number(state.level) || 1)),
        totalXp: Math.max(0, Math.floor(Number(state.totalXp) || 0)) + gained,
        xpIntoLevel: Math.max(0, Math.floor(Number(state.xpIntoLevel) || 0)) + gained,
        // recompute from level under the 1.25x curve rather than trusting a
        // possibly-stale persisted xpToNext.
        xpToNext: xpToNextForLevel(Math.max(1, Math.floor(Number(state.level) || 1)))
    }
    var levelUps = []
    var stamp = at || new Date().toISOString()
    while (next.xpIntoLevel >= next.xpToNext) {
        next.xpIntoLevel -= next.xpToNext
        next.level += 1
        next.xpToNext = xpToNextForLevel(next.level)
        levelUps.push({ type: "level-up", level: next.level, at: stamp })
    }
    return { state: next, levelUps: levelUps }
}

// ---- string hygiene ---------------------------------------------------------

var MAX_TITLE = 200
var MAX_DESCRIPTION = 8000
var MAX_OBJECTIVE = 500
var MAX_OBJECTIVES = 100
var MAX_QUESTS = 500
var MAX_JSON_BYTES = 256 * 1024
var MAX_HISTORY = 2000
var HISTORY_DISPLAY_CAP = 50
var MAX_COMPLETED = 1000000   // append-only; never trimmed

// Strip control characters (keep \n and \t) and bound length. Prevents
// markup-shaped or control-laden input from reaching untrusted sinks; the
// views render PlainText anyway.
function cleanText(value, maxLen) {
    if (value === null || value === undefined) return ""
    var s = String(value)
    // Drop C0/C1 controls except \n \t, and bidi/format overrides.
    s = s.replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F-\u009F\u200B-\u200F\u202A-\u202E\u2060-\u2064\uFEFF]/g, "")
    if (s.length > maxLen) s = s.slice(0, maxLen)
    return s
}

// ---- quest normalization ----------------------------------------------------

function normalizeObjectives(raw) {
    var out = []
    if (Array.isArray(raw)) {
        for (var i = 0; i < raw.length && out.length < MAX_OBJECTIVES; i++) {
            var line = cleanText(raw[i], MAX_OBJECTIVE).trim()
            if (line !== "") out.push(line)
        }
    } else if (typeof raw === "string") {
        // One objective per line.
        var parts = raw.split(/\r?\n/)
        for (var j = 0; j < parts.length && out.length < MAX_OBJECTIVES; j++) {
            var p = cleanText(parts[j], MAX_OBJECTIVE).trim()
            p = p.replace(/^[-*\[\]xX ]+\s*/, "").trim()
            if (p !== "") out.push(p)
        }
    }
    return out
}

function sanitizeXp(raw) {
    var n = Number(raw)
    if (!isFinite(n) || n <= 0) return null
    return clamp(Math.floor(n), MIN_XP, MAX_XP)
}

// Optional per-quest level gate: completing the quest requires being at least
// this level. Absent / <1 means no requirement. Returns an int >= 0.
function sanitizeRequireLevel(raw) {
    var n = Number(raw)
    if (!isFinite(n) || n < 1) return 0
    return clamp(Math.floor(n), 1, 1000000)
}

// The level required to complete `q` (0 = no requirement).
function requiredLevel(q) { return sanitizeRequireLevel(q && q.requireLevel) }

// Whether `q` can be completed at `level`.
function canComplete(q, level) {
    var need = requiredLevel(q)
    return need === 0 || (Math.floor(Number(level) || 1)) >= need
}

// Turn arbitrary input into a quest or null. Unknown keys are dropped.
// `idGen` produces an id when the source has none.
function normalizeQuest(raw, idGen) {
    if (!raw || typeof raw !== "object") return null
    var title = cleanText(raw.title !== undefined ? raw.title : raw.name, MAX_TITLE).trim()

    var description = cleanText(
        raw.description !== undefined ? raw.description
            : (raw.details !== undefined ? raw.details
            : (raw.objective !== undefined ? raw.objective : "")),
        MAX_DESCRIPTION)

    // Fall back to the first line of the description for title-less entries,
    // and drop that line from the body so it isn't shown/counted twice.
    if (title === "") {
        var trimmedBody = description.replace(/^\s+/, "")
        var nl = trimmedBody.search(/\r?\n/)
        var firstLine = (nl >= 0 ? trimmedBody.slice(0, nl) : trimmedBody).trim()
        title = firstLine.slice(0, MAX_TITLE)
        description = (nl >= 0 ? trimmedBody.slice(nl + (trimmedBody.charAt(nl) === "\r" ? 2 : 1)) : "").replace(/^\s+/, "")
    }
    if (title === "") return null

    var objectives = normalizeObjectives(raw.objectives)

    // Keep a single-string objective merged into description if no list form.
    if (objectives.length === 0 && typeof raw.objective === "string" && description === "") {
        description = cleanText(raw.objective, MAX_DESCRIPTION)
    }

    var id = cleanText(raw.id, 64).trim()
    if (id === "" || !/^[A-Za-z0-9._:-]+$/.test(id)) id = (idGen ? idGen() : makeId())

    return {
        id: id,
        title: title,
        description: description,
        objectives: objectives,
        xp: sanitizeXp(raw.xp !== undefined ? raw.xp : raw.reward),
        requireLevel: sanitizeRequireLevel(raw.requireLevel !== undefined ? raw.requireLevel
            : (raw.requiredLevel !== undefined ? raw.requiredLevel
            : (raw.level !== undefined ? raw.level : raw.minLevel))),
        createdAt: (typeof raw.createdAt === "string" && raw.createdAt !== "") ? raw.createdAt.slice(0, 32) : new Date().toISOString()
    }
}

// ---- JSON import ------------------------------------------------------------

// Parse a pasted/loaded JSON body into a list of normalized quests.
// Accepts: a single quest object; an array of quests; or { "quests": [...] }.
// Returns { quests: [...], error: "" | message }. Never throws.
function parseQuestsJson(text, idGen) {
    var raw = String(text === null || text === undefined ? "" : text)
    if (raw.trim() === "") return { quests: [], error: "empty" }
    if (raw.length > MAX_JSON_BYTES) return { quests: [], error: "too-large" }

    var parsed
    try {
        parsed = JSON.parse(raw)
    } catch (e) {
        return { quests: [], error: "invalid-json" }
    }

    var list = null
    if (Array.isArray(parsed)) list = parsed
    else if (parsed && Array.isArray(parsed.quests)) list = parsed.quests
    else if (parsed && typeof parsed === "object") list = [parsed]
    else return { quests: [], error: "invalid-shape" }

    var out = []
    for (var i = 0; i < list.length && out.length < MAX_QUESTS; i++) {
        var q = normalizeQuest(list[i], idGen)
        if (q) out.push(q)
    }
    if (out.length === 0) return { quests: [], error: "no-valid-quests" }
    return { quests: out, error: "" }
}

// ---- ids --------------------------------------------------------------------

var _idCounter = 0
function makeId() {
    _idCounter = (_idCounter + 1) % 0xFFFFFF
    var rand = Math.floor(Math.random() * 0xFFFFFF).toString(16)
    return "q_" + Date.now().toString(36) + "_" + _idCounter.toString(36) + "_" + rand
}

// ---- history ----------------------------------------------------------------

function historyEntry(type, data) {
    var entry = { type: type, at: new Date().toISOString() }
    if (data) for (var k in data) if (k !== "type" && k !== "at") entry[k] = data[k]
    return entry
}

// ---- truncation -------------------------------------------------------------

// First `n` characters with a concatenated "..." when shortened. `n` counts
// Unicode code points, not UTF-16 units, so emoji don't get split.
function truncate(s, n) {
    var str = String(s === null || s === undefined ? "" : s)
    var cps = Array.from(str)
    if (cps.length <= n) return str
    return cps.slice(0, n).join("") + "..."
}

// Extract safe http(s) URLs from text. No markup is interpreted; callers render
// PlainText and expose these as separate clickable links. Bounded + de-duped.
function extractUrls(text) {
    var s = String(text === null || text === undefined ? "" : text)
    var re = /https?:\/\/[^\s<>"'`]+/gi
    var out = []; var m
    while ((m = re.exec(s)) !== null) {
        var u = m[0].replace(/[.,;:!?)\]}'"*]+$/, "")
        if (u.length <= 2048 && out.indexOf(u) < 0) out.push(u)
        if (out.length >= 50) break
    }
    return out
}

// All safe links in a quest (title + description + objectives), de-duped.
function linksFor(q) {
    if (!q) return []
    var blob = (String(q.title || "") + "\n" + String(q.description || "") + "\n" +
        (Array.isArray(q.objectives) ? q.objectives.join("\n") : String(q.objectives || "")))
    return extractUrls(blob)
}

// One-line preview: collapse whitespace, then truncate.
function preview(s, n) {
    var str = String(s === null || s === undefined ? "" : s).replace(/\s+/g, " ").trim()
    return truncate(str, n)
}


// ===========================================================================
// Multi-character / multi-quest-log model
// ===========================================================================

var STATE_VERSION = 3
var DEFAULT_CHARACTER_NAME = "Character"

// ---- floating tracker -----------------------------------------------------
var MAX_TRACKED = 5
var TRACKER_TITLE_LIMIT = 15      // collapsed tracker title: 15 chars + "..."
var TRACKER_LINK_LIMIT = 5        // tips links shown per expanded quest
var TRACKER_POSITIONS = ["right", "top-left", "top-right", "bottom-left", "bottom-right"]
var DEFAULT_TRACKER_POSITION = "right"

// XP/level defaults shared by every fresh character.
function freshXp() {
    return { level: 1, totalXp: 0, xpIntoLevel: 0, xpToNext: xpToNextForLevel(1) }
}

// A new, empty character (a.k.a. quest log / "alt account").
function makeCharacter(name, id) {
    var f = freshXp()
    return {
        id: (id && /^[A-Za-z0-9._:-]+$/.test(id)) ? String(id).slice(0, 64) : makeId(),
        name: cleanText(name, MAX_TITLE).trim() || DEFAULT_CHARACTER_NAME,
        level: f.level,
        totalXp: f.totalXp,
        xpIntoLevel: f.xpIntoLevel,
        xpToNext: f.xpToNext,
        quests: [],          // active (incomplete)
        history: [],         // event log; DISPLAY last HISTORY_DISPLAY_CAP
        completed: [],       // append-only record of ALL completed quests; never trimmed; exportable
        tracked: []          // floating tracker: up to MAX_TRACKED quest ids
    }
}

function normalizeCompleted(raw) {
    var list = Array.isArray(raw) ? raw : []
    var out = []
    for (var i = 0; i < list.length && out.length < MAX_COMPLETED; i++) {
        var e = list[i]
        if (!e || typeof e !== "object") continue
        var entry = {}
        for (var k in e) { if (k === "__proto__" || k === "constructor" || k === "prototype") continue; entry[k] = e[k] }
        if (entry.quest && typeof entry.quest === "object") { /* keep snapshot */ }
        out.push(entry)
    }
    return out
}

// ---- floating tracker helpers ---------------------------------------------
// Tracked quest ids: strings, unique, capped. Order = the order they were
// tracked (the floating tracker renders them in that order).
function sanitizeTracked(raw) {
    var list = Array.isArray(raw) ? raw : []
    var out = []
    for (var i = 0; i < list.length; i++) {
        var id = list[i]
        if (typeof id !== "string") continue
        id = id.slice(0, 64)
        if (!id || out.indexOf(id) >= 0) continue
        out.push(id)
        if (out.length >= MAX_TRACKED) break
    }
    return out
}

function normalizeTrackerPosition(pos) {
    var p = String(pos || "")
    return TRACKER_POSITIONS.indexOf(p) >= 0 ? p : DEFAULT_TRACKER_POSITION
}

function normalizeTracker(raw) {
    var t = (raw && typeof raw === "object") ? raw : {}
    return { position: normalizeTrackerPosition(t.position) }
}

// Resolve tracked ids to quests, preserving the tracked order; missing ids
// (completed/cancelled/imported state) are simply skipped.
function trackedQuests(quests, tracked) {
    var qs = Array.isArray(quests) ? quests : []
    var ids = sanitizeTracked(tracked)
    var out = []
    for (var i = 0; i < ids.length; i++) {
        for (var j = 0; j < qs.length; j++) {
            if (qs[j] && qs[j].id === ids[i]) { out.push(qs[j]); break }
        }
    }
    return out
}

function isTracked(tracked, id) {
    return sanitizeTracked(tracked).indexOf(String(id || "")) >= 0
}

function canTrack(quests, tracked, id) {
    var ids = sanitizeTracked(tracked)
    var sid = String(id || "")
    if (!sid || ids.indexOf(sid) >= 0 || ids.length >= MAX_TRACKED) return false
    var qs = Array.isArray(quests) ? quests : []
    for (var i = 0; i < qs.length; i++) if (qs[i] && qs[i].id === sid) return true
    return false
}

function toggleTracked(tracked, id, quests) {
    var ids = sanitizeTracked(tracked)
    var sid = String(id || "")
    var at = ids.indexOf(sid)
    if (at >= 0) { ids.splice(at, 1); return ids }
    if (!canTrack(quests, ids, sid)) return ids
    ids.push(sid)
    return ids
}

function removeTracked(tracked, id) {
    var ids = sanitizeTracked(tracked)
    var at = ids.indexOf(String(id || ""))
    if (at >= 0) ids.splice(at, 1)
    return ids
}

function trackerLinks(q, limit) {
    var n = (typeof limit === "number" && limit >= 0) ? Math.floor(limit) : TRACKER_LINK_LIMIT
    return linksFor(q).slice(0, n)
}

function normalizeCharacter(raw) {
    if (!raw || typeof raw !== "object") return null
    var base = makeCharacter(raw.name, raw.id)
    base.level = clampIntC(raw.level, 1, 0x7fffffff, 1)
    base.totalXp = clampIntC(raw.totalXp, 0, 0x7fffffff, 0)
    base.xpToNext = xpToNextForLevel(base.level)
    base.xpIntoLevel = clampIntC(raw.xpIntoLevel, 0, Math.max(0, base.xpToNext - 1), 0)
    var qs = Array.isArray(raw.quests) ? raw.quests : []
    base.quests = []
    for (var i = 0; i < qs.length && base.quests.length < MAX_QUESTS; i++) {
        var q = normalizeQuest(qs[i], makeId)
        if (q) base.quests.push(q)
    }
    base.history = sanitizeHistoryList(raw.history)
    base.completed = normalizeCompleted(raw.completed)
    // tracked ids: keep only quests that still exist, dedupe, cap at 5
    var validIds = {}
    for (var qi = 0; qi < base.quests.length; qi++) validIds[base.quests[qi].id] = true
    var rawTracked = Array.isArray(raw.tracked) ? raw.tracked : []
    var validTracked = []
    for (var ti = 0; ti < rawTracked.length; ti++) {
        var tid = rawTracked[ti]
        if (typeof tid === "string" && validIds[tid]) validTracked.push(tid)
    }
    base.tracked = sanitizeTracked(validTracked)
    return base
}

function clampIntC(v, lo, hi, fb) {
    var n = Math.floor(Number(v)); if (!isFinite(n)) n = (fb === undefined ? lo : fb)
    n = Math.max(lo, n); if (hi !== null && hi !== undefined) n = Math.min(hi, n); return n
}

function sanitizeHistoryList(raw) {
    var list = Array.isArray(raw) ? raw : []
    var out = []
    for (var i = 0; i < list.length; i++) {
        var e = list[i]
        if (!e || typeof e !== "object" || typeof e.type !== "string") continue
        var entry = {}
        for (var k in e) { if (k === "__proto__" || k === "constructor" || k === "prototype") continue; entry[k] = e[k] }
        if (typeof entry.title === "string") entry.title = cleanText(entry.title, 200)
        out.push(entry)
    }
    return out   // not trimmed; display caps to HISTORY_DISPLAY_CAP
}

// Rebuild full state. Migrates legacy v1 single-character state into one character.
function normalizeState(raw) {
    var s = (raw && typeof raw === "object") ? raw : {}

    // legacy v1: top-level quests/history/xp on `s`, no `characters`
    if (!Array.isArray(s.characters)) {
        var legacy = makeCharacter(s.characterName || s.name || DEFAULT_CHARACTER_NAME)
        legacy.level = clampIntC(s.level, 1, 0x7fffffff, 1)
        legacy.totalXp = clampIntC(s.totalXp, 0, 0x7fffffff, 0)
        legacy.xpToNext = xpToNextForLevel(legacy.level)
        legacy.xpIntoLevel = clampIntC(s.xpIntoLevel, 0, Math.max(0, legacy.xpToNext - 1), 0)
        var lqs = Array.isArray(s.quests) ? s.quests : []
        legacy.quests = []
        for (var i = 0; i < lqs.length && legacy.quests.length < MAX_QUESTS; i++) { var q = normalizeQuest(lqs[i], makeId); if (q) legacy.quests.push(q) }
        legacy.history = sanitizeHistoryList(s.history)
        legacy.completed = normalizeCompleted(s.completed)
        // carry forward already-recorded completions from history if no explicit completed log
        if (legacy.completed.length === 0) {
            legacy.completed = legacy.history.filter(function(e) { return e && e.type === "quest-completed" }).slice()
        }
        return { version: STATE_VERSION, activeCharacter: legacy.id, tracker: normalizeTracker(s.tracker), characters: [legacy] }
    }

    var chars = []
    for (var c = 0; c < s.characters.length; c++) { var ch = normalizeCharacter(s.characters[c]); if (ch) chars.push(ch) }
    if (chars.length === 0) chars.push(makeCharacter(DEFAULT_CHARACTER_NAME))
    var active = (typeof s.activeCharacter === "string") ? s.activeCharacter : ""
    if (!chars.some(function(c) { return c.id === active })) active = chars[0].id
    return { version: STATE_VERSION, activeCharacter: active, tracker: normalizeTracker(s.tracker), characters: chars }
}

// last `cap` history events, newest first, for DISPLAY (full log retained).
function recentHistory(list, cap) {
    var arr = Array.isArray(list) ? list.slice() : []
    arr.sort(function(a, b) { return String(b.at || "").localeCompare(String(a.at || "")) })
    return arr.slice(0, cap === undefined ? HISTORY_DISPLAY_CAP : cap)
}

// ---- export report (all recorded completed quests + XP + history) ----
function slug(s) { return String(s || "").toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "").slice(0, 40) || "character" }
function timestampSlug(date) {
    var d = date || new Date()
    function p(n) { return (n < 10 ? "0" : "") + n }
    return d.getUTCFullYear() + "-" + p(d.getUTCMonth() + 1) + "-" + p(d.getUTCDate()) + "T" +
        p(d.getUTCHours()) + p(d.getUTCMinutes()) + p(d.getUTCSeconds()) + "Z"
}
// naming convention: quest-tracker-<character-slug>-report-<UTC timestamp>.json
function exportFilename(characterName, date) { return "quest-tracker-" + slug(characterName) + "-report-" + timestampSlug(date) + ".json" }

function exportReport(character, date) {
    var c = character || {}
    var now = (date || new Date())
    return {
        schema: "omarchy-quest-tracker.report/v1",
        exportedAt: now.toISOString(),
        plugin: "qtm.quest-to-mastery",
        character: {
            id: c.id || "", name: c.name || "",
            level: c.level || 1, totalXp: c.totalXp || 0,
            xpIntoLevel: c.xpIntoLevel || 0, xpToNext: c.xpToNext || 100
        },
        counts: {
            activeQuests: (c.quests || []).length,
            completedQuests: (c.completed || []).length,
            historyEvents: (c.history || []).length
        },
        activeQuests: c.quests || [],
        completedQuests: c.completed || [],     // ALL recorded completed quests, kept + exported
        history: c.history || []
    }
}
