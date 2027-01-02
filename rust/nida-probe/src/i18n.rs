//! Язык и каталоги installer/i18n/*.json (те же правила, что lib/lang.sh).
use crate::sys;
use serde_json::{Map, Value};
use std::fs;
use std::path::{Path, PathBuf};

pub fn normalize(raw: &str) -> &'static str {
    let raw = raw.to_ascii_lowercase();
    if raw == "ru" || raw == "russian" || raw.starts_with("ru_") {
        "ru"
    } else {
        "en"
    }
}

fn from_cmdline(cmdline: &str) -> Option<&'static str> {
    cmdline
        .split_whitespace()
        .find_map(|a| a.strip_prefix("nida.lang="))
        .map(normalize)
}

pub fn detect(run_dir: &Path) -> &'static str {
    if let Some(v) = sys::env("INSTALL_LANG").or_else(|| sys::env("NIDA_LANG")) {
        return normalize(&v);
    }
    let stored = run_dir.join("lang");
    if stored.is_file() {
        let raw: String = sys::read(&stored)
            .unwrap_or_default()
            .chars()
            .filter(|c| !c.is_ascii_whitespace())
            .collect();
        return normalize(&raw);
    }
    from_cmdline(&sys::read("/proc/cmdline").unwrap_or_default()).unwrap_or("en")
}

/// Побочный эффект nida_lang_apply: запомнить язык в /run/nida/lang.
pub fn persist(run_dir: &Path, lang: &str) {
    if fs::create_dir_all(run_dir).is_ok() {
        let _ = fs::write(run_dir.join("lang"), format!("{lang}\n"));
    }
}

/// Каталог установщика: INSTALLER_DIR или родитель `<dir>/bin/nida-probe`.
pub fn installer_dir() -> PathBuf {
    if let Some(d) = sys::env("INSTALLER_DIR") {
        return d.into();
    }
    std::env::current_exe()
        .ok()
        .and_then(|p| Some(p.parent()?.parent()?.to_path_buf()))
        .unwrap_or_default()
}

pub struct Catalog(Option<Map<String, Value>>);

impl Catalog {
    /// Без lib/lang.sh (установленная система) действуют английские запасные строки.
    pub fn load(dir: &Path, lang: &str) -> Self {
        if !dir.join("lib/lang.sh").is_file() {
            return Catalog(None);
        }
        let mut data = Map::new();
        for code in ["en", lang] {
            let path = dir.join("i18n").join(format!("{code}.json"));
            if let Some(Ok(Value::Object(m))) = sys::read(path).map(|t| serde_json::from_str(&t)) {
                data.extend(m);
            }
        }
        Catalog(Some(data))
    }

    pub fn msg(&self, key: &str, args: &[(&str, &str)]) -> String {
        match &self.0 {
            Some(m) => format(m.get(key).and_then(Value::as_str).unwrap_or(key), args),
            None => format(fallback(key), args),
        }
    }
}

fn fallback(key: &str) -> &str {
    match key {
        "hw.tpm.none" => "TPM not detected",
        "hw.tpm.v1" => "only TPM 1.2 found, TPM 2.0 is required",
        "hw.tpm.unknown" => "TPM version is not 2.0",
        "hw.tpm.nodev" => "TPM 2.0 is in sysfs, device is not available",
        "hw.tpm.ok" => "TPM 2.0 available",
        "hw.tpm.noresp" => "TPM 2.0 did not answer tpm2_getcap",
        "hw.tpm.sysfs" => "TPM 2.0 found via sysfs (tpm2_getcap is not in this environment)",
        _ => key,
    }
}

/// Подстановка `{name}` за один проход; неизвестное поле оставляет шаблон как есть.
fn format(text: &str, args: &[(&str, &str)]) -> String {
    let mut out = String::new();
    let mut rest = text;
    while let Some(start) = rest.find('{') {
        let Some(len) = rest[start..].find('}') else {
            break;
        };
        let name = &rest[start + 1..start + len];
        let Some((_, val)) = args.iter().find(|(k, _)| *k == name) else {
            return text.to_string();
        };
        out.push_str(&rest[..start]);
        out.push_str(val);
        rest = &rest[start + len + 1..];
    }
    out.push_str(rest);
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn lang_rules() {
        assert_eq!(normalize("RU_ru.UTF-8"), "ru");
        assert_eq!(normalize("russian"), "ru");
        assert_eq!(normalize("de"), "en");
        assert_eq!(from_cmdline("quiet nida.lang=ru x"), Some("ru"));
        assert_eq!(from_cmdline("quiet"), None);
    }

    #[test]
    fn persist_writes_lang() {
        let dir = std::env::temp_dir().join(format!("nida-probe-lang-{}", std::process::id()));
        let run = dir.join("run");
        persist(&run, "ru");
        assert_eq!(fs::read_to_string(run.join("lang")).unwrap(), "ru\n");
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn formatting() {
        assert_eq!(format("a {x} {y}", &[("x", "{y}"), ("y", "2")]), "a {y} 2");
        assert_eq!(format("a {z}", &[("x", "1")]), "a {z}");
        assert_eq!(Catalog(None).msg("hw.tpm.none", &[]), "TPM not detected");
    }
}
