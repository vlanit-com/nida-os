//! HTML экранов мастера (NetSurf-fb, без JS).

use crate::app::{or, read_text, text, text_or, truthy, App, Res, DNS, WG_ADDR, WG_PORT};
use serde_json::Value;
use std::fs;
use std::os::unix::fs::PermissionsExt;
use std::path::Path;

const COLORS: [(&str, &str); 12] = [
    ("bg", "bg"),
    ("card", "card"),
    ("text", "text"),
    ("muted", "muted"),
    ("accent", "accent"),
    ("border", "border"),
    ("input_bg", "input-bg"),
    ("input_border", "input-border"),
    ("button_text", "button-text"),
    ("error_bg", "error-bg"),
    ("error_border", "error-border"),
    ("error_text", "error-text"),
];

const FALLBACK: &str = r#"<!DOCTYPE html><html lang="$html_lang"><head><meta charset="utf-8">$refresh_meta
<title>$title_esc</title><link rel="stylesheet" href="/static/style.css"></head>
<body><div class="wrap">$logo_html<h1>$title_esc</h1>$body</div></body></html>"#;

fn esc(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for c in s.chars() {
        match c {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            '"' => out.push_str("&quot;"),
            '\'' => out.push_str("&#x27;"),
            c => out.push(c),
        }
    }
    out
}

/// `$name`, `${name}` и `$$`, как `string.Template.safe_substitute`.
fn substitute(tpl: &str, vars: &[(&str, &str)]) -> String {
    let mut out = String::new();
    let mut rest = tpl;
    while let Some(i) = rest.find('$') {
        out.push_str(&rest[..i]);
        let tail = &rest[i + 1..];
        rest = tail;
        if let Some(after) = tail.strip_prefix('$') {
            out.push('$');
            rest = after;
            continue;
        }
        let braced = tail.starts_with('{');
        let inner = if braced { &tail[1..] } else { tail };
        let n = inner
            .bytes()
            .enumerate()
            .take_while(|(j, b)| {
                *b == b'_' || b.is_ascii_alphabetic() || (*j > 0 && b.is_ascii_digit())
            })
            .count();
        let name = &inner[..n];
        let after = if braced {
            inner[n..].strip_prefix('}')
        } else {
            Some(&inner[n..])
        };
        match (vars.iter().find(|v| v.0 == name), after) {
            (Some(v), Some(after)) if n > 0 => {
                out.push_str(v.1);
                rest = after;
            }
            _ => out.push('$'),
        }
    }
    out.push_str(rest);
    out
}

fn row(label: &str, control: &str) -> String {
    format!(
        r#"<tr><td class="lbl">{}</td><td class="ctl">{control}</td></tr>"#,
        esc(label)
    )
}

fn hidden(id: &str) -> String {
    format!(r#"<input type="hidden" name="screen" value="{}">"#, esc(id))
}

fn input(name: &str, value: &str) -> String {
    format!(
        r#"<input type="text" name="{name}" value="{}">"#,
        esc(value)
    )
}

fn sel(on: bool) -> &'static str {
    if on {
        " selected"
    } else {
        ""
    }
}

fn list(v: &Value) -> &[Value] {
    v.as_array().map_or(&[], Vec::as_slice)
}

fn field(v: &Value, key: &str) -> Res<String> {
    v.get(key)
        .map(text)
        .ok_or_else(|| format!("nida-probe: no `{key}` in output"))
}

fn optional(v: &Value, key: &str) -> String {
    match v.get(key) {
        None | Some(Value::Null) => String::new(),
        Some(x) => text(x),
    }
}

fn percent(v: &Value) -> Option<i64> {
    if !truthy(v) {
        return Some(0);
    }
    match v {
        Value::Number(n) => n.as_i64().or_else(|| n.as_f64().map(|f| f as i64)),
        Value::String(s) => s.trim().parse().ok(),
        Value::Bool(_) => Some(1),
        _ => None,
    }
}

impl App {
    fn e(&self, key: &str) -> String {
        esc(&self.t(key))
    }

    fn ef(&self, key: &str, args: &[(&str, &str)]) -> String {
        esc(&self.tf(key, args))
    }

    fn title(&self, id: &str) -> String {
        if id == "lang" {
            return "Language / Язык".into();
        }
        let ids = self.collect();
        let n = match ids.iter().position(|s| *s == id) {
            Some(i) => i + 1,
            None => match self.meta(id) {
                Some(m) => ids.len() + if m.phase == "finish" { 2 } else { 1 },
                None => return id.into(),
            },
        };
        let title = self.t(&format!("title.{id}"));
        self.tf("screen_n", &[("n", &n.to_string()), ("title", &title)])
    }

    fn brand_css(&self) -> String {
        let mut css = String::from(":root {\n");
        for (key, var) in COLORS {
            let c = &self.brand["colors"][key];
            if truthy(c) {
                css += &format!("  --nida-{var}: {};\n", text(c));
            }
        }
        css += "}\n";
        css + &read_text(&self.brand_dir.join("theme.css")).unwrap_or_default()
    }

    fn logo(&self) -> String {
        let logo = text_or(&self.brand["logo"], "logo.png");
        if self.brand_dir.join(&logo).is_file() {
            let alt = match self.brand.get("product_name") {
                Some(_) => optional(&self.brand, "product_name"),
                None => "Nida".into(),
            };
            return format!(
                r#"<img class="brand" src="/branding/{}" alt="{}">"#,
                esc(&logo),
                esc(&alt)
            );
        }
        ["logo.png", "logo.svg"]
            .iter()
            .find(|n| self.static_dir.join(n).exists())
            .map(|n| format!(r#"<img class="brand" src="/static/{n}" alt="Nida">"#))
            .unwrap_or_default()
    }

    fn page(&self, id: &str, body: &str, refresh: bool) -> String {
        let meta = if refresh {
            r#"<meta http-equiv="refresh" content="2">"#
        } else {
            ""
        };
        let tpl = read_text(&self.dir.join("gui/templates/layout.html"))
            .unwrap_or_else(|_| FALLBACK.into());
        substitute(
            &tpl,
            &[
                ("refresh_meta", meta),
                ("title_esc", &esc(&self.title(id))),
                ("brand_css", &self.brand_css()),
                ("logo_html", &self.logo()),
                ("body", body),
                ("html_lang", &self.e("html_lang")),
            ],
        )
    }

    fn err_box(&self) -> String {
        match self.get("error") {
            "" => String::new(),
            e => format!(r#"<div class="err">{}</div>"#, esc(e)),
        }
    }

    fn back(&self) -> String {
        format!(
            r#"<button class="secondary" type="submit" name="action" value="back">{}</button>"#,
            self.e("btn.back")
        )
    }

    fn nav(&self, back: bool) -> String {
        let back = if back {
            self.back() + "\n"
        } else {
            String::new()
        };
        format!(
            "<div class=\"actions\">\n{back}<button type=\"submit\" name=\"action\" value=\"next\">{}</button>\n</div>",
            self.e("btn.next")
        )
    }

    fn select(&self, name: &str, a: (&str, &str), b: (&str, &str), second: bool) -> String {
        format!(
            "<select name=\"{name}\">\n<option value=\"{}\"{}>{}</option>\n<option value=\"{}\"{}>{}</option>\n</select>",
            a.0,
            sel(!second),
            self.e(a.1),
            b.0,
            sel(second),
            self.e(b.1)
        )
    }

    /// Форма с полями в карточке и подсказкой.
    fn card_form(&self, id: &str, rows: &[String], hint: &str) -> String {
        let body = format!(
            r#"{}
<form method="post" action="/">
{}
<div class="card">
<table class="form">
{}
</table>
<p class="muted">{}</p>
</div>
{}
</form>
"#,
            self.err_box(),
            hidden(id),
            rows.join("\n"),
            self.e(hint),
            self.nav(true)
        );
        self.page(id, &body, false)
    }

    fn tpm_reason(&self, hw: &Value) -> String {
        let raw = text_or(&hw["tpm_reason"], "");
        let key = match raw.as_str() {
            "TPM not detected" | "no TPM found" | "TPM не обнаружен" => "hw.tpm.none",
            "only TPM 1.2 found, TPM 2.0 is required"
            | "only TPM 1.2 found, TPM 2.0 is needed"
            | "обнаружен только TPM 1.2, нужен TPM 2.0" => "hw.tpm.v1",
            "TPM version is not 2.0"
            | "the TPM does not report version 2.0"
            | "версия TPM не определена как 2.0" => "hw.tpm.unknown",
            "TPM 2.0 is in sysfs, device is not available"
            | "TPM 2.0 is listed in sysfs, but its device does not open"
            | "TPM 2.0 есть в sysfs, устройство недоступно" => {
                "hw.tpm.nodev"
            }
            "TPM 2.0 available" | "TPM 2.0 is available" | "TPM 2.0 доступен" => {
                "hw.tpm.ok"
            }
            "TPM 2.0 did not answer tpm2_getcap" | "TPM 2.0 не ответил на tpm2_getcap" => {
                "hw.tpm.noresp"
            }
            "TPM 2.0 found via sysfs (tpm2_getcap is not in this environment)"
            | "TPM 2.0 found in sysfs (tpm2_getcap is missing here)"
            | "TPM 2.0 найден по sysfs (tpm2_getcap нет в этой среде)" => {
                "hw.tpm.sysfs"
            }

            "" => "hw.tpm.none",
            _ => return raw,
        };
        self.t(key)
    }

    pub fn render(&mut self, id: &str) -> Res<String> {
        Ok(match id {
            "lang" => self.render_lang(),
            "hardware" => self.render_hardware()?,
            "disk" => self.render_disk()?,
            "network" => self.render_network()?,
            "system" => self.render_system(),
            "wireguard" => self.render_wireguard(),
            "portal" => self.render_portal(),
            "confirm" => self.render_confirm()?,
            "progress" => self.render_progress()?,
            _ => self.render_finish()?,
        })
    }

    fn render_lang(&self) -> String {
        let chk = |l| if self.lang == l { " checked" } else { "" };
        let body = format!(
            r#"{}
<form method="post" action="/">
{}
<div class="card">
<p>{}</p>
<p class="muted">English is the default. Choose Русский if you need it.</p>
<div class="lang-choice">
<label class="choice"><input type="radio" name="lang" value="en"{}> {}</label>
<label class="choice"><input type="radio" name="lang" value="ru"{}> {}</label>
</div>
</div>
{}
</form>
"#,
            self.err_box(),
            hidden("lang"),
            self.e("lang.prompt"),
            chk("en"),
            self.e("lang.en"),
            chk("ru"),
            self.e("lang.ru"),
            self.nav(false)
        );
        self.page("lang", &body, false)
    }

    fn render_hardware(&self) -> Res<String> {
        let hw = self.probe("hardware")?;
        let ifaces: Vec<String> = list(&hw["interfaces"]).iter().map(text).collect();
        let tpm = if truthy(&hw["tpm_usable"]) {
            self.e("hw.tpm_ok")
        } else {
            self.ef("hw.tpm_no", &[("reason", &self.tpm_reason(&hw))])
        };
        let warn = text_or(&hw["warnings"], "");
        let warn = if warn.is_empty() {
            warn
        } else {
            format!(
                "<p class='warn'>{}</p>",
                self.ef("hw.warn", &[("warn", &warn)])
            )
        };
        let body = format!(
            r#"{}
<div class="card">
<p>{}</p>
<p>{}</p>
<p>{}</p>
<p>{}</p>
<p>{tpm}</p>
{warn}
</div>
<form method="post" action="/">
{}
{}
</form>
"#,
            self.err_box(),
            self.ef(
                "hw.cpu",
                &[("cpu", &text(&hw["cpu"])), ("cores", &text(&hw["cores"]))]
            ),
            self.ef("hw.ram", &[("ram", &text(&hw["ram_mb"]))]),
            self.ef("hw.ifaces", &[("ifaces", &ifaces.join(" "))]),
            self.ef("hw.boot", &[("mode", &text(&hw["boot_mode"]))]),
            hidden("hardware"),
            self.nav(true)
        );
        Ok(self.page("hardware", &body, false))
    }

    fn scheme(&self, base: &str, alt: &str) -> String {
        ["png", "svg"]
            .iter()
            .map(|ext| format!("{base}.{ext}"))
            .find(|n| self.static_dir.join(n).exists())
            .map(|n| {
                format!(
                    r#"<img class="disk-scheme" src="/static/{n}" alt="{}">"#,
                    self.t(alt)
                )
            })
            .unwrap_or_default()
    }

    fn render_disk(&self) -> Res<String> {
        let data = self.probe("disks")?;
        let disks = list(&data["disks"]);
        let mut opts = String::new();
        let mut mirror = format!(r#"<option value="">{}</option>"#, self.e("disk.no_second"));
        for d in disks {
            let dev = field(d, "dev")?;
            let size = field(d, "size_gib")?;
            let label = format!(
                "{dev}  {size} GiB  {}  [{}]",
                optional(d, "model"),
                optional(d, "tran")
            );
            let cur = dev == self.get("disk");
            let v = esc(&dev);
            opts += &format!(
                r#"<option value="{v}"{}>{}</option>"#,
                sel(cur),
                esc(&label)
            );
            if !cur {
                mirror += &format!(
                    r#"<option value="{v}"{}>{v} ({size} GiB)</option>"#,
                    sel(dev == self.get("mirror_disk"))
                );
            }
        }
        if opts.is_empty() {
            opts = format!(r#"<option value="">{}</option>"#, self.e("disk.none"));
        }
        let mirror_img = if disks.len() >= 2 {
            self.scheme("mirror-scheme", "disk.mirror_alt")
        } else {
            String::new()
        };
        let mode = self.select(
            "mirror_mode",
            ("single", "disk.single"),
            ("raid1", "disk.raid"),
            self.get("mirror_mode") == "raid1",
        );
        let body = format!(
            r#"{}
{}
{mirror_img}
<form method="post" action="/">
{}
<table class="form">
{}
{}
{}
</table>
<p class="muted">{}</p>
{}
</form>
"#,
            self.err_box(),
            self.scheme("disk-scheme", "disk.scheme"),
            hidden("disk"),
            row(
                &self.t("disk.target"),
                &format!(r#"<select name="disk">{opts}</select>"#)
            ),
            row(&self.t("disk.mode"), &mode),
            row(
                &self.t("disk.second"),
                &format!(r#"<select name="mirror_disk">{mirror}</select>"#)
            ),
            self.e("disk.wipe"),
            self.nav(true)
        );
        Ok(self.page("disk", &body, false))
    }

    fn render_network(&self) -> Res<String> {
        let data = self.probe("ifaces")?;
        let mut opts = String::new();
        for i in list(&data["interfaces"]) {
            let name = field(i, "name")?;
            let v = esc(&name);
            opts += &format!(
                r#"<option value="{v}"{}>{v} ({})</option>"#,
                sel(name == self.get("iface")),
                esc(&optional(i, "mac"))
            );
        }
        let mode = self.select(
            "net_mode",
            ("dhcp", "net.dhcp"),
            ("static", "net.static"),
            self.get("net_mode") == "static",
        );
        let body = format!(
            r#"{}
<form method="post" action="/">
{}
<table class="form">
{}
{}
{}
{}
{}
</table>
<p class="muted">{}</p>
{}
</form>
"#,
            self.err_box(),
            hidden("network"),
            row(
                &self.t("net.iface"),
                &format!(r#"<select name="iface">{opts}</select>"#)
            ),
            row(&self.t("net.mode"), &mode),
            row(
                &self.t("net.addr"),
                &input("net_addr", self.get("net_addr"))
            ),
            row(&self.t("net.gw"), &input("net_gw", self.get("net_gw"))),
            row(
                &self.t("net.dns"),
                &input("net_dns", or(self.get("net_dns"), DNS))
            ),
            self.e("net.static_hint"),
            self.nav(true)
        );
        Ok(self.page("network", &body, false))
    }

    fn render_system(&self) -> String {
        let g = |k| self.get(k);
        let ssh = self.select(
            "ssh",
            ("yes", "sys.ssh_on"),
            ("no", "sys.ssh_off"),
            g("ssh") == "no",
        );
        let pbx_pass = format!(
            r#"<input type="password" name="pbx_pass" value="" placeholder="{}">"#,
            self.e("sys.pbx_auto")
        );
        self.card_form(
            "system",
            &[
                row(&self.t("sys.hostname"), &input("hostname", g("hostname"))),
                row(&self.t("sys.admin"), &input("admin_user", g("admin_user"))),
                row(
                    &self.t("sys.pass"),
                    r#"<input type="password" name="admin_pass" value="">"#,
                ),
                row(&self.t("sys.ssh"), &ssh),
                row(&self.t("sys.tz"), &input("timezone", g("timezone"))),
                row(&self.t("sys.pbx"), &input("pbx_name", g("pbx_name"))),
                row(&self.t("sys.pbx_pass"), &pbx_pass),
            ],
            "sys.hint",
        )
    }

    fn render_wireguard(&self) -> String {
        let wg = self.select(
            "wg",
            ("no", "wg.off"),
            ("yes", "wg.on"),
            self.get("wg") == "yes",
        );
        self.card_form(
            "wireguard",
            &[
                row(&self.t("wg.label"), &wg),
                row(
                    &self.t("wg.addr"),
                    &input("wg_addr", or(self.get("wg_addr"), WG_ADDR)),
                ),
                row(
                    &self.t("wg.port"),
                    &input("wg_port", or(self.get("wg_port"), WG_PORT)),
                ),
            ],
            "wg.hint",
        )
    }

    fn render_portal(&self) -> String {
        let client = fs::metadata(Path::new("/opt/nida/nida-onboard"))
            .is_ok_and(|m| m.is_file() && m.permissions().mode() & 0o111 != 0);
        let skip = self.select(
            "portal_skip",
            ("yes", "portal.skip"),
            ("no", "portal.later"),
            self.get("portal_skip") == "no",
        );
        let def = esc(&self.portal_default);
        let url = format!(
            r#"<input type="text" name="portal_url" value="{}" placeholder="{def}">"#,
            esc(or(self.get("portal_url"), &self.portal_default))
        );
        self.card_form(
            "portal",
            &[
                row(&self.t("portal.label"), &skip),
                row(&self.t("portal.url"), &url),
            ],
            if client {
                "portal.hint_client"
            } else {
                "portal.hint"
            },
        )
    }

    fn render_confirm(&self) -> Res<String> {
        let g = |k| self.get(k);
        let mirror = if g("mirror_mode") == "raid1" && !g("mirror_disk").is_empty() {
            self.ef("cfm.mirror", &[("a", g("disk")), ("b", g("mirror_disk"))])
        } else {
            String::new()
        };
        let wg = if g("wg") == "yes" {
            self.tf(
                "cfm.wg_on",
                &[("addr", g("wg_addr")), ("port", g("wg_port"))],
            )
        } else {
            self.t("cfm.wg_off")
        };
        let mut portal = self.t("cfm.portal_skip");
        if g("portal_skip") == "no" {
            portal = self.t("cfm.portal_later");
            if !g("portal_url").is_empty() {
                portal = format!("{portal} ({})", g("portal_url"));
            }
        }
        let net = if g("net_mode") == "dhcp" {
            self.e("cfm.net_dhcp")
        } else {
            self.ef(
                "cfm.net_static",
                &[
                    ("addr", g("net_addr")),
                    ("gw", g("net_gw")),
                    ("dns", g("net_dns")),
                ],
            )
        };
        let hw = self.probe("hardware")?;
        let tpm = if truthy(&hw["tpm_usable"]) {
            self.t("cfm.tpm_ok")
        } else if truthy(&hw["tpm_present"]) {
            self.tf("cfm.tpm_no", &[("reason", &self.tpm_reason(&hw))])
        } else {
            self.t("cfm.tpm_none")
        };
        let lines = [
            self.ef(
                "cfm.lang",
                &[("lang", &self.t(&format!("lang.{}", self.lang)))],
            ),
            self.ef("cfm.tpm", &[("tpm", &tpm)]),
            self.ef("cfm.disk", &[("disk", g("disk"))]),
            mirror,
            self.ef("cfm.net", &[("mode", g("net_mode")), ("iface", g("iface"))]),
            net,
            self.ef("cfm.hostname", &[("hostname", g("hostname"))]),
            self.ef("cfm.tz", &[("tz", g("timezone"))]),
            self.ef("cfm.admin", &[("user", g("admin_user"))]),
            self.ef("cfm.ssh", &[("ssh", g("ssh"))]),
            self.ef("cfm.pbx", &[("name", g("pbx_name"))]),
            self.ef("cfm.wg", &[("wg", &wg)]),
            self.ef("cfm.portal", &[("portal", &portal)]),
        ];
        let body = format!(
            r#"{}
<div class="card">
<pre style="white-space:pre-wrap;font-family:inherit">{}

{}</pre>
</div>
<form method="post" action="/">
{}
<div class="actions">
{}
<button type="submit" name="action" value="next">{}</button>
</div>
</form>
"#,
            self.err_box(),
            lines.join("\n"),
            self.e("cfm.wipe"),
            hidden("confirm"),
            self.back(),
            self.e("btn.start")
        );
        Ok(self.page("confirm", &body, false))
    }

    pub fn render_progress(&mut self) -> Res<String> {
        let data: Value = fs::read(self.run.join("progress.json"))
            .ok()
            .and_then(|b| serde_json::from_slice(&b).ok())
            .unwrap_or_default();
        let (pct, msg) = match percent(&data["percent"]) {
            Some(p) => (p, text_or(&data["text"], &self.t("prog.prep"))),
            None => (0, self.t("prog.prep")),
        };
        if pct >= 100 || self.run.join("finish.txt").exists() {
            self.screen = "finish".into();
            return self.render_finish();
        }
        let w = pct.clamp(0, 100);
        let body = format!(
            r#"
<p class="muted">{} — {w}%</p>
<div class="bar"><span style="width:{w}%"></span></div>
<p class="muted">{}</p>
"#,
            esc(&msg),
            self.e("prog.refresh")
        );
        Ok(self.page("progress", &body, true))
    }

    pub fn render_finish(&self) -> Res<String> {
        let p = self.run.join("finish.txt");
        let msg = if p.exists() {
            read_text(&p).map_err(|e| format!("{}: {e}", p.display()))?
        } else {
            String::new()
        };
        let body = format!(
            r#"
<div class="card"><pre style="white-space:pre-wrap;font-family:inherit">{}</pre></div>
<form method="post" action="/">
{}
<div class="actions"><button type="submit" name="action" value="reboot">{}</button></div>
</form>
"#,
            esc(&msg),
            hidden("finish"),
            self.e("btn.reboot")
        );
        Ok(self.page("finish", &body, false))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn template() {
        let v = [("a", "$b"), ("b", "2")];
        assert_eq!(substitute("$a ${b} $$ $c $ ${a", &v), "$b 2 $ $c $ ${a");
        assert_eq!(esc("<a href='&'>"), "&lt;a href=&#x27;&amp;&#x27;&gt;");
    }
}
