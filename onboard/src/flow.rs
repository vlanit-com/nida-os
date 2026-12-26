//! Orchestration: enrol -> store token -> automatic bootstrap -> ready.
//! Day-2 polling lives in day2.rs and is gated on BootstrapReady.

use crate::bootstrap::*;
use crate::contracts::*;
use crate::enrol::*;
use crate::state::{OnboardState, Phase};
use crate::tpm::{self, Tpm};
use crate::transport::{Sleeper, Transport};
use crate::wgkey;
use std::path::Path;

/// Enrol, persist everything the portal answered, then bootstrap right away
/// (no second installer action, 5.2.3). On any bootstrap failure the state
/// stays Enrolled with the token intact, so `bootstrap` can retry later.
pub fn enrol_and_bootstrap(
    state: &mut OnboardState,
    dir: &Path,
    transport: &dyn Transport,
    portal_url: &str,
    form: &EnrolForm,
    bound: &BoundBoxName,
    sleeper: &dyn Sleeper,
    executor: &mut dyn StepExecutor,
    tpm: &dyn Tpm,
) -> Result<(), String> {
    if !tpm.usable() {
        return Err("TPM 2.0 is not usable: enrol will not store a box token in the clear".into());
    }
    let keys = ensure_wg_keys(state, dir, tpm)?;
    let request_id = match &state.enrol_request_id {
        Some(id) => id.clone(),
        None => {
            let id = new_request_id();
            state.enrol_request_id = Some(id.clone());
            state.save(dir)?; // persisted BEFORE the first POST: retries reuse it
            id
        }
    };
    let req = build_request(form, bound, request_id, &keys.public_b64)?;
    let resp = enrol_with_retry(transport, portal_url, &req, sleeper, ENROL_MAX_ATTEMPTS)
        .map_err(|e| e.to_string())?;

    let (push_url, pack_url) = (resp.push_url(), resp.pack_url());
    state.phase = Phase::Enrolled;
    state.box_name = Some(bound.0.trim().to_string());
    state.mac = Some(req.mac.clone());
    state.box_token = Some(resp.box_token);
    state.agent_url = Some(resp.agent_url);
    state.portal_url = Some(portal_url.trim_end_matches('/').to_string());
    state.node_key = Some(resp.node_key);
    state.push_url = Some(push_url);
    state.pack_url = Some(pack_url);
    state.wg_pubkey = Some(keys.public_b64.clone());
    state.enrol_request_id = None; // token held now; replay id no longer needed
    state.seal_secrets(dir, tpm)?;
    state.save(dir)?;

    bootstrap_from_state(state, dir, transport, sleeper, executor, tpm, portal_url)
}

pub(crate) fn ensure_wg_keys(state: &OnboardState, dir: &Path, tpm: &dyn Tpm) -> Result<wgkey::WgKeypair, String> {
    if tpm::is_sealed(dir, "wg_private") {
        let blob = tpm::read_sealed(dir, "wg_private")?;
        let plain = tpm.unseal("wg_private", &blob)?;
        let private_b64 = String::from_utf8(plain).map_err(|e| e.to_string())?;
        let public_b64 = state.wg_pubkey.clone()
            .filter(|s| !s.is_empty())
            .unwrap_or(wgkey::public_from_private(&private_b64)?);
        return Ok(wgkey::WgKeypair { private_b64, public_b64 });
    }
    let keys = wgkey::generate();
    let blob = tpm.seal("wg_private", keys.private_b64.as_bytes())?;
    tpm::write_sealed(dir, "wg_private", &blob)?;
    Ok(keys)
}

pub fn load_wg_private(dir: &Path, tpm: &dyn Tpm) -> Result<String, String> {
    let blob = tpm::read_sealed(dir, "wg_private")?;
    let plain = tpm.unseal("wg_private", &blob)?;
    String::from_utf8(plain).map_err(|e| e.to_string())
}

const RESTORE_TRIES: u32 = 5;
const RESTORE_RETRY: std::time::Duration = std::time::Duration::from_secs(10);

pub const PACK_CACHE_FILE: &str = "bootstrap-pack.json";

pub fn pack_cache_path(dir: &Path) -> std::path::PathBuf {
    dir.join(PACK_CACHE_FILE)
}

/// Persist the thin pack (no box PrivateKey) so later boots restore WG
/// without talking to the portal.
pub fn persist_pack_cache(dir: &Path, body: &str) -> Result<(), String> {
    parse_bootstrap_pack(body)?;
    std::fs::create_dir_all(dir).map_err(|e| format!("create {}: {e}", dir.display()))?;
    let path = pack_cache_path(dir);
    std::fs::write(&path, body).map_err(|e| format!("write {}: {e}", path.display()))?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let _ = std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600));
    }
    Ok(())
}

pub fn load_pack_cache(dir: &Path) -> Result<BootstrapPack, String> {
    let path = pack_cache_path(dir);
    let raw = std::fs::read_to_string(&path)
        .map_err(|e| format!("read {}: {e}", path.display()))?;
    parse_bootstrap_pack(&raw)
}

/// Already-ready boot: never fetch the pack. Restore WG from the local
/// cache when it exists. Portal down must not fail this path.
fn bootstrap_already_ready(
    dir: &Path,
    executor: &mut dyn StepExecutor,
    sleeper: &dyn Sleeper,
) -> Result<(), String> {
    // Best-effort: a local restore glitch must not degrade a ready box. It is
    // said and tried again, because nothing else brings the tunnel back.
    for left in (0..RESTORE_TRIES).rev() {
        let done = match load_pack_cache(dir) {
            Ok(pack) => restore_ready_from_pack(&pack, executor),
            Err(_) => crate::connect::restore_connect_wg(dir, executor),
        };
        let Err(e) = done else { break };
        eprintln!("nida-onboard: the tunnel was not restored: {e}; {left} tries left");
        if left > 0 {
            sleeper.sleep(RESTORE_RETRY);
        }
    }
    Ok(())
}

/// Fetch + apply the thin pack from stored enrol state. Pack-download
/// retries never drop the enrol token (5.2.6); a failed step stops the
/// apply and leaves the box not-ready (5.2.5). After the first successful
/// setup the pack is cached and later boots do not ask the portal again.
pub fn bootstrap_from_state(
    state: &mut OnboardState,
    dir: &Path,
    transport: &dyn Transport,
    sleeper: &dyn Sleeper,
    executor: &mut dyn StepExecutor,
    tpm: &dyn Tpm,
    portal_url: &str,
) -> Result<(), String> {
    if state.bootstrap_ready() {
        return bootstrap_already_ready(dir, executor, sleeper);
    }
    if state.box_token.is_none() {
        state.unseal_secrets(dir, tpm)?;
    }
    let token = state.token()?.to_string();
    let origin = state.portal_url.as_deref()
        .filter(|s| !s.is_empty())
        .unwrap_or(portal_url);
    let url = join_on_origin(origin, state.pack_url.as_deref()
        .filter(|s| !s.is_empty()).unwrap_or(DEFAULT_PACK_PATH));
    let (pack, pack_body) = fetch_pack_reply_with_retry(transport, &url, &token, sleeper, PACK_MAX_ATTEMPTS)?;
    persist_signing_keys(dir, &pack)?;
    let status_url = join_on_origin(origin, &pack.status_url());
    let mut last_done: Vec<&'static str> = Vec::new();
    let applied = apply_pack_observed(&pack, executor, |step, done| {
        report_status(transport, &status_url, &token, &running_report(step, done));
        last_done = done.to_vec();
    });
    if let Err(e) = applied {
        report_status(transport, &status_url, &token, &failed_report(e.step, &last_done, &e.msg));
        return Err(e.to_string());
    }
    report_status(transport, &status_url, &token, &ready_report());

    // Pack-reported day-2 paths win; its poll_interval_seconds is a hint
    // only — the authoritative override arrives via /agent/config, so the
    // effective interval is left untouched here.
    state.config_pull = Some(pack.agent.config_pull());
    state.state_push = Some(pack.agent.state_push());
    if pack.agent.url.as_deref().map_or(false, |u| !u.is_empty()) {
        state.agent_url = pack.agent.url.clone();
    }
    persist_pack_cache(dir, &pack_body)?;
    state.phase = Phase::BootstrapReady;
    state.save(dir)?;
    Ok(())
}

/// Pin the portal public keys from the thin pack so day-2 can verify.
/// Empty keys leave any file already on disk; day-2 then fails closed.
pub fn persist_signing_keys(dir: &Path, pack: &BootstrapPack) -> Result<(), String> {
    if pack.agent.signing_keys.is_empty() {
        return Ok(());
    }
    std::fs::create_dir_all(dir).map_err(|e| format!("create {}: {e}", dir.display()))?;
    let path = dir.join("portal-signing-keys.json");
    let body = serde_json::to_string(&pack.agent.signing_keys)
        .map_err(|e| format!("signing keys: {e}"))?;
    std::fs::write(&path, body).map_err(|e| format!("write {}: {e}", path.display()))?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let _ = std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600));
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::day2::*;
    use crate::tpm::{FailUnsealTpm, MockTpm};
    use crate::transport::fakes::{FakeSleeper, FakeTransport};
    use crate::transport::{Reply, TransportError};
    use serde_json::Value;
    use std::cell::RefCell;

    const ENROL_OK: &str = r#"{"schema_version":"1","node_key":"acme01","box_token":"tok123",
        "agent_url":"https://agent.example.internal/","push_url":"/agent/transcripts",
        "bootstrap":{"pack_url":"/agent/bootstrap-pack","pack_method":"GET","auto_start":true}}"#;
    const PACK: &str = r#"{"schema_version":"1","box":{"name":"acme01"},
        "apply_order":["wireguard","agent","start","self_check"],
        "wireguard":{"interface":"wg-box","config_text":"[Interface]\nAddress = 10.96.0.2/32\n"},
        "agent":{"units_enable":["nida-agent.service"],"config_pull":"/agent/config",
                  "state_push":"/agent/state","poll_interval_seconds":300}}"#;

    #[test]
    fn a_restore_that_fails_is_tried_again_and_never_fails_the_boot() {
        let dir = std::env::temp_dir().join(format!("nida-restore-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        persist_pack_cache(&dir, PACK).unwrap();
        let mut bad = Recorder { fail_at: Some("wireguard"), ..Default::default() };
        let sleeper = FakeSleeper::default();
        bootstrap_already_ready(&dir, &mut bad, &sleeper).unwrap();
        assert_eq!(bad.calls.len(), RESTORE_TRIES as usize);
        assert_eq!(sleeper.sleeps.borrow().len(), RESTORE_TRIES as usize - 1);
        let mut good = Recorder::default();
        bootstrap_already_ready(&dir, &mut good, &FakeSleeper::default()).unwrap();
        assert_eq!(good.calls, ["wireguard", "agent", "start"]);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_key_file_a_power_cut_emptied_is_made_again() {
        let dir = std::env::temp_dir().join(format!("nida-empty-key-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(tpm::sealed_path(&dir, "wg_private"), "").unwrap();
        let tpm = MockTpm::usable();
        let a = ensure_wg_keys(&OnboardState::default(), &dir, &tpm).unwrap();
        let b = ensure_wg_keys(&OnboardState::default(), &dir, &tpm).unwrap();
        assert_eq!(a.public_b64, b.public_b64); // made once, then kept
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[derive(Default)]
    struct Recorder { calls: Vec<&'static str>, fail_at: Option<&'static str> }
    impl Recorder {
        fn rec(&mut self, s: &'static str) -> Result<(), String> {
            self.calls.push(s);
            if self.fail_at == Some(s) { Err("boom".into()) } else { Ok(()) }
        }
    }
    impl StepExecutor for Recorder {
        fn apply_wireguard(&mut self, _w: &PackWireguard) -> Result<(), String> { self.rec("wireguard") }
        fn apply_agent(&mut self, _a: &PackAgent, _k: &str) -> Result<(), String> { self.rec("agent") }
        fn start(&mut self, _p: &BootstrapPack) -> Result<(), String> { self.rec("start") }
        fn self_check(&mut self, _p: &BootstrapPack) -> Result<(), String> { self.rec("self_check") }
    }
    struct AcceptAll;
    impl SignatureVerifier for AcceptAll {
        fn verify(&self, _d: &SignedDoc) -> Result<(), String> { Ok(()) }
    }
    struct NoopApplier { docs: RefCell<Vec<Value>> }
    impl Day2Applier for NoopApplier {
        fn apply(&self, doc: &Value) -> Result<(), String> {
            self.docs.borrow_mut().push(doc.clone());
            Ok(())
        }
    }

    fn tmp(tag: &str) -> std::path::PathBuf {
        let d = std::env::temp_dir().join(format!("nida-onboard-flow-{tag}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&d);
        d
    }
    fn form() -> EnrolForm {
        EnrolForm { code: "ABCD-EFGH-IJKL".into(), mac: "aa:bb:cc:dd:ee:ff".into() }
    }

    #[test]
    fn enrol_stores_token_and_auto_bootstraps() { // 5.2.3
        let dir = tmp("auto");
        let t = FakeTransport::new(vec![
            FakeTransport::ok_json(200, ENROL_OK),
            FakeTransport::ok_json(200, PACK),
        ]);
        let s = FakeSleeper::default();
        let mut exec = Recorder::default();
        let mut state = OnboardState::default();
        enrol_and_bootstrap(&mut state, &dir, &t, "https://portal.example", &form(),
            &BoundBoxName("acme01".into()), &s, &mut exec, &MockTpm::usable()).unwrap();
        assert_eq!(state.box_token.as_deref(), Some("tok123"));
        assert_eq!(state.agent_url.as_deref(), Some("https://agent.example.internal/"));
        assert_eq!(state.node_key.as_deref(), Some("acme01"));
        assert!(state.bootstrap_ready());
        assert_eq!(exec.calls, ["wireguard", "agent", "start", "self_check"]);
        let reqs = t.requests.borrow();
        assert_eq!(reqs.len(), 7); // enrol, pack, 4 running reports, ready
        assert_eq!(reqs[0].url, "https://portal.example/api/nodes/enrol");
        assert_eq!(reqs[1].url, "https://portal.example/agent/bootstrap-pack");
        assert_eq!(reqs[1].bearer.as_deref(), Some("tok123"));
        let enrol_body = reqs[0].body.as_ref().unwrap();
        let pubkey = enrol_body["wg_pubkey"].as_str().unwrap();
        assert!(pubkey.len() > 10);
        assert!(enrol_body.get("wg_private").is_none());
        assert!(enrol_body.get("private_key").is_none());
        let sealed = std::fs::read(dir.join("wg_private.sealed")).unwrap();
        let private = String::from_utf8(
            MockTpm::usable().unseal("wg_private", &sealed).unwrap(),
        ).unwrap();
        assert_eq!(crate::wgkey::public_from_private(&private).unwrap(), pubkey);
        let dumped_enrol = enrol_body.to_string();
        assert!(!dumped_enrol.contains(&private), "enrol must not send WG private key");
        let reports = &reqs[2..];
        assert!(reports.iter().all(|q| q.url == "https://portal.example/agent/bootstrap-status"
            && q.bearer.as_deref() == Some("tok123")));
        let dumped = grep_dir(&dir);
        assert!(!dumped.contains("tok123"), "{dumped}");
        assert!(!dumped.contains(&private), "state dir must not keep WG private in the clear");
        assert!(dir.join("wg_private.sealed").is_file());
        assert!(dir.join("box_token.sealed").is_file());
        let steps: Vec<&str> = reports[..4].iter()
            .map(|q| q.body.as_ref().unwrap()["step"].as_str().unwrap()).collect();
        assert_eq!(steps, ["wireguard", "agent", "start", "self_check"]);
        assert!(reports[..4].iter().all(|q| q.body.as_ref().unwrap()["status"] == "running"));
        assert_eq!(reports[0].body.as_ref().unwrap()["steps"].as_array().unwrap().len(), 0);
        assert_eq!(reports[1].body.as_ref().unwrap()["steps"].as_array().unwrap().len(), 1);
        let ready = reports[4].body.as_ref().unwrap();
        assert_eq!(ready["status"], "ready");
        let ready_steps: Vec<&str> = ready["steps"].as_array().unwrap().iter()
            .map(|s| s["step"].as_str().unwrap()).collect();
        assert_eq!(ready_steps, ["trust", "wireguard", "agent", "start", "self_check"]);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn mid_bootstrap_failure_not_ready_token_kept() { // 5.2.5
        let dir = tmp("midfail");
        let t = FakeTransport::new(vec![
            FakeTransport::ok_json(200, ENROL_OK),
            FakeTransport::ok_json(200, PACK),
        ]);
        let s = FakeSleeper::default();
        let mut exec = Recorder { calls: vec![], fail_at: Some("agent") };
        let mut state = OnboardState::default();
        let e = enrol_and_bootstrap(&mut state, &dir, &t, "https://portal.example", &form(),
            &BoundBoxName("acme01".into()), &s, &mut exec, &MockTpm::usable()).unwrap_err();
        assert!(e.contains("agent"), "{e}");
        assert!(!state.bootstrap_ready());
        assert_eq!(state.box_token.as_deref(), Some("tok123")); // enrol intact
        assert_eq!(exec.calls, ["wireguard", "agent"]);
        let reqs = t.requests.borrow();
        let b = reqs.last().unwrap().body.as_ref().unwrap();
        assert_eq!(b["status"], "failed");
        assert_eq!(b["step"], "agent");
        assert_eq!(b["failed_step"], "agent");
        assert_eq!(b["steps"].as_array().unwrap().len(), 2);
        assert_eq!(b["steps"][0]["step"], "wireguard");
        assert_eq!(b["steps"][0]["ok"], true);
        assert_eq!(b["steps"][1]["step"], "agent");
        assert_eq!(b["steps"][1]["ok"], false);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn pack_fetch_rewrites_tunnel_url_to_enrol_origin() {
        let dir = tmp("tunnelpack");
        let enrol = r#"{"schema_version":"1","node_key":"acme01","box_token":"tok123",
            "agent_url":"https://10.96.0.1:8781/","push_url":"/agent/transcripts",
            "bootstrap":{"pack_url":"http://10.96.0.1:8781/agent/bootstrap-pack","pack_method":"GET","auto_start":true}}"#;
        let pack = r#"{"schema_version":"1","box":{"name":"acme01"},
            "apply_order":["wireguard","agent","start","self_check"],
            "wireguard":{"interface":"wg-box","config_text":"[Interface]\nAddress = 10.96.0.2/32\n"},
            "agent":{"units_enable":["nida-agent.service"],"config_pull":"/agent/config",
                      "state_push":"/agent/state","poll_interval_seconds":300},
            "report":{"status_url":"http://10.96.0.1:8781/agent/bootstrap-status"}}"#;
        let t = FakeTransport::new(vec![
            FakeTransport::ok_json(200, enrol),
            FakeTransport::ok_json(200, pack),
        ]);
        let s = FakeSleeper::default();
        let mut exec = Recorder::default();
        let mut state = OnboardState::default();
        enrol_and_bootstrap(&mut state, &dir, &t, "https://portal.example", &form(),
            &BoundBoxName("acme01".into()), &s, &mut exec, &MockTpm::usable()).unwrap();
        let reqs = t.requests.borrow();
        assert_eq!(reqs[1].url, "https://portal.example/agent/bootstrap-pack");
        assert!(reqs.iter().skip(2).all(|q| q.url == "https://portal.example/agent/bootstrap-status"));
        assert!(reqs.iter().all(|q| !q.url.contains("10.96.0.1")), "{:?}",
            reqs.iter().map(|q| q.url.as_str()).collect::<Vec<_>>());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn pack_download_retry_keeps_token() { // 5.2.6 (flow level)
        let dir = tmp("packretry");
        let t = FakeTransport::new(vec![
            FakeTransport::ok_json(200, ENROL_OK),
            Err(TransportError("no route".into())),
            FakeTransport::ok_json(200, PACK),
        ]);
        let s = FakeSleeper::default();
        let mut exec = Recorder::default();
        let mut state = OnboardState::default();
        enrol_and_bootstrap(&mut state, &dir, &t, "https://portal.example", &form(),
            &BoundBoxName("acme01".into()), &s, &mut exec, &MockTpm::usable()).unwrap();
        assert!(state.bootstrap_ready());
        assert_eq!(state.box_token.as_deref(), Some("tok123"));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn first_pull_after_ready_and_day2_never_rebootstraps() { // 5.2.7/8 + 5.2.14
        let dir = tmp("handoff");
        let signed = r#"{"box":"acme01","rev":1,"issued_at":"2026-12-19T00:00:00Z",
            "key_id":"k1","doc":{"schema":1,"sims":[]},"sig":"Zm9v"}"#;
        let t = FakeTransport::new(vec![
            FakeTransport::ok_json(200, ENROL_OK),
            FakeTransport::ok_json(200, PACK),
            FakeTransport::ok_json(200, r#"{"ok":true}"#), // 4 running reports + ready
            FakeTransport::ok_json(200, r#"{"ok":true}"#),
            FakeTransport::ok_json(200, r#"{"ok":true}"#),
            FakeTransport::ok_json(200, r#"{"ok":true}"#),
            FakeTransport::ok_json(200, r#"{"ok":true}"#),
            FakeTransport::ok_json(200, signed),          // first pull, immediate
            FakeTransport::ok_json(200, r#"{"ok":true}"#), // state POST
            Ok(Reply { status: 204, body: String::new(), retry_after: None }), // later poll: nothing new
        ]);
        let s = FakeSleeper::default();
        let mut exec = Recorder::default();
        let mut state = OnboardState::default();
        enrol_and_bootstrap(&mut state, &dir, &t, "https://portal.example", &form(),
            &BoundBoxName("acme01".into()), &s, &mut exec, &MockTpm::usable()).unwrap();

        let applier = NoopApplier { docs: RefCell::new(vec![]) };
        let poller = Day2Poller { transport: &t, verifier: &AcceptAll, applier: &applier };
        assert_eq!(poller.poll_once(&mut state).unwrap(), PollOutcome::Applied { rev: 1 });
        assert_eq!(poller.poll_once(&mut state).unwrap(), PollOutcome::UpToDate);

        let reqs = t.requests.borrow();
        let urls: Vec<&str> = reqs.iter().map(|q| q.url.as_str()).collect();
        // Pack fetched exactly once; /agent/config only after pack applied.
        assert_eq!(urls.iter().filter(|u| u.contains("bootstrap-pack")).count(), 1);
        let pack_at = urls.iter().position(|u| u.contains("bootstrap-pack")).unwrap();
        let cfg_at = urls.iter().position(|u| u.contains("/agent/config")).unwrap();
        assert!(cfg_at > pack_at, "{urls:?}");
        assert!(urls[cfg_at].ends_with("?have=0"), "{}", urls[cfg_at]); // immediate, have=0
        assert_eq!(exec.calls.len(), 4); // bootstrap steps ran once, day-2 did not re-run them
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn pack_signing_keys_are_pinned_for_day2() {
        let dir = tmp("keys");
        let pack = r#"{"schema_version":"1","box":{"name":"acme01"},
            "apply_order":["wireguard","agent","start","self_check"],
            "wireguard":{"interface":"wg-box","config_text":"[Interface]\nAddress = 10.96.0.2/32\n"},
            "agent":{"units_enable":["nida-agent.service"],"config_pull":"/agent/config",
                      "state_push":"/agent/state","poll_interval_seconds":300,
                      "signing_keys":{"k1":"cHVibGljLWtleS1maXh0dXJl"}}}"#;
        let t = FakeTransport::new(vec![
            FakeTransport::ok_json(200, ENROL_OK),
            FakeTransport::ok_json(200, pack),
        ]);
        let s = FakeSleeper::default();
        let mut exec = Recorder::default();
        let mut state = OnboardState::default();
        enrol_and_bootstrap(&mut state, &dir, &t, "https://portal.example", &form(),
            &BoundBoxName("acme01".into()), &s, &mut exec, &MockTpm::usable()).unwrap();
        let raw = std::fs::read_to_string(dir.join("portal-signing-keys.json")).unwrap();
        let v: Value = serde_json::from_str(&raw).unwrap();
        assert_eq!(v["k1"], "cHVibGljLWtleS1maXh0dXJl");
        let _ = std::fs::remove_dir_all(&dir);
    }

    fn grep_dir(dir: &std::path::Path) -> String {
        let mut out = String::new();
        if let Ok(rd) = std::fs::read_dir(dir) {
            for e in rd.flatten() {
                if let Ok(s) = std::fs::read_to_string(e.path()) {
                    out.push_str(&s);
                } else if let Ok(b) = std::fs::read(e.path()) {
                    out.push_str(&String::from_utf8_lossy(&b));
                }
            }
        }
        out
    }

    #[test]
    fn no_tpm_does_not_write_clear_token() {
        let dir = tmp("notpm");
        let t = FakeTransport::new(vec![FakeTransport::ok_json(200, ENROL_OK)]);
        let s = FakeSleeper::default();
        let mut exec = Recorder::default();
        let mut state = OnboardState::default();
        let e = enrol_and_bootstrap(&mut state, &dir, &t, "https://portal.example", &form(),
            &BoundBoxName("acme01".into()), &s, &mut exec, &MockTpm::unusable()).unwrap_err();
        assert!(e.contains("TPM"), "{e}");
        assert!(t.requests.borrow().is_empty());
        let dumped = grep_dir(&dir);
        assert!(!dumped.contains("tok123"), "{dumped}");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn unseal_fail_does_not_call_portal() {
        let dir = tmp("unsealfail");
        std::fs::create_dir_all(&dir).unwrap();
        crate::tpm::write_sealed(&dir, "box_token", b"xxxx").unwrap();
        let mut state = OnboardState::default();
        state.phase = Phase::Enrolled;
        state.portal_url = Some("https://portal.example".into());
        state.agent_url = Some("https://agent.example.internal/".into());
        let t = FakeTransport::new(vec![]);
        let s = FakeSleeper::default();
        let mut exec = Recorder::default();
        let e = bootstrap_from_state(&mut state, &dir, &t, &s, &mut exec,
            &FailUnsealTpm, "https://portal.example").unwrap_err();
        assert!(e.contains("unseal") || e.contains("token"), "{e}");
        assert!(t.requests.borrow().is_empty());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn ready_boot_does_not_fetch_pack_when_portal_is_down() {
        let dir = tmp("readyboot");
        let t = FakeTransport::new(vec![
            FakeTransport::ok_json(200, ENROL_OK),
            FakeTransport::ok_json(200, PACK),
        ]);
        let s = FakeSleeper::default();
        let mut exec = Recorder::default();
        let mut state = OnboardState::default();
        enrol_and_bootstrap(&mut state, &dir, &t, "https://portal.example", &form(),
            &BoundBoxName("acme01".into()), &s, &mut exec, &MockTpm::usable()).unwrap();
        assert!(state.bootstrap_ready());
        assert!(dir.join("bootstrap-pack.json").is_file());

        let down = FakeTransport::new(vec![
            Err(TransportError("portal down".into())),
        ]);
        let mut exec2 = Recorder::default();
        bootstrap_from_state(&mut state, &dir, &down, &s, &mut exec2,
            &MockTpm::usable(), "https://portal.example").unwrap();
        assert!(down.requests.borrow().is_empty(), "ready boot must not ask the portal");
        assert!(state.bootstrap_ready());
        assert_eq!(exec2.calls, ["wireguard", "agent", "start"]);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn enrolled_without_pack_still_needs_portal() {
        let dir = tmp("needpack");
        std::fs::create_dir_all(&dir).unwrap();
        let mut state = OnboardState::default();
        state.phase = Phase::Enrolled;
        state.box_token = Some("tok123".into());
        state.portal_url = Some("https://portal.example".into());
        state.pack_url = Some("/agent/bootstrap-pack".into());
        let t = FakeTransport::new(vec![Err(TransportError("portal down".into()))]);
        let s = FakeSleeper::default();
        let mut exec = Recorder::default();
        let e = bootstrap_from_state(&mut state, &dir, &t, &s, &mut exec,
            &MockTpm::usable(), "https://portal.example").unwrap_err();
        assert!(e.contains("bootstrap pack"), "{e}");
        assert!(!state.bootstrap_ready());
        assert!(!t.requests.borrow().is_empty());
        let _ = std::fs::remove_dir_all(&dir);
    }
}
