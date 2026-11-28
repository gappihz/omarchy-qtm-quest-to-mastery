// Regression tests for QuestLogic.js (run: `node tests/questlogic.test.js`).
// No test framework; plain asserts. Covers XP math, leveling, normalization,
// JSON import robustness, truncation, and markup/control-shaped input safety.

'use strict'
const fs = require('fs')
const path = require('path')
const assert = require('assert')

// `.pragma library` is a QML directive; strip it for Node.
let src = fs.readFileSync(path.join(__dirname, '..', 'QuestLogic.js'), 'utf8')
src = src.replace(/^\s*\.pragma\s+library\s*$/m, '')

const m = { exports: {} }
new Function('exports', 'module',
  src + '\n;module.exports={xpToNextForLevel,xpForQuest,applyXp,normalizeQuest,parseQuestsJson,truncate,preview,cleanText,historyEntry,makeId,canComplete,requiredLevel,extractUrls,linksFor,makeCharacter,normalizeState,recentHistory,exportReport,exportFilename,sanitizeTracked,normalizeTracker,normalizeTrackerPosition,trackedQuests,isTracked,canTrack,toggleTracked,removeTracked,trackerLinks,STATE_VERSION,HISTORY_DISPLAY_CAP,MAX_TRACKED,TRACKER_TITLE_LIMIT,TRACKER_LINK_LIMIT,TRACKER_POSITIONS,DEFAULT_TRACKER_POSITION,MIN_XP,MAX_XP};'
)(m.exports, m)
const L = m.exports

let passed = 0
function test(name, fn) { fn(); passed++; console.log('ok -', name) }

// ---- XP / leveling ----
test('xpToNextForLevel 1.25x forever curve', () => {
  assert.strictEqual(L.xpToNextForLevel(1), 100)   // L1 -> L2
  assert.strictEqual(L.xpToNextForLevel(2), 125)   // L2 -> L3
  assert.strictEqual(L.xpToNextForLevel(3), 156)   // L3 -> L4 (1.25x)
  assert.strictEqual(L.xpToNextForLevel(4), 195)
  assert.ok(L.xpToNextForLevel(10) > L.xpToNextForLevel(9)) // ever increasing
  assert.ok(Number.isInteger(L.xpToNextForLevel(7)))
})

test('xp minimum when no prose', () => {
  assert.strictEqual(L.xpForQuest({ title: 'x', description: '' }), L.MIN_XP)
})

test('xp scales with description length (1 per 10 chars)', () => {
  const q = { title: 't', description: 'a'.repeat(200), objectives: [] }
  assert.strictEqual(L.xpForQuest(q), 25)
})

test('xp counts objective lines too', () => {
  const q = { title: 't', description: 'a'.repeat(50), objectives: ['b'.repeat(50)] }
  assert.strictEqual(L.xpForQuest(q), 15) // (50 + 50) chars / 10 + 5
})

test('xp title is not counted', () => {
  const q = { title: 't'.repeat(500), description: '', objectives: [] }
  assert.strictEqual(L.xpForQuest(q), L.MIN_XP)
})

test('explicit xp wins and is clamped', () => {
  assert.strictEqual(L.xpForQuest({ title: 'x', description: '', xp: 37 }), 37)
  assert.strictEqual(L.xpForQuest({ title: 'x', description: '', xp: 99999 }), L.MAX_XP)
  assert.strictEqual(L.xpForQuest({ title: 'x', description: '', xp: -5 }), L.MIN_XP)
})

test('applyXp rolls a single level', () => {
  const r = L.applyXp({ level: 1, totalXp: 90, xpIntoLevel: 90, xpToNext: 100 }, 25, '2026-01-01T00:00:00Z')
  assert.deepStrictEqual(r.state, { level: 2, totalXp: 115, xpIntoLevel: 15, xpToNext: 125 })
  assert.deepStrictEqual(r.levelUps, [{ type: 'level-up', level: 2, at: '2026-01-01T00:00:00Z' }])
})

test('applyXp rolls multiple levels', () => {
  const r = L.applyXp({ level: 1, totalXp: 0, xpIntoLevel: 0, xpToNext: 100 }, 1000, 't')
  assert.ok(r.state.level > 1)
  assert.strictEqual(r.levelUps.length, r.state.level - 1)
  assert.strictEqual(r.state.xpToNext, L.xpToNextForLevel(r.state.level))
})

test('applyXp does not mutate input', () => {
  const input = { level: 1, totalXp: 0, xpIntoLevel: 0, xpToNext: 100 }
  L.applyXp(input, 500, 't')
  assert.deepStrictEqual(input, { level: 1, totalXp: 0, xpIntoLevel: 0, xpToNext: 100 })
})

// ---- truncation ----
test('truncate to 30 with concatenated "..."', () => {
  assert.strictEqual(L.truncate('a'.repeat(40), 30), 'a'.repeat(30) + '...')
  assert.strictEqual(L.truncate('short', 30), 'short')
})

test('truncate counts code points, not UTF-16 units', () => {
  const out = L.truncate('😀'.repeat(40), 30)
  assert.strictEqual(Array.from(out).length, 33) // 30 + '...'
  assert.ok(!/�/.test(out))
})

// ---- normalization ----
test('normalizeQuest requires a title', () => {
  assert.strictEqual(L.normalizeQuest({ description: '' }, L.makeId), null)
  assert.strictEqual(L.normalizeQuest({}, L.makeId), null)
  assert.strictEqual(L.normalizeQuest(null, L.makeId), null)
})

test('normalizeQuest title fallback from first description line', () => {
  const q = L.normalizeQuest({ description: 'First line\nsecond' }, L.makeId)
  assert.strictEqual(q.title, 'First line')
  assert.strictEqual(q.description, 'second')
})

test('normalizeQuest drops unknown keys and bounds length', () => {
  const q = L.normalizeQuest({ title: 't', description: 'x'.repeat(99999), evil: '<script>', objectives: ['a', '', 'b'] }, L.makeId)
  assert.ok(!('evil' in q))
  assert.ok(q.description.length <= 8000)
  assert.deepStrictEqual(q.objectives, ['a', 'b'])
})

test('normalizeQuest rejects unsafe ids', () => {
  const q = L.normalizeQuest({ title: 't', id: '../../etc/passwd' }, L.makeId)
  assert.ok(!q.id.includes('/'))
  assert.ok(!q.id.includes('..'))
})

// ---- JSON import ----
test('parseQuestsJson: single object', () => {
  const r = L.parseQuestsJson('{"title":"A","description":"d","objectives":["o1","o2"],"xp":20}', L.makeId)
  assert.strictEqual(r.error, '')
  assert.strictEqual(r.quests.length, 1)
  assert.deepStrictEqual(r.quests[0].objectives, ['o1', 'o2'])
  assert.strictEqual(r.quests[0].xp, 20)
})

test('parseQuestsJson: array', () => {
  const r = L.parseQuestsJson('[{"title":"A"},{"title":"B","description":"x"}]', L.makeId)
  assert.strictEqual(r.quests.length, 2)
})

test('parseQuestsJson: { quests: [...] }', () => {
  const r = L.parseQuestsJson('{"quests":[{"title":"A"}]}', L.makeId)
  assert.strictEqual(r.quests.length, 1)
})

test('parseQuestsJson: invalid json never throws', () => {
  assert.strictEqual(L.parseQuestsJson('not json', L.makeId).error, 'invalid-json')
  assert.strictEqual(L.parseQuestsJson('', L.makeId).error, 'empty')
  assert.strictEqual(L.parseQuestsJson('   ', L.makeId).error, 'empty')
  assert.strictEqual(L.parseQuestsJson('123', L.makeId).error, 'invalid-shape')
  assert.strictEqual(L.parseQuestsJson('[]', L.makeId).error, 'no-valid-quests')
})

test('parseQuestsJson: rejects oversized body', () => {
  assert.strictEqual(L.parseQuestsJson('x'.repeat(300000), L.makeId).error, 'too-large')
})

test('parseQuestsJson: no prototype pollution', () => {
  const r = L.parseQuestsJson('{"title":"A","__proto__":{"polluted":true},"constructor":{"x":1}}', L.makeId)
  assert.strictEqual(({}).polluted, undefined)
  assert.ok(!('__proto__' in r.quests[0]) || r.quests[0].__proto__ === Object.prototype)
})

// ---- markup-shaped / control-shaped input safety ----
test('markup-shaped input is returned inert, rendered PlainText by views', () => {
  assert.strictEqual(L.cleanText('<img src=x onerror=alert(1)>', 100), '<img src=x onerror=alert(1)>')
  const q = L.normalizeQuest({ title: '<b>bold</b>', description: '<script>alert(1)</script>', objectives: ['<img src=x>'] }, L.makeId)
  assert.strictEqual(q.title, '<b>bold</b>')
  assert.strictEqual(q.description, '<script>alert(1)</script>')
  assert.deepStrictEqual(q.objectives, ['<img src=x>'])
})

test('control + bidi + zero-width chars are stripped', () => {
  assert.strictEqual(L.cleanText('a\u0000b\u000Bc\u202Ed\uFEFFe\u200Bf', 100), 'abcdef')
  // newlines / tabs preserved
  assert.strictEqual(L.cleanText('a\nb\tc', 100), 'a\nb\tc')
})

test('nothing executed / no shell: titles are pure data', () => {
  const q = L.normalizeQuest({ title: '$(rm -rf ~)', description: '`id`; rm -rf /', objectives: ['x"]; do evil'] }, L.makeId)
  assert.strictEqual(q.title, '$(rm -rf ~)')
  assert.strictEqual(q.description, '`id`; rm -rf /')
})

// ---- requireLevel gate ----
test('requireLevel optional, not required', () => {
  const noReq = L.normalizeQuest({ title: 'x' }, L.makeId)
  assert.strictEqual(noReq.requireLevel, 0)
  assert.strictEqual(L.canComplete(noReq, 1), true)
})

test('requireLevel parses int >=1', () => {
  assert.strictEqual(L.normalizeQuest({ title: 'x', requireLevel: 5 }, L.makeId).requireLevel, 5)
  assert.strictEqual(L.normalizeQuest({ title: 'x', requiredLevel: 3 }, L.makeId).requireLevel, 3)
  assert.strictEqual(L.normalizeQuest({ title: 'x', requireLevel: 0 }, L.makeId).requireLevel, 0)
  assert.strictEqual(L.normalizeQuest({ title: 'x', requireLevel: -2 }, L.makeId).requireLevel, 0)
  assert.strictEqual(L.normalizeQuest({ title: 'x', requireLevel: 'abc' }, L.makeId).requireLevel, 0)
})

test('canComplete gated by level', () => {
  const q = L.normalizeQuest({ title: 'x', requireLevel: 5 }, L.makeId)
  assert.strictEqual(L.requiredLevel(q), 5)
  assert.strictEqual(L.canComplete(q, 4), false)
  assert.strictEqual(L.canComplete(q, 5), true)
  assert.strictEqual(L.canComplete(q, 9), true)
})

test('requireLevel does not inflate XP', () => {
  const q = L.normalizeQuest({ title: 'x', description: '', requireLevel: 10 }, L.makeId)
  assert.strictEqual(L.xpForQuest(q), L.MIN_XP)
})

// ---- safe URL extraction (no markup interpretation; PlainText body + clickable links) ----
test('extractUrls finds http(s), trims trailing punctuation, de-dupes', () => {
  const urls = L.extractUrls('see https://omarchy.org, and http://x.example/a?b=1. again https://omarchy.org')
  assert.ok(urls.includes('https://omarchy.org'))
  assert.ok(urls.includes('http://x.example/a?b=1'))
  assert.strictEqual(urls.filter(u => u === 'https://omarchy.org').length, 1)
  assert.ok(!urls.some(u => /[.,;!?]$/.test(u)))
})

test('extractUrls ignores non-http schemes and markup is inert', () => {
  assert.deepStrictEqual(L.extractUrls('javascript:alert(1)'), [])
  assert.deepStrictEqual(L.extractUrls('file:///etc/passwd'), [])
  // <img src=...> body is NOT auto-loaded; any extracted URL is just a manual link
  assert.ok(!L.extractUrls('<img src=x onerror=alert(1)>').includes('x'))
  assert.ok(!L.extractUrls('data:text/html,<script>').length)
})

test('linksFor scans title + description + objectives', () => {
  const q = { title: 't', description: 'docs https://omarchy.org', objectives: ['read https://plugins.omarchy.org', 'x'] }
  const links = L.linksFor(q)
  assert.ok(links.includes('https://omarchy.org'))
  assert.ok(links.includes('https://plugins.omarchy.org'))
})

// ---- multi-character ----
test('makeCharacter: fresh empty character', () => {
  const c = L.makeCharacter('GameDev')
  assert.strictEqual(c.name, 'GameDev'); assert.strictEqual(c.level, 1); assert.strictEqual(c.totalXp, 0)
  assert.strictEqual(c.xpToNext, 100); assert.deepStrictEqual(c.quests, []); assert.deepStrictEqual(c.history, []); assert.deepStrictEqual(c.completed, [])
})

test('normalizeState: legacy v1 single -> one character (migration)', () => {
  const st = L.normalizeState({ version: 1, level: 3, totalXp: 450, xpIntoLevel: 50, xpToNext: 300, quests: [{ title: 't' }], history: [{ type: 'quest-completed', title: 'x', xp: 5, at: '2026-01-01T00:00:00Z' }] })
  assert.strictEqual(st.version, L.STATE_VERSION); assert.strictEqual(st.characters.length, 1)
  const c = st.characters[0]; assert.strictEqual(c.level, 3); assert.strictEqual(c.totalXp, 450); assert.strictEqual(c.xpToNext, L.xpToNextForLevel(3))
  assert.strictEqual(c.quests.length, 1); assert.ok(st.activeCharacter === c.id)
  assert.ok(c.completed.length >= 1) // carried from history
})

test('normalizeState: multiple characters + active', () => {
  const st = L.normalizeState({ version: 2, activeCharacter: 'b', characters: [{ id: 'a', name: 'Backend' }, { id: 'b', name: 'GameDev', level: 1 }] })
  assert.deepStrictEqual(st.characters.map(c => c.name), ['Backend', 'GameDev']); assert.strictEqual(st.activeCharacter, 'b')
  assert.strictEqual(st.characters[1].level, 1) // Alt starts at Lv 1
})

test('normalizeState: always at least one character; bad active falls back', () => {
  assert.strictEqual(L.normalizeState({}).characters.length, 1)
  assert.strictEqual(L.normalizeState({ version: 2, activeCharacter: 'zzz', characters: [{ id: 'a', name: 'A' }] }).activeCharacter, 'a')
})

// ---- history cap (display 50; completed kept) ----
test('recentHistory shows last 50 newest-first; full log retained', () => {
  const h = []; for (let i = 0; i < 120; i++) h.push({ type: 'quest-completed', title: 'q' + i, at: new Date(Date.UTC(2026, 0, 1, 0, i)).toISOString() })
  const recent = L.recentHistory(h)               // default cap 50
  assert.strictEqual(recent.length, 50); assert.strictEqual(recent[0].title, 'q119'); assert.strictEqual(recent[49].title, 'q70')
  assert.strictEqual(L.recentHistory(h, 5).length, 5); assert.strictEqual(h.length, 120)
})

// ---- export report ----
test('exportReport keeps ALL completed + history + XP; naming convention', () => {
  const c = L.makeCharacter('My GameDev!'); c.level = 2; c.totalXp = 150; c.xpIntoLevel = 25; c.xpToNext = 125
  c.quests = [{ title: 'a' }]; c.completed = [{ type: 'quest-completed', title: 'done', xp: 9 }]; c.history = [{ type: 'level-up', level: 2 }]
  const rep = L.exportReport(c, new Date(Date.UTC(2026, 10, 27, 9, 5, 3)))
  assert.strictEqual(rep.schema, 'omarchy-quest-tracker.report/v1'); assert.strictEqual(rep.character.name, 'My GameDev!'); assert.strictEqual(rep.character.level, 2)
  assert.strictEqual(rep.counts.completedQuests, 1); assert.strictEqual(rep.completedQuests[0].title, 'done'); assert.strictEqual(rep.history.length, 1); assert.strictEqual(rep.activeQuests.length, 1)
  const fn = L.exportFilename('My GameDev!', new Date(Date.UTC(2026, 10, 27, 9, 5, 3)))
  assert.strictEqual(fn, 'quest-tracker-my-gamedev-report-2026-11-27T090503Z.json')
})

// ---- floating tracker ----
test('tracker: fresh character has tracked [] and state is v3', () => {
  const c = L.makeCharacter('T'); assert.deepStrictEqual(c.tracked, [])
  assert.strictEqual(L.STATE_VERSION, 3)
})

test('tracker: v2 state migrates to v3 with tracked [] + default position', () => {
  const st = L.normalizeState({ version: 2, activeCharacter: 'a', characters: [{ id: 'a', name: 'A', quests: [{ id: 'q1', title: 'Q1' }] }] })
  assert.strictEqual(st.version, 3); assert.deepStrictEqual(st.characters[0].tracked, [])
  assert.deepStrictEqual(st.tracker, { position: 'right' })
})

test('tracker: v1 state migrates with tracker defaults', () => {
  const st = L.normalizeState({ version: 1, quests: [{ id: 'q1', title: 'Q1' }] })
  assert.strictEqual(st.version, 3); assert.deepStrictEqual(st.characters[0].tracked, [])
  assert.deepStrictEqual(st.tracker, { position: 'right' })
})

test('tracker: normalizeCharacter keeps only existing quest ids, dedupes, caps 5', () => {
  const quests = []; for (let i = 1; i <= 7; i++) quests.push({ id: 'q' + i, title: 'Q' + i })
  const st = L.normalizeState({ version: 3, tracker: { position: 'top-left' }, characters: [{ id: 'a', name: 'A', quests, tracked: ['q3','q1','q3','q9', 7, 'q2','q4','q5','q6'] }] })
  assert.deepStrictEqual(st.characters[0].tracked, ['q3','q1','q2','q4','q5'])
  assert.deepStrictEqual(st.tracker, { position: 'top-left' })
})

test('tracker: toggleTracked adds/removes, caps at 5, rejects unknown', () => {
  const quests = []; for (let i = 1; i <= 6; i++) quests.push({ id: 'q' + i, title: 'Q' + i })
  let t = []
  t = L.toggleTracked(t, 'q1', quests); assert.deepStrictEqual(t, ['q1'])
  t = L.toggleTracked(t, 'q1', quests); assert.deepStrictEqual(t, [])
  t = ['q1','q2','q3','q4','q5']
  assert.deepStrictEqual(L.toggleTracked(t, 'q6', quests), t) // full
  assert.deepStrictEqual(L.toggleTracked(t, 'nope', quests), t) // unknown
  assert.deepStrictEqual(L.removeTracked(t, 'q3'), ['q1','q2','q4','q5'])
})

test('tracker: trackedQuests preserves tracked order and skips missing', () => {
  const qs = [{ id: 'a', title: 'A' }, { id: 'b', title: 'B' }, { id: 'c', title: 'C' }]
  assert.deepStrictEqual(L.trackedQuests(qs, ['c','x','a']).map(q => q.id), ['c','a'])
})

test('tracker: invalid position falls back to right', () => {
  assert.strictEqual(L.normalizeTrackerPosition('bottom-right'), 'bottom-right')
  assert.strictEqual(L.normalizeTrackerPosition('left'), 'right')
  assert.strictEqual(L.normalizeTrackerPosition(''), 'right')
  assert.strictEqual(L.normalizeTrackerPosition(null), 'right')
})

test('tracker: title truncates to 15 chars + ellipsis', () => {
  assert.strictEqual(L.truncate('Short title', L.TRACKER_TITLE_LIMIT), 'Short title')
  assert.strictEqual(L.truncate('0123456789abcdef', L.TRACKER_TITLE_LIMIT), '0123456789abcde...')
})

test('tracker: trackerLinks caps tips links', () => {
  const q = { title: 'T', description: 'https://a.example/1 https://b.example/2', objectives: ['see https://c.example/3'] }
  assert.strictEqual(L.trackerLinks(q, 2).length, 2)
  assert.strictEqual(L.trackerLinks(q, 99).length, 3)
  assert.deepStrictEqual(L.trackerLinks(q, 99), L.linksFor(q))
})

console.log(`\n${passed} tests passed`)
