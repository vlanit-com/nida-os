//! Orchestration: enrol -> store token -> automatic bootstrap -> ready.
//! Day-2 polling lives in day2.rs and is gated on BootstrapReady.

use crate::bootstrap::*;
use crate::contracts::*;
use crate::enrol::*;
use crate::state::{OnboardState, Phase};
use crate::transport::{Sleeper, Transport};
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
) -> Result<(), String> {
    let request_id = match &state.enrol_request_id {
        Some(id) => id.clone(),
        None => {
            let id = new_request_id();
            state.enrol_request_id = Some(id.clone());
            state.save(dir)?; // persisted BEFORE the first POST: retries reuse it
            id
        }
    };
    let req = build_request(form, bound, request_id)?;
    let resp = enrol_with_retry(transport, portal_url, &req, sleeper, ENROL_MAX_ATTEMPTS)
        .map_err(|e| e.to_string())?;

    let (push_url, pack_url) = (resp.push_url(), resp.pack_url());
    state.phase = Phase::Enrolled;
    state.box_name = Some(bound.0.trim().to_string());
    state.mac = Some(req.mac.clone());
    state.box_token = Some(resp.box_token);
    state.agent_url = Some(resp.agent_url);
    state.node_key = Some(resp.node_key);
    state.push_url = Some(push_url);
    state.pack_url = Some(pack_url);
    state.enrol_request_id = None; // token held now; replay id no longer needed
    state.save(dir)?;

    bootstrap_from_state(state, dir, transport, sleeper, executor).map(|_| ())
}

/// Fetch + apply the thin pack from stored enrol state. Pack-download
/// retries never drop the enrol token (5.2.6); a failed step stops the
/// apply and leaves the box not-ready (5.2.5).
pub fn bootstrap_from_state(
    state: &mut OnboardState,
    dir: &Path,
    transport: &dyn Transport,
    sleeper: &dyn Sleeper,
    executor: &mut dyn StepExecutor,
) -> Result<BootstrapPack, String> {
    let token = state.token()?.to_string();
    let agent_base = state.agent_url()?.to_string();
    let url = join_url(&agent_base, state.pack_url.as_deref()
        .filter(|s| !s.is_empty()).unwrap_or(DEFAULT_PACK_PATH));
    let pack = fetch_pack_with_retry(transport, &url, &token, sleeper, PACK_MAX_ATTEMPTS)?;
    persist_signing_keys(dir, &pack)?;
    let status_url = join_url(&agent_base, &pack.status_url());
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
    state.phase = Phase::BootstrapReady;
    state.save(dir)?;
    Ok(pack)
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
    use crate::transport::fakes::{FakeSleeper, FakeTransport};
    use crate::transport::{Reply, TransportError};
    use serde_json::Value;
    use std::cell::RefCell;

    const ENROL_OK: &str = r#"{"schema_version":"1","node_key":"acme01","box_token":"tok123",
        "agent_url":"https://agent.example.internal/","push_url":"/agent/transcripts",
        "bootstrap":{"pack_url":"/agent/bootstrap-pack","pack_method":"GET","auto_start":true}}"#;
    const PACK: &str = r#"{"schema_version":"1","box":{"name":"acme01"},
        "apply_order":["wireguard","agent","start","self_check"],
        "wireguard":{"interface":"wg-box","config_text":"[Interface]\nPrivateKey = X\n"},
        "agent":{"units_enable":["nida-agent.service"],"config_pull":"/agent/config",
                  "state_push":"/agent/state","poll_interval_seconds":300}}"#;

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
            &BoundBoxName("acme01".into()), &s, &mut exec).unwrap();
        assert_eq!(state.box_token.as_deref(), Some("tok123"));
        assert_eq!(state.agent_url.as_deref(), Some("https://agent.example.internal/"));
        assert_eq!(state.node_key.as_deref(), Some("acme01"));
        assert!(state.bootstrap_ready());
        assert_eq!(exec.calls, ["wireguard", "agent", "start", "self_check"]);
        let reqs = t.requests.borrow();
        assert_eq!(reqs.len(), 7); // enrol, pack, 4 running reports, ready
        assert_eq!(reqs[0].url, "https://portal.example/api/nodes/enrol");
        assert_eq!(reqs[1].url, "https://agent.example.internal/agent/bootstrap-pack");
        assert_eq!(reqs[1].bearer.as_deref(), Some("tok123"));
        let reports = &reqs[2..];
        assert!(reports.iter().all(|q| q.url == "https://agent.example.internal/agent/bootstrap-status"
            && q.bearer.as_deref() == Some("tok123")));
        let steps: Vec<&str> = reports[..4].iter()
            .map(|q| q.body.as_ref().unwrap()["step"].as_str().unwrap()).collect();
        assert_eq!(steps, ["wireguard", "agent", "start", "self_check"]);
        assert!(reports[..4].iter().all(|q| q.body.as_ref().unwrap()["status"] == "running"));
        assert_eq!(reports[0].body.as_ref().unwrap()["steps"].as_array().unwrap().len(), 0);
        assert_eq!(reports[1].body.as_ref().unwrap()["steps"].as_array().unwrap().len(), 1);
        let ready = reports[4].body.as_ref().unwrap();
        assert_eq!(ready["status"], "ready");
        assert_eq!(ready["steps"].as_array().unwrap().len(), 4);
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
            &BoundBoxName("acme01".into()), &s, &mut exec).unwrap_err();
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
            &BoundBoxName("acme01".into()), &s, &mut exec).unwrap();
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
            Ok(Reply { status: 204, body: String::new() }), // later poll: nothing new
        ]);
        let s = FakeSleeper::default();
        let mut exec = Recorder::default();
        let mut state = OnboardState::default();
        enrol_and_bootstrap(&mut state, &dir, &t, "https://portal.example", &form(),
            &BoundBoxName("acme01".into()), &s, &mut exec).unwrap();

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
            "wireguard":{"interface":"wg-box","config_text":"[Interface]\nPrivateKey = X\n"},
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
            &BoundBoxName("acme01".into()), &s, &mut exec).unwrap();
        let raw = std::fs::read_to_string(dir.join("portal-signing-keys.json")).unwrap();
        let v: Value = serde_json::from_str(&raw).unwrap();
        assert_eq!(v["k1"], "cHVibGljLWtleS1maXh0dXJl");
        let _ = std::fs::remove_dir_all(&dir);
    }
}
