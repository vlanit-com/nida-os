//! nida-onboard: Nida Edge enrol (code+MAC) + thin bootstrap + day-2 pull.
//! Spec: pbx-box-standard openspec/changes/box-onboard-client-mac-trust/ (#1342/#1345).

mod bootstrap;
mod connect;
mod contracts;
mod day2;
mod disk;
mod enrol;
mod flow;
mod mac;
mod portal;
mod state;
mod tpm;
mod transport;
mod ui;
mod wgkey;

use connect::Screen;
use day2::{
    delay_after, load_pinned_keys, portal_key_required, wait_until_ready, would_leave_the_tunnel,
    Day2Poller, Ed25519Verifier, FileDay2Applier, PollError, PollOutcome, FIRST_PULL_DELAY,
    IMAGE_KEYS_FILE, RETRY_DELAY, TUNNEL_LINK,
};
use enrol::{BoundBoxName, EnrolForm};
use mac::{claim_mac, nic_choice_needed, parse_nic_choice, up_claimable, NicSource, SystemNicSource};
use std::io::{self, IsTerminal, Write};
use state::{clear_skip, default_state_dir, write_skip, OnboardState};
use tpm::SystemTpm;
use std::path::PathBuf;
use std::time::Duration;
use transport::{Sleeper, UreqTransport};

const CONNECT_RETRY: Duration = Duration::from_secs(15);

struct RealSleeper;
impl Sleeper for RealSleeper {
    fn sleep(&self, d: Duration) {
        if !d.is_zero() {
            std::thread::sleep(d);
        }
    }
}

fn arg(args: &[String], flag: &str) -> Option<String> {
    args.windows(2).find(|w| w[0] == flag).map(|w| w[1].clone())
}
fn has(args: &[String], flag: &str) -> bool {
    args.iter().any(|a| a == flag)
}
fn env_or(args: &[String], flag: &str, env: &str) -> Option<String> {
    arg(args, flag).or_else(|| std::env::var(env).ok()).filter(|s| !s.is_empty())
}

/// Bound box name: --box-name (provisioning unit), NIDA_BOX_NAME, state file.
fn resolve_box_name(args: &[String], state: &OnboardState, dir: &std::path::Path) -> Option<String> {
    env_or(args, "--box-name", "NIDA_BOX_NAME")
        .or_else(|| state.bound_box_name(dir))
        .filter(|s| !s.is_empty())
}

/// Portal box id: 3–6 lowercase letters then two digits (`^[a-z]{3,6}[0-9]{2}$`).
fn box_name_ok(name: &str) -> bool {
    let s = name.trim().as_bytes();
    if s.len() < 5 || s.len() > 8 {
        return false;
    }
    let (letters, digits) = s.split_at(s.len() - 2);
    letters.len() >= 3
        && letters.len() <= 6
        && letters.iter().all(|c| c.is_ascii_lowercase())
        && digits.iter().all(|c| c.is_ascii_digit())
}

fn accept_box_name(raw: &str) -> Result<String, String> {
    let name = raw.trim();
    if name.is_empty() {
        return Err("box name is empty: type the name shown by Nida Portal".into());
    }
    if !box_name_ok(name) {
        return Err(format!(
            "invalid box name {name:?}: must match ^[a-z]{{3,6}}[0-9]{{2}}$ (name shown by Nida Portal)"
        ));
    }
    Ok(name.to_string())
}

fn read_box_name_from_tty() -> Result<String, String> {
    if ui::lang_ru() {
        eprint!("Имя оборудования с экрана Nida Portal: ");
    } else {
        eprint!("Box name from the Nida Portal screen: ");
    }
    let _ = io::stderr().flush();
    let mut line = String::new();
    io::stdin()
        .read_line(&mut line)
        .map_err(|e| format!("read box name: {e}"))?;
    Ok(line)
}

/// Enrol name: existing sources, else a TTY prompt, else fail asking for --box-name.
fn require_enrol_box_name(
    resolved: Option<String>,
    is_tty: bool,
    prompt_line: impl FnOnce() -> Result<String, String>,
) -> Result<String, String> {
    if let Some(raw) = resolved {
        return accept_box_name(&raw);
    }
    if !is_tty {
        return Err(
            "no box name: pass --box-name with the name shown by Nida Portal".into(),
        );
    }
    let line = prompt_line()?;
    if line.trim().is_empty() {
        return Err("box name is empty: type the name shown by Nida Portal".into());
    }
    accept_box_name(&line)
}

/// `--iface` wins. Several UP NICs on a terminal: ask. Otherwise auto.
fn resolve_iface(args: &[String], source: &dyn NicSource) -> Result<Option<String>, String> {
    if let Some(name) = arg(args, "--iface") {
        return Ok(Some(name));
    }
    let up = up_claimable(&source.list());
    if !nic_choice_needed(up.len(), io::stdin().is_terminal(), false) {
        return Ok(None);
    }
    let default = claim_mac(source, None).ok();
    if ui::lang_ru() {
        eprintln!("Несколько сетевых карт. Выберите MAC для портала:");
    } else {
        eprintln!("Several network interfaces. Choose the MAC for the portal:");
    }
    let mut default_idx = 1usize;
    for (i, nic) in up.iter().enumerate() {
        let mark = if default.as_deref() == Some(nic.mac.as_str()) {
            default_idx = i + 1;
            if ui::lang_ru() { "  [по умолчанию]" } else { "  [default]" }
        } else {
            ""
        };
        eprintln!("  {}) {}  {}{}", i + 1, nic.name, nic.mac, mark);
    }
    if ui::lang_ru() {
        eprint!("Номер [{default_idx}]: ");
    } else {
        eprint!("Number [{default_idx}]: ");
    }
    let _ = io::stderr().flush();
    let mut line = String::new();
    io::stdin().read_line(&mut line).map_err(|e| format!("read choice: {e}"))?;
    let idx = parse_nic_choice(&line, default_idx, up.len())?;
    Ok(Some(up[idx].name.clone()))
}

fn pinned_keys(dir: &std::path::Path) -> Ed25519Verifier {
    let mut keys = load_pinned_keys(&[PathBuf::from(IMAGE_KEYS_FILE), dir.join("portal-signing-keys.json")]);
    // Corrupt pin already set require: optional mode must not accept unsigned docs.
    if !keys.require {
        keys.require = portal_key_required();
    }
    if keys.keys_b64.is_empty() && !keys.require {
        eprintln!("nida-onboard: portal signing key is not pinned; day-2 accepts documents without a signature check");
    }
    keys
}

fn poll_loop(
    state: &mut OnboardState,
    dir: &std::path::Path,
    once: bool,
    tpm: &dyn tpm::Tpm,
    sleeper: &dyn Sleeper,
) -> Result<(), String> {
    wait_until_ready(
        state,
        || OnboardState::load_with_tpm(dir, Some(tpm)),
        sleeper,
        !once,
    )?;
    let transport = UreqTransport::new(Duration::from_secs(30));
    let verifier = pinned_keys(dir);
    let applier = FileDay2Applier { state_dir: dir.to_path_buf() };
    let poller = Day2Poller { transport: &transport, verifier: &verifier, applier: &applier };
    let _ = FIRST_PULL_DELAY; // first pull below runs immediately, no sleep before it
    loop {
        let polled = if state.bootstrap_ready() && would_leave_the_tunnel(state, std::path::Path::new(TUNNEL_LINK)) {
            Err(PollError::Retryable("the tunnel is down, so the portal was not asked".into()))
        } else {
            poller.poll_once(state)
        };
        let delay = match polled {
            Ok(PollOutcome::Applied { rev }) => {
                println!("nida-onboard: desired-state rev {rev} applied and reported");
                PollOutcome::UpToDate.delay(state)
            }
            Ok(PollOutcome::UpToDate) => {
                println!("nida-onboard: desired state up to date (rev {})", state.applied_rev);
                PollOutcome::UpToDate.delay(state)
            }
            Err(PollError::NotReady) => {
                if once {
                    return Err("not bootstrap-ready".into());
                }
                eprintln!("nida-onboard: not bootstrap-ready; waiting {}s", RETRY_DELAY.as_secs());
                wait_until_ready(
                    state,
                    || OnboardState::load_with_tpm(dir, Some(tpm)),
                    sleeper,
                    true,
                )?;
                Duration::ZERO
            }
            Err(e) => {
                let wait = delay_after(&e, state);
                eprintln!("nida-onboard: {e}; retry in {}s", wait.as_secs());
                wait
            }
        };
        state.save(dir)?;
        if once {
            return Ok(());
        }
        sleeper.sleep(delay);
    }
}

fn run() -> Result<(), String> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let cmd = args.first().map(String::as_str).unwrap_or("");
    let dir = PathBuf::from(env_or(&args, "--state-dir", "NIDA_ONBOARD_DIR")
        .unwrap_or_else(default_state_dir));
    let tpm = SystemTpm::default();
    let mut state = OnboardState::load_with_tpm(&dir, Some(&tpm));
    let source = SystemNicSource;
    let sleeper = RealSleeper;

    match cmd {
        "mac" => {
            let picker = resolve_iface(&args, &source)?;
            let chosen = claim_mac(&source, picker.as_deref())?;
            println!("{chosen}");
            for nic in source.list() {
                println!("{} {} up={} loopback={}", nic.name, nic.mac, nic.up, nic.loopback);
            }
            Ok(())
        }
        "render-ui" => {
            let name = resolve_box_name(&args, &state, &dir).unwrap_or_default();
            let nics = source.list();
            let selected = claim_mac(&source, None).unwrap_or_default();
            print!("{}", ui::render_enrol_html(&name, &nics, &selected));
            Ok(())
        }
        "connect" => {
            let portal = portal::resolve_portal_url(arg(&args, "--portal-url").as_deref(), &dir);
            let transport = UreqTransport::new(Duration::from_secs(30));
            let screen = connect::ConsoleScreen::default();
            let facts = connect::facts_from_system();
            loop {
                let mut exec = bootstrap::SystemStepExecutor {
                    state_dir: dir.clone(),
                    wg_private_b64: None,
                };
                match connect::connect_and_tunnel(
                    &mut state, &dir, &transport, &portal, &facts, &screen, &sleeper, &mut exec, &tpm,
                ) {
                    Ok(()) => break,
                    // The service of the first boot: one fault must not leave the screen without a code until a reboot.
                    Err(e) if has(&args, "--loop") => {
                        screen.notice(&format!("This edge cannot connect yet: {e}. It tries again by itself."));
                        sleeper.sleep(CONNECT_RETRY);
                        state = OnboardState::load_with_tpm(&dir, Some(&tpm));
                    }
                    Err(e) => return Err(e),
                }
            }
            clear_skip(&dir);
            Ok(())
        }
        "enrol" => {
            let portal = portal::resolve_portal_url(arg(&args, "--portal-url").as_deref(), &dir);
            let code = env_or(&args, "--code", "NIDA_ENROL_CODE")
                .ok_or("missing --code (or NIDA_ENROL_CODE)")?;
            let bound_name = require_enrol_box_name(
                resolve_box_name(&args, &state, &dir),
                io::stdin().is_terminal(),
                read_box_name_from_tty,
            )?;
            let iface = resolve_iface(&args, &source)?;
            let mac = claim_mac(&source, iface.as_deref())?;
            let transport = UreqTransport::new(Duration::from_secs(30));
            let mut exec = bootstrap::SystemStepExecutor {
                state_dir: dir.clone(),
                wg_private_b64: None,
            };
            flow::enrol_and_bootstrap(&mut state, &dir, &transport, &portal,
                &EnrolForm { code, mac }, &BoundBoxName(bound_name), &sleeper, &mut exec, &tpm)?;
            exec.wg_private_b64 = flow::load_wg_private(&dir, &tpm).ok();
            clear_skip(&dir);
            println!("nida-onboard: enrolled {} and bootstrap-ready", state.node_key.as_deref().unwrap_or("?"));
            poll_loop(&mut state, &dir, !has(&args, "--loop"), &tpm, &sleeper)
        }
        "skip" => {
            write_skip(&dir)?;
            println!("nida-onboard: portal setup skipped");
            Ok(())
        }
        "unskip" => {
            clear_skip(&dir);
            println!("nida-onboard: portal setup unskipped");
            Ok(())
        }
        "bootstrap" => {
            let transport = UreqTransport::new(Duration::from_secs(30));
            let portal = portal::resolve_portal_url(arg(&args, "--portal-url").as_deref(), &dir);
            let mut exec = bootstrap::SystemStepExecutor {
                state_dir: dir.clone(),
                wg_private_b64: flow::load_wg_private(&dir, &tpm).ok(),
            };
            flow::bootstrap_from_state(&mut state, &dir, &transport, &sleeper, &mut exec, &tpm, &portal)?;
            println!("nida-onboard: bootstrap-ready");
            poll_loop(&mut state, &dir, !has(&args, "--loop"), &tpm, &sleeper)
        }
        "day2" => poll_loop(&mut state, &dir, !has(&args, "--loop"), &tpm, &sleeper),
        _ => Err(format!(
            "usage: nida-onboard <mac|connect|enrol|bootstrap|day2|render-ui|skip|unskip> \
             [--portal-url URL] [--code CODE] [--box-name NAME] [--iface NIC] [--loop] [--state-dir DIR] \
             (got {cmd:?})")),
    }
}

fn main() {
    match run() {
        Ok(()) => {}
        Err(e) => {
            eprintln!("nida-onboard: {e}");
            std::process::exit(1);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::{accept_box_name, box_name_ok, require_enrol_box_name};

    #[test]
    fn crate_is_nida_onboard() {
        assert_eq!(env!("CARGO_PKG_NAME"), "nida-onboard");
    }

    #[test]
    fn missing_name_without_tty_fails() {
        let e = require_enrol_box_name(None, false, || {
            panic!("must not prompt when stdin is not a TTY")
        })
        .unwrap_err();
        assert!(e.contains("--box-name"), "{e}");
        assert!(e.contains("Nida Portal"), "{e}");
        assert!(!e.contains("box-name file"), "{e}");
    }

    #[test]
    fn invalid_name_fails() {
        for bad in ["", "ab01", "Acme01", "acme1", "acme001", "abcdefg01", "acme0a", "ACME01"] {
            assert!(accept_box_name(bad).is_err(), "{bad}");
            assert!(!box_name_ok(bad), "{bad}");
        }
        assert!(require_enrol_box_name(Some("ACME01".into()), false, || panic!()).is_err());
        assert!(require_enrol_box_name(None, true, || Ok("\n".into())).is_err());
        assert!(require_enrol_box_name(None, true, || Ok("  BAD  \n".into())).is_err());
    }

    #[test]
    fn valid_name_accepted_by_validator() {
        assert_eq!(accept_box_name("acme01").unwrap(), "acme01");
        assert_eq!(accept_box_name("  nida99  ").unwrap(), "nida99");
        assert_eq!(accept_box_name("abc01").unwrap(), "abc01");
        assert_eq!(accept_box_name("abcdef12").unwrap(), "abcdef12");
        assert!(box_name_ok("acme01"));
        assert_eq!(
            require_enrol_box_name(None, true, || Ok("  acme01  \n".into())).unwrap(),
            "acme01"
        );
        assert_eq!(
            require_enrol_box_name(Some("nida01".into()), false, || panic!()).unwrap(),
            "nida01"
        );
    }
}
