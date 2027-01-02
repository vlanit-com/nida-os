//! Состояние мастера, навигация и обработка форм.

use crate::http::{Form, Response};
use crate::yaml;
use serde_json::{json, Map, Value};
use std::collections::HashMap;
use std::fs::{self, OpenOptions};
use std::io::Write;
use std::os::unix::fs::OpenOptionsExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

pub type Res<T> = Result<T, String>;

pub const SCREENS: [&str; 10] = [
    "lang",
    "hardware",
    "disk",
    "network",
    "system",
    "wireguard",
    "portal",
    "confirm",
    "progress",
    "finish",
];
const DEFAULTS: [(&str, &str); 21] = [
    ("disk", ""),
    ("mirror_mode", "single"),
    ("mirror_disk", ""),
    ("iface", ""),
    ("net_mode", "dhcp"),
    ("net_addr", ""),
    ("net_gw", ""),
    ("net_dns", DNS),
    ("hostname", "nida-pbx"),
    ("admin_user", "nida"),
    ("admin_pass", ""),
    ("ssh", "yes"),
    ("timezone", "Asia/Dubai"),
    ("wg", "no"),
    ("wg_addr", WG_ADDR),
    ("wg_port", WG_PORT),
    ("portal_skip", "yes"),
    ("portal_url", ""),
    ("pbx_name", "Nida-OS"),
    ("pbx_pass", ""),
    ("error", ""),
];
pub const DNS: &str = "9.9.9.9";
pub const WG_ADDR: &str = "10.66.66.1/24";
pub const WG_PORT: &str = "51820";

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Mode {
    Collect,
    Progress,
    Finish,
}

pub struct Screen {
    pub id: String,
    pub phase: String,
    pub enabled: bool,
}

pub struct App {
    pub mode: Mode,
    pub dir: PathBuf,
    pub static_dir: PathBuf,
    pub brand_name: String,
    pub brand_dir: PathBuf,
    pub brand: Value,
    pub run: PathBuf,
    pub screens: Vec<Screen>,
    pub screen: String,
    pub lang: &'static str,
    pub portal_default: String,
    pub started: bool,
    catalogs: [Map<String, Value>; 2],
    fields: HashMap<&'static str, String>,
}

pub fn env(key: &str) -> Option<String> {
    std::env::var(key).ok().filter(|v| !v.is_empty())
}

fn path_env(key: &str, default: impl Into<PathBuf>) -> PathBuf {
    env(key).map_or_else(|| default.into(), PathBuf::from)
}

/// Чтение как в Python: CRLF и CR превращаются в LF.
pub fn read_text(path: &Path) -> std::io::Result<String> {
    Ok(String::from_utf8_lossy(&fs::read(path)?)
        .replace("\r\n", "\n")
        .replace('\r', "\n"))
}

fn io<T>(what: &Path, r: std::io::Result<T>) -> Res<T> {
    r.map_err(|e| format!("{}: {e}", what.display()))
}

pub fn load_yaml(path: &Path) -> Res<Value> {
    yaml::parse(&io(path, read_text(path))?).map_err(|e| format!("{}: {e}", path.display()))
}

pub fn truthy(v: &Value) -> bool {
    match v {
        Value::Null => false,
        Value::Bool(b) => *b,
        Value::Number(n) => n.as_f64() != Some(0.0),
        Value::String(s) => !s.is_empty(),
        Value::Array(a) => !a.is_empty(),
        Value::Object(o) => !o.is_empty(),
    }
}

/// Строковое представление значения, как `str()` в Python.
pub fn text(v: &Value) -> String {
    match v {
        Value::Null => "None".into(),
        Value::Bool(true) => "True".into(),
        Value::Bool(false) => "False".into(),
        Value::String(s) => s.clone(),
        other => other.to_string(),
    }
}

pub fn text_or(v: &Value, default: &str) -> String {
    if truthy(v) {
        text(v)
    } else {
        default.into()
    }
}

pub fn or<'a>(v: &'a str, default: &'a str) -> &'a str {
    if v.is_empty() {
        default
    } else {
        v
    }
}

fn normalize_lang(raw: &str) -> &'static str {
    if raw.trim().to_lowercase().starts_with("ru") {
        "ru"
    } else {
        "en"
    }
}

/// Подстановка `{name}`. Неизвестное имя оставляет шаблон без изменений.
fn format_msg(tpl: &str, args: &[(&str, &str)]) -> String {
    let mut out = String::new();
    let mut rest = tpl;
    while let Some(i) = rest.find(['{', '}']) {
        out.push_str(&rest[..i]);
        let tail = &rest[i..];
        if tail.starts_with("{{") || tail.starts_with("}}") {
            out.push_str(&tail[..1]);
            rest = &tail[2..];
            continue;
        }
        let found = tail
            .strip_prefix('{')
            .and_then(|t| t.split_once('}'))
            .and_then(|(k, after)| args.iter().find(|a| a.0 == k).map(|a| (a.1, after)));
        let Some((val, after)) = found else {
            return tpl.into();
        };
        out.push_str(val);
        rest = after;
    }
    out.push_str(rest);
    out
}

fn load_catalog(path: &Path) -> Res<Map<String, Value>> {
    let Ok(raw) = fs::read(path) else {
        return Ok(Map::new());
    };
    serde_json::from_slice(&raw).map_err(|e| format!("{}: {e}", path.display()))
}

fn load_screens(path: &Path) -> Res<Vec<Screen>> {
    let data = load_yaml(path)?;
    let bad = || format!("{}: expected a `screens` list", path.display());
    if !data.is_null() && !data.is_object() {
        return Err(bad());
    }
    let list = match &data["screens"] {
        Value::Null => return Ok(Vec::new()),
        Value::Array(a) => a,
        _ => return Err(bad()),
    };
    list.iter()
        .map(|s| {
            let id = s["id"].as_str().ok_or_else(bad)?;
            Ok(Screen {
                id: id.into(),
                phase: text_or(&s["phase"], ""),
                enabled: s.get("enabled").is_none_or(truthy),
            })
        })
        .collect()
}

impl App {
    pub fn from_env() -> Res<App> {
        let mode = match env("NIDA_GUI_MODE").as_deref().unwrap_or("collect") {
            "collect" => Mode::Collect,
            "progress" => Mode::Progress,
            "finish" => Mode::Finish,
            _ => return Err("NIDA_GUI_MODE must be collect, progress or finish".into()),
        };
        let dir = path_env("INSTALLER_DIR", "/opt/nida/installer");
        let brands = dir.join("branding");
        let mut brand_name = env("NIDA_BRANDING")
            .or_else(|| env("VLANIT_BRANDING"))
            .unwrap_or_else(|| "nida".into());
        if !brands.join(&brand_name).is_dir() {
            brand_name = if brands.join("nida").is_dir() {
                "nida"
            } else {
                "default"
            }
            .into();
        }
        let brand_dir = brands.join(&brand_name);
        let screens = load_screens(&dir.join("screens.yaml"))?;
        let cfg = brand_dir.join("branding.yaml");
        let brand = if cfg.is_file() {
            load_yaml(&cfg)?
        } else {
            json!({"product_name": "Nida OS", "logo": "logo.png", "colors": {}})
        };
        let en = load_catalog(&dir.join("i18n/en.json"))?;
        let mut ru = en.clone();
        ru.extend(load_catalog(&dir.join("i18n/ru.json"))?);
        let portal = read_text(&dir.join("portal-url.default")).unwrap_or_default();
        let portal_default = or(portal.trim(), "https://portal.nida.ae/").to_string();

        let mut app = App {
            mode,
            static_dir: path_env("NIDA_GUI_STATIC", dir.join("gui/static")),
            dir,
            brand_name,
            brand_dir,
            brand,
            run: path_env("NIDA_RUN_DIR", "/run/nida"),
            screens,
            screen: String::new(),
            lang: "en",
            portal_default: portal_default.clone(),
            started: false,
            catalogs: [en, ru],
            fields: DEFAULTS.iter().map(|(k, v)| (*k, v.to_string())).collect(),
        };
        app.set("portal_url", &portal_default);
        app.screen = app.first();
        if !SCREENS.contains(&app.screen.as_str()) {
            return Err(format!("no handler for screen `{}`", app.screen));
        }
        Ok(app)
    }

    /// Вызывается после занятия порта: второй экземпляр файлы не трогает.
    pub fn start(&mut self) -> Res<()> {
        io(&self.run, fs::create_dir_all(&self.run))?;
        self.lang = self.stored_lang();
        self.persist_lang()?;
        let done = self.run.join("gui-done");
        if self.mode == Mode::Collect && done.exists() {
            io(&done, fs::remove_file(&done))?;
        }
        Ok(())
    }

    pub fn get(&self, key: &str) -> &str {
        self.fields.get(key).map_or("", String::as_str)
    }

    fn set(&mut self, key: &'static str, val: &str) {
        self.fields.insert(key, val.into());
    }

    fn stored_lang(&self) -> &'static str {
        if let Some(l) = env("INSTALL_LANG").or_else(|| env("NIDA_LANG")) {
            return normalize_lang(&l);
        }
        if let Ok(l) = read_text(&self.run.join("lang")) {
            return normalize_lang(&l);
        }
        let cfg: Value = fs::read(self.run.join("install-config.json"))
            .ok()
            .and_then(|b| serde_json::from_slice(&b).ok())
            .unwrap_or_default();
        if truthy(&cfg["lang"]) {
            return normalize_lang(&text(&cfg["lang"]));
        }
        read_text(Path::new("/proc/cmdline"))
            .unwrap_or_default()
            .split_whitespace()
            .find_map(|a| a.strip_prefix("nida.lang="))
            .map_or("en", normalize_lang)
    }

    fn write_run(&self, name: &str, data: &str) -> Res<()> {
        let p = self.run.join(name);
        io(&p, fs::write(&p, data))
    }

    fn persist_lang(&self) -> Res<()> {
        self.write_run("lang", &format!("{}\n", self.lang))
    }

    pub fn t(&self, key: &str) -> String {
        let cat = &self.catalogs[usize::from(self.lang == "ru")];
        cat.get(key).map_or_else(|| key.into(), text)
    }

    pub fn tf(&self, key: &str, args: &[(&str, &str)]) -> String {
        format_msg(&self.t(key), args)
    }

    pub fn collect(&self) -> Vec<&str> {
        self.screens
            .iter()
            .filter(|s| s.enabled && s.phase == "collect")
            .map(|s| s.id.as_str())
            .collect()
    }

    fn first(&self) -> String {
        self.collect().first().copied().unwrap_or("lang").into()
    }

    pub fn meta(&self, id: &str) -> Option<&Screen> {
        self.screens.iter().find(|s| s.id == id)
    }

    fn next(&self, id: &str) -> Option<String> {
        let ids = self.collect();
        let i = ids.iter().position(|s| *s == id).map_or(0, |i| i + 1);
        ids.get(i).map(|s| s.to_string())
    }

    fn prev(&self, id: &str) -> Option<String> {
        let ids = self.collect();
        let i = ids.iter().position(|s| *s == id)?;
        i.checked_sub(1).map(|i| ids[i].to_string())
    }

    fn go_next(&mut self, id: &str) {
        self.screen = self.next(id).unwrap_or_else(|| "progress".into());
    }

    pub fn probe(&self, kind: &str) -> Res<Value> {
        let out = Command::new(self.dir.join("bin/nida-probe"))
            .arg(kind)
            .env("INSTALL_LANG", self.lang)
            .stdin(Stdio::null())
            .stderr(Stdio::inherit())
            .output()
            .map_err(|e| format!("nida-probe {kind}: {e}"))?;
        if !out.status.success() {
            return Err(format!("nida-probe {kind}: {}", out.status));
        }
        match serde_json::from_slice(&out.stdout) {
            Ok(v @ Value::Object(_)) => Ok(v),
            _ => Err(format!("nida-probe {kind}: invalid JSON")),
        }
    }

    /// Общая проверка nida-validate. Возвращает текст первой ошибки или "".
    fn validate(&self, cfg: &Value, scope: &str) -> Res<String> {
        let mut cmd = Command::new("bash");
        cmd.arg(self.dir.join("lib/validate.sh"))
            .arg(scope)
            .env("INSTALL_LANG", self.lang)
            .env(
                "MIRROR_REQUIRED",
                if self.get("mirror_mode") == "raid1" {
                    "yes"
                } else {
                    "no"
                },
            )
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::null());
        if scope.is_empty() || scope.split(',').any(|s| s == "boot") {
            cmd.env(
                "HW_BOOT_MODE",
                text_or(&self.probe("hardware")?["boot_mode"], ""),
            );
        }
        // Настройки идут через stdin: пароли не попадают в argv.
        let mut run = || -> Option<String> {
            let mut child = cmd.spawn().ok()?;
            let sent = child.stdin.take()?.write_all(cfg.to_string().as_bytes());
            let out = child.wait_with_output().ok()?;
            match out.status.code()? {
                0 if sent.is_ok() => Some(String::new()),
                1 => {
                    let v: Value = serde_json::from_slice(&out.stdout).ok()?;
                    let msg = v["errors"].get(0)?.get("message")?;
                    Some(text(msg)).filter(|m| !m.is_empty())
                }
                _ => None,
            }
        };
        Ok(run().unwrap_or_else(|| self.t("val.unavailable")))
    }

    fn config(&self) -> Value {
        let g = |k| self.get(k);
        json!({
            "lang": self.lang,
            "disk": g("disk"),
            "mirror_disk": if g("mirror_mode") == "raid1" { g("mirror_disk") } else { "" },
            "network": {
                "interface": g("iface"),
                "mode": g("net_mode"),
                "address": g("net_addr"),
                "gateway": g("net_gw"),
                "dns": or(g("net_dns"), DNS),
            },
            "hostname": g("hostname"),
            "admin": {"user": g("admin_user"), "password": g("admin_pass")},
            "ssh_enabled": g("ssh"),
            "timezone": g("timezone"),
            "wireguard": {
                "enabled": g("wg"),
                "address": or(g("wg_addr"), WG_ADDR),
                "listen_port": or(g("wg_port"), WG_PORT),
            },
            "portal": {
                "skip": or(g("portal_skip"), "yes"),
                "url": or(g("portal_url"), &self.portal_default),
            },
            "mikopbx": {
                "name": g("pbx_name"),
                "web_admin_login": "admin",
                "web_admin_password": g("pbx_pass"),
            },
            "confirm": "yes",
            "kernel_args": "",
        })
    }

    fn save_and_done(&mut self, cfg: &Value) -> Res<()> {
        self.persist_lang()?;
        let path = self.run.join("install-config.json");
        let tmp = self
            .run
            .join(format!(".install-config.{}.tmp", std::process::id()));
        let _ = fs::remove_file(&tmp);
        let mut data = serde_json::to_vec_pretty(cfg).map_err(|e| e.to_string())?;
        data.push(b'\n');
        let saved = OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .open(&tmp)
            .and_then(|mut f| f.write_all(&data))
            .and_then(|()| fs::rename(&tmp, &path));
        if saved.is_err() {
            let _ = fs::remove_file(&tmp);
        }
        io(&path, saved)?;
        self.write_run("gui-done", "ok\n")?;
        self.started = true;
        Ok(())
    }

    fn advance(&mut self, id: &str, scope: &str) -> Res<()> {
        let err = self.validate(&self.config(), scope)?;
        if err.is_empty() {
            self.go_next(id);
        }
        self.set("error", &err);
        Ok(())
    }

    /// `false` — действие в текущем состоянии запрещено.
    fn submit(&mut self, f: &Form) -> Res<bool> {
        if self.started {
            return Ok(false);
        }
        let action = f.get("action", "next");
        if action == "reboot" {
            if self.screen != "finish" {
                return Ok(false);
            }
            self.write_run("gui-done", "reboot\n")?;
            return Ok(true);
        }
        self.set("error", "");
        let id = f.get("screen", &self.screen).to_string();
        if action == "back" {
            if let Some(p) = self.prev(&id) {
                self.screen = p;
            }
            return Ok(true);
        }
        let trimmed = |k, d| f.get(k, d).trim();
        match id.as_str() {
            "lang" => {
                self.lang = normalize_lang(f.get("lang", "en"));
                self.persist_lang()?;
                self.go_next(&id);
            }
            "hardware" => self.advance(&id, "boot")?,
            "disk" => {
                let mode = f.get("mirror_mode", "single");
                self.set("disk", f.get("disk", ""));
                self.set("mirror_mode", mode);
                let second = if mode == "raid1" {
                    f.get("mirror_disk", "")
                } else {
                    ""
                };
                self.set("mirror_disk", second);
                self.advance(&id, "disk")?;
            }
            "network" => {
                self.set("iface", trimmed("iface", ""));
                self.set("net_mode", f.get("net_mode", "dhcp"));
                self.set("net_addr", trimmed("net_addr", ""));
                self.set("net_gw", trimmed("net_gw", ""));
                self.set("net_dns", trimmed("net_dns", DNS));
                self.advance(&id, "iface,static")?;
            }
            "system" => {
                self.set("hostname", or(trimmed("hostname", ""), "nida-pbx"));
                self.set("admin_user", or(trimmed("admin_user", ""), "nida"));
                let pass = f.get("admin_pass", "");
                if !pass.is_empty() {
                    self.set("admin_pass", pass);
                }
                self.set("ssh", f.get("ssh", "yes"));
                self.set("timezone", trimmed("timezone", "Asia/Dubai"));
                self.set("pbx_name", f.get("pbx_name", "Nida-OS"));
                self.set("pbx_pass", f.get("pbx_pass", ""));
                self.advance(&id, "password,timezone")?;
            }
            "wireguard" => {
                self.set("wg", f.get("wg", "no"));
                self.set("wg_addr", or(trimmed("wg_addr", ""), WG_ADDR));
                self.set("wg_port", or(trimmed("wg_port", ""), WG_PORT));
                self.advance(&id, "wireguard")?;
            }
            "portal" => {
                let skip = if f.get("portal_skip", "yes") == "no" {
                    "no"
                } else {
                    "yes"
                };
                self.set("portal_skip", skip);
                let url = or(trimmed("portal_url", ""), &self.portal_default).to_string();
                self.set("portal_url", &url);
                self.go_next(&id);
            }
            "confirm" => {
                let cfg = self.config();
                let err = self.validate(&cfg, "")?;
                if err.is_empty() {
                    self.save_and_done(&cfg)?;
                    self.screen = "progress".into();
                } else {
                    self.set("error", &err);
                    self.screen = "confirm".into();
                }
            }
            _ => {}
        }
        Ok(true)
    }

    fn render_step(&mut self) -> Res<String> {
        if self.mode != Mode::Collect {
            self.lang = self.stored_lang();
        }
        match self.mode {
            Mode::Progress => return self.render_progress(),
            Mode::Finish => return self.render_finish(),
            Mode::Collect => {}
        }
        if self
            .meta(&self.screen)
            .is_some_and(|m| !m.enabled && m.phase == "collect")
        {
            self.screen = self.next(&self.screen).unwrap_or_else(|| self.first());
        }
        if !SCREENS.contains(&self.screen.as_str()) {
            self.screen = self.first();
        }
        self.render(&self.screen.clone())
    }

    pub fn handle(&mut self, method: &str, path: &str, body: &[u8]) -> Res<Response> {
        match method {
            "GET" => {
                if let Some(rel) = path.strip_prefix("/static/") {
                    return file(&self.static_dir, rel);
                }
                if let Some(rel) = path.strip_prefix("/branding/") {
                    return file(&self.brand_dir, rel);
                }
                if path == "/progress" {
                    let p = self.run.join("progress.json");
                    let data = if p.exists() {
                        io(&p, fs::read(&p))?
                    } else {
                        br#"{"percent":0,"text":"..."}"#.to_vec()
                    };
                    return Ok(Response::ok("application/json; charset=utf-8", data));
                }
            }
            "POST" => {
                let form = Form::parse(body);
                match self.mode {
                    Mode::Collect => {
                        if !self.submit(&form)? {
                            return Ok(Response::error(409));
                        }
                    }
                    Mode::Finish if form.get("action", "") == "reboot" => {
                        self.write_run("gui-done", "reboot\n")?;
                    }
                    _ => {}
                }
            }
            _ => return Ok(Response::error(501)),
        }
        Ok(Response::ok(
            "text/html; charset=utf-8",
            self.render_step()?,
        ))
    }
}

fn file(base: &Path, rel: &str) -> Res<Response> {
    let rel = rel.trim_start_matches('/');
    if rel.is_empty() || rel.split('/').any(|p| p == "..") {
        return Ok(Response::error(404));
    }
    let (Ok(base), Ok(path)) = (base.canonicalize(), base.join(rel).canonicalize()) else {
        return Ok(Response::error(404));
    };
    if !path.starts_with(&base) || !path.is_file() {
        return Ok(Response::error(404));
    }
    let ctype = match path.extension().and_then(|e| e.to_str()) {
        Some("css") => "text/css; charset=utf-8",
        Some("svg") => "image/svg+xml",
        Some("png") => "image/png",
        _ => "application/octet-stream",
    };
    Ok(Response::ok(ctype, io(&path, fs::read(&path))?))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn messages() {
        assert_eq!(
            format_msg("{a} {{x}} {b}", &[("a", "{b}"), ("b", "2")]),
            "{b} {x} 2"
        );
        assert_eq!(format_msg("{a} {c}", &[("a", "1")]), "{a} {c}");
        assert_eq!(normalize_lang(" RU_ru"), "ru");
        assert_eq!(normalize_lang("de"), "en");
    }
}
