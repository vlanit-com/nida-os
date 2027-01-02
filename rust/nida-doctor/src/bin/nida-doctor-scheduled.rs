//! /usr/local/sbin/nida-doctor-scheduled — периодический запуск nida-doctor (#87, #143).
//! Запускается systemd-таймером раз в 5 минут. Пишет /var/lib/nida/doctor-last.json
//! и сообщает только о смене статуса. Код 0, если результат записан.
//! Спека: docs/specs/doctor-scheduled.md.
use serde_json::{Map, Value};
use std::collections::HashMap;
use std::ffi::{c_char, c_int, c_long, OsString};
use std::fs::{self, DirBuilder, File, OpenOptions};
use std::io::{self, Read, Seek, Write};
use std::os::fd::AsRawFd;
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt, PermissionsExt};
use std::os::unix::process::{CommandExt, ExitStatusExt};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, ExitCode, ExitStatus, Stdio};
use std::sync::atomic::{AtomicI32, Ordering};
use std::thread::sleep;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

const SYS_PATH: &str = "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin";
const JSON_ERROR: &str = "nida-doctor --json вернул невалидный JSON";
const CHECK_KEYS: [&str; 5] = ["group", "check", "status", "desc", "hint"];
/// Сколько ждать после SIGTERM, прежде чем послать SIGKILL.
const GRACE: Duration = Duration::from_secs(5);

const LOCK_EX: c_int = 2;
const LOCK_NB: c_int = 4;
const SIGKILL: c_int = 9;
const SIGTERM: c_int = 15;
const SIGCONT: c_int = 18;
const SIG_DFL: usize = 0;
/// SIGHUP, SIGINT, SIGQUIT, SIGALRM, SIGTERM.
const SIGNALS: [c_int; 5] = [1, 2, 3, 14, SIGTERM];

/// struct tm из glibc и musl.
#[repr(C)]
struct Tm {
    sec: c_int,
    min: c_int,
    hour: c_int,
    mday: c_int,
    mon: c_int,
    year: c_int,
    wday: c_int,
    yday: c_int,
    isdst: c_int,
    gmtoff: c_long,
    zone: *const c_char,
}

extern "C" {
    fn flock(fd: c_int, op: c_int) -> c_int;
    fn kill(pid: c_int, sig: c_int) -> c_int;
    fn signal(sig: c_int, handler: usize) -> usize;
    fn localtime_r(t: *const i64, tm: *mut Tm) -> *mut Tm;
}

static SIGNAL: AtomicI32 = AtomicI32::new(0);

extern "C" fn on_signal(sig: c_int) {
    SIGNAL.store(sig, Ordering::Relaxed);
}

/// Значение переменной; пустая строка равна отсутствию (как `${VAR:-}`).
fn env_or(name: &str, default: &str) -> OsString {
    std::env::var_os(name)
        .filter(|v| !v.is_empty())
        .unwrap_or_else(|| default.into())
}

/// Длительность как у `timeout`: секунды с суффиксом s/m/h/d, 0 — без предела.
/// Err — неверное значение.
fn parse_timeout(s: &str) -> Result<Option<Duration>, ()> {
    let (num, mult) = match s.as_bytes().last() {
        Some(b's') => (&s[..s.len() - 1], 1.0),
        Some(b'm') => (&s[..s.len() - 1], 60.0),
        Some(b'h') => (&s[..s.len() - 1], 3600.0),
        Some(b'd') => (&s[..s.len() - 1], 86400.0),
        _ => (s, 1.0),
    };
    let v: f64 = num.trim_start().parse().map_err(|_| ())?;
    if v.is_nan() || v < 0.0 {
        return Err(());
    }
    // Бесконечность и слишком большие значения равны отсутствию предела.
    Ok(Duration::try_from_secs_f64(v * mult)
        .ok()
        .filter(|d| !d.is_zero()))
}

fn code(s: ExitStatus) -> i32 {
    s.code().unwrap_or_else(|| 128 + s.signal().unwrap_or(0))
}

fn signal_group(child: &Child, sig: c_int) {
    // SAFETY: kill не обращается к памяти; группа создана process_group(0).
    unsafe {
        kill(-(child.id() as c_int), sig);
        if sig != SIGKILL {
            kill(-(child.id() as c_int), SIGCONT);
        }
    }
}

/// Возвращает сигналам действие по умолчанию. Если сигнал уже пришёл,
/// завершается им же, не записывая отчёт.
fn exit_if_signalled() {
    for sig in SIGNALS {
        // SAFETY: SIG_DFL — допустимое значение обработчика.
        unsafe { signal(sig, SIG_DFL) };
    }
    let sig = SIGNAL.load(Ordering::Relaxed);
    if sig != 0 {
        // SAFETY: kill не обращается к памяти, обработчик снят выше.
        unsafe { kill(std::process::id() as c_int, sig) };
        std::process::exit(128 + sig);
    }
}

/// Ждёт doctor и возвращает его код; 124 — истёк таймаут.
fn wait(child: &mut Child, limit: Option<Duration>) -> io::Result<i32> {
    let deadline = limit.and_then(|l| Instant::now().checked_add(l));
    let (mut result, mut kill_at) = (None, None);
    loop {
        let exited = child.try_wait()?;
        // Читаем после try_wait: сигнал мог прийти doctor и обёртке сразу.
        let sig = SIGNAL.load(Ordering::Relaxed);
        if let Some(s) = exited {
            if kill_at.is_some() || sig != 0 {
                // Потомки, пережившие doctor, не должны остаться.
                signal_group(child, SIGKILL);
            }
            return Ok(result.unwrap_or_else(|| code(s)));
        }
        let now = Instant::now();
        if kill_at.is_none() {
            if sig != 0 {
                signal_group(child, sig);
                kill_at = Some(now + GRACE);
            } else if deadline.is_some_and(|d| now >= d) {
                result = Some(124);
                signal_group(child, SIGTERM);
                kill_at = Some(now + GRACE);
            }
        } else if kill_at.is_some_and(|k| now >= k) {
            signal_group(child, SIGKILL);
        }
        sleep(Duration::from_millis(20));
    }
}

fn temp_file(dir: &Path, prefix: &str) -> io::Result<(File, PathBuf)> {
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| d.subsec_nanos());
    let mut n = 0u32;
    loop {
        let path = dir.join(format!("{prefix}{}-{nanos}-{n}.tmp", std::process::id()));
        match OpenOptions::new()
            .read(true)
            .write(true)
            .create_new(true)
            .mode(0o600)
            .open(&path)
        {
            Err(e) if e.kind() == io::ErrorKind::AlreadyExists => n += 1,
            r => return r.map(|f| (f, path)),
        }
    }
}

fn run_doctor(
    dir: &Path,
    bin: &OsString,
    timeout: &str,
    path: &OsString,
) -> io::Result<(i32, Vec<u8>)> {
    let Ok(limit) = parse_timeout(timeout) else {
        eprintln!("nida-doctor-scheduled: неверный таймаут {timeout}");
        return Ok((125, Vec::new()));
    };
    // Безымянный файл: фоновый потомок не задерживает чтение, мусора не остаётся.
    let (mut out, name) = temp_file(dir, ".doctor-raw.")?;
    fs::remove_file(name)?;
    for sig in SIGNALS {
        // SAFETY: обработчик только пишет в атомарную переменную.
        unsafe { signal(sig, on_signal as extern "C" fn(c_int) as usize) };
    }
    let spawned = Command::new(bin)
        .arg("--json")
        .env("PATH", path)
        .stdout(out.try_clone()?)
        .stderr(Stdio::null())
        .process_group(0)
        .spawn();
    let rc = match spawned {
        Ok(mut child) => wait(&mut child, limit)?,
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok((127, Vec::new())),
        Err(_) => return Ok((126, Vec::new())),
    };
    let mut raw = Vec::new();
    out.rewind()?;
    out.read_to_end(&mut raw)?;
    Ok((rc, raw))
}

fn object(raw: &[u8]) -> Option<Map<String, Value>> {
    match serde_json::from_slice(raw) {
        Ok(Value::Object(m)) => Some(m),
        _ => None,
    }
}

/// Текст значения в строке журнала, как его печатал Python.
fn show(v: Option<&Value>) -> String {
    match v {
        None => String::new(),
        Some(Value::String(s)) => s.clone(),
        Some(Value::Null) => "None".into(),
        Some(Value::Bool(true)) => "True".into(),
        Some(Value::Bool(false)) => "False".into(),
        Some(v) => v.to_string(),
    }
}

fn status(c: &Map<String, Value>) -> &str {
    c.get("status").and_then(Value::as_str).unwrap_or("")
}

fn transition(cur: &str, before: &str, name: &str, desc: &str) -> Option<String> {
    match (cur, before) {
        ("FAIL" | "WARN", _) if cur != before => Some(format!("{cur} {name}: {desc}")),
        ("OK", "FAIL" | "WARN") => Some(format!("RECOVERED {name} (was {before}): {desc}")),
        _ => None,
    }
}

fn pretty(v: &Value, level: usize, out: &mut String) {
    let pad = |n: usize| "  ".repeat(n);
    match v {
        Value::Array(a) if !a.is_empty() => {
            out.push('[');
            for (i, x) in a.iter().enumerate() {
                out.push_str(if i == 0 { "\n" } else { ",\n" });
                out.push_str(&pad(level + 1));
                pretty(x, level + 1, out);
            }
            out.push_str(&format!("\n{}]", pad(level)));
        }
        Value::Object(m) if !m.is_empty() => {
            let known = CHECK_KEYS.iter().filter_map(|k| m.get_key_value(*k));
            let rest = m.iter().filter(|(k, _)| !CHECK_KEYS.contains(&k.as_str()));
            let fields: Vec<_> = known.chain(rest).map(|(k, x)| (k.as_str(), x)).collect();
            pretty_object(&fields, level, out);
        }
        _ => out.push_str(&v.to_string()),
    }
}

fn pretty_object(fields: &[(&str, &Value)], level: usize, out: &mut String) {
    out.push('{');
    for (i, (k, x)) in fields.iter().enumerate() {
        out.push_str(if i == 0 { "\n" } else { ",\n" });
        out.push_str(&format!("{}{}: ", "  ".repeat(level + 1), Value::from(*k)));
        pretty(x, level + 1, out);
    }
    out.push_str(&format!("\n{}}}", "  ".repeat(level)));
}

/// Новый отчёт и строки журнала.
fn report(
    prev: &Map<String, Value>,
    raw: &[u8],
    rc: i32,
    checked_at: &str,
) -> (String, Vec<String>) {
    let empty = Vec::new();
    let prev_checks = prev
        .get("checks")
        .and_then(Value::as_array)
        .unwrap_or(&empty);
    let had_error = prev.contains_key("error");
    let data = object(raw).filter(|d| d.get("checks").is_some_and(Value::is_array));
    let mut lines = Vec::new();

    let (source, result, checks) = if let Some(d) = &data {
        let checks = d["checks"].as_array().unwrap_or(&empty);
        let rows = || checks.iter().filter_map(Value::as_object);
        let result = match d.get("result").and_then(Value::as_str) {
            Some(r @ ("OK" | "WARN" | "FAIL")) => r,
            _ => ["FAIL", "WARN"]
                .into_iter()
                .find(|s| rows().any(|c| status(c) == *s))
                .unwrap_or("OK"),
        };
        if had_error {
            lines.push(
                "RECOVERED doctor-json: nida-doctor --json снова вернул валидный JSON".into(),
            );
        }
        let before: HashMap<String, &str> = prev_checks
            .iter()
            .filter_map(Value::as_object)
            .filter(|c| c.get("check").is_some_and(|n| !n.is_null() && n != ""))
            .map(|c| (show(c.get("check")), status(c)))
            .collect();
        for c in rows() {
            let name = show(c.get("check"));
            let was = before.get(&name).copied().unwrap_or("");
            lines.extend(transition(status(c), was, &name, &show(c.get("desc"))));
        }
        (d, result, checks)
    } else {
        let result = if rc != 0 { "FAIL" } else { "OK" };
        if rc != 0 && !had_error {
            lines.push(format!(
                "FAIL doctor-json: nida-doctor --json завершился с кодом {rc}, JSON невалиден"
            ));
        }
        (prev, result, prev_checks)
    };

    let host = source.get("host").cloned().unwrap_or_else(|| "".into());
    let (at, result, rc) = (
        Value::from(checked_at),
        Value::from(result),
        Value::from(rc),
    );
    let checks = Value::Array(checks.clone());
    let error = Value::from(JSON_ERROR);
    let mut fields = vec![
        ("checked_at", &at),
        ("host", &host),
        ("status", &result),
        ("exit_code", &rc),
        ("checks", &checks),
    ];
    if data.is_none() {
        fields.push(("error", &error));
    }
    let mut doc = String::new();
    pretty_object(&fields, 0, &mut doc);
    doc.push('\n');
    (doc, lines)
}

fn format_time(tm: &Tm) -> String {
    let off = tm.gmtoff / 60;
    format!(
        "{:04}-{:02}-{:02}T{:02}:{:02}:{:02}{}{:02}:{:02}",
        tm.year + 1900,
        tm.mon + 1,
        tm.mday,
        tm.hour,
        tm.min,
        tm.sec,
        if off < 0 { '-' } else { '+' },
        off.abs() / 60,
        off.abs() % 60
    )
}

/// Локальное время ISO-8601 с часовым поясом.
fn now() -> io::Result<String> {
    let t = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| d.as_secs() as i64);
    // SAFETY: нулевая struct tm допустима, оба указателя действительны.
    let mut tm: Tm = unsafe { std::mem::zeroed() };
    if unsafe { localtime_r(&t, &mut tm) }.is_null() {
        return Err(io::Error::last_os_error());
    }
    Ok(format_time(&tm))
}

/// Атомарная замена: при любой ошибке прежний файл остаётся.
fn store(
    dir: &Path,
    target: &Path,
    fill: impl FnOnce(&mut File) -> io::Result<()>,
) -> io::Result<()> {
    let (mut f, tmp) = temp_file(dir, ".doctor-last.")?;
    let res = fill(&mut f)
        .and_then(|()| f.set_permissions(fs::Permissions::from_mode(0o644)))
        .and_then(|()| f.sync_all())
        .and_then(|()| fs::rename(&tmp, target));
    if res.is_err() {
        let _ = fs::remove_file(&tmp);
    }
    res
}

fn notify(lines: &[String], path: &OsString) {
    for line in lines.iter().flat_map(|l| l.split('\n')) {
        if line.is_empty() {
            continue;
        }
        let _ = Command::new("logger")
            .args(["-t", "nida-doctor", line])
            .env("PATH", path)
            .stderr(Stdio::null())
            .status();
        let _ = writeln!(io::stdout(), "nida-doctor: {line}");
    }
}

/// Как `mkdir -p -m 0755`: режим задаётся только новому последнему каталогу.
fn make_dir(dir: &Path) -> io::Result<()> {
    if dir.is_dir() {
        return Ok(());
    }
    if let Some(parent) = dir.parent().filter(|p| !p.as_os_str().is_empty()) {
        fs::create_dir_all(parent)?;
    }
    match DirBuilder::new().mode(0o755).create(dir) {
        Ok(()) => fs::set_permissions(dir, fs::Permissions::from_mode(0o755)),
        Err(_) if dir.is_dir() => Ok(()),
        Err(e) => Err(e),
    }
}

fn run() -> io::Result<()> {
    let mut path = std::env::var_os("PATH").unwrap_or_default();
    path.push(":");
    path.push(SYS_PATH);
    let bin = env_or("NIDA_DOCTOR_BIN", "/usr/local/sbin/nida-doctor");
    let dir = PathBuf::from(env_or("NIDA_DOCTOR_STATE_DIR", "/var/lib/nida"));
    let timeout = env_or("NIDA_DOCTOR_TIMEOUT", "180");

    make_dir(&dir)?;
    let lock = File::create(dir.join("doctor-scheduled.lock"))?;
    // SAFETY: дескриптор открыт, пока жив lock.
    if unsafe { flock(lock.as_raw_fd(), LOCK_EX | LOCK_NB) } != 0 {
        return Ok(());
    }
    let (rc, raw) = run_doctor(&dir, &bin, &timeout.to_string_lossy(), &path)?;
    let at = now()?;
    let last = dir.join("doctor-last.json");
    let prev = fs::read(&last)
        .ok()
        .and_then(|b| object(&b))
        .unwrap_or_default();
    let (doc, lines) = report(&prev, &raw, rc, &at);
    exit_if_signalled();
    store(&dir, &last, |f| f.write_all(doc.as_bytes()))?;
    notify(&lines, &path);
    Ok(())
}

fn main() -> ExitCode {
    match run() {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            eprintln!("nida-doctor-scheduled: {e}");
            ExitCode::FAILURE
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn timeouts() {
        let s = |n| Ok(Some(Duration::from_secs(n)));
        assert_eq!(parse_timeout("180"), s(180));
        assert_eq!(parse_timeout("2m"), s(120));
        assert_eq!(parse_timeout("0.5"), Ok(Some(Duration::from_millis(500))));
        assert_eq!(parse_timeout("0"), Ok(None));
        assert_eq!(parse_timeout("inf"), Ok(None));
        for bad in ["", "abc", "-1", "nan", "m", "5x"] {
            assert!(parse_timeout(bad).is_err(), "{bad}");
        }
    }

    #[test]
    fn transitions() {
        assert_eq!(transition("FAIL", "", "a", "d").unwrap(), "FAIL a: d");
        assert_eq!(transition("WARN", "FAIL", "a", "d").unwrap(), "WARN a: d");
        assert_eq!(
            transition("OK", "WARN", "a", "d").unwrap(),
            "RECOVERED a (was WARN): d"
        );
        for (cur, was) in [
            ("FAIL", "FAIL"),
            ("WARN", "WARN"),
            ("OK", "OK"),
            ("OK", ""),
            ("SKIP", "FAIL"),
        ] {
            assert!(transition(cur, was, "a", "d").is_none());
        }
    }

    #[test]
    fn time_format() {
        // SAFETY: нулевая struct tm допустима.
        let mut tm: Tm = unsafe { std::mem::zeroed() };
        (tm.year, tm.mday, tm.gmtoff) = (127, 2, -12600);
        assert_eq!(format_time(&tm), "2027-01-02T00:00:00-03:30");
    }

    #[test]
    fn failed_write_keeps_report() {
        let dir = std::env::temp_dir().join(format!("nida-sched-{}", std::process::id()));
        fs::create_dir_all(&dir).unwrap();
        let target = dir.join("doctor-last.json");
        store(&dir, &target, |f| f.write_all(b"old")).unwrap();
        let res = store(&dir, &target, |f| {
            f.write_all(b"ne")?;
            Err(io::Error::other("interrupted"))
        });
        assert!(res.is_err());
        assert_eq!(fs::read(&target).unwrap(), b"old");
        assert_eq!(fs::read_dir(&dir).unwrap().count(), 1);
        fs::remove_dir_all(dir).unwrap();
    }
}
