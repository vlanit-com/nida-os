# vlanit-onboard

Rust client: portal enrol (code + MAC) and thin bootstrap (WG + agent).  
Product spec lives in **pbx-box-standard**  
`openspec/changes/box-onboard-client-mac-trust/` (Feature #1342, Task #1345).

## Build in container

```bash
# once: local toolchain image
docker build -f scripts/Dockerfile.rust -t vlanit-rust:1.85 .

# release binary → onboard/bin/vlanit-onboard
./scripts/build-onboard.sh

# unit tests inside the same image
./scripts/build-onboard.sh test
```

Env overrides:

| Variable | Default | Meaning |
|----------|---------|---------|
| `VLANIT_RUST_LOCAL_IMAGE` | `vlanit-rust:1.85` | Image from `Dockerfile.rust` |
| `VLANIT_RUST_IMAGE` | `rust:1.85-bookworm` | Fallback official image |

ISO `Dockerfile.build` stays separate (mmdebstrap + apt cargo for TUI).  
Onboard CI/dev builds use this thin Rust image so the toolchain is pinned and repeatable.
