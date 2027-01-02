//! nida-probe — JSON-снимки для GUI/TUI установщика.
//! `nida-probe lib <функция> [арг...]` — внутренний вход Bash-обёрток installer/lib.
mod disk;
mod hw;
mod i18n;
mod sys;
mod tpm;

use i18n::Catalog;
use serde_json::{json, Value};
use std::io::Write;
use std::path::Path;
use std::process::ExitCode;

const RUN_DIR: &str = "/run/nida";

fn usage() -> i32 {
    eprintln!("usage: nida-probe hardware|disks|ifaces|version");
    2
}

fn line(v: Value) -> String {
    format!("{v}\n")
}

fn lines(items: &[String]) -> String {
    items.iter().flat_map(|i| [i.as_str(), "\n"]).collect()
}

fn public(cmd: &str) -> Result<String, i32> {
    let run = Path::new(RUN_DIR);
    let lang = i18n::detect(run);
    i18n::persist(run, lang);
    match cmd {
        "hardware" => {
            let cat = Catalog::load(&i18n::installer_dir(), lang);
            let h = hw::collect(&cat)?;
            let warnings = hw::warnings(&cat, &h.ram_mb.to_string(), h.boot_mode, &h.tpm, true);
            Ok(line(json!({
                "cpu": h.cpu,
                "cores": h.cores,
                "ram_mb": h.ram_mb,
                "boot_mode": h.boot_mode,
                "interfaces": h.interfaces,
                "warnings": warnings.join(" ").trim(),
                "tpm_present": h.tpm.present,
                "tpm_version": h.tpm.version,
                "tpm_usable": h.tpm.usable,
                "tpm_reason": h.tpm.reason,
                "tpm_device": h.tpm.device,
            })))
        }
        "disks" => {
            let disks: Vec<Value> = disk::candidates().iter().map(disk::Disk::json).collect();
            Ok(line(
                json!({"disks": disks, "warn_disk_gb": disk::warn_gb()}),
            ))
        }
        "ifaces" => {
            let list: Vec<Value> = hw::interfaces()?
                .iter()
                .map(|n| json!({"name": n, "mac": hw::mac(n).trim()}))
                .collect();
            Ok(line(json!({"interfaces": list})))
        }
        "version" => {
            let ver = sys::payload_get("release-manifest.yaml", "distro", "version")
                .unwrap_or_else(|| "1.0".into());
            Ok(line(json!({"version": ver})))
        }
        _ => Err(usage()),
    }
}

/// Присваивание для `eval` в Bash-обёртке.
fn assign(name: &str, value: impl ToString) -> String {
    format!("{name}='{}'\n", value.to_string().replace('\'', "'\\''"))
}

fn tpm_vars(t: &tpm::Tpm) -> String {
    [
        assign("HW_TPM_PRESENT", t.present),
        assign("HW_TPM_VERSION", &t.version),
        assign("HW_TPM_DEVICE", &t.device),
        assign("HW_TPM_USABLE", t.usable),
        assign("HW_TPM_REASON", &t.reason),
    ]
    .concat()
}

fn lib(args: &[String]) -> Result<String, i32> {
    let arg = |i: usize| args.get(i).map(String::as_str).unwrap_or("");
    match arg(0) {
        "list_candidate_disks" => return Ok(disk::candidates().iter().map(|d| d.line()).collect()),
        "disk_has_nida" => {
            return if disk::has_nida(arg(1)) {
                Ok(String::new())
            } else {
                Err(1)
            }
        }
        "list_interfaces" => return Ok(lines(&hw::interfaces()?)),
        "iface_mac" => return Ok(hw::mac(arg(1))),
        _ => {}
    }
    let cat = Catalog::load(&i18n::installer_dir(), i18n::detect(Path::new(RUN_DIR)));
    if arg(0) == "collect_hardware_info" {
        let h = hw::collect(&cat)?;
        return Ok([
            assign("HW_CPU_MODEL", &h.cpu),
            assign("HW_CPU_CORES", h.cores),
            assign("HW_RAM_KB", h.ram_kb),
            assign("HW_RAM_MB", h.ram_mb),
            assign("HW_BOOT_MODE", h.boot_mode),
            assign("HW_INTERFACES", h.interfaces.join("\n")),
            tpm_vars(&h.tpm),
        ]
        .concat());
    }
    let t = tpm::collect(&cat);
    let out = match arg(0) {
        "collect_tpm_info" => return Ok(tpm_vars(&t)),
        "tpm_status_line" => t.status_line(&cat),
        "tpm_short_status" => t.short_status(&cat),
        "tpm_confirm_line" => t.confirm_line(&cat),
        "tpm_status_json" => t.json().to_string(),
        "hardware_warnings" => {
            // Прежний `echo -e` оставлял пустую строку после списка.
            lines(&hw::warnings(&cat, arg(1), arg(2), &t, arg(3) == "1"))
        }
        _ => return Err(usage()),
    };
    Ok(tpm_vars(&t) + &assign("_nida_probe_out", out))
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args_os()
        .skip(1)
        .map(|a| a.to_string_lossy().into_owned())
        .collect();
    let res = match args.first().map(String::as_str) {
        Some("lib") => lib(&args[1..]),
        cmd => public(cmd.unwrap_or("")),
    };
    match res {
        Ok(out) => {
            // Закрытый pipe (`| head -1`) не считается ошибкой.
            let _ = std::io::stdout().write_all(out.as_bytes());
            ExitCode::SUCCESS
        }
        Err(code) => ExitCode::from(u8::try_from(code).unwrap_or(1)),
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn quoting() {
        assert_eq!(super::assign("A", "it's"), "A='it'\\''s'\n");
    }
}
