//! /usr/local/sbin/nida-doctor — сводная диагностика Nida OS (#9, #142).
//! Спека: docs/specs/rust-nida-doctor.md.
mod catalog;
mod checks;
mod sys;

use catalog::GROUPS;
use checks::{Check, FAIL, OK, SKIP, WARN};
use std::io::Write;
use std::os::unix::process::CommandExt;
use std::process::{exit, Command};
use sys::{env, path_or, read, sys};

const RU: usize = 0;
const EN: usize = 1;

const HELP: &str = "/usr/local/sbin/nida-doctor — сводная диагностика установленной Nida OS
(issue #9, спека: docs/specs/rust-nida-doctor.md).

  nida-doctor              — полный отчёт (OK/FAIL/WARN/SKIP по группам)
  nida-doctor --quiet      — только код возврата (0 = нет FAIL; WARN ок)
  nida-doctor --fix-hints  — под каждой проблемой команда-исправление
  nida-doctor --json       — машиночитаемый вывод (desc+hint)
  nida-doctor --gui        — HTML+framebuffer UI (issue #56)

Код возврата: 0 — нет FAIL (OK или только WARN); 1 — есть FAIL.
Программа read-only: ничего не меняет в системе.";

fn is_ru(v: &str) -> bool {
    v == "ru" || v.starts_with("ru_")
}

/// NIDA_DOCTOR_LANG > /etc/nida/lang > LC_ALL/LANG > en.
fn pick_lang(explicit: Option<String>, file: &str, locale: &str) -> usize {
    let file: String = file.chars().filter(|c| !c.is_ascii_whitespace()).collect();
    let v = explicit.unwrap_or(file);
    let ru = if v.is_empty() {
        is_ru(locale)
    } else {
        is_ru(&v)
    };
    if ru {
        RU
    } else {
        EN
    }
}

fn detect_lang() -> usize {
    pick_lang(
        env("NIDA_DOCTOR_LANG"),
        &read(path_or("NIDA_DOCTOR_LANG_FILE", "/etc/nida/lang")),
        &env("LC_ALL").or_else(|| env("LANG")).unwrap_or_default(),
    )
}

fn status(rc: i32) -> &'static str {
    match rc {
        OK => "OK",
        FAIL => "FAIL",
        WARN => "WARN",
        _ => "SKIP",
    }
}

fn json_str(s: &str) -> String {
    serde_json::Value::from(s).to_string()
}

fn json_row(group: &str, c: &Check, rc: i32, lang: usize) -> String {
    format!(
        "\n    {{\"group\":{},\"check\":{},\"status\":{},\"desc\":{},\"hint\":{}}}",
        json_str(group),
        json_str(c.id),
        json_str(status(rc)),
        json_str(c.desc(lang)),
        json_str(c.hint[lang])
    )
}

fn text_row(c: &Check, rc: i32, lang: usize, hints: bool) -> String {
    let (id, desc) = (c.id, c.desc(lang));
    let (color, label) = match rc {
        OK => return format!("  \x1b[32mOK\x1b[0m   {id} — {desc}\n"),
        FAIL => (31, ["исправить", "fix"][lang]),
        WARN => (33, ["см.", "see"][lang]),
        _ => {
            let na = ["не применимо", "not applicable"][lang];
            return format!("  \x1b[90mSKIP\x1b[0m {id} — {desc} ({na})\n");
        }
    };
    let mut row = format!("  \x1b[{color}m{}\x1b[0m {id} — {desc}\n", status(rc));
    if hints {
        row += &format!("        └─ {label}: {}\n", c.hint[lang]);
    }
    row
}

fn summary(result: &str, lang: usize) -> String {
    let (color, text) = match result {
        "FAIL" => (
            31,
            [
                "см. пункты FAIL выше (--fix-hints)",
                "see FAIL items above (--fix-hints)",
            ],
        ),
        "WARN" => (
            33,
            [
                "есть предупреждения (не FAIL; --fix-hints)",
                "warnings present (not FAIL; --fix-hints)",
            ],
        ),
        _ => (
            32,
            [
                "все применимые проверки пройдены",
                "all applicable checks passed",
            ],
        ),
    };
    format!(
        "\n\x1b[{color}m{}: {result}\x1b[0m — {}\n",
        ["ИТОГ", "SUMMARY"][lang],
        text[lang]
    )
}

fn os_name() -> Option<String> {
    let body = std::fs::read(sys("/etc/os-release")).ok()?;
    let name = sys::value_in(&sys::text(&body), "PRETTY_NAME");
    let name = name.trim().trim_matches(['"', '\'']);
    Some(if name.is_empty() { "unknown" } else { name }.to_string())
}

fn emit(s: &str) {
    let mut o = std::io::stdout().lock();
    if o.write_all(s.as_bytes()).and_then(|()| o.flush()).is_err() {
        exit(1);
    }
}

fn die(msg: &str) -> ! {
    eprintln!("nida-doctor: {msg}");
    exit(2)
}

fn find(id: &str) -> Option<&'static Check> {
    GROUPS
        .iter()
        .flat_map(|(_, cs)| cs.iter())
        .find(|c| c.id == id)
}

/// Внутренний вход адаптера /opt/nida/lib/checks.sh. Тексты на русском.
fn lib(args: &[String]) -> i32 {
    let arg = |i: usize| args.get(i).map_or("", String::as_str);
    match arg(0) {
        "groups" => {
            for (g, cs) in GROUPS {
                let ids: Vec<&str> = cs.iter().map(|c| c.id).collect();
                emit(&format!("{g}:{}\n", ids.join(" ")));
            }
            OK
        }
        "ota-packages" => {
            let list = checks::ota_packages();
            for p in &list {
                emit(&format!("{p}\n"));
            }
            if list.is_empty() {
                SKIP
            } else {
                OK
            }
        }
        kind @ ("check" | "desc" | "hint") => {
            let Some(c) = find(arg(1)) else {
                die(&format!("неизвестная проверка {}", arg(1)));
            };
            match kind {
                "check" => (c.run)(),
                "desc" => {
                    emit(&format!("{}\n", c.desc(RU)));
                    OK
                }
                _ => {
                    emit(&format!("{}\n", c.hint[RU]));
                    OK
                }
            }
        }
        other => die(&format!("неизвестная команда lib {other}")),
    }
}

fn main() {
    let args: Vec<String> = std::env::args_os()
        .skip(1)
        .map(|a| a.to_string_lossy().into_owned())
        .collect();
    if args.first().is_some_and(|a| a == "lib") {
        exit(lib(&args[1..]));
    }
    let (mut quiet, mut json, mut hints) = (false, false, false);
    for a in &args {
        match a.as_str() {
            "--quiet" => quiet = true,
            "--json" => json = true,
            "--fix-hints" => hints = true,
            "--gui" => {
                let gui = path_or("NIDA_DOCTOR_GUI", "/opt/nida/doctor/launch-gui.sh");
                if !sys::executable(&gui) {
                    die(&format!("GUI не установлен ({gui})"));
                }
                let e = Command::new(&gui).exec();
                eprintln!("nida-doctor: {gui}: {e}");
                exit(126);
            }
            "-h" | "--help" => {
                emit(&format!("{HELP}\n"));
                return;
            }
            _ => die(&format!("неизвестная опция {a} (см. --help)")),
        }
    }
    let lang = detect_lang();
    let plain = !quiet && !json;
    if plain {
        if let Some(os) = os_name() {
            emit(&format!("OS: {os}\n"));
        }
    }
    let (mut failed, mut warned, mut rows) = (false, false, Vec::new());
    for (group, list) in GROUPS {
        if plain {
            emit(&format!("\n\x1b[1m[{group}]\x1b[0m\n"));
        }
        for c in *list {
            let rc = (c.run)();
            failed |= rc == FAIL;
            warned |= rc == WARN;
            if plain {
                emit(&text_row(c, rc, lang, hints));
            } else if json && !quiet {
                rows.push(json_row(group, c, rc, lang));
            }
        }
    }
    let result = if failed {
        "FAIL"
    } else if warned {
        "WARN"
    } else {
        "OK"
    };
    if json {
        emit(&format!(
            "{{\n  \"host\": {},\n  \"result\": \"{result}\",\n  \"checks\": [{}\n  ]\n}}\n",
            json_str(&sys::out("hostname", &[])),
            rows.join(",")
        ));
    } else if plain {
        emit(&summary(result, lang));
    }
    exit(i32::from(failed));
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn language() {
        assert_eq!(pick_lang(None, " ru\n", "C"), RU);
        assert_eq!(pick_lang(Some("en".into()), "ru", "ru_RU"), EN);
        assert_eq!(pick_lang(None, "", "ru_RU.UTF-8"), RU);
        assert_eq!(pick_lang(None, "de", "ru_RU"), EN);
        assert_eq!(pick_lang(None, "", ""), EN);
    }

    #[test]
    fn catalog_is_complete() {
        let mut seen = std::collections::HashSet::new();
        for c in GROUPS.iter().flat_map(|(_, cs)| cs.iter()) {
            assert!(seen.insert(c.id), "duplicate {}", c.id);
            for s in c.desc.iter().chain(&c.hint) {
                assert!(!s.is_empty(), "{}", c.id);
            }
            for s in [c.desc[EN], c.hint[EN]] {
                assert!(
                    !s.chars().any(|ch| ('\u{400}'..='\u{4ff}').contains(&ch)),
                    "{s}"
                );
            }
        }
    }

    #[test]
    fn statuses() {
        assert_eq!(
            [0, 1, 2, 3, 127].map(status),
            ["OK", "FAIL", "SKIP", "WARN", "SKIP"]
        );
    }
}
