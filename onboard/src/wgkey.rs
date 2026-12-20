//! WireGuard keypair generated on the box. Private key never leaves the box.

use base64::{engine::general_purpose::STANDARD as B64, Engine};
use rand::RngCore;
use x25519_dalek::{PublicKey, StaticSecret};

#[derive(Clone)]
pub struct WgKeypair {
    pub private_b64: String,
    pub public_b64: String,
}

pub fn generate() -> WgKeypair {
    let mut bytes = [0u8; 32];
    rand::rngs::OsRng.fill_bytes(&mut bytes);
    // Clamp as WireGuard / RFC 7748.
    bytes[0] &= 248;
    bytes[31] &= 127;
    bytes[31] |= 64;
    let secret = StaticSecret::from(bytes);
    let public = PublicKey::from(&secret);
    WgKeypair {
        private_b64: B64.encode(secret.to_bytes()),
        public_b64: B64.encode(public.as_bytes()),
    }
}

pub fn public_from_private(private_b64: &str) -> Result<String, String> {
    let raw = B64.decode(private_b64.trim()).map_err(|e| format!("wg private: {e}"))?;
    let arr: [u8; 32] = raw.try_into().map_err(|_| "wg private is not 32 bytes".to_string())?;
    let secret = StaticSecret::from(arr);
    Ok(B64.encode(PublicKey::from(&secret).as_bytes()))
}

/// Insert the on-box PrivateKey into pack config that must not carry it.
pub fn assemble_config(pack_text: &str, private_b64: &str) -> Result<String, String> {
    if pack_text.to_ascii_lowercase().contains("privatekey") {
        return Err("bootstrap pack carries box WireGuard PrivateKey".into());
    }
    let mut out = String::new();
    let mut inserted = false;
    for line in pack_text.lines() {
        out.push_str(line);
        out.push('\n');
        if !inserted && line.trim().eq_ignore_ascii_case("[Interface]") {
            out.push_str("PrivateKey = ");
            out.push_str(private_b64.trim());
            out.push('\n');
            inserted = true;
        }
    }
    if !inserted {
        return Err("wireguard config_text has no [Interface] section".into());
    }
    Ok(out)
}

pub fn handshake_nonzero(wg_output: &str) -> bool {
    handshake_nonzero_for(wg_output, None)
}

/// Hub peer public key from pack `config_text` (`PublicKey = …` under `[Peer]`).
pub fn hub_pubkey_from_config(config_text: &str) -> Option<String> {
    let mut in_peer = false;
    for line in config_text.lines() {
        let t = line.trim();
        if t.eq_ignore_ascii_case("[Peer]") {
            in_peer = true;
            continue;
        }
        if t.starts_with('[') {
            in_peer = false;
            continue;
        }
        if in_peer {
            let lower = t.to_ascii_lowercase();
            if lower.starts_with("publickey") {
                if let Some((_, v)) = t.split_once('=') {
                    let key = v.trim();
                    if !key.is_empty() {
                        return Some(key.to_string());
                    }
                }
            }
        }
    }
    None
}

/// Non-zero latest handshake. If `hub_pubkey` is set, only that peer counts.
pub fn handshake_nonzero_for(wg_output: &str, hub_pubkey: Option<&str>) -> bool {
    wg_output.lines().any(|line| {
        let mut parts = line.split_whitespace();
        let peer = parts.next();
        let ts_ok = matches!(parts.next(), Some(ts) if ts != "0" && !ts.is_empty());
        if !ts_ok {
            return false;
        }
        match hub_pubkey {
            Some(h) if !h.is_empty() => peer == Some(h),
            _ => true,
        }
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn generated_keys_are_base64_32() {
        let k = generate();
        assert_eq!(B64.decode(&k.private_b64).unwrap().len(), 32);
        assert_eq!(public_from_private(&k.private_b64).unwrap(), k.public_b64);
    }

    #[test]
    fn assemble_refuses_pack_private_key() {
        let e = assemble_config("[Interface]\nPrivateKey = X\n", "abc").unwrap_err();
        assert!(e.contains("PrivateKey"), "{e}");
    }

    #[test]
    fn assemble_inserts_local_private_key() {
        let cfg = assemble_config("[Interface]\nAddress = 10.96.0.2/32\n", "PRIV").unwrap();
        assert!(cfg.contains("PrivateKey = PRIV"));
        assert!(cfg.contains("Address = 10.96.0.2/32"));
    }

    #[test]
    fn handshake_zero_is_not_ready() {
        assert!(!handshake_nonzero("peer=\t0\n"));
        assert!(handshake_nonzero("peer=\t1710000000\n"));
    }

    #[test]
    fn handshake_requires_hub_peer_when_known() {
        // `wg show … latest-handshakes`: "<pubkey>\\t<unix>"; pubkey includes '='.
        let out = "otherkey=\t1710000000\nhubkey=\t0\n";
        assert!(handshake_nonzero(out));
        assert!(!handshake_nonzero_for(out, Some("hubkey=")));
        assert!(handshake_nonzero_for("hubkey=\t1710000000\n", Some("hubkey=")));
        let cfg = "[Interface]\nAddress = 10.96.0.2/32\n\n[Peer]\nPublicKey = hubkey=\nEndpoint = h:51820\n";
        assert_eq!(hub_pubkey_from_config(cfg).as_deref(), Some("hubkey="));
    }
}
