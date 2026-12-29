//! HTTP transport abstraction. Production: ureq+tls/rustls. Tests: FakeTransport
//! (scripted replies, records every request, never touches the network).

use serde_json::Value;
use std::time::Duration;

#[derive(Debug, Clone, PartialEq)]
pub struct Reply {
    pub status: u16,
    pub body: String,
    /// `Retry-After` in seconds, when the server sent one.
    pub retry_after: Option<u64>,
}

#[derive(Debug, Clone, PartialEq)]
pub struct TransportError(pub String);

impl std::fmt::Display for TransportError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{}", self.0)
    }
}

pub trait Transport {
    fn post_json(&self, url: &str, bearer: Option<&str>, body: &Value) -> Result<Reply, TransportError>;
    fn get(&self, url: &str, bearer: Option<&str>) -> Result<Reply, TransportError>;
}

/// Sleep abstraction so retry/poll tests never really sleep.
pub trait Sleeper {
    fn sleep(&self, d: Duration);
}

pub struct UreqTransport {
    agent: ureq::Agent,
}

impl UreqTransport {
    pub fn new(timeout: Duration) -> Self {
        Self { agent: ureq::AgentBuilder::new().timeout(timeout).build() }
    }
    fn reply(resp: ureq::Response) -> Reply {
        let status = resp.status();
        let retry_after = resp.header("Retry-After").and_then(|s| s.trim().parse().ok());
        let body = resp.into_string().unwrap_or_default();
        Reply { status, body, retry_after }
    }
    fn handle(res: Result<ureq::Response, ureq::Error>) -> Result<Reply, TransportError> {
        match res {
            Ok(resp) | Err(ureq::Error::Status(_, resp)) => Ok(Self::reply(resp)),
            Err(e) => Err(TransportError(e.to_string())),
        }
    }
}

impl Transport for UreqTransport {
    fn post_json(&self, url: &str, bearer: Option<&str>, body: &Value) -> Result<Reply, TransportError> {
        let mut r = self.agent.post(url).set("Content-Type", "application/json");
        if let Some(t) = bearer {
            r = r.set("Authorization", &format!("Bearer {t}"));
        }
        Self::handle(r.send_string(&body.to_string()))
    }
    fn get(&self, url: &str, bearer: Option<&str>) -> Result<Reply, TransportError> {
        let mut r = self.agent.get(url);
        if let Some(t) = bearer {
            r = r.set("Authorization", &format!("Bearer {t}"));
        }
        Self::handle(r.call())
    }
}

#[cfg(test)]
pub mod fakes {
    use super::*;
    use std::cell::RefCell;
    use std::collections::VecDeque;

    #[derive(Debug, Clone, PartialEq)]
    pub struct Recorded {
        pub method: &'static str,
        pub url: String,
        pub bearer: Option<String>,
        pub body: Option<Value>,
    }

    pub struct FakeTransport {
        pub replies: RefCell<VecDeque<Result<Reply, TransportError>>>,
        pub requests: RefCell<Vec<Recorded>>,
    }

    impl FakeTransport {
        pub fn new(replies: Vec<Result<Reply, TransportError>>) -> Self {
            Self { replies: RefCell::new(replies.into()), requests: RefCell::new(Vec::new()) }
        }
        pub fn ok_json(status: u16, body: &str) -> Result<Reply, TransportError> {
            Ok(Reply { status, body: body.to_string(), retry_after: None })
        }
        pub fn told_to_wait(status: u16, body: &str, secs: u64) -> Result<Reply, TransportError> {
            Ok(Reply { status, body: body.to_string(), retry_after: Some(secs) })
        }
        fn next(&self, method: &'static str, url: &str, bearer: Option<&str>, body: Option<Value>) -> Result<Reply, TransportError> {
            self.requests.borrow_mut().push(Recorded {
                method, url: url.to_string(), bearer: bearer.map(str::to_string), body,
            });
            self.replies.borrow_mut().pop_front()
                .unwrap_or_else(|| Err(TransportError("fake transport: no scripted reply".into())))
        }
    }

    impl Transport for FakeTransport {
        fn post_json(&self, url: &str, bearer: Option<&str>, body: &Value) -> Result<Reply, TransportError> {
            self.next("POST", url, bearer, Some(body.clone()))
        }
        fn get(&self, url: &str, bearer: Option<&str>) -> Result<Reply, TransportError> {
            self.next("GET", url, bearer, None)
        }
    }

    #[derive(Default)]
    pub struct FakeSleeper {
        pub sleeps: RefCell<Vec<Duration>>,
    }

    impl Sleeper for FakeSleeper {
        fn sleep(&self, d: Duration) { self.sleeps.borrow_mut().push(d); }
    }
}

#[cfg(test)]
mod ureq_https {
    use super::*;

    /// Live GET: FakeTransport cannot catch a missing ureq TLS backend.
    #[test]
    fn ureq_get_https_portal_has_tls_backend() {
        let t = UreqTransport::new(Duration::from_secs(15));
        match t.get("https://portal.nida.ae/", None) {
            Ok(reply) => {
                assert!(
                    (200..400).contains(&reply.status),
                    "HTTPS GET portal status {}",
                    reply.status
                );
            }
            Err(e) => {
                assert!(
                    !e.0.contains("no TLS backend"),
                    "ureq HTTPS disabled: {e}"
                );
                panic!("HTTPS GET https://portal.nida.ae/ failed: {e}");
            }
        }
    }
}
