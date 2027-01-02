//! Доступ к окружению, файлам и внешним командам.
use std::fs;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

/// Значение переменной; пустая строка равна отсутствию (как `${VAR:-}`).
pub fn env(name: &str) -> Option<String> {
    std::env::var_os(name)
        .map(|v| v.to_string_lossy().into_owned())
        .filter(|v| !v.is_empty())
}

pub fn env_or(name: &str, default: &str) -> String {
    env(name).unwrap_or_else(|| default.to_string())
}

pub fn read(path: impl AsRef<Path>) -> Option<String> {
    fs::read(path)
        .ok()
        .map(|b| String::from_utf8_lossy(&b).into_owned())
}

pub fn iso_mount() -> String {
    env_or("ISO_MOUNT", "/media/nida")
}

pub fn payload() -> PathBuf {
    env("PAYLOAD")
        .map(PathBuf::from)
        .unwrap_or_else(|| Path::new(&iso_mount()).join("payload"))
}

pub fn have(cmd: &str) -> bool {
    let path = std::env::var_os("PATH").unwrap_or_default();
    std::env::split_paths(&path).any(|dir| {
        fs::metadata(dir.join(cmd))
            .map(|m| m.is_file() && m.permissions().mode() & 0o111 != 0)
            .unwrap_or(false)
    })
}

/// stdout команды; Err(код) при ненулевом выходе или отсутствии команды.
pub fn output(cmd: &str, args: &[&str], quiet: bool) -> Result<String, i32> {
    let mut c = Command::new(cmd);
    c.args(args).stdin(Stdio::null());
    c.stderr(if quiet {
        Stdio::null()
    } else {
        Stdio::inherit()
    });
    let out = c.output().map_err(|e| {
        if !quiet {
            eprintln!("nida-probe: {cmd}: {e}");
        }
        127
    })?;
    if out.status.success() {
        Ok(String::from_utf8_lossy(&out.stdout).into_owned())
    } else {
        Err(out.status.code().unwrap_or(1))
    }
}

pub fn succeeds(c: &mut Command) -> bool {
    c.stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()
        .map(|s| s.success())
        .unwrap_or(false)
}

pub fn run_quiet(cmd: &str, args: &[&str]) -> bool {
    succeeds(Command::new(cmd).args(args))
}

/// Скаляр `section.key` из простого YAML (config/*.yaml).
/// None — ключа нет; Some("") — null.
pub fn yaml_get(text: &str, section: &str, key: &str) -> Option<String> {
    let mut inside = false;
    let mut child_indent = None;
    for line in text.lines() {
        let body = line.trim_start();
        if body.is_empty() || body.starts_with('#') {
            continue;
        }
        let indent = line.len() - body.len();
        let Some((k, v)) = body.split_once(':') else {
            continue;
        };
        if indent == 0 {
            inside = k.trim() == section;
            child_indent = None;
            continue;
        }
        if inside && *child_indent.get_or_insert(indent) == indent && k.trim() == key {
            return Some(yaml_scalar(v.trim()));
        }
    }
    None
}

fn yaml_scalar(v: &str) -> String {
    for q in ['"', '\''] {
        if let Some(rest) = v.strip_prefix(q) {
            if let Some(end) = rest.find(q) {
                return rest[..end].to_string();
            }
        }
    }
    let v = v.split(" #").next().unwrap_or("").trim();
    match v {
        "null" | "Null" | "NULL" | "~" => String::new(),
        _ if v.starts_with('#') => String::new(),
        _ => v.to_string(),
    }
}

pub fn payload_get(file: &str, section: &str, key: &str) -> Option<String> {
    yaml_get(&read(payload().join(file))?, section, key)
}

pub fn payload_int(key: &str, default: i64) -> i64 {
    payload_get("build.yaml", "installer", key)
        .and_then(|v| v.parse().ok())
        .unwrap_or(default)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn yaml_scalars() {
        let y = "# c\ndistro:\n  name: Nida OS\n  nested:\n    version: x\n  version: \"1.4.13\" # c\n  d: null   # c\nother:\n  n: 64 # c\n  u: https://a/#b\n";
        assert_eq!(yaml_get(y, "distro", "version").as_deref(), Some("1.4.13"));
        assert_eq!(yaml_get(y, "distro", "name").as_deref(), Some("Nida OS"));
        assert_eq!(yaml_get(y, "distro", "d").as_deref(), Some(""));
        assert_eq!(yaml_get(y, "other", "n").as_deref(), Some("64"));
        assert_eq!(yaml_get(y, "other", "u").as_deref(), Some("https://a/#b"));
        assert_eq!(yaml_get(y, "distro", "n"), None);
    }
}
