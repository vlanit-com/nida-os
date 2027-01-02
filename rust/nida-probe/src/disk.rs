//! Диски-кандидаты и поиск прежней установки Nida OS.
use crate::sys;
use serde_json::{json, Value};
use std::os::unix::fs::FileTypeExt;
use std::path::Path;

#[derive(Debug, PartialEq)]
pub struct Disk {
    pub dev: String,
    pub size: u64,
    pub tran: String,
    pub model: String,
}

/// lsblk -J: bool в новых версиях util-linux, "0"/"1" в старых.
fn is_off(v: &Value) -> bool {
    match v {
        Value::Bool(b) => !b,
        Value::Number(n) => n.as_u64() == Some(0),
        Value::String(s) => s == "0",
        _ => false,
    }
}

fn is_live(dev: &str, src: &str) -> bool {
    match src.strip_prefix(dev) {
        Some(rest) => rest.is_empty() || rest.starts_with(|c: char| c == 'p' || c.is_ascii_digit()),
        None => false,
    }
}

fn parse(lsblk: &str, src: &str) -> Vec<Disk> {
    let Ok(v) = serde_json::from_str::<Value>(lsblk) else {
        return Vec::new();
    };
    let text = |d: &Value, k: &str| d[k].as_str().unwrap_or("").trim().to_string();
    v["blockdevices"]
        .as_array()
        .map(Vec::as_slice)
        .unwrap_or_default()
        .iter()
        .filter(|d| d["type"] == "disk" && is_off(&d["rm"]) && is_off(&d["ro"]))
        .map(|d| Disk {
            dev: format!("/dev/{}", text(d, "name")),
            size: d["size"]
                .as_u64()
                .or_else(|| d["size"].as_str()?.parse().ok())
                .unwrap_or(0),
            tran: text(d, "tran"),
            model: text(d, "model"),
        })
        .filter(|d| !is_live(&d.dev, src))
        .collect()
}

fn first_partition(disk: &str) -> String {
    if disk.contains("nvme") || disk.contains("mmcblk") {
        format!("{disk}p1")
    } else {
        format!("{disk}1")
    }
}

fn is_nida_label(label: &str) -> bool {
    matches!(label.trim_end_matches('\n'), "NIDA_EFI" | "NIDA-ESPB")
}

/// Законченная установка: загрузчик на ESP пишется предпоследним шагом.
pub fn has_nida(disk: &str) -> bool {
    let part = first_partition(disk);
    let block = std::fs::metadata(&part)
        .map(|m| m.file_type().is_block_device())
        .unwrap_or(false);
    if !block {
        return false;
    }
    let label = sys::output("blkid", &["-s", "LABEL", "-o", "value", &part], true);
    if !is_nida_label(&label.unwrap_or_default()) {
        return false;
    }
    let Ok(mnt) = sys::output("mktemp", &["-d"], false) else {
        return false;
    };
    let mnt = mnt.trim_end();
    let mut found = false;
    if sys::run_quiet("mount", &["-o", "ro", &part, mnt]) {
        found = Path::new(mnt).join("EFI/NIDA/grubx64.efi").is_file();
        sys::run_quiet("umount", &[mnt]);
    }
    let _ = std::fs::remove_dir(mnt);
    found
}

fn mark(model: &mut String) {
    if !model.is_empty() {
        model.push_str(", ");
    }
    model.push_str("Nida OS");
}

/// Внутренние несъёмные диски, кроме носителя live-среды.
pub fn candidates() -> Vec<Disk> {
    let src = sys::output("findmnt", &["-n", "-o", "SOURCE", &sys::iso_mount()], true)
        .unwrap_or_default();
    let cols = "NAME,TYPE,RM,RO,SIZE,MODEL,TRAN";
    let raw = sys::output("lsblk", &["-b", "-d", "-J", "-o", cols], true).unwrap_or_default();
    let mut disks = parse(&raw, src.trim_end_matches('\n'));
    for d in &mut disks {
        if has_nida(&d.dev) {
            mark(&mut d.model);
        }
    }
    disks
}

/// Округление до 0.1 как round() в Python (половина к чётному).
fn gib(bytes: u64) -> f64 {
    format!("{:.1}", bytes as f64 / 1073741824.0)
        .parse()
        .unwrap_or(0.0)
}

impl Disk {
    pub fn has_mark(&self) -> bool {
        self.model.ends_with("Nida OS")
    }

    pub fn line(&self) -> String {
        format!("{}|{}|{}|{}\n", self.dev, self.size, self.tran, self.model)
    }

    pub fn json(&self) -> Value {
        let model = if self.model.is_empty() {
            "unknown"
        } else {
            &self.model
        };
        json!({
            "dev": self.dev,
            "size_bytes": self.size,
            "size_gib": gib(self.size),
            "tran": self.tran,
            "model": model,
        })
    }
}

pub fn warn_gb() -> i64 {
    sys::env("WARN_DISK_GB")
        .and_then(|v| v.parse().ok())
        .unwrap_or_else(|| sys::payload_int("warn_disk_gb", 64))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn multiword_model_and_old_lsblk() {
        let raw = r#"{"blockdevices":[
          {"name":"sda","type":"disk","rm":false,"ro":false,"size":100,"model":"Samsung SSD 870 EVO  ","tran":"sata"},
          {"name":"vda","type":"disk","rm":"0","ro":"0","size":"200","model":null,"tran":"virtio"},
          {"name":"sdb","type":"disk","rm":"1","ro":"0","size":"300","model":"x","tran":"usb"}]}"#;
        let d = parse(raw, "");
        assert_eq!(d.len(), 2);
        assert_eq!(d[0].line(), "/dev/sda|100|sata|Samsung SSD 870 EVO\n");
        assert_eq!(d[1].line(), "/dev/vda|200|virtio|\n");
        assert_eq!(d[1].json()["model"], "unknown");
        assert!(parse("", "").is_empty());
    }

    #[test]
    fn live_source() {
        assert!(is_live("/dev/sda", "/dev/sda"));
        assert!(is_live("/dev/sda", "/dev/sda1"));
        assert!(is_live("/dev/nvme0n1", "/dev/nvme0n1p1"));
        assert!(!is_live("/dev/sda", "/dev/sdaa1"));
        assert!(!is_live("/dev/sda", ""));
    }

    #[test]
    fn nida_mark() {
        assert_eq!(first_partition("/dev/sda"), "/dev/sda1");
        assert_eq!(first_partition("/dev/mmcblk0"), "/dev/mmcblk0p1");
        assert!(is_nida_label("NIDA-ESPB\n") && !is_nida_label("EFI\n"));
        let (mut a, mut b) = (String::new(), "M".to_string());
        mark(&mut a);
        mark(&mut b);
        assert_eq!((a.as_str(), b.as_str()), ("Nida OS", "M, Nida OS"));
    }

    #[test]
    fn rounding() {
        assert_eq!(gib(1342177280), 1.2);
        assert_eq!(gib(1879048192), 1.8);
    }
}
