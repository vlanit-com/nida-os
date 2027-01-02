//! Сведения об оборудовании, предупреждения и сетевые интерфейсы.
use crate::i18n::Catalog;
use crate::{disk, sys, tpm};
use std::path::Path;

pub struct Hardware {
    pub cpu: String,
    pub cores: u64,
    pub ram_kb: u64,
    pub ram_mb: u64,
    pub boot_mode: &'static str,
    pub interfaces: Vec<String>,
    pub tpm: tpm::Tpm,
}

fn cpu_field(cpuinfo: &str, key: &str) -> String {
    cpuinfo
        .lines()
        .find(|l| l.contains(key))
        .map(|l| l.split_once(':').map_or(l, |(_, v)| v))
        .unwrap_or("")
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
}

fn cpu_model(cpuinfo: &str) -> String {
    let m = cpu_field(cpuinfo, "model name");
    if m.is_empty() {
        cpu_field(cpuinfo, "Model")
    } else {
        m
    }
}

fn mem_total_kb(meminfo: &str) -> u64 {
    meminfo
        .lines()
        .find(|l| l.contains("MemTotal"))
        .and_then(|l| l.split_whitespace().nth(1)?.parse().ok())
        .unwrap_or(0)
}

/// Имена из `ip -o link show` без lo; `eth0@if3` → `eth0`.
fn parse_links(out: &str, skip: &[&str]) -> Vec<String> {
    out.lines()
        .filter_map(|l| l.split(": ").nth(1))
        .filter(|n| *n != "lo" && !skip.iter().any(|p| n.starts_with(p)))
        .map(|n| n.split('@').next().unwrap_or("").to_string())
        .collect()
}

fn links(skip: &[&str]) -> Result<Vec<String>, i32> {
    sys::output("ip", &["-o", "link", "show"], false).map(|o| parse_links(&o, skip))
}

pub fn interfaces() -> Result<Vec<String>, i32> {
    links(&["docker", "veth", "br-"])
}

pub fn mac(iface: &str) -> String {
    sys::read(format!("/sys/class/net/{iface}/address")).unwrap_or_default()
}

pub fn collect(cat: &Catalog) -> Result<Hardware, i32> {
    let cores = sys::output("nproc", &[], false)?;
    let ram_kb = mem_total_kb(&sys::read("/proc/meminfo").unwrap_or_default());
    Ok(Hardware {
        cpu: cpu_model(&sys::read("/proc/cpuinfo").unwrap_or_default()),
        cores: cores.trim().parse().unwrap_or(0),
        ram_kb,
        ram_mb: ram_kb / 1024,
        boot_mode: if Path::new("/sys/firmware/efi").is_dir() {
            "UEFI"
        } else {
            "Legacy/CSM"
        },
        interfaces: links(&[])?,
        tpm: tpm::collect(cat),
    })
}

pub fn warnings(
    cat: &Catalog,
    ram_mb: &str,
    boot_mode: &str,
    tpm: &tpm::Tpm,
    check_disks: bool,
) -> Vec<String> {
    let mut w = Vec::new();
    let min = sys::payload_int("min_ram_mb", 2048);
    if ram_mb.trim().parse::<i64>().is_ok_and(|r| r < min) {
        w.push(cat.msg("hw.warn.ram", &[("ram", ram_mb), ("min", &min.to_string())]));
    }
    if boot_mode != "UEFI" {
        w.push(cat.msg("hw.warn.uefi", &[]));
    }
    if !tpm.usable {
        w.push(cat.msg("hw.warn.tpm", &[("reason", &tpm.reason)]));
    }
    if check_disks {
        for d in disk::candidates().iter().filter(|d| d.has_mark()) {
            w.push(cat.msg("hw.warn.nida", &[("disk", &d.dev)]));
        }
    }
    w
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn proc_fields() {
        assert_eq!(
            cpu_model("cpu\t: 0\nmodel name\t: Intel(R)  Xeon \n"),
            "Intel(R) Xeon"
        );
        assert_eq!(cpu_model("Model\t\t: Board 4\n"), "Board 4");
        assert_eq!(cpu_model(""), "");
        assert_eq!(
            mem_total_kb("MemTotal:       4096 kB\nMemFree: 1 kB\n"),
            4096
        );
    }

    #[test]
    fn link_names() {
        let out = "1: lo: <UP>\n2: eth0@if3: <UP>\n3: veth1@if2: <UP>\n";
        assert_eq!(parse_links(out, &[]), ["eth0", "veth1"]);
        assert_eq!(parse_links(out, &["veth"]), ["eth0"]);
    }
}
