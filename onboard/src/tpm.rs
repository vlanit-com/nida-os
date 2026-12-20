//! TPM 2.0 seal/unseal. Production uses tpm2-tools. Tests use MockTpm.

use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::Mutex;

pub trait Tpm {
    fn usable(&self) -> bool;
    fn seal(&self, label: &str, plaintext: &[u8]) -> Result<Vec<u8>, String>;
    fn unseal(&self, label: &str, blob: &[u8]) -> Result<Vec<u8>, String>;
}

pub fn tpm_json_usable(path: &Path) -> bool {
    let Ok(raw) = std::fs::read_to_string(path) else { return false };
    serde_json::from_str::<serde_json::Value>(&raw)
        .ok()
        .and_then(|v| v.get("usable").and_then(|u| u.as_bool()))
        .unwrap_or(false)
}

/// Production TPM: usable only when /etc/nida/tpm.json says so and tpm2-tools work.
pub struct SystemTpm {
    pub status_path: PathBuf,
}

impl Default for SystemTpm {
    fn default() -> Self {
        Self { status_path: PathBuf::from("/etc/nida/tpm.json") }
    }
}

impl Tpm for SystemTpm {
    fn usable(&self) -> bool {
        tpm_json_usable(&self.status_path)
            && std::process::Command::new("tpm2_getcap")
                .args(["properties-fixed"])
                .stdout(std::process::Stdio::null())
                .stderr(std::process::Stdio::null())
                .status()
                .map(|s| s.success())
                .unwrap_or(false)
    }

    fn seal(&self, _label: &str, plaintext: &[u8]) -> Result<Vec<u8>, String> {
        if !self.usable() {
            return Err("TPM 2.0 is not usable".into());
        }
        tpm2_seal(plaintext)
    }

    fn unseal(&self, _label: &str, blob: &[u8]) -> Result<Vec<u8>, String> {
        if !self.usable() {
            return Err("TPM 2.0 is not usable".into());
        }
        tpm2_unseal(blob)
    }
}

fn tpm2_seal(plaintext: &[u8]) -> Result<Vec<u8>, String> {
    let dir = tempfile_dir()?;
    let primary = dir.join("primary.ctx");
    let pubf = dir.join("seal.pub");
    let privf = dir.join("seal.priv");
    run("tpm2_createprimary", &["-C", "o", "-c", primary.to_str().unwrap()])?;
    let mut create = std::process::Command::new("tpm2_create");
    create.args([
        "-C", primary.to_str().unwrap(),
        "-u", pubf.to_str().unwrap(),
        "-r", privf.to_str().unwrap(),
        "-i", "-",
    ]);
    create.stdin(std::process::Stdio::piped());
    create.stdout(std::process::Stdio::null());
    let mut child = create.spawn().map_err(|e| format!("tpm2_create: {e}"))?;
    use std::io::Write;
    child.stdin.as_mut().unwrap().write_all(plaintext).map_err(|e| e.to_string())?;
    let st = child.wait().map_err(|e| e.to_string())?;
    if !st.success() {
        let _ = std::fs::remove_dir_all(&dir);
        return Err("tpm2_create failed".into());
    }
    let mut blob = b"NIDA1".to_vec();
    let pubb = std::fs::read(&pubf).map_err(|e| e.to_string())?;
    let privb = std::fs::read(&privf).map_err(|e| e.to_string())?;
    blob.extend_from_slice(&(pubb.len() as u32).to_le_bytes());
    blob.extend(pubb);
    blob.extend(privb);
    let _ = std::fs::remove_dir_all(&dir);
    Ok(blob)
}

fn tpm2_unseal(blob: &[u8]) -> Result<Vec<u8>, String> {
    if blob.len() < 9 || &blob[..5] != b"NIDA1" {
        return Err("sealed blob header mismatch".into());
    }
    let pub_len = u32::from_le_bytes(blob[5..9].try_into().unwrap()) as usize;
    if blob.len() < 9 + pub_len {
        return Err("sealed blob truncated".into());
    }
    let pubb = &blob[9..9 + pub_len];
    let privb = &blob[9 + pub_len..];
    let dir = tempfile_dir()?;
    let primary = dir.join("primary.ctx");
    let pubf = dir.join("seal.pub");
    let privf = dir.join("seal.priv");
    let ctx = dir.join("seal.ctx");
    std::fs::write(&pubf, pubb).map_err(|e| e.to_string())?;
    std::fs::write(&privf, privb).map_err(|e| e.to_string())?;
    run("tpm2_createprimary", &["-C", "o", "-c", primary.to_str().unwrap()])?;
    run("tpm2_load", &[
        "-C", primary.to_str().unwrap(),
        "-u", pubf.to_str().unwrap(),
        "-r", privf.to_str().unwrap(),
        "-c", ctx.to_str().unwrap(),
    ])?;
    let out = std::process::Command::new("tpm2_unseal")
        .args(["-c", ctx.to_str().unwrap()])
        .output()
        .map_err(|e| format!("tpm2_unseal: {e}"))?;
    let _ = std::fs::remove_dir_all(&dir);
    if !out.status.success() {
        return Err("tpm2_unseal failed".into());
    }
    Ok(out.stdout)
}

fn tempfile_dir() -> Result<PathBuf, String> {
    let dir = std::env::temp_dir().join(format!("nida-tpm-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    std::fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    Ok(dir)
}

fn run(cmd: &str, args: &[&str]) -> Result<(), String> {
    let st = std::process::Command::new(cmd).args(args).status()
        .map_err(|e| format!("run {cmd}: {e}"))?;
    if st.success() { Ok(()) } else { Err(format!("{cmd} failed")) }
}

/// In-memory TPM for unit tests. Blob is XOR so grep does not see plaintext.
pub struct MockTpm {
    usable: bool,
    store: Mutex<HashMap<String, Vec<u8>>>,
}

impl MockTpm {
    pub fn usable() -> Self {
        Self { usable: true, store: Mutex::new(HashMap::new()) }
    }
    pub fn unusable() -> Self {
        Self { usable: false, store: Mutex::new(HashMap::new()) }
    }
}

const MOCK_XOR: u8 = 0x5a;

impl Tpm for MockTpm {
    fn usable(&self) -> bool { self.usable }
    fn seal(&self, label: &str, plaintext: &[u8]) -> Result<Vec<u8>, String> {
        if !self.usable {
            return Err("TPM 2.0 is not usable".into());
        }
        let blob: Vec<u8> = plaintext.iter().map(|b| b ^ MOCK_XOR).collect();
        self.store.lock().unwrap().insert(label.to_string(), blob.clone());
        Ok(blob)
    }
    fn unseal(&self, _label: &str, blob: &[u8]) -> Result<Vec<u8>, String> {
        if !self.usable {
            return Err("TPM unseal failed".into());
        }
        if blob.is_empty() {
            return Err("TPM unseal failed".into());
        }
        Ok(blob.iter().map(|b| b ^ MOCK_XOR).collect())
    }
}

pub struct FailUnsealTpm;
impl Tpm for FailUnsealTpm {
    fn usable(&self) -> bool { true }
    fn seal(&self, _l: &str, p: &[u8]) -> Result<Vec<u8>, String> {
        Ok(p.iter().map(|b| b ^ MOCK_XOR).collect())
    }
    fn unseal(&self, _l: &str, _b: &[u8]) -> Result<Vec<u8>, String> {
        Err("TPM unseal failed".into())
    }
}

pub fn sealed_path(dir: &Path, name: &str) -> PathBuf {
    dir.join(format!("{name}.sealed"))
}

pub fn write_sealed(dir: &Path, name: &str, blob: &[u8]) -> Result<(), String> {
    std::fs::create_dir_all(dir).map_err(|e| e.to_string())?;
    let path = sealed_path(dir, name);
    std::fs::write(&path, blob).map_err(|e| format!("write {}: {e}", path.display()))?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let _ = std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600));
    }
    Ok(())
}

pub fn read_sealed(dir: &Path, name: &str) -> Result<Vec<u8>, String> {
    std::fs::read(sealed_path(dir, name)).map_err(|e| format!("read sealed {name}: {e}"))
}
