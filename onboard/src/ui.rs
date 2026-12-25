//! Enrol screen HTML for the Nida OS HTML+netsurf path: dark Nida tokens
//! (bg #0a0a0a, card #141414, text #F6F7FA, muted #9AA0A8, accent #6D9B0A,
//! accent-2 #BAD52A, border #2a2a2a), Inter body / Bebas Neue labels.
//! The box name is read-only (portal binding); the MAC picker lists local
//! NICs with the claimed one pre-selected.
//! Language: NIDA_ONBOARD_LANG=ru, else /etc/nida/lang, else LANG starting
//! with ru. Missing file and unset env → English. Brand names stay Nida OS
//! / Nida Edge.

use crate::mac::NicInfo;

fn esc(s: &str) -> String {
    s.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;")
        .replace('"', "&quot;")
}

pub fn lang_ru() -> bool {
    if let Ok(raw) = std::env::var("NIDA_ONBOARD_LANG") {
        if !raw.trim().is_empty() {
            return raw.to_ascii_lowercase().starts_with("ru");
        }
    }
    if let Ok(raw) = std::fs::read_to_string("/etc/nida/lang") {
        return raw.trim().to_ascii_lowercase().starts_with("ru");
    }
    std::env::var("LANG")
        .unwrap_or_default()
        .to_ascii_lowercase()
        .starts_with("ru")
}

struct Copy {
    html_lang: &'static str,
    title: &'static str,
    intro: &'static str,
    box_lbl: &'static str,
    code_lbl: &'static str,
    mac_lbl: &'static str,
    down: &'static str,
    hint: &'static str,
    submit: &'static str,
}

fn copy() -> Copy {
    if lang_ru() {
        Copy {
            html_lang: "ru",
            title: "Nida Edge: подключение",
            intro: "Подключите этот Nida Edge к Nida Portal. Введите код из портала; имя оборудования задаёт портал, здесь его менять нельзя.",
            box_lbl: "Имя оборудования (задаёт портал)",
            code_lbl: "Код подключения",
            mac_lbl: "Сетевая карта (MAC)",
            down: " (выкл.)",
            hint: "Выбрана карта маршрута по умолчанию. Если портал ждёт MAC другой карты, выберите её.",
            submit: "Подключить Nida Edge",
        }
    } else {
        Copy {
            html_lang: "en",
            title: "Nida Edge — enrol",
            intro: "Enrol this Nida Edge in Nida Portal. Enter the code shown in the portal; the box name is set by the portal and cannot be changed here.",
            box_lbl: "Box name (set by portal)",
            code_lbl: "Enrol code",
            mac_lbl: "Network interface (MAC)",
            down: " (down)",
            hint: "The pre-selected interface owns the default route. Pick another NIC if the portal expects its MAC.",
            submit: "Enrol Nida Edge",
        }
    }
}

pub fn render_enrol_html(box_name: &str, nics: &[NicInfo], selected_mac: &str) -> String {
    let c = copy();
    let mut options = String::new();
    for nic in nics {
        if nic.loopback {
            continue;
        }
        let sel = if nic.mac == selected_mac { " selected" } else { "" };
        options.push_str(&format!(
            "<option value=\"{}\"{}>{} — {}{}</option>\n",
            esc(&nic.name), sel, esc(&nic.name), esc(&nic.mac),
            if nic.up { "" } else { c.down }));
    }
    format!(r##"<!DOCTYPE html>
<html lang="{lang}"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{title}</title>
<style>
:root{{--bg:#0a0a0a;--card:#141414;--text:#F6F7FA;--muted:#9AA0A8;--accent:#6D9B0A;--accent-2:#BAD52A;--border:#2a2a2a}}
*{{box-sizing:border-box}}
body{{margin:0;background:var(--bg);color:var(--text);font:400 16px/1.45 Inter,system-ui,sans-serif}}
.card{{background:var(--card);border:1px solid var(--border);max-width:480px;margin:32px auto;padding:24px}}
.wordmark{{font:400 28px "Bebas Neue",Inter,sans-serif;letter-spacing:.04em}}
.wordmark .g{{color:var(--accent-2)}}
label.lbl{{display:block;font:400 15px "Bebas Neue",Inter,sans-serif;letter-spacing:.03em;color:var(--accent-2);margin:18px 0 6px}}
input,select{{width:100%;padding:12px;background:var(--card);color:var(--text);border:1px solid var(--border);font:400 16px Inter,sans-serif}}
input[readonly]{{color:var(--muted)}}
.hint{{color:var(--muted);font-size:13px;margin-top:6px}}
button{{width:100%;margin-top:24px;padding:14px;background:var(--accent);color:#0a0a0a;border:0;font:600 16px Inter,sans-serif}}
</style></head><body>
<main class="card">
<div class="wordmark">NIDA <span class="g">EDGE</span></div>
<p class="hint">{intro}</p>
<form method="post" action="/enrol">
<label class="lbl" for="box">{box_lbl}</label>
<input id="box" name="box" value="{box}" readonly>
<label class="lbl" for="code">{code_lbl}</label>
<input id="code" name="code" autocomplete="off" placeholder="XXXX-XXXX-XXXX">
<label class="lbl" for="mac">{mac_lbl}</label>
<select id="mac" name="mac_iface">
{options}</select>
<p class="hint">{hint}</p>
<button type="submit">{submit}</button>
</form>
</main></body></html>
"##, lang = c.html_lang, title = c.title, intro = c.intro, box_lbl = c.box_lbl,
       box = esc(box_name), code_lbl = c.code_lbl, mac_lbl = c.mac_lbl,
       options = options, hint = c.hint, submit = c.submit)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::mac::NicInfo;

    fn nic(name: &str, mac: &str, up: bool) -> NicInfo {
        NicInfo { name: name.into(), mac: mac.into(), up, loopback: name == "lo" }
    }

    #[test]
    fn screen_uses_nida_tokens_readonly_name_and_default_mac() {
        let nics = vec![
            nic("lo", "00:00:00:00:00:00", true),
            nic("eth0", "aa:bb:cc:dd:ee:01", true),
            nic("wlan0", "aa:bb:cc:dd:ee:03", true),
        ];
        let html = render_enrol_html("acme01", &nics, "aa:bb:cc:dd:ee:01");
        for token in ["#0a0a0a", "#141414", "#F6F7FA", "#9AA0A8", "#6D9B0A", "#BAD52A", "#2a2a2a",
                      "Inter", "Bebas Neue", "Nida Portal", "Nida Edge"] {
            assert!(html.contains(token), "missing {token}");
        }
        assert!(html.contains("value=\"acme01\" readonly")); // name not editable (5.2.2)
        assert!(html.contains("value=\"eth0\" selected")); // default-route NIC pre-selected
        assert!(!html.contains("value=\"lo\"")); // loopback never offered
    }

    #[test]
    fn screen_escapes_box_name() {
        let html = render_enrol_html("\"><script>alert(1)</script>", &[], "");
        assert!(!html.contains("<script>alert"));
    }

    #[test]
    fn screen_russian_when_lang_ru() {
        std::env::set_var("NIDA_ONBOARD_LANG", "ru");
        let html = render_enrol_html("acme01", &[], "");
        std::env::remove_var("NIDA_ONBOARD_LANG");
        assert!(html.contains("lang=\"ru\""));
        assert!(html.contains("Код подключения"));
        assert!(html.contains("Nida Edge"));
        assert!(html.contains("Подключите этот Nida Edge к Nida Portal"));
        assert!(html.contains("Введите код из портала"));
        assert!(html.contains("имя оборудования задаёт портал, здесь его менять нельзя"));
    }

    #[test]
    fn screen_english_enrols_in_nida_portal() {
        std::env::set_var("NIDA_ONBOARD_LANG", "en");
        let html = render_enrol_html("acme01", &[], "");
        std::env::remove_var("NIDA_ONBOARD_LANG");
        assert!(html.contains("lang=\"en\""));
        assert!(html.contains("Enrol this Nida Edge in Nida Portal"));
        assert!(html.contains("Enter the code shown in the portal"));
        assert!(html.contains("the box name is set by the portal and cannot be changed here"));
        assert!(html.contains("Nida Edge"));
    }
}
