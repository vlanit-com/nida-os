//! Portal base URL: flag, env, saved file, then the product default.

use std::path::Path;

pub const DEFAULT_PORTAL_URL: &str = "https://portal.nida.ae/";

fn clean(raw: &str) -> Option<String> {
    let s = raw.trim().trim_end_matches('/').to_string();
    if s.is_empty() { None } else { Some(s) }
}

/// `--portal-url`, then `NIDA_PORTAL_URL`, then `<dir>/portal-url`, then default.
pub fn resolve_portal_url(flag: Option<&str>, dir: &Path) -> String {
    if let Some(u) = flag.and_then(clean) {
        return u;
    }
    if let Ok(v) = std::env::var("NIDA_PORTAL_URL") {
        if let Some(u) = clean(&v) {
            return u;
        }
    }
    if let Ok(v) = std::fs::read_to_string(dir.join("portal-url")) {
        if let Some(u) = clean(&v) {
            return u;
        }
    }
    DEFAULT_PORTAL_URL.to_string()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::PathBuf;

    fn tmp(tag: &str) -> PathBuf {
        let d = std::env::temp_dir().join(format!("nida-portal-url-{tag}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&d);
        std::fs::create_dir_all(&d).unwrap();
        d
    }

    #[test]
    fn flag_wins_over_file_and_default() {
        let dir = tmp("flag");
        std::fs::write(dir.join("portal-url"), "https://saved.example\n").unwrap();
        assert_eq!(resolve_portal_url(Some("https://manual.example/"), &dir), "https://manual.example");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn file_then_default() {
        let dir = tmp("file");
        let prev = std::env::var("NIDA_PORTAL_URL").ok();
        std::env::remove_var("NIDA_PORTAL_URL");
        assert_eq!(resolve_portal_url(None, &dir), DEFAULT_PORTAL_URL);
        std::fs::write(dir.join("portal-url"), "https://lab.example\n").unwrap();
        assert_eq!(resolve_portal_url(None, &dir), "https://lab.example");
        std::env::set_var("NIDA_PORTAL_URL", "https://env.example");
        assert_eq!(resolve_portal_url(None, &dir), "https://env.example");
        assert_eq!(resolve_portal_url(Some("https://flag.example"), &dir), "https://flag.example");
        std::env::remove_var("NIDA_PORTAL_URL");
        if let Some(v) = prev {
            std::env::set_var("NIDA_PORTAL_URL", v);
        }
        let _ = std::fs::remove_dir_all(&dir);
    }
}
