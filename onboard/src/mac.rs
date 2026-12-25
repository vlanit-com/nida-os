//! NIC/MAC selection: default = interface owning the default IPv4 route,
//! else first UP non-loopback; picker may override (spec: box-onboard-trust).

use std::path::Path;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct NicInfo {
    pub name: String,
    pub mac: String, // normalized lowercase colon-hex
    pub up: bool,
    pub loopback: bool,
}

/// Normalize to lowercase colon-hex `aa:bb:cc:dd:ee:ff` (colon or dash input).
pub fn normalize_mac(input: &str) -> Result<String, String> {
    let cleaned: String = input.trim().chars().filter(|c| *c != ':' && *c != '-').collect();
    if cleaned.len() != 12 || !cleaned.chars().all(|c| c.is_ascii_hexdigit()) {
        return Err(format!("invalid MAC address: {input:?}"));
    }
    let lower = cleaned.to_ascii_lowercase();
    let out = (0..6).map(|i| &lower[i * 2..i * 2 + 2]).collect::<Vec<_>>().join(":");
    if out == "00:00:00:00:00:00" {
        return Err("MAC address 00:00:00:00:00:00 is not a real NIC".into());
    }
    Ok(out)
}

/// Parse /proc/net/route content; return iface of the default route (dest
/// 00000000) with the lowest metric.
pub fn parse_default_route_iface(route_table: &str) -> Option<String> {
    parse_default_route_ifaces(route_table).into_iter().next()
}

/// Default-route ifaces, lowest metric first.
pub fn parse_default_route_ifaces(route_table: &str) -> Vec<String> {
    let mut rows: Vec<(u64, String)> = Vec::new();
    for line in route_table.lines().skip(1) {
        let f: Vec<&str> = line.split_whitespace().collect();
        // Iface Destination Gateway Flags RefCnt Use Metric Mask ...
        if f.len() < 7 || f[1] != "00000000" {
            continue;
        }
        let metric: u64 = f[6].parse().unwrap_or(u64::MAX);
        rows.push((metric, f[0].to_string()));
    }
    rows.sort_by_key(|(m, _)| *m);
    rows.into_iter().map(|(_, name)| name).collect()
}

/// Default claimed MAC: default-route iface with a MAC, else first UP non-loopback.
pub fn pick_default<'a>(nics: &'a [NicInfo], default_iface: Option<&str>) -> Option<&'a NicInfo> {
    if let Some(name) = default_iface {
        if let Some(nic) = nics.iter().find(|n| n.name == name && !n.loopback) {
            return Some(nic);
        }
    }
    nics.iter().find(|n| n.up && !n.loopback)
}

/// Prefer the lowest-metric default route whose iface has a claimable MAC.
pub fn pick_default_routed<'a>(nics: &'a [NicInfo], route_ifaces: &[String]) -> Option<&'a NicInfo> {
    for name in route_ifaces {
        if let Some(nic) = nics.iter().find(|n| n.name == *name && !n.loopback) {
            return Some(nic);
        }
    }
    nics.iter().find(|n| n.up && !n.loopback)
}

/// Picker override: an UP, non-loopback local NIC by name.
pub fn choose_by_name<'a>(nics: &'a [NicInfo], name: &str) -> Result<&'a NicInfo, String> {
    let nic = nics.iter().find(|n| n.name == name)
        .ok_or_else(|| format!("no such interface: {name}"))?;
    if nic.loopback {
        return Err(format!("{name} is loopback, not a claimable NIC"));
    }
    if !nic.up {
        return Err(format!("{name} is not UP"));
    }
    Ok(nic)
}

pub trait NicSource {
    fn list(&self) -> Vec<NicInfo>;
    fn default_route_iface(&self) -> Option<String>;
    fn default_route_ifaces(&self) -> Vec<String> {
        self.default_route_iface().into_iter().collect()
    }
}

/// UP non-loopback NICs that can be claimed. Order follows `list()`.
pub fn up_claimable(nics: &[NicInfo]) -> Vec<NicInfo> {
    nics.iter().filter(|n| n.up && !n.loopback).cloned().collect()
}

/// Ask which NIC only on a terminal, with no `--iface`, and more than one UP NIC.
pub fn nic_choice_needed(up_count: usize, stdin_is_terminal: bool, explicit_iface: bool) -> bool {
    !explicit_iface && stdin_is_terminal && up_count > 1
}

fn setup_lang_ru() -> bool {
    crate::ui::lang_ru()
}

/// Empty input keeps `default_idx` (1-based). Returns a 0-based index.
pub fn parse_nic_choice(raw: &str, default_idx: usize, count: usize) -> Result<usize, String> {
    let idx = if raw.trim().is_empty() {
        default_idx
    } else {
        raw.trim().parse::<usize>().map_err(|_| {
            if setup_lang_ru() {
                format!("нужен номер карты, получено {raw:?}")
            } else {
                format!("need a NIC number, got {raw:?}")
            }
        })?
    };
    if idx == 0 || idx > count {
        return Err(if setup_lang_ru() {
            format!("нет карты с номером {idx}")
        } else {
            format!("no NIC numbered {idx}")
        });
    }
    Ok(idx - 1)
}

/// Claimed MAC: picker name if given, else the default rule.
pub fn claim_mac(source: &dyn NicSource, picker: Option<&str>) -> Result<String, String> {
    let nics = source.list();
    let nic = match picker {
        Some(name) => choose_by_name(&nics, name)?,
        None => pick_default_routed(&nics, &source.default_route_ifaces())
            .ok_or("no UP non-loopback NIC to claim a MAC from")?,
    };
    Ok(nic.mac.clone())
}

pub struct SystemNicSource;

impl NicSource for SystemNicSource {
    fn list(&self) -> Vec<NicInfo> {
        let mut out = Vec::new();
        let Ok(entries) = std::fs::read_dir("/sys/class/net") else { return out };
        let mut names: Vec<String> = entries.flatten()
            .filter_map(|e| e.file_name().into_string().ok()).collect();
        names.sort();
        for name in names {
            let base = Path::new("/sys/class/net").join(&name);
            let Ok(raw) = std::fs::read_to_string(base.join("address")) else { continue };
            let Ok(mac) = normalize_mac(raw.trim()) else { continue };
            let oper = std::fs::read_to_string(base.join("operstate")).unwrap_or_default();
            let flags = std::fs::read_to_string(base.join("flags")).unwrap_or_default();
            // IFF_LOOPBACK = 0x8, IFF_UP = 0x1 in sysfs flags.
            let flagv = u64::from_str_radix(flags.trim().trim_start_matches("0x"), 16).unwrap_or(0);
            out.push(NicInfo {
                loopback: flagv & 0x8 != 0 || name == "lo",
                up: oper.trim() == "up" || flagv & 0x1 != 0,
                mac,
                name,
            });
        }
        out
    }
    fn default_route_iface(&self) -> Option<String> {
        self.default_route_ifaces().into_iter().next()
    }
    fn default_route_ifaces(&self) -> Vec<String> {
        let Ok(table) = std::fs::read_to_string("/proc/net/route") else { return Vec::new() };
        parse_default_route_ifaces(&table)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn nic(name: &str, mac: &str, up: bool, lo: bool) -> NicInfo {
        NicInfo { name: name.into(), mac: mac.into(), up, loopback: lo }
    }
    fn sample() -> Vec<NicInfo> {
        vec![
            nic("lo", "00:00:00:00:00:00", true, true),
            nic("eth0", "aa:bb:cc:dd:ee:01", true, false),
            nic("eth1", "aa:bb:cc:dd:ee:02", false, false),
            nic("wlan0", "aa:bb:cc:dd:ee:03", true, false),
        ]
    }
    struct Fake(Vec<NicInfo>, Option<String>);
    impl NicSource for Fake {
        fn list(&self) -> Vec<NicInfo> { self.0.clone() }
        fn default_route_iface(&self) -> Option<String> { self.1.clone() }
    }

    #[test]
    fn normalize_cases() {
        assert_eq!(normalize_mac("AA:BB:CC:DD:EE:FF").unwrap(), "aa:bb:cc:dd:ee:ff");
        assert_eq!(normalize_mac("aa-bb-cc-dd-ee-ff").unwrap(), "aa:bb:cc:dd:ee:ff");
        assert_eq!(normalize_mac("  aabbccddeeff ").unwrap(), "aa:bb:cc:dd:ee:ff");
        assert!(normalize_mac("aa:bb:cc:dd:ee").is_err());
        assert!(normalize_mac("zz:bb:cc:dd:ee:ff").is_err());
        assert!(normalize_mac("00:00:00:00:00:00").is_err());
        assert!(normalize_mac("").is_err());
    }

    const ROUTE: &str = "Iface\tDestination\tGateway\tFlags\tRefCnt\tUse\tMetric\tMask\tMTU\tWindow\tIRTT\n\
        eth0\t00000000\t0101A8C0\t0003\t0\t0\t100\t00000000\t0\t0\t0\n\
        wlan0\t00000000\t0101A8C0\t0003\t0\t0\t600\t00000000\t0\t0\t0\n\
        eth0\t0001A8C0\t00000000\t0001\t0\t0\t100\t00FFFFFF\t0\t0\t0\n";

    #[test]
    fn default_route_picks_lowest_metric() {
        assert_eq!(parse_default_route_iface(ROUTE).as_deref(), Some("eth0"));
        assert_eq!(parse_default_route_ifaces(ROUTE), vec!["eth0", "wlan0"]);
        assert_eq!(parse_default_route_iface("only header\n"), None);
    }

    #[test]
    fn default_is_default_route_iface() {
        let nics = sample();
        let got = pick_default(&nics, Some("wlan0")).unwrap();
        assert_eq!(got.name, "wlan0"); // 5.2.1 default = default-route NIC
        assert_eq!(claim_mac(&Fake(nics, Some("eth0".into())), None).unwrap(), "aa:bb:cc:dd:ee:01");
    }

    #[test]
    fn default_route_without_mac_uses_next_route() {
        let nics = sample();
        let routes = vec!["tun0".into(), "wlan0".into()];
        assert_eq!(pick_default_routed(&nics, &routes).unwrap().name, "wlan0");
    }

    #[test]
    fn choice_only_on_tty_with_several_nics() {
        assert!(!nic_choice_needed(1, true, false));
        assert!(!nic_choice_needed(2, false, false));
        assert!(!nic_choice_needed(2, true, true));
        assert!(nic_choice_needed(2, true, false));
        assert_eq!(parse_nic_choice("", 2, 3).unwrap(), 1);
        assert_eq!(parse_nic_choice("1", 2, 3).unwrap(), 0);
        assert!(parse_nic_choice("9", 1, 3).is_err());
    }

    #[test]
    fn fallback_first_up_non_loopback() {
        let nics = sample();
        assert_eq!(pick_default(&nics, None).unwrap().name, "eth0");
        assert_eq!(pick_default(&nics, Some("missing0")).unwrap().name, "eth0");
    }

    #[test]
    fn picker_overrides_default() {
        let src = Fake(sample(), Some("eth0".into()));
        assert_eq!(claim_mac(&src, Some("wlan0")).unwrap(), "aa:bb:cc:dd:ee:03"); // 5.2.1 picker
        assert!(claim_mac(&src, Some("eth1")).is_err()); // down
        assert!(claim_mac(&src, Some("lo")).is_err()); // loopback
        assert!(claim_mac(&src, Some("nope0")).is_err());
    }

    #[test]
    fn up_claimable_skips_down_and_loopback() {
        let names: Vec<_> = up_claimable(&sample()).into_iter().map(|n| n.name).collect();
        assert_eq!(names, vec!["eth0", "wlan0"]);
    }
}
