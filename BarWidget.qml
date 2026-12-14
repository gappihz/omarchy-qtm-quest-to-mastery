import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "QuestLogic.js" as Logic

// Quest Tracker — WoW-style quest objective tracker for Omarchy (bar-widget).
//
// MULTI-CHARACTER: any number of "characters" / quest-logs ("alts"), each with
// its OWN name, level, XP, quests, history, and append-only completed log.
// Only ONE is active; the bar shows active `Lv X Name · N Quests`. A
// "Characters" app page creates / renames / switches / deletes characters.
//
// History: journal log capped to last 50 shown; ALL completed quests kept in
// `completed`; `exportReport` writes a JSON report to ~/Downloads with naming
// `quest-tracker-<character>-report-<UTC>.json`.
//
// Theme-adaptive; `Text.PlainText`; no shell on untrusted data; no network;
// prototype-pollution-safe; `JSON.parse`. Per-active-character resetXp/
// clearQuests/startFresh. Persists to XDG state; `format="json"`.
BarWidget {
    id: root
    moduleName: "qtm.quest-to-mastery"

    // ---- i18n ----
    Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

    // ---- theme ----
    // panel font color from the theme; contrast against Commons.Color.popups.background
    readonly property color fg: Commons.Color.popups.text
    readonly property color accentColor: Commons.Color.accent
    // Secondary / subtext font: the theme's ACCENT (the same setting the
    // interactive "Rename" action uses) at 90% opacity (10% transparency).
    // There is no "tertiary" role in Omarchy themes, so this derives one —
    // fully adaptive to whatever theme the user has chosen.
    readonly property color subtextColor: Commons.Util.alpha(root.accentColor, 0.9)
    readonly property color dangerColor: Commons.Color.urgent
    readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family
    readonly property color hoverFill: Commons.Util.alpha(root.fg, 0.08)
    readonly property color highlightColor: Qt.lighter(Commons.Util.alpha(Commons.Color.popups.text, 0.12), 0.10)
    readonly property color highlightBorder: Commons.Util.alpha(root.fg, 0.20)
    // objectives: same accent-derived family as the subtexts, then a touch
    // darker via `objectiveDarken` (no hex values — fully theme-adaptive).
    // 1.00 = subtext color; higher = darker. 1.08 keeps ~4.3:1 on this theme.
    readonly property real objectiveDarken: 1.08
    readonly property color objectiveColor: Qt.darker(root.subtextColor, root.objectiveDarken)

    readonly property int historyCap: 50   // show last 50; full log retained + completed log

    // ================= multi-character state =================
    property var characters: []
    property string activeId: ""

    readonly property int activeIndex: {
        for (var i = 0; i < root.characters.length; i++) if (root.characters[i].id === root.activeId) return i
        return 0
    }
    readonly property var active: root.characters.length > 0 ? root.characters[root.activeIndex] : null
    readonly property string activeName: active ? active.name : ""

    // active-character views (readonly)
    readonly property var quests: active ? (active.quests || []) : []
    readonly property var history: active ? (active.history || []) : []
    readonly property var completed: active ? (active.completed || []) : []
    readonly property int level: active ? active.level : 1
    readonly property int totalXp: active ? active.totalXp : 0
    readonly property int xpIntoLevel: active ? active.xpIntoLevel : 0
    readonly property int xpToNext: active ? active.xpToNext : 100
    readonly property int openQuestCount: quests.length

    readonly property string barText: strings.t("bar.label").arg(level).arg(activeName).arg(openQuestCount)
    readonly property var availableQuests: root.quests.filter(function(q) { return root.canComplete(q) })
    readonly property var upcomingQuests: root.quests.filter(function(q) { return !root.canComplete(q) })
    readonly property var recentHistory: Logic.recentHistory(root.history, root.historyCap)

    // ---- transient UI ----
    property bool loaded: false
    property bool opened: false
    property bool popoutSwitching: false
    property bool popoutSwitchClosing: false
    property string page: "quests"   // quests | journal | history | characters
    property var expanded: ({})
    property bool editing: false

    // ---- floating tracker ----
    property var tracker: ({ position: "right" })
    readonly property string trackerPosition: Logic.normalizeTrackerPosition(tracker ? tracker.position : "right")
    readonly property int trackedCap: Logic.MAX_TRACKED
    readonly property var trackedQuests: active ? Logic.trackedQuests(active.quests || [], active.tracked || []) : []
    readonly property var trackedIds: active ? Logic.sanitizeTracked(active.tracked || []) : []

    // ---- storage ----
    readonly property string homeDir: Quickshell.env("HOME") || ""
    readonly property string stateHome: Quickshell.env("XDG_STATE_HOME") || (homeDir + "/.local/state")
    readonly property string stateDir: stateHome + "/omarchy/quest-tracker"
    readonly property string statePath: stateDir + "/state.json"
    readonly property string downloadsDir: Quickshell.env("XDG_DOWNLOAD_DIR") || (homeDir + "/Downloads")
    property string exportedPath: ""

    // =====================================================================
    // persistence
    // =====================================================================
    function serializeState() {
        return {
            version: Logic.STATE_VERSION,
            activeCharacter: root.activeId,
            tracker: { position: Logic.normalizeTrackerPosition(root.tracker ? root.tracker.position : "right") },
            characters: root.characters.map(function(ch) {
                var c = {}; for (var k in ch) c[k] = ch[k]
                var valid = {}
                var qs = Array.isArray(ch.quests) ? ch.quests : []
                for (var i = 0; i < qs.length; i++) if (qs[i] && qs[i].id) valid[qs[i].id] = true
                var tr = Array.isArray(ch.tracked) ? ch.tracked : []
                c.tracked = Logic.sanitizeTracked(tr.filter(function(id) { return valid[id] }))
                return c
            })
        }
    }
    property string lastLoadedRaw: ""

    function save() {
        var raw = JSON.stringify(serializeState(), null, 2) + "\n"
        root.lastLoadedRaw = raw   // don't treat our own write as an external change
        stateFile.setText(raw)
    }

    function loadState(raw) {
        if (raw === root.lastLoadedRaw) return   // no change since last load
        root.lastLoadedRaw = raw
        var s = null
        try { s = JSON.parse(raw) } catch (e) { s = null }
        var st = Logic.normalizeState(s || {})
        root.characters = st.characters
        root.activeId = st.activeCharacter
        root.tracker = { position: Logic.normalizeTrackerPosition(st.tracker ? st.tracker.position : "right") }
        root.loaded = true
    }

    // ---- mutate active character ----
    function mutateActive(changes) {
        var idx = root.activeIndex
        if (idx < 0 || root.characters.length === 0) return
        var copy = {}
        var cur = root.characters[idx]
        for (var k in cur) copy[k] = cur[k]
        for (var kk in changes) copy[kk] = changes[kk]
        var chars = root.characters.slice()
        chars[idx] = copy
        root.characters = chars
    }

    function pushHistory(entry) { mutateActive({ history: root.history.concat([entry]) }) }

    // =====================================================================
    // quest operations (active character)
    // =====================================================================
    function canComplete(q) { return Logic.canComplete(q, root.level) }
    function indexOfQuest(id) { for (var i = 0; i < root.quests.length; i++) if (root.quests[i].id === id) return i; return -1 }

    function addQuest(q) {
        var nq = Logic.normalizeQuest(q, Logic.makeId)
        if (!nq) return false
        if (indexOfQuest(nq.id) >= 0) nq.id = Logic.makeId()
        mutateActive({ quests: root.quests.concat([nq]) })
        pushHistory(Logic.historyEntry("quest-added", { questId: nq.id, title: nq.title }))
        save(); return true
    }
    function addQuests(list) { var n = 0; for (var i = 0; i < list.length; i++) if (addQuest(list[i])) n++; return n }

    function applyXp(amount) {
        var res = Logic.applyXp({ level: root.level, totalXp: root.totalXp, xpIntoLevel: root.xpIntoLevel, xpToNext: root.xpToNext }, amount, new Date().toISOString())
        mutateActive({ level: res.state.level, totalXp: res.state.totalXp, xpIntoLevel: res.state.xpIntoLevel, xpToNext: res.state.xpToNext })
        // re-fetch history after xp mutation, then append level-ups
        for (var i = 0; i < res.levelUps.length; i++) pushHistory(res.levelUps[i])
    }

    function completeQuest(id) {
        var idx = indexOfQuest(id)
        if (idx < 0) return
        var q = root.quests[idx]
        if (!canComplete(q)) return
        var xp = Logic.xpForQuest(q)
        var remaining = root.quests.slice(); remaining.splice(idx, 1)
        mutateActive({ quests: remaining, tracked: Logic.removeTracked(root.trackedIds, q.id) })
        var compEvent = Logic.historyEntry("quest-completed", { questId: q.id, title: q.title, xp: xp, quest: q })
        // record in history AND append-only completed log
        mutateActive({ completed: root.completed.concat([compEvent]) })
        pushHistory(compEvent)
        applyXp(xp)
        save()
    }

    function cancelQuest(id) {
        var idx = indexOfQuest(id)
        if (idx < 0) return
        var q = root.quests[idx]
        var remaining = root.quests.slice(); remaining.splice(idx, 1)
        mutateActive({ quests: remaining, tracked: Logic.removeTracked(root.trackedIds, q.id) })
        pushHistory(Logic.historyEntry("quest-cancelled", { questId: q.id, title: q.title }))
        save()
    }

    // ---- reset (active character) ----
    function resetXp() {
        var hist = root.history.filter(function(e) { return !(e && e.type === "level-up") }).concat([Logic.historyEntry("xp-reset", {})])
        mutateActive({ level: 1, totalXp: 0, xpIntoLevel: 0, xpToNext: Logic.xpToNextForLevel(1), history: hist })
        save()
    }
    function clearQuests() { mutateActive({ quests: [], tracked: [] }); pushHistory(Logic.historyEntry("quests-cleared", {})); save() }
    function startFresh() {
        // reset quests + history + XP/level; KEEP the append-only `completed` log
        // (all recorded completed quests stay kept + exportable per Part A).
        mutateActive({ quests: [], history: [Logic.historyEntry("xp-reset", {})], level: 1, totalXp: 0, xpIntoLevel: 0, xpToNext: Logic.xpToNextForLevel(1), tracked: [] })
        root.expanded = ({}); save()
    }

    // ---- floating tracker (per active character; up to MAX_TRACKED) ----
    function isTracked(id) { return active ? Logic.isTracked(active.tracked || [], id) : false }
    function canTrackQuest(id) { return active ? Logic.canTrack(active.quests || [], active.tracked || [], id) : false }
    function setTracked(list) { mutateActive({ tracked: Logic.sanitizeTracked(list) }); save() }
    function trackQuest(id) {
        if (!active) return
        var sid = String(id || ""); if (sid === "") return
        if (!Logic.canTrack(active.quests || [], active.tracked || [], sid)) return
        setTracked((active.tracked || []).concat([sid]))
    }
    function untrackQuest(id) { if (!active) return; setTracked(Logic.removeTracked(active.tracked || [], id)) }
    function toggleTrack(id) { isTracked(id) ? untrackQuest(id) : trackQuest(id) }
    function setTrackerPosition(pos) { root.tracker = { position: Logic.normalizeTrackerPosition(pos) }; save() }

    // ---- character management ----
    function switchCharacter(id) { if (root.characters.some(function(c) { return c.id === id })) { root.activeId = id; root.expanded = ({}); root.page = "quests"; save() } }
    function createCharacter(name) {
        var nm = (String(name || "").trim()) || ("Character " + (root.characters.length + 1))
        var ch = Logic.makeCharacter(nm)
        root.characters = root.characters.concat([ch])
        root.activeId = ch.id; root.expanded = ({}); save(); return ch.id
    }
    function renameCharacter(id, name) {
        var nm = String(name || "").trim(); if (nm === "") return
        var idx = -1; for (var i = 0; i < root.characters.length; i++) if (root.characters[i].id === id) { idx = i; break }
        if (idx < 0) return
        var copy = {}; var cur = root.characters[idx]; for (var k in cur) copy[k] = cur[k]; copy.name = nm
        var chars = root.characters.slice(); chars[idx] = copy; root.characters = chars; save()
    }
    function deleteCharacter(id) {
        if (root.characters.length <= 1) return false   // never delete the last character
        var idx = -1; for (var i = 0; i < root.characters.length; i++) if (root.characters[i].id === id) { idx = i; break }
        if (idx < 0) return false
        var chars = root.characters.slice(); chars.splice(idx, 1); root.characters = chars
        if (root.activeId === id) root.activeId = chars[0].id
        save(); return true
    }

    // ---- export report → ~/Downloads ----
    function exportReport() {
        if (!root.active) return ""
        var now = new Date()
        var report = Logic.exportReport(root.active, now)
        var fname = Logic.exportFilename(root.activeName, now)
        var path = root.downloadsDir + "/" + fname
        exportFile.path = path
        exportFile.setText(JSON.stringify(report, null, 2) + "\n")
        root.exportedPath = path
        return path
    }

    // ---- expansion + links ----
    function linksFor(q) { return Logic.linksFor(q) }
    function openLink(url) { var u = String(url || ""); if (/^https?:\/\//i.test(u)) Qt.openUrlExternally(u) }
    function isExpanded(id) { return root.expanded[id] === true }
    function toggleExpanded(id) { var next = {}; for (var k in root.expanded) next[k] = root.expanded[k]; next[id] = !root.isExpanded(id); root.expanded = next }

    // =====================================================================
    // panel lifecycle
    // =====================================================================
    function open() { root.opened = true }
    function close() { root.opened = false; root.editing = false }
    function toggle() { root.opened ? root.close() : root.open() }
    function togglePanel() { root.toggle() }
    function closeForPopoutSwitch() { root.popoutSwitchClosing = true; root.close(); Qt.callLater(function() { root.popoutSwitchClosing = false }) }
    function switchPanel(direction) { if (root.bar && typeof root.bar.switchPanelFrom === "function") return root.bar.switchPanelFrom(root, direction); return false }

    readonly property real openPanelIndicatorWidth: button.implicitWidth
    readonly property real openPanelIndicatorHeight: Style.space(4)
    implicitWidth: button.implicitWidth
    implicitHeight: button.implicitHeight

    Component.onCompleted: mkdirProc.running = true
    Process { id: mkdirProc; command: ["mkdir", "-p", root.stateDir, root.downloadsDir] }

    FileView { id: stateFile; path: root.statePath; watchChanges: true; atomicWrites: true; printErrors: false; onLoaded: root.loadState(text()); onLoadFailed: root.loadState("") }
    FileView { id: importFile; watchChanges: false; printErrors: false; onLoaded: root.onImportFileLoaded(text()); onLoadFailed: root.onImportFileFailed() }
    FileView { id: exportFile; watchChanges: false; atomicWrites: true; printErrors: false }

    // Cross-screen sync: each monitor runs its own widget instance, all sharing
    // state.json. `watchChanges` (inotify on the file) misses atomic writes
    // (rename replaces the inode), so poll as a reliable fallback to pick up
    // changes written by the instance on the other screen.
    Timer {
        id: syncPoll
        interval: 500
        repeat: true
        running: true
        onTriggered: stateFile.reload()
    }

    ShellIpc {
        target: root.moduleName
        function open(): void { root.open() }
        function close(): void { root.close() }
        function show(): void { root.open() }
        function hide(): void { root.close() }
        function toggle(): void { root.toggle() }
        function journal(): void { root.open(); root.page = "journal" }
        function characters(): void { root.open(); root.page = "characters" }
        function resetXp(): void { root.resetXp() }
        function clearQuests(): void { root.clearQuests() }
        function startFresh(): void { root.startFresh() }
        function cancelQuest(id: string): void { root.cancelQuest(id) }
        function exportReport(): string { return root.exportReport() }
        function createCharacter(name: string): string { return root.createCharacter(name) }
        function deleteCharacter(id: string): bool { return root.deleteCharacter(id) }
        function renameCharacter(id: string, name: string): void { root.renameCharacter(id, name) }
        function switchCharacter(id: string): void { root.switchCharacter(id) }
        function trackQuest(id: string): void { root.trackQuest(id) }
        function untrackQuest(id: string): void { root.untrackQuest(id) }
        function toggleTrack(id: string): void { root.toggleTrack(id) }
        function setTrackerPosition(position: string): void { root.setTrackerPosition(position) }
    }

    WidgetButton {
        id: button
        anchors.fill: parent
        bar: root.bar
        text: root.barText
        tooltipText: strings.t("bar.tooltip")
        pressFeedbackButtons: Qt.LeftButton
        onPressed: function(b) { if (b === Qt.LeftButton) root.togglePanel() }

        Rectangle {
            anchors.fill: parent; anchors.topMargin: Style.space(3); anchors.bottomMargin: Style.space(3)
            anchors.leftMargin: Style.space(2); anchors.rightMargin: Style.space(2)
            radius: Style.space(4); color: root.highlightColor; border.color: root.highlightBorder; border.width: 1; z: -1
        }
    }

    // =====================================================================
    // journal form + JSON import
    // =====================================================================
    property string jTitle: ""
    property string jDescription: ""
    property string jXp: ""
    property string jRequireLevel: ""
    property string jsonInput: ""
    property string jsonStatus: ""
    property bool jsonStatusError: false
    property int jsonClearRev: 0
    property string importPath: ""
    property int clearRev: 0

    function clearJournalForm() { jTitle = ""; jDescription = ""; jXp = ""; jRequireLevel = ""; jsonStatus = ""; clearRev++ }
    function submitJournalForm() {
        var title = jTitle.trim()
        if (title === "") { journalError(strings.t("journal.titleRequired")); return }
        var xpNum = jXp.trim() === "" ? null : Number(jXp.trim())
        var reqNum = jRequireLevel.trim() === "" ? 0 : Number(jRequireLevel.trim())
        var q = { title: title, description: jDescription, xp: (xpNum !== null && isFinite(xpNum) && xpNum > 0) ? xpNum : null, requireLevel: (isFinite(reqNum) && reqNum >= 1) ? Math.floor(reqNum) : 0 }
        if (addQuest(q)) { clearJournalForm(); root.page = "quests" }
    }
    function journalError(msg) { root.jsonStatus = msg; root.jsonStatusError = true }

    function addQuestsFromJson() {
        var res = Logic.parseQuestsJson(jsonInput, Logic.makeId)
        if (res.error !== "") { root.jsonStatus = res.error === "too-large" ? strings.t("json.errorTooLarge") : res.error === "empty" ? strings.t("json.errorEmpty") : strings.t("json.errorInvalid"); root.jsonStatusError = true; return }
        var added = addQuests(res.quests)
        if (added > 0) { root.jsonStatus = strings.t("json.added").arg(added); root.jsonStatusError = false; jsonInput = ""; jsonClearRev++ }
        else { root.jsonStatus = strings.t("json.noneAdded"); root.jsonStatusError = true }
    }
    function importFromFile() {
        var p = root.importPath.trim(); if (p === "") { root.jsonStatus = strings.t("json.errorEmpty"); root.jsonStatusError = true; return }
        if (p.charAt(0) === "~") p = root.homeDir + p.slice(1)
        importFile.path = p; importFile.reload()
    }
    function onImportFileLoaded(raw) {
        var res = Logic.parseQuestsJson(raw, Logic.makeId)
        if (res.error !== "") { root.jsonStatus = strings.t("json.errorInvalid"); root.jsonStatusError = true; return }
        var added = addQuests(res.quests)
        if (added > 0) { root.jsonStatus = strings.t("json.added").arg(added); root.jsonStatusError = false } else { root.jsonStatus = strings.t("json.noneAdded"); root.jsonStatusError = true }
    }
    function onImportFileFailed() { root.jsonStatus = strings.t("json.errorInvalid"); root.jsonStatusError = true }

    // character manager fields
    property string newCharacterName: ""
    property var renamingId: null
    property string renameDraft: ""

    // =====================================================================
    // popup
    // =====================================================================
    KeyboardPanel {
        id: panel
        anchorItem: button
        owner: root
        bar: root.bar
        open: root.opened
        popoutSwitching: root.popoutSwitching
        popoutSwitchClosing: root.popoutSwitchClosing
        centerOnBar: false
        contentWidth: panel.fittedContentWidth(Style.space(420))
        contentHeight: Style.space(540)

        content: PanelKeyCatcher {
            id: keyCatcher
            anchors.fill: parent
            blocked: root.editing
            onCloseRequested: root.close()
            onTabRequested: function(direction) { root.switchPanel(direction) }

            Flickable {
                id: flick
                anchors.fill: parent
                contentWidth: width
                contentHeight: contentCol.implicitHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                flickableDirection: Flickable.VerticalFlick

                Column {
                    id: contentCol
                    width: flick.width
                    spacing: Style.space(8)

                    // header
                    RowLayout {
                        width: parent.width; spacing: Style.space(6)
                        Text { textFormat: Text.PlainText; text: root.page === "journal" ? strings.t("journal.title") : root.page === "characters" ? strings.t("characters.title") : root.page === "history" ? strings.t("history.title") : strings.t("quests.title"); color: root.fg; font.family: root.fontFamily; font.pixelSize: Style.font.heading; font.bold: true; Layout.fillWidth: true }
                        Button { text: "✕"; tooltipText: strings.t("quests.close"); foreground: root.fg; accent: root.accentColor; onClicked: root.close() }
                    }

                    // active character + XP
                    Rectangle {
                        width: parent.width; radius: Style.cornerRadius; color: root.highlightColor; border.width: 1; border.color: root.highlightBorder
                        height: xpCol.implicitHeight + Style.space(12)
                        Column { id: xpCol; anchors.left: parent.left; anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; anchors.margins: Style.space(6); spacing: Style.space(4)
                            RowLayout { width: parent.width; spacing: Style.space(8)
                                Text { textFormat: Text.PlainText; text: strings.t("level.label").arg(root.level); color: root.accentColor; font.family: root.fontFamily; font.pixelSize: Style.font.subtitle; font.bold: true }
                                Text { textFormat: Text.PlainText; text: root.activeName; color: root.fg; font.family: root.fontFamily; font.pixelSize: Style.font.body; font.bold: true; Layout.fillWidth: true }
                                Text { textFormat: Text.PlainText; text: strings.t("xp.label").arg(root.xpIntoLevel).arg(root.xpToNext); color: root.subtextColor; font.family: root.fontFamily; font.pixelSize: Style.font.caption }
                            }
                            Rectangle { width: parent.width; height: Style.space(4); radius: height / 2; color: Commons.Util.alpha(root.fg, 0.15)
                                Rectangle { height: parent.height; radius: parent.radius; color: root.accentColor; width: parent.width * (root.xpToNext > 0 ? Math.max(0, Math.min(1, root.xpIntoLevel / root.xpToNext)) : 0); Behavior on width { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } } }
                            }
                        }
                    }

                    // tabs
                    RowLayout { width: parent.width; spacing: Style.space(6)
                        Button { text: strings.t("quests.title"); selected: root.page === "quests"; foreground: root.fg; accent: root.accentColor; Layout.fillWidth: true; onClicked: root.page = "quests" }
                        Button { text: strings.t("journal.title"); selected: root.page === "journal"; foreground: root.fg; accent: root.accentColor; Layout.fillWidth: true; onClicked: root.page = "journal" }
                        Button { text: strings.t("history.title"); selected: root.page === "history"; foreground: root.fg; accent: root.accentColor; Layout.fillWidth: true; onClicked: root.page = "history" }
                        Button { text: strings.t("characters.title"); selected: root.page === "characters"; foreground: root.fg; accent: root.accentColor; Layout.fillWidth: true; onClicked: root.page = "characters" }
                    }

                    // ================= QUESTS =================
                    Column { visible: root.page === "quests"; width: parent.width; spacing: Style.space(8)
                        RowLayout { width: parent.width; spacing: Style.space(6)
                            Text { textFormat: Text.PlainText; text: strings.t("quests.remaining").arg(root.openQuestCount); color: root.subtextColor; font.family: root.fontFamily; font.pixelSize: Style.font.caption; Layout.fillWidth: true }
                            Dropdown {
                                Layout.preferredWidth: Style.space(150)
                                rowHeight: Style.space(22)
                                popupRowHeight: Style.space(24)
                                label: strings.t("tracker.position")
                                value: root.trackerPosition
                                showLabel: false
                                foreground: root.fg; accent: root.accentColor; fontFamily: root.fontFamily
                                options: [
                                    { value: "right", label: strings.t("tracker.pos.right") },
                                    { value: "top-left", label: strings.t("tracker.pos.top-left") },
                                    { value: "top-right", label: strings.t("tracker.pos.top-right") },
                                    { value: "bottom-left", label: strings.t("tracker.pos.bottom-left") },
                                    { value: "bottom-right", label: strings.t("tracker.pos.bottom-right") }
                                ]
                                onChanged: function(v) { root.setTrackerPosition(v) }
                            }
                        }
                        Text { visible: root.openQuestCount === 0; width: parent.width; wrapMode: Text.WordWrap; textFormat: Text.PlainText; text: strings.t("quests.empty"); color: root.subtextColor; font.family: root.fontFamily; font.pixelSize: Style.font.body }
                        Repeater { model: root.availableQuests; delegate: questDelegate }
                        Text { visible: root.availableQuests.length === 0 && root.upcomingQuests.length > 0; width: parent.width; wrapMode: Text.WordWrap; textFormat: Text.PlainText; text: strings.t("quests.noneAvailable"); color: root.subtextColor; font.family: root.fontFamily; font.pixelSize: Style.font.caption }
                        Column { visible: root.upcomingQuests.length > 0; width: parent.width; spacing: Style.space(6); topPadding: Style.space(6)
                            Text { textFormat: Text.PlainText; text: strings.t("quests.upcoming"); color: root.subtextColor; font.family: root.fontFamily; font.pixelSize: Style.font.subtitle; font.bold: true }
                            Text { width: parent.width; wrapMode: Text.WordWrap; textFormat: Text.PlainText; text: strings.t("quests.upcomingHint"); color: root.subtextColor; font.family: root.fontFamily; font.pixelSize: Style.font.caption }
                            Repeater { model: root.upcomingQuests; delegate: upcomingDelegate }
                        }
                        Button { text: strings.t("quests.add"); foreground: root.fg; accent: root.accentColor; onClicked: root.page = "journal" }
                    }

                    // ================= JOURNAL =================
                    Column { visible: root.page === "journal"; width: parent.width; spacing: Style.space(8)
                        Text { textFormat: Text.PlainText; text: strings.t("journal.subtitle"); color: root.subtextColor; font.family: root.fontFamily; font.pixelSize: Style.font.caption }
                        Text { textFormat: Text.PlainText; text: strings.t("field.title"); color: root.fg; font.family: root.fontFamily; font.pixelSize: Style.font.caption }
                        TextField { id: jTitleField; width: parent.width; placeholderText: strings.t("field.titlePlaceholder"); property int clearRev: root.clearRev; onClearRevChanged: text = ""; onTextChanged: root.jTitle = text; onActiveFocusChanged: root.editing = activeFocus }
                        Text { textFormat: Text.PlainText; text: strings.t("field.description"); color: root.fg; font.family: root.fontFamily; font.pixelSize: Style.font.caption }
                        Rectangle { width: parent.width; height: Style.space(90); radius: Style.cornerRadius; color: Commons.Util.alpha(root.fg, 0.06); border.width: 1; border.color: Commons.Util.alpha(root.fg, 0.2)
                            Controls.TextArea { id: jDescField; anchors.fill: parent; anchors.margins: Style.space(4); textFormat: Text.PlainText; wrapMode: TextEdit.Wrap; selectByMouse: true; placeholderText: strings.t("field.descriptionPlaceholder"); color: root.fg; font.family: root.fontFamily; font.pixelSize: Style.font.body; property int clearRev: root.clearRev; onClearRevChanged: text = ""; onTextChanged: root.jDescription = text; onActiveFocusChanged: root.editing = activeFocus; background: Item {} }
                        }
                        RowLayout { width: parent.width; spacing: Style.space(6)
                            Text { textFormat: Text.PlainText; text: strings.t("field.xp"); color: root.fg; font.family: root.fontFamily; font.pixelSize: Style.font.caption; Layout.fillWidth: true }
                            TextField { id: jXpField; Layout.preferredWidth: Style.space(80); placeholderText: strings.t("field.xpAuto"); inputMethodHints: Qt.ImhDigitsOnly; property int clearRev: root.clearRev; onClearRevChanged: text = ""; onTextChanged: root.jXp = text; onActiveFocusChanged: root.editing = activeFocus }
                        }
                        Text { textFormat: Text.PlainText; text: strings.t("field.xpHint"); color: root.subtextColor; font.family: root.fontFamily; font.pixelSize: Style.font.caption; width: parent.width; wrapMode: Text.WordWrap }
                        RowLayout { width: parent.width; spacing: Style.space(6)
                            Text { textFormat: Text.PlainText; text: strings.t("field.requireLevel"); color: root.fg; font.family: root.fontFamily; font.pixelSize: Style.font.caption; Layout.fillWidth: true }
                            TextField { id: jRequireLevelField; Layout.preferredWidth: Style.space(80); placeholderText: strings.t("field.requireLevelNone"); inputMethodHints: Qt.ImhDigitsOnly; property int clearRev: root.clearRev; onClearRevChanged: text = ""; onTextChanged: root.jRequireLevel = text; onActiveFocusChanged: root.editing = activeFocus }
                        }
                        Text { textFormat: Text.PlainText; text: strings.t("field.requireLevelHint"); color: root.subtextColor; font.family: root.fontFamily; font.pixelSize: Style.font.caption; width: parent.width; wrapMode: Text.WordWrap }
                        RowLayout { width: parent.width; spacing: Style.space(6)
                            Button { text: strings.t("journal.add"); accent: root.accentColor; foreground: root.fg; Layout.fillWidth: true; onClicked: root.submitJournalForm() }
                            Button { text: strings.t("journal.clear"); foreground: root.fg; accent: root.accentColor; onClicked: root.clearJournalForm() }
                        }
                        Text { width: parent.width; textFormat: Text.PlainText; text: strings.t("json.title"); color: root.fg; font.family: root.fontFamily; font.pixelSize: Style.font.subtitle; font.bold: true; topPadding: Style.space(4) }
                        Rectangle { width: parent.width; height: Style.space(110); radius: Style.cornerRadius; color: Commons.Util.alpha(root.fg, 0.06); border.width: 1; border.color: Commons.Util.alpha(root.fg, 0.2)
                            Controls.TextArea { id: jsonField; anchors.fill: parent; anchors.margins: Style.space(4); textFormat: Text.PlainText; wrapMode: TextEdit.NoWrap; selectByMouse: true; placeholderText: strings.t("json.placeholder"); color: root.fg; font.family: root.fontFamily; font.pixelSize: Style.font.caption; property int jsonClearRev: root.jsonClearRev; onJsonClearRevChanged: text = ""; onTextChanged: root.jsonInput = text; onActiveFocusChanged: root.editing = activeFocus; background: Item {} }
                        }
                        Text { textFormat: Text.PlainText; text: strings.t("json.requireLevelHint"); color: root.subtextColor; font.family: root.fontFamily; font.pixelSize: Style.font.caption; width: parent.width; wrapMode: Text.WordWrap }
                        Button { text: strings.t("json.addFromJson"); accent: root.accentColor; foreground: root.fg; onClicked: root.addQuestsFromJson() }
                        RowLayout { width: parent.width; spacing: Style.space(6)
                            TextField { id: importPathField; Layout.fillWidth: true; placeholderText: strings.t("json.importPathPlaceholder"); onTextChanged: root.importPath = text; onActiveFocusChanged: root.editing = activeFocus }
                            Button { text: strings.t("json.importFile"); foreground: root.fg; accent: root.accentColor; onClicked: root.importFromFile() }
                        }
                        Text { visible: root.jsonStatus !== ""; width: parent.width; wrapMode: Text.WordWrap; textFormat: Text.PlainText; text: root.jsonStatus; color: root.jsonStatusError ? root.dangerColor : root.accentColor; font.family: root.fontFamily; font.pixelSize: Style.font.caption }
                    }

                    // ================= HISTORY (last 50; all completed kept + exportable) =================
                    Column { visible: root.page === "history"; width: parent.width; spacing: Style.space(6)
                        RowLayout { width: parent.width; spacing: Style.space(6)
                            Text { textFormat: Text.PlainText; text: strings.t("history.showing").arg(root.recentHistory.length).arg(root.history.length); color: root.subtextColor; font.family: root.fontFamily; font.pixelSize: Style.font.caption; Layout.fillWidth: true }
                            Button { text: strings.t("history.export"); accent: root.accentColor; foreground: root.fg; onClicked: root.exportReport() }
                        }
                        Text { textFormat: Text.PlainText; text: strings.t("history.exportHint").arg(root.downloadsDir); color: root.subtextColor; font.family: root.fontFamily; font.pixelSize: Style.font.caption; width: parent.width; wrapMode: Text.WordWrap }
                        Text { visible: root.exportedPath !== ""; width: parent.width; wrapMode: Text.WordWrap; textFormat: Text.PlainText; text: strings.t("history.exported").arg(root.exportedPath); color: root.accentColor; font.family: root.fontFamily; font.pixelSize: Style.font.caption }
                        Text { textFormat: Text.PlainText; text: strings.t("history.completedCount").arg(root.completed.length); color: root.accentColor; font.family: root.fontFamily; font.pixelSize: Style.font.caption }
                        Text { visible: root.recentHistory.length === 0; width: parent.width; wrapMode: Text.WordWrap; textFormat: Text.PlainText; text: strings.t("history.empty"); color: root.subtextColor; font.family: root.fontFamily; font.pixelSize: Style.font.body }
                        Repeater { model: root.recentHistory; delegate: historyDelegate }
                    }

                    // ================= CHARACTERS =================
                    Column { visible: root.page === "characters"; width: parent.width; spacing: Style.space(8)
                        Text { textFormat: Text.PlainText; text: strings.t("characters.subtitle"); color: root.subtextColor; font.family: root.fontFamily; font.pixelSize: Style.font.caption; width: parent.width; wrapMode: Text.WordWrap }
                        Repeater { model: root.characters; delegate: characterDelegate }
                        // create new character / quest log
                        RowLayout { width: parent.width; spacing: Style.space(6)
                            TextField { id: newCharField; Layout.fillWidth: true; placeholderText: strings.t("characters.newPlaceholder"); property int clearRev: root.clearRev; onTextChanged: root.newCharacterName = text; onActiveFocusChanged: root.editing = activeFocus
                                Keys.onReturnPressed: { root.createCharacter(root.newCharacterName); text = "" }
                            }
                            Button { text: strings.t("characters.create"); accent: root.accentColor; foreground: root.fg; onClicked: { root.createCharacter(root.newCharacterName); newCharField.text = "" } }
                        }
                    }
                }
            }
        }
    }

    // =====================================================================
    // history label
    // =====================================================================
    function historyLabel(e) {
        if (!e) return ""
        if (e.type === "level-up") return strings.t("history.levelUp").arg(e.level)
        if (e.type === "quest-completed") return strings.t("history.questCompleted") + ": " + (e.title || "")
        if (e.type === "quest-added") return strings.t("history.questAdded") + ": " + (e.title || "")
        if (e.type === "quest-cancelled" || e.type === "quest-abandoned") return strings.t("history.questCancelled") + ": " + (e.title || "")
        if (e.type === "xp-reset") return strings.t("history.xpReset")
        if (e.type === "quests-cleared") return strings.t("history.questsCleared")
        return String(e.type)
    }
    function formatWhen(iso) { if (!iso) return ""; var d = new Date(iso); if (isNaN(d.getTime())) return ""; return d.toLocaleString(Qt.locale(Commons.I18n.formatLocale)) }

    // =====================================================================
    // delegates
    // =====================================================================
    Component {
        id: questDelegate
        Rectangle {
            id: questCard
            required property var modelData
            property var quest: modelData
            property bool expanded: root.isExpanded(quest.id)
            width: parent ? parent.width : 0
            radius: Style.cornerRadius; color: root.highlightColor; border.width: 1; border.color: Commons.Util.alpha(root.fg, 0.12)
            height: questCol.implicitHeight + Style.space(12)
            Column { id: questCol; anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top; anchors.margins: Style.space(6); spacing: Style.space(4)
                RowLayout { width: parent.width; spacing: Style.space(6)
                    Rectangle { Layout.preferredWidth: Style.space(16); Layout.preferredHeight: Style.space(16); Layout.alignment: Qt.AlignVCenter; radius: Style.space(3); color: "transparent"; border.width: 1; border.color: root.accentColor; opacity: root.canComplete(questCard.quest) ? 1.0 : 0.4
                        MouseArea { anchors.fill: parent; cursorShape: root.canComplete(questCard.quest) ? Qt.PointingHandCursor : Qt.ArrowCursor; hoverEnabled: true; enabled: root.canComplete(questCard.quest); onClicked: root.completeQuest(questCard.quest.id) }
                    }
                    Column { Layout.fillWidth: true; spacing: Style.space(2)
                        Text { width: parent.width; wrapMode: Text.WordWrap; textFormat: Text.PlainText; text: questCard.expanded ? questCard.quest.title : Logic.truncate(questCard.quest.title, 30); color: root.fg; font.family: root.fontFamily; font.pixelSize: Style.font.body; font.bold: true; MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.toggleExpanded(questCard.quest.id) } }
                        Text { visible: !questCard.expanded && Logic.truncate(questCard.quest.title, 30) !== questCard.quest.title; textFormat: Text.PlainText; text: strings.t("quests.expand"); color: root.accentColor; font.family: root.fontFamily; font.pixelSize: Style.font.caption; MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.toggleExpanded(questCard.quest.id) } }
                    }
                    Text { Layout.alignment: Qt.AlignTop; textFormat: Text.PlainText; text: "+" + Logic.xpForQuest(questCard.quest) + " XP"; color: root.accentColor; font.family: root.fontFamily; font.pixelSize: Style.font.caption }
                    Button {
                        Layout.alignment: Qt.AlignTop
                        enabled: root.isTracked(questCard.quest.id) || root.canTrackQuest(questCard.quest.id)
                        selected: root.isTracked(questCard.quest.id)
                        text: root.isTracked(questCard.quest.id) ? strings.t("tracker.untrack") : strings.t("tracker.track")
                        tooltipText: root.isTracked(questCard.quest.id) ? strings.t("tracker.untrackQuest") : (root.canTrackQuest(questCard.quest.id) ? strings.t("tracker.trackQuest") : strings.t("tracker.full"))
                        foreground: root.fg; accent: root.accentColor; fontSize: Style.font.caption
                        onClicked: root.toggleTrack(questCard.quest.id)
                    }
                    Text { Layout.alignment: Qt.AlignTop; textFormat: Text.PlainText; text: "✕"; color: root.subtextColor; font.family: root.fontFamily; font.pixelSize: Style.font.caption; MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.cancelQuest(questCard.quest.id) } }
                }
                Column { visible: questCard.expanded; width: parent.width; spacing: Style.space(2); leftPadding: Style.space(22)
                    Text { visible: questCard.quest.description !== ""; width: parent.width - Style.space(22); wrapMode: Text.WordWrap; textFormat: Text.PlainText; text: questCard.quest.description; color: root.fg; font.family: root.fontFamily; font.pixelSize: Style.font.bodySmall }
                    Repeater { model: questCard.quest.objectives || []; delegate: Text { required property var modelData; width: questCard.width - Style.space(34); wrapMode: Text.WordWrap; textFormat: Text.PlainText; text: "• " + modelData; color: root.objectiveColor; font.family: root.fontFamily; font.pixelSize: Style.font.bodySmall } }
                    Column { width: parent.width - Style.space(22); spacing: Style.space(1); visible: root.linksFor(questCard.quest).length > 0
                        Text { textFormat: Text.PlainText; text: strings.t("quests.links"); color: root.subtextColor; font.family: root.fontFamily; font.pixelSize: Style.font.caption }
                        Repeater { model: root.linksFor(questCard.quest); delegate: Text { required property var modelData; width: questCard.width - Style.space(34); wrapMode: Text.WordWrap; textFormat: Text.PlainText; text: modelData; color: root.accentColor; font.family: root.fontFamily; font.pixelSize: Style.font.bodySmall; MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.openLink(modelData) } } }
                    }
                }
                Text { visible: Logic.requiredLevel(questCard.quest) > 0 && !root.canComplete(questCard.quest); width: parent.width; wrapMode: Text.WordWrap; textFormat: Text.PlainText; text: strings.t("quests.requiresLevel").arg(Logic.requiredLevel(questCard.quest)); color: root.dangerColor; font.family: root.fontFamily; font.pixelSize: Style.font.caption }
                Button { visible: questCard.expanded; enabled: root.canComplete(questCard.quest); text: strings.t("quests.complete"); accent: root.accentColor; foreground: root.fg; onClicked: root.completeQuest(questCard.quest.id) }
            }
        }
    }

    Component {
        id: upcomingDelegate
        Rectangle {
            id: upCard
            required property var modelData
            property var quest: modelData
            property bool expanded: root.isExpanded(quest.id)
            width: parent ? parent.width : 0; radius: Style.cornerRadius; color: root.highlightColor; border.width: 1; border.color: Commons.Util.alpha(root.fg, 0.12); opacity: 0.55; height: upCol.implicitHeight + Style.space(12)
            Column { id: upCol; anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top; anchors.margins: Style.space(6); spacing: Style.space(4)
                RowLayout { width: parent.width; spacing: Style.space(6)
                    Rectangle { Layout.preferredWidth: Style.space(16); Layout.preferredHeight: Style.space(16); Layout.alignment: Qt.AlignVCenter; radius: Style.space(3); color: "transparent"; border.width: 1; border.color: root.subtextColor }
                    Column { Layout.fillWidth: true; spacing: Style.space(2)
                        Text { width: parent.width; wrapMode: Text.WordWrap; textFormat: Text.PlainText; text: upCard.expanded ? upCard.quest.title : Logic.truncate(upCard.quest.title, 30); color: root.fg; font.family: root.fontFamily; font.pixelSize: Style.font.body; font.bold: true; MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.toggleExpanded(upCard.quest.id) } }
                        Text { visible: !upCard.expanded && Logic.truncate(upCard.quest.title, 30) !== upCard.quest.title; textFormat: Text.PlainText; text: strings.t("quests.expand"); color: root.accentColor; font.family: root.fontFamily; font.pixelSize: Style.font.caption; MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.toggleExpanded(upCard.quest.id) } }
                    }
                    Text { Layout.alignment: Qt.AlignTop; textFormat: Text.PlainText; text: "+" + Logic.xpForQuest(upCard.quest) + " XP"; color: root.accentColor; font.family: root.fontFamily; font.pixelSize: Style.font.caption }
                    Button {
                        Layout.alignment: Qt.AlignTop
                        enabled: root.isTracked(upCard.quest.id) || root.canTrackQuest(upCard.quest.id)
                        selected: root.isTracked(upCard.quest.id)
                        text: root.isTracked(upCard.quest.id) ? strings.t("tracker.untrack") : strings.t("tracker.track")
                        tooltipText: root.isTracked(upCard.quest.id) ? strings.t("tracker.untrackQuest") : (root.canTrackQuest(upCard.quest.id) ? strings.t("tracker.trackQuest") : strings.t("tracker.full"))
                        foreground: root.fg; accent: root.accentColor; fontSize: Style.font.caption
                        onClicked: root.toggleTrack(upCard.quest.id)
                    }
                    Text { Layout.alignment: Qt.AlignTop; textFormat: Text.PlainText; text: "✕"; color: root.subtextColor; font.family: root.fontFamily; font.pixelSize: Style.font.caption; MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.cancelQuest(upCard.quest.id) } }
                }
                Text { width: parent.width; textFormat: Text.PlainText; text: strings.t("quests.requiresLevel").arg(Logic.requiredLevel(upCard.quest)); color: root.dangerColor; font.family: root.fontFamily; font.pixelSize: Style.font.caption }
                Column { visible: upCard.expanded; width: parent.width; spacing: Style.space(2); leftPadding: Style.space(22)
                    Text { visible: upCard.quest.description !== ""; width: parent.width - Style.space(22); wrapMode: Text.WordWrap; textFormat: Text.PlainText; text: upCard.quest.description; color: root.fg; font.family: root.fontFamily; font.pixelSize: Style.font.bodySmall }
                    Repeater { model: upCard.quest.objectives || []; delegate: Text { required property var modelData; width: upCard.width - Style.space(34); wrapMode: Text.WordWrap; textFormat: Text.PlainText; text: "• " + modelData; color: root.objectiveColor; font.family: root.fontFamily; font.pixelSize: Style.font.bodySmall } }
                }
            }
        }
    }

    Component {
        id: historyDelegate
        Rectangle {
            required property var modelData
            width: parent ? parent.width : 0; height: histCol.implicitHeight + Style.space(8); radius: Style.cornerRadius; color: Commons.Util.alpha(root.fg, 0.04)
            Column { id: histCol; anchors.left: parent.left; anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; anchors.margins: Style.space(4); spacing: Style.space(1)
                RowLayout { width: parent.width; spacing: Style.space(6)
                    Text { Layout.fillWidth: true; textFormat: Text.PlainText; text: root.historyLabel(modelData); color: modelData.type === "level-up" ? root.accentColor : root.fg; font.family: root.fontFamily; font.pixelSize: Style.font.bodySmall; font.bold: modelData.type === "level-up"; wrapMode: Text.WordWrap }
                    Text { visible: modelData.xp !== undefined; textFormat: Text.PlainText; text: strings.t("history.xp").arg(modelData.xp); color: root.accentColor; font.family: root.fontFamily; font.pixelSize: Style.font.caption }
                }
                Text { visible: modelData.at !== undefined; textFormat: Text.PlainText; text: root.formatWhen(modelData.at); color: root.subtextColor; font.family: root.fontFamily; font.pixelSize: Style.font.caption }
            }
        }
    }

    Component {
        id: characterDelegate
        Rectangle {
            required property var modelData
            width: parent ? parent.width : 0
            property var ch: modelData
            property bool activeChar: ch.id === root.activeId
            property bool renaming: root.renamingId === ch.id
            height: charCol.implicitHeight + Style.space(10); radius: Style.cornerRadius
            color: activeChar ? root.highlightColor : Commons.Util.alpha(root.fg, 0.04)
            border.width: 1; border.color: activeChar ? root.accentColor : Commons.Util.alpha(root.fg, 0.12)
            Column { id: charCol; anchors.left: parent.left; anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; anchors.margins: Style.space(5); spacing: Style.space(3)
                RowLayout { width: parent.width; spacing: Style.space(6)
                    // switch
                    Text { textFormat: Text.PlainText; text: activeChar ? "●" : "○"; color: root.accentColor; font.family: root.fontFamily; font.pixelSize: Style.font.body; MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.switchCharacter(ch.id) } }
                    Column { Layout.fillWidth: true; spacing: Style.space(1)
                        Text { textFormat: Text.PlainText; text: ch.name; color: root.fg; font.family: root.fontFamily; font.pixelSize: Style.font.body; font.bold: true; wrapMode: Text.WordWrap; width: parent.width; MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.switchCharacter(ch.id) } }
                        Text { textFormat: Text.PlainText; text: strings.t("level.label").arg(ch.level) + "  ·  " + strings.t("bar.questsShort").arg(ch.quests.length) + "  ·  " + strings.t("characters.completedShort").arg((ch.completed || []).length); color: root.subtextColor; font.family: root.fontFamily; font.pixelSize: Style.font.caption }
                    }
                    // rename
                    Text { textFormat: Text.PlainText; text: strings.t("characters.rename"); color: root.accentColor; font.family: root.fontFamily; font.pixelSize: Style.font.caption; MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { root.renamingId = ch.id; root.renameDraft = ch.name } } }
                    // delete (not last)
                    Text { visible: root.characters.length > 1; textFormat: Text.PlainText; text: "✕"; color: root.dangerColor; font.family: root.fontFamily; font.pixelSize: Style.font.caption; MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.deleteCharacter(ch.id) } }
                }
                // inline rename
                RowLayout { visible: renaming; width: parent.width; spacing: Style.space(6)
                    TextField { Layout.fillWidth: true; text: root.renameDraft; onTextChanged: root.renameDraft = text; onActiveFocusChanged: root.editing = activeFocus; Keys.onReturnPressed: { root.renameCharacter(ch.id, root.renameDraft); root.renamingId = null } }
                    Button { text: strings.t("characters.save"); accent: root.accentColor; foreground: root.fg; onClicked: { root.renameCharacter(ch.id, root.renameDraft); root.renamingId = null } }
                    Button { text: strings.t("characters.cancel"); foreground: root.fg; accent: root.accentColor; onClicked: root.renamingId = null }
                }
            }
        }
    }

    // =====================================================================
    // floating tracker overlay (per-screen; shown only on focused monitor)
    // =====================================================================
    // One instance per monitor; exactly one is visible because it is `shown`
    // only when THIS screen is the focused one. Unmapped under real fullscreen.
    readonly property var barWindow: root.QsWindow.window
    readonly property var barScreen: barWindow ? barWindow.screen : null
    readonly property string barScreenName: barScreen ? String(barScreen.name || "") : ""
    readonly property string focusedScreenName: {
        root.hyprRevision
        var m = Hyprland.focusedMonitor
        return m ? String(m.name || "") : ""
    }
    readonly property string firstScreenName: Quickshell.screens.length > 0 ? String(Quickshell.screens[0].name || "") : ""
    readonly property bool isFocusedScreen: focusedScreenName !== "" ? (focusedScreenName === barScreenName) : (barScreenName === firstScreenName)

    // fullscreen detection on THIS screen; real fullscreen only (bit 2, not maximized 1)
    property int hyprRevision: 0
    readonly property bool underFullscreen: {
        root.hyprRevision
        var screen = root.barScreen
        if (!screen) return false
        var monitor = Hyprland.monitorFor(screen)
        var workspace = monitor ? monitor.activeWorkspace : null
        if (!workspace) return false
        if (!workspace.hasFullscreen) return false
        // confirm a real fullscreen toplevel (fullscreen & 2) on this workspace
        var lists = []
        var global = Hyprland.toplevels ? Hyprland.toplevels.values : []
        lists.push(global)
        var wsTop = workspace.toplevels ? workspace.toplevels.values : []
        lists.push(wsTop)
        for (var l = 0; l < lists.length; l++) {
            var list = lists[l]
            for (var i = 0; i < list.length; i++) {
                var t = list[i]; if (!t) continue
                var wsId = t.workspace ? t.workspace.id : null
                if (wsId !== null && workspace.id !== undefined && wsId !== workspace.id) continue
                var ipc = t.lastIpcObject || {}
                if ((Number(ipc.fullscreen) & 2) !== 0) return true
            }
        }
        return false
    }

    // Hyprland's window list doesn't follow fullscreen on its own; refresh on
    // fullscreen + focus + workspace events, then re-evaluate.
    Connections {
        target: Hyprland
        function onRawEvent(event) {
            var name = event ? String(event.name) : ""
            switch (name) {
            case "fullscreen": case "openwindow": case "closewindow": case "movewindowv2":
            case "activewindowv2": case "workspacev2": case "focusedmon": case "focusedmonv2":
            case "changefloatingmode":
                Hyprland.refreshToplevels(); root.hyprRevision++
                break
            }
        }
    }

    TrackerOverlay {
        id: trackerOverlay
        shown: root.loaded && root.trackedQuests.length > 0 && root.isFocusedScreen && !root.underFullscreen
        screen: root.barScreen
        quests: root.trackedQuests
        title: strings.t("tracker.title")
        position: root.trackerPosition
        barSize: root.bar ? root.bar.barSize : 0
        barPosition: root.bar ? root.bar.position : "top"
        strings: strings
        onUntrack: function(id) { root.untrackQuest(id) }
        onOpenLink: function(url) { root.openLink(url) }
    }
}

