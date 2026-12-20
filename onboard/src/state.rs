//! Persisted on-box state: /etc/nida/onboard/state.json (0600).
//! Legacy token files (/etc/nida/portal_box_token, /etc/vlanit/portal_box_token)
//! stay readable for one cutover release.

use serde::{Deserialize, Serialize};
use std::path::{Path, PathBuf};

pub const DEFAULT_POLL_INTERVAL_SECS: u64 = 300;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Phase {
    New,
    Enrolled,        // token held, bootstrap not (yet) green
    BootstrapReady,  // day-2 pull allowed
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct OnboardState {
    pub phase: Phase,
    #[serde(default)]
    pub box_name: Option<String>,
    #[serde(default)]
    pub box_token: Option<String>,
    #[serde(default)]
    pub agent_url: Option<String>,
    #[serde(default)]
    pub node_key: Option<String>,
    #[serde(default)]
    pub push_url: Option<String>,
    #[serde(default)]
    pub pack_url: Option<String>,
    #[serde(default)]
    pub config_pull: Option<String>,
    #[serde(default)]
    pub state_push: Option<String>,
    #[serde(default)]
    pub mac: Option<String>,
    /// Stable across enrol retries until success; persisted before first POST.
    #[serde(default)]
    pub enrol_request_id: Option<String>,
    #[serde(default)]
    pub applied_rev: u64,
    #[serde(default = "default_poll")]
    pub poll_interval_seconds: u64,
}

fn default_poll() -> u64 { DEFAULT_POLL_INTERVAL_SECS }

impl Default for OnboardState {
    fn default() -> Self {
        Self {
            phase: Phase::New, box_name: None, box_token: None, agent_url: None,
            node_key: None, push_url: None, pack_url: None, config_pull: None,
            state_push: None, mac: None,
            enrol_request_id: None, applied_rev: 0,
            poll_interval_seconds: DEFAULT_POLL_INTERVAL_SECS,
        }
    }
}

impl OnboardState {
    pub fn bootstrap_ready(&self) -> bool { self.phase == Phase::BootstrapReady }
    pub fn token(&self) -> Result<&str, String> {
        self.box_token.as_deref().filter(|s| !s.is_empty())
            .ok_or_else(|| "no box token stored (not enrolled)".into())
    }
    pub fn agent_url(&self) -> Result<&str, String> {
        self.agent_url.as_deref().filter(|s| !s.is_empty())
            .ok_or_else(|| "no agent_url stored (not enrolled)".into())
    }

    pub fn file(dir: &Path) -> PathBuf { dir.join("state.json") }

    pub fn load(dir: &Path) -> OnboardState {
        if let Ok(raw) = std::fs::read_to_string(Self::file(dir)) {
            if let Ok(s) = serde_json::from_str::<OnboardState>(&raw) {
                return s;
            }
        }
        // Legacy cutover: a bare token file from vlanit-enrol / nida token.
        for legacy in ["/etc/nida/portal_box_token", "/etc/vlanit/portal_box_token"] {
            if let Ok(tok) = std::fs::read_to_string(legacy) {
                let tok = tok.trim();
                if !tok.is_empty() {
                    // Only adopt legacy paths outside a test state dir: the
                    // explicit dir is authoritative when it has no state file
                    // only if the caller points at the system dir. Tests use
                    // temp dirs, so gate on the default-dir shape.
                    if dir == Path::new(default_state_dir().as_str()) {
                        let mut s = OnboardState::default();
                        s.phase = Phase::Enrolled;
                        s.box_token = Some(tok.to_string());
                        return s;
                    }
                }
            }
        }
        OnboardState::default()
    }

    pub fn save(&self, dir: &Path) -> Result<(), String> {
        std::fs::create_dir_all(dir)
            .map_err(|e| format!("create {}: {e}", dir.display()))?;
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let _ = std::fs::set_permissions(dir, std::fs::Permissions::from_mode(0o700));
        }
        let tmp = dir.join("state.json.tmp");
        let body = serde_json::to_string_pretty(self).map_err(|e| e.to_string())?;
        std::fs::write(&tmp, body).map_err(|e| format!("write {}: {e}", tmp.display()))?;
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let _ = std::fs::set_permissions(&tmp, std::fs::Permissions::from_mode(0o600));
        }
        std::fs::rename(&tmp, Self::file(dir))
            .map_err(|e| format!("rename state: {e}"))?;
        Ok(())
    }

    /// Bound box name: state, else `box-name` file in the state dir.
    pub fn bound_box_name(&self, dir: &Path) -> Option<String> {
        if let Some(n) = &self.box_name {
            if !n.is_empty() { return Some(n.clone()); }
        }
        std::fs::read_to_string(dir.join("box-name")).ok()
            .map(|s| s.trim().to_string()).filter(|s| !s.is_empty())
    }
}

/// Installer skip marker: first boot does not require enrol.
pub fn skip_file(dir: &Path) -> PathBuf { dir.join("skipped") }

pub fn write_skip(dir: &Path) -> Result<(), String> {
    std::fs::create_dir_all(dir).map_err(|e| format!("create {}: {e}", dir.display()))?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let _ = std::fs::set_permissions(dir, std::fs::Permissions::from_mode(0o700));
    }
    let path = skip_file(dir);
    std::fs::write(&path, "skipped\n").map_err(|e| format!("write {}: {e}", path.display()))?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let _ = std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600));
    }
    let _ = std::fs::remove_file(dir.join("wanted"));
    Ok(())
}

pub fn clear_skip(dir: &Path) {
    let _ = std::fs::remove_file(skip_file(dir));
    let _ = std::fs::remove_file(dir.join("wanted"));
}

pub fn is_skipped(dir: &Path) -> bool {
    skip_file(dir).is_file()
}

/// NIDA_ONBOARD_DIR wins; legacy VLANIT_ONBOARD_DIR one release; else the
/// Nida system path.
pub fn default_state_dir() -> String {
    std::env::var("NIDA_ONBOARD_DIR").ok()
        .filter(|s| !s.is_empty())
        .or_else(|| std::env::var("VLANIT_ONBOARD_DIR").ok().filter(|s| !s.is_empty()))
        .unwrap_or_else(|| "/etc/nida/onboard".into())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tmp(tag: &str) -> PathBuf {
        let d = std::env::temp_dir().join(format!("nida-onboard-test-{tag}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&d);
        d
    }

    #[test]
    fn save_load_roundtrip() {
        let dir = tmp("roundtrip");
        let mut s = OnboardState::default();
        s.phase = Phase::Enrolled;
        s.box_token = Some("tok".into());
        s.applied_rev = 7;
        s.save(&dir).unwrap();
        let back = OnboardState::load(&dir);
        assert_eq!(back.box_token.as_deref(), Some("tok"));
        assert_eq!(back.applied_rev, 7);
        assert_eq!(back.poll_interval_seconds, 300); // default steady poll
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let mode = std::fs::metadata(OnboardState::file(&dir)).unwrap().permissions().mode();
            assert_eq!(mode & 0o777, 0o600);
        }
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn bound_name_from_file() {
        let dir = tmp("bound");
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(dir.join("box-name"), "acme01\n").unwrap();
        assert_eq!(OnboardState::default().bound_box_name(&dir).as_deref(), Some("acme01"));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn skip_marker_roundtrip() {
        let dir = tmp("skip");
        write_skip(&dir).unwrap();
        assert!(is_skipped(&dir));
        clear_skip(&dir);
        assert!(!is_skipped(&dir));
        let _ = std::fs::remove_dir_all(&dir);
    }
}
