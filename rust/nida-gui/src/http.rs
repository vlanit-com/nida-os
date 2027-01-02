//! Минимальный HTTP/1.1: один запрос на соединение, лимиты размера и времени.

use std::collections::HashMap;
use std::io::{self, Read, Write};
use std::net::{Shutdown, TcpStream};
use std::time::{Duration, Instant};

const MAX_HEAD: usize = 16 * 1024;
const MAX_BODY: usize = 64 * 1024;

pub struct Request {
    pub method: String,
    pub path: String,
    pub body: Vec<u8>,
}

pub struct Response {
    pub status: u16,
    pub ctype: &'static str,
    pub body: Vec<u8>,
}

fn reason(status: u16) -> &'static str {
    match status {
        200 => "OK",
        400 => "Bad Request",
        404 => "Not Found",
        408 => "Request Timeout",
        409 => "Conflict",
        413 => "Content Too Large",
        431 => "Request Header Fields Too Large",
        501 => "Not Implemented",
        503 => "Service Unavailable",
        _ => "Internal Server Error",
    }
}

impl Response {
    pub fn ok(ctype: &'static str, body: impl Into<Vec<u8>>) -> Self {
        Response {
            status: 200,
            ctype,
            body: body.into(),
        }
    }

    pub fn error(status: u16) -> Self {
        Response {
            status,
            ctype: "text/plain; charset=utf-8",
            body: format!("{status} {}\n", reason(status)).into_bytes(),
        }
    }
}

/// `None` — клиент закрыл соединение, ничего не прислав.
pub type Parsed = Result<Request, Option<u16>>;

fn read_some(s: &mut TcpStream, buf: &mut Vec<u8>, deadline: Instant) -> Result<usize, u16> {
    let left = deadline.saturating_duration_since(Instant::now());
    if left.is_zero() {
        return Err(408);
    }
    s.set_read_timeout(Some(left)).map_err(|_| 400u16)?;
    let mut chunk = [0u8; 4096];
    loop {
        match s.read(&mut chunk) {
            Ok(n) => {
                buf.extend_from_slice(&chunk[..n]);
                return Ok(n);
            }
            Err(e) if e.kind() == io::ErrorKind::Interrupted => {}
            Err(e)
                if matches!(
                    e.kind(),
                    io::ErrorKind::WouldBlock | io::ErrorKind::TimedOut
                ) =>
            {
                return Err(408)
            }
            Err(_) => return Ok(0),
        }
    }
}

pub fn read_request(s: &mut TcpStream, limit: Duration) -> Parsed {
    let deadline = Instant::now() + limit;
    let mut buf = Vec::new();
    let end = loop {
        if let Some(i) = buf.windows(4).position(|w| w == b"\r\n\r\n") {
            if i > MAX_HEAD {
                return Err(Some(431));
            }
            break i;
        }
        if buf.len() > MAX_HEAD {
            return Err(Some(431));
        }
        if read_some(s, &mut buf, deadline)? == 0 {
            return Err(if buf.is_empty() { None } else { Some(400) });
        }
    };
    let head = parse_head(&buf[..end])?;
    let mut body = buf.split_off(end + 4);
    if head.expect && body.len() < head.len {
        s.write_all(b"HTTP/1.1 100 Continue\r\n\r\n")
            .map_err(|_| None)?;
    }
    while body.len() < head.len {
        if read_some(s, &mut body, deadline)? == 0 {
            return Err(Some(400));
        }
    }
    body.truncate(head.len);
    Ok(Request {
        method: head.method,
        path: head.path,
        body,
    })
}

struct Head {
    method: String,
    path: String,
    len: usize,
    expect: bool,
}

fn parse_head(raw: &[u8]) -> Result<Head, u16> {
    let text = String::from_utf8_lossy(raw);
    let mut lines = text.split("\r\n");
    let mut parts = lines.next().unwrap_or("").split(' ');
    let (Some(method), Some(target), Some(version), None) =
        (parts.next(), parts.next(), parts.next(), parts.next())
    else {
        return Err(400);
    };
    if method.is_empty()
        || !method.bytes().all(|b| b.is_ascii_alphabetic())
        || !target.starts_with('/')
        || !matches!(version, "HTTP/1.0" | "HTTP/1.1")
    {
        return Err(400);
    }
    let mut len = None;
    let mut expect = false;
    for line in lines {
        let (name, value) = line.split_once(':').ok_or(400u16)?;
        let value = value.trim();
        match name.to_ascii_lowercase().as_str() {
            "content-length" => {
                if len.is_some() || value.is_empty() || !value.bytes().all(|b| b.is_ascii_digit()) {
                    return Err(400);
                }
                let n = value.parse::<usize>().unwrap_or(usize::MAX);
                if n > MAX_BODY {
                    return Err(413);
                }
                len = Some(n);
            }
            "transfer-encoding" => return Err(501),
            "expect" => expect = value.eq_ignore_ascii_case("100-continue"),
            _ => {}
        }
    }
    Ok(Head {
        method: method.to_string(),
        path: target.split(['?', '#']).next().unwrap_or("/").to_string(),
        len: len.unwrap_or(0),
        expect,
    })
}

pub fn write_response(s: &mut TcpStream, r: &Response, limit: Duration) -> io::Result<()> {
    s.set_write_timeout(Some(limit))?;
    let mut out = format!(
        "HTTP/1.1 {} {}\r\nContent-Type: {}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
        r.status,
        reason(r.status),
        r.ctype,
        r.body.len()
    )
    .into_bytes();
    out.extend_from_slice(&r.body);
    s.write_all(&out)?;
    s.shutdown(Shutdown::Write)?;
    if r.status >= 400 {
        // Дочитать остаток запроса, иначе клиент получит RST вместо ответа.
        let deadline = Instant::now() + Duration::from_millis(200);
        let mut sink = Vec::new();
        while matches!(read_some(s, &mut sink, deadline), Ok(n) if n > 0) {
            sink.clear();
        }
    }
    Ok(())
}

fn unquote(s: &str) -> String {
    let b = s.as_bytes();
    let mut out = Vec::with_capacity(b.len());
    let hex = |i: usize| b.get(i).and_then(|c| (*c as char).to_digit(16));
    let mut i = 0;
    while i < b.len() {
        match b[i] {
            b'+' => out.push(b' '),
            b'%' => {
                if let (Some(h), Some(l)) = (hex(i + 1), hex(i + 2)) {
                    out.push((h * 16 + l) as u8);
                    i += 2;
                } else {
                    out.push(b'%');
                }
            }
            c => out.push(c),
        }
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

/// Поля формы; при повторе имени берётся первое значение.
pub struct Form(HashMap<String, String>);

impl Form {
    pub fn parse(body: &[u8]) -> Self {
        let mut map = HashMap::new();
        for pair in String::from_utf8_lossy(body).split('&') {
            if pair.is_empty() {
                continue;
            }
            let (k, v) = pair.split_once('=').unwrap_or((pair, ""));
            map.entry(unquote(k)).or_insert_with(|| unquote(v));
        }
        Form(map)
    }

    pub fn get<'a>(&'a self, key: &str, default: &'a str) -> &'a str {
        self.0.get(key).map_or(default, String::as_str)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::net::TcpListener;

    fn pair() -> (TcpStream, TcpStream) {
        let l = TcpListener::bind("127.0.0.1:0").unwrap();
        let c = TcpStream::connect(l.local_addr().unwrap()).unwrap();
        (c, l.accept().unwrap().0)
    }

    fn status(raw: &[u8]) -> Option<u16> {
        let (mut c, mut s) = pair();
        c.write_all(raw).unwrap();
        c.shutdown(Shutdown::Write).unwrap();
        read_request(&mut s, Duration::from_secs(5)).err().flatten()
    }

    #[test]
    fn bad_requests() {
        assert_eq!(status(b""), None);
        assert_eq!(status(b"GET /"), Some(400));
        assert_eq!(status(b"\xff\xfe\x00\r\n\r\n"), Some(400));
        assert_eq!(status(b"GET http://x/ HTTP/1.1\r\n\r\n"), Some(400));
        assert_eq!(
            status(b"POST / HTTP/1.1\r\nContent-Length: -1\r\n\r\n"),
            Some(400)
        );
        assert_eq!(
            status(b"POST / HTTP/1.1\r\nContent-Length: 9\r\n\r\nab"),
            Some(400)
        );
        assert_eq!(
            status(b"POST / HTTP/1.1\r\nContent-Length: 99999999999999999999\r\n\r\n"),
            Some(413)
        );
        assert_eq!(
            status(b"POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n"),
            Some(501)
        );
        assert_eq!(status(&vec![b'a'; MAX_HEAD + 10]), Some(431));
    }

    #[test]
    fn slow_client_times_out() {
        let (mut c, mut s) = pair();
        c.write_all(b"GET / HTTP/1.1\r\n").unwrap();
        assert_eq!(
            read_request(&mut s, Duration::from_millis(50)).err(),
            Some(Some(408))
        );
    }

    #[test]
    fn form() {
        let f = Form::parse(b"a=1+2&a=3&b=%D1%8F%zz%4&c&=x&d=%ff");
        assert_eq!(f.get("a", ""), "1 2");
        assert_eq!(f.get("b", ""), "я%zz%4");
        assert_eq!(f.get("c", "def"), "");
        assert_eq!(f.get("d", ""), "\u{fffd}");
        assert_eq!(f.get("e", "def"), "def");
    }
}
