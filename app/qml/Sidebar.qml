import QtQuick
import LittleArms
import "Actions.js" as Actions
import "Programs.js" as Programs
import "Activity.js" as Activity

// Rex's vertical layout: every session as a group of tab rows, with the
// window's toolbar buttons on top and session buttons at the bottom.
Item {
    id: sidebar
    property var sessions: []
    property var blocks: ({})
    property string currentSessionId: ""
    property bool onRight: false
    readonly property int textSize: Prefs.sidebarTextSize > 0 ? Prefs.sidebarTextSize : 13
    readonly property int headerTextSize: Math.max(10, textSize - 1)
    readonly property int scaleDelta: Math.max(0, textSize - 13)
    readonly property int tabRowHeight: 30 + Math.round(scaleDelta * 1.8)
    readonly property int headerRowHeight: 26 + Math.round(scaleDelta * 1.6)
    readonly property int hostRowHeight: 28 + Math.round(scaleDelta * 1.6)
    readonly property int tabIconSize: 19 + Math.round(scaleDelta * 0.8)
    signal paletteRequested(string page, string sessionId)
    signal newSessionRequested()
    signal settingsRequested(string page)
    // The filter closed while it had the keyboard: give it back to the panes.
    signal focusReturned()
    // Hidden (by the button, Ctrl+?, or the toolbar layout) with the filter
    // open: close it too, and hand the keyboard back, since a hidden field
    // that keeps it would swallow typing.
    onVisibleChanged: {
        if (!visible && filtering) {
            filterInput.text = "";
            filtering = false;
            focusReturned();
        }
        // Opened: the tab on screen comes into view.
        if (visible) {
            revealedTab = "";
            revealSelected();
        }
    }
    // The tab revealed last, so a rebuild of the list (another session
    // renamed) doesn't scroll back to it.
    property string revealedTab: ""
    signal revealSelected()
    function closeFilter() {
        const had = filterInput.activeFocus;
        filterInput.text = "";
        filtering = false;
        if (had) focusReturned();
    }
    function focusFilter() {
        Prefs.sidebarShowsActivity = false;
        filtering = true;
        Qt.callLater(() => filterInput.forceActiveFocus());
    }

    property string filter: ""
    property bool filtering: false
    property var collapsed: JSON.parse(Prefs.collapsedSessions || "[]")
    readonly property bool showingActivity: Prefs.sidebarShowsActivity
    // The filter is for tabs; Activity has none to filter. Back from
    // Activity to the tab list, the tab on screen comes into view.
    onShowingActivityChanged: {
        if (showingActivity && filtering) closeFilter();
        if (!showingActivity) { revealedTab = ""; revealSelected(); }
    }
    // Blocked or failed tabs not yet seen, from Main; the eye's dot.
    property var attention: []
    property var isUnread: null
    // Whether a status is still unseen, any state; for the session badges.
    property var isUnseen: null
    property var statusTabVisible: state => true
    property bool canNavBack: false
    property bool canNavForward: false
    signal navBackRequested()
    signal navForwardRequested()
    readonly property bool pointerHovered: sbHover.hovered || filtering
    HoverHandler { id: sbHover }

    // A pane being dragged over the sidebar, in sidebar coordinates, and the
    // tab under it.
    property point dragPoint: Qt.point(-1, -1)
    property var dropTarget: null
    // Whether a dragged pane can move into a tab: (sessionId, windowId) => bool.
    property var acceptsDrop: (sessionId, windowId) => false

    function isCollapsed(id) { return collapsed.indexOf(id) >= 0; }

    // Hosts: headers appear once there's a remote host, like Rex's "This Mac".
    function hostShown(key) {
        const h = Remote.host(key);
        return !Prefs.sidebarOnlyOnlineHosts || !h || h.local || h.state === "online";
    }
    function hostMenu(h, item, x, y) {
        const items = [
            { title: "New Session", icon: "gallery-vertical-end", enabled: h.state === "online",
              run: () => Nav.run("session.new", { host: h.key }) },
        ];
        if (!h.local) {
            items.push({ title: "Reconnect", icon: "refresh-cw", enabled: h.state !== "online", run: () => Workspace.retryHost(h.key) });
            items.push({ separator: true });
            items.push({ title: "Edit Host…", icon: "pencil", run: () => Remote.editHost(h) });
            items.push({ title: "Remove Host", icon: "trash-2", run: () => Remote.removeHost(h.key) });
        }
        items.push({ separator: true });
        items.push({ title: h.local ? "Server Settings…" : "Remote Hosts Settings…", icon: h.local ? "server" : "globe",
                     run: () => sidebar.settingsRequested(h.local ? "server" : "remoteHosts") });
        hostMenuPopup.items = items;
        hostMenuPopup.openAt(item, x, y);
    }
    function openHostsMenu(anchor) {
        const items = [];
        for (const h of Remote.remoteHosts) {
            if (h.state === "this_computer" || h.state === "duplicate") continue;
            items.push({ title: h.label, icon: "server", shortcut: Remote.stateLabel(h), run: () => Remote.openHost(h, sidebar.sessions) });
        }
        if (items.length) items.push({ separator: true });
        items.push({ title: "Show Only Online Hosts", icon: Prefs.sidebarOnlyOnlineHosts ? "check" : "",
                     run: () => Prefs.sidebarOnlyOnlineHosts = !Prefs.sidebarOnlyOnlineHosts });
        items.push({ separator: true });
        items.push({ title: "Add Remote Host…", icon: "plus", run: () => Remote.addHost() });
        items.push({ title: "Remote Hosts Settings…", icon: "globe", run: () => sidebar.settingsRequested("remoteHosts") });
        hostMenuPopup.items = items;
        let h = 10;
        for (const i of items) h += i.separator ? 9 : 26;
        hostMenuPopup.openAt(anchor, 0, -h - 6);
    }

    component HostHeader: Item {
        id: hh
        property var host: null
        property Item owner: null      // the sidebar; inline components can't see its id
        width: parent ? parent.width : 0
        height: owner ? owner.hostRowHeight : 28
        readonly property bool online: !!host && (host.local || host.state === "online")
        HoverHandler { id: hhHover }
        Icon {
            id: hhIcon
            anchors.left: parent.left
            anchors.leftMargin: 18
            anchors.verticalCenter: parent.verticalCenter
            name: hh.host && hh.host.local ? "laptop" : "server"
            size: hh.owner ? (14 + Math.round(hh.owner.scaleDelta * 0.5)) : 14
            color: hh.online ? Style.t.text : Style.t.textTertiary
        }
        Text {
            id: hhLabel
            anchors.left: hhIcon.right
            anchors.leftMargin: 7
            anchors.right: hhButtons.left
            anchors.rightMargin: 6
            anchors.verticalCenter: parent.verticalCenter
            text: Actions.escapeHtml(Remote.hostName(hh.host)) + (hh.host && !hh.online ? "  <font color=\"" + Style.t.textTertiary + "\">"
                  + Actions.escapeHtml(Remote.stateLabel(hh.host)) + "</font>" : "")
            textFormat: Text.StyledText
            elide: Text.ElideRight
            color: hh.online ? Style.t.text : Style.t.textSecondary
            font.family: Style.uiFont
            font.pixelSize: hh.owner ? hh.owner.headerTextSize : 12
            font.weight: Font.DemiBold
            renderType: Text.NativeRendering
        }
        Rectangle {
            visible: !!hh.host && !hh.host.local
            x: hhIcon.x + hhIcon.width - 3
            y: hhIcon.y + hhIcon.height - 5
            width: 7; height: 7; radius: 3.5
            border.width: 1.5
            border.color: Style.t.chrome
            color: !hh.host ? "transparent" : hh.host.state === "online" ? "#3fb950"
                 : hh.host.state === "offline" ? "#e5534b" : "#e0a030"
        }
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onClicked: mouse => {
                if (mouse.button === Qt.RightButton) hh.owner.hostMenu(hh.host, hh, mouse.x, mouse.y);
                else if (!hh.online) Workspace.retryHost(hh.host.key);
            }
        }
        Row {
            id: hhButtons
            anchors.right: parent.right
            anchors.rightMargin: 12
            anchors.verticalCenter: parent.verticalCenter
            opacity: hhHover.hovered ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: Style.ms(100) } }
            IconButton {
                implicitWidth: 22; implicitHeight: 22; iconSize: 14
                icon: hh.online ? "circle-plus" : "refresh-cw"
                onClicked: hh.online ? Nav.run("session.new", { host: hh.host.key })
                                     : Workspace.retryHost(hh.host.key)
            }
        }
    }
    function toggleCollapsed(id) {
        const next = collapsed.slice();
        const at = next.indexOf(id);
        if (at >= 0) next.splice(at, 1); else next.push(id);
        Prefs.collapsedSessions = JSON.stringify(next);
    }

    // Top: sidebar toggle at the outer edge, the window's buttons inside.
    Item {
        id: top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        height: 44

        Row {
            anchors.verticalCenter: parent.verticalCenter
            x: sidebar.onRight ? parent.width - width - 10 : 10
            spacing: 2
            layoutDirection: sidebar.onRight ? Qt.RightToLeft : Qt.LeftToRight
            IconButton {
                id: toggle
                icon: sidebar.onRight ? "panel-right" : "panel-left"
                onClicked: Prefs.sidebarVisible = false
            }
            IconButton {
                visible: Prefs.showsNavigationButtons
                icon: "chevron-left"
                iconSize: 15
                enabled: sidebar.canNavBack
                opacity: enabled ? 1 : 0.35
                onClicked: sidebar.navBackRequested()
            }
            IconButton {
                visible: Prefs.showsNavigationButtons
                icon: "chevron-right"
                iconSize: 15
                enabled: sidebar.canNavForward
                opacity: enabled ? 1 : 0.35
                onClicked: sidebar.navForwardRequested()
            }
        }
        Row {
            anchors.verticalCenter: parent.verticalCenter
            x: sidebar.onRight ? 10 : parent.width - width - 10
            spacing: 2
            layoutDirection: sidebar.onRight ? Qt.RightToLeft : Qt.LeftToRight
            IconButton {
                icon: "eye"
                active: sidebar.showingActivity
                onClicked: { Nav.engaged = true; Prefs.sidebarShowsActivity = !Prefs.sidebarShowsActivity; }
                // Something is waiting for you.
                Rectangle {
                    visible: sidebar.attention.length > 0 && !sidebar.showingActivity
                    width: 8; height: 8; radius: 4
                    x: parent.width - 9; y: 3
                    color: sidebar.attention.some(a => a.state === "blocked")
                         ? (Style.t.palette && Style.t.palette[3] ? Style.t.palette[3] : "#e8c46c")
                         : (Style.t.palette && Style.t.palette[1] ? Style.t.palette[1] : "#ef6b73")
                    border.width: 1
                    border.color: Style.t.chrome
                }
            }
            IconButton { icon: "command"; onClicked: sidebar.paletteRequested("", "") }
            // Default Coding Agent: choose which agent session sparkles buttons launch.
            IconButton { icon: "sparkles"; onClicked: Nav.run("client.tab.default_agent") }
            IconButton { icon: "plus"; iconSize: 17; onClicked: Nav.run("client.tab.new") }
        }
    }

    // Filter field, shown by the filter button.
    Rectangle {
        id: filterBox
        visible: sidebar.filtering
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: top.bottom
        anchors.leftMargin: 10
        anchors.rightMargin: 10
        height: visible ? (28 + Math.round(sidebar.scaleDelta * 1.5)) : 0
        radius: Style.capsule(height)
        color: Style.t.field
        Icon { id: filterIcon; name: "search"; size: 13 + Math.round(sidebar.scaleDelta * 0.5); color: Style.t.textSecondary
               anchors.left: parent.left; anchors.leftMargin: 10; anchors.verticalCenter: parent.verticalCenter }
        TextInput {
            id: filterInput
            anchors.left: filterIcon.right
            anchors.leftMargin: 7
            anchors.right: parent.right
            anchors.rightMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            color: Style.t.text
            font.family: Style.uiFont
            font.pixelSize: sidebar.textSize
            clip: true
            onTextChanged: sidebar.filter = text
            Keys.onEscapePressed: sidebar.closeFilter()
            Text { visible: !filterInput.text; text: "Filter tabs"; color: Style.t.textPlaceholder; font: filterInput.font }
        }
    }

    Flickable {
        id: list
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: filterBox.bottom
        anchors.topMargin: sidebar.filtering ? 6 : 0
        anchors.bottom: bottom.top
        contentHeight: (sidebar.showingActivity ? activity.implicitHeight : groups.implicitHeight) + 8
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        // Right-click on empty space: the sidebar menu.
        MouseArea {
            width: list.width
            height: Math.max(list.height, groups.implicitHeight)
            acceptedButtons: Qt.RightButton
            onClicked: mouse => {
                sidebarMenu.items = [
                    { title: "New Tab", icon: "plus", shortcut: "Ctrl+Shift+T", run: () => Nav.run("client.tab.new") },
                    { title: "New Agent Tab…", icon: "sparkles", shortcut: "Ctrl+Shift+A", run: () => Nav.run("client.tab.new_agent") },
                    { separator: true },
                    { title: "Rename Session…", icon: "pencil", run: () => sidebar.paletteRequested("rename-session", sidebar.currentSessionId) },
                    { title: "Close Session", icon: "x", run: () => Workspace.runAction("session.close", "{}") },
                    { separator: true },
                    { title: "New Session", icon: "gallery-vertical-end", shortcut: "Ctrl+Shift+N", run: () => sidebar.newSessionRequested() },
                    { title: "Add Remote Host…", icon: "globe", run: () => Remote.addHost() },
                    { separator: true },
                    { title: "Toolbar Layout…", icon: "panel-left", run: () => sidebar.paletteRequested("toolbar-layout", "") },
                    { title: "Settings…", icon: "settings", shortcut: "Ctrl+,", run: () => sidebar.paletteRequested("settings", "") },
                ];
                sidebarMenu.openAt(list, mouse.x, mouse.y);
            }
        }

        ActivityList {
            id: activity
            visible: sidebar.showingActivity
            x: 8
            width: list.width - 16
            textSize: sidebar.textSize
            sessions: sidebar.sessions
            blocks: sidebar.blocks
            isUnread: sidebar.isUnread
        }

        Column {
            id: groups
            visible: !sidebar.showingActivity
            width: list.width
            spacing: 6

            Repeater {
                model: sidebar.sessions
                delegate: Column {
                    id: group
                    required property var modelData
                    required property int index
                    readonly property string sid: modelData.session_id
                    readonly property bool collapsed: sidebar.isCollapsed(sid)
                    readonly property bool firstOfHost: index === 0 || sidebar.sessions[index - 1].host !== modelData.host
                    visible: sidebar.hostShown(modelData.host)
                    width: groups.width
                    spacing: 2

                    HostHeader {
                        visible: Remote.hasRemotes && group.firstOfHost
                        host: Remote.host(group.modelData.host)
                        owner: sidebar
                    }

                    // Session header: its label and the session's most pressing
                    // program status, with new-tab and collapse on hover.
                    Item {
                        id: header
                        width: parent.width
                        height: sidebar.headerRowHeight
                        HoverHandler { id: headerHover }
                        readonly property var statusInfo: Prefs.showsProgramStatusInTabs
                            ? Activity.sessionStatus(group.modelData, sidebar.blocks, sidebar.isUnseen, sidebar.statusTabVisible)
                            : null
                        readonly property string status: statusInfo ? statusInfo.state : ""
                        Text {
                            id: headerLabel
                            anchors.left: parent.left
                            anchors.leftMargin: 20
                            anchors.verticalCenter: parent.verticalCenter
                            // As wide as the name, leaving room for the badge after it.
                            width: Math.max(0, Math.min(implicitWidth,
                                headerButtons.x - x - (sessionDot.visible ? sessionDot.width + sessionDot.anchors.leftMargin + 4 : 0)))
                            text: group.modelData.label || "untitled"
                            textFormat: Text.PlainText
                            elide: Text.ElideRight
                            color: header.status === "blocked" ? Style.t.warningText
                                 : header.status === "error" ? Style.t.dangerText
                                 : Style.t.textSecondary
                            font.family: Style.uiFont
                            font.pixelSize: sidebar.headerTextSize
                            font.weight: Font.DemiBold
                            renderType: Text.NativeRendering
                        }
                        StatusDot {
                            id: sessionDot
                            visible: header.status !== ""
                            anchors.left: headerLabel.right
                            anchors.leftMargin: 7
                            anchors.verticalCenter: headerLabel.verticalCenter
                            size: 12 + Math.round(sidebar.scaleDelta * 0.4)
                            status: header.status
                            kind: header.statusInfo ? header.statusInfo.kind : ""
                            progress: header.statusInfo ? header.statusInfo.progress : null
                        }
                        MouseArea {
                            anchors.fill: parent
                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                            onClicked: mouse => {
                                if (mouse.button === Qt.RightButton) {
                                    const sid = group.sid;
                                    const args = JSON.stringify({ session_id: sid });
                                    // Sessions move within their own host's order.
                                    const own = sidebar.sessions.filter(x => x.host === group.modelData.host);
                                    sessionMenu.items = [
                                        { title: "New Tab in Session", icon: "plus", run: () => Nav.run("client.tab.new", { session_id: sid, show: true }) },
                                        { title: "New Agent Tab in Session…", icon: "sparkles", run: () => Nav.run("client.tab.new_agent", { session_id: sid }) },
                                        { separator: true },
                                        { title: "Rename Session…", icon: "pencil", run: () => sidebar.paletteRequested("rename-session", sid) },
                                        { separator: true },
                                        { title: "Move Session Up", icon: "arrow-up", enabled: own.length > 0 && own[0].session_id !== sid,
                                          run: () => Workspace.runAction("session.move_up", args) },
                                        { title: "Move Session Down", icon: "arrow-down",
                                          enabled: own.length > 0 && own[own.length - 1].session_id !== sid,
                                          run: () => Workspace.runAction("session.move_down", args) },
                                        { separator: true },
                                        { title: "Close Session", icon: "x", run: () => Workspace.runAction("session.close", args) },
                                    ];
                                    sessionMenu.openAt(header, mouse.x, mouse.y);
                                } else {
                                    if (filterInput.activeFocus) sidebar.focusReturned();
                                    Nav.switchSession(group.sid);
                                }
                            }
                        }
                        Row {
                            id: headerButtons
                            anchors.right: parent.right
                            anchors.rightMargin: 12
                            anchors.verticalCenter: parent.verticalCenter
                            opacity: headerHover.hovered ? 1 : 0
                            Behavior on opacity { NumberAnimation { duration: Style.ms(100) } }
                            IconButton { implicitWidth: 22; implicitHeight: 22; iconSize: 13; icon: "sparkles"
                                acceptsRightClick: true
                                onClicked: Nav.run("client.tab.new_agent", { session_id: group.sid, useDefault: true })
                                onRightClicked: Nav.run("client.tab.new_agent", { session_id: group.sid }) }
                            IconButton { implicitWidth: 22; implicitHeight: 22; iconSize: 14; icon: "circle-plus"
                                onClicked: Nav.run("client.tab.new", { session_id: group.sid, show: true }) }
                            IconButton { implicitWidth: 22; implicitHeight: 22; iconSize: 14; icon: "chevron-down"
                                rotation: group.collapsed ? -90 : 0
                                onClicked: sidebar.toggleCollapsed(group.sid) }
                        }
                    }

                    Repeater {
                        model: group.collapsed ? [] : (group.modelData.windows || [])
                        delegate: Rectangle {
                            id: row
                            required property var modelData
                            readonly property var info: sidebar.blocks[modelData.focused_block_id] || ({})
                            readonly property string title: Actions.tabTitle(modelData, sidebar.blocks)
                            readonly property bool selected: group.sid === sidebar.currentSessionId
                                                             && modelData.window_id === group.modelData.active_window_id
                            // The tab on screen is kept in view, as the tab strip does.
                            // Whether the row could be placed (it's hidden while
                            // Activity shows, say).
                            function reveal() {
                                if (!selected || !visible || list.height <= 0) return false;
                                const p = row.mapToItem(list.contentItem, 0, 0);
                                if (p.y < list.contentY) list.contentY = Math.max(0, p.y - 6);
                                else if (p.y + height > list.contentY + list.height)
                                    list.contentY = Math.min(Math.max(0, list.contentHeight - list.height), p.y + height - list.height + 6);
                                return true;
                            }
                            // Once the list has laid the row out (a new session's
                            // group is placed after it's made).
                            Timer { id: revealTimer; interval: 40; onTriggered: if (row.reveal()) sidebar.revealedTab = row.tabKey }
                            readonly property string tabKey: group.sid + "/" + modelData.window_id
                            // Only when the tab on screen changes or the
                            // sidebar opens, not on every rebuild of the list.
                            function maybeReveal() {
                                if (selected && sidebar.revealedTab !== tabKey) revealTimer.restart();
                            }
                            onSelectedChanged: maybeReveal()
                            Component.onCompleted: maybeReveal()
                            Connections { target: sidebar; function onRevealSelected() { row.maybeReveal(); } }
                            visible: !sidebar.filter || title.toLowerCase().indexOf(sidebar.filter.toLowerCase()) >= 0
                            x: 9
                            width: group.width - 20
                            height: visible ? sidebar.tabRowHeight : 0
                            radius: Style.capsule(height)
                            readonly property var status: Activity.tabStatus(modelData, sidebar.blocks)
                            readonly property bool blockedVisible: Prefs.showsProgramStatusInTabs && !!status
                                                                 && status.record.state === "blocked"
                                                                 && sidebar.statusTabVisible("blocked")
                            readonly property color blockedTint: Style.t.palette && Style.t.palette[3] ? Style.t.palette[3] : "#e8c46c"
                            readonly property color surfaceColor: dropHover ? Qt.tint(Style.t.chrome, Qt.alpha(Style.t.accent, 0.25))
                                                                : selected ? (blockedVisible ? Qt.tint(Style.t.containerActive, Qt.alpha(blockedTint, 0.14)) : Style.t.containerActive)
                                                                : blockedVisible ? Qt.tint(Style.t.chrome, Qt.alpha(blockedTint, rowHover.hovered ? 0.16 : 0.10))
                                                                : rowHover.hovered ? Qt.tint(Style.t.chrome, Qt.alpha(Style.t.text, 0.05)) : Style.t.chrome
                            readonly property bool dropHover: {
                                const p = mapFromItem(sidebar, sidebar.dragPoint.x, sidebar.dragPoint.y);
                                // Only the part of the row the list shows counts, not
                                // a row scrolled under the toolbar.
                                // Re-evaluate when the list scrolls under a still pointer.
                                const scrolled = list.contentY + group.y;
                                const v = list.mapFromItem(sidebar, sidebar.dragPoint.x, sidebar.dragPoint.y);
                                return sidebar.dragPoint.x >= 0 && p.x >= 0 && p.y >= 0 && p.x < width && p.y < height
                                       && v.x >= 0 && v.y >= 0 && v.x < list.width && v.y < list.height
                                       && sidebar.acceptsDrop(group.sid, modelData.window_id);
                            }
                            onDropHoverChanged: {
                                if (dropHover)
                                    sidebar.dropTarget = { session_id: group.sid, window_id: modelData.window_id,
                                                           focused_block_id: modelData.focused_block_id };
                                else if (sidebar.dropTarget && sidebar.dropTarget.window_id === modelData.window_id)
                                    sidebar.dropTarget = null;
                            }
                            color: dropHover || selected || blockedVisible || rowHover.hovered ? surfaceColor : "transparent"
                            border.width: selected || dropHover || blockedVisible ? 1 : 0
                            border.color: dropHover ? Style.t.accent
                                        : blockedVisible ? Qt.alpha(blockedTint, selected ? 0.55 : 0.38)
                                        : Qt.alpha(Style.t.text, 0.1)
                            HoverHandler { id: rowHover }

                            ProgramIcon {
                                id: rowIcon
                                visible: Prefs.tabIconCount > 0
                                anchors.left: parent.left
                                anchors.leftMargin: visible ? 11 : 0
                                anchors.verticalCenter: parent.verticalCenter
                                glyphs: Programs.tabGlyphs(row.modelData, sidebar.blocks).slice(0, Math.max(0, Prefs.tabIconCount))
                                size: visible ? sidebar.tabIconSize : 0
                                tiled: Prefs.tabIconColorMode === "always" || (Prefs.tabIconColorMode === "active_tab" && row.selected)
                            }
                            StatusDot {
                                id: rowStatusDot
                                visible: Prefs.showsProgramStatusInTabs && !!row.status && row.status.record.state !== "idle"
                                         && sidebar.statusTabVisible(row.status.record.state)
                                x: rowIcon.visible ? rowIcon.x + rowIcon.width - 7 : 12
                                y: rowIcon.visible ? rowIcon.y + rowIcon.height - 9 : (parent.height - height) / 2
                                z: 2
                                size: 12
                                cutoutColor: rowIcon.visible ? row.surfaceColor : "transparent"
                                status: row.status ? row.status.record.state : ""
                                kind: row.status && row.status.record.kind ? row.status.record.kind : ""
                                progress: row.status && row.status.record.progress !== undefined ? row.status.record.progress : null
                            }
                            Text {
                                anchors.left: rowIcon.visible ? rowIcon.right : (rowStatusDot.visible ? rowStatusDot.right : parent.left)
                                anchors.leftMargin: rowIcon.visible ? 9 : (rowStatusDot.visible ? 8 : 12)
                                anchors.right: close.left
                                anchors.rightMargin: 6
                                anchors.verticalCenter: parent.verticalCenter
                                text: row.title
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                color: Style.t.text
                                font.family: Style.uiFont
                                font.pixelSize: sidebar.textSize
                                renderType: Text.NativeRendering
                            }
                            MouseArea {
                                anchors.fill: parent
                                acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                                onClicked: mouse => {
                                    if (mouse.button === Qt.MiddleButton)
                                        Workspace.runAction("client.tab.close", JSON.stringify({ session_id: group.sid, window_id: row.modelData.window_id }));
                                    else {
                                        // Picking the tab already shown means typing
                                        // into it, and its pane doesn't change, so
                                        // hand the keyboard back now. Another tab
                                        // takes it when it shows, never the old one
                                        // in between.
                                        if (row.selected && !Nav.pending) sidebar.focusReturned();
                                        else {
                                            // A pick from the filter is a pick: the new tab's
                                            // terminal gets the keyboard, not the filter.
                                            if (filterInput.activeFocus) sidebar.focusReturned();
                                            Nav.focusWindow(group.sid, row.modelData.window_id);
                                        }
                                    }
                                }
                            }
                            IconButton {
                                id: close
                                anchors.right: parent.right
                                anchors.rightMargin: 5
                                anchors.verticalCenter: parent.verticalCenter
                                implicitWidth: 20 + Math.round(sidebar.scaleDelta * 0.6)
                                implicitHeight: implicitWidth
                                iconSize: 12 + Math.round(sidebar.scaleDelta * 0.4)
                                icon: "x"
                                visible: rowHover.hovered || row.selected
                                opacity: rowHover.hovered ? 1 : 0
                                onClicked: Workspace.runAction("client.tab.close", JSON.stringify({ session_id: group.sid, window_id: row.modelData.window_id }))
                            }
                        }
                    }
                }
            }

            // Remote hosts with no sessions to show: away, connecting, or empty.
            Repeater {
                model: Remote.remoteHosts.filter(h => h.state !== "this_computer" && h.state !== "duplicate"
                                                 && !sidebar.sessions.some(s => s.host === h.key)
                                                 && sidebar.hostShown(h.key))
                delegate: HostHeader {
                    required property var modelData
                    host: modelData
                    owner: sidebar
                }
            }
        }
    }

    // Bottom: filter on the outer side, new session and remote host inside.
    Item {
        id: bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: 40
        IconButton {
            icon: "list-filter"
            visible: !sidebar.showingActivity
            active: sidebar.filtering
            anchors.verticalCenter: parent.verticalCenter
            x: sidebar.onRight ? parent.width - width - 10 : 10
            onClicked: {
                if (sidebar.filtering) { sidebar.closeFilter(); return; }
                sidebar.filtering = true;
                filterInput.forceActiveFocus();
            }
        }
        Row {
            anchors.verticalCenter: parent.verticalCenter
            x: sidebar.onRight ? 10 : parent.width - width - 10
            spacing: 2
            IconButton { icon: "gallery-vertical-end"; onClicked: sidebar.newSessionRequested() }
            IconButton { id: globe; icon: "globe"; onClicked: sidebar.openHostsMenu(globe) }
        }
    }

    ContextMenu { id: sessionMenu }
    ContextMenu { id: sidebarMenu }
    ContextMenu { id: hostMenuPopup }
}
