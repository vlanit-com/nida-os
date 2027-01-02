//! CLI ядра проверки. Настройки и пароли принимаются только через stdin.
//! Коды: 0 — верно, 1 — ошибка проверки, 2 — неверный вызов.
use nida_validate::{disk, net, Catalog, Code, Facts, InstallConfig, Scope, ValidationError};
use serde_json::{json, Map, Value};
use std::io::Read;
use std::path::PathBuf;
use std::process::ExitCode;

const USAGE: &str = "usage: nida-validate check [--json] [--kv] [--scope LIST] | export | codes | \
static ADDR GW DNS | netmask PREFIX | usable BYTES... | root PCT USABLE | data PCT BYTES...";

fn usage() -> ExitCode {
    eprintln!("{USAGE}");
    ExitCode::from(2)
}

fn stdin() -> String {
    let mut buf = Vec::new();
    let _ = std::io::stdin().read_to_end(&mut buf);
    String::from_utf8_lossy(&buf).into_owned()
}

fn catalog(lang: &str) -> Catalog {
    let dir = std::env::var_os("INSTALLER_DIR")
        .filter(|d| !d.is_empty())
        .map(PathBuf::from)
        .or_else(|| {
            let exe = std::env::current_exe().ok()?;
            Some(exe.parent()?.parent()?.to_path_buf())
        })
        .unwrap_or_default()
        .join("i18n");
    let mut cat = Catalog::default();
    for code in ["en", lang] {
        if let Ok(raw) = std::fs::read_to_string(dir.join(format!("{code}.json"))) {
            cat.extend(&raw);
        }
    }
    cat
}

fn env_lang() -> Option<String> {
    std::env::var("INSTALL_LANG").ok().filter(|l| !l.is_empty())
}

fn insert(root: &mut Value, path: &[&str], value: Value) {
    let mut cur = root;
    for key in &path[..path.len() - 1] {
        if !cur[*key].is_object() {
            cur[*key] = Value::Object(Map::new());
        }
        cur = &mut cur[*key];
    }
    cur[path[path.len() - 1]] = value;
}

fn push(root: &mut Value, key: &str, value: Value) {
    if !root["facts"][key].is_array() {
        insert(root, &["facts", key], json!([]));
    }
    if let Some(a) = root["facts"][key].as_array_mut() {
        a.push(value);
    }
}

/// Ввод для Bash: записи `a.b.c=value`, разделённые NUL.
/// `facts.disk=dev|bytes|mounted|has_nida` и списки повторяются.
fn parse_kv(raw: &str) -> Value {
    let mut root = json!({});
    for (key, val) in raw.split('\0').filter_map(|r| r.split_once('=')) {
        match key {
            "facts.candidates" | "facts.vg0_pvs" => push(&mut root, &key[6..], val.into()),
            "facts.disk" => {
                let p: Vec<&str> = val.split('|').collect();
                let at = |i: usize| p.get(i).copied().unwrap_or("");
                push(
                    &mut root,
                    "disks",
                    json!({"dev": at(0), "size_bytes": at(1), "mounted": at(2), "has_nida": at(3)}),
                );
            }
            _ => insert(&mut root, &key.split('.').collect::<Vec<_>>(), val.into()),
        }
    }
    root
}

fn report(errors: &[ValidationError], cat: &Catalog, as_json: bool) -> ExitCode {
    if as_json {
        let list: Vec<Value> = errors.iter().map(|e| e.to_json(cat)).collect();
        println!("{}", json!({"ok": errors.is_empty(), "errors": list}));
    } else if let Some(e) = errors.first() {
        println!("{}", e.message(cat));
    }
    ExitCode::from(u8::from(!errors.is_empty()))
}

fn check(args: &[&str]) -> ExitCode {
    let (mut as_json, mut kv, mut scopes) = (false, false, Scope::ALL.to_vec());
    let mut it = args.iter();
    while let Some(a) = it.next() {
        match *a {
            "--json" => as_json = true,
            "--kv" => kv = true,
            "--scope" => match it.next().and_then(|s| Scope::parse_list(s)) {
                Some(s) => scopes = s,
                None => return usage(),
            },
            _ => return usage(),
        }
    }
    let raw = stdin();
    let req = if kv {
        parse_kv(&raw)
    } else {
        serde_json::from_str(&raw).unwrap_or(Value::Null)
    };
    let cfg = InstallConfig::from_json(&req["config"]);
    let lang = env_lang().map_or(cfg.lang, |l| nida_validate::config::Lang::parse(&l));
    let cat = catalog(lang.as_str());
    let errors = if req["config"].is_object() && req["facts"].is_object() {
        nida_validate::validate(&cfg, &Facts::from_json(&req["facts"]), &scopes)
    } else {
        vec![ValidationError::new(Code::BadConfig, "config")]
    };
    report(&errors, &cat, as_json)
}

fn quote(s: &str) -> String {
    format!("'{}'", s.replace('\0', "").replace('\'', "'\\''"))
}

fn yes_no(b: bool) -> &'static str {
    if b {
        "yes"
    } else {
        "no"
    }
}

/// Присваивания Bash для config_json_load. confirm проверяет preflight.
fn export() -> ExitCode {
    let Ok(v @ Value::Object(_)) = serde_json::from_str::<Value>(&stdin()) else {
        let lang = nida_validate::config::Lang::parse(&env_lang().unwrap_or_default());
        let e = ValidationError::new(Code::BadConfig, "config");
        eprintln!("{}", e.message(&catalog(lang.as_str())));
        return ExitCode::from(1);
    };
    let c = InstallConfig::from_json(&v);
    let vars: [(&str, &str); 23] = [
        ("TARGET_DISK", &c.disk),
        ("MIRROR_DISK", &c.mirror_disk),
        ("SYS_SIZE_PCT_OVERRIDE", &c.system_size_pct),
        ("NET_IFACE", &c.network.interface),
        ("NET_MODE", c.network.mode.as_str()),
        ("NET_ADDR", &c.network.address),
        ("NET_GW", &c.network.gateway),
        ("NET_DNS", &c.network.dns),
        ("SYS_HOSTNAME", &c.hostname),
        ("ADMIN_USER", &c.admin.user),
        ("ADMIN_PASS", c.admin.password.expose()),
        ("SSH_ENABLED", yes_no(c.ssh_enabled)),
        ("TZ_NAME", &c.timezone),
        ("WG_ENABLED", yes_no(c.wireguard.enabled)),
        ("WG_ADDR", &c.wireguard.address),
        ("WG_PORT", &c.wireguard.listen_port),
        ("PORTAL_SKIP", yes_no(c.portal.skip)),
        ("PORTAL_URL", &c.portal.url),
        ("PBX_NAME", &c.mikopbx.name),
        ("PBX_ADMIN_LOGIN", &c.mikopbx.web_admin_login),
        ("PBX_ADMIN_PASS", c.mikopbx.web_admin_password.expose()),
        ("KERNEL_ARGS", &c.kernel_args),
        ("INSTALL_LANG", c.lang.as_str()),
    ];
    for (k, val) in vars {
        println!("export {k}={}", quote(val));
    }
    println!("export INSTALL_CONFIRM={}", yes_no(c.confirm));
    ExitCode::SUCCESS
}

fn sizes(args: &[&str]) -> Option<Vec<u64>> {
    if args.is_empty() {
        return None;
    }
    args.iter().map(|a| a.parse().ok()).collect()
}

fn print_opt<T: std::fmt::Display>(v: Option<T>) -> ExitCode {
    match v {
        Some(v) => {
            println!("{v}");
            ExitCode::SUCCESS
        }
        None => usage(),
    }
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let args: Vec<&str> = args.iter().map(String::as_str).collect();
    match args.as_slice() {
        ["check", rest @ ..] => check(rest),
        ["export"] => export(),
        ["codes"] => {
            for c in Code::ALL {
                println!("{}", c.key());
            }
            ExitCode::SUCCESS
        }
        ["static", addr, gw, dns] => {
            let lang = nida_validate::config::Lang::parse(&env_lang().unwrap_or_default());
            let errors: Vec<_> = net::validate_static(addr, gw, dns)
                .err()
                .into_iter()
                .collect();
            report(&errors, &catalog(lang.as_str()), false)
        }
        ["netmask", p] => print_opt(p.parse().ok().and_then(net::netmask)),
        ["usable", rest @ ..] => print_opt(sizes(rest).map(|s| disk::usable_mib(&s))),
        ["root", pct, usable] => print_opt(
            usable
                .parse()
                .ok()
                .map(|u| disk::root_mib(u, disk::parse_pct(pct))),
        ),
        ["data", pct, rest @ ..] => print_opt(
            sizes(rest).map(|s| disk::data_mib(disk::usable_mib(&s), disk::parse_pct(pct))),
        ),
        _ => usage(),
    }
}
