//! Enrol client: POST {portal}/api/nodes/enrol over ordinary HTTPS.
//! Retryable: 408/429/5xx/network (same stable request_id). Other 4xx are
//! final refusals (bad code, MAC mismatch, wrong box) with the portal text.

use crate::contracts::*;
use crate::transport::{Sleeper, Transport};
use serde_json::{json, Value};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

pub const ENROL_RETRY_DELAY: Duration = Duration::from_secs(5);
pub const ENROL_MAX_ATTEMPTS: usize = 5;

/// Box name bound by the portal at code issue. This is the ONLY source of
/// the name in the request path; the enrol form has no name field (5.2.2).
#[derive(Debug, Clone)]
pub struct BoundBoxName(pub String);

/// Installer-entered enrol form: code + claimed MAC. No box name, ever.
#[derive(Debug, Clone)]
pub struct EnrolForm {
    pub code: String,
    pub mac: String,
}

pub fn default_versions() -> EnrolVersions {
    EnrolVersions {
        os: "nida-os/1.x".into(),
        client: format!("{}/{}", env!("CARGO_PKG_NAME"), env!("CARGO_PKG_VERSION")),
    }
}

/// Stable-per-flow id: generated once, persisted in state before the first
/// POST, reused on every retry so a lost answer replays the same token.
pub fn new_request_id() -> String {
    let now = SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default();
    let raw = format!("nida-{}-{}-{}", now.as_secs(), now.subsec_nanos(), std::process::id());
    raw.chars().map(|c| if c.is_ascii_alphanumeric() || c == '-' || c == '_' { c } else { '-' })
        .collect::<String>()[..64.min(raw.len())].to_string()
}

pub fn build_request(form: &EnrolForm, bound: &BoundBoxName, request_id: String, wg_pubkey: &str) -> Result<EnrolRequest, String> {
    let code = form.code.trim().to_string();
    if code.is_empty() {
        return Err("enrol code is empty".into());
    }
    let mac = crate::mac::normalize_mac(&form.mac)?;
    if bound.0.trim().is_empty() {
        return Err("no bound box name (portal binding missing)".into());
    }
    let wg_pubkey = wg_pubkey.trim();
    if wg_pubkey.is_empty() {
        return Err("wg_pubkey is empty".into());
    }
    Ok(EnrolRequest {
        schema_version: SCHEMA_VERSION.into(),
        code,
        box_id: bound.0.trim().to_string(),
        mac,
        request_id,
        versions: default_versions(),
        wg_pubkey: wg_pubkey.to_string(),
    })
}

#[derive(Debug, Clone, PartialEq)]
pub enum EnrolError {
    Retryable(String),
    Final(String),
}

impl std::fmt::Display for EnrolError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            EnrolError::Retryable(m) => write!(f, "transient enrol failure: {m}"),
            EnrolError::Final(m) => write!(f, "enrol refused: {m}"),
        }
    }
}

fn portal_detail(body: &str) -> String {
    if let Ok(v) = serde_json::from_str::<Value>(body) {
        for key in ["detail", "message", "error"] {
            if let Some(s) = v.get(key).and_then(Value::as_str) {
                return s.trim().to_string();
            }
        }
    }
    let t = body.trim();
    if t.is_empty() { "no detail from portal".into() } else { t.chars().take(300).collect() }
}

pub fn is_retryable_status(status: u16) -> bool {
    status == 408 || status == 429 || (500..600).contains(&status)
}

pub fn enrol_with_retry(
    transport: &dyn Transport,
    portal_url: &str,
    req: &EnrolRequest,
    sleeper: &dyn Sleeper,
    max_attempts: usize,
) -> Result<EnrolResponse, EnrolError> {
    let url = format!("{}/api/nodes/enrol", portal_url.trim_end_matches('/'));
    let body = serde_json::to_value(req).map_err(|e| EnrolError::Final(e.to_string()))?;
    let mut last = String::new();
    for attempt in 1..=max_attempts.max(1) {
        match transport.post_json(&url, None, &body) {
            Ok(reply) if (200..300).contains(&reply.status) => {
                return parse_enrol_response(&reply.body)
                    .map_err(|e| EnrolError::Retryable(format!("unusable enrol answer: {e}")));
            }
            Ok(reply) if is_retryable_status(reply.status) => {
                last = format!("portal HTTP {}: {}", reply.status, portal_detail(&reply.body));
            }
            Ok(reply) => {
                return Err(EnrolError::Final(format!(
                    "portal HTTP {}: {}", reply.status, portal_detail(&reply.body))));
            }
            Err(e) => last = e.to_string(),
        }
        if attempt < max_attempts {
            sleeper.sleep(ENROL_RETRY_DELAY);
        }
    }
    Err(EnrolError::Retryable(last))
}

/// Body of a POST /agent/state report (portal StateIn shape).
pub fn state_report(rev: u64, status: &str, detail: &str) -> Value {
    json!({
        "rev": rev,
        "status": status,
        "results": [{"object": "desired_state", "ok": status == "applied", "detail": detail}],
        "drift": [],
        "detail": detail,
        "retry_at": "",
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::transport::fakes::{FakeSleeper, FakeTransport};
    use crate::transport::TransportError;

    fn form() -> EnrolForm {
        EnrolForm { code: "ABCD-EFGH-IJKL".into(), mac: "AA:BB:CC:DD:EE:FF".into() }
    }
    fn req() -> EnrolRequest {
        build_request(&form(), &BoundBoxName("acme01".into()), "req-stable-1".into(), "cHVia2V5").unwrap()
    }

    const OK: &str = r#"{"schema_version":"1","node_key":"acme01","box_token":"tok",
        "agent_url":"https://agent.example.internal/","push_url":"/agent/transcripts",
        "bootstrap":{"pack_url":"/agent/bootstrap-pack","pack_method":"GET","auto_start":true}}"#;

    #[test]
    fn request_uses_bound_name_and_normalizes_mac() { // 5.2.1 / 5.2.2
        let r = req();
        assert_eq!(r.box_id, "acme01"); // from binding, form carries no name
        assert_eq!(r.mac, "aa:bb:cc:dd:ee:ff");
        assert_eq!(r.schema_version, "1");
        assert_eq!(r.request_id, "req-stable-1");
        assert_eq!(r.versions.client, "nida-onboard/0.1.0");
        assert_eq!(r.wg_pubkey, "cHVia2V5");
        let json = serde_json::to_value(&r).unwrap();
        assert!(json.get("wg_private").is_none());
        assert!(json.get("private_key").is_none());
    }

    #[test]
    fn empty_wg_pubkey_rejected() {
        let e = build_request(&form(), &BoundBoxName("acme01".into()), "req".into(), "  ")
            .unwrap_err();
        assert!(e.contains("wg_pubkey"), "{e}");
    }

    #[test]
    fn retry_reuses_stable_request_id() {
        let t = FakeTransport::new(vec![
            Ok(crate::transport::Reply { status: 503, body: "paused".into(), retry_after: None }),
            Err(TransportError("conn reset".into())),
            FakeTransport::ok_json(200, OK),
        ]);
        let s = FakeSleeper::default();
        let r = enrol_with_retry(&t, "https://portal.example/", &req(), &s, 5).unwrap();
        assert_eq!(r.box_token, "tok");
        let reqs = t.requests.borrow();
        assert_eq!(reqs.len(), 3);
        for q in reqs.iter() {
            assert_eq!(q.url, "https://portal.example/api/nodes/enrol");
            assert_eq!(q.body.as_ref().unwrap()["request_id"], "req-stable-1");
            assert_eq!(q.body.as_ref().unwrap()["box_id"], "acme01");
        }
        assert_eq!(s.sleeps.borrow().len(), 2);
    }

    #[test]
    fn final_refusal_not_retried() {
        let t = FakeTransport::new(vec![FakeTransport::ok_json(403,
            r#"{"detail":"This enrolment code is not valid. Ask for a new one in the portal."}"#)]);
        let s = FakeSleeper::default();
        let e = enrol_with_retry(&t, "https://portal.example", &req(), &s, 5).unwrap_err();
        assert!(matches!(e, EnrolError::Final(ref m) if m.contains("not valid")), "{e:?}");
        assert_eq!(t.requests.borrow().len(), 1);
        assert!(s.sleeps.borrow().is_empty());
    }

    #[test]
    fn retryable_exhaustion_reports_last() {
        let t = FakeTransport::new(vec![
            FakeTransport::ok_json(429, "slow down"),
            FakeTransport::ok_json(408, "timeout"),
        ]);
        let s = FakeSleeper::default();
        let e = enrol_with_retry(&t, "https://portal.example", &req(), &s, 2).unwrap_err();
        assert!(matches!(e, EnrolError::Retryable(_)), "{e:?}");
        assert!(is_retryable_status(429) && is_retryable_status(408) && is_retryable_status(500));
        assert!(!is_retryable_status(403) && !is_retryable_status(409));
    }

    #[test]
    fn request_id_shape() {
        let id = new_request_id();
        assert!(!id.is_empty() && id.len() <= 64);
        assert!(id.chars().all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_'));
    }
}
