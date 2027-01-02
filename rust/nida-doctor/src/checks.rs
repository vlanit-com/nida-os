//! Проверки здоровья. Код: 0 OK, 1 FAIL, 2 SKIP, 3 WARN.
//! Там, где раньше проверка заканчивалась внешней командой, возвращается
//! её код: `systemctl is-active` даёт 3 (WARN), `getent` — 2 (SKIP).
use crate::sys::*;
use serde_json::Value;
use std::fs;
use std::path::{Path, PathBuf};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

pub const OK: i32 = 0;
pub const FAIL: i32 = 1;
pub const SKIP: i32 = 2;
pub const WARN: i32 = 3;

const CF: &str = "/var/spool/mikopbx/cf";
const QUADLET: &str = "/etc/containers/systemd/mikopbx.container";
const CONF: &str = "/etc/nida/mikopbx-container.conf";
const PASSWORD: &str = "/etc/nida/atc-admin-password";
const SNAPSHOT: &str = "/opt/nida/nida-snapshot";

pub struct Check {
    pub id: &'static str,
    pub run: fn() -> i32,
    /// [ru, en]
    pub desc: [&'static str; 2],
    pub hint: [&'static str; 2],
}

impl Check {
    pub fn desc(&self, lang: usize) -> &'static str {
        if self.id == "lvm-mirror-health" && mirror_degraded() == Some(true) {
            return [
                "LVM-зеркало деградировано: не хватает диска",
                "LVM mirror degraded: a disk is missing",
            ][lang];
        }
        self.desc[lang]
    }
}

fn pass(b: bool) -> i32 {
    if b {
        OK
    } else {
        FAIL
    }
}

fn active(unit: &str) -> i32 {
    rc("systemctl", &["is-active", "--quiet", unit])
}

fn enabled(unit: &str) -> i32 {
    rc("systemctl", &["is-enabled", "--quiet", unit])
}

/// `cmd | grep` под pipefail: без совпадения 1, иначе код команды.
fn piped(cmd: &str, args: &[&str], pred: impl Fn(&str) -> bool) -> i32 {
    matched(run(cmd, args), pred)
}

fn matched((c, o): (i32, String), pred: impl Fn(&str) -> bool) -> i32 {
    if o.split('\n').any(pred) {
        c
    } else {
        FAIL
    }
}

fn after<'a>(s: &'a str, pat: &str) -> Option<&'a str> {
    s.find(pat).map(|i| &s[i + pat.len()..])
}

// --- system ---

pub fn hostname() -> i32 {
    pass(!out("hostname", &[]).is_empty())
}

pub fn timezone_set() -> i32 {
    pass(nonempty(sys("/etc/timezone")))
}

pub fn timesyncd() -> i32 {
    active("systemd-timesyncd")
}

pub fn ntp_synchronized() -> i32 {
    if !have("timedatectl") {
        return SKIP;
    }
    match out("timedatectl", &["show", "-p", "NTPSynchronized", "--value"]).as_str() {
        "yes" => OK,
        // Сразу после загрузки синхронизация ещё идёт.
        "no" if active("systemd-timesyncd") == 0 => WARN,
        "no" => FAIL,
        _ => SKIP,
    }
}

pub fn apt_security_source() -> i32 {
    let hit = |l: &str| l.contains("trixie-security");
    pass(
        grep_tree(sys("/etc/apt/sources.list"), &hit)
            || grep_tree(sys("/etc/apt/sources.list.d"), &hit),
    )
}

pub fn unattended_upgrades() -> i32 {
    if ok("unattended-upgrades", &["--dry-run"]) {
        return OK;
    }
    rc("unattended-upgrades", &["--dry-run", "-d"])
}

pub fn tpm2_tools() -> i32 {
    pass(have("tpm2_getcap"))
}

fn truthy(v: &Value) -> bool {
    match v {
        Value::Null => false,
        Value::Bool(b) => *b,
        Value::Number(n) => n.as_f64() != Some(0.0),
        Value::String(s) => !s.is_empty(),
        Value::Array(a) => !a.is_empty(),
        Value::Object(o) => !o.is_empty(),
    }
}

fn tpm_verdict(json: &str, responds: impl Fn() -> bool) -> i32 {
    let Ok(Value::Object(m)) = serde_json::from_str::<Value>(json) else {
        return WARN;
    };
    let get = |k: &str| m.get(k).unwrap_or(&Value::Null);
    if truthy(get("usable")) {
        return if responds() { OK } else { WARN };
    }
    let v2 = get("version") == "2" || get("version").as_i64() == Some(2);
    // TPM 2.0 есть, но не ответил зонду. Отсутствие TPM — норма.
    if truthy(get("present")) && v2 {
        WARN
    } else {
        OK
    }
}

pub fn tpm_status() -> i32 {
    let f = path_or("NIDA_TPM_JSON", "/etc/nida/tpm.json");
    if !is_file(&f) {
        return WARN;
    }
    tpm_verdict(&read(&f), || {
        have("tpm2_getcap") && ok("tpm2_getcap", &["properties-fixed"])
    })
}

// --- disks ---

fn fstype_btrfs() -> bool {
    out("findmnt", &["-n", "-o", "FSTYPE", "/"]).contains("btrfs")
}

pub fn btrfs_root() -> i32 {
    pass(out("findmnt", &["-n", "/"]).contains("btrfs"))
}

pub fn btrfs_subvol_mikopbx_cf() -> i32 {
    pass(out("findmnt", &["-n", CF]).contains("btrfs"))
}

pub fn fstab_uuid() -> i32 {
    let f = sys("/etc/fstab");
    match fs::read(&f) {
        Ok(b) => pass(
            text(&b)
                .split('\n')
                .any(|l| after(l, "UUID=").is_some_and(|r| r.contains("btrfs"))),
        ),
        Err(_) => SKIP,
    }
}

pub fn btrfs_snapshot_list() -> i32 {
    rc(&sys(SNAPSHOT), &["list"])
}

pub fn btrfs_device_stats() -> i32 {
    if !have("btrfs") || !fstype_btrfs() {
        return SKIP;
    }
    rc("btrfs", &["device", "stats", "-c", "/"])
}

pub fn disk_space() -> i32 {
    let mut res = OK;
    for mnt in ["/", CF] {
        let o = out("df", &["--output=pcent", mnt]);
        let digits: String = o
            .rsplit('\n')
            .next()
            .unwrap_or("")
            .chars()
            .filter(char::is_ascii_digit)
            .collect();
        let Ok(p) = digits.parse::<u32>() else {
            return SKIP;
        };
        if p > 90 {
            res = FAIL;
        }
    }
    res
}

fn vg() -> String {
    env("VG_NAME").unwrap_or_else(|| "vg0".into())
}

fn lvs(field: &str) -> String {
    out("lvs", &["--noheadings", "-o", field, &vg()])
}

pub fn lvm_layout() -> i32 {
    let src = out("findmnt", &["-n", "-o", "SOURCE", "/"]);
    if src.starts_with(&format!("/dev/mapper/{}-", vg())) {
        // На ранней загрузке lvs может ещё не видеть тома.
        for _ in 0..6 {
            let names = lvs("lv_name");
            let has = |n: &str| names.split('\n').any(|l| l.trim_matches(' ') == n);
            if has("root") && has("data") {
                return OK;
            }
            std::thread::sleep(Duration::from_secs(5));
        }
        return FAIL;
    }
    if fstype_btrfs() {
        SKIP
    } else {
        FAIL
    }
}

/// None — raid1 нет; Some(true) — зеркало деградировано.
fn mirror_degraded() -> Option<bool> {
    if !have("lvs") || !lvs("lv_layout").contains("raid1") {
        return None;
    }
    Some(
        lvs("lv_health_status")
            .chars()
            .any(|c| !c.is_whitespace() && c != '-'),
    )
}

pub fn lvm_mirror_health() -> i32 {
    if !have("lvs") || !ok("lvs", &[&vg()]) {
        return SKIP;
    }
    // Выпавший диск — ожидаемый полевой сценарий, поэтому WARN.
    match mirror_degraded() {
        None => SKIP,
        Some(true) => WARN,
        Some(false) => OK,
    }
}

fn field(line: &str, i: usize) -> &str {
    line.split_whitespace().nth(i).unwrap_or("")
}

pub fn disk_smart() -> i32 {
    if !have("smartctl") {
        return SKIP;
    }
    let mut seen = false;
    for l in out("lsblk", &["-dnrpo", "NAME,TYPE,TRAN"]).lines() {
        if field(l, 1) != "disk" || field(l, 2) == "usb" {
            continue;
        }
        // Биты smartctl: 0 и 1 — SMART недоступен, 3 — диск сообщает об отказе.
        let c = rc("smartctl", &["-H", field(l, 0)]);
        if c & 8 != 0 {
            return FAIL;
        }
        seen |= c & 3 == 0;
    }
    if seen {
        OK
    } else {
        SKIP
    }
}

fn name_of(p: &Path) -> String {
    p.file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_default()
}

pub fn efi_esp() -> i32 {
    if !is_dir(sys("/sys/firmware/efi")) {
        return SKIP;
    }
    let efi = sys("/boot/efi/EFI");
    if !ok("findmnt", &["-n", "/boot/efi"]) || !is_dir(&efi) {
        return FAIL;
    }
    pass(walk(Path::new(&efi), usize::MAX, &mut |p, t| {
        t.is_file()
            && ["bootx64.efi", "grubx64.efi", "shimx64.efi"]
                .contains(&name_of(p).to_ascii_lowercase().as_str())
    }))
}

// --- network ---

fn global_addrs() -> String {
    out("ip", &["-4", "-o", "addr", "show", "scope", "global"])
}

pub fn networkd_active() -> i32 {
    active("systemd-networkd")
}

pub fn network_address() -> i32 {
    pass(!global_addrs().is_empty())
}

pub fn dns_resolve() -> i32 {
    if out("ip", &["route", "show", "default"]).is_empty() {
        return SKIP;
    }
    rc("getent", &["hosts", "deb.debian.org"])
}

pub fn wireguard_active() -> i32 {
    if enabled("wg-quick@wg0.service") != 0 {
        return SKIP;
    }
    rc("ip", &["-4", "-o", "addr", "show", "dev", "wg0"])
}

/// (есть пиры, есть handshake за последние 180 с)
fn handshakes(list: &str, now: i64) -> (bool, bool) {
    let (mut any, mut fresh) = (false, false);
    for l in list.lines() {
        let Some((_, ts)) = l.trim_matches('\t').split_once('\t') else {
            continue;
        };
        any = true;
        if let Ok(ts) = ts.trim().parse::<i64>() {
            fresh |= ts > 0 && now - ts <= 180;
        }
    }
    (any, fresh)
}

fn wg_handshakes(dev: &str) -> (bool, bool) {
    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| d.as_secs() as i64);
    handshakes(&out("wg", &["show", dev, "latest-handshakes"]), now)
}

pub fn wireguard_handshake() -> i32 {
    if enabled("wg-quick@wg0.service") != 0 || !have("wg") {
        return SKIP;
    }
    if !ok("ip", &["link", "show", "wg0"]) {
        return FAIL;
    }
    match wg_handshakes("wg0") {
        (false, _) => SKIP,
        (_, true) => OK,
        _ => WARN,
    }
}

// --- firewall ---

pub fn nft_active() -> i32 {
    if active("nftables") == 0 {
        return OK;
    }
    rc("nft", &["list", "ruleset"])
}

pub fn nft_policy_drop() -> i32 {
    pass(out("nft", &["list", "ruleset"]).contains("policy drop"))
}

pub fn nft_no_testnet() -> i32 {
    pass(!out("nft", &["list", "ruleset"]).contains("10.0.2.0/24"))
}

fn ws(s: &str) -> &str {
    s.trim_start_matches(|c: char| c.is_ascii_whitespace() || c == '\x0b')
}

fn ws1(s: &str) -> Option<&str> {
    let t = ws(s);
    (t.len() < s.len()).then_some(t)
}

fn unquote(s: &str) -> &str {
    s.strip_prefix('"').unwrap_or(s)
}

/// oifname "?lo"?\s+meta skuid != 0\s+tcp dport {\s*80,\s*443\s*}\s+drop
fn skuid_tail(s: &str) -> Option<()> {
    let s = unquote(unquote(s).strip_prefix("lo")?);
    let s = ws1(s)?.strip_prefix("meta skuid != 0")?;
    let s = ws1(s)?.strip_prefix("tcp dport {")?;
    let s = ws(s).strip_prefix("80,")?;
    let s = ws(ws(s).strip_prefix("443")?).strip_prefix('}')?;
    ws1(s)?.strip_prefix("drop")?;
    Some(())
}

fn skuid_rule(line: &str) -> bool {
    const HEAD: &str = "oifname ";
    line.match_indices(HEAD)
        .any(|(i, _)| skuid_tail(&line[i + HEAD.len()..]).is_some())
}

pub fn nft_localhost_root_only() -> i32 {
    // Действует только правило на output (#74).
    piped(
        "nft",
        &["list", "chain", "inet", "filter", "output"],
        skuid_rule,
    )
}

pub fn ports_listening() -> i32 {
    if out("ss", &["-ltnH", "sport = :443"]).is_empty() {
        return FAIL;
    }
    // SIP может подняться позже веб-интерфейса.
    if out("ss", &["-lunH", "sport = :5060"]).is_empty() {
        WARN
    } else {
        OK
    }
}

// --- ssh ---

pub fn ssh_host_keys() -> i32 {
    let found = fs::read_dir(sys("/etc/ssh")).is_ok_and(|d| {
        d.flatten()
            .any(|e| name_of(&e.path()).starts_with("ssh_host_"))
    });
    // `ls` без совпадений возвращает 2.
    if found {
        OK
    } else {
        SKIP
    }
}

pub fn ssh_service_active() -> i32 {
    if enabled("ssh.service") != 0 {
        return SKIP; // выключен намеренно
    }
    active("ssh.service")
}

pub fn security_root_ssh_denied() -> i32 {
    let hit = |l: &str| l.to_ascii_lowercase().starts_with("permitrootlogin no");
    if out("sshd", &["-T"]).split('\n').any(hit) {
        return OK;
    }
    let dir = sys("/etc/ssh/sshd_config.d");
    if fs::metadata(&dir).is_err() {
        return SKIP; // grep без каталога возвращает 2
    }
    pass(grep_tree(dir, &hit))
}

pub fn security_fail2ban() -> i32 {
    match active("fail2ban") {
        0 => rc("fail2ban-client", &["status", "sshd"]),
        c => c,
    }
}

pub fn bin_login_present() -> i32 {
    pass(executable(sys("/usr/bin/login")) || executable(sys("/bin/login")))
}

// --- mikopbx ---

pub fn quadlet_service() -> i32 {
    enabled("mikopbx.service")
}

pub fn mikopbx_service_active() -> i32 {
    active("mikopbx.service")
}

pub fn mikopbx_image_version() -> i32 {
    pass(
        out("podman", &["images", "--format", "{{.Repository}}"])
            .contains("localhost/nida/mikopbx"),
    )
}

pub fn mikopbx_cf_nonempty() -> i32 {
    pass(fs::read_dir(sys(CF)).is_ok_and(|mut d| d.next().is_some()))
}

pub fn atc_ssh_port_23() -> i32 {
    rc(
        "podman",
        &["exec", "mikopbx", "sh", "-c", r#"test "$SSH_PORT" = 23"#],
    )
}

pub fn atc_password_nonempty() -> i32 {
    let f = sys(PASSWORD);
    pass(nonempty(&f) && mode(&f) == Some(0o600))
}

pub fn atc_secret_exists() -> i32 {
    rc("podman", &["secret", "exists", "atc-admin-password"])
}

pub fn atc_no_plaintext_in_quadlet() -> i32 {
    let q = sys(QUADLET);
    if is_file(&q) {
        return pass(!read(q).contains("WEB_ADMIN_PASSWORD="));
    }
    pass(
        !read(sys("/etc/nida/mikopbx.env"))
            .split('\n')
            .any(|l| l.starts_with("WEB_ADMIN_PASSWORD=")),
    )
}

pub fn atc_env_in_container() -> i32 {
    rc(
        "podman",
        &[
            "exec",
            "mikopbx",
            "sh",
            "-c",
            "env | grep -q ^WEB_ADMIN_PASSWORD=",
        ],
    )
}

fn ipv4_like(s: &str) -> bool {
    let parts: Vec<&str> = s.split('.').collect();
    parts.len() == 4
        && parts
            .iter()
            .all(|p| !p.is_empty() && p.bytes().all(|b| b.is_ascii_digit()))
}

pub fn atc_dns_configured() -> i32 {
    let want = conf(path_or("NIDA_MIKOPBX_CONTAINER_CONF", CONF), "DNS").replace(',', " ");
    if want.trim().is_empty() {
        return SKIP;
    }
    let (c, resolv) = run("podman", &["exec", "mikopbx", "cat", "/etc/resolv.conf"]);
    if c != 0 {
        return FAIL;
    }
    let ns: Vec<&str> = resolv
        .lines()
        .filter(|l| field(l, 0) == "nameserver")
        .map(|l| field(l, 1))
        .collect();
    pass(
        want.split_whitespace()
            .all(|ip| ipv4_like(ip) && ns.contains(&ip)),
    )
}

pub fn atc_db_not_public() -> i32 {
    let cf = sys(CF);
    if !is_dir(&cf) {
        return SKIP;
    }
    let mut db: Option<PathBuf> = None;
    walk(Path::new(&cf), usize::MAX, &mut |p, _| {
        let hit = name_of(p) == "mikopbx.db";
        if hit {
            db = Some(p.to_path_buf());
        }
        hit
    });
    let Some(db) = db else {
        return SKIP;
    };
    if mode(sys("/var/spool/mikopbx")) != Some(0o700) || mode(&cf) != Some(0o700) {
        return FAIL;
    }
    if mode(&db).is_some_and(|m| m & 0o044 != 0) {
        return FAIL;
    }
    if ok("id", &["nobody"]) {
        let db = db.to_string_lossy();
        let readable = if have("runuser") {
            ok("runuser", &["-u", "nobody", "--", "test", "-r", &db])
        } else if have("su") {
            let quoted = db.replace('\'', r"'\''");
            ok(
                "su",
                &[
                    "-s",
                    "/bin/sh",
                    "nobody",
                    "-c",
                    &format!("test -r '{quoted}'"),
                ],
            )
        } else {
            false
        };
        if readable {
            return FAIL;
        }
    }
    OK
}

fn password() -> String {
    cat(sys(PASSWORD))
}

fn contains(hay: &[u8], needle: &[u8]) -> bool {
    hay.windows(needle.len()).any(|w| w == needle)
}

pub fn atc_password_not_in_journal() -> i32 {
    let pw = password();
    if pw.is_empty() {
        return SKIP;
    }
    let leak = |b: &[u8]| contains(b, pw.as_bytes());
    if have("journalctl") {
        return pass(
            !leak(&run_bytes("journalctl", &["-b", "--no-pager"]).1)
                && !leak(&run_bytes("journalctl", &["-b", "-1", "--no-pager"]).1),
        );
    }
    let log = sys("/var/log/messages");
    if !is_file(&log) {
        return SKIP;
    }
    pass(!leak(&fs::read(log).unwrap_or_default()))
}

fn container_limit(key: &str, fallback: &str, format: &str) -> i32 {
    let mut want = conf(sys(QUADLET), key);
    if want.is_empty() {
        want = conf(sys(CONF), fallback);
    }
    if want.is_empty() {
        return SKIP;
    }
    piped("podman", &["inspect", "mikopbx", "--format", format], |l| {
        l == want
    })
}

pub fn atc_stop_timeout() -> i32 {
    container_limit("StopTimeout", "STOP_TIMEOUT", "{{.Config.StopTimeout}}")
}

pub fn pids_limit() -> i32 {
    container_limit("PidsLimit", "PIDS_LIMIT", "{{.HostConfig.PidsLimit}}")
}

pub fn mikopbx_webui() -> i32 {
    let addrs = global_addrs();
    let first = addrs.split('\n').next().unwrap_or("");
    let ip = match field(first, 3).split('/').next().unwrap_or("") {
        "" => "127.0.0.1",
        ip => ip,
    };
    let url = format!("https://{ip}/");
    piped(
        "curl",
        &[
            "-sk",
            "--max-time",
            "5",
            &url,
            "-o",
            "/dev/null",
            "-w",
            "%{http_code}",
        ],
        |l| ["200", "301", "302"].iter().any(|c| l.contains(c)),
    )
}

pub fn mikopbx_api_login() -> i32 {
    let pw = password();
    if pw.is_empty() {
        return SKIP;
    }
    // Известный upstream-баг #10: после перезагрузки хэш может сброситься.
    let body = serde_json::json!({"login": "admin", "password": pw}).to_string();
    // Тело идёт через stdin, чтобы пароль не был виден в списке процессов.
    let res = run_stdin(
        "curl",
        &[
            "-sk",
            "--max-time",
            "10",
            "-X",
            "POST",
            "https://127.0.0.1/pbxcore/api/v3/auth:login",
            "-H",
            "Content-Type: application/json",
            "-d",
            "@-",
        ],
        &body,
    );
    matched(res, |l| l.contains("accessToken"))
}

// --- logs ---

fn has_lines(args: &[&str]) -> bool {
    run_bytes("journalctl", args).1.contains(&b'\n')
}

fn boot_line(l: &str) -> bool {
    let l = ws(l);
    l.strip_prefix('-')
        .unwrap_or(l)
        .starts_with(|c: char| c.is_ascii_digit())
}

pub fn journal_persistent() -> i32 {
    let boots = out("journalctl", &["--list-boots"]);
    if boots.split('\n').filter(|l| boot_line(l)).count() < 2 {
        return SKIP; // первая загрузка
    }
    pass(has_lines(&["-b", "-1", "-n", "1"]))
}

pub fn journal_last_boot() -> i32 {
    pass(has_lines(&["-b", "-n", "1"]))
}

// --- updates ---

pub fn apt_upgradable() -> i32 {
    if !ok("getent", &["hosts", "deb.debian.org"]) {
        return SKIP;
    }
    // Индекс обновляет apt-daily; до прохода unattended-upgrades это WARN.
    if out("apt", &["list", "--upgradable"]).contains("security") {
        WARN
    } else {
        OK
    }
}

pub fn reboot_required() -> i32 {
    if Path::new(&path_or("NIDA_REBOOT_FLAG", "/run/reboot-required")).exists() {
        WARN
    } else {
        OK
    }
}

pub fn pre_update_snapshot() -> i32 {
    if out(&sys(SNAPSHOT), &["list"]).contains("pre-update") {
        OK
    } else {
        SKIP
    }
}

pub fn mikopbx_image_pin() -> i32 {
    let want = cat(sys("/etc/nida/mikopbx-image-pin"));
    let q = sys(QUADLET);
    if want.is_empty() || !is_file(&q) {
        return SKIP;
    }
    pass(conf(q, "Image") == want)
}

/// Подписанные пакеты nida-update на смонтированных USB.
pub fn ota_packages() -> Vec<String> {
    let mut found = Vec::new();
    // TRAN у раздела бывает пустым: сначала USB-диск, потом его точки монтирования.
    for l in out("lsblk", &["-dnr", "-o", "NAME,TRAN"]).lines() {
        if field(l, 1) != "usb" {
            continue;
        }
        let dev = format!("/dev/{}", field(l, 0));
        for m in out("lsblk", &["-nl", "-o", "MOUNTPOINT", &dev]).lines() {
            let mnt = m.trim_matches(' ');
            if mnt.is_empty() {
                continue;
            }
            walk(Path::new(mnt), 2, &mut |p, _| {
                let n = name_of(p);
                let f = p.to_string_lossy();
                if n.starts_with("nida-update-")
                    && n.ends_with(".tar")
                    && n.len() >= "nida-update-.tar".len()
                    && is_file(p)
                    && is_file(format!("{f}.asc"))
                {
                    found.push(f.into_owned());
                }
                false
            });
        }
    }
    found
}

pub fn ota_package_present() -> i32 {
    if ota_packages().is_empty() {
        SKIP
    } else {
        OK
    }
}

fn ota_verdict(log: &str) -> i32 {
    let lines: Vec<&str> = log.lines().collect();
    let tail = &lines[lines.len().saturating_sub(80)..];
    let any = |pat: &str| tail.iter().any(|l| l.contains(pat));
    let failed = |l: &&str| {
        let l = l.to_lowercase();
        l.contains("nida-update: ошибка")
            || after(&l, "gpg-подпись").is_some_and(|r| r.contains("неверна"))
    };
    if any("OK: обновление АТС завершено") {
        OK
    } else if tail.iter().any(failed) {
        FAIL
    } else if any("ПРЕДУПРЕЖДЕНИЕ: MikoPBX не стал готов") {
        WARN
    } else {
        SKIP
    }
}

pub fn ota_last_result() -> i32 {
    ota_verdict(&read(sys("/var/log/nida-update.log")))
}

// --- portal ---

fn onboard(name: &str) -> String {
    format!(
        "{}/{name}",
        path_or("NIDA_ONBOARD_DIR", "/etc/nida/onboard")
    )
}

pub fn onboard_client() -> i32 {
    let bin = path_or("NIDA_ONBOARD_BIN", "/opt/nida/nida-onboard");
    pass(
        executable(&bin)
            && out_merged(&bin).contains("connect")
            && ["connect", "bootstrap", "day2"]
                .iter()
                .all(|u| enabled(&format!("nida-onboard-{u}.service")) == 0),
    )
}

pub fn onboard_secrets() -> i32 {
    let state = onboard("state.json");
    if !is_file(&state) {
        return SKIP;
    }
    let leaks = |name: &str, key: &str| {
        let f = onboard(name);
        is_file(&f) && read(f).contains(key)
    };
    pass(
        nonempty(onboard("box_token.sealed"))
            && nonempty(onboard("wg_private.sealed"))
            && !read(state).contains("\"box_token\"")
            && !leaks("question.json", "\"secret\"")
            && !leaks("connect-answer.json", "\"token\""),
    )
}

pub fn onboard_tunnel() -> i32 {
    if !is_file(onboard("state.json")) {
        if !is_file(onboard("skipped")) && is_file(onboard("wanted")) {
            return WARN;
        }
        return SKIP;
    }
    if !ok("ip", &["link", "show", "wg-box"]) {
        return FAIL;
    }
    if have("wg") && wg_handshakes("wg-box").1 {
        OK
    } else {
        WARN
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tpm() {
        let v = |j: &str| tpm_verdict(j, || false);
        assert_eq!(tpm_verdict(r#"{"usable":true}"#, || true), OK);
        assert_eq!(v(r#"{"usable":true}"#), WARN);
        assert_eq!(v(r#"{"present":true,"version":"2","usable":false}"#), WARN);
        assert_eq!(v(r#"{"present":false,"version":null,"usable":false}"#), OK);
        assert_eq!(v("[]"), WARN);
        assert_eq!(v(""), WARN);
    }

    #[test]
    fn wg() {
        assert_eq!(handshakes("", 1000), (false, false));
        assert_eq!(handshakes("k\t0", 1000), (true, false));
        assert_eq!(handshakes("k\t819", 1000), (true, false));
        assert_eq!(handshakes("a\t0\nb\t820", 1000), (true, true));
    }

    #[test]
    fn nft() {
        assert!(skuid_rule(
            r#"  oifname "lo" meta skuid != 0 tcp dport { 80, 443 } drop"#
        ));
        assert!(skuid_rule(
            "oifname lo\tmeta skuid != 0 tcp dport {80,443} drop"
        ));
        assert!(!skuid_rule(
            r#"iifname "lo" meta skuid != 0 tcp dport { 80, 443 } drop"#
        ));
        assert!(!skuid_rule(
            r#"oifname "lo" meta skuid != 0 tcp dport { 80, 443 } accept"#
        ));
    }

    #[test]
    fn ota() {
        assert_eq!(ota_verdict("OK: обновление АТС завершено\n"), OK);
        assert_eq!(ota_verdict("nida-update: ОШИБКА x"), FAIL);
        assert_eq!(ota_verdict("GPG-подпись пакета НЕВЕРНА"), FAIL);
        assert_eq!(ota_verdict("ПРЕДУПРЕЖДЕНИЕ: MikoPBX не стал готов"), WARN);
        let old = format!("OK: обновление АТС завершено\n{}", "x\n".repeat(80));
        assert_eq!(ota_verdict(&old), SKIP);
    }

    #[test]
    fn parsers() {
        assert!(ipv4_like("1.1.1.1") && !ipv4_like("1.1.1") && !ipv4_like("a.b.c.d"));
        assert!(boot_line(" -1 abc") && boot_line("0 abc") && !boot_line("IDX BOOT"));
    }
}
