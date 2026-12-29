# nida-onboard

Rust client on **Nida Edge** (Nida OS): portal enrol (code + MAC) and thin
bootstrap (WireGuard + agent) over ordinary HTTPS, then the day-2
desired-state pull loop. Product spec lives in **pbx-box-standard**
`openspec/changes/box-onboard-client-mac-trust/` (Feature #1342, Task #1345).

## Commands

```bash
nida-onboard mac                                   # auto MAC; asks if several UP NICs on a tty
nida-onboard connect [--portal-url URL]            # ask portal, show code, wait for Connect
nida-onboard enrol --box-name NAME --code XXXX-XXXX-XXXX \
    [--portal-url URL] [--iface eth1] [--loop]
nida-onboard bootstrap                             # retry pack apply, keeps the enrol token
nida-onboard day2 [--loop]                         # one poll, or the 300 s loop with --loop
nida-onboard render-ui [--box-name BOUND_NAME]     # enrol screen HTML (Nida dark tokens)
nida-onboard skip                                  # write /etc/nida/onboard/skipped
nida-onboard unskip                                # clear the skip marker
```

`NIDA_ONBOARD_LANG=ru` draws the enrol screen in Russian. Day-2 reads the
portal interval from `doc.agent.poll_interval_seconds`. After the pack
arrives, `portal-signing-keys.json` is written next to `state.json`.
Portal key pin is optional: with a pinned key the signature is checked;
with no key the document is accepted on the box token. Create
`/etc/nida/onboard/portal-key-required` or set `NIDA_PORTAL_KEY_REQUIRED=1`
to reject documents when no key is pinned.

MAC: default-route NIC with a MAC, else the next default route, else the
first UP non-loopback NIC. On a terminal with several UP NICs, `mac` and
`enrol` ask which one. `--iface` skips the question. Without a terminal
the automatic default stays.

Portal URL order: `--portal-url`, `NIDA_PORTAL_URL`,
`/etc/nida/onboard/portal-url`, then `https://portal.nida.ae/`.

After install the operator command is `sudo nida-onboard`. The binary
is `/opt/nida/nida-onboard`; `/usr/local/sbin/nida-onboard` points at
that file. Portal shows the box name together with the one-time code.
Enrol must send that same name:

```bash
sudo nida-onboard enrol --box-name NAME --code XXXX-XXXX-XXXX
```

`NAME` is the name from the portal screen (shape like `nidaq01`). Copy
it; do not choose a new name. If `--box-name` is omitted and the
command runs in a terminal, the client asks for the name shown by
Nida Portal. Without a terminal, `--box-name` is required.

systemd units (trust stays interactive; bootstrap and day-2 are the units):

```
rootfs/nida-onboard-bootstrap.service   # nida-onboard bootstrap
rootfs/nida-onboard-day2.service        # nida-onboard day2 --loop
```
The units expect the binary at `/opt/nida/nida-onboard`. Debian ISO
(`make iso`) builds the glibc client, copies it into the golden rootfs,
and enables the systemd units. Alpine ISO (`make iso-alpine`) builds
the musl client (`scripts/build-onboard-musl.sh` →
`onboard/bin/nida-onboard-musl`), copies it to the same path, and
enables OpenRC `nida-onboard-bootstrap` and `nida-onboard-day2`.
They stay idle until `state.json` exists.

Installer screen **Портал** defaults to skip (`portal.skip: yes` in
autoinstall / `install-config.json`). Skip writes
`/etc/nida/onboard/skipped`. Choose «Настроить после установки» to
leave enrol for first boot: `sudo nida-onboard mac`, then
`sudo nida-onboard enrol --box-name NAME --code XXXX-XXXX-XXXX`.
Successful enrol clears the skip marker.
Alpine ISO ships a musl build of the same client, not the Debian glibc
binary. Operator steps with screenshots: [`docs/onboard.md`](../docs/onboard.md)
(English: [`docs/onboard.en.md`](../docs/onboard.en.md)).


State lives in `/etc/nida/onboard/` (`state.json`, 0600; override with
`NIDA_ONBOARD_DIR`, legacy `VLANIT_ONBOARD_DIR` is still read for one
release). The legacy `/etc/nida/portal_box_token` /
`/etc/vlanit/portal_box_token` token files remain readable during cutover.
The box name is shown by Nida Portal together with the one-time code.
Enrol sends that same name (`--box-name`). The operator copies the name
the portal already chose and does not pick a new name. The enrol HTML
screen still shows the bound name read-only.

## Build in container

```bash
# once: local toolchain image
docker build -f scripts/Dockerfile.rust -t nida-rust:1.85 .

# release binary → onboard/bin/nida-onboard
./scripts/build-onboard.sh

# unit tests inside the same image
./scripts/build-onboard.sh test
```

Env overrides:

| Variable | Default | Meaning |
|----------|---------|---------|
| `NIDA_RUST_LOCAL_IMAGE` | `nida-rust:1.85` | Image from `Dockerfile.rust` |
| `NIDA_RUST_IMAGE` | `rust:1.85-bookworm` | Fallback official image |
| `VLANIT_RUST_LOCAL_IMAGE` / `VLANIT_RUST_IMAGE` | (none) | Legacy fallback, one release |

ISO `Dockerfile.build` stays separate (mmdebstrap + apt cargo for TUI).
Onboard CI/dev builds use this thin Rust image so the toolchain is pinned
and repeatable.

## Build musl (follows Alpine OS image)

Debian keeps the glibc binary. Alpine native musl is a separate artifact.
`make iso-alpine` builds it and copies it into the Alpine golden rootfs:

```bash
# musl binary → onboard/bin/nida-onboard-musl
./scripts/build-onboard-musl.sh

# crate tests on the musl toolchain
./scripts/build-onboard-musl.sh test
```

The musl build uses the same Alpine branch as the OS image:
`NIDA_ALPINE_IMAGE` (default `alpine:3.25`). If
`rust:1.85-alpine<major.minor>` exists for that branch, the script uses
it and installs `musl-dev` so `ring` can compile. If no matching official
Rust image exists, the script installs distro `rust`/`cargo`/`musl-dev`
inside `NIDA_ALPINE_IMAGE` and requires rustc >= 1.85. Override the
builder with `NIDA_ONBOARD_MUSL_IMAGE`. `./scripts/build-onboard.sh`
still writes `onboard/bin/nida-onboard`. Alpine ISO scripts default pin
is `alpine:3.25`. `make iso-alpine` copies the musl binary to
`/opt/nida/nida-onboard` in the Alpine golden rootfs.

## Tests

```bash
./scripts/build-onboard.sh test
./scripts/build-onboard-musl.sh test
bash tests/unit/test-onboard-install.sh
bash tests/unit/test-config-json.sh
```

Portal suite, from the pbx-box-standard checkout, on Postgres 17:

```bash
PORTAL_TEST_PG='postgresql+psycopg://USER@HOST:PORT/postgres' \
  pytest -q tests/test_box_mac_1343.py tests/test_box_bootstrap_1344.py tests/test_box_enrol.py
```
