//! Wire contracts (schemas/*.v1.json): enrol request/response, thin
//! bootstrap pack. Unknown pack fields are errors; missing required fields and
//! a present-but-unsupported schema_version are errors; fat-pack keys
//! (PBX/gate secrets, full ATC dump) are rejected in the bootstrap pack.

use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::BTreeMap;

pub const SCHEMA_VERSION: &str = "1";
pub const DEFAULT_PACK_PATH: &str = "/agent/bootstrap-pack";
pub const DEFAULT_PUSH_PATH: &str = "/agent/transcripts";
pub const DEFAULT_CONFIG_PULL: &str = "/agent/config";
pub const DEFAULT_STATE_PUSH: &str = "/agent/state";
pub const DEFAULT_STATUS_PATH: &str = "/agent/bootstrap-status";

fn check_schema(v: &Option<String>) -> Result<(), String> {
    match v {
        None => Ok(()), // pre-contract portals send none; treat as v1
        Some(s) if s == SCHEMA_VERSION => Ok(()),
        Some(s) => Err(format!("unsupported schema_version {s:?} (want \"1\")")),
    }
}

// ---- enrol request ---------------------------------------------------------

#[derive(Debug, Clone, Serialize)]
pub struct EnrolVersions {
    pub os: String,
    pub client: String,
}

#[derive(Debug, Clone, Serialize)]
pub struct EnrolRequest {
    pub schema_version: String,
    pub code: String,
    pub box_id: String,
    pub mac: String,
    pub request_id: String,
    pub versions: EnrolVersions,
    pub wg_pubkey: String,
}

// ---- enrol response --------------------------------------------------------

#[derive(Debug, Clone, Deserialize)]
pub struct BootstrapRef {
    #[serde(default)]
    pub pack_url: Option<String>,
    #[serde(default)]
    #[allow(dead_code)]
    pub pack_method: Option<String>,
    #[serde(default)]
    #[allow(dead_code)]
    pub auto_start: Option<bool>,
}

#[derive(Debug, Clone, Deserialize)]
pub struct EnrolResponse {
    #[serde(default)]
    pub schema_version: Option<String>,
    pub node_key: String,
    pub box_token: String,
    pub agent_url: String,
    #[serde(default)]
    pub push_url: Option<String>,
    #[serde(default)]
    pub bootstrap: Option<BootstrapRef>,
    #[serde(default)]
    #[allow(dead_code)]
    pub replay: Option<bool>,
}

impl EnrolResponse {
    pub fn pack_url(&self) -> String {
        self.bootstrap.as_ref().and_then(|b| b.pack_url.clone())
            .filter(|s| !s.is_empty()).unwrap_or_else(|| DEFAULT_PACK_PATH.into())
    }
    pub fn push_url(&self) -> String {
        self.push_url.clone().filter(|s| !s.is_empty())
            .unwrap_or_else(|| DEFAULT_PUSH_PATH.into())
    }
}

pub fn parse_enrol_response(body: &str) -> Result<EnrolResponse, String> {
    let r: EnrolResponse = serde_json::from_str(body)
        .map_err(|e| format!("bad enrol response: {e}"))?;
    check_schema(&r.schema_version)?;
    if r.box_token.is_empty() || r.agent_url.is_empty() || r.node_key.is_empty() {
        return Err("enrol response missing box_token/agent_url/node_key".into());
    }
    Ok(r)
}

// ---- bootstrap pack --------------------------------------------------------

pub const APPLY_ORDER: [&str; 4] = ["wireguard", "agent", "start", "self_check"];

/// Fat-pack keys that must never appear in the thin bootstrap pack.
const FORBIDDEN_KEYS: &[&str] = &[
    "pbx_api_key", "gate_token", "pbx_api_secret", "atc_config",
    "full_atc_config", "atc_dump", "full_config", "pbx_config",
    "groundwire_token", "pbx_api_url",
];

fn scan_forbidden(v: &Value) -> Result<(), String> {
    match v {
        Value::Object(map) => {
            for (k, val) in map {
                let lk = k.to_ascii_lowercase();
                if FORBIDDEN_KEYS.contains(&lk.as_str()) || lk.contains("api_key") {
                    return Err(format!("bootstrap pack carries forbidden fat field {k:?}"));
                }
                scan_forbidden(val)?;
            }
            Ok(())
        }
        Value::Array(items) => items.iter().try_for_each(scan_forbidden),
        _ => Ok(()),
    }
}

#[derive(Debug, Clone, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct PackBox {
    pub name: String,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct PackWireguard {
    pub interface: String,
    pub config_text: String,
    #[serde(default)]
    #[allow(dead_code)]
    pub enable_unit: Option<String>,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct PackAgent {
    #[serde(default)]
    pub url: Option<String>,
    #[serde(default)]
    #[allow(dead_code)] // parsed for contract completeness; flow uses pack.r#box.name
    pub node_key: Option<String>,
    #[serde(default)]
    #[allow(dead_code)]
    pub token_already_held: Option<bool>,
    #[serde(default)]
    pub units_enable: Vec<String>,
    #[serde(default)]
    pub config_pull: Option<String>,
    #[serde(default)]
    pub state_push: Option<String>,
    #[serde(default)]
    #[allow(dead_code)] // hint only: authoritative poll override arrives via /agent/config
    pub poll_interval_seconds: Option<u64>,
    /// Portal Ed25519 public keys (key_id -> base64 raw 32 B) for day-2 verify.
    #[serde(default)]
    pub signing_keys: BTreeMap<String, String>,
}

impl PackAgent {
    pub fn config_pull(&self) -> String {
        self.config_pull.clone().filter(|s| !s.is_empty())
            .unwrap_or_else(|| DEFAULT_CONFIG_PULL.into())
    }
    pub fn state_push(&self) -> String {
        self.state_push.clone().filter(|s| !s.is_empty())
            .unwrap_or_else(|| DEFAULT_STATE_PUSH.into())
    }
}

#[derive(Debug, Clone, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct BootstrapPack {
    #[serde(default)]
    pub schema_version: Option<String>,
    pub r#box: PackBox,
    #[serde(default)]
    pub apply_order: Option<Vec<String>>,
    pub wireguard: PackWireguard,
    pub agent: PackAgent,
    #[serde(default)]
    #[allow(dead_code)] // checks list is informational in v1; self_check step runs the executor check
    pub self_check: Option<Value>,
    #[serde(default)]
    pub report: Option<Value>,
}

pub fn parse_bootstrap_pack(body: &str) -> Result<BootstrapPack, String> {
    // Fat-field scan first: a thin pack must never carry PBX/gate material.
    let raw: Value = serde_json::from_str(body)
        .map_err(|e| format!("bad bootstrap pack JSON: {e}"))?;
    scan_forbidden(&raw)?;
    let pack: BootstrapPack = serde_json::from_value(raw)
        .map_err(|e| format!("bad bootstrap pack: {e}"))?;
    check_schema(&pack.schema_version)?;
    if pack.wireguard.config_text.trim().is_empty() {
        return Err("bootstrap pack has empty wireguard config_text".into());
    }
    if pack.wireguard.config_text.to_ascii_lowercase().contains("privatekey") {
        return Err("bootstrap pack carries box WireGuard PrivateKey".into());
    }
    if let Some(order) = &pack.apply_order {
        if order.iter().map(|s| s.as_str()).collect::<Vec<_>>() != APPLY_ORDER {
            return Err(format!("bootstrap pack apply_order {order:?} != {APPLY_ORDER:?}"));
        }
    }
    Ok(pack)
}

impl BootstrapPack {
    pub fn status_url(&self) -> String {
        self.report.as_ref()
            .and_then(|r| r.get("status_url"))
            .and_then(Value::as_str)
            .filter(|s| !s.is_empty())
            .unwrap_or(DEFAULT_STATUS_PATH)
            .to_string()
    }
}

/// Join an agent base URL with a pack/config path (absolute path or URL).
pub fn join_url(base: &str, path: &str) -> String {
    if path.starts_with("http://") || path.starts_with("https://") {
        return path.to_string();
    }
    format!("{}/{}", base.trim_end_matches('/'), path.trim_start_matches('/'))
}

/// Path of a relative pack/status URL, or of an absolute URL whose origin
/// may be the WireGuard tunnel. Pack fetch stays on the enrol HTTPS origin.
pub fn origin_path(path_or_url: &str) -> &str {
    let s = path_or_url.trim();
    let rest = if let Some(r) = s.strip_prefix("https://") {
        r
    } else if let Some(r) = s.strip_prefix("http://") {
        r
    } else {
        return s;
    };
    match rest.find('/') {
        Some(i) => &rest[i..],
        None => "/",
    }
}

/// Join `origin` with a pack/status path. Absolute tunnel URLs keep only
/// the path so bootstrap does not need `10.96.0.1` before WG is up.
pub fn join_on_origin(origin: &str, path_or_url: &str) -> String {
    join_url(origin, origin_path(path_or_url))
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    // Fixtures mirror schemas/*.v1.json verbatim (values trimmed of secrets).
    const ENROL_RESP: &str = r#"{
      "schema_version": "1", "node_key": "acme01", "box_token": "tok-secret",
      "agent_url": "https://agent.example.internal/", "push_url": "/agent/transcripts",
      "bootstrap": {"pack_url": "/agent/bootstrap-pack", "pack_method": "GET", "auto_start": true},
      "replay": false, "future_unknown_field": 42 }"#;

    const PACK: &str = r#"{
      "schema_version": "1", "box": {"name": "acme01"},
      "apply_order": ["wireguard", "agent", "start", "self_check"],
      "wireguard": {"interface": "wg-box", "config_text": "[Interface]\nAddress = 10.96.0.2/32\n",
                    "enable_unit": "wg-quick@wg-box"},
      "agent": {"url": "https://agent.example.internal/", "node_key": "acme01",
                "token_already_held": true, "units_enable": ["nida-agent.service"],
                "config_pull": "/agent/config", "state_push": "/agent/state",
                "poll_interval_seconds": 300,
                "signing_keys": {"k1": "cHVibGljLWtleS1maXh0dXJl"}},
      "self_check": {"checks": [{"id": "wg_handshake", "type": "wireguard_up", "interface": "wg-box"}]},
      "report": {"status_url": "/agent/bootstrap-status"} }"#;

    #[test]
    fn enrol_response_fixture_parses() { // 5.2.15
        let r = parse_enrol_response(ENROL_RESP).unwrap();
        assert_eq!(r.box_token, "tok-secret");
        assert_eq!(r.pack_url(), "/agent/bootstrap-pack");
        assert_eq!(r.push_url(), "/agent/transcripts");
    }

    #[test]
    fn enrol_response_defaults_without_bootstrap_block() {
        // Current portal shape: no schema_version/bootstrap yet.
        let r = parse_enrol_response(
            r#"{"node_key":"acme01","box_token":"t","agent_url":"http://10.96.0.1:8781"}"#).unwrap();
        assert_eq!(r.pack_url(), DEFAULT_PACK_PATH);
    }

    #[test]
    fn enrol_response_missing_required_fails() { // 5.2.15 absence = error
        assert!(parse_enrol_response(r#"{"node_key":"a","agent_url":"u"}"#).is_err());
        assert!(parse_enrol_response(
            r#"{"schema_version":"2","node_key":"a","box_token":"t","agent_url":"u"}"#).is_err());
    }

    #[test]
    fn bootstrap_pack_fixture_parses() { // 5.2.15
        let p = parse_bootstrap_pack(PACK).unwrap();
        assert_eq!(p.r#box.name, "acme01");
        assert_eq!(p.agent.poll_interval_seconds, Some(300)); // hint only
        assert_eq!(p.agent.config_pull(), "/agent/config");
        assert_eq!(p.agent.signing_keys.get("k1").map(String::as_str), Some("cHVibGljLWtleS1maXh0dXJl"));
    }

    #[test]
    fn fat_pack_fields_rejected() { // 5.2.15 fat bootstrap fields
        for fat in ["pbx_api_key", "gate_token", "atc_config"] {
            let mut v: Value = serde_json::from_str(PACK).unwrap();
            v["agent"][fat] = json!("secret");
            assert!(parse_bootstrap_pack(&v.to_string()).is_err(), "{fat} must be rejected");
        }
        // Wrong apply order is not silently accepted either.
        let mut v: Value = serde_json::from_str(PACK).unwrap();
        v["apply_order"] = json!(["agent", "wireguard", "start", "self_check"]);
        assert!(parse_bootstrap_pack(&v.to_string()).is_err());
    }

    #[test]
    fn pack_private_key_rejected() {
        let mut v: Value = serde_json::from_str(PACK).unwrap();
        v["wireguard"]["config_text"] = json!("[Interface]\nPrivateKey = X\n");
        assert!(parse_bootstrap_pack(&v.to_string()).is_err());
    }

    #[test]
    fn unknown_pack_field_rejected() {
        let mut v: Value = serde_json::from_str(PACK).unwrap();
        v["extra_field"] = json!(1);
        assert!(parse_bootstrap_pack(&v.to_string()).is_err());
        let mut note: Value = serde_json::from_str(PACK).unwrap();
        note["agent"]["poll_interval_note"] = json!("hint only");
        assert!(parse_bootstrap_pack(&note.to_string()).is_err());
    }

    #[test]
    fn join_url_cases() {
        assert_eq!(join_url("https://a.internal/", "/agent/config"), "https://a.internal/agent/config");
        assert_eq!(join_url("https://a.internal", "agent/config"), "https://a.internal/agent/config");
        assert_eq!(join_url("https://a.internal/", "https://b/x"), "https://b/x");
    }

    #[test]
    fn pack_and_status_stay_on_enrol_origin() {
        assert_eq!(
            join_on_origin("https://portal.example", "/agent/bootstrap-pack"),
            "https://portal.example/agent/bootstrap-pack"
        );
        assert_eq!(
            join_on_origin(
                "https://portal.example/",
                "http://10.96.0.1:8781/agent/bootstrap-pack"
            ),
            "https://portal.example/agent/bootstrap-pack"
        );
        assert_eq!(
            join_on_origin(
                "https://portal.example",
                "https://10.96.0.1/agent/bootstrap-status"
            ),
            "https://portal.example/agent/bootstrap-status"
        );
        assert_eq!(origin_path("http://10.96.0.1:8781"), "/");
    }
}
