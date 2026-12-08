//! Which coding agents ("harnesses") a host has installed, for the New Agent
//! Tab picker.
//!
//! The probe runs on the host itself, through Rex, so it answers for the
//! machine the tab will open on, local or remote alike: a detached terminal
//! block (never placed in a window, so it never shows) runs a short POSIX
//! script that asks the user's login shell for its PATH, looks each name up
//! in it, and prints the hits. We read the block's screen until the script
//! marks its end, close the block, and parse the marked lines. The script
//! lingers a little after its last line, so there's time to read it, and
//! then ends, which closes the block even if we never get to (the app quit
//! mid-probe).

use std::time::{Duration, Instant};

use rex_client::Control;
use serde_json::{json, Value};

use super::SHELL;

const MARK: &str = "@@little-arms-harness";
/// The longest the script gets to finish. An interactive login shell with a
/// heavy rc (nvm, conda) can take a couple of seconds on a slow host.
const DEADLINE: Duration = Duration::from_secs(12);
const POLL: Duration = Duration::from_millis(150);
/// How long the script waits after its last line, for us to read it.
const LINGER: Duration = Duration::from_secs(20);

/// A name the script can look up as is: a plain command name, nothing a
/// shell would read as syntax.
pub(super) fn valid_name(name: &str) -> bool {
    !name.is_empty()
        && name.len() <= 64
        && !name.starts_with('-')
        && name.chars().all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | '+' | '-'))
}

/// The probe script. The login shell is asked interactively (`-lic`) because
/// that's how a new tab starts it, and many installers add their PATH entry
/// only to an interactive rc. Its own output and prompts go nowhere: only the
/// last line it prints, which is the PATH, counts.
///
/// GNU `timeout` caps a shell that hangs, but only with `--foreground`:
/// otherwise it moves the shell out of the terminal's foreground process
/// group, and an interactive shell stops itself trying to take the terminal
/// back. Where there's no such `timeout` (macOS), a watchdog ends the whole
/// probe instead.
fn script(names: &[String]) -> String {
    format!(
        r#"( sleep {watchdog}; kill -KILL $$ ) >/dev/null 2>&1 &
t=; timeout --foreground 1 true >/dev/null 2>&1 && t="timeout --foreground 5"
p=$($t "${{SHELL:-/bin/sh}}" -lic 'printenv PATH' </dev/null 2>/dev/null | tail -n 1)
case "$p" in */*) PATH="$p:$PATH" ;; esac
for c in {names}; do
  x=$(command -v "$c" 2>/dev/null) && case "$x" in /*) printf '{MARK}|%s|%s\n' "$c" "$x" ;; esac
done
printf '{MARK}-done\n'
sleep {linger}
"#,
        watchdog = DEADLINE.as_secs() + LINGER.as_secs(),
        linger = LINGER.as_secs(),
        names = names.join(" "),
    )
}

/// Pull `{name, path}` out of the probe's screen, for the names asked about.
fn parse(text: &str, names: &[String]) -> (Vec<Value>, bool) {
    let mut found: Vec<Value> = Vec::new();
    let mut done = false;
    for line in text.lines() {
        let line = line.trim();
        if line == format!("{MARK}-done") {
            done = true;
            continue;
        }
        let Some(rest) = line.strip_prefix(MARK).and_then(|r| r.strip_prefix('|')) else { continue };
        let Some((name, path)) = rest.split_once('|') else { continue };
        if !names.iter().any(|n| n == name) || found.iter().any(|f| f["name"] == name) {
            continue;
        }
        found.push(json!({"name": name, "path": path}));
    }
    (found, done)
}

/// Run the probe in `session` on the host `control` talks to.
pub(super) async fn probe(control: &Control, session: &str, names: &[String]) -> Result<Value, String> {
    let names: Vec<String> = names.iter().filter(|n| valid_name(n)).cloned().collect();
    if names.is_empty() {
        return Ok(json!({"harnesses": [], "complete": true}));
    }
    if session.is_empty() {
        return Err("no session to look in".into());
    }
    let created = control
        .call(
            "session.new_block",
            json!({
                "session_id": session,
                "flavor": SHELL,
                "label": "little-arms harness probe",
                "options": {
                    "shell": "none",
                    "command": ["/bin/sh", "-c", script(&names)],
                    // Wide enough that no path wraps.
                    "size": {"columns": 400, "rows": 64},
                },
            }),
        )
        .await
        .map_err(|e| e.to_string())?;
    let Some(block) = created["block_id"].as_str().map(str::to_string) else {
        return Err("Rex made no block".into());
    };
    let target = json!({"session_id": session, "block_id": block});

    let mut args = target.clone();
    args["format"] = json!("text");
    args["trim"] = json!(true);
    args["unwrap"] = json!(true);
    let start = Instant::now();
    let result = loop {
        let screen = control.call("com.superlogical.terminal.format", args.clone()).await;
        let text = match &screen {
            Ok(s) => s["content"].as_str().unwrap_or_default(),
            Err(e) => break Err(e.to_string()),
        };
        let (found, done) = parse(text, &names);
        // Out of time: what it found so far is still worth showing.
        if done || start.elapsed() >= DEADLINE {
            break Ok(json!({"harnesses": found, "complete": done}));
        }
        tokio::time::sleep(POLL).await;
    };
    // Detached and never shown, so nothing to undo.
    control.send("block.close", target);
    result
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn names_that_are_safe_to_look_up() {
        assert!(valid_name("claude"));
        assert!(valid_name("cursor-agent"));
        assert!(valid_name("kiro-cli"));
        assert!(valid_name("g++"));
        assert!(!valid_name(""));
        assert!(!valid_name("-rf"));
        assert!(!valid_name("a b"));
        assert!(!valid_name("x;rm"));
        assert!(!valid_name("$(id)"));
        assert!(!valid_name("a'b"));
    }

    #[test]
    fn parses_marked_lines_only() {
        let names = vec!["claude".to_string(), "codex".to_string()];
        let screen = format!(
            "welcome to bash\n{MARK}|claude|/home/u/.local/bin/claude\n{MARK}|nope|/usr/bin/nope\n\
             {MARK}|codex|/opt/my tools/codex\n{MARK}|claude|/usr/bin/claude\n{MARK}-done\n"
        );
        let (found, done) = parse(&screen, &names);
        assert!(done);
        assert_eq!(
            found,
            vec![
                json!({"name": "claude", "path": "/home/u/.local/bin/claude"}),
                json!({"name": "codex", "path": "/opt/my tools/codex"}),
            ]
        );
    }

    #[test]
    fn unfinished_probe_is_partial() {
        let names = vec!["claude".to_string()];
        let (found, done) = parse(&format!("{MARK}|claude|/bin/claude\n"), &names);
        assert!(!done);
        assert_eq!(found.len(), 1);
    }

    #[test]
    fn script_lists_names_and_marks() {
        let s = script(&["claude".into(), "codex".into()]);
        assert!(s.contains("for c in claude codex; do"));
        assert!(s.contains(&format!("{MARK}-done")));
        assert!(s.contains("${SHELL:-/bin/sh}"));
        assert!(s.contains("timeout --foreground 5"));
        assert!(s.contains("sleep 20\n"));
    }
}
