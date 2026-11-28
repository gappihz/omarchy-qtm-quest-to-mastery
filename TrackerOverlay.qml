import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import "QuestLogic.js" as Logic

// Floating WoW-style quest tracker overlay.
//
// A per-screen layer-shell PanelWindow. The host BarWidget creates one per
// monitor; only the instance on the FOCUSED monitor is `shown`, so there is
// exactly one visible card. `visible:false` UNMAPS the surface (not opacity
// 0), and the host drops `shown` under real fullscreen (Hyprland fullscreen
// bit 2, not maximized).
//
// Contents: a small "Quest tracker:" header + separator, then up to
// Logic.MAX_TRACKED tracked quests. Collapsed = title truncated to
// Logic.TRACKER_TITLE_LIMIT chars + "...". Click a title to expand JUST that
// quest's full objectives + "Tips Link:" (one at a time). Untrack via the
// card's control. Capped height scrolls.
//
// Bottom-anchored positions grow UPWARD; top-anchored grow down; `right`
// (center) grows symmetrically. Theme-adaptive only (no hex); `Text.PlainText`.
PanelWindow {
    id: win

    // ---- inputs ----
    property bool shown: false
    property var quests: []                 // tracked quest objects, tracked order
    property string title: "Quest tracker:" // small header
    property string position: "right"       // right | top-left | top-right | bottom-left | bottom-right
    property int barSize: 0                 // bar thickness on `barPosition`
    property string barPosition: "top"      // top | bottom | left | right
    property var strings: null              // i18n

    // ---- outputs ----
    signal untrack(string questId)
    signal openLink(string url)

    // ---- layout knobs ----
    readonly property int gap: Style.space(8)
    readonly property int edgeGap: Style.gapsOut + 2
    readonly property int padding: Style.space(10)
    readonly property int spacing: Style.space(4)
    readonly property real trackerWidth: Style.space(300)
    readonly property real maxHeight: (screen ? screen.height : 800) * 0.6

    // ---- theme (adaptive; no hardcoded colors) ----
    readonly property color fg: Commons.Color.foreground
    readonly property color accentColor: Commons.Color.accent
    readonly property color subtextColor: Commons.Util.alpha(accentColor, 0.9)
    readonly property real objectiveDarken: 1.08
    readonly property color objectiveColor: Qt.darker(subtextColor, objectiveDarken)
    readonly property color surfaceColor: Commons.Color.popups.background
    readonly property color borderColor: Commons.Color.popups.border
    readonly property string fontFamily: Style.font.family

    // opaque vs translucent: automatic. Translucent at rest, fully opaque on
    // hover. No persisted setting; still theme-adaptive.
    property bool hovered: false
    readonly property real idleOpacity: 0.4
    readonly property real cardOpacity: hovered ? 1.0 : idleOpacity

    // ---- expansion (accordion: at most one expanded) ----
    property string expandedId: ""
    function isExpanded(id) { return expandedId === String(id || "") }
    function toggleExpanded(id) { expandedId = isExpanded(id) ? "" : String(id || "") }

    // ---- layer shell ----
    visible: shown
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "qtm-quest-to-mastery"
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    focusable: false

    // ---- size ----
    implicitWidth: trackerWidth
    implicitHeight: {
        var h = contentCol.implicitHeight + padding * 2
        var minH = Style.space(48)
        if (h < minH) h = minH
        if (h > maxHeight) h = maxHeight
        return Math.round(h)
    }

    // ---- anchoring + margins ----
    readonly property int barInset: barSize + gap
    readonly property int mLeft:   (barPosition === "left"   ? barInset : edgeGap)
    readonly property int mRight:  (barPosition === "right"  ? barInset : edgeGap)
    readonly property int mTop:    (barPosition === "top"    ? barInset : edgeGap)
    readonly property int mBottom: (barPosition === "bottom" ? barInset : edgeGap)

    readonly property bool posRight: position === "right"
    readonly property bool posTopLeft: position === "top-left"
    readonly property bool posTopRight: position === "top-right"
    readonly property bool posBottomLeft: position === "bottom-left"
    readonly property bool posBottomRight: position === "bottom-right"

    anchors {
        right: posRight || posTopRight || posBottomRight
        left: posTopLeft || posBottomLeft
        top: posRight || posTopLeft || posTopRight
        bottom: posBottomLeft || posBottomRight
    }

    margins.left: anchors.left ? mLeft : 0
    margins.right: anchors.right ? mRight : 0
    margins.top: anchors.top ? mTop : 0
    margins.bottom: anchors.bottom ? mBottom : 0

    // ---- card ----
    Rectangle {
        id: card
        anchors.fill: parent
        radius: Style.cornerRadius
        color: win.surfaceColor
        opacity: win.cardOpacity
        border.width: win.hovered ? 1 : 0
        border.color: win.borderColor
        clip: true

        HoverHandler { onHoveredChanged: win.hovered = hovered }

        Flickable {
            id: flick
            anchors.fill: parent
            anchors.margins: win.padding
            clip: true
            contentWidth: width
            contentHeight: contentCol.implicitHeight
            boundsBehavior: Flickable.StopAtBounds
            flickableDirection: Flickable.VerticalFlick

            Column {
                id: contentCol
                width: flick.width
                spacing: win.spacing

                // ---- header ----
                Column {
                    width: parent.width
                    spacing: Style.space(2)
                    Text {
                        width: parent.width
                        textFormat: Text.PlainText
                        text: win.title
                        color: win.accentColor
                        font.family: win.fontFamily
                        font.pixelSize: Style.font.bodySmall
                        font.bold: true
                    }
                    Rectangle {
                        width: parent.width
                        height: 1
                        color: Commons.Util.alpha(win.accentColor, 0.6)
                    }
                }

                // ---- tracked quests ----
                Repeater {
                    model: win.quests
                    delegate: trackedDelegate
                }

                // empty hint
                Text {
                    visible: win.quests.length === 0
                    width: parent.width
                    wrapMode: Text.WordWrap
                    textFormat: Text.PlainText
                    text: win.strings ? win.strings.t("tracker.empty") : ""
                    color: win.subtextColor
                    font.family: win.fontFamily
                    font.pixelSize: Style.font.caption
                }
            }
        }
    }

    // ---- per-quest delegate ----
    Component {
        id: trackedDelegate
        Rectangle {
            id: qCard
            required property var modelData
            property var quest: modelData
            property bool expanded: win.isExpanded(quest.id)
            property string qid: String(quest.id || "")

            width: parent ? parent.width : 0
            radius: Style.space(3)
            color: Commons.Util.alpha(win.fg, 0.06)
            border.width: 1
            border.color: Commons.Util.alpha(win.fg, 0.10)
            height: qCol.implicitHeight + Style.space(8)

            Column {
                id: qCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Style.space(4)
                spacing: Style.space(2)

                // title row
                RowLayout {
                    width: parent.width
                    spacing: Style.space(4)
                    Text {
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        textFormat: Text.PlainText
                        text: qCard.expanded ? String(qCard.quest.title || "")
                                             : Logic.truncate(String(qCard.quest.title || ""), Logic.TRACKER_TITLE_LIMIT)
                        color: win.fg
                        font.family: win.fontFamily
                        font.pixelSize: Style.font.bodySmall
                        font.bold: true
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: win.toggleExpanded(qCard.qid)
                        }
                    }
                    Text {
                        Layout.alignment: Qt.AlignTop
                        textFormat: Text.PlainText
                        text: "✕"
                        color: win.subtextColor
                        font.family: win.fontFamily
                        font.pixelSize: Style.font.caption
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: win.untrack(qCard.qid)
                        }
                    }
                }

                // ---- expanded objectives only ----
                Column {
                    visible: qCard.expanded
                    width: parent.width
                    spacing: Style.space(1)
                    leftPadding: Style.space(2)

                    Repeater {
                        model: (qCard.quest.objectives || [])
                        delegate: Text {
                            required property var modelData
                            width: qCard.width - Style.space(12)
                            wrapMode: Text.WordWrap
                            textFormat: Text.PlainText
                            text: "• " + String(modelData)
                            color: win.objectiveColor
                            font.family: win.fontFamily
                            font.pixelSize: Style.font.bodySmall
                        }
                    }

                    Text {
                        visible: (qCard.quest.objectives || []).length === 0
                        width: parent.width
                        textFormat: Text.PlainText
                        text: win.strings ? win.strings.t("tracker.noObjectives") : ""
                        color: win.objectiveColor
                        font.family: win.fontFamily
                        font.pixelSize: Style.font.bodySmall
                    }

                    // ---- Tips Link (safe http(s); never rendered as markup) ----
                    Column {
                        width: parent.width
                        spacing: Style.space(1)
                        topPadding: Style.space(2)
                        visible: Logic.trackerLinks(qCard.quest, Logic.TRACKER_LINK_LIMIT).length > 0
                        Text {
                            textFormat: Text.PlainText
                            text: win.strings ? win.strings.t("tracker.tipsLink") : "Tips Link:"
                            color: win.subtextColor
                            font.family: win.fontFamily
                            font.pixelSize: Style.font.caption
                        }
                        Repeater {
                            model: Logic.trackerLinks(qCard.quest, Logic.TRACKER_LINK_LIMIT)
                            delegate: Text {
                                required property var modelData
                                width: qCard.width - Style.space(12)
                                wrapMode: Text.WordWrap
                                textFormat: Text.PlainText
                                text: String(modelData)
                                color: win.accentColor
                                font.family: win.fontFamily
                                font.pixelSize: Style.font.bodySmall
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: win.openLink(String(modelData))
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
