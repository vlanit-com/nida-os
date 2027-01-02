# Check an installed Nida OS box before production

> Current for version **1.4.13** (Debian 13 and Alpine 3.25) · Updated: 2026-12-30

Russian how-to: [prod-check-guide.md](prod-check-guide.md).
HTML: [English page](https://htmlpreview.github.io/?https://github.com/vlanit-com/nida-os/blob/master/docs/prod-check-html/en.html). Repository files: [prod-check-html/en.html](prod-check-html/en.html).

Script: [prod-readiness-check.sh](https://raw.githubusercontent.com/wiki/vlanit-com/nida-os/prod-readiness-check.sh). Repository copy: [`scripts/prod-readiness-check.sh`](../scripts/prod-readiness-check.sh).

Use this page after Nida OS is already installed and you need to decide whether this box can go into service. The script `prod-readiness-check.sh` records services, security, disks, and the portal, writes results to `--out`, and builds a report. The script is not in the ISO. It does not install packages. It does not check the installer or a live USB boot.

Order: download and verify the script, choose `--out`, run `auto`, close the three manual tests, read the verdict. Run carrier calls, disk removal, portal connection, power-cut, update with rollback, backup, and soak separately when those scenarios are part of the decision for this box.

Do not install packages on the box under test. That changes the image you are accepting. Keep SIP phones and SIPp on the laptop.

The commands below were checked against the script. This sequence was not run on a live installed Nida OS box while the page was written. Run destructive branches on a test box first.

The script UI is English by default. Pass `--lang ru` or set `PROD_CHECK_LANG=ru` for Russian. After the first `--lang` choice, the script stores the language in `--out/lang` and later runs against the same `--out` keep it.

## 1. Download the script and check the hash

Download the file: [prod-readiness-check.sh](https://raw.githubusercontent.com/wiki/vlanit-com/nida-os/prod-readiness-check.sh).

On a laptop with network access:

```bash
curl -fsSL https://raw.githubusercontent.com/wiki/vlanit-com/nida-os/prod-readiness-check.sh -o prod-readiness-check.sh
echo "b678e97d28c1328a474bfa911f5b1a1af2345c48ce1f86e20bf863c51e6aa244  prod-readiness-check.sh" | sha256sum -c
```

The second command must print `prod-readiness-check.sh: OK`. If the hash does not match, do not copy the file to the box. Download it again.

![Download the script and check SHA256](images/prod-check-1.4.13/en/01-download-and-hash.png)

Laptop run. After `sha256sum -c` the line should read `prod-readiness-check.sh: OK`.

Copy the verified file to the box. Replace the login and address in the form `USER@IP`, for example `admin@192.168.1.10`. GitHub wiki treats `<user>` as HTML, so the commands use `USER` and `IP`.

```bash
scp prod-readiness-check.sh USER@IP:/tmp/
```

## 2. Choose the `--out` directory

Every subcommand writes to one directory. The default is `./prod-readiness` relative to the current folder. For acceptance, set the path explicitly and use the same path on every run. Otherwise the results split across directories.

For a short baseline check with no reboots, a directory on the box is enough:

```bash
--out /tmp/prod-check
```

If you will run `powercut`, `mirror`, `portal`, or `rollback`, put `--out` on a mounted USB from the start and keep a copy of the report on the laptop. `nida-rollback` rolls back the root subvolume. Files that appeared in `/tmp` and `/home` after the snapshot disappear. `rollback` refuses to start if `--out` is on the root filesystem, in `/var/log`, under `/var/spool/mikopbx`, or on tmpfs.

Mount the USB first. Check the partition with `lsblk`. Example:

```bash
sudo mkdir -p /mnt/usb-bak
sudo mount /dev/sdX1 /mnt/usb-bak
```

`--out` on the USB:

```bash
--out /mnt/usb-bak/prod-check
```

If the path starts with `/mnt/` or `/media/`, the script uses `findmnt` to confirm that the path is a mounted volume, not the root filesystem. If the mount is missing, it prints that the USB is not mounted, exits with code `3`, and does not write the report to the root disk. After a reboot, mount the USB at the same point, then run the script.

![--out directory on a mounted USB](images/prod-check-1.4.13/en/05-out-on-usb.png)

Example. Check that the USB mount point is visible in `lsblk` and that `--out` points inside that mount. `/tmp` is lost after `rollback`.

`PROD_CHECK_OUT` sets the same directory as `--out`. If both are set, `--out` wins.

Run `auto` into the same `--out` before the first `powercut`. When `auto` finds raid1, it creates `mirror.expected`. Without that file, the power series cannot detect a missing mirror the way it is designed to.

## 3. Run the automatic checks on the box

You need SSH as a user with `sudo` and a terminal (`ssh -t`). The `auto` subcommand requires root. Without `sudo` the script prints `subcommand auto requires root (run with sudo)` and exits with code `1`.

From the laptop:

```bash
ssh -t USER@IP 'sudo bash /tmp/prod-readiness-check.sh auto --out /tmp/prod-check'
```

On a mirrored box, add `--expect-mirror`. Missing raid1 then gives `FAIL` on `mirror.layout`. Without the flag, the same `FAIL` appears if `--out` already contains `mirror.expected`. A degraded mirror (non-empty `lv_health_status`, for example `partial` with one disk missing) gives `FAIL` even without the flag. On a single-disk box without that file and without the flag, the row gets `SKIP`.

```bash
ssh -t USER@IP 'sudo bash /tmp/prod-readiness-check.sh auto --expect-mirror --out /tmp/prod-check'
```

`auto` reads system state, runs `nida-doctor`, collects `nida-debug`, and writes check rows. This subcommand does not change OS configuration. The three manual tests (`voice.test-call`, `voice.aes-gcm-call`, `sec.ssh-login`) stay `PENDING` until you mark them. Exit code `1` is set only on `FAIL`. Open manual tests do not change the exit code.

The end of the output has the `Verdict:` line and the paths to `report.md` and `report.json`.

![auto run on an installed box](images/prod-check-1.4.13/en/02-auto-run.png)

Sample output, not a live-box capture. Statuses in square brackets and the verdict at the end.

To answer in the terminal immediately after the automatic checks:

```bash
ssh -t USER@IP 'sudo bash /tmp/prod-readiness-check.sh auto --interactive --out /tmp/prod-check'
```

`-i` is the same as `--interactive`. Without a terminal the script does not ask interactive questions and leaves the manual items `PENDING`. A later `auto` does not clear marks already written by `mark`.

## 4. Close the three manual tests

The script does not place calls and does not log in over SSH. Do the checks on the box, then mark the result.

**Test call (`voice.test-call`).** Create two internal numbers, for example 101 and 102, on two devices. Call from one to the other. Voice must be heard in both directions. The call must appear in the PBX web CDR.

**AES-GCM call (`voice.aes-gcm-call`).** On one device, put AES-GCM first in the SRTP cipher list. Call the second number. You need two-way audio. This call must not produce `Could not set SRTP policies` in the PBX logs. If there is no audio, mark `no`. Historical log lines during `auto` give `WARN`. This call is the deciding check.

**SSH login (`sec.ssh-login`).** From the laptop, log in to the box as a normal user. The login must succeed. Root SSH login is rejected by the system. `auto` already checks that (`sec.root-ssh`).

You can mark the tests without running `auto` again. Pass the same `--out`:

```bash
ssh -t USER@IP 'sudo bash /tmp/prod-readiness-check.sh mark voice.test-call ok "call 101-102, two-way audio, CDR row" --out /tmp/prod-check'
ssh -t USER@IP 'sudo bash /tmp/prod-readiness-check.sh mark voice.aes-gcm-call ok "AES-GCM first, two-way audio" --out /tmp/prod-check'
ssh -t USER@IP 'sudo bash /tmp/prod-readiness-check.sh mark sec.ssh-login ok "login from the laptop succeeded" --out /tmp/prod-check'
```

![Mark the manual tests with mark](images/prod-check-1.4.13/en/04-mark-manual.png)

Sample output. Check that `voice.test-call`, `voice.aes-gcm-call`, and `sec.ssh-login` are `OK` and that the `PENDING` rows are gone.

Instead of `ok` you can pass `no` or `skip` and a comment. Russian synonyms `ок`, `нет`, and `пропуск` are also accepted. `mark ... no` writes `FAIL`. `mark` rebuilds the report afterwards. `mark`, `report`, and `soak-eval` do not require root. If `sudo auto` created `--out`, writing to that directory usually still needs `sudo`.

After the marks, download the report directory:

```bash
scp -r USER@IP:/tmp/prod-check ./prod-check-report
```

## 5. Read the report and decide

Open `report.md` in `--out`. The top of the file is the **verdict for executed checks**. Below that are the group summary and a table of rows with ID, status, and details. The same summary is in `report.json` (`verdict`, `passed`, `counts`, `not_run_scenarios`, `items`). `results.tsv` stores accumulated marks. Each subcommand updates its own IDs.

![Verdict in report.md](images/prod-check-1.4.13/en/03-report-verdict.png)

The report should show the verdict line and the list of scenarios that have not been run yet.

How to read the verdict:

- `FAIL: checks failed (...)`: at least one executed check failed. Script exit code `1`. Do not accept the box for production in this state. Do not close the failed item with `mark ok`. Keep the `--out` directory and, if needed, `nida-debug.tar.gz`.
- `MANUAL TESTS NEED CONFIRMATION (...)`: no `FAIL`, but a call or SSH login is still open. Return to step 4.
- `UNFINISHED TESTS (...)`: the baseline manual tests are closed and there is no `FAIL`, but a run is still open (`soak` in progress, call after OTA not confirmed, `powercut` series not finished). Finish the scenario, or record explicitly that it is outside this decision.
- `All executed checks on the installed OS passed`: among the checks that ran there is no `FAIL` and no `PENDING`. This is a field check of the box. The full build-acceptance form lives in the repository. Open **Scenarios that have not been run on this box yet** in the report. If it lists `soak`, power-cut, OTA, rollback, backup, carrier calls, `mirror`, or `portal`, those scenarios were not run on this box.

`WARN` does not set exit code `1`. Review the note in the Details column and the evidence files: `doctor.json`, `doctor-failures.txt`, `ss-tulpn.txt`, `nft-ruleset.txt`, `lvs.txt`, `podman-images.txt`, `btrfs-device-stats.txt`, `nida-debug.tar.gz`. After you review them you can run `report` again:

```bash
ssh -t USER@IP 'sudo bash /tmp/prod-readiness-check.sh report --out /tmp/prod-check'
```

`report` does not change OS state. Rebuild the report if you edited `results.tsv` by hand.

## 6. Extra scenarios on the same box

Run these when the decision for the box needs more than the baseline check. Pass the same `--out` in every command. Every subcommand below except `mark`, `soak-eval`, and `report` requires root. Before running `nida-doctor`, the `powercut`, `ota`, `post-rollback`, and `restore-data` subcommands wait up to 5 minutes for the PBX web UI and for `nida-atc-password-heal` to finish. On 1.4.13, heal does not rerun after a PBX restart, and PBX database permissions stay open. In that case `ota`, `backup`, and `restore-data` restart heal themselves and record `WARN` in `svc.heal-rerun`.

### Calls through the carrier (`voice.trunk-in`, `voice.trunk-out`)

Add the carrier trunk in the PBX and set up inbound and outbound routes. You need an external phone, such as a mobile. Call the PBX number from it, then call the external phone from an internal number. Both calls need two-way audio. Mark each call separately:

```bash
sudo bash /tmp/prod-readiness-check.sh mark voice.trunk-in ok "incoming from mobile, two-way audio" --out /mnt/usb-bak/prod-check
sudo bash /tmp/prod-readiness-check.sh mark voice.trunk-out ok "outgoing to mobile, two-way audio" --out /mnt/usb-bak/prod-check
```

An unmarked call stays in the list of scenarios not run. If the site has no trunk, mark `skip` and give the reason.

### Removing mirror disks (`mirror`)

Remove and return disks only when the box is shut down and unplugged. Run the same command at every step. The script picks the step from the mirror state:

```bash
sudo bash /tmp/prod-readiness-check.sh mirror --out /mnt/usb-bak/prod-check
```

1. Run `mirror` with a healthy, fully synced mirror.
2. Shut the box down, remove the first disk, boot, and run `mirror`. The script waits up to 5 minutes for the PBX and writes `mirror.disk1-boot`.
3. Make a call and mark the result: `mark mirror.disk1-call ok`. With `--interactive` the script asks right away.
4. Shut the box down, put the disk back, boot, and run `mirror`. While syncing, `mirror.disk1-sync` stays `PENDING`. Run the command again later.
5. Repeat steps 2–4 for the second disk. Mark the call with `mark mirror.disk2-call ok`.

The script tells disks apart by LVM volume UUID, so changing `/dev/sdX` names do not matter. The result is in `mirror.summary`. Do not run `auto` while a disk is out: the degraded mirror gives `FAIL` in `mirror.layout`. If the box does not boot without a disk, put the disk back and record `mark mirror.disk1-boot no` (or `disk2`). This stops the scenario. To retry, use a new `--out`.

### Portal connection (`portal`)

Connection needs TPM 2.0. Use the production portal only with the owner's permission. At each step run:

```bash
sudo bash /tmp/prod-readiness-check.sh portal --out /mnt/usb-bak/prod-check
```

1. Get the connection code. If the box screen does not show it yet, run `sudo nida-onboard connect`. For a test portal add `--portal-url URL`. The command keeps the terminal busy, so run `portal` in a second session.
2. Open `/add` on the portal, compare the model, serial number, and code, and press **Connect**.
3. Wait until the box reports that it is connected, then run `portal`. The script waits up to 5 minutes for the `wg-box` tunnel and writes `portal.connect`. If connecting failed and the row stays `PENDING`, record `mark portal.connect no`.
4. Reboot the box and run `portal` again. The script waits up to 5 minutes for the tunnel to come up by itself and writes `portal.after-reboot`.

`auto` checks the portal signing key and onboarding. Run it after connecting.

### Power cut (`powercut`)

Unplug power between runs. A clean shutdown from the menu is not this scenario. The script does not cut power itself. There is no automatic rollback after filesystem damage. If a cycle gives `FAIL`, stop the series and inspect doctor, Btrfs, and the mirror.

After power-on, wait for the PBX. If `--out` is on USB, mount the USB at the same point first. Then from an SSH session with a terminal:

```bash
sudo bash /tmp/prod-readiness-check.sh powercut --out /mnt/usb-bak/prod-check
```

The default series is 10 cycles (`--cycles 10`). Pass `--cycles` once: later runs reuse the saved number. The script checks `nida-doctor`, Btrfs error counters, PBX activity, and raid1 if a mirror was expected. On cycle 1, the middle cycle, and the last cycle it asks whether you logged into the web UI with the previous password. Answer `ok` or `no`. After any other answer the script asks again. If login fails at first, wait up to 5 minutes for password heal, then answer again.

Without a terminal the web question is not asked. The control cycle gets `WARN` with `web_ok=PENDING`, and the series stays `PENDING`. The same happens if input ends at the question (Ctrl+D). Confirm such a cycle later with `mark powercut.c001 ok`, and the script recalculates `powercut.summary`. `mark` accepts only `ok` or `no` for a cycle, and only while it has `web_ok=PENDING`. A cycle that already failed stays `FAIL`. The summary is written to `powercut.summary`. The counter lives in `powercut.count` inside `--out`. The script also stores the boot ID in `powercut.boot_id`. A second run in the same boot exits with code `1` and does not count a cycle.

`--expect-mirror` also applies to `powercut`: missing raid1 then fails the cycle. A degraded mirror fails the cycle with `mirror=DEGRADED_RAID`.

### PBX update and rollback (`ota`, `rollback`, `post-rollback`)

You need a signed `nida-update-*.tar` package and a `.asc` file next to it. Without `.asc` the script prints `ota: signature file ... is missing` and exits with code `2`. This scenario changes the PBX container image. Calls drop during the update. Do not run `ota` on a production site in business hours without an agreed outage window.

Before you start, check the web UI and place a control call.

```bash
sudo bash /tmp/prod-readiness-check.sh ota /mnt/ota-usb/nida-update-PACKAGE.tar --out /mnt/usb-bak/prod-check
```

The script first substitutes the signature and checks that a bad package is rejected with `GPG-подпись пакета НЕВЕРНА` and that snapshot `pre-update` is not created. This check runs from a temporary copy of `nida-update` and leaves `/var/log/nida-update.log` untouched. Then it runs the stock `nida-update`. After the package summary, type `YES` and press Enter. `nida-update` does not show the prompt. Any other answer cancels the update with exit code `3` and does not record `ota.apply`. Typing `YES` needs a terminal. Without a terminal, pass `--yes` (or `-y`). Without a terminal and without `--yes`, the script stops right away with exit code `3`. A new update clears the results of an earlier rollback.

After a successful update, place a call and mark it:

```bash
sudo bash /tmp/prod-readiness-check.sh mark ota.post-update-call ok "two-way audio, image is new" --out /mnt/usb-bak/prod-check
```

Until the call is marked, `ota.post-update-call` stays `PENDING`.

Rollback reboots the box. `--out` must be on USB. `rollback` refuses to start if `--out` is on the root filesystem, in `/var/log`, under `/var/spool/mikopbx`, or on tmpfs. In that case it exits with code `3` and changes nothing.

```bash
sudo bash /tmp/prod-readiness-check.sh rollback pre-update --out /mnt/usb-bak/prod-check
```

For a label such as `pre-update`, the script picks the latest snapshot with that label. A full name such as `20261230-101500-pre-update` also works. The script checks all four parts of the snapshot (`@`, `@var_log`, `mikopbx-cf`, `mikopbx-storage`) and passes the full name to `nida-rollback`. If the snapshot or any part is missing, `rollback` exits with code `1` and changes nothing. Without a terminal and without `--yes`, `rollback` exits with code `3`. After boot, mount the USB at the same point and run:

```bash
sudo bash /tmp/prod-readiness-check.sh post-rollback --out /mnt/usb-bak/prod-check
```

`post-rollback` works only after `rollback` with the same `--out` and a reboot. Otherwise it exits with code `1` and records nothing. If no new `@.rolled-back-*` subvolume appeared, the rollback did not happen and `ota.rollback-auto` gets `FAIL`.

`post-rollback` compares the current PBX image with the image saved before `ota` and writes `ota.rollback-auto`. The manual check row stays `ota.rollback`. Then check the call and the configuration and mark that ID:

```bash
sudo bash /tmp/prod-readiness-check.sh mark ota.rollback ok "audio present, previous configuration is in place" --out /mnt/usb-bak/prod-check
```

If you run `auto --interactive` again after rollback, the script asks for `ota.rollback-call`. That mark does not close `ota.rollback`. Close `mark ota.rollback`.

If the update failed, the script does not roll back by itself. Read `ota-update.log` and run `rollback` if needed.

### Backup to USB (`backup`)

Mount the USB for writing, check the partition with `lsblk`, then:

```bash
sudo bash /tmp/prod-readiness-check.sh backup /mnt/usb-bak --out /mnt/usb-bak/prod-check
```

The command takes an already mounted directory, not a disk name. The subcommand calls `nida-backup`, checks for `data.tar.zst`, `backup-manifest.json`, and `SHA256SUMS`, and verifies the hashes. `SHA256SUMS` must contain entries for both `data.tar.zst` and `system-etc.tar.zst`. The script ignores the temporary directory paths that `nida-backup` writes there. The PBX must stay active after the backup. If the destination is not a mount point, the script prints a warning: confirm that it is USB. The script writes the backup directory path to `last-backup-dir.txt`.

`nida-backup` stops the PBX while it writes. If the container did not come back, start the service yourself: on Debian `sudo systemctl start mikopbx`, on Alpine `sudo rc-service mikopbx start`.

### Restore data on this same box (`restore-data`)

This command unpacks only `data.tar.zst` onto the current installed system. `system-etc.tar.zst` is not applied: network, SSH, and `fstab` stay as they are. Current PBX data (`cf` and `storage`) is overwritten with the backup. The PBX is stopped and started again. Numbers, history, and settings that are not in the backup disappear.

Run restore on a lab box after your own backup, or when you need to put data back on this same machine.

```bash
sudo bash /tmp/prod-readiness-check.sh restore-data /mnt/usb-bak/nida-backup-HOST-DATE.tar.zst --out /mnt/usb-bak/prod-check
```

The path in the command is the backup directory, not an archive: the name looks like `nida-backup-….tar.zst`, and `data.tar.zst` sits inside it. Take the name from the `backup` output or from `last-backup-dir.txt` in `--out`. Before unpacking, the script checks `SHA256SUMS` again. On mismatch it stops with code `1` and does not touch the PBX. To continue you must type `RESTORE`. Without a terminal, pass `--yes`. Any other input prints `Cancelled` and exits with code `3`.

If `nida-doctor` reports a failure after restore, `backup.restore` gets `FAIL`. After restore, open the PBX web UI: numbers, settings, and call history must match the backup. Check the web admin password against `/etc/nida/atc-admin-password` on the box.

### Long run (`soak`, `soak-eval`)

`soak` writes samples to `soak.csv` and calls `soak-eval` at the end. The default is 72 hours with a 600-second interval. You or SIPp on the laptop create call load. The script does not generate calls.

Background run:

```bash
sudo nohup bash /tmp/prod-readiness-check.sh soak --hours 72 --interval 600 --out /mnt/usb-bak/prod-check > /mnt/usb-bak/prod-check/soak-run.log 2>&1 &
```

`soak` sets `soak.run` to `PENDING` as soon as it starts. While the sample is incomplete, `soak-eval` keeps it `PENDING`. A full run gets `FAIL` if there were nonzero `nida-doctor` codes, interval gaps, growth of service restart counts, available-memory drop of 10% or more, or `/var` fill of 90% or more. Restarts are counted even if the counter was reset, for example by a reboot. On Alpine the restart counter is written as `NA`, and the restart condition does not fire. Log size after the soak is a separate `soak.logs` row with `OK` or `WARN`: more than 300 MiB of journald on Debian, more than 500 MiB of `/var/log` otherwise.

You can run `soak-eval` separately, including on an unfinished sample:

```bash
sudo bash /tmp/prod-readiness-check.sh soak-eval --out /mnt/usb-bak/prod-check
```

If `soak.csv` has fewer than two valid samples, the command exits with code `2`.

## If a command fails

| What you see | What to do |
|---|---|
| `sha256sum` did not print `OK` | Do not copy the file to the box. Download the script again and check the hash. |
| `subcommand … requires root` | Run with `sudo`. |
| `--out … is on the root filesystem; USB is not mounted` | Mount the USB at the same `/mnt/…` or `/media/…` point and repeat the command. |
| `mark: status must be ok, no, or skip` | Pass `ok`, `no`, or `skip`. Russian `ок`, `нет`, and `пропуск` are also accepted. |
| `ota: signature file … is missing` | Put `.asc` next to the `.tar` package. The signature file name is `PACKAGE.tar.asc`. |
| `ota: package not applied; a terminal for YES or --yes is required` | Use `ssh -t` or add `--yes`. |
| `mirror: …`, `post-rollback: …`, or `portal: the box has not rebooted since the previous step` | Do the step the script named last time and reboot the box. |
| `mirror: the same disk was removed again` | Put the disk back and remove the other one. |
| `mirror: start with a healthy, fully synced mirror` | Return both disks and wait for `100.00` in `sudo lvs -o lv_name,sync_percent`. |
| `powercut: the box has not rebooted since cycle …` | The cycle was not counted. Cut power, boot the box, and run `powercut` again. |
| `rollback: snapshot … is missing parts` | Nothing was changed. Check the list with `sudo /opt/nida/nida-snapshot list`. |
| `ota: cancelled by the operator` | The package was not applied. Run `ota` again and type `YES` after the package summary. |
| `rollback: … would be lost in the rollback` | Copy the `--out` directory to a mounted USB and repeat `rollback` with the new path. |
| `post-rollback: no recorded rollback` | Use the same `--out` as for `rollback`. A rollback started directly with `nida-rollback` is not recorded. |
| `rollback: a terminal (or --yes) is required` | Same: a terminal or `--yes`. Before you retry, check that `--out` is on USB. |
| `restore-data: backup directory is invalid…` | Pass the directory from a successful `backup`, not a single file. Read `backup-sha256.log`. |
| `Cancelled` | Type `RESTORE` in full, or pass `--yes`. Data was not changed in that case. |
| Verdict `MANUAL TESTS NEED CONFIRMATION` | Place the calls and the SSH login, then `mark`. |
| Verdict `FAIL: checks failed` | Open the IDs in parentheses and the evidence files in `--out`. Do not close the item with `mark ok`. Do not install packages on the box. |

## Reference: subcommands, flags, and statuses

On-box help: `bash prod-readiness-check.sh --help`. With no subcommand the script runs `auto`.

| Subcommand | Purpose | Root | What a person still does |
|---|---|---|---|
| `auto` | Automatic checks of the installed OS, evidence collection, report | yes | Close the three manual tests |
| `auto --interactive` | The same plus terminal prompts | yes | Place the calls and the SSH login |
| `mark ID ok\|no\|skip [text]` | Record a manual test result and rebuild the report | no | Do the action first |
| `mirror [--interactive]` | One step of removing each disk in turn | yes | Remove and return disks, make calls |
| `portal` | Tunnel after connection and after reboot | yes | Confirm the code on the portal, reboot the box |
| `powercut [--cycles 10]` | One cycle after power-on | yes | Unplug power between cycles, answer the web question |
| `ota PACKAGE.tar [--yes]` | Reject a bad signature, then `nida-update` | yes | Call after the update |
| `rollback [snapshot] [--yes]` | `nida-rollback`, reboot | yes | Keep `--out` on USB, wait for boot |
| `post-rollback` | Confirm the rollback happened, compare PBX image, run doctor | yes | Call and configuration, then `mark ota.rollback` |
| `backup USB_DIR` | `nida-backup` and hash check | yes | Mount the USB |
| `restore-data BACKUP_DIR [--yes]` | Restore `data.tar.zst` onto this same box | yes | Check the web UI after restore |
| `soak [--hours 72] [--interval 600]` | Collect metrics, then `soak-eval` | yes | Call load |
| `soak-eval` | Turn `soak.csv` into report rows | no | Wait for at least two samples |
| `report` | Rebuild `report.md` and `report.json` | no | Does not change the OS |

Baseline manual test IDs: `voice.test-call`, `voice.aes-gcm-call`, `sec.ssh-login`. Carrier calls: `voice.trunk-in` and `voice.trunk-out`. Calls without a disk: `mirror.disk1-call` and `mirror.disk2-call`. After an update, mark `ota.post-update-call`. After rollback, mark `ota.rollback`.

| Flag | Where it applies | Meaning |
|---|---|---|
| `--out PATH` | every subcommand | Results directory. Default `./prod-readiness` |
| `--lang en\|ru` | every subcommand | UI and report language. Default `en`. Also `PROD_CHECK_LANG` |
| `--interactive`, `-i` | `auto`, `mirror` | Ask the manual tests in the terminal |
| `--expect-mirror` | any subcommand; read by `auto` and `powercut` | Require raid1 |
| `--cycles NUMBER` | `powercut` | Series length, integer greater than 0. Saved for later runs |
| `--yes`, `-y` | `ota`, `rollback`, `restore-data` | Do not ask for confirmation |
| `--hours NUMBER` | `soak`, `soak-eval` | Run length in hours |
| `--interval SECONDS` | `soak`, `soak-eval` | Sample interval |
| `-h`, `--help` | any | Show help |

An unknown flag and an unknown subcommand exit with code `2`.

| Status | Meaning |
|---|---|
| `OK` | Check passed |
| `FAIL` | Check failed. Report exit code `1` |
| `WARN` | Warning. Does not change the exit code |
| `SKIP` | Not applicable to this box, or skipped by the operator |
| `PENDING` | Not confirmed by a person, or the scenario is not finished. Does not change the exit code. Keeps the verdict open |

| Code | When |
|---|---|
| `0` | No `FAIL` among executed checks. `PENDING` rows do not change the code |
| `1` | There is a `FAIL`, or a subcommand that needs root was run without `sudo`; or `powercut` was repeated without a reboot; or `rollback` found no complete snapshot; or `post-rollback` was run without `rollback` or a reboot; or a `mirror` or `portal` step was run out of order |
| `2` | Invalid arguments |
| `3` | `--out` points at an unmounted `/mnt` or `/media` path; or `ota` / `rollback` / `restore-data` was cancelled with no terminal and no `--yes`; or you declined the `ota` confirmation; or `rollback` refused an `--out` that would be lost |

What `auto` writes to the report: OS and PBX image facts (`sys.os-info`), the `nida-doctor` result (`svc.doctor`) and selected doctor checks: image pin, timezone, NTP, free space, root SSH denial, nftables DROP policy, DNS. Separately it checks PBX activity and local HTTPS, loopback API for root only, the rule that closes ports 80/443 on `lo`, no database or Podman API ports open to the outside (3306, 5432, 6379, 27017, 2375, 2376), PBX database permissions, absence of the PBX password in the journal, the periodic doctor schedule, `nida-debug` contents without secrets, Btrfs error counters, raid1, SRTP log lines, TPM, the portal signing key, onboarding checks, and the `wg-box` handshake.

On a single-disk box without `--expect-mirror`, `mirror.layout` gets `SKIP`. If the portal is not connected, some portal rows are also `SKIP`, and the `portal` scenario stays in the list of scenarios not run. Without TPM 2.0, `portal.tpm` gets `SKIP`. It gets `FAIL` if TPM 2.0 is present but unusable or `/etc/nida/tpm.json` cannot be read.
