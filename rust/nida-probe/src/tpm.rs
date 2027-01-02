//! Зонд TPM 2.0: sysfs, узел устройства, необязательный tpm2_getcap.
use crate::i18n::Catalog;
use crate::sys;
use serde_json::{json, Value};
use std::fs;
use std::path::Path;
use std::process::Command;
use std::time::Duration;

pub struct Tpm {
    pub present: bool,
    pub version: String,
    pub device: String,
    pub usable: bool,
    pub reason: String,
}

/// Версия выбранного чипа; None — чипов нет. TPM 2.0 предпочтительнее.
fn chip_version(root: &str) -> Option<String> {
    let mut chips: Vec<_> = fs::read_dir(root)
        .ok()?
        .flatten()
        .filter(|e| e.file_name().to_string_lossy().starts_with("tpm"))
        .map(|e| e.path())
        .filter(|p| p.exists())
        .collect();
    chips.sort();
    let mut chosen = None;
    for chip in chips {
        let ver: String = sys::read(chip.join("tpm_version_major"))
            .unwrap_or_default()
            .chars()
            .filter(|c| *c != ' ' && *c != '\n')
            .collect();
        if ver == "2" {
            return Some(ver);
        }
        chosen = Some(ver); // как в Bash: версия последнего чипа
    }
    chosen
}

fn getcap(device: &str) -> bool {
    let tries: u32 = sys::env_or("NIDA_TPM_GETCAP_TRIES", "5")
        .parse()
        .unwrap_or(5);
    let pause = sys::env_or("NIDA_TPM_GETCAP_SLEEP", "1")
        .parse::<f64>()
        .ok()
        .and_then(|s| Duration::try_from_secs_f64(s).ok())
        .unwrap_or(Duration::from_secs(1));
    if sys::have("udevadm") {
        sys::run_quiet("udevadm", &["settle", "--timeout=5"]);
    }
    let cmd = || {
        let mut c = Command::new("tpm2_getcap");
        c.arg("properties-fixed");
        c
    };
    for i in 1..=tries {
        if sys::succeeds(cmd().env("TPM2TOOLS_TCTI", format!("device:{device}")))
            || sys::succeeds(&mut cmd())
        {
            return true;
        }
        if i < tries {
            std::thread::sleep(pause);
        }
    }
    false
}

pub fn collect(cat: &Catalog) -> Tpm {
    if sys::env("NIDA_TPM_SKIP_MODPROBE").as_deref() != Some("1") {
        for m in ["tpm", "tpm_tis", "tpm_crb"] {
            sys::run_quiet("modprobe", &[m]);
        }
    }
    let mut tpm = Tpm {
        present: false,
        version: String::new(),
        device: String::new(),
        usable: false,
        reason: String::new(),
    };
    let key = match chip_version(&sys::env_or("NIDA_TPM_SYSFS", "/sys/class/tpm")) {
        None => "hw.tpm.none",
        Some(ver) => {
            tpm.present = true;
            tpm.version = if ver.is_empty() {
                "unknown".into()
            } else {
                ver
            };
            tpm.device = [
                sys::env_or("NIDA_TPM_DEV_RM", "/dev/tpmrm0"),
                sys::env_or("NIDA_TPM_DEV", "/dev/tpm0"),
            ]
            .into_iter()
            .find(|d| Path::new(d).exists())
            .unwrap_or_default();
            match tpm.version.as_str() {
                "1" => "hw.tpm.v1",
                "2" if tpm.device.is_empty() => "hw.tpm.nodev",
                "2" if !sys::have("tpm2_getcap") => {
                    // Live без пакета: отвечают sysfs и узел устройства.
                    tpm.usable = true;
                    "hw.tpm.sysfs"
                }
                "2" => {
                    tpm.usable = getcap(&tpm.device);
                    if tpm.usable {
                        "hw.tpm.ok"
                    } else {
                        "hw.tpm.noresp"
                    }
                }
                _ => "hw.tpm.unknown",
            }
        }
    };
    tpm.reason = cat.msg(key, &[]);
    tpm
}

impl Tpm {
    fn status(&self, cat: &Catalog, prefix: &str) -> String {
        if self.usable {
            cat.msg(&format!("{prefix}ok"), &[])
        } else if self.present {
            cat.msg(&format!("{prefix}no"), &[("reason", &self.reason)])
        } else {
            cat.msg(&format!("{prefix}none"), &[])
        }
    }

    pub fn status_line(&self, cat: &Catalog) -> String {
        self.status(cat, "hw.tpm.line_")
    }

    pub fn short_status(&self, cat: &Catalog) -> String {
        self.status(cat, "cfm.tpm_")
    }

    pub fn confirm_line(&self, cat: &Catalog) -> String {
        cat.msg("cfm.tpm", &[("tpm", &self.short_status(cat))])
    }

    /// Содержимое /etc/nida/tpm.json.
    pub fn json(&self) -> Value {
        let opt = |s: &str| (!s.is_empty()).then(|| s.to_string());
        json!({
            "present": self.present,
            "version": opt(&self.version),
            "device": opt(&self.device),
            "usable": self.usable,
            "reason": self.reason,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn chip_choice() {
        let dir = std::env::temp_dir().join(format!("nida-probe-tpm-{}", std::process::id()));
        let root = dir.to_str().unwrap();
        assert_eq!(chip_version(root), None);
        fs::create_dir_all(dir.join("other")).unwrap();
        assert_eq!(chip_version(root), None);
        fs::create_dir_all(dir.join("tpm0")).unwrap();
        fs::write(dir.join("tpm0/tpm_version_major"), "1\n").unwrap();
        fs::create_dir_all(dir.join("tpm1")).unwrap();
        assert_eq!(chip_version(root).as_deref(), Some(""));
        fs::write(dir.join("tpm1/tpm_version_major"), "2 \n").unwrap();
        assert_eq!(chip_version(root).as_deref(), Some("2"));
        fs::remove_dir_all(dir).unwrap();
    }
}
