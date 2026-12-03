//! vlanit-onboard: enrol + thin bootstrap (scaffold).
//! Behaviour lands with Feature vlanitcom/pbx-box-standard#1342 / Task #1345.
//! OpenSpec: pbx-box-standard `openspec/changes/box-onboard-client-mac-trust/`.

fn main() {
    eprintln!(
        "vlanit-onboard: scaffold only (build via scripts/build-onboard.sh). \
         Enrol/bootstrap not implemented in this binary yet."
    );
    std::process::exit(2);
}

#[cfg(test)]
mod tests {
    #[test]
    fn crate_links() {
        assert_eq!(env!("CARGO_PKG_NAME"), "vlanit-onboard");
    }
}
