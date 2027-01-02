use nida_validate::{disk, net, validate, Catalog, Code, Facts, InstallConfig, Scope};
use serde_json::{json, Value};

const GIB: u64 = 1 << 30;

fn base() -> (Value, Value) {
    let cfg = json!({
        "disk": "/dev/vda",
        "network": {"interface": "eth0", "mode": "static",
                    "address": "10.0.0.10/24", "gateway": "10.0.0.1", "dns": "9.9.9.9"},
        "admin": {"user": "nida", "password": "secret-pass"},
        "mikopbx": {"web_admin_password": "pbx-secret"},
        "timezone": "UTC",
        "confirm": "yes"
    });
    let facts = json!({
        "boot_mode": "UEFI",
        "candidates": ["/dev/vda", "/dev/vdb"],
        "disks": [{"dev": "/dev/vda", "size_bytes": 64 * GIB},
                  {"dev": "/dev/vdb", "size_bytes": 64 * GIB}],
        "timezone_exists": true
    });
    (cfg, facts)
}

fn codes(edit: impl Fn(&mut Value, &mut Value)) -> Vec<Code> {
    let (mut c, mut f) = base();
    edit(&mut c, &mut f);
    validate(
        &InstallConfig::from_json(&c),
        &Facts::from_json(&f),
        &Scope::ALL,
    )
    .into_iter()
    .map(|e| e.code)
    .collect()
}

#[test]
fn valid_config_passes() {
    assert!(codes(|_, _| {}).is_empty());
    assert!(codes(|c, _| c["mirror_disk"] = json!("/dev/vdb")).is_empty());
}

#[test]
fn network_rules() {
    assert_eq!(
        codes(|c, _| c["network"]["address"] = json!("10.0.0.10")),
        [Code::AddrCidr]
    );
    assert_eq!(
        codes(|c, _| c["network"]["gateway"] = json!("10.0.1.1")),
        [Code::GwSubnet]
    );
    assert_eq!(
        codes(|c, _| c["network"]["gateway"] = json!("x")),
        [Code::GwBad]
    );
    assert_eq!(
        codes(|c, _| c["network"]["gateway"] = json!("")),
        [Code::NeedStatic]
    );
    assert_eq!(
        codes(|c, _| c["network"]["dns"] = json!("1.1.1.1,2.2.2.2")),
        [Code::DnsBad]
    );
    assert_eq!(
        codes(|c, _| c["network"]["interface"] = json!("")),
        [Code::NoIface]
    );
    assert!(codes(|c, _| c["network"] = json!({"interface": "eth0"})).is_empty());
    assert_eq!(net::netmask(0).unwrap().to_string(), "0.0.0.0");
    assert_eq!(net::netmask(24).unwrap().to_string(), "255.255.255.0");
    assert!(net::netmask(33).is_none());
}

#[test]
fn disk_rules() {
    assert_eq!(codes(|c, _| c["disk"] = json!("")), [Code::NoDisk]);
    assert_eq!(codes(|c, _| c["disk"] = json!("vda")), [Code::BadDisk]);
    assert_eq!(
        codes(|c, _| c["disk"] = json!("/dev/sdz")),
        [Code::DiskForbidden]
    );
    assert_eq!(
        codes(|_, f| f["candidates"] = json!([])),
        [Code::NoCandidates]
    );
    assert_eq!(
        codes(|_, f| f["disks"][0]["mounted"] = json!(true)),
        [Code::Mounted]
    );
    assert_eq!(
        codes(|c, _| c["mirror_disk"] = json!("/dev/vda")),
        [Code::MirrorSame]
    );
    assert_eq!(
        codes(|c, _| c["mirror_disk"] = json!("/dev/sdz")),
        [Code::DiskForbidden]
    );
    assert_eq!(
        codes(|_, f| f["mirror_required"] = json!(true)),
        [Code::NeedMirror]
    );
    assert_eq!(
        codes(|_, f| f["vg0_pvs"] = json!(["/dev/vdb2"])),
        [Code::Vg0Elsewhere]
    );
    assert!(codes(|_, f| f["vg0_pvs"] = json!(["/dev/vda2"])).is_empty());
    assert_eq!(
        codes(|_, f| f["disks"][0]["size_bytes"] = json!(10 * GIB)),
        [Code::DiskSmall]
    );
    assert_eq!(
        codes(|c, f| {
            c["system_size_pct"] = json!(50);
            f["disks"][0]["size_bytes"] = json!(13 * GIB);
        }),
        [Code::DiskSmall]
    );
}

#[test]
fn existing_install_protected_only_unattended() {
    let installed = |f: &mut Value| f["disks"][0]["has_nida"] = json!(true);
    assert!(codes(|_, f| installed(f)).is_empty());
    assert_eq!(
        codes(|_, f| {
            installed(f);
            f["autoinstall"] = json!(true);
        }),
        [Code::Installed]
    );
    assert!(codes(|_, f| {
        installed(f);
        f["autoinstall"] = json!(true);
        f["overwrite"] = json!("yes");
    })
    .is_empty());
}

#[test]
fn other_rules() {
    assert_eq!(codes(|c, _| c["confirm"] = json!("no")), [Code::Confirm]);
    assert_eq!(codes(|c, _| c["confirm"] = json!(1)), [Code::Confirm]);
    assert_eq!(codes(|_, f| f["boot_mode"] = json!("BIOS")), [Code::Uefi]);
    assert_eq!(
        codes(|c, _| c["admin"]["password"] = json!("")),
        [Code::NoPassword]
    );
    assert_eq!(
        codes(|c, _| c["admin"]["password"] = json!("пароль")),
        [Code::PassShort]
    );
    assert_eq!(
        codes(|_, f| f["timezone_exists"] = json!(false)),
        [Code::Timezone]
    );
    assert_eq!(codes(|c, _| c["timezone"] = json!("")), [Code::Timezone]);
    assert_eq!(
        codes(|c, _| c["timezone"] = json!("../../../etc/passwd")),
        [Code::Timezone]
    );
    for port in ["²", "70000", "-1"] {
        assert_eq!(
            codes(|c, _| c["wireguard"] = json!({"enabled": true, "listen_port": port})),
            [Code::WgPort]
        );
    }
    assert!(codes(|c, _| c["wireguard"] = json!({"enabled": "no", "listen_port": "x"})).is_empty());
}

#[test]
fn incomplete_config_and_scope() {
    let c = InstallConfig::from_json(&json!({}));
    let f = Facts::default();
    assert_eq!(validate(&c, &f, &Scope::ALL).len(), 6);
    let only = Scope::parse_list("password").unwrap();
    assert_eq!(validate(&c, &f, &only)[0].code, Code::NoPassword);
    assert!(Scope::parse_list("nope").is_none());
}

#[test]
fn secrets_stay_hidden() {
    let (mut c, f) = base();
    c["admin"]["password"] = json!("s3cr");
    let cfg = InstallConfig::from_json(&c);
    let errors = validate(&cfg, &Facts::from_json(&f), &Scope::ALL);
    let dump = format!(
        "{cfg:?} {errors:?} {}",
        errors[0].to_json(&Catalog::default())
    );
    assert!(!dump.contains("s3cr") && !dump.contains("pbx-secret"));
}

#[test]
fn message_substitution() {
    let mut cat = Catalog::default();
    assert!(cat.extend(r#"{"net.gw_subnet": "{gw} not in {addr}"}"#));
    let e = net::validate_static("10.0.0.1/24", "10.0.1.1", "").unwrap_err();
    assert_eq!(e.message(&cat), "10.0.1.1 not in 10.0.0.1/24");
}

#[test]
fn geometry() {
    assert_eq!(disk::usable_mib(&[64 * GIB, 50 * GIB]), 50048);
    assert_eq!(disk::root_mib(10001, 25.0), 2500);
    assert_eq!(disk::root_mib(1000, disk::parse_pct("abc")), 10);
    assert_eq!(disk::root_mib(1000, disk::parse_pct("200")), 900);
    assert!(disk::on_disk("/dev/nvme0n1p2", "/dev/nvme0n1"));
    assert!(!disk::on_disk("/dev/sdaa2", "/dev/sda"));
}
