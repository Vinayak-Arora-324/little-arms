.pragma library

// Coding agents ("harnesses") the New Agent Tab picker knows by name. The
// picker asks the tab's host which of these commands it has (Workspace.
// probeHarnesses), so a remote host lists what's installed there. `glyph`
// is one of Rex's program glyphs; empty falls back to the command's own.
var known = [
    { command: "claude", title: "Claude Code", glyph: "claude" },
    { command: "codex", title: "Codex", glyph: "codex" },
    { command: "agy", title: "Antigravity", glyph: "antigravity" },
    { command: "gemini", title: "Gemini CLI", glyph: "gemini" },
    { command: "opencode", title: "OpenCode", glyph: "opencode" },
    { command: "cursor-agent", title: "Cursor Agent", glyph: "cursor" },
    { command: "copilot", title: "GitHub Copilot", glyph: "copilot" },
    { command: "amp", title: "Amp", glyph: "amp" },
    { command: "goose", title: "Goose", glyph: "goose" },
    { command: "crush", title: "Crush", glyph: "crush" },
    { command: "kiro-cli", title: "Kiro", glyph: "kiro" },
    { command: "droid", title: "Droid", glyph: "droid" },
    { command: "kimi", title: "Kimi", glyph: "kimi" },
    { command: "grok", title: "Grok", glyph: "grok" },
    { command: "qwen", title: "Qwen Code", glyph: "" },
    { command: "vibe", title: "Mistral Vibe", glyph: "mistral" },
    { command: "pi", title: "Pi", glyph: "pi" },
    { command: "hermes", title: "Hermes", glyph: "hermes" },
    { command: "junie", title: "Junie", glyph: "junie" },
    { command: "auggie", title: "Auggie", glyph: "" },
    { command: "aider", title: "Aider", glyph: "" },
];

function commands() {
    return known.map(function (k) { return k.command; });
}

function byCommand(command) {
    for (var i = 0; i < known.length; i++)
        if (known[i].command === command)
            return known[i];
    return null;
}

// The first word of a command line, for its glyph ("claude --resume" is
// Claude's).
function program(command) {
    var m = String(command || "").trim().match(/^\S+/);
    return m ? m[0].replace(/^.*\//, "") : "";
}

// Custom agents saved in Prefs.customHarnesses: [{ title, command }].
function parseCustom(json) {
    var list = [];
    try { list = JSON.parse(json || "[]"); } catch (e) { return []; }
    if (!Array.isArray(list))
        return [];
    var out = [];
    for (var i = 0; i < list.length; i++) {
        var c = list[i] || {};
        var command = String(c.command || "").trim();
        if (!command)
            continue;
        out.push({ title: String(c.title || "").trim() || command, command: command });
    }
    return out;
}

// "Name = command" names it; a bare command is its own name.
function entryFromInput(text) {
    var t = String(text || "").replace(/[\r\n]+/g, " ").trim();
    if (!t)
        return null;
    var at = t.indexOf(" = ");
    if (at > 0) {
        var title = t.slice(0, at).trim();
        var command = t.slice(at + 3).trim();
        if (command)
            return { title: title || command, command: command };
        return null;
    }
    return { title: t, command: t };
}

// The list with `entry` added (replacing one with the same command).
function addCustom(json, entry) {
    var list = parseCustom(json).filter(function (c) { return c.command !== entry.command; });
    list.push(entry);
    return JSON.stringify(list);
}

function removeCustom(json, command) {
    return JSON.stringify(parseCustom(json).filter(function (c) { return c.command !== command; }));
}

function labelFor(command, customJson) {
    var cmd = String(command || "").trim();
    if (!cmd)
        return "";
    var k = byCommand(cmd);
    if (k)
        return k.title;
    var custom = parseCustom(customJson);
    for (var i = 0; i < custom.length; i++)
        if (custom[i].command === cmd)
            return custom[i].title;
    return cmd;
}
