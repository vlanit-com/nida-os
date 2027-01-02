//! Статическая настройка IPv4 (#96).
use crate::error::{Code, ValidationError};
use std::net::Ipv4Addr;

/// Строгий IPv4: четыре октета без ведущих нулей.
fn ipv4(s: &str) -> Option<u32> {
    s.parse::<Ipv4Addr>().ok().map(u32::from)
}

fn prefix(s: &str) -> Option<u8> {
    let digits = !s.is_empty() && s.len() <= 2 && s.bytes().all(|b| b.is_ascii_digit());
    if !digits || (s.len() == 2 && s.starts_with('0')) {
        return None;
    }
    s.parse().ok().filter(|p| *p <= 32)
}

fn mask(prefix: u8) -> u32 {
    u32::MAX.checked_shl(32 - u32::from(prefix)).unwrap_or(0)
}

/// Маска в точечной записи для /etc/network/interfaces.
pub fn netmask(prefix: u8) -> Option<Ipv4Addr> {
    (prefix <= 32).then(|| Ipv4Addr::from(mask(prefix)))
}

pub fn validate_static(addr: &str, gw: &str, dns: &str) -> Result<(), ValidationError> {
    let bad_addr = || ValidationError::new(Code::AddrCidr, "network.address").arg("addr", addr);
    let (ip, pfx) = addr
        .split_once('/')
        .and_then(|(ip, p)| Some((ipv4(ip)?, prefix(p)?)))
        .ok_or_else(bad_addr)?;
    if gw.is_empty() {
        return Err(ValidationError::new(Code::NeedStatic, "network.gateway"));
    }
    if pfx == 0 {
        return Err(bad_addr());
    }
    let gw_ip = ipv4(gw)
        .ok_or_else(|| ValidationError::new(Code::GwBad, "network.gateway").arg("gw", gw))?;
    let m = mask(pfx);
    if ip & m != gw_ip & m {
        return Err(ValidationError::new(Code::GwSubnet, "network.gateway")
            .arg("addr", addr)
            .arg("gw", gw));
    }
    // Разделители как IFS в Bash: так же список режется при записи конфига.
    if dns
        .split([' ', '\t', '\n'])
        .any(|d| !d.is_empty() && ipv4(d).is_none())
    {
        return Err(ValidationError::new(Code::DnsBad, "network.dns").arg("dns", dns));
    }
    Ok(())
}
