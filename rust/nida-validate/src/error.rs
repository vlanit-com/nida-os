//! Контракт ошибок. Тексты лежат в installer/i18n/*.json.
use serde_json::{json, Map, Value};

macro_rules! codes {
    ($($name:ident => $key:literal,)*) => {
        #[derive(Debug, Clone, Copy, PartialEq, Eq)]
        pub enum Code { $($name,)* }

        impl Code {
            pub const ALL: &'static [Code] = &[$(Code::$name,)*];
            /// Код ошибки совпадает с ключом каталога переводов.
            pub fn key(self) -> &'static str {
                match self { $(Code::$name => $key,)* }
            }
        }
    };
}

codes! {
    BadConfig => "val.bad_config",
    Confirm => "val.confirm",
    Uefi => "hw.need_uefi",
    NoDisk => "disk.need",
    BadDisk => "die.bad_disk",
    NoCandidates => "die.auto_nodisk",
    DiskForbidden => "val.disk_forbidden",
    Mounted => "die.mounted",
    NeedMirror => "disk.need_mirror",
    MirrorSame => "die.mirror_same",
    Installed => "die.auto_installed",
    Vg0Elsewhere => "die.vg0_elsewhere",
    DiskSmall => "die.disk_small",
    NoPassword => "die.admin_pass",
    PassShort => "sys.pass_short",
    Timezone => "sys.tz_unknown",
    NoIface => "net.need_iface",
    AddrCidr => "net.addr_cidr",
    NeedStatic => "net.need_static",
    GwBad => "net.gw_bad",
    GwSubnet => "net.gw_subnet",
    DnsBad => "net.dns_bad",
    WgPort => "wg.port_bad",
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ValidationError {
    pub code: Code,
    /// Путь поля в install-config.json.
    pub field: &'static str,
    pub args: Vec<(&'static str, String)>,
}

impl ValidationError {
    pub fn new(code: Code, field: &'static str) -> Self {
        ValidationError {
            code,
            field,
            args: Vec::new(),
        }
    }

    pub fn arg(mut self, name: &'static str, value: impl Into<String>) -> Self {
        self.args.push((name, value.into()));
        self
    }

    pub fn message(&self, catalog: &Catalog) -> String {
        let mut rest = catalog.0.get(self.code.key()).and_then(Value::as_str);
        let mut out = String::new();
        // Один проход: подставленное значение повторно не разбирается.
        while let Some(s) = rest {
            let Some((head, tail)) = s.split_once('{') else {
                out.push_str(s);
                break;
            };
            out.push_str(head);
            match tail.split_once('}') {
                Some((name, after)) => {
                    match self.args.iter().find(|(k, _)| *k == name) {
                        Some((_, v)) => out.push_str(v),
                        None => out.push_str(&format!("{{{name}}}")),
                    }
                    rest = Some(after);
                }
                None => {
                    out.push('{');
                    rest = Some(tail);
                }
            }
        }
        if out.is_empty() {
            self.code.key().into()
        } else {
            out
        }
    }

    pub fn to_json(&self, catalog: &Catalog) -> Value {
        let args: Map<String, Value> = self
            .args
            .iter()
            .map(|(k, v)| (k.to_string(), Value::from(v.as_str())))
            .collect();
        json!({
            "code": self.code.key(),
            "field": self.field,
            "args": args,
            "message": self.message(catalog),
        })
    }
}

/// Каталог переводов: ключ → шаблон с `{name}`.
#[derive(Debug, Clone, Default)]
pub struct Catalog(Map<String, Value>);

impl Catalog {
    /// Накладывает каталог поверх уже загруженного.
    pub fn extend(&mut self, raw: &str) -> bool {
        match serde_json::from_str::<Map<String, Value>>(raw) {
            Ok(m) => {
                self.0.extend(m);
                true
            }
            Err(_) => false,
        }
    }
}
