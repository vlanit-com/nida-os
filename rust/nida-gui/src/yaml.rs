//! Подмножество YAML для `screens.yaml` и `branding.yaml`: блочные словари
//! и списки, однострочные скаляры, комментарии. Всё остальное — ошибка,
//! чтобы файл не был прочитан неверно.

use serde_json::{Map, Value};

struct Line {
    no: usize,
    indent: usize,
    text: String,
}

struct Parser {
    lines: Vec<Line>,
    pos: usize,
    depth: usize,
}

pub fn parse(src: &str) -> Result<Value, String> {
    let mut lines = Vec::new();
    for (i, raw) in src.lines().enumerate() {
        let body = raw.trim_start_matches(' ');
        let text = body.trim_end();
        if text.is_empty() || text.starts_with('#') {
            continue;
        }
        if text.starts_with('\t') {
            return Err(format!("line {}: tab indentation", i + 1));
        }
        if text == "---" && lines.is_empty() {
            continue;
        }
        if text == "---" || text == "..." {
            return Err(format!("line {}: multiple documents", i + 1));
        }
        lines.push(Line {
            no: i + 1,
            indent: raw.len() - body.len(),
            text: text.to_string(),
        });
    }
    let mut p = Parser {
        lines,
        pos: 0,
        depth: 0,
    };
    let Some(first) = p.lines.first() else {
        return Ok(Value::Null);
    };
    let indent = first.indent;
    let v = p.block(indent)?;
    match p.lines.get(p.pos) {
        Some(l) => Err(format!("line {}: unexpected content", l.no)),
        None => Ok(v),
    }
}

fn is_item(t: &str) -> bool {
    t == "-" || t.starts_with("- ")
}

fn split_key(t: &str) -> Option<(&str, &str)> {
    let (k, v) = t.split_once(':')?;
    let ok = !k.is_empty()
        && k.chars()
            .all(|c| c.is_alphanumeric() || matches!(c, '_' | '-' | '.'));
    (ok && (v.is_empty() || v.starts_with(' '))).then(|| (k, v.trim()))
}

fn is_blank(v: &str) -> bool {
    v.is_empty() || v.starts_with('#')
}

impl Parser {
    fn err<T>(&self, msg: &str) -> Result<T, String> {
        let no = self.lines.get(self.pos).map_or(0, |l| l.no);
        Err(format!("line {no}: {msg}"))
    }

    fn block(&mut self, indent: usize) -> Result<Value, String> {
        if self.depth > 16 {
            return self.err("nesting too deep");
        }
        self.depth += 1;
        let v = if is_item(&self.lines[self.pos].text) {
            self.seq(indent)
        } else {
            self.map(indent)
        };
        self.depth -= 1;
        v
    }

    fn seq(&mut self, indent: usize) -> Result<Value, String> {
        let mut out = Vec::new();
        while let Some(l) = self.lines.get_mut(self.pos) {
            if l.indent != indent || !is_item(&l.text) {
                break;
            }
            let rest = l.text[1..].trim_start().to_string();
            if is_blank(&rest) {
                self.pos += 1;
                out.push(self.child(indent, false)?);
            } else if is_item(&rest) || split_key(&rest).is_some() {
                l.indent += l.text.len() - rest.len();
                l.text = rest;
                let inner = l.indent;
                out.push(self.block(inner)?);
            } else {
                let v = scalar(&rest).or_else(|e| self.err(e))?;
                self.pos += 1;
                out.push(v);
            }
        }
        Ok(Value::Array(out))
    }

    fn map(&mut self, indent: usize) -> Result<Value, String> {
        let mut out = Map::new();
        while let Some(l) = self.lines.get(self.pos) {
            if l.indent != indent || is_item(&l.text) {
                break;
            }
            let text = l.text.clone();
            let Some((k, v)) = split_key(&text) else {
                return self.err("expected `key: value`");
            };
            let val = if is_blank(v) {
                self.pos += 1;
                self.child(indent, true)?
            } else {
                let val = scalar(v).or_else(|e| self.err(e))?;
                self.pos += 1;
                val
            };
            out.insert(k.to_string(), val);
        }
        Ok(Value::Object(out))
    }

    fn child(&mut self, indent: usize, in_map: bool) -> Result<Value, String> {
        match self.lines.get(self.pos) {
            Some(l) if l.indent > indent => {
                let inner = l.indent;
                self.block(inner)
            }
            Some(l) if in_map && l.indent == indent && is_item(&l.text) => self.seq(indent),
            _ => Ok(Value::Null),
        }
    }
}

fn scalar(v: &str) -> Result<Value, &'static str> {
    let mut chars = v.chars();
    let first = chars.next().unwrap_or(' ');
    if first == '"' || first == '\'' {
        let mut s = String::new();
        loop {
            match chars.next().ok_or("unterminated string")? {
                c if c == first => {
                    if c == '\'' && chars.clone().next() == Some('\'') {
                        chars.next();
                        s.push(c);
                        continue;
                    }
                    break;
                }
                '\\' if first == '"' => s.push(match chars.next() {
                    Some('n') => '\n',
                    Some('t') => '\t',
                    Some(c @ ('"' | '\\' | '/')) => c,
                    _ => return Err("unsupported escape"),
                }),
                c => s.push(c),
            }
        }
        if !is_blank(chars.as_str().trim()) {
            return Err("text after quoted string");
        }
        return Ok(Value::String(s));
    }
    if "[{|>&*!%@`".contains(first) {
        return Err("unsupported YAML syntax");
    }
    let end = v.find(" #").unwrap_or(v.len());
    let s = v[..end].trim_end();
    if s.contains(": ") || s.ends_with(':') {
        return Err("unexpected `:` in value");
    }
    // Логические значения и null — как в PyYAML (YAML 1.1).
    Ok(match s {
        "true" | "True" | "TRUE" | "yes" | "Yes" | "YES" | "on" | "On" | "ON" => true.into(),
        "false" | "False" | "FALSE" | "no" | "No" | "NO" | "off" | "Off" | "OFF" => false.into(),
        "null" | "Null" | "NULL" | "~" => Value::Null,
        _ => match s.parse::<i64>() {
            Ok(n) if n.to_string() == s => n.into(),
            _ => Value::String(s.to_string()),
        },
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn subset() {
        let src = "# c\n---\nscreens:\n  - id: a # c\n    enabled: false\n    title: \"A # b\"\n  - id: 'it''s'\ncolors:\n  bg: \"#0a0a0a\"\n  x:\nlist:\n- 1\n- two words\n";
        assert_eq!(
            parse(src).unwrap(),
            json!({"screens":[{"id":"a","enabled":false,"title":"A # b"},{"id":"it's"}],
                   "colors":{"bg":"#0a0a0a","x":null},"list":[1,"two words"]})
        );
        assert_eq!(parse("# only\n").unwrap(), Value::Null);
    }

    #[test]
    fn rejects_unsupported() {
        for src in [
            "a: [1]",
            "a: |",
            "a: 'x",
            "a: \"x\" y",
            "a: b: c",
            "  a: 1\nb: 2",
            "a: 1\n  b: 2",
            "just text",
            "a:\n\tb: 1",
            "a: 1\n---\nb: 2",
        ] {
            assert!(parse(src).is_err(), "{src}");
        }
        assert!(parse(&"- ".repeat(100)).is_err());
    }
}
