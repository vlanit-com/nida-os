# Connect Nida Edge to Nida Portal

The `nida-onboard` client ships in the Debian ISO (glibc) and the Alpine
ISO (musl). The binary is `/opt/nida/nida-onboard`. After install the
command is `sudo nida-onboard`.

Main path: the Edge creates its own WireGuard key, asks the portal, and
shows model, serial number, and a code. The code lasts 15 minutes and
works once. On the portal a person checks those three values and taps
**Connect**. The private key never leaves the device.

```bash
sudo nida-onboard connect
```

If the installer did not skip the portal, `nida-onboard-connect` runs
the same command on first boot.

The older enrol path below (portal code, box name, MAC) stays while a
site still connects that way. The portal chooses the name: copy it; do
not pick a new one.

Nida Portal: https://portal.nida.ae/  
Add page: https://portal.nida.ae/add  
OS install: [`installation.md`](installation.md). Wizard gallery:
[`gui-installer.md`](gui-installer.md). Russian field guide:
[`onboard.md`](onboard.md).

Connect screenshots below come from a lab QEMU Edge and the lab portal
`/add` pages. Live codes on those images are masked as `XXXX XXXX`.
Installer screenshots are the current wizard with the default English
language. If Russian is chosen, the same screens read **Пропустить**,
**Настроить после установки**, and **Подтверждение**; the
confirm summary then shows `Язык:` and the TPM 2.0 line in Russian.
MAC and old enrol CLI shots are from a test Edge.

## What you need

- Installed Nida OS with the portal client (Debian ISO or Alpine ISO).
- Root or `sudo` on the device. After install: `sudo nida-onboard`.
- Nida Portal address. Default `https://portal.nida.ae/`. Another
  address is set in the installer or with `connect --portal-url`.
- For the new path: the Edge screen, and a person at the portal who
  taps **Connect**. The on-screen code lasts 15 minutes and works once.
- For old enrol: a 24-hour portal code, the name from that same screen,
  and the NIC MAC. Enrol must send the same name the portal showed with
  the code.

## 1. Portal screen during install

The default is **Skip** (**Пропустить** in Russian). Install then does
not wait for a code and writes `/etc/nida/onboard/skipped`.

![Portal screen: skip](onboard/shots/01-installer-portal-skip.png)

To leave connect for first boot, choose **Set up after the installation**
(**Настроить после установки** in Russian). The address field already holds
`https://portal.nida.ae/`. You can replace it with another portal.

![Portal screen: set up after the installation](onboard/shots/02-installer-portal-later.png)

Check and confirm shows the choice, the language, and TPM 2.0.

![Confirm: portal after install](onboard/shots/03-installer-confirm.png)

Autoinstall without a `portal` section also skips this step.
`portal.skip: no` leaves connect for first boot.

On first boot the Edge console shows the connect screen. You can also
start it later:

```bash
sudo nida-onboard unskip
sudo nida-onboard connect
```

## 2. Read the Edge screen

Leave the Edge on. The console shows model, serial, and the code:

```text
NIDA EDGE

Connect this edge
Model: …
Serial: …
Code: XXXX XXXX
Open https://portal.nida.ae/add and type the code
```

![Edge console: model, serial, and masked code](onboard/shots/en-02-edge-console.png)

Keep this screen in view. The person at the portal compares model,
serial, and code before tapping **Connect**.

If the code expires, the Edge prints a new one. Wait for the new code
and use that. If the person taps **This is not my edge**, the Edge asks
the portal again.

On this lab guest the serial line is `—` because QEMU has no hardware
serial. A field device shows the serial from the chassis.

The lab shot uses the lab portal address. Field devices open
`https://portal.nida.ae/add`.

## 3. Open `/add` and type the code

On a phone or laptop open https://portal.nida.ae/add.

Scan the QR if the page has a camera, or type the code and tap
**Continue**. The field placeholder is `XXXX XXXX`.

![Portal /add: type the Edge code](onboard/shots/en-01-portal-add.png)

## 4. Sign in

Sign in to Nida Portal. The code stays with the page, and you return
here after sign-in.

![Sign in to connect the edge; code masked](onboard/shots/en-03-portal-signin.png)

Use your own account. Keep the password and the authenticator code out
of chat, tickets, and photos.

## 5. Check the Edge and tap Connect

The portal shows:

- the code from the Edge screen
- the Edge model
- the end of the serial number, when the Edge sent a serial

Compare those values with the Edge in front of you. Tap **Connect**
only when they match.

![Connect confirm: model and masked code](onboard/shots/en-04-portal-confirm.png)

If this is the wrong device, tap **This is not my edge**. The Edge then
asks the portal again.

After **Connect**, the Edge brings up `wg-box` and continues first-boot
setup. The portal page follows the Edge until the phone system is ready.

## 6. Read the MAC (old enrol)

Old enrol still needs the MAC. After boot, open the console or SSH:

```bash
sudo nida-onboard mac
```

The first line is the MAC the client will send. That is the default-route
NIC. If it has no MAC, the client uses the next default route, otherwise
the first UP NIC. Later lines: NIC name, MAC, whether it is up.

![nida-onboard mac](onboard/shots/04-mac.png)

If more than one UP NIC has a MAC and the command runs in a terminal,
the client asks for the NIC number. Empty input keeps the default NIC.
On the shot the second NIC is chosen, so the first line becomes its MAC.
`--iface` sets the NIC without the question. Without a terminal the
client does not ask.

![NIC choice and MAC](onboard/shots/04b-mac-choice.png)

The prompt on this shot is Russian because that test box used a Russian
locale. The MAC lines themselves stay the same.

## 7. Get an enrol code in Nida Portal

Open https://portal.nida.ae/, then **Box monitoring** and the
**Connect a box** card. Enter the MAC from the device and take the
code. The portal shows the box name with the one-time code. The code is
shown once: pass the name and the code at once to the person at the
Nida Edge. Copy the name as the portal chose it.

## 8. Connect with old enrol

If install skipped the portal, clear the marker first:

```bash
sudo nida-onboard unskip
```

Then enrol. Copy the name Nida Portal showed with the code and pass it
in `--box-name`. Enrol must send the same name as the portal screen.

```bash
sudo nida-onboard enrol --box-name NAME --code XXXX-XXXX-XXXX
```

`NAME` is the name from the portal screen, for example `nidaq01`.

If `--box-name` is omitted and the command runs in a terminal, the
client asks for the name shown by Nida Portal. Without a terminal,
`--box-name` is required.

The portal address is already in `/etc/nida/onboard/portal-url`. If that
file is missing, the client uses `https://portal.nida.ae/`. Another
address:

```bash
sudo nida-onboard enrol --portal-url https://portal.example --box-name NAME --code XXXX-XXXX-XXXX
```

Success looks like this:

```text
nida-onboard: enrolled nidaq01 and bootstrap-ready
```

![unskip and enrol commands](onboard/shots/06-enrol-cli.png)

The client can draw the enrol screen:

```bash
sudo nida-onboard render-ui --box-name nidaq01
```

![English enrol screen; code masked](onboard/shots/en-05-enrol-ui.png)

The working path on the device is the command line: `enrol` reads the
MAC itself and sends it with the code and the name from the portal
screen. The HTML name field is read-only.

## 9. Check that the device is on Nida Portal

After a successful connect or enrol, the client fetches the first-boot
pack from the same HTTPS origin, brings up `wg-box`, and starts polling
settings. If the portal returns an absolute pack address inside the
tunnel, the client still uses the path and talks to the enrol origin.
The WireGuard private key is created on the box; only `wg_pubkey` goes
to the portal. The portal card becomes ready only after a report with
step `trust`. A later boot must not leave `nida-onboard-bootstrap` in
activating.

After the first successful setup the pack is stored in
`/etc/nida/onboard/bootstrap-pack.json`. The next boot brings up
`wg-box` from that file and does not ask the portal for the pack. If
the portal is down then, `nida-onboard-bootstrap` does not fail and the
system does not become degraded. While the pack has not arrived,
`nida-onboard-day2 --loop` waits in the same process and does not
restart every 10 seconds. The portal receives `applied` only after the
settings are applied in the PBX. Until the client can apply a day-2
document in the PBX, it writes `desired-state.json` and reports
`failed`, not `applied`.

Do not issue production enrol codes for Nida OS 1.4.12 until #3052 and
the portal change `remediate-onboard-pack-review` are done. Lab and
staging portals may be used to try the client. Do not merge portal PR
#3042 into this contour. Do not enable `PORTAL_ENROL_MAC`.

The box token and the WG private key are sealed in TPM 2.0. On the new
path the `poll` secret is sealed too: `question.json` does not hold it;
`ask_secret.sealed` does. The token from the `connected` reply goes
straight into `box_token.sealed`; it is not in `connect-answer.json`.
`/etc/nida/onboard/state.json` has no raw token. If `/etc/nida/tpm.json`
says `usable=false` or unseal fails, the client does not write secrets
in the clear and does not talk to the portal with a token or secret
from disk. A normal reboot of the same machine must still unseal. PCR
binding is off in this version: the PCR set is not chosen, and the lab
check is not done. After TPM clear or module replacement, run
`connect` or enrol again.

```bash
sudo nida-doctor
sudo nida-onboard day2
ip -br link show wg-box
# Debian
systemctl is-enabled nida-onboard-bootstrap nida-onboard-day2
# Alpine
rc-update show default | grep nida-onboard
```

![Checks after connect](onboard/shots/07-ready.png)

The services are enabled in the image and wait for
`/etc/nida/onboard/state.json`. If first-boot setup did not finish:

```bash
sudo nida-onboard bootstrap
```

On the portal **Connect a box** card the status changes when the device
reports setup progress. The line “first settings pull is still waiting”
means first-boot setup is ready and the portal has not yet marked the
first settings poll. Then run `sudo nida-onboard day2` and refresh the
page.

## If connect does not finish

| What you see | What to do |
|---|---|
| `nida-onboard mac` does not show the needed NIC | Check the cable and `ip link`, then `--iface` |
| Several NICs, another one is needed | In a terminal pick the number, or pass `--iface` |
| Portal rejected the MAC | Compare the portal MAC with the first line of `nida-onboard mac` |
| Portal rejected the name | Compare the portal screen name with `--box-name` |
| No `--box-name` and no terminal | Repeat `enrol` with the name from the portal screen |
| Enrol code already used or expired | On the portal tap **Make a new code** |
| Install skipped the portal | `sudo nida-onboard unskip`, then `connect` |
| Code on the Edge expired | Wait: the Edge shows a new code |
| `/add` says no Edge is asking | Read the code again from the current Edge screen |
| Model or serial does not match | Tap **This is not my edge** and check the device in front of you |
| No `wg-box` after `bootstrap-ready` | `sudo nida-onboard bootstrap` |

Keep codes, passwords, and authenticator seeds out of chat and logs.

## What this client does not do

The box name is not changed on the device: the portal issues it, shape
`^[a-z]{3,6}[0-9]{2}$`. The operator copies that name into `enrol` and
does not pick a new name. On Alpine the bootstrap and day-2 services
are OpenRC `nida-onboard-bootstrap` and `nida-onboard-day2`.
