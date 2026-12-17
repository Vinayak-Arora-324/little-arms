import QtQuick
import LittleArms
import "Activity.js" as Activity

// Rex's Activity view: every tab whose program reported a status, grouped by
// priority (waiting, failed, done, working) or by session. Clicking a row
// opens that tab and focuses the pane that reported.
Column {
    id: list
    property var sessions: []
    property var blocks: ({})
    property string grouping: Prefs.activityGrouping || "priority"
    property bool includeIdle: !!Prefs.showsIdleProgramsInActivity
    property real rowWidth: width
    property color surfaceColor: Style.t.chrome
    property int textSize: 13
    readonly property int headerTextSize: Math.max(10, textSize - 1)
    readonly property int subTextSize: Math.max(10, textSize - 2)
    readonly property int scaleDelta: Math.max(0, textSize - 13)
    readonly property int minRowHeight: 46 + Math.round(scaleDelta * 2.5)
    readonly property int iconSize: 20 + Math.round(scaleDelta * 0.8)
    signal picked()

    // (blockId, statusId, record) => unread, from Main; picks which pane a
    // tab's row leads to.
    property var isUnread: null
    readonly property var entries: Activity.entries(sessions, blocks, includeIdle, isUnread)
    readonly property var sections: {
        const out = [];
        const index = {};
        // Rows you haven't seen lead in a section of their own; the chosen
        // grouping applies to the rest.
        const unread = entries.filter(e => e.unread);
        if (unread.length) {
            index["::unread"] = 0;
            out.push({ title: "New", rows: unread });
        }
        for (const e of entries) {
            if (e.unread) continue;
            const key = grouping === "session" ? e.sessionId : e.state;
            if (index[key] === undefined) {
                index[key] = out.length;
                out.push({ title: grouping === "session" ? e.sessionLabel : Activity.groups[e.state] || e.state, rows: [] });
            }
            out[index[key]].rows.push(e);
        }
        return out;
    }

    spacing: 2

    Text {
        visible: list.entries.length === 0
        width: list.rowWidth
        topPadding: 18
        bottomPadding: 18
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.Wrap
        text: "Nothing to see yet. Programs that report their status, like Claude Code, show up here while they work."
        color: Style.t.textTertiary
        font.family: Style.uiFont
        font.pixelSize: list.headerTextSize
        lineHeight: 1.2
    }

    Repeater {
        model: list.sections
        delegate: Column {
            id: section
            required property var modelData
            width: list.rowWidth
            spacing: 2

            Text {
                width: parent.width
                elide: Text.ElideRight
                rightPadding: 12
                text: section.modelData.title
                textFormat: Text.PlainText
                leftPadding: 12
                topPadding: 8
                bottomPadding: 4
                color: Style.t.textSecondary
                font.family: Style.uiFont
                font.pixelSize: list.headerTextSize
                font.weight: Font.DemiBold
            }

            Repeater {
                model: section.modelData.rows
                delegate: Rectangle {
                    id: row
                    required property var modelData
                    width: list.rowWidth
                    height: Math.max(list.minRowHeight, rowTextCol.implicitHeight + 14)
                    radius: Style.r(12)
                    color: rowMouse.containsMouse ? Qt.alpha(Style.t.text, 0.06) : "transparent"

                    ProgramIcon {
                        id: icon
                        x: 10
                        anchors.verticalCenter: parent.verticalCenter
                        glyphs: row.modelData.glyphs
                        size: list.iconSize
                    }
                    StatusDot {
                        x: icon.x + icon.width - 7
                        y: icon.y + icon.height - 7
                        z: 2
                        status: row.modelData.state
                        kind: row.modelData.kind || ""
                        progress: row.modelData.progress
                        size: 12
                        cutoutColor: rowMouse.containsMouse
                            ? Qt.tint(list.surfaceColor, Qt.alpha(Style.t.text, 0.06))
                            : list.surfaceColor
                    }
                    Column {
                        id: rowTextCol
                        anchors.left: icon.right
                        anchors.leftMargin: 10
                        anchors.right: parent.right
                        anchors.rightMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 2
                        Text {
                            width: parent.width
                            text: row.modelData.title
                            textFormat: Text.PlainText
                            elide: Text.ElideRight
                            color: Style.t.text
                            font.family: Style.uiFont
                            font.pixelSize: list.textSize
                            renderType: Text.NativeRendering
                        }
                        // The status elides on its own, so a long message
                        // can't push the session's name out of the row.
                        Item {
                            width: parent.width
                            height: status.implicitHeight
                            readonly property bool showsSession: !(list.grouping === "session" && !row.modelData.unread)
                            Text {
                                id: status
                                anchors.left: parent.left
                                anchors.right: sessionName.visible ? sessionName.left : parent.right
                                anchors.rightMargin: sessionName.visible ? 6 : 0
                                text: Activity.stateLabel(row.modelData)
                                      + (row.modelData.message ? " · " + row.modelData.message : "")
                                elide: Text.ElideRight
                                textFormat: Text.PlainText
                                color: row.modelData.state === "blocked" ? Style.t.warningText
                                     : row.modelData.state === "error" ? Style.t.dangerText : Style.t.textSecondary
                                font.family: Style.uiFont
                                font.pixelSize: list.subTextSize
                                renderType: Text.NativeRendering
                            }
                            Text {
                                id: sessionName
                                visible: parent.showsSession && text !== ""
                                anchors.right: parent.right
                                // Up to half the row; the status gets the rest.
                                width: Math.min(implicitWidth, parent.width / 2)
                                text: row.modelData.sessionLabel || ""
                                elide: Text.ElideRight
                                textFormat: Text.PlainText
                                color: Style.t.textTertiary
                                font.family: Style.uiFont
                                font.pixelSize: list.subTextSize
                                renderType: Text.NativeRendering
                            }
                        }
                    }
                    MouseArea {
                        id: rowMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        onClicked: {
                            Nav.focusWindow(row.modelData.sessionId, row.modelData.windowId);
                            Workspace.focusBlock(row.modelData.blockId);
                            list.picked();
                        }
                    }
                }
            }
        }
    }
}
