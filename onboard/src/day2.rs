//! Day-2 desired-state loop: GET /agent/config?have=<rev> -> verify sig ->
//! apply -> POST /agent/state. First pull is immediate after bootstrap-ready;
//! steady poll uses the effective interval (default 300 s, portal override
//! on this channel wins, no re-bootstrap); failures retry after ~10 s and
//! never roll back enrol/WG. Time is data here: callers sleep `delay`.

use crate::contracts::*;
use crate::enrol::state_report;
use crate::state::OnboardState;
use crate::transport::Transport;
use base64::{engine::general_purpose::STANDARD as B64, Engine};
use ed25519_dalek::{Signature, Verifier, VerifyingKey};
use serde_json::{Map, Value};
use std::collections::BTreeMap;
use std::time::Duration;

pub const RETRY_DELAY: Duration = Duration::from_secs(10);
pub const FIRST_PULL_DELAY: Duration = Duration::ZERO;

// ---- signed document -------------------------------------------------------

#[derive(Debug, Clone)]
pub struct SignedDoc {
    pub raw: Value,
    pub rev: u64,
    pub sig: Option<String>,
    pub key_id: Option<String>,
    pub doc: Value,
}

impl SignedDoc {
    pub fn parse(body: &str) -> Result<Self, String> {
        let raw: Value = serde_json::from_str(body)
            .map_err(|e| format!("bad desired-state JSON: {e}"))?;
        let rev = raw.get("rev").and_then(Value::as_u64)
            .ok_or("desired-state missing rev")?;
        let doc = raw.get("doc").cloned()
            .ok_or("desired-state missing doc")?;
        Ok(Self {
            sig: raw.get("sig").and_then(Value::as_str).map(str::to_string),
            key_id: raw.get("key_id").and_then(Value::as_str).map(str::to_string),
            raw, rev, doc,
        })
    }

    /// Poll override: portal writes `doc.agent.poll_interval_seconds`.
    /// Top-level or `doc.poll_interval_seconds` still accepted. Absent/invalid
    /// -> None (keep current interval).
    pub fn poll_interval_override(&self) -> Option<u64> {
        let pick = |v: &Value| v.get("poll_interval_seconds").and_then(Value::as_u64)
            .filter(|n| *n > 0);
        pick(&self.raw)
            .or_else(|| pick(&self.doc))
            .or_else(|| self.doc.get("agent").and_then(pick))
    }

    /// The exact payload the portal signs (boxconfig.signed_payload):
    /// {box, rev, issued_at, key_id, doc} — sig and adjacent fields excluded.
    pub fn signed_payload(&self) -> Value {
        let mut m = Map::new();
        for k in ["box", "rev", "issued_at", "key_id", "doc"] {
            if let Some(v) = self.raw.get(k) {
                m.insert(k.to_string(), v.clone());
            }
        }
        Value::Object(m)
    }
}

/// Canonical JSON matching the portal: keys sorted, ","/":" separators,
/// non-ASCII unescaped, UTF-8 (boxconfig.canonical).
pub fn canonical_json(v: &Value) -> String {
    match v {
        Value::Null => "null".into(),
        Value::Bool(b) => b.to_string(),
        Value::Number(n) => n.to_string(),
        Value::String(s) => serde_json::to_string(s).unwrap_or_default(),
        Value::Array(items) => format!("[{}]",
            items.iter().map(canonical_json).collect::<Vec<_>>().join(",")),
        Value::Object(map) => {
            let mut pairs: Vec<(&String, &Value)> = map.iter().collect();
            pairs.sort_by(|a, b| a.0.cmp(b.0));
            format!("{{{}}}", pairs.iter()
                .map(|(k, val)| format!("{}:{}", serde_json::to_string(k).unwrap(), canonical_json(val)))
                .collect::<Vec<_>>().join(","))
        }
    }
}

// ---- signature verifier -----------------------------------------------------

pub trait SignatureVerifier {
    /// Always called. Missing sig/key_id, unknown key, or bad signature: do not apply.
    fn verify(&self, doc: &SignedDoc) -> Result<(), String>;
}

/// Ed25519 against pinned public keys (base64 raw 32 B, per key_id) —
/// the portal's boxconfig scheme. Keys are pinned on the box at install.
/// `require` off (default): no pinned key means the document is accepted
/// on the already authenticated day-2 channel. `require` on: no key rejects.
pub struct Ed25519Verifier {
    pub keys_b64: BTreeMap<String, String>,
    pub require: bool,
}

/// Marker that turns the optional key pin back into a hard requirement.
pub const PORTAL_KEY_REQUIRED_FILE: &str = "/etc/nida/onboard/portal-key-required";

/// Strict pin: env `NIDA_PORTAL_KEY_REQUIRED=1` or the marker file.
pub fn portal_key_required() -> bool {
    match std::env::var("NIDA_PORTAL_KEY_REQUIRED") {
        Ok(v) if matches!(v.trim(), "1" | "true" | "yes") => return true,
        Ok(v) if matches!(v.trim(), "0" | "false" | "no") => return false,
        _ => {}
    }
    std::path::Path::new(PORTAL_KEY_REQUIRED_FILE).is_file()
}

/// The portal's public signing keys on the image. The answer `connected`
/// carries none, so on the new path this file is the only source.
pub const IMAGE_KEYS_FILE: &str = "/usr/share/nida/portal-signing-keys.json";

/// The first file that names a key id wins: the image is read before the
/// state folder, where the old enrol path keeps the keys of its pack.
pub fn load_pinned_keys(files: &[std::path::PathBuf]) -> Ed25519Verifier {
    let mut keys_b64 = BTreeMap::new();
    for f in files {
        if !f.exists() {
            continue;
        }
        let Ok(raw) = std::fs::read_to_string(f) else {
            return Ed25519Verifier { keys_b64: BTreeMap::new(), require: true };
        };
        let Ok(map) = serde_json::from_str::<BTreeMap<String, String>>(&raw) else {
            return Ed25519Verifier { keys_b64: BTreeMap::new(), require: true };
        };
        for (id, key) in map {
            keys_b64.entry(id).or_insert(key);
        }
    }
    Ed25519Verifier { keys_b64, require: false }
}

impl SignatureVerifier for Ed25519Verifier {
    fn verify(&self, doc: &SignedDoc) -> Result<(), String> {
        if self.keys_b64.is_empty() {
            if self.require {
                return Err("no pinned key".into());
            }
            return Ok(());
        }
        let sig_b64 = doc.sig.as_deref().ok_or("signed doc without sig")?;
        let key_id = doc.key_id.as_deref().ok_or("signed doc without key_id")?;
        let pub_b64 = self.keys_b64.get(key_id)
            .ok_or_else(|| format!("no pinned key for key_id {key_id:?}"))?;
        let pub_raw = B64.decode(pub_b64).map_err(|e| format!("bad pinned key: {e}"))?;
        let pub_arr: &[u8; 32] = pub_raw.as_slice().try_into()
            .map_err(|_| "pinned key is not 32 bytes".to_string())?;
        let key = VerifyingKey::from_bytes(pub_arr).map_err(|e| e.to_string())?;
        let sig_raw = B64.decode(sig_b64).map_err(|e| format!("bad sig encoding: {e}"))?;
        let sig = Signature::from_bytes(&sig_raw.try_into()
            .map_err(|_| "signature is not 64 bytes".to_string())?);
        let bytes = canonical_json(&doc.signed_payload());
        key.verify(bytes.as_bytes(), &sig).map_err(|_| "desired-state signature mismatch".into())
    }
}

// ---- applier ----------------------------------------------------------------

pub trait Day2Applier {
    /// Apply the signed doc's `doc` object. Must be idempotent: a failed
    /// state POST re-delivers the same revision on the next poll.
    fn apply(&self, doc: &Value) -> Result<(), String>;
}

/// On-box applier: MikoPBX apply is not shipped yet. Writing
/// `desired-state.json` is a cache, not apply — `apply` MUST fail so the
/// portal never receives `applied` for a file nobody consumes.
pub struct FileDay2Applier {
    pub state_dir: std::path::PathBuf,
}

impl Day2Applier for FileDay2Applier {
    fn apply(&self, doc: &Value) -> Result<(), String> {
        std::fs::create_dir_all(&self.state_dir)
            .map_err(|e| format!("create {}: {e}", self.state_dir.display()))?;
        std::fs::write(self.state_dir.join("desired-state.json"), doc.to_string())
            .map_err(|e| format!("write desired-state.json: {e}"))?;
        Err("desired-state is stored but not applied to the PBX yet".into())
    }
}

/// `day2 --loop` waits here until bootstrap finishes. A oneshot CLI still
/// errors immediately. Waiting in-process keeps systemd from restarting
/// the unit every 10 s while the pack is late.
pub fn wait_until_ready(
    state: &mut OnboardState,
    mut reload: impl FnMut() -> OnboardState,
    sleeper: &dyn crate::transport::Sleeper,
    looping: bool,
) -> Result<(), String> {
    if state.bootstrap_ready() {
        return Ok(());
    }
    if !looping {
        return Err("not bootstrap-ready: run `nida-onboard enrol` or `nida-onboard bootstrap` first".into());
    }
    loop {
        sleeper.sleep(RETRY_DELAY);
        *state = reload();
        if state.bootstrap_ready() {
            return Ok(());
        }
    }
}

// ---- poller ------------------------------------------------------------------

#[derive(Debug, Clone, PartialEq)]
pub enum PollOutcome {
    UpToDate,
    Applied { rev: u64 },
}

impl PollOutcome {
    /// Steady-state delay after a successful poll: effective interval.
    pub fn delay(&self, state: &OnboardState) -> Duration {
        Duration::from_secs(state.poll_interval_seconds)
    }
}

#[derive(Debug, Clone, PartialEq)]
pub enum PollError {
    /// Day-2 pull attempted before bootstrap-ready. No request was made.
    NotReady,
    Retryable(String),
}

impl PollError {
    pub fn delay(&self) -> Duration {
        match self {
            PollError::Retryable(_) => RETRY_DELAY,
            PollError::NotReady => RETRY_DELAY,
        }
    }
}

impl std::fmt::Display for PollError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            PollError::NotReady => write!(f, "day-2 pull before bootstrap-ready"),
            PollError::Retryable(m) => write!(f, "desired-state pull failed (retry): {m}"),
        }
    }
}

/// The tunnel's interface, as the kernel names it.
pub const TUNNEL_LINK: &str = "/sys/class/net/wg-box";

/// The hub is asked over plain http, because the tunnel encrypts. Without the
/// tunnel the same request would carry the token through the office network.
pub fn would_leave_the_tunnel(state: &OnboardState, link: &std::path::Path) -> bool {
    let plain = state.agent_url.as_deref().is_some_and(|u| u.trim().to_ascii_lowercase().starts_with("http://"));
    if !plain {
        return false;
    }
    // IFF_UP (0x1): link node may exist while interface is down. Unreadable flags -> do not leak token.
    let flags = std::fs::read_to_string(link.join("flags"))
        .ok()
        .and_then(|s| u32::from_str_radix(s.trim().trim_start_matches("0x"), 16).ok());
    match flags {
        Some(f) => f & 0x1 == 0,
        None => true,
    }
}

/// A token the portal refuses is not asked again every ten seconds: the edge was
/// disconnected there, and that lasts until a person connects it again.
pub fn delay_after(e: &PollError, state: &OnboardState) -> Duration {
    match e {
        PollError::Retryable(m) if m.contains("/agent/config HTTP 401") => Duration::from_secs(state.poll_interval_seconds).max(RETRY_DELAY),
        _ => e.delay(),
    }
}

pub struct Day2Poller<'a> {
    pub transport: &'a dyn Transport,
    pub verifier: &'a dyn SignatureVerifier,
    pub applier: &'a dyn Day2Applier,
}

impl<'a> Day2Poller<'a> {
    fn config_url(&self, state: &OnboardState) -> Result<String, PollError> {
        let base = state.agent_url().map_err(PollError::Retryable)?;
        let path = state.config_pull.as_deref()
            .filter(|s| !s.is_empty()).unwrap_or(DEFAULT_CONFIG_PULL);
        Ok(format!("{}?have={}", join_url(base, path), state.applied_rev))
    }

    /// One poll. Success advances `applied_rev` only after apply + state
    /// POST; failure leaves enrol/WG/bootstrap untouched (no rollback).
    pub fn poll_once(&self, state: &mut OnboardState) -> Result<PollOutcome, PollError> {
        if !state.bootstrap_ready() {
            return Err(PollError::NotReady);
        }
        let token = state.token().map_err(PollError::Retryable)?.to_string();
        let url = self.config_url(state)?;
        let reply = self.transport.get(&url, Some(&token))
            .map_err(|e| PollError::Retryable(e.to_string()))?;
        if reply.status == 204 {
            return Ok(PollOutcome::UpToDate);
        }
        if reply.status != 200 {
            return Err(PollError::Retryable(format!(
                "GET /agent/config HTTP {}: {}", reply.status,
                reply.body.trim().chars().take(200).collect::<String>())));
        }
        let signed = SignedDoc::parse(&reply.body).map_err(PollError::Retryable)?;
        self.verifier.verify(&signed).map_err(PollError::Retryable)?;
        if let Some(secs) = signed.poll_interval_override() {
            state.poll_interval_seconds = secs; // no re-bootstrap (5.2.13)
        }
        if signed.rev <= state.applied_rev {
            return Ok(PollOutcome::UpToDate);
        }
        let state_url = join_url(state.agent_url().map_err(PollError::Retryable)?,
            state.state_push.as_deref().filter(|s| !s.is_empty()).unwrap_or(DEFAULT_STATE_PUSH));
        match self.applier.apply(&signed.doc) {
            Ok(()) => {}
            Err(msg) => {
                let _ = self.transport.post_json(&state_url, Some(&token),
                    &state_report(signed.rev, "failed", &msg));
                return Err(PollError::Retryable(format!("apply rev {} failed: {msg}", signed.rev)));
            }
        }
        match self.transport.post_json(&state_url, Some(&token),
                &state_report(signed.rev, "applied", "")) {
            Ok(r) if (200..300).contains(&r.status) => {
                state.applied_rev = signed.rev;
                Ok(PollOutcome::Applied { rev: signed.rev })
            }
            Ok(r) => Err(PollError::Retryable(format!(
                "POST /agent/state HTTP {} (rev not advanced)", r.status))),
            Err(e) => Err(PollError::Retryable(format!(
                "POST /agent/state failed: {e} (rev not advanced)"))),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::transport::fakes::{FakeSleeper, FakeTransport};
    use crate::transport::Reply;
    use std::cell::RefCell;

    struct AcceptAll;
    impl SignatureVerifier for AcceptAll {
        fn verify(&self, _d: &SignedDoc) -> Result<(), String> { Ok(()) }
    }
    struct Recorder { docs: RefCell<Vec<Value>>, fail: bool }
    impl Day2Applier for Recorder {
        fn apply(&self, doc: &Value) -> Result<(), String> {
            self.docs.borrow_mut().push(doc.clone());
            if self.fail { Err("apply boom".into()) } else { Ok(()) }
        }
    }

    fn ready_state() -> OnboardState {
        let mut s = OnboardState::default();
        s.phase = crate::state::Phase::BootstrapReady;
        s.box_token = Some("tok".into());
        s.agent_url = Some("https://agent.example.internal/".into());
        s
    }
    fn signed_body(rev: u64, extra: &str) -> String {
        format!(r#"{{"box":"acme01","rev":{rev},"issued_at":"2026-12-19T00:00:00Z",
            "key_id":"k1","doc":{{"schema":1,"port_base":1,"sims":[]}}{extra},
            "sig":"Zm9v"}}"#)
    }
    fn poller<'x>(t: &'x FakeTransport, a: &'x Recorder) -> Day2Poller<'x> {
        Day2Poller { transport: t, verifier: &AcceptAll, applier: a }
    }

    #[test]
    fn no_plain_request_without_the_tunnel() {
        let dir = std::env::temp_dir().join(format!("nida-link-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let mut s = ready_state();
        s.agent_url = Some("http://10.96.0.1:8781".into());
        let link = dir.join("wg-box");
        assert!(would_leave_the_tunnel(&s, &link)); // link absent
        std::fs::create_dir_all(&link).unwrap();
        std::fs::write(link.join("flags"), "0x1003\n").unwrap();
        assert!(!would_leave_the_tunnel(&s, &link)); // link exists and is UP (IFF_UP)
        std::fs::write(link.join("flags"), "0x1002\n").unwrap();
        assert!(would_leave_the_tunnel(&s, &link)); // link exists but is DOWN
        s.agent_url = Some("https://agent.example.internal/".into());
        assert!(!would_leave_the_tunnel(&s, &dir.join("wg-box"))); // encrypted by itself
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn a_refused_token_waits_the_steady_interval() {
        let t = FakeTransport::new(vec![
            Ok(Reply { status: 401, body: String::new(), retry_after: None }),
            Ok(Reply { status: 500, body: String::new(), retry_after: None }),
        ]);
        let a = Recorder { docs: RefCell::new(vec![]), fail: false };
        let mut s = ready_state();
        s.poll_interval_seconds = 300;
        let e = poller(&t, &a).poll_once(&mut s).unwrap_err();
        assert_eq!(delay_after(&e, &s), Duration::from_secs(300));
        let e = poller(&t, &a).poll_once(&mut s).unwrap_err();
        assert_eq!(delay_after(&e, &s), RETRY_DELAY);
    }

    #[test]
    fn no_pull_before_bootstrap_ready() { // 5.2.7
        let t = FakeTransport::new(vec![]);
        let a = Recorder { docs: RefCell::new(vec![]), fail: false };
        let mut s = OnboardState::default(); // Phase::New, tokenless
        s.phase = crate::state::Phase::Enrolled;
        s.box_token = Some("tok".into());
        s.agent_url = Some("https://a/".into());
        assert_eq!(poller(&t, &a).poll_once(&mut s), Err(PollError::NotReady));
        assert!(t.requests.borrow().is_empty()); // /agent/config never touched
    }

    #[test]
    fn first_pull_immediate_with_have_zero() { // 5.2.8
        assert_eq!(FIRST_PULL_DELAY, Duration::ZERO);
        let t = FakeTransport::new(vec![Ok(Reply { status: 204, body: String::new(), retry_after: None })]);
        let a = Recorder { docs: RefCell::new(vec![]), fail: false };
        let mut s = ready_state();
        poller(&t, &a).poll_once(&mut s).unwrap();
        let reqs = t.requests.borrow();
        assert_eq!(reqs.len(), 1);
        assert_eq!(reqs[0].url, "https://agent.example.internal/agent/config?have=0");
        assert_eq!(reqs[0].bearer.as_deref(), Some("tok"));
    }

    #[test]
    fn newer_rev_applies_and_reports_state() { // 5.2.9
        let t = FakeTransport::new(vec![
            FakeTransport::ok_json(200, &signed_body(3, "")),
            FakeTransport::ok_json(200, r#"{"ok":true}"#),
        ]);
        let a = Recorder { docs: RefCell::new(vec![]), fail: false };
        let mut s = ready_state();
        let out = poller(&t, &a).poll_once(&mut s).unwrap();
        assert_eq!(out, PollOutcome::Applied { rev: 3 });
        assert_eq!(a.docs.borrow().len(), 1);
        assert_eq!(s.applied_rev, 3);
        let reqs = t.requests.borrow();
        assert_eq!(reqs[1].method, "POST");
        assert!(reqs[1].url.ends_with("/agent/state"), "{}", reqs[1].url);
        let body = reqs[1].body.clone().unwrap();
        assert_eq!(body["rev"], 3);
        assert_eq!(body["status"], "applied");
    }

    #[test]
    fn up_to_date_204_stays_ready() { // 5.2.10
        let t = FakeTransport::new(vec![Ok(Reply { status: 204, body: String::new(), retry_after: None })]);
        let a = Recorder { docs: RefCell::new(vec![]), fail: false };
        let mut s = ready_state();
        s.applied_rev = 5;
        assert_eq!(poller(&t, &a).poll_once(&mut s).unwrap(), PollOutcome::UpToDate);
        assert!(s.bootstrap_ready());
        assert_eq!(s.applied_rev, 5);
    }

    #[test]
    fn error_retries_in_10s_without_rollback() { // 5.2.11
        let t = FakeTransport::new(vec![FakeTransport::ok_json(500, "boom")]);
        let a = Recorder { docs: RefCell::new(vec![]), fail: false };
        let mut s = ready_state();
        let e = poller(&t, &a).poll_once(&mut s).unwrap_err();
        assert!(matches!(e, PollError::Retryable(_)));
        assert_eq!(e.delay(), Duration::from_secs(10));
        assert!(s.bootstrap_ready()); // bootstrap stays green
        assert_eq!(s.applied_rev, 0);
        assert!(a.docs.borrow().is_empty());
    }

    #[test]
    fn steady_poll_default_300() { // 5.2.12
        let s = ready_state();
        assert_eq!(s.poll_interval_seconds, 300);
        assert_eq!(PollOutcome::UpToDate.delay(&s), Duration::from_secs(300));
    }

    #[test]
    fn poll_override_from_day2_channel() { // 5.2.13
        let t = FakeTransport::new(vec![
            FakeTransport::ok_json(200, &signed_body(1, r#","poll_interval_seconds":60"#)),
            FakeTransport::ok_json(200, r#"{"ok":true}"#),
        ]);
        let a = Recorder { docs: RefCell::new(vec![]), fail: false };
        let mut s = ready_state();
        let out = poller(&t, &a).poll_once(&mut s).unwrap();
        assert_eq!(s.poll_interval_seconds, 60);
        assert_eq!(out.delay(&s), Duration::from_secs(60)); // no re-bootstrap needed
    }

    #[test]
    fn poll_override_from_portal_doc_agent() { // portal writes doc.agent.poll_interval_seconds
        let body = r#"{"box":"acme01","rev":1,"issued_at":"2026-12-19T00:00:00Z",
            "key_id":"k1","doc":{"schema":1,"sims":[],"agent":{"poll_interval_seconds":90}},
            "sig":"Zm9v"}"#;
        let t = FakeTransport::new(vec![
            FakeTransport::ok_json(200, body),
            FakeTransport::ok_json(200, r#"{"ok":true}"#),
        ]);
        let a = Recorder { docs: RefCell::new(vec![]), fail: false };
        let mut s = ready_state();
        let out = poller(&t, &a).poll_once(&mut s).unwrap();
        assert_eq!(s.poll_interval_seconds, 90);
        assert_eq!(out.delay(&s), Duration::from_secs(90));
    }

    #[test]
    fn apply_failure_reports_failed_and_keeps_rev() {
        let t = FakeTransport::new(vec![
            FakeTransport::ok_json(200, &signed_body(2, "")),
            FakeTransport::ok_json(200, r#"{"ok":true}"#),
        ]);
        let a = Recorder { docs: RefCell::new(vec![]), fail: true };
        let mut s = ready_state();
        let e = poller(&t, &a).poll_once(&mut s).unwrap_err();
        assert!(matches!(e, PollError::Retryable(_)));
        assert_eq!(s.applied_rev, 0);
        let reqs = t.requests.borrow();
        assert_eq!(reqs[1].body.clone().unwrap()["status"], "failed");
    }

    #[test]
    fn canonical_matches_portal_shape() {
        let v: Value = serde_json::from_str(r#"{"b":1,"a":{"y":[1,true,null],"x":"é"}}"#).unwrap();
        assert_eq!(canonical_json(&v), "{\"a\":{\"x\":\"é\",\"y\":[1,true,null]},\"b\":1}");
    }

    #[test]
    fn keys_of_the_image_come_first() {
        let dir = std::env::temp_dir().join(format!("nida-keys-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let (image, own) = (dir.join("image.json"), dir.join("own.json"));
        std::fs::write(&image, r#"{"k1":"from-image"}"#).unwrap();
        assert_eq!(load_pinned_keys(&[image.clone(), own.clone()]).keys_b64["k1"], "from-image");
        std::fs::write(&own, r#"{"k1":"from-pack","k2":"second"}"#).unwrap();
        let v = load_pinned_keys(&[image.clone(), own.clone()]);
        assert_eq!(v.keys_b64["k1"], "from-image");
        assert_eq!(v.keys_b64["k2"], "second");
        std::fs::write(&image, "not json").unwrap();
        let only = dir.join("only.json");
        std::fs::write(&only, "not json").unwrap();
        let broken = load_pinned_keys(&[only]);
        let unsigned = SignedDoc::parse(
            r#"{"box":"acme01","rev":1,"issued_at":"2026-12-19T00:00:00Z","doc":{"schema":1}}"#,
        )
        .unwrap();
        assert!(
            broken.verify(&unsigned).is_err(),
            "corrupt key file must not look like a missing pin"
        );
        assert!(
            load_pinned_keys(&[image, own]).verify(&unsigned).is_err(),
            "corrupt image key file must not fall through to the pack"
        );
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn ed25519_verify_accepts_good_rejects_tampered() {
        use ed25519_dalek::{Signer, SigningKey};
        let sk = SigningKey::from_bytes(&[7u8; 32]);
        let pk_b64 = B64.encode(sk.verifying_key().to_bytes());
        let mut keys = BTreeMap::new();
        keys.insert("k1".to_string(), pk_b64);
        let verifier = Ed25519Verifier { keys_b64: keys, require: true };

        let payload: Value = serde_json::json!({
            "box": "acme01", "rev": 4, "issued_at": "2026-12-19T00:00:00Z",
            "key_id": "k1", "doc": {"schema": 1, "sims": []}});
        let sig = B64.encode(sk.sign(canonical_json(&payload).as_bytes()).to_bytes());
        let mut body = payload.as_object().unwrap().clone();
        body.insert("sig".into(), Value::String(sig));
        let doc = SignedDoc::parse(&Value::Object(body).to_string()).unwrap();
        verifier.verify(&doc).unwrap();

        // Tamper with the doc after signing: must fail (5.2.9 wiring).
        let mut tampered: Value = serde_json::from_str(&doc.raw.to_string()).unwrap();
        tampered["doc"]["sims"] = serde_json::json!([{"port": 1}]);
        let tdoc = SignedDoc::parse(&tampered.to_string()).unwrap();
        assert!(verifier.verify(&tdoc).is_err());
        // Unknown key_id must fail closed.
        let mut bad_key: Value = serde_json::from_str(&doc.raw.to_string()).unwrap();
        bad_key["key_id"] = Value::String("k9".into());
        assert!(verifier.verify(&SignedDoc::parse(&bad_key.to_string()).unwrap()).is_err());
        // Unsigned document must fail closed.
        let unsigned = SignedDoc::parse(r#"{"box":"acme01","rev":4,"doc":{"schema":1},"key_id":"k1"}"#).unwrap();
        assert!(verifier.verify(&unsigned).is_err());
    }

    #[test]
    fn unsigned_day2_is_not_applied() {
        let t = FakeTransport::new(vec![
            FakeTransport::ok_json(200, r#"{"box":"acme01","rev":1,"key_id":"k1","doc":{"schema":1}}"#),
        ]);
        let a = Recorder { docs: RefCell::new(vec![]), fail: false };
        let mut s = ready_state();
        let v = Ed25519Verifier { keys_b64: BTreeMap::new(), require: true };
        let poller = Day2Poller { transport: &t, verifier: &v, applier: &a };
        let e = poller.poll_once(&mut s).unwrap_err();
        assert!(matches!(e, PollError::Retryable(_)));
        assert!(a.docs.borrow().is_empty());
        assert_eq!(s.applied_rev, 0);
    }

    #[test]
    fn optional_pin_accepts_unsigned_when_no_key() {
        let t = FakeTransport::new(vec![
            FakeTransport::ok_json(200, r#"{"box":"acme01","rev":1,"key_id":"k1","doc":{"schema":1}}"#),
            FakeTransport::ok_json(200, r#"{"ok":true}"#),
        ]);
        let a = Recorder { docs: RefCell::new(vec![]), fail: false };
        let mut s = ready_state();
        let v = Ed25519Verifier { keys_b64: BTreeMap::new(), require: false };
        let poller = Day2Poller { transport: &t, verifier: &v, applier: &a };
        let out = poller.poll_once(&mut s).unwrap();
        assert!(matches!(out, PollOutcome::Applied { rev: 1 }));
        assert_eq!(a.docs.borrow().len(), 1);
        assert_eq!(s.applied_rev, 1);
    }

    #[test]
    fn pinned_key_still_rejects_unsigned_when_optional() {
        use ed25519_dalek::SigningKey;
        let sk = SigningKey::from_bytes(&[7u8; 32]);
        let mut keys = BTreeMap::new();
        keys.insert("k1".to_string(), B64.encode(sk.verifying_key().to_bytes()));
        let v = Ed25519Verifier { keys_b64: keys, require: false };
        let unsigned = SignedDoc::parse(r#"{"box":"acme01","rev":4,"doc":{"schema":1},"key_id":"k1"}"#).unwrap();
        assert!(v.verify(&unsigned).is_err());
    }

    #[test]
    fn file_applier_write_is_not_applied() {
        let dir = std::env::temp_dir().join(format!(
            "nida-onboard-day2-file-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let t = FakeTransport::new(vec![
            FakeTransport::ok_json(200, &signed_body(4, "")),
            FakeTransport::ok_json(200, r#"{"ok":true}"#),
        ]);
        let a = FileDay2Applier { state_dir: dir.clone() };
        let mut s = ready_state();
        let poller = Day2Poller { transport: &t, verifier: &AcceptAll, applier: &a };
        let e = poller.poll_once(&mut s).unwrap_err();
        assert!(matches!(e, PollError::Retryable(_)), "{e}");
        assert_eq!(s.applied_rev, 0);
        let reqs = t.requests.borrow();
        assert_eq!(reqs.len(), 2);
        assert_eq!(reqs[1].method, "POST");
        let body = reqs[1].body.clone().unwrap();
        assert_eq!(body["status"], "failed");
        assert_ne!(body["status"], "applied");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn loop_waits_until_bootstrap_ready() {
        let sleeper = FakeSleeper::default();
        let n = RefCell::new(0u32);
        let mut state = OnboardState::default();
        state.phase = crate::state::Phase::Enrolled;
        wait_until_ready(&mut state, || {
            let mut i = n.borrow_mut();
            *i += 1;
            let mut s = OnboardState::default();
            s.phase = if *i >= 2 {
                crate::state::Phase::BootstrapReady
            } else {
                crate::state::Phase::Enrolled
            };
            s
        }, &sleeper, true).unwrap();
        assert!(state.bootstrap_ready());
        assert_eq!(sleeper.sleeps.borrow().as_slice(), &[RETRY_DELAY, RETRY_DELAY]);
        assert_eq!(*n.borrow(), 2);
    }

    #[test]
    fn once_mode_does_not_wait_when_not_ready() {
        let sleeper = FakeSleeper::default();
        let mut state = OnboardState::default();
        state.phase = crate::state::Phase::Enrolled;
        let e = wait_until_ready(&mut state, || panic!("must not reload"), &sleeper, false)
            .unwrap_err();
        assert!(e.contains("not bootstrap-ready"), "{e}");
        assert!(sleeper.sleeps.borrow().is_empty());
    }
}
