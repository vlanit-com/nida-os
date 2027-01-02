//! Единая проверка настроек установщика Nida OS (#144).
//! Библиотека не обращается к системе: сведения о машине приходят в `Facts`.
pub mod config;
pub mod disk;
pub mod error;
pub mod net;

pub use config::InstallConfig;
use config::{is_yes, text, NetMode};
pub use error::{Catalog, Code, ValidationError};
use serde_json::Value;

#[derive(Debug, Clone, Default)]
pub struct DiskFacts {
    pub dev: String,
    pub size_bytes: u64,
    pub mounted: bool,
    pub has_nida: bool,
}

/// Сведения о машине и режиме запуска, собранные снаружи.
#[derive(Debug, Clone, Default)]
pub struct Facts {
    pub boot_mode: String,
    /// Диски, на которые разрешена установка.
    pub candidates: Vec<String>,
    /// Сведения о выбранных дисках.
    pub disks: Vec<DiskFacts>,
    /// Физические тома LVM-группы vg0.
    pub vg0_pvs: Vec<String>,
    pub timezone_exists: bool,
    pub autoinstall: bool,
    pub overwrite: bool,
    /// Запрошено зеркало, второй диск обязателен.
    pub mirror_required: bool,
    /// system_size_pct из build.yaml.
    pub system_size_pct: String,
}

fn list(v: &Value) -> &[Value] {
    v.as_array().map(Vec::as_slice).unwrap_or_default()
}

fn strings(v: &Value) -> Vec<String> {
    list(v).iter().map(text).filter(|s| !s.is_empty()).collect()
}

impl Facts {
    pub fn from_json(f: &Value) -> Facts {
        Facts {
            boot_mode: text(&f["boot_mode"]),
            candidates: strings(&f["candidates"]),
            disks: list(&f["disks"])
                .iter()
                .map(|d| DiskFacts {
                    dev: text(&d["dev"]),
                    size_bytes: text(&d["size_bytes"]).parse().unwrap_or(0),
                    mounted: is_yes(&d["mounted"]),
                    has_nida: is_yes(&d["has_nida"]),
                })
                .collect(),
            vg0_pvs: strings(&f["vg0_pvs"]),
            timezone_exists: is_yes(&f["timezone_exists"]),
            autoinstall: is_yes(&f["autoinstall"]),
            overwrite: is_yes(&f["overwrite"]),
            mirror_required: is_yes(&f["mirror_required"]),
            system_size_pct: text(&f["system_size_pct"]),
        }
    }

    fn disk(&self, dev: &str) -> DiskFacts {
        self.disks
            .iter()
            .find(|d| d.dev == dev)
            .cloned()
            .unwrap_or_default()
    }
}

/// Группа правил для пошаговой проверки в мастере.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Scope {
    Confirm,
    Boot,
    Disk,
    Password,
    Timezone,
    Iface,
    Static,
    WireGuard,
}

impl Scope {
    pub const ALL: [Scope; 8] = [
        Scope::Confirm,
        Scope::Boot,
        Scope::Disk,
        Scope::Password,
        Scope::Timezone,
        Scope::Iface,
        Scope::Static,
        Scope::WireGuard,
    ];

    /// Список через запятую; пустая строка — все группы.
    pub fn parse_list(raw: &str) -> Option<Vec<Scope>> {
        if raw.is_empty() {
            return Some(Scope::ALL.to_vec());
        }
        raw.split(',')
            .map(|s| {
                Some(match s {
                    "confirm" => Scope::Confirm,
                    "boot" => Scope::Boot,
                    "disk" => Scope::Disk,
                    "password" => Scope::Password,
                    "timezone" => Scope::Timezone,
                    "iface" => Scope::Iface,
                    "static" => Scope::Static,
                    "wireguard" => Scope::WireGuard,
                    _ => return None,
                })
            })
            .collect()
    }
}

type Check = Result<(), ValidationError>;

fn ensure(ok: bool, err: impl FnOnce() -> ValidationError) -> Check {
    if ok {
        Ok(())
    } else {
        Err(err())
    }
}

fn disk_err(code: Code, field: &'static str, dev: &str) -> ValidationError {
    ValidationError::new(code, field).arg("disk", dev)
}

fn check_one_disk(f: &Facts, field: &'static str, dev: &str) -> Check {
    ensure(dev.starts_with("/dev/"), || {
        disk_err(Code::BadDisk, field, dev)
    })?;
    ensure(!f.candidates.is_empty(), || {
        ValidationError::new(Code::NoCandidates, field)
    })?;
    ensure(f.candidates.iter().any(|c| c == dev), || {
        disk_err(Code::DiskForbidden, field, dev)
    })?;
    ensure(!f.disk(dev).mounted, || disk_err(Code::Mounted, field, dev))
}

fn check_disks(c: &InstallConfig, f: &Facts) -> Check {
    ensure(!c.disk.is_empty(), || {
        ValidationError::new(Code::NoDisk, "disk")
    })?;
    check_one_disk(f, "disk", &c.disk)?;
    let m = "mirror_disk";
    if c.mirror_disk.is_empty() {
        ensure(!f.mirror_required, || {
            ValidationError::new(Code::NeedMirror, m)
        })?;
    } else {
        ensure(c.mirror_disk != c.disk, || {
            ValidationError::new(Code::MirrorSame, m)
        })?;
        check_one_disk(f, m, &c.mirror_disk)?;
    }
    // Без человека у экрана готовая система не стирается.
    if f.autoinstall && !f.overwrite {
        for (field, dev) in [("disk", &c.disk), (m, &c.mirror_disk)] {
            ensure(dev.is_empty() || !f.disk(dev).has_nida, || {
                disk_err(Code::Installed, field, dev)
            })?;
        }
    }
    // vg0 на другом диске остановила бы vgcreate уже после стирания.
    if let Some(pv) = f
        .vg0_pvs
        .iter()
        .find(|pv| !c.disks().any(|d| disk::on_disk(pv, d)))
    {
        return Err(disk_err(Code::Vg0Elsewhere, "disk", pv));
    }
    Ok(())
}

fn check_sizes(c: &InstallConfig, f: &Facts) -> Check {
    let pct = [&c.system_size_pct, &f.system_size_pct]
        .into_iter()
        .find(|p| !p.is_empty())
        .map_or(disk::DEFAULT_SYSTEM_PCT, |p| disk::parse_pct(p));
    for (field, dev) in [("disk", &c.disk), ("mirror_disk", &c.mirror_disk)] {
        if dev.is_empty() {
            continue;
        }
        let size = f.disk(dev).size_bytes;
        let data = disk::data_mib(disk::usable_mib(&[size]), pct);
        ensure(data >= disk::DATA_MIN_GIB * 1024, || {
            ValidationError::new(Code::DiskSmall, field)
                .arg("size", disk::human_gb(size))
                .arg("min", disk::DATA_MIN_GIB.to_string())
        })?;
    }
    Ok(())
}

fn check_password(c: &InstallConfig) -> Check {
    let (p, field) = (&c.admin.password, "admin.password");
    ensure(!p.is_empty(), || {
        ValidationError::new(Code::NoPassword, field)
    })?;
    ensure(p.chars() >= 8, || {
        ValidationError::new(Code::PassShort, field)
    })
}

fn check_timezone(c: &InstallConfig, f: &Facts) -> Check {
    let tz = &c.timezone;
    let inside = !tz.is_empty() && !tz.starts_with('/') && !tz.split('/').any(|p| p == "..");
    ensure(inside && f.timezone_exists, || {
        ValidationError::new(Code::Timezone, "timezone").arg("tz", tz.as_str())
    })
}

fn check_wireguard(c: &InstallConfig) -> Check {
    let port = &c.wireguard.listen_port;
    let ok = port.bytes().all(|b| b.is_ascii_digit()) && port.parse::<u16>().is_ok();
    ensure(!c.wireguard.enabled || ok, || {
        ValidationError::new(Code::WgPort, "wireguard.listen_port")
    })
}

/// Ошибки в порядке прежнего preflight; по одной на группу правил.
pub fn validate(c: &InstallConfig, f: &Facts, scopes: &[Scope]) -> Vec<ValidationError> {
    let on = |s: Scope| scopes.contains(&s);
    let mut out = Vec::new();
    let mut run = |s: Scope, check: &dyn Fn() -> Check| {
        if on(s) {
            if let Err(e) = check() {
                out.push(e);
                return false;
            }
        }
        true
    };
    run(Scope::Confirm, &|| {
        ensure(c.confirm, || ValidationError::new(Code::Confirm, "confirm"))
    });
    run(Scope::Boot, &|| {
        ensure(f.boot_mode == "UEFI", || {
            ValidationError::new(Code::Uefi, "boot_mode")
        })
    });
    let disks_ok = run(Scope::Disk, &|| check_disks(c, f));
    run(Scope::Password, &|| check_password(c));
    run(Scope::Timezone, &|| check_timezone(c, f));
    run(Scope::Iface, &|| {
        ensure(!c.network.interface.is_empty(), || {
            ValidationError::new(Code::NoIface, "network.interface")
        })
    });
    run(Scope::Static, &|| match c.network.mode {
        NetMode::Dhcp => Ok(()),
        NetMode::Static(_) => {
            net::validate_static(&c.network.address, &c.network.gateway, &c.network.dns)
        }
    });
    if disks_ok {
        run(Scope::Disk, &|| check_sizes(c, f));
    }
    run(Scope::WireGuard, &|| check_wireguard(c));
    out
}
