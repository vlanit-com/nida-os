//! Геометрия диска и принадлежность LVM-тома диску.

/// Минимальный размер Data-LV, ГиБ.
pub const DATA_MIN_GIB: i64 = 8;
pub const DEFAULT_SYSTEM_PCT: f64 = 25.0;

/// Место под LVM (МиБ) по меньшему диску: минус ESP 1024 и запас 128.
pub fn usable_mib(sizes: &[u64]) -> i64 {
    let min = sizes.iter().copied().min().unwrap_or(0);
    (min / 1024 / 1024) as i64 - 1024 - 128
}

/// Число в начале строки, как его читал awk; иначе 0.
pub fn parse_pct(raw: &str) -> f64 {
    let s = raw.trim_start();
    (1..=s.len())
        .rev()
        .filter_map(|n| s.get(..n))
        .filter(|p| {
            p.bytes()
                .all(|b| b.is_ascii_digit() || b"+-.eE".contains(&b))
        })
        .find_map(|p| p.parse::<f64>().ok())
        .unwrap_or(0.0)
}

/// root-LV (МиБ): процент от usable в пределах 1..90.
pub fn root_mib(usable: i64, pct: f64) -> i64 {
    (usable as f64 * pct.clamp(1.0, 90.0) / 100.0) as i64
}

pub fn data_mib(usable: i64, pct: f64) -> i64 {
    usable - root_mib(usable, pct)
}

/// Том лежит на самом диске или его разделе (sda2, nvme0n1p2).
pub fn on_disk(pv: &str, disk: &str) -> bool {
    let Some(rest) = pv.strip_prefix(disk) else {
        return false;
    };
    let num = rest.strip_prefix('p').unwrap_or(rest);
    rest.is_empty() || num.starts_with(|c: char| c.is_ascii_digit())
}

pub fn human_gb(bytes: u64) -> String {
    format!("{:.1}", bytes as f64 / 1073741824.0)
}
