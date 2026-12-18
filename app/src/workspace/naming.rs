//! Automatic session names. A session whose panes are all in one folder is
//! named after that folder (its git root when the host is local); one whose
//! panes are in several folders goes back to the random name the server gave
//! it. A stray pane in the home folder (`~`) is ignored when other panes are
//! in a non-home folder. A name the user picked is never touched.
//!
//! The server doesn't say whether a label is its default or someone's
//! choice, so what we know about each session's name is kept here: the
//! random name it started with, the last name we gave it, and whether the
//! user has taken over. It's saved under `$XDG_STATE_HOME/little-arms/`
//! so a restart doesn't mistake our own names for the user's.

use std::collections::{BTreeMap, BTreeSet, HashSet};
use std::path::PathBuf;
use std::sync::{Mutex, OnceLock};

use serde::{Deserialize, Serialize};

use super::{state_file_path, write_json_atomic};

/// What we know about one session's name.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub(super) struct NameRecord {
    #[serde(default)]
    pub host: String,
    /// The server's random name, to go back to when the panes spread out.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub random: Option<String>,
    /// The last folder name we gave the session.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub auto: Option<String>,
    /// The user named it: leave it alone.
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub manual: bool,
}

#[derive(Serialize)]
struct NamesFileRef<'a> {
    version: u32,
    sessions: &'a BTreeMap<String, NameRecord>,
}

#[derive(Deserialize)]
struct NamesFileOwned {
    #[serde(default)]
    sessions: BTreeMap<String, NameRecord>,
}

pub(super) struct NameStore {
    path: Option<PathBuf>,
    entries: BTreeMap<String, NameRecord>,
}

impl NameStore {
    pub fn load(path: Option<PathBuf>) -> Self {
        let entries = path
            .as_deref()
            .and_then(|p| std::fs::read(p).ok())
            .and_then(|bytes| serde_json::from_slice::<NamesFileOwned>(&bytes).ok())
            .map(|file| file.sessions)
            .unwrap_or_default();
        Self { path, entries }
    }

    pub fn get(&self, session_id: &str) -> NameRecord {
        self.entries.get(session_id).cloned().unwrap_or_default()
    }

    pub fn set(&mut self, host: &str, session_id: &str, mut record: NameRecord) {
        if session_id.is_empty() {
            return;
        }
        record.host = host.to_string();
        if self.entries.get(session_id) == Some(&record) {
            return;
        }
        self.entries.insert(session_id.to_string(), record);
        self.save();
    }

    pub fn remove(&mut self, session_id: &str) {
        if self.entries.remove(session_id).is_some() {
            self.save();
        }
    }

    /// Drop entries belonging to `host` whose sessions no longer exist there.
    pub fn prune_host(&mut self, host: &str, live: &HashSet<&str>) {
        let before = self.entries.len();
        self.entries.retain(|sid, entry| entry.host != host || live.contains(sid.as_str()));
        if self.entries.len() != before {
            self.save();
        }
    }

    fn save(&self) {
        let Some(path) = self.path.as_deref() else { return };
        write_json_atomic(path, &NamesFileRef { version: 1, sessions: &self.entries });
    }
}

static NAMES: OnceLock<Mutex<NameStore>> = OnceLock::new();

pub(super) fn name_store() -> &'static Mutex<NameStore> {
    NAMES.get_or_init(|| Mutex::new(NameStore::load(state_file_path("session-names.json"))))
}

/// Whether a label looks like one of the server's defaults (`amber-basin`).
pub(super) fn is_default_label(label: &str) -> bool {
    let mut parts = label.split('-');
    let ok = |p: Option<&str>| p.is_some_and(|p| !p.is_empty() && p.bytes().all(|b| b.is_ascii_lowercase()));
    ok(parts.next()) && ok(parts.next()) && parts.next().is_none()
}

/// Whether `dir` is a home folder (`home` on a local host; `/root`,
/// `/home/<user>`, or `/Users/<user>` on a remote host).
pub(super) fn is_home_dir(dir: &str, home: Option<&str>) -> bool {
    let dir = dir.trim_end_matches('/');
    if dir.is_empty() {
        return false;
    }
    match home {
        Some(home) => dir == home.trim_end_matches('/'),
        None => {
            let parts: Vec<&str> = dir.split('/').skip(1).collect();
            dir == "/root" || (parts.len() == 2 && matches!(parts[0], "home" | "Users"))
        }
    }
}

/// A folder's name as a session name: its last component, `~` for a home
/// folder. `home` is this computer's home folder, for a local host; on a
/// remote one, `/root`, `/home/<user>` and `/Users/<user>` count as home.
pub(super) fn folder_name(dir: &str, home: Option<&str>) -> String {
    let dir = dir.trim_end_matches('/');
    if dir.is_empty() {
        return "/".into();
    }
    if is_home_dir(dir, home) {
        return "~".into();
    }
    dir.rsplit('/').next().unwrap_or(dir).to_string()
}

/// Whether `label` is `base` or `base N` (N ≥ 2), as we'd number it.
fn numbered(label: &str, base: &str) -> bool {
    if label == base {
        return true;
    }
    label
        .strip_prefix(base)
        .and_then(|rest| rest.strip_prefix(' '))
        .and_then(|n| n.parse::<u32>().ok())
        .is_some_and(|n| n >= 2)
}

/// What to do with a session's name.
#[derive(Debug, PartialEq, Eq)]
pub(super) struct Decision {
    /// The record to keep from now on.
    pub record: NameRecord,
    /// A new label to send, if it should change. Empty asks the server for
    /// a fresh random one.
    pub label: Option<String>,
}

/// Decide a session's name from its current `label`, the distinct folders
/// its panes are in, what we knew about it, and the labels other sessions
/// on the host already have.
pub(super) fn decide(
    label: &str,
    folders: &BTreeSet<String>,
    known: &NameRecord,
    taken: &HashSet<&str>,
    home: Option<&str>,
) -> Decision {
    let mut record = known.clone();
    let keep = |record: NameRecord| Decision { record, label: None };
    if record.manual {
        return keep(record);
    }
    let names: Vec<String> = folders.iter().map(|d| folder_name(d, home)).collect();
    let ours = record.auto.as_deref() == Some(label)
        || record.random.as_deref() == Some(label)
        || names.iter().any(|n| numbered(label, n));
    let fresh_default = is_default_label(label) && record.auto.as_deref() != Some(label);
    if !ours && !fresh_default {
        // Named by someone: from now on it's theirs.
        record.manual = true;
        return keep(record);
    }
    if fresh_default {
        record.random = Some(label.to_string());
    }
    // A stray home-directory shell (for example a tab opened from another Rex
    // client without Little Arms' session-folder cwd) shouldn't override a
    // project session's name. Only treat `~` as the session's folder when
    // every pane is in home.
    let non_home: Vec<String> =
        folders.iter().filter(|d| !is_home_dir(d, home)).map(|d| folder_name(d, home)).collect();
    let effective = if non_home.is_empty() { &names } else { &non_home };
    match effective.as_slice() {
        // Nothing known yet: leave it as it is.
        [] => keep(record),
        [base] => {
            // Already this folder's name (numbered or not), and no other
            // session has it: keep it, so the numbers stay put.
            if numbered(label, base) && !taken.contains(label) {
                record.auto = Some(label.to_string());
                return keep(record);
            }
            let next = (1..)
                .map(|n| if n == 1 { base.clone() } else { format!("{base} {n}") })
                .find(|candidate| !taken.contains(candidate.as_str()))
                .expect("some number is free");
            record.auto = Some(next.clone());
            Decision { record, label: Some(next) }
        }
        _ => {
            if record.random.as_deref() == Some(label) {
                return keep(record);
            }
            let back = record.random.clone().filter(|r| !taken.contains(r.as_str())).unwrap_or_default();
            Decision { record, label: Some(back) }
        }
    }
}

/// The record after the user renames a session here: an empty name gives
/// it back to auto-naming, anything else makes it theirs.
pub(super) fn renamed(known: &NameRecord, label: &str) -> NameRecord {
    if label.trim().is_empty() {
        NameRecord { host: known.host.clone(), ..NameRecord::default() }
    } else {
        NameRecord { manual: true, ..known.clone() }
    }
}

#[cfg(test)]
pub(super) fn test_store(path: &std::path::Path) -> NameStore {
    NameStore::load(Some(path.to_path_buf()))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn set(dirs: &[&str]) -> BTreeSet<String> {
        dirs.iter().map(|d| d.to_string()).collect()
    }

    fn none() -> HashSet<&'static str> {
        HashSet::new()
    }

    #[test]
    fn recognizes_default_labels() {
        assert!(is_default_label("amber-basin"));
        assert!(is_default_label("quiet-meadow"));
        assert!(!is_default_label("amber"));
        assert!(!is_default_label("amber-basin-x"));
        assert!(!is_default_label("Amber-basin"));
        assert!(!is_default_label("work 2"));
        assert!(!is_default_label("-basin"));
    }

    #[test]
    fn names_folders() {
        assert_eq!(folder_name("/home/me/Projects/NasaApp", Some("/home/me")), "NasaApp");
        assert_eq!(folder_name("/home/me/Projects/NasaApp/", Some("/home/me")), "NasaApp");
        assert_eq!(folder_name("/home/me", Some("/home/me")), "~");
        assert_eq!(folder_name("/home/other", Some("/home/me")), "other");
        assert_eq!(folder_name("/", Some("/home/me")), "/");
        // Remote: home folders by shape.
        assert_eq!(folder_name("/home/deploy", None), "~");
        assert_eq!(folder_name("/Users/me", None), "~");
        assert_eq!(folder_name("/root", None), "~");
        assert_eq!(folder_name("/srv/app", None), "app");
    }

    #[test]
    fn one_folder_names_the_session() {
        let d = decide("amber-basin", &set(&["/p/NasaApp"]), &NameRecord::default(), &none(), None);
        assert_eq!(d.label.as_deref(), Some("NasaApp"));
        assert_eq!(d.record.random.as_deref(), Some("amber-basin"));
        assert_eq!(d.record.auto.as_deref(), Some("NasaApp"));
    }

    #[test]
    fn no_known_folder_changes_nothing() {
        let d = decide("amber-basin", &set(&[]), &NameRecord::default(), &none(), None);
        assert_eq!(d.label, None);
        assert_eq!(d.record.random.as_deref(), Some("amber-basin"));
    }

    #[test]
    fn same_folder_elsewhere_is_numbered() {
        let taken: HashSet<&str> = ["NasaApp"].into_iter().collect();
        let d = decide("amber-basin", &set(&["/p/NasaApp"]), &NameRecord::default(), &taken, None);
        assert_eq!(d.label.as_deref(), Some("NasaApp 2"));
        let taken: HashSet<&str> = ["NasaApp", "NasaApp 2"].into_iter().collect();
        let d = decide("amber-basin", &set(&["/p/NasaApp"]), &NameRecord::default(), &taken, None);
        assert_eq!(d.label.as_deref(), Some("NasaApp 3"));
    }

    #[test]
    fn a_numbered_name_stays_put() {
        // The first NasaApp session moved on; this one stays "NasaApp 2".
        let known = NameRecord { random: Some("amber-basin".into()), auto: Some("NasaApp 2".into()), ..Default::default() };
        let d = decide("NasaApp 2", &set(&["/p/NasaApp"]), &known, &none(), None);
        assert_eq!(d.label, None);
    }

    #[test]
    fn moving_folders_renames() {
        let known = NameRecord { random: Some("amber-basin".into()), auto: Some("NasaApp".into()), ..Default::default() };
        let d = decide("NasaApp", &set(&["/p/Other"]), &known, &none(), None);
        assert_eq!(d.label.as_deref(), Some("Other"));
        assert_eq!(d.record.random.as_deref(), Some("amber-basin"));
    }

    #[test]
    fn several_folders_go_back_to_the_random_name() {
        let known = NameRecord { random: Some("amber-basin".into()), auto: Some("NasaApp".into()), ..Default::default() };
        let d = decide("NasaApp", &set(&["/p/NasaApp", "/p/Other"]), &known, &none(), None);
        assert_eq!(d.label.as_deref(), Some("amber-basin"));
        // Already random: nothing to do.
        let d = decide("amber-basin", &set(&["/p/NasaApp", "/p/Other"]), &d.record, &none(), None);
        assert_eq!(d.label, None);
    }

    #[test]
    fn several_folders_without_a_random_name_ask_for_one() {
        // Named after a folder before we knew its random name.
        let d = decide("NasaApp", &set(&["/p/NasaApp", "/p/Other"]), &NameRecord::default(), &none(), None);
        assert_eq!(d.label.as_deref(), Some(""));
    }

    #[test]
    fn home_pane_alongside_project_keeps_project_name() {
        let known = NameRecord {
            random: Some("humming-pine".into()),
            auto: Some("Not-NotebookLM".into()),
            ..Default::default()
        };
        let folders = set(&["/home/me", "/home/me/Projects/Not-NotebookLM"]);
        // A stray `~` tab (e.g. from iPhone Rex) doesn't revert the session name.
        let d = decide("Not-NotebookLM", &folders, &known, &none(), Some("/home/me"));
        assert_eq!(d.label, None);
        assert_eq!(d.record.auto.as_deref(), Some("Not-NotebookLM"));
        // If it had already reverted to the random name, it restores the project name.
        let d = decide("humming-pine", &folders, &known, &none(), Some("/home/me"));
        assert_eq!(d.label.as_deref(), Some("Not-NotebookLM"));
        // Remote host: `/home/<user>` is also treated as home.
        let remote_folders = set(&["/home/deploy", "/srv/app"]);
        let d = decide("floral-ridge", &remote_folders, &NameRecord::default(), &none(), None);
        assert_eq!(d.label.as_deref(), Some("app"));
    }

    #[test]
    fn all_panes_in_home_still_name_home() {
        let d = decide("floral-ridge", &set(&["/home/me"]), &NameRecord::default(), &none(), Some("/home/me"));
        assert_eq!(d.label.as_deref(), Some("~"));
        // Moving one pane into a project upgrades the session from `~` to that project.
        let d = decide(
            "~",
            &set(&["/home/me", "/home/me/Projects/Not-NotebookLM"]),
            &d.record,
            &none(),
            Some("/home/me"),
        );
        assert_eq!(d.label.as_deref(), Some("Not-NotebookLM"));
    }

    #[test]
    fn multiple_projects_with_home_still_revert_to_random() {
        let known = NameRecord {
            random: Some("humming-pine".into()),
            auto: Some("Not-NotebookLM".into()),
            ..Default::default()
        };
        let folders = set(&["/home/me", "/p/Not-NotebookLM", "/p/Other"]);
        let d = decide("Not-NotebookLM", &folders, &known, &none(), Some("/home/me"));
        assert_eq!(d.label.as_deref(), Some("humming-pine"));
    }

    #[test]
    fn a_users_name_is_left_alone() {
        let d = decide("work", &set(&["/p/NasaApp"]), &NameRecord::default(), &none(), None);
        assert_eq!(d.label, None);
        assert!(d.record.manual);
        // Even later, when it would match a folder.
        let d = decide("NasaApp", &set(&["/p/Other"]), &d.record, &none(), None);
        assert_eq!(d.label, None);
    }

    #[test]
    fn renaming_elsewhere_is_noticed() {
        let known = NameRecord { random: Some("amber-basin".into()), auto: Some("NasaApp".into()), ..Default::default() };
        let d = decide("my stuff", &set(&["/p/NasaApp"]), &known, &none(), None);
        assert_eq!(d.label, None);
        assert!(d.record.manual);
    }

    #[test]
    fn clearing_the_name_resumes_auto_naming() {
        let manual = NameRecord { manual: true, random: Some("amber-basin".into()), ..Default::default() };
        let cleared = renamed(&manual, "  ");
        assert!(!cleared.manual);
        assert_eq!(cleared.random, None);
        // The server's fresh random name is taken as the new one.
        let d = decide("quiet-meadow", &set(&["/p/NasaApp"]), &cleared, &none(), None);
        assert_eq!(d.label.as_deref(), Some("NasaApp"));
        assert_eq!(d.record.random.as_deref(), Some("quiet-meadow"));
        assert!(renamed(&cleared, "work").manual);
    }

    #[test]
    fn store_round_trips() {
        let dir = std::env::temp_dir().join(format!("little-arms-names-{}", std::process::id()));
        let path = dir.join("session-names.json");
        let _ = std::fs::remove_file(&path);
        let mut store = test_store(&path);
        store.set("local", "session:1", NameRecord { auto: Some("NasaApp".into()), ..Default::default() });
        store.set("remote", "session:2", NameRecord { manual: true, ..Default::default() });
        let mut reloaded = test_store(&path);
        assert_eq!(reloaded.get("session:1").auto.as_deref(), Some("NasaApp"));
        assert!(reloaded.get("session:2").manual);
        reloaded.prune_host("local", &HashSet::new());
        let pruned = test_store(&path);
        assert_eq!(pruned.get("session:1"), NameRecord::default());
        assert!(pruned.get("session:2").manual);
        let _ = std::fs::remove_dir_all(&dir);
    }
}
