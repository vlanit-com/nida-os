//! Типизированный вид `/run/nida/install-config.json`.
use serde_json::Value;
use std::fmt;

/// Пароль: не попадает в Debug и в тексты ошибок.
#[derive(Clone, Default, PartialEq, Eq)]
pub struct Secret(String);

impl Secret {
    pub fn expose(&self) -> &str {
        &self.0
    }
    pub fn is_empty(&self) -> bool {
        self.0.is_empty()
    }
    pub fn chars(&self) -> usize {
        self.0.chars().count()
    }
}

impl fmt::Debug for Secret {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("Secret(***)")
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum NetMode {
    Dhcp,
    /// Любое другое значение считается статической настройкой.
    Static(String),
}

impl NetMode {
    pub fn as_str(&self) -> &str {
        match self {
            NetMode::Dhcp => "dhcp",
            NetMode::Static(raw) => raw,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Lang {
    En,
    Ru,
}

impl Lang {
    pub fn parse(raw: &str) -> Lang {
        if raw.trim().to_lowercase().starts_with("ru") {
            Lang::Ru
        } else {
            Lang::En
        }
    }
    pub fn as_str(self) -> &'static str {
        match self {
            Lang::En => "en",
            Lang::Ru => "ru",
        }
    }
}

#[derive(Debug, Clone)]
pub struct Network {
    pub interface: String,
    pub mode: NetMode,
    pub address: String,
    pub gateway: String,
    pub dns: String,
}

#[derive(Debug, Clone)]
pub struct Admin {
    pub user: String,
    pub password: Secret,
}

#[derive(Debug, Clone)]
pub struct WireGuard {
    pub enabled: bool,
    pub address: String,
    pub listen_port: String,
}

#[derive(Debug, Clone)]
pub struct Portal {
    pub skip: bool,
    pub url: String,
}

#[derive(Debug, Clone)]
pub struct MikoPbx {
    pub name: String,
    pub web_admin_login: String,
    pub web_admin_password: Secret,
}

#[derive(Debug, Clone)]
pub struct InstallConfig {
    pub disk: String,
    pub mirror_disk: String,
    pub system_size_pct: String,
    pub network: Network,
    pub hostname: String,
    pub admin: Admin,
    pub ssh_enabled: bool,
    pub timezone: String,
    pub wireguard: WireGuard,
    pub portal: Portal,
    pub mikopbx: MikoPbx,
    pub confirm: bool,
    pub kernel_args: String,
    pub lang: Lang,
}

/// Скаляр в строку, как `str(val)` в прежнем загрузчике. Пустое и null → "".
pub(crate) fn text(v: &Value) -> String {
    match v {
        Value::String(s) => s.clone(),
        Value::Bool(true) => "True".into(),
        Value::Number(n) if n.as_f64() != Some(0.0) => n.to_string(),
        _ => String::new(),
    }
}

fn or(v: &Value, default: &str) -> String {
    let s = text(v);
    if s.is_empty() {
        default.into()
    } else {
        s
    }
}

fn flag_text(v: &Value) -> String {
    match v {
        Value::Null => String::new(),
        Value::String(s) => s.to_lowercase(),
        other => other.to_string(),
    }
}

pub(crate) fn is_yes(v: &Value) -> bool {
    matches!(flag_text(v).as_str(), "yes" | "true" | "1")
}

fn is_no(v: &Value) -> bool {
    matches!(flag_text(v).as_str(), "no" | "false" | "0")
}

impl InstallConfig {
    /// Значения по умолчанию прежнего `config_json_load`.
    pub fn from_json(d: &Value) -> InstallConfig {
        let (net, admin, wg) = (&d["network"], &d["admin"], &d["wireguard"]);
        let (pbx, portal) = (&d["mikopbx"], &d["portal"]);
        let mode = or(&net["mode"], "dhcp");
        InstallConfig {
            disk: text(&d["disk"]),
            mirror_disk: text(&d["mirror_disk"]),
            system_size_pct: text(&d["system_size_pct"]),
            network: Network {
                interface: text(&net["interface"]),
                mode: if mode == "dhcp" {
                    NetMode::Dhcp
                } else {
                    NetMode::Static(mode)
                },
                address: text(&net["address"]),
                gateway: text(&net["gateway"]),
                dns: or(&net["dns"], "9.9.9.9"),
            },
            hostname: or(&d["hostname"], "nida-pbx"),
            admin: Admin {
                user: or(&admin["user"], "nida"),
                password: Secret(text(&admin["password"])),
            },
            ssh_enabled: d.get("ssh_enabled").is_none_or(is_yes),
            // Пустое значение отклоняет проверка; UTC только без ключа.
            timezone: d.get("timezone").map_or_else(|| "UTC".into(), text),
            wireguard: WireGuard {
                enabled: is_yes(&wg["enabled"]),
                address: or(&wg["address"], "10.66.66.1/24"),
                listen_port: or(&wg["listen_port"], "51820"),
            },
            portal: Portal {
                skip: !is_no(&portal["skip"]),
                url: text(&portal["url"]),
            },
            mikopbx: MikoPbx {
                name: or(&pbx["name"], "Nida-OS"),
                web_admin_login: or(&pbx["web_admin_login"], "admin"),
                web_admin_password: Secret(text(&pbx["web_admin_password"])),
            },
            // Подтверждение стирания: только yes/true, как в autoinstall.
            confirm: matches!(flag_text(&d["confirm"]).as_str(), "yes" | "true"),
            kernel_args: text(&d["kernel_args"]),
            lang: Lang::parse(&text(&d["lang"])),
        }
    }

    /// Выбранные диски: основной и второй диск зеркала.
    pub fn disks(&self) -> impl Iterator<Item = &str> {
        [self.disk.as_str(), self.mirror_disk.as_str()]
            .into_iter()
            .filter(|d| !d.is_empty())
    }
}
