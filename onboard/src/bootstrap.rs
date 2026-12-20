//! Thin bootstrap: fetch pack (Bearer box token), apply in fixed order
//! wireguard -> agent -> start -> self_check, stop at the first failure.

use crate::contracts::*;
use crate::transport::{Sleeper, Transport};
use std::path::Path;
use std::time::Duration;

pub const PACK_RETRY_DELAY: Duration = Duration::from_secs(5);
pub const PACK_MAX_ATTEMPTS: usize = 6;

#[derive(Debug, Clone, PartialEq)]
pub struct StepFailure {
    pub step: &'static str,
    pub msg: String,
}

impl std::fmt::Display for StepFailure {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "bootstrap step {} failed: {}", self.step, self.msg)
    }
}

/// System effects of bootstrap, behind a trait so tests need no systemd.
pub trait StepExecutor {
    fn apply_wireguard(&mut self, wg: &PackWireguard) -> Result<(), String>;
    fn apply_agent(&mut self, agent: &PackAgent, node_key: &str) -> Result<(), String>;
    fn start(&mut self, pack: &BootstrapPack) -> Result<(), String>;
    fn self_check(&mut self, pack: &BootstrapPack) -> Result<(), String>;
}

/// Enforce the spec order regardless of pack claims; stop on first failure.
/// Calls `before(step, done)` right before each step runs.
pub fn apply_pack_observed(
    pack: &BootstrapPack,
    exec: &mut dyn StepExecutor,
    mut before: impl FnMut(&'static str, &[&'static str]),
) -> Result<(), StepFailure> {
    let steps: [(&'static str, Box<dyn Fn(&mut dyn StepExecutor) -> Result<(), String>>); 4] = [
        ("wireguard", Box::new(|e| e.apply_wireguard(&pack.wireguard))),
        ("agent", Box::new(|e| e.apply_agent(&pack.agent, &pack.r#box.name))),
        ("start", Box::new(|e| e.start(pack))),
        ("self_check", Box::new(|e| e.self_check(pack))),
    ];
    let mut done: Vec<&'static str> = Vec::new();
    for (step, run) in steps {
        before(step, &done);
        run(exec).map_err(|msg| StepFailure { step, msg })?;
        done.push(step);
    }
    Ok(())
}

fn clip(s: &str, max: usize) -> String {
    s.chars().take(max).collect()
}

fn step_entries(steps: &[&str], ok: bool, detail: &str) -> Vec<serde_json::Value> {
    steps.iter()
        .map(|s| serde_json::json!({"step": s, "ok": ok, "detail": detail}))
        .collect()
}

/// POST /agent/bootstrap-status. Reporting is best-effort: a failed report
/// never changes the local bootstrap outcome or the stored token.
pub fn report_status(transport: &dyn Transport, url: &str, token: &str, body: &serde_json::Value) {
    let _ = transport.post_json(url, Some(token), body);
}

pub fn running_report(step: &str, done: &[&str]) -> serde_json::Value {
    serde_json::json!({
        "status": "running",
        "step": step,
        "steps": step_entries(done, true, ""),
        "failed_step": "",
        "detail": "",
    })
}

pub fn ready_report() -> serde_json::Value {
    serde_json::json!({
        "status": "ready",
        "step": "self_check",
        "steps": step_entries(&["wireguard", "agent", "start", "self_check"], true, ""),
        "failed_step": "",
        "detail": "",
    })
}

pub fn failed_report(step: &str, done: &[&str], msg: &str) -> serde_json::Value {
    let detail = clip(msg, 200);
    let mut steps = step_entries(done, true, "");
    steps.push(serde_json::json!({"step": step, "ok": false, "detail": detail}));
    serde_json::json!({
        "status": "failed",
        "step": step,
        "steps": steps,
        "failed_step": step,
        "detail": clip(msg, 500),
    })
}

/// GET the pack with the box token; retry transient failures. The enrol
/// token lives in caller state and is never touched here, so a failed
/// download keeps enrol intact (5.2.6).
pub fn fetch_pack_with_retry(
    transport: &dyn Transport,
    url: &str,
    token: &str,
    sleeper: &dyn Sleeper,
    max_attempts: usize,
) -> Result<BootstrapPack, String> {
    let mut last = String::new();
    for attempt in 1..=max_attempts.max(1) {
        match transport.get(url, Some(token)) {
            Ok(reply) if reply.status == 200 => {
                match parse_bootstrap_pack(&reply.body) {
                    Ok(p) => return Ok(p),
                    Err(e) => last = e,
                }
            }
            Ok(reply) => last = format!("portal HTTP {}: {}", reply.status,
                reply.body.trim().chars().take(200).collect::<String>()),
            Err(e) => last = e.to_string(),
        }
        if attempt < max_attempts {
            sleeper.sleep(PACK_RETRY_DELAY);
        }
    }
    Err(format!("bootstrap pack download failed after {max_attempts} tries: {last}"))
}

// ---- production executor (systemd on the box; untested, fake in tests) ----

pub struct SystemStepExecutor {
    pub state_dir: std::path::PathBuf,
}

fn run(cmd: &str, args: &[&str]) -> Result<(), String> {
    let st = std::process::Command::new(cmd).args(args).status()
        .map_err(|e| format!("run {cmd}: {e}"))?;
    if st.success() { Ok(()) } else { Err(format!("{cmd} {} exited {st}", args.join(" "))) }
}

fn wg_unit(wg: &PackWireguard) -> String {
    wg.enable_unit.clone()
        .unwrap_or_else(|| format!("wg-quick@{}.service", wg.interface))
}

impl StepExecutor for SystemStepExecutor {
    fn apply_wireguard(&mut self, wg: &PackWireguard) -> Result<(), String> {
        if !wg.interface.chars().all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '-') {
            return Err(format!("unsafe wireguard interface name {:?}", wg.interface));
        }
        let dir = Path::new("/etc/wireguard");
        std::fs::create_dir_all(dir).map_err(|e| e.to_string())?;
        let path = dir.join(format!("{}.conf", wg.interface));
        std::fs::write(&path, &wg.config_text).map_err(|e| format!("write {}: {e}", path.display()))?;
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let _ = std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600));
        }
        run("systemctl", &["enable", &wg_unit(wg)])
    }
    fn apply_agent(&mut self, agent: &PackAgent, node_key: &str) -> Result<(), String> {
        std::fs::create_dir_all(&self.state_dir).map_err(|e| e.to_string())?;
        let body = serde_json::json!({
            "node_key": node_key,
            "agent_url": agent.url,
            "config_pull": agent.config_pull(),
            "state_push": agent.state_push(),
        });
        std::fs::write(self.state_dir.join("agent.json"), body.to_string())
            .map_err(|e| format!("write agent.json: {e}"))?;
        for unit in &agent.units_enable {
            run("systemctl", &["enable", unit])?;
        }
        Ok(())
    }
    fn start(&mut self, pack: &BootstrapPack) -> Result<(), String> {
        run("systemctl", &["start", &wg_unit(&pack.wireguard)])?;
        for unit in &pack.agent.units_enable {
            run("systemctl", &["start", unit])?;
        }
        Ok(())
    }
    fn self_check(&mut self, pack: &BootstrapPack) -> Result<(), String> {
        run("wg", &["show", &pack.wireguard.interface, "latest-handshakes"])?;
        run("systemctl", &["is-active", &wg_unit(&pack.wireguard)])
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::transport::fakes::{FakeSleeper, FakeTransport};

    const PACK: &str = r#"{"schema_version":"1","box":{"name":"acme01"},
      "apply_order":["wireguard","agent","start","self_check"],
      "wireguard":{"interface":"wg-box","config_text":"[Interface]\nPrivateKey = X\n"},
      "agent":{"units_enable":["nida-agent.service"],"config_pull":"/agent/config",
                "state_push":"/agent/state","poll_interval_seconds":300}}"#;

    #[derive(Default)]
    struct Recorder { calls: Vec<&'static str>, fail_at: Option<&'static str> }
    impl Recorder {
        fn step(&mut self, s: &'static str) -> Result<(), String> {
            self.calls.push(s);
            if self.fail_at == Some(s) { Err(format!("{s} boom")) } else { Ok(()) }
        }
    }
    impl StepExecutor for Recorder {
        fn apply_wireguard(&mut self, _wg: &PackWireguard) -> Result<(), String> { self.step("wireguard") }
        fn apply_agent(&mut self, _a: &PackAgent, _k: &str) -> Result<(), String> { self.step("agent") }
        fn start(&mut self, _p: &BootstrapPack) -> Result<(), String> { self.step("start") }
        fn self_check(&mut self, _p: &BootstrapPack) -> Result<(), String> { self.step("self_check") }
    }

    fn pack() -> BootstrapPack { parse_bootstrap_pack(PACK).unwrap() }

    #[test]
    fn apply_order_is_wireguard_agent_start_self_check() { // 5.2.4
        let mut rec = Recorder::default();
        apply_pack_observed(&pack(), &mut rec, |_, _| {}).unwrap();
        assert_eq!(rec.calls, ["wireguard", "agent", "start", "self_check"]);
    }

    #[test]
    fn mid_step_failure_stops_and_reports() { // 5.2.5
        let mut rec = Recorder { calls: vec![], fail_at: Some("agent") };
        let e = apply_pack_observed(&pack(), &mut rec, |_, _| {}).unwrap_err();
        assert_eq!(e.step, "agent");
        assert_eq!(rec.calls, ["wireguard", "agent"]); // start/self_check never ran
    }

    #[test]
    fn pack_retry_keeps_token_and_succeeds() { // 5.2.6
        let t = FakeTransport::new(vec![
            FakeTransport::ok_json(503, "down"),
            Err(crate::transport::TransportError("conn refused".into())),
            FakeTransport::ok_json(200, PACK),
        ]);
        let s = FakeSleeper::default();
        let p = fetch_pack_with_retry(&t, "https://agent.example.internal/agent/bootstrap-pack",
            "tok-keep-me", &s, 6).unwrap();
        assert_eq!(p.r#box.name, "acme01");
        let reqs = t.requests.borrow();
        assert_eq!(reqs.len(), 3);
        assert!(reqs.iter().all(|q| q.bearer.as_deref() == Some("tok-keep-me")));
        assert_eq!(s.sleeps.borrow().len(), 2);
    }

    #[test]
    fn pack_unauthorized_fails() {
        let t = FakeTransport::new(vec![FakeTransport::ok_json(401, "")]);
        let s = FakeSleeper::default();
        assert!(fetch_pack_with_retry(&t, "https://a/pack", "bad", &s, 2).is_err());
    }
}
