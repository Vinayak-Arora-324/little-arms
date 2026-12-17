import QtQuick
import QtQuick.Effects
import LittleArms
import "Actions.js" as Actions
import "Harnesses.js" as Harnesses

// The command palette as Rex draws it: a narrow card near the top of the
// window, an inset search field, commands (and, once you type, tabs and
// sessions), the selected row filled with the accent, and a hint footer.
Item {
    id: cmd
    property bool open: false
    property string page: ""
    property string targetSessionId: ""
    // The tab Rename Tab opened on, so switching tabs meanwhile can't
    // rename another one.
    property string targetWindowId: ""
    property var sessions: []
    property var blocks: ({})
    property string currentSessionId: ""
    signal closed()
    signal runAction(string name)

    readonly property bool inputPage: page === "rename-session" || page === "rename-tab"
    readonly property bool isHarnessPage: page === "harness" || page === "default-harness"
    readonly property var choicePage: Actions.pages[page] || null

    // New Agent Tab: what each host has installed ({ host: { found: [names],
    // at, error } }), and the host being asked right now.
    property var harnessFound: ({})
    property string harnessProbing: ""
    property string harnessRequest: ""
    readonly property string harnessHost: {
        const s = sessionById(targetSessionId);
        return (s && s.host) || Workspace.hostKey || "local";
    }
    readonly property string harnessHostName: Remote.hostName(Remote.host(harnessHost)) || "this computer"
    function probeHarnesses(force) {
        const host = harnessHost;
        const known = harnessFound[host];
        // A minute old is fresh enough to show without asking again.
        if (!force && known && !known.error && Date.now() - known.at < 60000) return;
        harnessRequest = "harness:" + host + ":" + Date.now();
        harnessProbing = host;
        Workspace.probeHarnesses(harnessRequest, targetSessionId, JSON.stringify(Harnesses.commands()));
    }
    Connections {
        target: Workspace
        function onReply(id, ok, json) {
            if (id !== cmd.harnessRequest) return;
            let r = {};
            try { r = JSON.parse(json); } catch (e) {}
            const host = r.host || cmd.harnessProbing;
            const next = Object.assign({}, cmd.harnessFound);
            const had = next[host];
            next[host] = ok ? { found: (r.harnesses || []).map(h => h.name), at: Date.now(), error: "" }
                            : { found: had ? had.found : [], at: had ? had.at : 0, error: r.error || "failed" };
            cmd.harnessFound = next;
            cmd.harnessProbing = "";
            cmd.harnessRequest = "";
            // Before a query, the agent picked last (maybe only just found)
            // gets the selection again; after one, the selection stays.
            if (cmd.open && cmd.isHarnessPage) {
                if (query.text) cmd.refreshKeepingSelection();
                else cmd.rebuild();
            }
        }
    }
    readonly property string harnessStatus: {
        if (!isHarnessPage) return "";
        const known = harnessFound[harnessHost];
        if (harnessProbing === harnessHost && !(known && known.at)) return "Looking on " + harnessHostName + "…";
        if (known && known.error) return "Couldn't look on " + harnessHostName + ": " + known.error;
        if (!known) return "";
        const n = known.found.length;
        return (n === 0 ? "No agents" : n === 1 ? "1 agent" : n + " agents") + " on " + harnessHostName
             + (harnessProbing === harnessHost ? " · checking…" : "");
    }
    function launchHarness(command) {
        Prefs.lastHarness = command || "";
        // Picked for another session (its sidebar button): the window
        // follows the new tab there.
        const args = command ? { command: command, show: true } : { show: true };
        if (targetSessionId) args.session_id = targetSessionId;
        hide();
        Nav.run("client.tab.new", args);
    }
    function removeSelectedCustom() {
        if (!isHarnessPage || list.currentIndex < 0 || list.currentIndex >= results.count) return false;
        const row = results.get(list.currentIndex);
        if (row.kind !== "harness" || row.section !== "Custom") return false;
        Prefs.customHarnesses = Harnesses.removeCustom(Prefs.customHarnesses, row.command);
        if (Prefs.defaultHarness === row.command && !Harnesses.byCommand(row.command))
            Prefs.defaultHarness = "";
        const at = list.currentIndex;
        rebuild();
        list.currentIndex = Math.min(at, results.count - 1);
        return true;
    }

    visible: opacity > 0.01
    enabled: open
    opacity: open ? 1 : 0
    Behavior on opacity { NumberAnimation { duration: Style.ms(100); easing.type: Easing.OutCubic } }

    // Whether a command with a `when` applies right now.
    function applies(when) {
        const ts = Remote.tailscale;
        switch (when) {
        case "away": return Workspace.status === "reconnecting"
                          || Workspace.status === "missing_server"
                          || Workspace.status.indexOf("error") === 0;
        case "tailscale-off": return !!ts && ts.state === "disabled";
        case "tailscale-login": return !!ts && (ts.state === "disabled" || ts.state === "needs_login");
        case "tailscale-serving": return !!ts && !!ts.https && !!ts.https.url;
        case "tailscale-on": return !!ts && ts.state !== "disabled";
        case "tailscale-account": return !!ts && !!ts.account;
        }
        return true;
    }

    function sessionById(id) {
        for (const s of sessions) if (s.session_id === id) return s;
        return null;
    }
    function currentSession() { return sessionById(currentSessionId); }
    function activeWindow() {
        const s = currentSession();
        if (!s) return null;
        for (const w of s.windows || []) if (w.window_id === s.active_window_id) return w;
        return null;
    }

    function show(p, sessionId) {
        page = p || "";
        targetSessionId = sessionId || currentSessionId;
        if (page === "rename-session") {
            const s = sessionById(targetSessionId);
            query.text = s ? s.label : "";
        } else if (page === "rename-tab") {
            const w = activeWindow();
            targetWindowId = w ? w.window_id : "";
            query.text = Actions.windowLabel(w);
        } else {
            query.text = "";
        }
        query.selectAll();
        open = true;
        if (isHarnessPage) probeHarnesses(false);
        rebuild();
        query.forceActiveFocus();
    }
    function hide() { open = false; closed(); }
    function refocus() { if (open) query.forceActiveFocus(); }
    function toggle() { open ? hide() : show("", ""); }

    function push(row) {
        results.append(Object.assign({ kind: "action", name: "", html: "", subtitle: "", detail: "", chevron: false,
                                       check: false, program: "", title: "", section: "", sessionId: "",
                                       windowId: "", choice: "", tall: false, page: "", score: 0,
                                       glyph: "", command: "" }, row));
    }

    // A session's row, or null when the query doesn't find it. With remote
    // hosts it names the session's host, and the host's name finds it too.
    function sessionRow(s, q, tint, extra) {
        const label = s.label || "untitled";
        const host = Remote.remoteHosts.length > 0 ? Remote.hostName(Remote.host(s.host)) : "";
        const m = Actions.match(q, label) || (host && Actions.match(q, label + " " + host));
        if (!m) return null;
        const inLabel = (m.indices || []).filter(i => i < label.length);
        return Object.assign({ kind: "session", sessionId: s.session_id, title: label,
                               html: Actions.highlight(label, inLabel, tint), detail: host,
                               check: s.session_id === currentSessionId }, extra || {});
    }

    // Sessions or hosts changed while it's open: rebuild, keeping the
    // selected row when it's still there, so Enter can't act on a stale one
    // (a "Create" for a session that now exists, say).
    function refreshKeepingSelection() {
        if (!open || inputPage) return;
        const was = list.currentIndex >= 0 && list.currentIndex < results.count ? results.get(list.currentIndex) : null;
        // By id where a row has one, so a rename keeps it selected; by title
        // only for rows without (Create).
        const key = r => (r.sessionId || r.windowId || r.name || r.choice || r.command
                          ? [r.kind, r.sessionId, r.windowId, r.name, r.choice, r.command, r.section] : [r.kind, r.title]).join("\u0001");
        const wanted = was ? key(was) : "";
        rebuild();
        for (let i = 0; wanted && i < results.count; ++i) {
            if (key(results.get(i)) === wanted) { list.currentIndex = i; break; }
        }
    }
    onSessionsChanged: refreshKeepingSelection()
    // Tab results carry their titles, so a title change refreshes them.
    // Without a query no tabs are listed, so nothing to refresh.
    onBlocksChanged: if (query.text) refreshKeepingSelection()
    Connections { target: Remote; function onHostsChanged() { cmd.refreshKeepingSelection(); } }

    function rebuild() {
        results.clear();
        if (inputPage) return;
        const q = query.text;
        const tint = Style.t.accent;

        if (choicePage) {
            const value = Prefs[choicePage.setting];
            for (const c of choicePage.choices) {
                const m = Actions.match(q, c.title);
                if (!m) continue;
                push({ kind: "choice", choice: String(c.id), title: c.title, html: Actions.highlight(c.title, m.indices, tint),
                       check: c.id === value || (typeof c.id === "number" && typeof value === "number" && Math.abs(c.id - value) < 0.001) });
            }
        } else if (isHarnessPage) {
            // The plain shell (or "Ask every time" when setting the default),
            // the agents the tab's host has, then the user's own; with a query,
            // it can also run/use or save what's typed.
            const pickingDefault = page === "default-harness";
            const known = harnessFound[harnessHost];
            const found = known ? known.found : [];
            const current = pickingDefault ? Prefs.defaultHarness : Prefs.lastHarness;
            const add = (entry, extra) => {
                const m = Actions.match(q, entry.title + " " + entry.command);
                if (!m) return;
                const inTitle = (m.indices || []).filter(i => i < entry.title.length);
                push(Object.assign({ kind: "harness", title: entry.title, command: entry.command,
                                     html: Actions.highlight(entry.title, inTitle, tint),
                                     glyph: entry.glyph || "", score: m.score,
                                     check: entry.command === current }, extra || {}));
            };
            if (pickingDefault)
                add({ title: "Ask every time", command: "", glyph: "" }, { kind: "harness-ask", detail: "Open picker" });
            else
                add({ title: "Shell", command: "", glyph: "terminal" }, { detail: "Plain terminal" });
            let seenCurrent = !current;
            for (const k of Harnesses.known) {
                if (found.indexOf(k.command) < 0) continue;
                if (k.command === current) seenCurrent = true;
                add(k, { detail: k.command });
            }
            const custom = Harnesses.parseCustom(Prefs.customHarnesses);
            if (pickingDefault && current && !seenCurrent && !custom.some(c => c.command === current)) {
                const k = Harnesses.byCommand(current);
                if (k) add(k, { detail: k.command });
                else add({ title: current, command: current, glyph: "" }, { program: Harnesses.program(current) });
            }
            for (const c of custom)
                add({ title: c.title, command: c.command, glyph: "" },
                    { section: "Custom", detail: c.title !== c.command ? c.command : "", program: Harnesses.program(c.command) });
            const typed = Harnesses.entryFromInput(q);
            if (typed) {
                push({ kind: "harness-run", title: typed.command, command: typed.command, section: "Command",
                       html: (pickingDefault ? "Use “" : "Run “") + Actions.escapeHtml(typed.command) + (pickingDefault ? "” as default" : "”"),
                       program: Harnesses.program(typed.command) });
                if (!custom.some(c => c.command === typed.command))
                    push({ kind: "harness-save", title: typed.title, command: typed.command, section: "Command",
                           html: "Save “" + Actions.escapeHtml(typed.title) + "” as an agent",
                           detail: typed.title !== typed.command ? typed.command : "" });
            }
            list.currentIndex = -1;
            if (!q) {
                for (let i = 0; i < results.count; ++i) {
                    const r = results.get(i);
                    if ((r.kind === "harness" || r.kind === "harness-ask") && r.command === current) { list.currentIndex = i; break; }
                }
            }
            if (list.currentIndex < 0) list.currentIndex = results.count > 0 ? 0 : -1;
            return;
        } else if (page === "hosts") {
            for (const h of Remote.hosts) {
                if (h.state === "this_computer" || h.state === "duplicate") continue;
                const name = Remote.hostName(h);
                const m = Actions.match(q, name + " " + (h.label || ""));
                if (!m) continue;
                push({ kind: "host", choice: h.key, title: name, html: Actions.highlight(name, m.indices, tint),
                       detail: h.state === "online" ? "" : Remote.stateLabel(h), check: h.key === Workspace.hostKey });
            }
            push({ kind: "action", name: "client.host.add", title: "Add Remote Host…", html: "Add Remote Host…" });
        } else if (page === "sessions") {
            for (const s of sessions) {
                const r = sessionRow(s, q, tint);
                if (r) push(r);
            }
            if (q && results.count === 0)
                push({ kind: "create", title: q, html: "Create “" + Actions.escapeHtml(q) + "”" });
        } else {
            // Tabs and sessions join the commands once there's a query.
            if (q) {
                const tabs = [];
                for (const s of sessions) {
                    for (const w of s.windows || []) {
                        const title = Actions.tabTitle(w, blocks);
                        const m = Actions.match(q, title);
                        if (!m) continue;
                        const info = blocks[w.focused_block_id] || {};
                        // With remote hosts, the subtitle names the host too.
                        const host = Remote.remoteHosts.length > 0 ? Remote.hostName(Remote.host(s.host)) : "";
                        tabs.push({ kind: "tab", sessionId: s.session_id, windowId: w.window_id, title: title,
                                    html: Actions.highlight(title, m.indices, tint), detail: host,
                                    subtitle: s.label || "untitled",
                                    program: info.program || "", tall: true, section: "Tabs", score: m.score,
                                    check: s.session_id === currentSessionId && w.window_id === s.active_window_id });
                    }
                }
                tabs.sort((a, b) => b.score - a.score);
                for (const t of tabs.slice(0, 6)) push(t);
                for (const s of sessions) {
                    const r = sessionRow(s, q, tint, { section: "Sessions" });
                    if (r) push(r);
                }
            }
            const commands = [];
            for (const a of Actions.list) {
                if (a.when && !applies(a.when)) continue;
                const m = Actions.match(q, a.title);
                if (q && !m) continue;
                const value = a.setting ? Actions.settingLabel(a.setting, Prefs[a.setting])
                            : a.name === "client.tab.default_agent"
                                ? (Harnesses.labelFor(Prefs.defaultHarness, Prefs.customHarnesses) || "Ask")
                            : "";
                commands.push({ kind: "action", name: a.name, title: a.title, section: q ? "Commands" : "",
                                html: m ? Actions.highlight(a.title, m.indices, tint) : Actions.escapeHtml(a.title),
                                detail: value || a.keys || "", chevron: !!a.page, score: m ? m.score : 0,
                                page: a.page || "" });
            }
            if (q) commands.sort((a, b) => b.score - a.score);
            for (const c of commands) push(c);
        }
        list.currentIndex = results.count > 0 ? 0 : -1;
    }

    function activate(index) {
        if (inputPage) {
            const label = query.text;
            if (page === "rename-session")
                Workspace.runAction("session.rename", JSON.stringify({ session_id: targetSessionId, label: label }));
            else
                Workspace.runAction("client.tab.rename", JSON.stringify(targetWindowId
                    ? { session_id: targetSessionId, window_id: targetWindowId, label: label } : { label: label }));
            hide();
            return;
        }
        if (index < 0 || index >= results.count) return;
        const row = results.get(index);
        switch (row.kind) {
        case "tab":
            Nav.focusWindow(row.sessionId, row.windowId);
            hide();
            return;
        case "session":
            Nav.switchSession(row.sessionId);
            hide();
            return;
        case "create":
            Nav.run("session.new", { label: row.title });
            hide();
            return;
        case "choice": {
            const matched = choicePage.choices.find(c => String(c.id) === row.choice);
            Prefs[choicePage.setting] = matched ? matched.id : row.choice;
            hide();
            return;
        }
        case "host":
            Remote.openHost(Remote.host(row.choice), sessions);
            hide();
            return;
        case "harness":
        case "harness-ask":
        case "harness-run":
            if (page === "default-harness") {
                Prefs.defaultHarness = row.command || "";
                hide();
            } else {
                launchHarness(row.command);
            }
            return;
        case "harness-save":
            Prefs.customHarnesses = Harnesses.addCustom(Prefs.customHarnesses, { title: row.title, command: row.command });
            query.text = "";
            rebuild();
            for (let i = 0; i < results.count; ++i) {
                const r = results.get(i);
                if (r.kind === "harness" && r.section === "Custom" && r.command === row.command) { list.currentIndex = i; break; }
            }
            return;
        }
        const action = Actions.list.find(a => a.name === row.name);
        if (action && action.page) {
            show(action.page, "");
        } else {
            hide();
            cmd.runAction(row.name);
        }
    }

    ListModel { id: results }

    // Clicking outside dismisses, with no dimming: Rex doesn't dim.
    MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons
        onClicked: mouse => { if (mouse.button === Qt.LeftButton) cmd.hide(); }
        onWheel: wheel => wheel.accepted = true }

    Rectangle {
        id: card
        width: 330
        height: column.implicitHeight
        x: (cmd.width - width) / 2
        y: 80
        radius: Style.r(12)
        color: Style.t.container
        border.width: 1
        border.color: Style.t.popoverBorder
        scale: cmd.open ? 1 : 0.98
        Behavior on scale { NumberAnimation { duration: Style.ms(120); easing.type: Easing.OutCubic } }
        // No layer effects under the software renderer, which can't draw them
        // (the card would vanish); it goes without its shadow instead.
        layer.enabled: GraphicsInfo.api !== GraphicsInfo.Software
        layer.effect: MultiEffect { shadowEnabled: true; shadowOpacity: 0.55; shadowBlur: 0.9; shadowVerticalOffset: 10 }

        MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons }

        Column {
            id: column
            width: parent.width

            Item {
                width: parent.width
                height: 42
                Rectangle {
                    anchors.fill: parent
                    anchors.margins: 6
                    radius: Style.r(8)
                    color: Style.t.field
                    Icon { id: mag; name: cmd.inputPage ? "pencil" : "search"; size: 15; color: Style.t.textSecondary
                           anchors.left: parent.left; anchors.leftMargin: 10; anchors.verticalCenter: parent.verticalCenter }
                    TextInput {
                        id: query
                        anchors.left: mag.right
                        anchors.leftMargin: 8
                        anchors.right: clear.left
                        anchors.rightMargin: 6
                        anchors.verticalCenter: parent.verticalCenter
                        color: Style.t.text
                        selectionColor: Qt.alpha(Style.t.accent, 0.5)
                        selectedTextColor: Style.t.text
                        font.family: Style.uiFont
                        font.pixelSize: 14
                        renderType: Text.NativeRendering
                        clip: true
                        onTextChanged: cmd.rebuild()
                        Text {
                            visible: !query.text
                            text: cmd.page === "sessions" ? "Switch to or create a session…"
                                : cmd.page === "harness" ? "Open a new tab with…"
                                : cmd.page === "default-harness" ? "Default coding agent…"
                                : cmd.page === "hosts" ? "Connect to a host…"
                                : cmd.page === "rename-session" ? "Session name"
                                : cmd.page === "rename-tab" ? "Tab name"
                                : cmd.choicePage ? cmd.choicePage.title
                                : "Search commands, sessions, and tabs…"
                            color: Style.t.textPlaceholder
                            font: query.font
                            renderType: Text.NativeRendering
                        }
                        Keys.onPressed: event => {
                            if (event.key === Qt.Key_Down || (event.key === Qt.Key_N && event.modifiers & Qt.ControlModifier)) {
                                list.incrementCurrentIndex(); event.accepted = true;
                            } else if (event.key === Qt.Key_Up || (event.key === Qt.Key_P && event.modifiers & Qt.ControlModifier)) {
                                list.decrementCurrentIndex(); event.accepted = true;
                            } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                                // A fresh press only: a held Enter from the
                                // terminal mustn't pick rows as it repeats.
                                if (!event.isAutoRepeat) {
                                    Nav.holdKey(event.key, event.nativeScanCode);
                                    cmd.activate(list.currentIndex);
                                }
                                event.accepted = true;
                            } else if (Prefs.vimMotionsInSearch && (event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_J) {
                                list.incrementCurrentIndex();
                                event.accepted = true;
                            } else if (Prefs.vimMotionsInSearch && (event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_K) {
                                list.decrementCurrentIndex();
                                event.accepted = true;
                            } else if (event.key === Qt.Key_Delete && (event.modifiers & Qt.ShiftModifier)) {
                                // Shift+Delete forgets a custom agent.
                                event.accepted = cmd.removeSelectedCustom();
                            } else if (event.key === Qt.Key_R && (event.modifiers & Qt.ControlModifier) && cmd.isHarnessPage) {
                                cmd.probeHarnesses(true);
                                event.accepted = true;
                            } else if (event.key === Qt.Key_Escape) {
                                event.accepted = true;
                                if (event.isAutoRepeat) return;
                                Nav.holdKey(event.key, event.nativeScanCode);
                                if (cmd.page) cmd.show("", ""); else cmd.hide();
                                event.accepted = true;
                            }
                        }
                    }
                    Rectangle {
                        id: clear
                        visible: query.text.length > 0
                        width: 16
                        height: 16
                        radius: 8
                        color: Style.t.textTertiary
                        anchors.right: parent.right
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        Icon { anchors.centerIn: parent; name: "x"; size: 10; stroke: 3; color: Style.t.field }
                        MouseArea { anchors.fill: parent; onClicked: query.text = "" }
                    }
                }
            }

            ListView {
                id: list
                visible: !cmd.inputPage
                width: parent.width
                // Whatever the window leaves below the card's top, past the
                // search field (42) and the footer (30).
                height: visible ? Math.max(0, Math.min(contentHeight, 430, cmd.height - card.y - 12 - 42 - 30)) : 0
                clip: true
                model: results
                bottomMargin: 4
                boundsBehavior: Flickable.StopAtBounds
                highlightMoveDuration: 0
                section.property: "section"
                section.delegate: Item {
                    required property string section
                    width: list.width
                    height: section ? 24 : 0
                    Text {
                        visible: !!parent.section
                        anchors.left: parent.left
                        anchors.leftMargin: 12
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 4
                        text: parent.section
                        color: Style.t.textSecondary
                        font.family: Style.uiFont
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                        renderType: Text.NativeRendering
                    }
                }
                delegate: Item {
                    id: row
                    required property int index
                    required property string kind
                    required property string html
                    required property string subtitle
                    required property string detail
                    required property bool chevron
                    required property bool check
                    required property string program
                    required property string title
                    required property string glyph
                    required property bool tall
                    readonly property bool hasProgramIcon: kind === "tab" || kind === "harness" || kind === "harness-run"
                    readonly property bool hasIcon: hasProgramIcon || kind === "harness-ask"
                    readonly property bool selected: ListView.isCurrentItem
                    readonly property color fg: selected ? Style.t.onAccent : Style.t.text
                    width: list.width
                    height: tall ? 40 : 28

                    Rectangle {
                        anchors.fill: parent
                        anchors.leftMargin: 6
                        anchors.rightMargin: 6
                        radius: Style.r(6)
                        color: row.selected ? Style.t.accent : rowMouse.containsMouse ? Qt.alpha(Style.t.text, 0.05) : "transparent"
                    }
                    ProgramIcon {
                        id: rowIcon
                        visible: row.hasProgramIcon
                        anchors.left: parent.left
                        anchors.leftMargin: 14
                        anchors.verticalCenter: parent.verticalCenter
                        glyphs: row.glyph ? [row.glyph] : []
                        program: row.program
                        title: row.kind === "tab" ? row.title : ""
                        size: row.tall ? 22 : 18
                    }
                    Icon {
                        visible: row.kind === "harness-ask"
                        anchors.left: parent.left
                        anchors.leftMargin: 16
                        anchors.verticalCenter: parent.verticalCenter
                        name: "sparkles"
                        size: 14
                        color: row.selected ? Style.t.onAccent : Style.t.textSecondary
                    }
                    Column {
                        anchors.left: parent.left
                        anchors.leftMargin: row.kind === "tab" ? 44 : row.hasIcon ? 40 : 14
                        anchors.right: trailing.left
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 1
                        Text {
                            width: parent.width
                            // On the accent pill the matched letters turn bold
                            // instead of accent colored. The html is already
                            // escaped, so names show as typed.
                            text: !row.selected ? row.html
                                : row.html.replace(/<font color="[^"]*">(.*?)<\/font>/g, "<b>$1</b>")
                            textFormat: Text.StyledText
                            elide: Text.ElideRight
                            color: row.fg
                            font.family: Style.uiFont
                            font.pixelSize: 13
                            renderType: Text.NativeRendering
                        }
                        Text {
                            visible: !!row.subtitle
                            width: parent.width
                            text: row.subtitle
                            textFormat: Text.PlainText
                            elide: Text.ElideRight
                            color: row.selected ? Qt.alpha(Style.t.onAccent, 0.75) : Style.t.textSecondary
                            font.family: Style.uiFont
                            font.pixelSize: 11
                            renderType: Text.NativeRendering
                        }
                    }
                    Row {
                        id: trailing
                        anchors.right: parent.right
                        anchors.rightMargin: 14
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 6
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: !!row.detail
                            // Never more than about half the row, so a long
                            // host name can't push the title out.
                            width: Math.min(implicitWidth, row.width * 0.45)
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                            text: row.detail
                            color: row.selected ? Qt.alpha(Style.t.onAccent, 0.8) : Style.t.textSecondary
                            font.family: Style.uiFont
                            font.pixelSize: 12
                            renderType: Text.NativeRendering
                        }
                        Icon { visible: row.check; name: "check"; size: 14; stroke: 2.4; color: row.fg
                               anchors.verticalCenter: parent.verticalCenter }
                        Icon { visible: row.chevron; name: "chevron-right"; size: 14; color: row.selected ? row.fg : Style.t.textSecondary
                               anchors.verticalCenter: parent.verticalCenter }
                    }
                    MouseArea {
                        id: rowMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        onClicked: cmd.activate(row.index)
                    }
                }
            }

            Item {
                width: parent.width
                height: 30
                // The picker's search on the tab's host; a click asks again.
                Text {
                    visible: cmd.isHarnessPage && !!cmd.harnessStatus
                    anchors.left: parent.left
                    anchors.leftMargin: 12
                    anchors.right: footerHint.left
                    anchors.rightMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    text: cmd.harnessStatus
                    elide: Text.ElideRight
                    color: statusMouse.containsMouse ? Style.t.text : Style.t.textSecondary
                    font.family: Style.uiFont
                    font.pixelSize: 12
                    renderType: Text.NativeRendering
                    MouseArea {
                        id: statusMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: cmd.probeHarnesses(true)
                    }
                }
                Row {
                    id: footerHint
                    anchors.right: parent.right
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 6
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: cmd.inputPage ? "Save" : cmd.page ? "Choose" : "Action"
                        color: Style.t.textSecondary
                        font.family: Style.uiFont
                        font.pixelSize: 12
                        renderType: Text.NativeRendering
                    }
                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 22
                        height: 18
                        radius: Style.r(5)
                        color: "transparent"
                        border.width: 1
                        border.color: Style.t.divider
                        Icon { anchors.centerIn: parent; name: "corner-down-left"; size: 11; color: Style.t.textSecondary }
                    }
                }
            }
        }
    }
}
