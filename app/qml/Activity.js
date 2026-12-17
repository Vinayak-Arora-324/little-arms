.pragma library
.import "Actions.js" as Actions
.import "Programs.js" as Programs

// Program activity from OSC 7501 status records, per tab, the way Rex's eye
// (Activity) and tab indicators show it.

var order = ["blocked", "error", "done", "working", "idle"];

var groups = {
    "blocked": "Waiting for You",
    "error": "Failed",
    "done": "Done",
    "working": "Working",
    "idle": "Idle",
};

function rank(state) {
    var i = order.indexOf(state);
    return i < 0 ? order.length - 1 : i;
}

// The most pressing record across some blocks, or null. An unread record
// (isUnread, optional) comes first, so a tab's row leads to the pane that
// still needs looking at, then state, then recency.
function topRecord(blockIds, blocks, isUnread) {
    var best = null;
    var unread = function (b, id, r) { return isUnread ? !!isUnread(b, id, r) : false; };
    for (var i = 0; i < blockIds.length; i++) {
        var info = blocks[blockIds[i]];
        var statuses = info && info.statuses ? info.statuses : {};
        for (var id in statuses) {
            var r = statuses[id];
            if (!r || !r.state)
                continue;
            var u = unread(blockIds[i], id, r);
            // Unread first, whatever its state, then the most pressing state,
            // then the newest.
            var better = !best;
            if (!better && u !== best.unread)
                better = u;
            else if (!better && rank(r.state) !== rank(best.record.state))
                better = rank(r.state) < rank(best.record.state);
            else if (!better)
                better = (r.updated_at || "") > (best.record.updated_at || "");
            if (better)
                best = { record: r, blockId: blockIds[i], unread: u };
        }
    }
    return best;
}

function tabStatus(window, blocks, isUnread) {
    return topRecord(Programs.windowBlockIds(window), blocks || {}, isUnread);
}

// The one status a session's header shows, across all its tabs and panes:
// a program waiting for you first, then a failure, then a finish, then work
// in progress. A failure or finish counts only until you've looked at the
// tab it's in (isUnseen); waiting and working show for as long as they last.
// shown(state), optional, leaves out states turned off in Settings. Returns
// { state, kind, progress }, or null when there's nothing to show.
function sessionStatus(session, blocks, isUnseen, shown) {
    var best = null;
    var windows = session && session.windows ? session.windows : [];
    blocks = blocks || {};
    for (var i = 0; i < windows.length; i++) {
        var ids = Programs.windowBlockIds(windows[i]);
        for (var j = 0; j < ids.length; j++) {
            var info = blocks[ids[j]];
            var statuses = info && info.statuses ? info.statuses : {};
            for (var id in statuses) {
                var r = statuses[id];
                if (!r || !r.state || r.state === "idle")
                    continue;
                if ((r.state === "error" || r.state === "done") && !(isUnseen && isUnseen(ids[j], id, r)))
                    continue;
                if (shown && !shown(r.state))
                    continue;
                var better = !best || rank(r.state) < rank(best.state);
                if (!better && rank(r.state) === rank(best.state))
                    better = (r.updated_at || "") > (best.updatedAt || "");
                if (better) {
                    best = {
                        state: r.state,
                        kind: r.kind || "",
                        progress: r.progress === undefined ? null : r.progress,
                        updatedAt: r.updated_at || "",
                    };
                }
            }
        }
    }
    return best;
}

function sessionState(session, blocks, isUnseen, shown) {
    var s = sessionStatus(session, blocks, isUnseen, shown);
    return s ? s.state : "";
}

// The key a status is marked seen under. It carries the update time, so a
// newer status with the same id isn't seen until you look again.
function seenKey(blockId, statusId, r) {
    return blockId + "|" + statusId + "|" + r.state + "|" + (r.updated_at || "");
}

// Finishes and failures you haven't looked at, kept so a restart of the Rex
// server doesn't lose them: Rex brings back its sessions, tabs and panes with
// the same ids, but not the programs in them or their statuses. The map is
// keyed "block|status id"; each entry holds the record, its pane's host, and
// the server instance it came from:
//   {host, instance, session, block, status, record, kept (ms)}
// Under the instance that reported it, Rex is the source of truth and the
// entry only mirrors it. Once the host runs another instance, the entry
// stands in for the lost record (withKept) until you look at its tab or the
// pane reports something new.

var keptMaxAge = 30 * 24 * 3600 * 1000;
var keptMax = 500;

function sameRecord(a, b) {
    return !!a && !!b && a.state === b.state && (a.updated_at || "") === (b.updated_at || "");
}

// Whether the pane has reported something since the kept record: any status
// but idle (a resumed program may start out idle) that isn't the kept one
// itself, which the app can still have on screen from before the restart.
function superseded(info, e) {
    var statuses = info && info.statuses ? info.statuses : {};
    for (var id in statuses) {
        var r = statuses[id];
        if (!r || !r.state || r.state === "idle")
            continue;
        if (id === e.status && sameRecord(r, e.record))
            continue;
        return true;
    }
    return false;
}

// The kept map brought up to date with what the hosts report now: unseen
// finishes and failures added, entries you've seen, Rex removed or replaced,
// or the pane moved past dropped. instances maps each online host's key to
// its server's instance_id; entries for hosts not in it are left alone. Reads
// the live blocks, never ones withKept filled in. Returns a new map, or null
// when nothing changed.
function keepUnseen(kept, sessions, blocks, seen, instances, now) {
    kept = kept || {};
    blocks = blocks || {};
    seen = seen || {};
    instances = instances || {};
    var next = {};
    var changed = false;
    for (var k in kept) {
        var e = kept[k];
        if (!e || typeof e !== "object" || !e.record || !e.host || !e.block || typeof e.status !== "string"
            || seen[seenKey(e.block, e.status, e.record)] || !(now - (e.kept || 0) < keptMaxAge)) {
            changed = true;
            continue;
        }
        var inst = instances[e.host];
        var info = blocks[e.block];
        if (inst && info) {
            var live = info.statuses ? info.statuses[e.status] : null;
            // Rex removed or replaced it, so it's over (or kept again below).
            if (inst === e.instance && !sameRecord(live, e.record)) {
                changed = true;
                continue;
            }
            if (inst !== e.instance && superseded(info, e)) {
                changed = true;
                continue;
            }
        }
        next[k] = e;
    }
    for (var i = 0; i < sessions.length; i++) {
        var s = sessions[i];
        var instance = instances[s.host];
        if (!instance)
            continue;
        var windows = s.windows || [];
        for (var j = 0; j < windows.length; j++) {
            var ids = Programs.windowBlockIds(windows[j]);
            for (var b = 0; b < ids.length; b++) {
                var statuses = blocks[ids[b]] && blocks[ids[b]].statuses ? blocks[ids[b]].statuses : {};
                for (var sid in statuses) {
                    var r = statuses[sid];
                    if (!r || (r.state !== "done" && r.state !== "error") || seen[seenKey(ids[b], sid, r)])
                        continue;
                    var key = ids[b] + "|" + sid;
                    // The same record keeps the instance it came from: right
                    // after a reconnect the app can still show the old
                    // server's statuses.
                    if (next[key] && sameRecord(next[key].record, r))
                        continue;
                    next[key] = { host: s.host, instance: instance, session: s.session_id, block: ids[b],
                                  status: sid, record: r, kept: now };
                    changed = true;
                }
            }
        }
    }
    var keys = Object.keys(next);
    if (keys.length > keptMax) {
        keys.sort(function (x, y) { return next[y].kept - next[x].kept; });
        for (var n = keptMax; n < keys.length; n++)
            delete next[keys[n]];
        changed = true;
    }
    return changed ? next : null;
}

// blocks with every kept record that outlived its server put back in its
// pane, marked restored, so tabs, session headers and the Activity list show
// it as before. Only into panes the app knows, and not over newer activity.
function withKept(blocks, kept, instances) {
    var out = null;
    for (var k in kept || {}) {
        var e = kept[k];
        var inst = e && instances ? instances[e.host] : null;
        if (!inst || inst === e.instance)
            continue;
        var info = (out || blocks)[e.block];
        if (!info || superseded(info, e))
            continue;
        if (!out)
            out = Object.assign({}, blocks);
        var filled = Object.assign({}, info);
        filled.statuses = Object.assign({}, info.statuses || {});
        filled.statuses[e.status] = Object.assign({}, e.record, { restored: true });
        out[e.block] = filled;
    }
    return out || blocks;
}

// Every tab with activity, newest first within each state.
function entries(sessions, blocks, includeIdle, isUnread) {
    var out = [];
    // A label two sessions share (on different hosts) gets its host too.
    // Without a prototype: a label like "constructor" mustn't find one.
    var counts = Object.create(null);
    for (var k = 0; k < sessions.length; k++) {
        var l = sessions[k].label || "untitled";
        counts[l] = (counts[l] || 0) + 1;
    }
    for (var i = 0; i < sessions.length; i++) {
        var s = sessions[i];
        var windows = s.windows || [];
        for (var j = 0; j < windows.length; j++) {
            var top = tabStatus(windows[j], blocks, isUnread);
            if (!top || (top.record.state === "idle" && !includeIdle))
                continue;
            out.push({
                sessionId: s.session_id,
                // The host first, so cutting a long name short keeps it.
                sessionLabel: counts[s.label || "untitled"] > 1
                    ? (s.host_local ? "This Computer" : (s.host_label || "Remote host")) + " · " + (s.label || "untitled")
                    : (s.label || "untitled"),
                windowId: windows[j].window_id,
                blockId: top.blockId,
                state: top.record.state,
                restored: !!top.record.restored,
                unread: !!top.unread,
                kind: top.record.kind || "",
                progress: top.record.progress === undefined ? null : top.record.progress,
                message: top.record.msg || top.record.title || "",
                app: top.record.effective_app || top.record.app || "",
                updatedAt: top.record.updated_at || "",
                title: Actions.tabTitle(windows[j], blocks),
                glyphs: Programs.tabGlyphs(windows[j], blocks),
            });
        }
    }
    // Unread rows first, then by state, then newest.
    out.sort(function (a, b) {
        if (a.unread !== b.unread)
            return a.unread ? -1 : 1;
        var r = rank(a.state) - rank(b.state);
        return r !== 0 ? r : (a.updatedAt < b.updatedAt ? 1 : -1);
    });
    return out;
}

function stateLabel(e) {
    if (e.state === "blocked")
        return e.kind === "permission" ? "Needs permission" : e.kind === "question" ? "Has a question"
             : e.kind === "auth" ? "Needs a password" : "Waiting";
    // Restored ones happened before the Rex server restarted; the program
    // that reported them isn't running any more.
    if (e.state === "error") return e.restored ? "Failed before Rex restarted" : "Failed";
    if (e.state === "done") return e.restored ? "Done before Rex restarted" : "Done";
    if (e.state === "working") return e.progress !== null ? "Working · " + e.progress + "%" : "Working";
    return "Idle";
}
