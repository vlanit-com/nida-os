//! Edge asks the portal, shows a code, waits for «Connect», then builds wg-box.
//! Contract: pbx-box-standard #3341 (`POST /api/edge/ask|poll|tunnel`).
//! Private key never leaves the box. Old enrol stays a separate command.

use crate::bootstrap::StepExecutor;
use crate::contracts::{BootstrapPack, PackAgent, PackBox, PackWireguard};
use crate::flow::{self, ensure_wg_keys};
use crate::state::{OnboardState, Phase};
use crate::tpm::{self, Tpm};
use crate::transport::{Sleeper, Transport};
use base64::{engine::general_purpose::URL_SAFE_NO_PAD, Engine};
use rand::RngCore;
use serde_json::{json, Value};
use std::net::Ipv4Addr;
use std::path::{Path, PathBuf};
use std::time::Duration;

pub const QUESTION_FILE: &str = "question.json";
pub const ANSWER_FILE: &str = "connect-answer.json";
pub const WG_FILE: &str = "connect-wg.json";
const ASK_SECRET: &str = "ask_secret";
const BOX_TOKEN: &str = "box_token";
const WAIT_NET: Duration = Duration::from_secs(10);
const WAIT_DENIED: Duration = Duration::from_secs(60);
const BLANK: &[&str] = &[
    "", "default string", "to be filled by o.e.m.", "system serial number",
    "system product name", "none", "not specified", "o.e.m.", "0", "123456789",
];

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Facts {
    pub model: String,
    pub serial: String,
    pub version: String,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Shown {
    pub code: String,
    pub link: String,
    pub left: u64,
    pub every: u64,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Tunnel {
    pub address: String,
    pub hub_key: String,
    pub hub_endpoint: String,
    pub allowed_ips: Vec<String>,
    pub keepalive: u64,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Connected {
    pub name: String,
    pub token: String,
    pub agent_url: String,
    pub tunnel: Tunnel,
}

pub trait Screen {
    fn waiting(&self, facts: &Facts, shown: &Shown);
    fn line(&self, msg: &str);
}

pub struct ConsoleScreen;

impl Screen for ConsoleScreen {
    fn waiting(&self, facts: &Facts, shown: &Shown) {
        let text = render_waiting(facts, shown);
        print!("{text}");
        let _ = std::io::Write::flush(&mut std::io::stdout());
        if let Ok(mut tty) = std::fs::OpenOptions::new().write(true).open("/dev/tty1") {
            let _ = std::io::Write::write_all(&mut tty, b"\x1b[2J\x1b[H");
            let _ = std::io::Write::write_all(&mut tty, text.as_bytes());
        }
    }
    fn line(&self, msg: &str) {
        println!("{msg}");
    }
}

fn setup_lang_ru() -> bool {
    crate::ui::lang_ru()
}

pub fn render_waiting(facts: &Facts, shown: &Shown) -> String {
    let portal = shown.link.split("/add").next().unwrap_or("");
    if setup_lang_ru() {
        format!(
            "\n NIDA EDGE\n\n Подключите этот edge\n Модель: {}\n Серийный номер: {}\n Код: {}\n Откройте {}/add и введите код\n Код действует ещё {} с.\n 1  Отсканируйте или введите код\n 2  Войдите в Nida Portal\n 3  Нажмите Connect\n",
            dash(&facts.model),
            dash(&facts.serial),
            shown.code,
            portal,
            shown.left
        )
    } else {
        format!(
            "\n NIDA EDGE\n\n Connect this edge\n Model: {}\n Serial: {}\n Code: {}\n Open {}/add and type the code\n This code works for {} more seconds.\n 1  Scan or type the code\n 2  Sign in to Nida Portal\n 3  Tap Connect\n",
            dash(&facts.model),
            dash(&facts.serial),
            shown.code,
            portal,
            shown.left
        )
    }
}

fn dash(s: &str) -> &str {
    if s.is_empty() { "—" } else { s }
}

pub fn new_request_id() -> String {
    let mut bytes = [0u8; 24];
    rand::rngs::OsRng.fill_bytes(&mut bytes);
    URL_SAFE_NO_PAD.encode(bytes)
}

pub fn request_id_ok(id: &str) -> bool {
    let n = id.len();
    (32..=64).contains(&n) && id.chars().all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_')
}

pub fn facts_from_system() -> Facts {
    let maker = dmi(&["sys_vendor", "board_vendor"]);
    let model = dmi(&["product_name", "board_name"]);
    let name = if maker.is_empty() || model.to_ascii_lowercase().starts_with(&maker.to_ascii_lowercase()) {
        model
    } else {
        format!("{maker} {model}").trim().to_string()
    };
    Facts {
        model: name.chars().take(80).collect(),
        serial: dmi(&["product_serial", "board_serial", "chassis_serial"]),
        version: os_version(),
    }
}

fn dmi(names: &[&str]) -> String {
    for n in names {
        let path = format!("/sys/class/dmi/id/{n}");
        if let Ok(raw) = std::fs::read_to_string(&path) {
            let v: String = raw.chars().filter(|c| c.is_ascii_graphic() || *c == ' ').collect();
            let v = v.trim();
            if !BLANK.iter().any(|b| v.eq_ignore_ascii_case(b)) {
                return v.chars().take(80).collect();
            }
        }
    }
    String::new()
}

fn os_version() -> String {
    if let Ok(motd) = std::fs::read_to_string("/etc/motd") {
        if let Some(rest) = motd.strip_prefix("Nida OS ") {
            let ver = rest.split_whitespace().next().unwrap_or("").trim_matches(|c| c == '—' || c == '-');
            if !ver.is_empty() {
                return ver.chars().take(40).collect();
            }
        }
    }
    env!("CARGO_PKG_VERSION").into()
}

fn question_path(dir: &Path) -> PathBuf { dir.join(QUESTION_FILE) }
fn answer_path(dir: &Path) -> PathBuf { dir.join(ANSWER_FILE) }
pub fn wg_path(dir: &Path) -> PathBuf { dir.join(WG_FILE) }

fn write_private(path: &Path, body: &str) -> Result<(), String> {
    if let Some(parent) = path.parent() {
        std::fs::create_dir_all(parent).map_err(|e| format!("create {}: {e}", parent.display()))?;
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let _ = std::fs::set_permissions(parent, std::fs::Permissions::from_mode(0o700));
        }
    }
    let tmp = path.with_extension("tmp");
    std::fs::write(&tmp, body).map_err(|e| format!("write {}: {e}", tmp.display()))?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let _ = std::fs::set_permissions(&tmp, std::fs::Permissions::from_mode(0o600));
    }
    std::fs::rename(&tmp, path).map_err(|e| format!("rename {}: {e}", path.display()))
}

fn forget(path: &Path) {
    let _ = std::fs::remove_file(path);
}

fn seal_named(dir: &Path, tpm: &dyn Tpm, name: &str, plain: &str) -> Result<(), String> {
    if !tpm.usable() {
        return Err("TPM 2.0 is not usable: refusing to store secrets in the clear".into());
    }
    let blob = tpm.seal(name, plain.as_bytes())?;
    tpm::write_sealed(dir, name, &blob)
}

fn unseal_named(dir: &Path, tpm: &dyn Tpm, name: &str) -> Result<String, String> {
    if !tpm.usable() {
        return Err("TPM 2.0 is not usable: unseal refused".into());
    }
    let blob = tpm::read_sealed(dir, name)?;
    let plain = tpm.unseal(name, &blob)?;
    String::from_utf8(plain).map_err(|e| e.to_string())
}

fn forget_ask(dir: &Path) {
    forget(&question_path(dir));
    forget(&tpm::sealed_path(dir, ASK_SECRET));
}

#[derive(Debug, Clone)]
struct Question {
    request_id: String,
    public_key: String,
    secret: String,
}

fn load_question(dir: &Path, public_key: &str, tpm: &dyn Tpm) -> Result<Question, String> {
    if let Ok(raw) = std::fs::read_to_string(question_path(dir)) {
        if let Ok(v) = serde_json::from_str::<Value>(&raw) {
            let id = v.get("request_id").and_then(Value::as_str).unwrap_or("");
            let key = v.get("public_key").and_then(Value::as_str).unwrap_or("");
            if key == public_key && request_id_ok(id) {
                let leftover = v.get("secret").and_then(Value::as_str).unwrap_or("");
                let secret = if !leftover.is_empty() {
                    seal_named(dir, tpm, ASK_SECRET, leftover)?;
                    write_private(&question_path(dir), &json!({
                        "request_id": id,
                        "public_key": public_key,
                    }).to_string())?;
                    leftover.to_string()
                } else if tpm::sealed_path(dir, ASK_SECRET).is_file() {
                    unseal_named(dir, tpm, ASK_SECRET)?
                } else {
                    String::new()
                };
                return Ok(Question {
                    request_id: id.to_string(),
                    public_key: public_key.to_string(),
                    secret,
                });
            }
        }
    }
    Ok(Question {
        request_id: new_request_id(),
        public_key: public_key.to_string(),
        secret: String::new(),
    })
}

fn save_question(dir: &Path, q: &Question, tpm: &dyn Tpm) -> Result<(), String> {
    if !q.secret.is_empty() {
        seal_named(dir, tpm, ASK_SECRET, &q.secret)?;
    }
    write_private(&question_path(dir), &json!({
        "request_id": q.request_id,
        "public_key": q.public_key,
    }).to_string())
}

fn persist_answer(dir: &Path, tpm: &dyn Tpm, public_key: &str, got: &Value, ans: &Connected) -> Result<(), String> {
    seal_named(dir, tpm, BOX_TOKEN, &ans.token)?;
    let mut stored = got.clone();
    if let Some(obj) = stored.as_object_mut() {
        obj.remove("token");
        obj.insert("key".into(), json!(public_key));
    }
    write_private(&answer_path(dir), &stored.to_string())
}

fn load_answer(dir: &Path, tpm: &dyn Tpm, public_key: &str) -> Result<Option<Connected>, String> {
    let Ok(raw) = std::fs::read_to_string(answer_path(dir)) else { return Ok(None) };
    let Ok(mut v) = serde_json::from_str::<Value>(&raw) else { return Ok(None) };
    if v.get("key").and_then(Value::as_str) != Some(public_key) {
        return Ok(None);
    }
    if let Some(tok) = v.get("token").and_then(Value::as_str).filter(|s| !s.is_empty()) {
        seal_named(dir, tpm, BOX_TOKEN, tok)?;
        if let Some(obj) = v.as_object_mut() {
            obj.remove("token");
        }
        write_private(&answer_path(dir), &v.to_string())?;
    }
    let token = unseal_named(dir, tpm, BOX_TOKEN)?;
    if let Some(obj) = v.as_object_mut() {
        obj.insert("token".into(), json!(token));
    }
    Ok(Some(parse_connected(&v, public_key)?))
}

fn parse_json(body: &str) -> Value {
    serde_json::from_str(body).unwrap_or(Value::Null)
}

fn code_ok(code: &str) -> bool {
    let b = code.as_bytes();
    b.len() == 9 && b[4] == b' ' && b[..4].iter().chain(b[5..].iter()).all(|c| c.is_ascii_uppercase() || c.is_ascii_digit())
}

pub fn shown_from(got: &Value, portal: &str) -> Option<Shown> {
    let code = got.get("code")?.as_str()?;
    if !code_ok(code) {
        return None;
    }
    let link = got.get("link")?.as_str()?;
    let want = format!("{}/add?code={}", portal.trim_end_matches('/'), code.replace(' ', ""));
    if link != want {
        return None;
    }
    let left = got.get("expires_in").and_then(Value::as_u64).unwrap_or(900).min(86400);
    let every = got.get("every").and_then(Value::as_u64).filter(|n| (2..=60).contains(n)).unwrap_or(5);
    Some(Shown { code: code.to_string(), link: link.to_string(), left, every })
}

fn secret_ok(s: &str) -> bool {
    let n = s.len();
    (32..=200).contains(&n) && s.chars().all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_')
}

fn name_ok(name: &str) -> bool {
    let b = name.as_bytes();
    if b.is_empty() || b.len() > 32 {
        return false;
    }
    let alnum = |c: u8| c.is_ascii_lowercase() || c.is_ascii_digit();
    alnum(b[0]) && alnum(*b.last().unwrap()) && b.iter().all(|c| alnum(*c) || *c == b'-')
}

fn token_ok(token: &str) -> bool {
    let n = token.len();
    (20..=300).contains(&n) && token.chars().all(|c| c.is_ascii_alphanumeric() || "._~+/=-".contains(c))
}

fn key_ok(key: &str) -> bool {
    use base64::engine::general_purpose::STANDARD as B64;
    B64.decode(key).ok().filter(|r| r.len() == 32 && r.iter().any(|b| *b != 0)).is_some()
        && key.len() == 44
}

fn private_slash32(text: &str) -> Result<String, String> {
    let (ip, prefix) = text.split_once('/').ok_or_else(|| format!("tunnel cidr {text}"))?;
    if prefix != "32" {
        return Err(format!("tunnel cidr {text} is not /32"));
    }
    let addr: Ipv4Addr = ip.parse().map_err(|_| format!("tunnel cidr {text}"))?;
    if addr.octets()[0] != 10 {
        return Err(format!("tunnel cidr {text} is not in 10.0.0.0/8"));
    }
    Ok(format!("{addr}/32"))
}

fn endpoint_ok(end: &str) -> bool {
    let Some((host, port)) = end.rsplit_once(':') else { return false };
    if host.is_empty() || host.len() > 253 {
        return false;
    }
    let host_ok = host.chars().all(|c| c.is_ascii_alphanumeric() || c == '.' || c == '-')
        && host.chars().next().is_some_and(|c| c.is_ascii_alphanumeric())
        && host.chars().last().is_some_and(|c| c.is_ascii_alphanumeric());
    host_ok && port.parse::<u16>().ok().is_some_and(|p| p > 0)
}

fn agent_url_ok(url: &str, allowed: &[String]) -> bool {
    let rest = url.strip_prefix("https://").or_else(|| url.strip_prefix("http://"));
    let Some(rest) = rest else { return false };
    let host = rest.split('/').next().unwrap_or("");
    let ip = host.split(':').next().unwrap_or("");
    if ip.parse::<Ipv4Addr>().is_err() {
        return false;
    }
    allowed.iter().any(|a| a == &format!("{ip}/32"))
}

pub fn parse_connected(got: &Value, public_key: &str) -> Result<Connected, String> {
    if got.to_string().to_ascii_lowercase().contains("privatekey") {
        return Err("connected answer carries PrivateKey".into());
    }
    let name = got.get("name").and_then(Value::as_str).unwrap_or("");
    if !name_ok(name) {
        return Err("connected name rejected".into());
    }
    let token = got.get("token").and_then(Value::as_str).unwrap_or("");
    if !token_ok(token) {
        return Err("connected token rejected".into());
    }
    let agent_url = got.get("agent_url").and_then(Value::as_str).unwrap_or("").to_string();
    let t = got.get("tunnel").ok_or("connected missing tunnel")?;
    let address = private_slash32(t.get("address").and_then(Value::as_str).unwrap_or(""))?;
    let hub_key = t.get("hub_key").and_then(Value::as_str).unwrap_or("");
    if !key_ok(hub_key) || hub_key == public_key {
        return Err("connected hub_key rejected".into());
    }
    let hub_endpoint = t.get("hub_endpoint").and_then(Value::as_str).unwrap_or("");
    if !endpoint_ok(hub_endpoint) {
        return Err("connected hub_endpoint rejected".into());
    }
    let ways = t.get("allowed_ips").and_then(Value::as_array).ok_or("connected allowed_ips")?;
    if ways.is_empty() || ways.len() > 4 {
        return Err("connected allowed_ips rejected".into());
    }
    let mut allowed_ips = Vec::new();
    for w in ways {
        let cidr = private_slash32(w.as_str().unwrap_or(""))?;
        if cidr == address {
            return Err("connected allowed_ips includes own address".into());
        }
        allowed_ips.push(cidr);
    }
    let keepalive = t.get("keepalive").and_then(Value::as_u64).unwrap_or(25);
    if !(5..=120).contains(&keepalive) {
        return Err("connected keepalive rejected".into());
    }
    if !agent_url_ok(&agent_url, &allowed_ips) {
        return Err("connected agent_url rejected".into());
    }
    Ok(Connected {
        name: name.to_string(),
        token: token.to_string(),
        agent_url,
        tunnel: Tunnel {
            address,
            hub_key: hub_key.to_string(),
            hub_endpoint: hub_endpoint.to_string(),
            allowed_ips,
            keepalive,
        },
    })
}

pub fn wg_config_text(ans: &Connected) -> String {
    format!(
        "[Interface]\nAddress = {}\nMTU = 1420\n\n[Peer]\nPublicKey = {}\nEndpoint = {}\nAllowedIPs = {}\nPersistentKeepalive = {}\n",
        ans.tunnel.address,
        ans.tunnel.hub_key,
        ans.tunnel.hub_endpoint,
        ans.tunnel.allowed_ips.join(", "),
        ans.tunnel.keepalive
    )
}

pub fn pack_wireguard(ans: &Connected) -> PackWireguard {
    PackWireguard {
        interface: "wg-box".into(),
        config_text: wg_config_text(ans),
        enable_unit: None,
    }
}

fn start_pack(ans: &Connected) -> BootstrapPack {
    BootstrapPack {
        schema_version: Some("1".into()),
        r#box: PackBox { name: ans.name.clone() },
        apply_order: None,
        wireguard: pack_wireguard(ans),
        agent: PackAgent {
            url: Some(ans.agent_url.clone()),
            node_key: Some(ans.name.clone()),
            token_already_held: None,
            units_enable: Vec::new(),
            config_pull: Some("/agent/config".into()),
            state_push: Some("/agent/state".into()),
            poll_interval_seconds: None,
            signing_keys: Default::default(),
        },
        self_check: None,
        report: None,
    }
}

fn join(portal: &str, path: &str) -> String {
    format!("{}{path}", portal.trim_end_matches('/'))
}

fn pause(got: &Value) -> Duration {
    Duration::from_secs(got.get("every").and_then(Value::as_u64).filter(|n| (2..=60).contains(n)).unwrap_or(5))
}

/// Ask/poll until the portal answers connected. Writes the answer before return.
pub fn wait_connected(
    dir: &Path,
    transport: &dyn Transport,
    portal: &str,
    public_key: &str,
    facts: &Facts,
    screen: &dyn Screen,
    sleeper: &dyn Sleeper,
    tpm: &dyn Tpm,
) -> Result<Connected, String> {
    if let Some(ans) = load_answer(dir, tpm, public_key)? {
        return Ok(ans);
    }
    loop {
        let mut q = load_question(dir, public_key, tpm)?;
        save_question(dir, &q, tpm)?;
        let (status, got) = if q.secret.is_empty() {
            let body = json!({
                "public_key": public_key,
                "request_id": q.request_id,
                "model": facts.model,
                "serial": facts.serial,
                "version": facts.version,
                "sticker": "",
            });
            match transport.post_json(&join(portal, "/api/edge/ask"), None, &body) {
                Ok(r) => (r.status, parse_json(&r.body)),
                Err(_) => {
                    sleeper.sleep(WAIT_NET);
                    continue;
                }
            }
        } else {
            match transport.post_json(&join(portal, "/api/edge/poll"), Some(&q.secret), &json!({})) {
                Ok(r) => (r.status, parse_json(&r.body)),
                Err(_) => {
                    sleeper.sleep(WAIT_NET);
                    continue;
                }
            }
        };
        let state = got.get("state").and_then(Value::as_str).unwrap_or("");
        if status == 200 && (state == "waiting" || state == "expired") {
            if q.secret.is_empty() {
                let sec = got.get("secret").and_then(Value::as_str).unwrap_or("");
                if !secret_ok(sec) {
                    sleeper.sleep(WAIT_NET);
                    continue;
                }
                q.secret = sec.to_string();
                save_question(dir, &q, tpm)?;
            }
            if let Some(shown) = shown_from(&got, portal) {
                screen.waiting(facts, &shown);
                sleeper.sleep(Duration::from_secs(shown.every));
                continue;
            }
        } else if status == 200 && state == "connected" && !q.secret.is_empty() {
            let ans = parse_connected(&got, public_key)?;
            persist_answer(dir, tpm, public_key, &got, &ans)?;
            if setup_lang_ru() {
                screen.line(&format!("nida-onboard: подключён как {}", ans.name));
            } else {
                screen.line(&format!("nida-onboard: connected as {}", ans.name));
            }
            return Ok(ans);
        } else if state == "denied" {
            forget_ask(dir);
            if setup_lang_ru() {
                screen.line("nida-onboard: человек указал, что это не его edge; дальше будет новый код");
            } else {
                screen.line("nida-onboard: a person said this is not their edge; a new code comes next");
            }
            sleeper.sleep(WAIT_DENIED);
            continue;
        } else if status == 401 {
            forget_ask(dir);
            sleeper.sleep(pause(&got));
            continue;
        }
        sleeper.sleep(WAIT_NET);
    }
}

fn persist_wg(dir: &Path, ans: &Connected) -> Result<(), String> {
    write_private(&wg_path(dir), &json!({
        "name": ans.name,
        "agent_url": ans.agent_url,
        "address": ans.tunnel.address,
        "hub_key": ans.tunnel.hub_key,
        "hub_endpoint": ans.tunnel.hub_endpoint,
        "allowed_ips": ans.tunnel.allowed_ips,
        "keepalive": ans.tunnel.keepalive,
    }).to_string())
}

pub fn load_saved_connect(dir: &Path) -> Result<Connected, String> {
    let raw = std::fs::read_to_string(wg_path(dir)).map_err(|e| format!("connect-wg: {e}"))?;
    let v: Value = serde_json::from_str(&raw).map_err(|e| format!("connect-wg json: {e}"))?;
    let fake = json!({
        "name": v.get("name").cloned().unwrap_or(json!("edge")),
        "token": "saved-connect-token-xx",
        "agent_url": v.get("agent_url").cloned().unwrap_or(json!("")),
        "tunnel": {
            "address": v.get("address"),
            "hub_key": v.get("hub_key"),
            "hub_endpoint": v.get("hub_endpoint"),
            "allowed_ips": v.get("allowed_ips"),
            "keepalive": v.get("keepalive").cloned().unwrap_or(json!(25)),
        }
    });
    parse_connected(&fake, "")
}

pub fn restore_connect_wg(dir: &Path, exec: &mut dyn StepExecutor) -> Result<(), String> {
    if !wg_path(dir).is_file() {
        return Ok(());
    }
    let ans = load_saved_connect(dir)?;
    exec.apply_wireguard(&pack_wireguard(&ans))?;
    Ok(())
}

fn report_tunnel(transport: &dyn Transport, portal: &str, token: &str, up: bool) {
    let body = if up { json!({"up": true}) } else { json!({"up": false, "reason": "no answer from the hub"}) };
    let _ = transport.post_json(&join(portal, "/api/edge/tunnel"), Some(token), &body);
}

fn start_day2(dir: &Path) {
    if dir != Path::new("/etc/nida/onboard") {
        return;
    }
    if Path::new("/etc/runlevels").is_dir() {
        let _ = std::process::Command::new("rc-service").args(["nida-onboard-day2", "start"]).status();
        return;
    }
    let _ = std::process::Command::new("systemctl").args(["start", "--no-block", "nida-onboard-day2.service"]).status();
}

/// Full connect: key, ask/poll, tunnel, sealed token, ready state.
pub fn connect_and_tunnel(
    state: &mut OnboardState,
    dir: &Path,
    transport: &dyn Transport,
    portal: &str,
    facts: &Facts,
    screen: &dyn Screen,
    sleeper: &dyn Sleeper,
    executor: &mut dyn StepExecutor,
    tpm: &dyn Tpm,
) -> Result<(), String> {
    if !tpm.usable() {
        return Err("TPM 2.0 is not usable: connect will not store a box token in the clear".into());
    }
    if state.bootstrap_ready() {
        restore_connect_wg(dir, executor)?;
        return Ok(());
    }
    let keys = ensure_wg_keys(state, dir, tpm)?;
    state.wg_pubkey = Some(keys.public_b64.clone());
    let ans = wait_connected(dir, transport, portal, &keys.public_b64, facts, screen, sleeper, tpm)?;
    persist_wg(dir, &ans)?;
    executor.apply_wireguard(&pack_wireguard(&ans))?;
    executor.start(&start_pack(&ans))?;
    report_tunnel(transport, portal, &ans.token, true);
    state.phase = Phase::BootstrapReady;
    state.box_name = Some(ans.name.clone());
    state.node_key = Some(ans.name.clone());
    state.box_token = Some(ans.token.clone());
    state.agent_url = Some(ans.agent_url.clone());
    state.portal_url = Some(portal.trim_end_matches('/').to_string());
    state.config_pull = Some("/agent/config".into());
    state.state_push = Some("/agent/state".into());
    state.wg_pubkey = Some(keys.public_b64);
    state.seal_secrets(dir, tpm)?;
    state.save(dir)?;
    forget_ask(dir);
    forget(&answer_path(dir));
    let _ = flow::load_wg_private(dir, tpm);
    start_day2(dir);
    if setup_lang_ru() {
        screen.line(&format!("nida-onboard: подключён {}, wg-box поднят", ans.name));
    } else {
        screen.line(&format!("nida-onboard: connected {} and wg-box is up", ans.name));
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::bootstrap::StepExecutor;
    use crate::contracts::{BootstrapPack, PackAgent};
    use crate::tpm::MockTpm;
    use crate::transport::fakes::{FakeSleeper, FakeTransport};
    use std::cell::RefCell;

    const PUB: &str = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=";
    // 32 zero bytes is rejected; use a non-zero key of 32 bytes.
    fn hub_key() -> String {
        use base64::engine::general_purpose::STANDARD as B64;
        B64.encode([7u8; 32])
    }

    fn tmp(tag: &str) -> PathBuf {
        let d = std::env::temp_dir().join(format!("nida-connect-{tag}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&d);
        std::fs::create_dir_all(&d).unwrap();
        d
    }

    fn facts() -> Facts {
        Facts { model: "Example M8".into(), serial: "SN-0001-7F2K".into(), version: "1.4.11".into() }
    }

    struct RecScreen { lines: RefCell<Vec<String>> }
    impl RecScreen {
        fn new() -> Self { Self { lines: RefCell::new(Vec::new()) } }
    }
    impl Screen for RecScreen {
        fn waiting(&self, facts: &Facts, shown: &Shown) {
            self.lines.borrow_mut().push(render_waiting(facts, shown));
        }
        fn line(&self, msg: &str) { self.lines.borrow_mut().push(msg.to_string()); }
    }

    #[derive(Default)]
    struct RecExec { wg: RefCell<Vec<String>> }
    impl StepExecutor for RecExec {
        fn apply_wireguard(&mut self, wg: &PackWireguard) -> Result<(), String> {
            self.wg.borrow_mut().push(wg.config_text.clone());
            Ok(())
        }
        fn apply_agent(&mut self, _a: &PackAgent, _k: &str) -> Result<(), String> { Ok(()) }
        fn start(&mut self, _p: &BootstrapPack) -> Result<(), String> { Ok(()) }
        fn self_check(&mut self, _p: &BootstrapPack) -> Result<(), String> { Ok(()) }
    }

    fn waiting_body(secret: Option<&str>, code: &str) -> String {
        let mut v = json!({
            "state": "waiting",
            "code": code,
            "link": format!("https://portal.nida.ae/add?code={}", code.replace(' ', "")),
            "every": 5,
            "expires_in": 900
        });
        if let Some(s) = secret {
            v["secret"] = json!(s);
        }
        v.to_string()
    }

    fn connected_body(hub: &str) -> String {
        json!({
            "state": "connected",
            "name": "marina01",
            "token": "tok_connect_abcdefghijklmnopqrst",
            "agent_url": "https://10.77.0.1",
            "tunnel": {
                "address": "10.77.0.2/32",
                "hub_key": hub,
                "hub_endpoint": "hub.example.test:51830",
                "allowed_ips": ["10.77.0.1/32"],
                "keepalive": 25
            }
        }).to_string()
    }

    #[test]
    fn ask_sends_public_key_and_facts_never_private() {
        let dir = tmp("ask");
        let secret = "s".repeat(43);
        let t = FakeTransport::new(vec![
            FakeTransport::ok_json(200, &waiting_body(Some(&secret), "BCDF 2345")),
            FakeTransport::ok_json(200, &connected_body(&hub_key())),
        ]);
        let screen = RecScreen::new();
        let sleeper = FakeSleeper::default();
        let tpm = MockTpm::usable();
        let ans = wait_connected(&dir, &t, "https://portal.nida.ae", PUB, &facts(), &screen, &sleeper, &tpm).unwrap();
        let q = std::fs::read_to_string(dir.join(QUESTION_FILE)).unwrap();
        assert!(!q.contains(&secret), "{q}");
        assert!(dir.join("ask_secret.sealed").is_file());
        assert_eq!(ans.name, "marina01");
        let reqs = t.requests.borrow();
        assert_eq!(reqs[0].url, "https://portal.nida.ae/api/edge/ask");
        let body = reqs[0].body.clone().unwrap();
        assert_eq!(body["public_key"], PUB);
        assert_eq!(body["model"], "Example M8");
        assert_eq!(body["serial"], "SN-0001-7F2K");
        assert!(request_id_ok(body["request_id"].as_str().unwrap()));
        assert!(body.get("private_key").is_none());
        assert!(!body.to_string().to_ascii_lowercase().contains("private"));
        let shown = screen.lines.borrow().join("\n");
        assert!(shown.contains("Example M8"), "{shown}");
        assert!(shown.contains("SN-0001-7F2K"), "{shown}");
        assert!(shown.contains("BCDF 2345"), "{shown}");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn expired_shows_new_code_and_does_not_raise_tunnel() {
        let dir = tmp("exp");
        let secret = "s".repeat(43);
        let expired = json!({
            "state": "expired",
            "code": "GHJK 6789",
            "link": "https://portal.nida.ae/add?code=GHJK6789",
            "every": 5,
            "expires_in": 900
        }).to_string();
        let t = FakeTransport::new(vec![
            FakeTransport::ok_json(200, &waiting_body(Some(&secret), "BCDF 2345")),
            FakeTransport::ok_json(200, &expired),
            FakeTransport::ok_json(200, &connected_body(&hub_key())),
        ]);
        let screen = RecScreen::new();
        wait_connected(&dir, &t, "https://portal.nida.ae/", PUB, &facts(), &screen, &FakeSleeper::default(), &MockTpm::usable()).unwrap();
        let shown = screen.lines.borrow().join("\n");
        assert!(shown.contains("BCDF 2345"), "{shown}");
        assert!(shown.contains("GHJK 6789"), "{shown}");
        assert_eq!(t.requests.borrow()[1].bearer.as_deref(), Some(secret.as_str()));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn default_route_answer_is_rejected() {
        let mut v: Value = serde_json::from_str(&connected_body(&hub_key())).unwrap();
        v["tunnel"]["allowed_ips"] = json!(["0.0.0.0/0"]);
        let err = parse_connected(&v, PUB).unwrap_err();
        assert!(err.contains("tunnel") || err.contains("allowed") || err.contains("10.0.0.0"), "{err}");
    }

    #[test]
    fn connect_seals_token_and_writes_hub_only_wg() {
        let dir = tmp("full");
        let secret = "s".repeat(43);
        let t = FakeTransport::new(vec![
            FakeTransport::ok_json(200, &waiting_body(Some(&secret), "BCDF 2345")),
            FakeTransport::ok_json(200, &connected_body(&hub_key())),
            FakeTransport::ok_json(200, r#"{"state":"ok"}"#),
        ]);
        let mut state = OnboardState::default();
        let mut exec = RecExec::default();
        connect_and_tunnel(
            &mut state, &dir, &t, "https://portal.nida.ae", &facts(),
            &RecScreen::new(), &FakeSleeper::default(), &mut exec, &MockTpm::usable(),
        ).unwrap();
        assert!(state.bootstrap_ready());
        assert_eq!(state.node_key.as_deref(), Some("marina01"));
        let raw = std::fs::read_to_string(OnboardState::file(&dir)).unwrap();
        assert!(!raw.contains("tok_connect_abcdefghijklmnopqrst"));
        assert!(!dir_has_plain(&dir, "tok_connect_abcdefghijklmnopqrst"));
        assert!(!dir_has_plain(&dir, &secret));
        assert!(dir.join("box_token.sealed").is_file());
        let cfg = exec.wg.borrow()[0].clone();
        assert!(cfg.contains("AllowedIPs = 10.77.0.1/32"), "{cfg}");
        assert!(!cfg.contains("0.0.0.0/0"), "{cfg}");
        assert!(!cfg.to_ascii_lowercase().contains("privatekey"), "{cfg}");
        let reqs = t.requests.borrow();
        assert_eq!(reqs.last().unwrap().url, "https://portal.nida.ae/api/edge/tunnel");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn denied_starts_a_new_question() {
        let dir = tmp("deny");
        let secret = "s".repeat(43);
        let t = FakeTransport::new(vec![
            FakeTransport::ok_json(200, &waiting_body(Some(&secret), "BCDF 2345")),
            FakeTransport::ok_json(200, r#"{"state":"denied"}"#),
            FakeTransport::ok_json(200, &waiting_body(Some(&secret), "MNPQ 2345")),
            FakeTransport::ok_json(200, &connected_body(&hub_key())),
        ]);
        wait_connected(&dir, &t, "https://portal.nida.ae", PUB, &facts(), &RecScreen::new(), &FakeSleeper::default(), &MockTpm::usable()).unwrap();
        let urls: Vec<_> = t.requests.borrow().iter().map(|r| r.url.clone()).collect();
        assert_eq!(urls[0], "https://portal.nida.ae/api/edge/ask");
        assert_eq!(urls[2], "https://portal.nida.ae/api/edge/ask");
        let _ = std::fs::remove_dir_all(&dir);
    }

    fn dir_has_plain(dir: &Path, needle: &str) -> bool {
        let Ok(rd) = std::fs::read_dir(dir) else { return false };
        for e in rd.flatten() {
            let p = e.path();
            if p.extension().and_then(|s| s.to_str()) == Some("sealed") {
                continue;
            }
            if let Ok(raw) = std::fs::read_to_string(&p) {
                if raw.contains(needle) {
                    return true;
                }
            }
        }
        false
    }

    #[test]
    fn ask_secret_is_not_left_in_the_clear() {
        let dir = tmp("seal-ask");
        let secret = "s".repeat(43);
        let t = FakeTransport::new(vec![
            FakeTransport::ok_json(200, &waiting_body(Some(&secret), "BCDF 2345")),
            FakeTransport::ok_json(200, &connected_body(&hub_key())),
        ]);
        wait_connected(&dir, &t, "https://portal.nida.ae", PUB, &facts(), &RecScreen::new(), &FakeSleeper::default(), &MockTpm::usable()).unwrap();
        assert!(!dir_has_plain(&dir, &secret));
        let ans = std::fs::read_to_string(dir.join(ANSWER_FILE)).unwrap();
        assert!(!ans.contains("tok_connect_abcdefghijklmnopqrst"), "{ans}");
        assert!(dir.join("box_token.sealed").is_file());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn unseal_fail_does_not_poll_with_disk_secret() {
        let dir = tmp("unseal");
        let secret = "s".repeat(43);
        std::fs::write(dir.join(QUESTION_FILE), json!({
            "request_id": "a".repeat(32),
            "public_key": PUB,
        }).to_string()).unwrap();
        let tpm = MockTpm::usable();
        seal_named(&dir, &tpm, ASK_SECRET, &secret).unwrap();
        let t = FakeTransport::new(vec![
            FakeTransport::ok_json(200, &connected_body(&hub_key())),
        ]);
        let err = wait_connected(
            &dir, &t, "https://portal.nida.ae", PUB, &facts(),
            &RecScreen::new(), &FakeSleeper::default(), &crate::tpm::FailUnsealTpm,
        ).unwrap_err();
        assert!(err.contains("unseal"), "{err}");
        assert!(t.requests.borrow().is_empty());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn waiting_screen_follows_onboard_lang() {
        let shown = Shown {
            code: "BCDF 2345".into(),
            link: "https://portal.nida.ae/add".into(),
            left: 90,
            every: 5,
        };
        std::env::set_var("NIDA_ONBOARD_LANG", "en");
        let en = render_waiting(&facts(), &shown);
        std::env::set_var("NIDA_ONBOARD_LANG", "ru");
        let ru = render_waiting(&facts(), &shown);
        std::env::remove_var("NIDA_ONBOARD_LANG");
        assert!(en.contains("Connect this edge"), "{en}");
        assert!(en.contains("BCDF 2345"), "{en}");
        assert!(ru.contains("Подключите этот edge"), "{ru}");
        assert!(ru.contains("BCDF 2345"), "{ru}");
    }
}
