//! Nida installer TUI fallback (Cursive). Writes install-config.json and exits.
use cursive::traits::*;
use cursive::views::{
    Dialog, EditView, LinearLayout, ListView, SelectView, TextView,
};
use cursive::Cursive;
use serde_json::{json, Value};
use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::{Arc, Mutex, OnceLock};

#[derive(Default, Clone)]
struct Draft {
    lang: String,
    disk: String,
    mirror_disk: String,
    iface: String,
    net_mode: String,
    net_addr: String,
    net_gw: String,
    net_dns: String,
    hostname: String,
    admin_user: String,
    admin_pass: String,
    ssh: String,
    timezone: String,
    wg: String,
    wg_addr: String,
    wg_port: String,
    portal_skip: String,
    portal_url: String,
    pbx_name: String,
    pbx_pass: String,
}

fn installer_dir() -> PathBuf {
    std::env::var("INSTALLER_DIR")
        .map(PathBuf::from)
        .unwrap_or_else(|_| PathBuf::from("/opt/nida/installer"))
}

fn normalize_lang(raw: &str) -> String {
    if raw.trim().to_ascii_lowercase().starts_with("ru") {
        "ru".into()
    } else {
        "en".into()
    }
}

fn current_lang() -> String {
    if let Ok(v) = std::env::var("INSTALL_LANG") {
        return normalize_lang(&v);
    }
    if let Ok(v) = std::fs::read_to_string("/run/nida/lang") {
        return normalize_lang(&v);
    }
    "en".into()
}

fn run_dir() -> PathBuf {
    std::env::var("NIDA_RUN_DIR")
        .map(PathBuf::from)
        .unwrap_or_else(|_| PathBuf::from("/run/nida"))
}

fn persist_lang(lang: &str) {
    let lang = normalize_lang(lang);
    std::env::set_var("INSTALL_LANG", &lang);
    let dir = run_dir();
    let _ = std::fs::create_dir_all(&dir);
    let _ = std::fs::write(dir.join("lang"), format!("{lang}\n"));
}

fn catalogs() -> &'static (HashMap<String, String>, HashMap<String, String>) {
    static CATS: OnceLock<(HashMap<String, String>, HashMap<String, String>)> = OnceLock::new();
    CATS.get_or_init(|| {
        let load = |name: &str| -> HashMap<String, String> {
            let path = installer_dir().join("i18n").join(name);
            std::fs::read_to_string(path)
                .ok()
                .and_then(|s| serde_json::from_str(&s).ok())
                .unwrap_or_default()
        };
        (load("en.json"), load("ru.json"))
    })
}

fn t(key: &str) -> String {
    let (en, ru) = catalogs();
    let cat = if current_lang() == "ru" { ru } else { en };
    cat.get(key)
        .cloned()
        .or_else(|| en.get(key).cloned())
        .unwrap_or_else(|| key.to_string())
}

fn tf(key: &str, pairs: &[(&str, &str)]) -> String {
    let mut s = t(key);
    for (k, v) in pairs {
        s = s.replace(&format!("{{{k}}}"), v);
    }
    s
}

fn portal_hint() -> String {
    if Path::new("/opt/nida/nida-onboard").is_file() {
        t("portal.tui_client")
    } else {
        t("portal.tui")
    }
}

fn portal_url_default() -> String {
    let path = installer_dir().join("portal-url.default");
    std::fs::read_to_string(path)
        .ok()
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "https://portal.nida.ae/".into())
}

fn probe(kind: &str) -> Result<Value, String> {
    let probe = installer_dir().join("bin/nida-probe");
    let out = Command::new(&probe)
        .arg(kind)
        .output()
        .map_err(|e| format!("nida-probe {kind}: {e}"))?;
    if !out.status.success() {
        return Err(format!(
            "nida-probe {kind} failed: {}",
            String::from_utf8_lossy(&out.stderr)
        ));
    }
    serde_json::from_slice(&out.stdout).map_err(|e| format!("probe json: {e}"))
}

fn select_value(s: &mut Cursive, name: &str) -> String {
    s.call_on_name(name, |v: &mut SelectView<String>| v.selection())
        .flatten()
        .map(|x| (*x).clone())
        .unwrap_or_default()
}

fn select_or_first(sel: &mut SelectView<String>) {
    if !sel.is_empty() {
        let _ = sel.set_selection(0);
    }
}

fn config_path() -> PathBuf {
    run_dir().join("install-config.json")
}

fn parse_ipv4_cidr(raw: &str) -> Option<(std::net::Ipv4Addr, u32)> {
    let (ip_s, pfx_s) = raw.split_once('/')?;
    if pfx_s.contains('/') || pfx_s.is_empty() || !pfx_s.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    if pfx_s.len() > 1 && pfx_s.starts_with('0') {
        return None;
    }
    let ip: std::net::Ipv4Addr = ip_s.parse().ok()?;
    let pfx: u32 = pfx_s.parse().ok()?;
    if pfx > 32 {
        return None;
    }
    Some((ip, pfx))
}

fn validate_static_network(addr: &str, gw: &str, dns: &str) -> Result<(), String> {
    let (ip, pfx) = parse_ipv4_cidr(addr)
        .ok_or_else(|| tf("net.addr_cidr", &[("addr", addr)]))?;
    if gw.is_empty() {
        return Err(t("net.need_static"));
    }
    if pfx == 0 {
        return Err(tf("net.addr_cidr", &[("addr", addr)]));
    }
    let gw_ip: std::net::Ipv4Addr = gw
        .parse()
        .map_err(|_| tf("net.gw_bad", &[("gw", gw)]))?;
    let mask: u32 = 0xFFFF_FFFFu32 << (32 - pfx);
    if (u32::from(ip) & mask) != (u32::from(gw_ip) & mask) {
        return Err(tf("net.gw_subnet", &[("addr", addr), ("gw", gw)]));
    }
    for d in dns.split_whitespace() {
        if d.parse::<std::net::Ipv4Addr>().is_err() {
            return Err(tf("net.dns_bad", &[("dns", dns)]));
        }
    }
    Ok(())
}

fn confirm_net_details(d: &Draft) -> String {
    if d.net_mode == "dhcp" {
        t("cfm.net_dhcp")
    } else {
        tf(
            "cfm.net_static",
            &[("addr", &d.net_addr), ("gw", &d.net_gw), ("dns", &d.net_dns)],
        )
    }
}

fn keys_hint() -> cursive::views::NamedView<TextView> {
    TextView::new(t("tui.keys_hint")).with_name("keys_hint")
}

fn write_config(d: &Draft) {
    let cfg = json!({
        "lang": if d.lang.is_empty() { "en".into() } else { d.lang.clone() },
        "disk": d.disk,
        "mirror_disk": d.mirror_disk,
        "network": {
            "interface": d.iface,
            "mode": if d.net_mode.is_empty() { "dhcp" } else { &d.net_mode },
            "address": d.net_addr,
            "gateway": d.net_gw,
            "dns": if d.net_dns.is_empty() { "9.9.9.9" } else { &d.net_dns },
        },
        "hostname": if d.hostname.is_empty() { "nida-pbx" } else { &d.hostname },
        "admin": {
            "user": if d.admin_user.is_empty() { "nida" } else { &d.admin_user },
            "password": d.admin_pass,
        },
        "ssh_enabled": if d.ssh.is_empty() { "yes" } else { &d.ssh },
        "timezone": if d.timezone.is_empty() { "Asia/Dubai" } else { &d.timezone },
        "wireguard": {
            "enabled": if d.wg.is_empty() { "no" } else { &d.wg },
            "address": if d.wg_addr.is_empty() { "10.66.66.1/24" } else { &d.wg_addr },
            "listen_port": if d.wg_port.is_empty() { "51820" } else { &d.wg_port },
        },
        "portal": {
            "skip": if d.portal_skip.is_empty() { "yes" } else { &d.portal_skip },
            "url": if d.portal_url.is_empty() { portal_url_default() } else { d.portal_url.clone() },
        },
        "mikopbx": {
            "name": if d.pbx_name.is_empty() { "Nida-OS" } else { &d.pbx_name },
            "web_admin_login": "admin",
            "web_admin_password": d.pbx_pass,
        },
        "confirm": "yes",
        "kernel_args": "",
    });
    persist_lang(&d.lang);
    std::fs::create_dir_all("/run/nida").ok();
    std::fs::write(config_path(), format!("{cfg}\n")).expect("write config");
}

fn show_error(siv: &mut Cursive, msg: &str) {
    siv.add_layer(
        Dialog::text(msg.to_string())
            .title(t("err.generic"))
            .button(t("btn.ok"), |s| {
                s.pop_layer();
            }),
    );
}

fn lang_next(siv: &mut Cursive, draft: &Arc<Mutex<Draft>>, lang: &str) {
    let lang = normalize_lang(lang);
    persist_lang(&lang);
    draft.lock().unwrap().lang = lang;
    siv.pop_layer();
    screen_hardware(siv, draft.clone());
}

fn screen_lang(siv: &mut Cursive, draft: Arc<Mutex<Draft>>) {
    let mut sel = SelectView::<String>::new();
    sel.add_item("English", "en".into());
    sel.add_item("Русский", "ru".into());
    if current_lang() == "ru" {
        let _ = sel.set_selection(1);
    } else {
        let _ = sel.set_selection(0);
    }
    let d_enter = draft.clone();
    let d_btn = draft.clone();
    sel = sel.on_submit(move |s: &mut Cursive, item: &str| {
        lang_next(s, &d_enter, item);
    });
    siv.add_layer(
        Dialog::around(
            LinearLayout::vertical()
                .child(TextView::new(
                    "Choose the language for installation and setup.\nВыберите язык установки и настройки.",
                ))
                .child(sel.with_name("lang"))
                .child(keys_hint()),
        )
        .title("Language / Язык")
        .button(t("btn.next"), move |s| {
            let lang = select_value(s, "lang");
            let lang = if lang.is_empty() { "en".into() } else { lang };
            lang_next(s, &d_btn, &lang);
        })
        .button(t("btn.exit"), |s| s.quit()),
    );
}

fn screen_hardware(siv: &mut Cursive, draft: Arc<Mutex<Draft>>) {
    let hw = match probe("hardware") {
        Ok(v) => v,
        Err(e) => {
            show_error(siv, &e);
            siv.add_layer(
                Dialog::text(t("hw.probe_fail"))
                    .button(t("btn.exit"), |s| s.quit()),
            );
            return;
        }
    };
    let ifaces = hw["interfaces"]
        .as_array()
        .map(|a| {
            a.iter()
                .filter_map(|v| v.as_str())
                .collect::<Vec<_>>()
                .join(" ")
        })
        .unwrap_or_default();
    let tpm = if hw["tpm_usable"].as_bool().unwrap_or(false) {
        t("hw.tpm_ok")
    } else {
        tf(
            "hw.tpm_no",
            &[("reason", hw["tpm_reason"].as_str().unwrap_or(""))],
        )
    };
    let text = format!(
        "{}\n{}\n{}\n{}\n{}\n{}",
        tf(
            "hw.cpu",
            &[
                ("cpu", hw["cpu"].as_str().unwrap_or("")),
                ("cores", &hw["cores"].to_string()),
            ],
        ),
        tf("hw.ram", &[("ram", &hw["ram_mb"].to_string())]),
        tf("hw.ifaces", &[("ifaces", &ifaces)]),
        tf("hw.boot", &[("mode", hw["boot_mode"].as_str().unwrap_or(""))]),
        tpm,
        hw["warnings"].as_str().unwrap_or(""),
    );
    let d = draft.clone();
    siv.add_layer(
        Dialog::around(
                LinearLayout::vertical()
                    .child(TextView::new(text))
                    .child(keys_hint()),
            )
            .title(tf("screen_n", &[("n", "2"), ("title", &t("title.hardware"))]))
            .button(t("btn.next"), move |s| {
                let boot = match probe("hardware") {
                    Ok(v) => v["boot_mode"].as_str().unwrap_or("").to_string(),
                    Err(e) => {
                        show_error(s, &e);
                        return;
                    }
                };
                if boot != "UEFI" {
                    show_error(s, &t("hw.need_uefi"));
                    return;
                }
                s.pop_layer();
                screen_disk(s, d.clone());
            })
            .button(t("btn.back"), {
                let d = draft.clone();
                move |s| {
                    s.pop_layer();
                    screen_lang(s, d.clone());
                }
            })
            .button(t("btn.exit"), |s| s.quit()),
    );
}

fn screen_disk(siv: &mut Cursive, draft: Arc<Mutex<Draft>>) {
    let data = match probe("disks") {
        Ok(v) => v,
        Err(e) => {
            show_error(siv, &e);
            return;
        }
    };
    let disks = data["disks"].as_array().cloned().unwrap_or_default();
    let mut sel = SelectView::<String>::new().autojump();
    for d in &disks {
        let dev = d["dev"].as_str().unwrap_or("").to_string();
        if dev.is_empty() {
            continue;
        }
        let label = format!(
            "{}  {} GiB  {}  [{}]",
            dev,
            d["size_gib"],
            d["model"].as_str().unwrap_or(""),
            d["tran"].as_str().unwrap_or("")
        );
        sel.add_item(label, dev);
    }
    if sel.is_empty() {
        show_error(siv, &t("disk.no_disks"));
        return;
    }
    select_or_first(&mut sel);
    let draft2 = draft.clone();
    let draft_back = draft.clone();
    sel = sel.on_submit(move |s: &mut Cursive, _: &str| {
        disk_next(s, &draft2);
    });
    let draft_next = draft.clone();
    siv.add_layer(
        Dialog::around(
            LinearLayout::vertical()
                .child(sel.with_name("disk").fixed_height(10))
                .child(keys_hint()),
        )
        .title(tf("screen_n", &[("n", "3"), ("title", &t("title.disk"))]))
            .button(t("btn.next"), move |s| {
                disk_next(s, &draft_next);
            })
            .button(t("btn.back"), move |s| {
                s.pop_layer();
                screen_hardware(s, draft_back.clone());
            }),
    );
}

fn disk_next(siv: &mut Cursive, draft: &Arc<Mutex<Draft>>) {
    let disk = select_value(siv, "disk");
    if disk.is_empty() {
        show_error(siv, &t("disk.need"));
        return;
    }
    draft.lock().unwrap().disk = disk.clone();
    siv.pop_layer();
    screen_mirror(siv, draft.clone(), disk);
}

fn screen_mirror(siv: &mut Cursive, draft: Arc<Mutex<Draft>>, primary: String) {
    let data = match probe("disks") {
        Ok(v) => v,
        Err(e) => {
            show_error(siv, &e);
            return;
        }
    };
    let disks = data["disks"].as_array().cloned().unwrap_or_default();
    let others: Vec<_> = disks
        .iter()
        .filter(|d| d["dev"].as_str().unwrap_or("") != primary)
        .cloned()
        .collect();
    if others.is_empty() {
        draft.lock().unwrap().mirror_disk.clear();
        screen_network(siv, draft);
        return;
    }
    let mut mode = SelectView::<String>::new();
    mode.add_item(t("disk.single"), "single".into());
    mode.add_item(t("disk.raid"), "raid1".into());
    select_or_first(&mut mode);
    let draft2 = draft.clone();
    let draft_back = draft.clone();
    let primary2 = primary.clone();
    let d_enter = draft.clone();
    let p_enter = primary.clone();
    mode = mode.on_submit(move |s: &mut Cursive, _: &str| {
        mirror_mode_next(s, &d_enter, &p_enter);
    });
    siv.add_layer(
        Dialog::around(
            LinearLayout::vertical()
                .child(TextView::new(tf("disk.primary", &[("disk", &primary)])))
                .child(mode.with_name("mmode"))
                .child(keys_hint()),
        )
        .title(t("disk.mode_title"))
        .button(t("btn.next"), move |s| {
            mirror_mode_next(s, &draft2, &primary2);
        })
        .button(t("btn.back"), move |s| {
            s.pop_layer();
            screen_disk(s, draft_back.clone());
        }),
    );
}

fn mirror_mode_next(siv: &mut Cursive, draft: &Arc<Mutex<Draft>>, primary: &str) {
    let m = select_value(siv, "mmode");
    let m = if m.is_empty() { "single".into() } else { m };
    siv.pop_layer();
    if m == "raid1" {
        screen_mirror_pick(siv, draft.clone(), primary.to_string());
    } else {
        draft.lock().unwrap().mirror_disk.clear();
        screen_network(siv, draft.clone());
    }
}

fn screen_mirror_pick(siv: &mut Cursive, draft: Arc<Mutex<Draft>>, primary: String) {
    let data = match probe("disks") {
        Ok(v) => v,
        Err(e) => {
            show_error(siv, &e);
            return;
        }
    };
    let disks = data["disks"].as_array().cloned().unwrap_or_default();
    let mut sel = SelectView::<String>::new();
    for d in disks {
        let dev = d["dev"].as_str().unwrap_or("").to_string();
        if dev.is_empty() || dev == primary {
            continue;
        }
        sel.add_item(
            format!("{} ({} GiB)", dev, d["size_gib"]),
            dev,
        );
    }
    if sel.is_empty() {
        show_error(siv, &t("disk.no_mirror"));
        return;
    }
    select_or_first(&mut sel);
    let draft2 = draft.clone();
    let draft_back = draft.clone();
    let primary2 = primary.clone();
    let d_enter = draft.clone();
    sel = sel.on_submit(move |s: &mut Cursive, _: &str| {
        mirror_pick_next(s, &d_enter);
    });
    siv.add_layer(
        Dialog::around(
            LinearLayout::vertical()
                .child(sel.with_name("mdisk"))
                .child(keys_hint()),
        )
        .title(t("disk.mirror_title"))
            .button(t("btn.next"), move |s| {
                mirror_pick_next(s, &draft2);
            })
            .button(t("btn.back"), move |s| {
                s.pop_layer();
                screen_mirror(s, draft_back.clone(), primary2.clone());
            }),
    );
}

fn mirror_pick_next(siv: &mut Cursive, draft: &Arc<Mutex<Draft>>) {
    let disk = select_value(siv, "mdisk");
    if disk.is_empty() {
        show_error(siv, &t("disk.need_second"));
        return;
    }
    draft.lock().unwrap().mirror_disk = disk;
    siv.pop_layer();
    screen_network(siv, draft.clone());
}

fn screen_network(siv: &mut Cursive, draft: Arc<Mutex<Draft>>) {
    let data = match probe("ifaces") {
        Ok(v) => v,
        Err(e) => {
            show_error(siv, &e);
            return;
        }
    };
    let ifaces = data["interfaces"].as_array().cloned().unwrap_or_default();
    let mut isel = SelectView::<String>::new();
    for i in ifaces {
        let name = i["name"].as_str().unwrap_or("").to_string();
        if name.is_empty() {
            continue;
        }
        let mac = i["mac"].as_str().unwrap_or("");
        isel.add_item(format!("{name} ({mac})"), name);
    }
    if isel.is_empty() {
        show_error(siv, &t("net.no_ifaces"));
        return;
    }
    select_or_first(&mut isel);
    let mut mode = SelectView::<String>::new();
    mode.add_item(t("net.dhcp"), "dhcp".into());
    mode.add_item(t("net.static"), "static".into());
    select_or_first(&mut mode);
    isel = isel.on_submit(|s: &mut Cursive, _: &str| {
        let _ = s.focus_name("nmode");
    });
    mode = mode.on_submit(|s: &mut Cursive, _: &str| {
        let _ = s.focus_name("addr");
    });
    let addr_lbl = t("net.addr");
    let gw_lbl = t("net.gw");
    let dns_lbl = t("net.dns");
    let layout = LinearLayout::vertical()
        .child(TextView::new(t("net.iface")))
        .child(isel.with_name("iface").fixed_height(5))
        .child(TextView::new(t("net.mode")))
        .child(mode.with_name("nmode"))
        .child(TextView::new(t("net.static_hint")))
        .child(
            ListView::new()
                .child(&addr_lbl, EditView::new().with_name("addr").fixed_width(28))
                .child(&gw_lbl, EditView::new().with_name("gw").fixed_width(28))
                .child(
                    &dns_lbl,
                    EditView::new()
                        .content("9.9.9.9")
                        .with_name("dns")
                        .fixed_width(28),
                ),
        )
        .child(keys_hint());
    let draft2 = draft.clone();
    let draft_back = draft.clone();
    siv.add_layer(
        Dialog::around(layout)
            .title(tf("screen_n", &[("n", "4"), ("title", &t("title.network"))]))
            .button(t("btn.next"), move |s| {
                let iface = select_value(s, "iface");
                let nmode = select_value(s, "nmode");
                let nmode = if nmode.is_empty() {
                    "dhcp".into()
                } else {
                    nmode
                };
                let addr = s
                    .call_on_name("addr", |v: &mut EditView| v.get_content())
                    .map(|c| (*c).clone())
                    .unwrap_or_default();
                let gw = s
                    .call_on_name("gw", |v: &mut EditView| v.get_content())
                    .map(|c| (*c).clone())
                    .unwrap_or_default();
                let dns = s
                    .call_on_name("dns", |v: &mut EditView| v.get_content())
                    .map(|c| (*c).clone())
                    .unwrap_or_else(|| "9.9.9.9".into());
                if iface.is_empty() {
                    show_error(s, &t("net.need_iface"));
                    return;
                }
                if nmode == "static" && (addr.is_empty() || gw.is_empty()) {
                    show_error(s, &t("net.need_static"));
                    return;
                }
                if nmode != "dhcp" {
                    if let Err(e) = validate_static_network(&addr, &gw, &dns) {
                        show_error(s, &e);
                        return;
                    }
                }
                {
                    let mut d = draft2.lock().unwrap();
                    d.iface = iface;
                    d.net_mode = nmode;
                    d.net_addr = addr;
                    d.net_gw = gw;
                    d.net_dns = dns;
                }
                s.pop_layer();
                screen_system(s, draft2.clone());
            })
            .button(t("btn.back"), move |s| {
                s.pop_layer();
                screen_disk(s, draft_back.clone());
            }),
    );
}

fn system_next(siv: &mut Cursive, draft: &Arc<Mutex<Draft>>) {
    let hostname = get_edit(siv, "hostname");
    let user = get_edit(siv, "user");
    let pass = get_edit(siv, "pass");
    let tz = get_edit(siv, "tz");
    let pbx = get_edit(siv, "pbx");
    let pbxpass = get_edit(siv, "pbxpass");
    let ssh = {
        let v = select_value(siv, "ssh");
        if v.is_empty() { "yes".into() } else { v }
    };
    if pass.len() < 8 {
        show_error(siv, &t("sys.pass_short"));
        return;
    }
    let tz_path = PathBuf::from("/usr/share/zoneinfo").join(&tz);
    if !tz_path.is_file() {
        show_error(siv, &tf("sys.tz_unknown", &[("tz", &tz)]));
        return;
    }
    {
        let mut d = draft.lock().unwrap();
        d.hostname = hostname;
        d.admin_user = user;
        d.admin_pass = pass;
        d.timezone = tz;
        d.ssh = ssh;
        d.pbx_name = pbx;
        d.pbx_pass = pbxpass;
    }
    siv.pop_layer();
    screen_wireguard(siv, draft.clone());
}

fn screen_system(siv: &mut Cursive, draft: Arc<Mutex<Draft>>) {
    let admin_lbl = t("sys.admin");
    let pass_lbl = t("sys.pass");
    let tz_lbl = t("sys.tz");
    let pbx_lbl = t("sys.pbx");
    let pbxpass_lbl = t("sys.pbx_pass");
    let layout = ListView::new()
        .child(
            "Hostname:",
            EditView::new()
                .content("nida-pbx")
                .with_name("hostname")
                .fixed_width(24),
        )
        .child(
            &admin_lbl,
            EditView::new()
                .content("nida")
                .with_name("user")
                .fixed_width(24),
        )
        .child(
            &pass_lbl,
            EditView::new().secret().with_name("pass").fixed_width(24),
        )
        .child(
            &tz_lbl,
            EditView::new()
                .content("Asia/Dubai")
                .with_name("tz")
                .fixed_width(24),
        )
        .child(
            &pbx_lbl,
            EditView::new()
                .content("Nida-OS")
                .with_name("pbx")
                .fixed_width(24),
        )
        .child(
            &pbxpass_lbl,
            EditView::new().secret().with_name("pbxpass").fixed_width(24),
        );
    let mut ssh = SelectView::<String>::new();
    ssh.add_item(t("sys.ssh_on"), "yes".into());
    ssh.add_item(t("sys.ssh_off"), "no".into());
    select_or_first(&mut ssh);
    let d_enter = draft.clone();
    ssh = ssh.on_submit(move |s: &mut Cursive, _: &str| {
        system_next(s, &d_enter);
    });
    let outer = LinearLayout::vertical()
        .child(layout)
        .child(TextView::new(format!("{}:", t("sys.ssh"))).with_name("ssh_label"))
        .child(ssh.with_name("ssh"))
        .child(keys_hint());
    let draft2 = draft.clone();
    let draft_back = draft.clone();
    siv.add_layer(
        Dialog::around(outer.scrollable())
            .title(tf("screen_n", &[("n", "5"), ("title", &t("title.system"))]))
            .button(t("btn.next"), move |s| {
                system_next(s, &draft2);
            })
            .button(t("btn.back"), move |s| {
                s.pop_layer();
                screen_network(s, draft_back.clone());
            }),
    );
}

fn screen_wireguard(siv: &mut Cursive, draft: Arc<Mutex<Draft>>) {
    let mut wg = SelectView::<String>::new();
    wg.add_item(t("wg.off"), "no".into());
    wg.add_item(t("wg.on"), "yes".into());
    select_or_first(&mut wg);
    wg = wg.on_submit(|s: &mut Cursive, _: &str| {
        let _ = s.focus_name("wgaddr");
    });
    let wgaddr_lbl = t("wg.addr");
    let wgport_lbl = t("wg.port");
    let layout = ListView::new()
        .child(
            &wgaddr_lbl,
            EditView::new()
                .content("10.66.66.1/24")
                .with_name("wgaddr")
                .fixed_width(24),
        )
        .child(
            &wgport_lbl,
            EditView::new()
                .content("51820")
                .with_name("wgport")
                .fixed_width(24),
        );
    let outer = LinearLayout::vertical()
        .child(TextView::new(t("wg.after")))
        .child(wg.with_name("wg"))
        .child(layout)
        .child(keys_hint());
    let draft2 = draft.clone();
    let draft_back = draft.clone();
    siv.add_layer(
        Dialog::around(outer)
            .title(tf("screen_n", &[("n", "6"), ("title", &t("title.wireguard"))]))
            .button(t("btn.next"), move |s| {
                let wgv = {
                    let v = select_value(s, "wg");
                    if v.is_empty() {
                        "no".into()
                    } else {
                        v
                    }
                };
                let wgaddr = get_edit(s, "wgaddr");
                let wgport = get_edit(s, "wgport");
                if wgv == "yes" && !wgport.chars().all(|c| c.is_ascii_digit()) {
                    show_error(s, &t("wg.port_bad"));
                    return;
                }
                {
                    let mut d = draft2.lock().unwrap();
                    d.wg = wgv;
                    d.wg_addr = if wgaddr.is_empty() {
                        "10.66.66.1/24".into()
                    } else {
                        wgaddr
                    };
                    d.wg_port = if wgport.is_empty() {
                        "51820".into()
                    } else {
                        wgport
                    };
                }
                s.pop_layer();
                screen_portal(s, draft2.clone());
            })
            .button(t("btn.back"), move |s| {
                s.pop_layer();
                screen_system(s, draft_back.clone());
            }),
    );
}

fn screen_portal(siv: &mut Cursive, draft: Arc<Mutex<Draft>>) {
    let mut skip = SelectView::<String>::new();
    skip.add_item(t("portal.skip"), "yes".into());
    skip.add_item(t("portal.later"), "no".into());
    select_or_first(&mut skip);
    skip = skip.on_submit(|s: &mut Cursive, _: &str| {
        let _ = s.focus_name("portalurl");
    });
    let portal_lbl = t("portal.url");
    let layout = ListView::new().child(
        &portal_lbl,
        EditView::new()
            .content(portal_url_default())
            .with_name("portalurl")
            .fixed_width(40),
    );
    let outer = LinearLayout::vertical()
        .child(TextView::new(
            portal_hint(),
        ))
        .child(skip.with_name("portal_skip"))
        .child(layout)
        .child(keys_hint());
    let draft2 = draft.clone();
    let draft_back = draft.clone();
    siv.add_layer(
        Dialog::around(outer)
            .title(tf("screen_n", &[("n", "7"), ("title", &t("title.portal"))]))
            .button(t("btn.next"), move |s| {
                let skipv = {
                    let v = select_value(s, "portal_skip");
                    if v.is_empty() { "yes".into() } else { v }
                };
                let url = get_edit(s, "portalurl");
                {
                    let mut d = draft2.lock().unwrap();
                    d.portal_skip = skipv.clone();
                    d.portal_url = if url.trim().is_empty() {
                        portal_url_default()
                    } else {
                        url
                    };
                }
                s.pop_layer();
                screen_confirm(s, draft2.clone());
            })
            .button(t("btn.back"), move |s| {
                s.pop_layer();
                screen_wireguard(s, draft_back.clone());
            }),
    );
}

fn get_edit(s: &mut Cursive, name: &str) -> String {
    s.call_on_name(name, |v: &mut EditView| v.get_content())
        .map(|c| (*c).clone())
        .unwrap_or_default()
}

fn screen_confirm(siv: &mut Cursive, draft: Arc<Mutex<Draft>>) {
    let d = draft.lock().unwrap().clone();
    let mirror = if d.mirror_disk.is_empty() {
        String::new()
    } else {
        format!("{}\n", tf("cfm.mirror", &[("a", &d.disk), ("b", &d.mirror_disk)]))
    };
    let wg_line = if d.wg == "yes" {
        tf("cfm.wg_on", &[("addr", &d.wg_addr), ("port", &d.wg_port)])
    } else {
        t("cfm.wg_off")
    };
    let portal_line = if d.portal_skip == "no" {
        if d.portal_url.is_empty() {
            t("cfm.portal_later")
        } else {
            format!("{} ({})", t("cfm.portal_later"), d.portal_url)
        }
    } else {
        t("cfm.portal_skip")
    };
    let lang_label = if current_lang() == "ru" {
        t("lang.ru")
    } else {
        t("lang.en")
    };
    let hw = probe("hardware").unwrap_or(json!({}));
    let tpm_status = if hw["tpm_usable"].as_bool().unwrap_or(false) {
        t("cfm.tpm_ok")
    } else if hw["tpm_present"].as_bool().unwrap_or(false) {
        tf(
            "cfm.tpm_no",
            &[("reason", hw["tpm_reason"].as_str().unwrap_or(""))],
        )
    } else {
        t("cfm.tpm_none")
    };
    let tpm_line = tf("cfm.tpm", &[("tpm", &tpm_status)]);
    let text = format!(
        "{}\n{}\n{}\n{}{}\n{}\n{}\n{}\n{}\n{}\n{}\n{}\n{}\n\n{}",
        tf("cfm.lang", &[("lang", &lang_label)]),
        tpm_line,
        tf("cfm.disk", &[("disk", &d.disk)]),
        mirror,
        tf("cfm.net", &[("mode", &d.net_mode), ("iface", &d.iface)]),
        confirm_net_details(&d),
        tf("cfm.hostname", &[("hostname", &d.hostname)]),
        tf("cfm.tz", &[("tz", &d.timezone)]),
        tf("cfm.admin", &[("user", &d.admin_user)]),
        tf("cfm.ssh", &[("ssh", &d.ssh)]),
        tf("cfm.pbx", &[("name", &d.pbx_name)]),
        tf("cfm.wg", &[("wg", &wg_line)]),
        tf("cfm.portal", &[("portal", &portal_line)]),
        t("cfm.wipe"),
    );
    let draft2 = draft.clone();
    let draft_back = draft.clone();
    let content = LinearLayout::vertical()
        .child(TextView::new(text).scrollable())
        .child(keys_hint());
    siv.add_layer(
        Dialog::around(content)
            .title(tf("screen_n", &[("n", "8"), ("title", &t("title.confirm"))]))
            .button(t("btn.install"), move |s| {
                write_config(&draft2.lock().unwrap());
                s.quit();
            })
            .button(t("btn.back"), move |s| {
                s.pop_layer();
                screen_portal(s, draft_back.clone());
            }),
    );
}

fn main() {
    persist_lang(&current_lang());
    let draft = Arc::new(Mutex::new(Draft {
        lang: current_lang(),
        net_mode: "dhcp".into(),
        net_dns: "9.9.9.9".into(),
        hostname: "nida-pbx".into(),
        admin_user: "nida".into(),
        ssh: "yes".into(),
        timezone: "Asia/Dubai".into(),
        wg: "no".into(),
        wg_addr: "10.66.66.1/24".into(),
        wg_port: "51820".into(),
        portal_skip: "yes".into(),
        portal_url: portal_url_default(),
        pbx_name: "Nida-OS".into(),
        ..Draft::default()
    }));
    let mut siv = cursive::default();
    siv.set_window_title(t("tui.window"));
    screen_lang(&mut siv, draft);
    siv.run();
    if !config_path().is_file() {
        std::process::exit(1);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use cursive::event::{Event, Key};
    use std::sync::OnceLock;

    fn test_installer_dir() -> &'static Path {
        static DIR: OnceLock<PathBuf> = OnceLock::new();
        DIR.get_or_init(|| {
            let base = std::env::temp_dir().join(format!("nida-tui-tests-{}", std::process::id()));
            let inst = base.join("installer");
            let bin = inst.join("bin");
            std::fs::create_dir_all(&bin).unwrap();
            let probe = bin.join("nida-probe");
            std::fs::write(
                &probe,
                "#!/bin/sh\ncase \"$1\" in\nhardware) echo '{\"cpu\":\"t\",\"cores\":2,\"ram_mb\":2048,\"boot_mode\":\"UEFI\",\"interfaces\":[\"eth0\"],\"warnings\":\"\",\"tpm_usable\":false,\"tpm_present\":false,\"tpm_reason\":\"none\"}' ;;\ndisks) echo '{\"disks\":[{\"dev\":\"/dev/sda\",\"size_gib\":50,\"model\":\"m\",\"tran\":\"sata\"}]}' ;;\nifaces) echo '{\"interfaces\":[{\"name\":\"eth0\",\"mac\":\"00:11:22:33:44:55\"}]}' ;;\nesac\n",
            )
            .unwrap();
            #[cfg(unix)]
            {
                use std::os::unix::fs::PermissionsExt;
                std::fs::set_permissions(&probe, std::fs::Permissions::from_mode(0o755)).unwrap();
            }
            let repo_installer = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
                .parent()
                .unwrap()
                .to_path_buf();
            std::fs::create_dir_all(inst.join("i18n")).ok();
            for name in ["en.json", "ru.json"] {
                let _ = std::fs::copy(repo_installer.join("i18n").join(name), inst.join("i18n").join(name));
            }
            std::fs::write(inst.join("portal-url.default"), "https://portal.nida.ae/\n").ok();
            std::env::set_var("INSTALLER_DIR", &inst);
            std::env::set_var("NIDA_RUN_DIR", base.join("run"));
            std::env::set_var("INSTALL_LANG", "en");
            let _ = std::fs::create_dir_all(base.join("run"));
            inst
        })
    }

    #[test]
    fn static_network_requires_cidr_prefix() {
        test_installer_dir();
        assert!(validate_static_network("10.77.0.13", "10.77.0.1", "9.9.9.9").is_err());
        assert!(validate_static_network("10.77.0.13/33", "10.77.0.1", "9.9.9.9").is_err());
        assert!(validate_static_network("10.77.0.13/24", "10.77.0.1", "9.9.9.9").is_ok());
        assert!(validate_static_network("10.77.0.13/16", "10.77.0.1", "9.9.9.9 1.1.1.1").is_ok());
        assert!(validate_static_network("10.77.0.13/0", "10.77.0.1", "9.9.9.9").is_err());
        assert!(validate_static_network("10.77.0.13/24", "192.168.1.1", "9.9.9.9").is_err());
        assert!(validate_static_network("10.77.0.13/24", "10.77.0", "9.9.9.9").is_err());
        assert!(validate_static_network("10.77.0.13/24", "10.77.0.1", "bad-dns").is_err());
        assert!(validate_static_network("10.0.0.1/0", "", "").is_err());
        assert!(validate_static_network("10.0.0.10/24", "", "9.9.9.9").is_err());
    }

    #[test]
    fn confirm_network_details_show_all_static_fields_and_dhcp() {
        test_installer_dir();
        let d = Draft {
            net_mode: "static".into(),
            net_addr: "10.77.0.13/16".into(),
            net_gw: "10.77.0.1".into(),
            net_dns: "9.9.9.9".into(),
            ..Draft::default()
        };
        let s = confirm_net_details(&d);
        assert!(s.contains("10.77.0.13/16"), "{s}");
        assert!(s.contains("10.77.0.1"), "{s}");
        assert!(s.contains("9.9.9.9"), "{s}");
        let dhcp = confirm_net_details(&Draft {
            net_mode: "dhcp".into(),
            ..Draft::default()
        });
        assert!(dhcp.contains("DHCP"), "{dhcp}");
    }

    #[test]
    fn system_screen_labels_ssh_selector_and_shows_key_hint() {
        test_installer_dir();
        let mut siv = cursive::dummy();
        let draft = Arc::new(Mutex::new(Draft::default()));
        screen_system(&mut siv, draft);
        let ssh_lbl = siv
            .call_on_name("ssh_label", |v: &mut TextView| v.get_content().source().to_string())
            .unwrap();
        assert_eq!(ssh_lbl, "SSH:");
        assert!(siv.find_name::<SelectView<String>>("ssh").is_some());
        let hint = siv
            .call_on_name("keys_hint", |v: &mut TextView| v.get_content().source().to_string())
            .unwrap();
        assert_eq!(hint, t("tui.keys_hint"));
    }

    #[test]
    fn enter_on_language_list_advances_to_hardware() {
        test_installer_dir();
        let mut siv = cursive::dummy();
        let draft = Arc::new(Mutex::new(Draft::default()));
        screen_lang(&mut siv, draft.clone());
        let mut runner = siv.runner();
        runner.refresh();
        runner.on_event(Event::Key(Key::Enter));
        runner.step();
        assert!(runner.find_name::<SelectView<String>>("lang").is_none());
        assert_eq!(draft.lock().unwrap().lang, "en");
    }

    #[test]
    fn enter_on_disk_list_advances_to_network() {
        test_installer_dir();
        let mut siv = cursive::dummy();
        let draft = Arc::new(Mutex::new(Draft::default()));
        screen_disk(&mut siv, draft.clone());
        assert!(siv.find_name::<SelectView<String>>("disk").is_some());
        let mut runner = siv.runner();
        runner.refresh();
        runner.on_event(Event::Key(Key::Enter));
        runner.step();
        assert!(runner.find_name::<SelectView<String>>("disk").is_none());
        assert_eq!(draft.lock().unwrap().disk, "/dev/sda");
        drop(runner);
        assert!(siv.find_name::<SelectView<String>>("iface").is_some());
    }
}
