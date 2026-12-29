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
    /// The tunnel alone. OpenRC lets a start of day2 out of bootstrap wait for bootstrap itself.
    fn start_tunnel(&mut self, _wg: &PackWireguard) -> Result<(), String> { Ok(()) }
    /// Only the new path needs it, when the portal takes a connection back.
    fn stop_wireguard(&mut self, _wg: &PackWireguard) -> Result<(), String> { Ok(()) }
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

/// Portal ready requires trust plus the four apply steps.
pub fn ready_steps() -> &'static [&'static str] {
    &["trust", "wireguard", "agent", "start", "self_check"]
}

pub fn ready_report() -> serde_json::Value {
    serde_json::json!({
        "status": "ready",
        "step": "self_check",
        "steps": step_entries(ready_steps(), true, ""),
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
    fetch_pack_reply_with_retry(transport, url, token, sleeper, max_attempts).map(|(p, _)| p)
}

/// Same as `fetch_pack_with_retry`, plus the raw JSON so the box can cache
/// the pack for later boots without asking the portal again.
pub fn fetch_pack_reply_with_retry(
    transport: &dyn Transport,
    url: &str,
    token: &str,
    sleeper: &dyn Sleeper,
    max_attempts: usize,
) -> Result<(BootstrapPack, String), String> {
    let mut last = String::new();
    for attempt in 1..=max_attempts.max(1) {
        match transport.get(url, Some(token)) {
            Ok(reply) if reply.status == 200 => {
                match parse_bootstrap_pack(&reply.body) {
                    Ok(p) => return Ok((p, reply.body)),
                    // Schema / PrivateKey errors are not transient: do not retry.
                    Err(e) => return Err(e),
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

/// Local restore after the box is already bootstrap-ready: bring WG up
/// from the cached pack. Handshake is not required — the portal/hub may
/// be down at boot, and a ready box must not fail the oneshot unit.
pub fn restore_ready_from_pack(pack: &BootstrapPack, exec: &mut dyn StepExecutor) -> Result<(), String> {
    exec.apply_wireguard(&pack.wireguard)?;
    exec.apply_agent(&pack.agent, &pack.r#box.name)?;
    exec.start(pack)?;
    Ok(())
}

// ---- production executor (systemd on Debian, OpenRC on Alpine) ----

pub struct SystemStepExecutor {
    pub state_dir: std::path::PathBuf,
    pub wg_private_b64: Option<String>,
}

const FIXED_ONBOARD_UNITS_SYSTEMD: &[&str] = &[
    "nida-onboard-bootstrap.service",
    "nida-onboard-day2.service",
];

const FIXED_ONBOARD_UNITS_OPENRC: &[&str] = &[
    "nida-onboard-bootstrap",
    "nida-onboard-day2",
];

/// OpenRC when the box has runlevels or openrc-run. Debian stays systemd.
pub fn host_uses_openrc() -> bool {
    Path::new("/etc/runlevels").is_dir() || Path::new("/sbin/openrc-run").is_file()
}

/// Pack `units_enable` is ignored. Only the fixed on-box set is eligible.
pub fn fixed_bootstrap_units(pack: &BootstrapPack) -> &'static [&'static str] {
    let _ = &pack.agent.units_enable;
    if host_uses_openrc() {
        FIXED_ONBOARD_UNITS_OPENRC
    } else {
        FIXED_ONBOARD_UNITS_SYSTEMD
    }
}

/// Same ignore rule, explicit init family (tests do not depend on the host).
#[cfg(test)]
pub fn fixed_bootstrap_units_for(pack: &BootstrapPack, openrc: bool) -> &'static [&'static str] {
    let _ = &pack.agent.units_enable;
    if openrc {
        FIXED_ONBOARD_UNITS_OPENRC
    } else {
        FIXED_ONBOARD_UNITS_SYSTEMD
    }
}

fn unit_present(unit: &str) -> bool {
    if host_uses_openrc() {
        return Path::new("/etc/init.d").join(unit).is_file();
    }
    std::process::Command::new("systemctl")
        .args(["list-unit-files", unit])
        .output()
        .map(|o| o.status.success() && String::from_utf8_lossy(&o.stdout).contains(unit))
        .unwrap_or(false)
}

fn run(cmd: &str, args: &[&str]) -> Result<(), String> {
    let st = std::process::Command::new(cmd).args(args).status()
        .map_err(|e| format!("run {cmd}: {e}"))?;
    if st.success() { Ok(()) } else { Err(format!("{cmd} {} exited {st}", args.join(" "))) }
}

fn wg_unit(wg: &PackWireguard) -> String {
    wg_service_name(&wg.interface, host_uses_openrc())
}

/// systemd `wg-quick@iface.service`; OpenRC symlink `wg-quick.iface`.
pub fn wg_service_name(interface: &str, openrc: bool) -> String {
    if openrc {
        format!("wg-quick.{interface}")
    } else {
        format!("wg-quick@{interface}.service")
    }
}

fn enable_unit(unit: &str) -> Result<(), String> {
    if host_uses_openrc() {
        // Already in default is success: golden enables these at image build.
        let st = std::process::Command::new("rc-update")
            .args(["add", unit, "default"])
            .status()
            .map_err(|e| format!("run rc-update: {e}"))?;
        if st.success() {
            return Ok(());
        }
        if Path::new("/etc/runlevels/default").join(unit).exists() {
            return Ok(());
        }
        return Err(format!("rc-update add {unit} default exited {st}"));
    }
    run("systemctl", &["enable", unit])
}

/// Bootstrap must not start its own oneshot: that deadlocks systemd and
/// recurses on OpenRC.
pub fn is_bootstrap_unit(unit: &str) -> bool {
    unit == "nida-onboard-bootstrap" || unit == "nida-onboard-bootstrap.service"
}

/// systemd start args. Day-2 is After=bootstrap, so a blocking start from
/// the oneshot waits forever; --no-block queues the job.
pub fn systemd_start_args(unit: &str) -> Vec<String> {
    if unit == "nida-onboard-day2.service" {
        vec!["start".into(), "--no-block".into(), unit.into()]
    } else {
        vec!["start".into(), unit.into()]
    }
}

fn start_unit(unit: &str) -> Result<(), String> {
    if host_uses_openrc() {
        let running = std::process::Command::new("rc-service")
            .args([unit, "status"])
            .stdout(std::process::Stdio::null())
            .stderr(std::process::Stdio::null())
            .status()
            .map(|s| s.success())
            .unwrap_or(false);
        if running {
            return Ok(());
        }
        return run("rc-service", &[unit, "start"]);
    }
    let args = systemd_start_args(unit);
    let refs: Vec<&str> = args.iter().map(String::as_str).collect();
    run("systemctl", &refs)
}

fn unit_is_active(unit: &str) -> Result<(), String> {
    if host_uses_openrc() {
        return run("rc-service", &[unit, "status"]);
    }
    run("systemctl", &["is-active", unit])
}

fn ensure_openrc_wg_symlink(interface: &str) -> Result<(), String> {
    let init = Path::new("/etc/init.d/wg-quick");
    if !init.is_file() {
        return Err("OpenRC wg-quick init script is missing".into());
    }
    let link = Path::new("/etc/init.d").join(format!("wg-quick.{interface}"));
    #[cfg(unix)]
    {
        let _ = std::fs::remove_file(&link);
        std::os::unix::fs::symlink("wg-quick", &link)
            .map_err(|e| format!("symlink {}: {e}", link.display()))?;
    }
    Ok(())
}

impl StepExecutor for SystemStepExecutor {
    fn apply_wireguard(&mut self, wg: &PackWireguard) -> Result<(), String> {
        if !wg.interface.chars().all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '-') {
            return Err(format!("unsafe wireguard interface name {:?}", wg.interface));
        }
        pack_iface_is_wg_box(wg)?;
        let loaded;
        let privk = if let Some(k) = self.wg_private_b64.as_deref() {
            k
        } else {
            loaded = crate::flow::load_wg_private(&self.state_dir, &crate::tpm::SystemTpm::default())?;
            loaded.as_str()
        };
        let cfg = crate::wgkey::assemble_config(&wg.config_text, privk)?;
        // Runtime plaintext only on tmpfs; durable copy is the sealed blob.
        let run_dir = Path::new("/run/nida/wireguard");
        std::fs::create_dir_all(run_dir).map_err(|e| e.to_string())?;
        let run_path = run_dir.join(format!("{}.conf", wg.interface));
        std::fs::write(&run_path, &cfg).map_err(|e| format!("write {}: {e}", run_path.display()))?;
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let _ = std::fs::set_permissions(&run_path, std::fs::Permissions::from_mode(0o600));
        }
        let etc_dir = Path::new("/etc/wireguard");
        std::fs::create_dir_all(etc_dir).map_err(|e| e.to_string())?;
        let etc_path = etc_dir.join(format!("{}.conf", wg.interface));
        let _ = std::fs::remove_file(&etc_path);
        #[cfg(unix)]
        {
            std::os::unix::fs::symlink(&run_path, &etc_path)
                .map_err(|e| format!("symlink {}: {e}", etc_path.display()))?;
        }
        if host_uses_openrc() {
            ensure_openrc_wg_symlink(&wg.interface)?;
        }
        enable_unit(&wg_unit(wg))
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
        // Pack unit names are ignored. Enable only units that exist on the image.
        let _ = agent.units_enable;
        let units = if host_uses_openrc() {
            FIXED_ONBOARD_UNITS_OPENRC
        } else {
            FIXED_ONBOARD_UNITS_SYSTEMD
        };
        for unit in units {
            if unit_present(unit) {
                enable_unit(unit)?;
            }
        }
        Ok(())
    }
    fn start(&mut self, pack: &BootstrapPack) -> Result<(), String> {
        start_unit(&wg_unit(&pack.wireguard))?;
        for unit in fixed_bootstrap_units(pack) {
            // This process is bootstrap; starting the unit again deadlocks.
            if is_bootstrap_unit(unit) {
                continue;
            }
            if unit_present(unit) {
                start_unit(unit)?;
            }
        }
        Ok(())
    }
    fn self_check(&mut self, pack: &BootstrapPack) -> Result<(), String> {
        unit_is_active(&wg_unit(&pack.wireguard))?;
        let hub = crate::wgkey::hub_pubkey_from_config(&pack.wireguard.config_text);
        // Handshake often lags wg-quick start; retry, keep token via caller.
        for attempt in 1..=15 {
            let out = std::process::Command::new("wg")
                .args(["show", &pack.wireguard.interface, "latest-handshakes"])
                .output()
                .map_err(|e| format!("wg latest-handshakes: {e}"))?;
            if out.status.success() {
                let text = String::from_utf8_lossy(&out.stdout);
                if crate::wgkey::handshake_nonzero_for(&text, hub.as_deref()) {
                    return Ok(());
                }
            }
            if attempt < 15 {
                std::thread::sleep(std::time::Duration::from_secs(2));
            }
        }
        Err("wireguard handshake is 0".into())
    }
    fn start_tunnel(&mut self, wg: &PackWireguard) -> Result<(), String> {
        pack_iface_is_wg_box(wg)?;
        start_unit(&wg_unit(wg))
    }
    fn stop_wireguard(&mut self, wg: &PackWireguard) -> Result<(), String> {
        pack_iface_is_wg_box(wg)?;
        let unit = wg_unit(wg);
        if host_uses_openrc() {
            return run("rc-service", &[unit.as_str(), "stop"]);
        }
        run("systemctl", &["stop", unit.as_str()])
    }
}

fn pack_iface_is_wg_box(wg: &PackWireguard) -> Result<(), String> {
    if wg.interface != "wg-box" {
        return Err(format!("wireguard interface {:?} is not wg-box", wg.interface));
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::transport::fakes::{FakeSleeper, FakeTransport};

    const PACK: &str = r#"{"schema_version":"1","box":{"name":"acme01"},
      "apply_order":["wireguard","agent","start","self_check"],
      "wireguard":{"interface":"wg-box","config_text":"[Interface]\nAddress = 10.96.0.2/32\n"},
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
    fn foreign_unit_is_not_in_fixed_set() {
        let mut p = pack();
        p.agent.units_enable = vec!["evil.service".into(), "vlanit-agent.service".into()];
        let units = fixed_bootstrap_units_for(&p, false);
        assert!(!units.iter().any(|u| *u == "evil.service" || *u == "vlanit-agent.service"));
        assert!(units.contains(&"nida-onboard-day2.service"));
        let openrc = fixed_bootstrap_units_for(&p, true);
        assert!(!openrc.iter().any(|u| *u == "evil.service" || *u == "vlanit-agent.service"));
        assert_eq!(openrc, &["nida-onboard-bootstrap", "nida-onboard-day2"]);
        assert_eq!(wg_service_name("wg-box", true), "wg-quick.wg-box");
        assert_eq!(wg_service_name("wg-box", false), "wg-quick@wg-box.service");
    }

    #[test]
    fn ready_report_includes_trust() {
        let r = ready_report();
        let steps: Vec<&str> = r["steps"].as_array().unwrap().iter()
            .map(|s| s["step"].as_str().unwrap()).collect();
        assert_eq!(steps, ready_steps());
        assert!(steps.contains(&"trust"));
        assert_eq!(r["status"], "ready");
    }

    #[test]
    fn bootstrap_unit_is_not_started_from_bootstrap() {
        assert!(is_bootstrap_unit("nida-onboard-bootstrap.service"));
        assert!(is_bootstrap_unit("nida-onboard-bootstrap"));
        assert!(!is_bootstrap_unit("nida-onboard-day2.service"));
        assert!(!is_bootstrap_unit("nida-onboard-day2"));
    }

    #[test]
    fn day2_systemd_start_is_nonblocking() {
        assert_eq!(
            systemd_start_args("nida-onboard-day2.service"),
            vec!["start", "--no-block", "nida-onboard-day2.service"]
        );
        assert_eq!(
            systemd_start_args("wg-quick@wg-box.service"),
            vec!["start", "wg-quick@wg-box.service"]
        );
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

    #[test]
    fn pack_private_key_is_not_retried() {
        let bad = r#"{"schema_version":"1","box":{"name":"acme01"},
          "wireguard":{"interface":"wg-box","config_text":"[Interface]\nPrivateKey = X\n"},
          "agent":{}}"#;
        let t = FakeTransport::new(vec![FakeTransport::ok_json(200, bad)]);
        let s = FakeSleeper::default();
        let e = fetch_pack_with_retry(&t, "https://portal.example/agent/bootstrap-pack",
            "tok", &s, 6).unwrap_err();
        assert!(e.contains("PrivateKey"), "{e}");
        assert_eq!(t.requests.borrow().len(), 1);
        assert!(s.sleeps.borrow().is_empty());
    }
}
