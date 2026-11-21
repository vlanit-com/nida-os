import contextlib
import hashlib
import io
import os
import pathlib
import sys
import tempfile
import types
import unittest
from unittest import mock

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent))

from tooling import ToolingError, build, versions  # noqa: E402

REAL_MEDIA = pathlib.Path(__file__).resolve().parent.parent


def completed(rc=0, stdout=""):
    return types.SimpleNamespace(returncode=rc, stdout=stdout, stderr="")


class TestValidateBox(unittest.TestCase):
    def env(self, **kw):
        base = {"BOX_HOSTNAME": "sorpmc01", "BOX_SECRETS": "sorpmc01"}
        base.update(kw)
        return base

    def test_valid(self):
        hostname, asset, secrets = build.validate_box(self.env(BOX_ASSET="VB-0001"))
        self.assertEqual((hostname, asset, secrets), ("sorpmc01", "VB-0001", "sorpmc01"))

    def test_asset_optional(self):
        _, asset, _ = build.validate_box(self.env())
        self.assertEqual(asset, "")

    def test_missing_hostname(self):
        with self.assertRaises(ToolingError):
            build.validate_box({"BOX_SECRETS": "x"})

    def test_bad_hostname(self):
        with self.assertRaises(ToolingError):
            build.validate_box(self.env(BOX_HOSTNAME="Bad_Name"))

    def test_bad_asset(self):
        with self.assertRaises(ToolingError):
            build.validate_box(self.env(BOX_ASSET="VB1"))

    def test_non_fleet_shape_prints_note_only(self):
        with contextlib.redirect_stdout(io.StringIO()) as out:
            build.validate_box(self.env(BOX_HOSTNAME="testbox"))
        self.assertIn("not in the D70 fleet shape", out.getvalue())


class TestSecretsAndKey(unittest.TestCase):
    def test_password_hash_from_secrets_env(self):
        with tempfile.TemporaryDirectory() as tmp:
            sec = pathlib.Path(tmp) / "secrets"
            sec.mkdir()
            (sec / "box.env").write_text(
                "# comment\nLAB01_CONSOLE_PASSWORD_SHA512=$6$rounds=5000$abc\n")
            self.assertEqual(build.load_password_hash(tmp, "box"), "$6$rounds=5000$abc")

    def test_missing_secrets_file(self):
        with tempfile.TemporaryDirectory() as tmp:
            with self.assertRaises(ToolingError):
                build.load_password_hash(tmp, "nope")

    def test_missing_hash_in_file(self):
        with tempfile.TemporaryDirectory() as tmp:
            sec = pathlib.Path(tmp) / "secrets"
            sec.mkdir()
            (sec / "box.env").write_text("OTHER=1\n")
            with self.assertRaises(ToolingError):
                build.load_password_hash(tmp, "box")

    def test_load_ssh_key(self):
        with tempfile.TemporaryDirectory() as tmp:
            key = pathlib.Path(tmp) / "id.pub"
            key.write_text("ssh-ed25519 AAAA comment\n")
            self.assertEqual(build.load_ssh_key({"BOX_SSH_PUBKEY": str(key)}),
                             "ssh-ed25519 AAAA comment")


class TestChecksumVerification(unittest.TestCase):
    def test_valid_signature_parsing(self):
        stdout = ("[GNUPG:] SIG_ID aaa 2026-01-01\n"
                  "[GNUPG:] VALIDSIG 843938DF228D22F7B3742BC0D94AA3F0EFE21092 2026-01-01\n")
        with mock.patch.object(build, "run", return_value=completed(0, stdout)):
            self.assertTrue(build.valid_signature("sig", "data", "843938DF228D22F7B3742BC0D94AA3F0EFE21092"))

    def test_valid_signature_wrong_fpr(self):
        stdout = "[GNUPG:] VALIDSIG 0000000000000000000000000000000000000000 2026-01-01\n"
        with mock.patch.object(build, "run", return_value=completed(0, stdout)):
            self.assertFalse(build.valid_signature("sig", "data", "843938DF228D22F7B3742BC0D94AA3F0EFE21092"))

    def test_valid_signature_gpg_failure(self):
        with mock.patch.object(build, "run", return_value=completed(1, "")):
            self.assertFalse(build.valid_signature("sig", "data", "FPR"))

    def test_signed_file_lists_checksum_ubuntu_format(self):
        with tempfile.TemporaryDirectory() as tmp:
            f = pathlib.Path(tmp) / "SHA256SUMS"
            f.write_text("cc8a95 *ubuntu-26.04.1-live-server-amd64.iso\nother  *x.iso\n")
            self.assertTrue(build.signed_file_lists_checksum(
                f, "ubuntu-26.04.1-live-server-amd64.iso", "cc8a95", two_spaces=False))
            self.assertFalse(build.signed_file_lists_checksum(f, "x.iso", "cc8a95", two_spaces=False))

    def test_signed_file_lists_checksum_clonezilla_format(self):
        with tempfile.TemporaryDirectory() as tmp:
            f = pathlib.Path(tmp) / "CHECKSUMS.TXT"
            f.write_text("c46c59  clonezilla-live.iso\n")
            self.assertTrue(build.signed_file_lists_checksum(f, "clonezilla-live.iso", "c46c59", two_spaces=True))


class TestRenderUserData(unittest.TestCase):
    def test_real_template_renders(self):
        out = pathlib.Path(tempfile.mkdtemp()) / "user-data"
        build.render_user_data(REAL_MEDIA / "config/user-data.tmpl", out,
                               "sorpmc01", "$6$hash", "ssh-ed25519 KEY")
        text = out.read_text()
        self.assertNotIn("@HOSTNAME@", text)
        self.assertNotIn("@PASSWORD_HASH@", text)
        self.assertNotIn("@SSH_KEY@", text)
        self.assertIn("hostname: sorpmc01", text)
        self.assertIn('password: "$6$hash"', text)
        self.assertIn('- "ssh-ed25519 KEY"', text)

    def test_validate_rejects_missing_hostname(self):
        out = pathlib.Path(tempfile.mkdtemp()) / "user-data"
        out.write_text("autoinstall:\n  version: 1\n")
        with self.assertRaises(ToolingError):
            build.validate_user_data(out)


class TestManifest(unittest.TestCase):
    def test_manifest_format_exclusions_and_sort(self):
        with tempfile.TemporaryDirectory() as tmp:
            stage = pathlib.Path(tmp)
            (stage / "boot/grub").mkdir(parents=True)
            (stage / "boot/grub/grub.cfg").write_text("grub")
            (stage / "vlanit").mkdir()
            (stage / "vlanit/MANIFEST.sha256").write_text("old")
            (stage / "vlanit/state").mkdir()
            (stage / "vlanit/state/marker").write_text("state!")
            (stage / "live").mkdir()
            (stage / "live/vmlinuz").write_text("kernel")

            manifest, count = build.build_manifest(stage)
            self.assertEqual(manifest, stage / "vlanit" / "MANIFEST.sha256")
            lines = manifest.read_text().splitlines()
            self.assertEqual(count, 2)
            paths = [line.split("  ", 1)[1] for line in lines]
            self.assertEqual(paths, sorted(paths))
            self.assertEqual(paths, ["./boot/grub/grub.cfg", "./live/vmlinuz"])
            digest, rel = lines[0].split("  ")
            self.assertEqual(len(digest), 64)
            self.assertEqual(digest, hashlib.sha256(b"grub").hexdigest())
            # the manifest never lists itself nor vlanit/state/
            for line in lines:
                self.assertNotIn("vlanit/state", line)
                self.assertNotIn("MANIFEST", line)


class TestBuildInfo(unittest.TestCase):
    def test_build_info_content(self):
        with tempfile.TemporaryDirectory() as tmp:
            stage = pathlib.Path(tmp)
            (stage / "EFI/BOOT").mkdir(parents=True)
            (stage / "EFI/BOOT/BOOTX64.EFI").write_text("shim")
            (stage / "EFI/BOOT/grubx64.efi").write_text("grub")
            v = versions.parse_lines(
                "MEDIA_VERSION=2026.10.2\n"
                "UBUNTU_ISO=u.iso\nUBUNTU_ISO_SHA256=aa\n"
                "CLONEZILLA_ISO=c.iso\nCLONEZILLA_ISO_SHA256=bb\n")
            out = build.write_build_info(stage, v, out=stage / "BUILD_INFO")
            lines = out.read_text().splitlines()
            self.assertEqual(lines[0], "media_version=2026.10.2")
            self.assertTrue(lines[1].startswith("built="))
            self.assertIn("ubuntu_iso=u.iso sha256=aa", lines)
            self.assertIn("clonezilla_iso=c.iso sha256=bb", lines)
            self.assertIn("shim_sha256=%s" % hashlib.sha256(b"shim").hexdigest(), lines)
            self.assertIn("grub_sha256=%s" % hashlib.sha256(b"grub").hexdigest(), lines)


class TestZipapp(unittest.TestCase):
    def test_zipapp_built_when_sources_exist(self):
        with tempfile.TemporaryDirectory() as tmp:
            src = pathlib.Path(tmp) / "vlanit"
            src.mkdir()
            (src / "__main__.py").write_text("print('hi')\n")
            stage = pathlib.Path(tmp) / "staging"
            recorded = []
            with mock.patch.object(build, "run",
                                   side_effect=lambda cmd, **kw: recorded.append(cmd) or completed()):
                dst = build.build_zipapp(stage, src_dir=src)
            self.assertEqual(dst, stage / "vlanit" / "py" / "vlanit.pyz")
            self.assertEqual(recorded[0], [sys.executable, "-m", "zipapp", str(src),
                                           "-o", str(dst), "-p", "/usr/bin/env python3"])

    def test_zipapp_skipped_without_sources(self):
        with tempfile.TemporaryDirectory() as tmp:
            stage = pathlib.Path(tmp) / "staging"
            with mock.patch.object(build, "run") as run_mock, \
                 contextlib.redirect_stdout(io.StringIO()) as out:
                dst = build.build_zipapp(stage, src_dir=pathlib.Path(tmp) / "missing")
            self.assertIsNone(dst)
            run_mock.assert_not_called()
            self.assertIn("skipping vlanit.pyz", out.getvalue())


FAKE_UBUNTU_FILES = ["EFI/BOOT/bootx64.efi", "EFI/BOOT/grubx64.efi", "EFI/BOOT/mmx64.efi",
                     "casper/vmlinuz", ".disk/info", "md5sum.txt"]
FAKE_CLONEZILLA_FILES = ["live/vmlinuz", "live/initrd.img", "live/filesystem.squashfs",
                         "live/filesystem.packages", "live/filesystem.packages-remove",
                         "live/Clonezilla-Live-Version"]


class TestStageTree(unittest.TestCase):
    """Integration of the staging steps with mocked network/xorriso."""

    def setUp(self):
        self.tmp = pathlib.Path(tempfile.mkdtemp())
        self.media = self.tmp / "media"
        (self.media / "config").mkdir(parents=True)
        (self.media / "vlboot/boot/grub").mkdir(parents=True)
        (self.media / "vlboot/vlanit/lib").mkdir(parents=True)
        (self.media / "vlboot/vlanit/stage1").mkdir(parents=True)
        (self.media / "vlboot/vlanit/stage2").mkdir(parents=True)
        (self.media / "vlboot/vlanit/s1-fallback/boot").mkdir(parents=True)
        (self.media / "config/user-data.tmpl").write_text(
            (REAL_MEDIA / "config/user-data.tmpl").read_text())
        (self.media / "vlboot/boot/grub/grub.cfg").write_text("set default=0\n")
        (self.media / "vlboot/vlanit/lib/common.sh").write_text("common\n")
        (self.media / "vlboot/vlanit/stage1/backup.sh").write_text("backup\n")
        (self.media / "vlboot/vlanit/stage2/gate.sh").write_text("gate\n")
        (self.media / "vlboot/vlanit/s1-fallback/boot/grub.cfg").write_text("fallback\n")
        (self.media / "versions.env").write_text(
            "MEDIA_VERSION=2026.10.2\n"
            "UBUNTU_ISO=u.iso\nUBUNTU_BASE_URL=https://example\nUBUNTU_ISO_SHA256=%s\n"
            "UBUNTU_GPG_FPR=FPR\nCLONEZILLA_ISO=c.iso\nCLONEZILLA_URL=https://example/c\n"
            "CLONEZILLA_CHECKSUMS_URL=https://example/ck\nCLONEZILLA_ISO_SHA256=%s\n"
            "CLONEZILLA_GPG_FPR=FPR2\nVLBOOT_SIZE=16G\n"
            % ("aa" * 32, "bb" * 32))
        secrets = self.tmp / "secrets"
        secrets.mkdir()
        (secrets / "sorpmc01.env").write_text("LAB01_CONSOLE_PASSWORD_SHA512=$6$hash\n")
        self.key = self.tmp / "id.pub"
        self.key.write_text("ssh-ed25519 AAAA\n")
        self.out = self.tmp / "staging"
        self.dl = self.tmp / "dl"
        self.env = {"BOX_HOSTNAME": "sorpmc01", "BOX_SECRETS": "sorpmc01",
                    "BOX_ASSET": "VB-0001", "BOX_SSH_PUBKEY": str(self.key)}

    def fake_xorriso(self, iso, pairs):
        self.xorriso_calls.append((pathlib.Path(iso).name, [src for src, _ in pairs]))
        rels = FAKE_UBUNTU_FILES if "u.iso" in str(iso) else FAKE_CLONEZILLA_FILES
        for rel in rels:
            target = self.out / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text("content of %s" % rel)

    def run_stage(self):
        self.xorriso_calls = []
        with mock.patch.object(build, "fetch_ubuntu"), \
             mock.patch.object(build, "fetch_clonezilla"), \
             mock.patch.object(build, "xorriso_extract", side_effect=self.fake_xorriso), \
             mock.patch.object(build, "build_zipapp", return_value=None), \
             contextlib.redirect_stdout(io.StringIO()):
            return build.stage_tree(self.out, self.dl, self.env, media_dir=self.media)

    def test_full_staging_layout(self):
        out, manifest, count = self.run_stage()

        # xorriso was asked for exactly the pinned extracts
        ubuntu = next(c for c in self.xorriso_calls if c[0] == "u.iso")
        clonezilla = next(c for c in self.xorriso_calls if c[0] == "c.iso")
        self.assertIn("/casper", ubuntu[1])
        self.assertIn("/md5sum.txt", ubuntu[1])
        self.assertEqual(len(clonezilla[1]), 6)
        self.assertIn("/live/vmlinuz", clonezilla[1])

        # bootx64.efi renamed to upper case (FAT layout of the stick)
        self.assertFalse((out / "EFI/BOOT/bootx64.efi").exists())
        self.assertTrue((out / "EFI/BOOT/BOOTX64.EFI").is_file())
        # EFI shim copies into the s1-fallback tree
        for efi in ("BOOTX64.EFI", "grubx64.efi", "mmx64.efi"):
            self.assertTrue((out / "vlanit/s1-fallback/EFI/BOOT" / efi).is_file())

        # VLANit identity files
        self.assertEqual((out / "vlanit/stage2/authorized_keys").read_text().strip(),
                         "ssh-ed25519 AAAA")
        self.assertEqual((out / "vlanit/VERSION").read_text().strip(), "2026.10.2")
        self.assertEqual((out / "vlanit/grub/version.cfg").read_text().strip(),
                         'set vl_version="2026.10.2"')
        self.assertEqual((out / "vlanit/autoinstall/meta-data").read_text(),
                         "instance-id: vlanit-sorpmc01\n")
        self.assertEqual((out / "vlanit/BOX").read_text(), "box=sorpmc01\nasset=VB-0001\n")
        user_data = (out / "vlanit/autoinstall/user-data").read_text()
        self.assertIn("hostname: sorpmc01", user_data)
        self.assertNotIn("@HOSTNAME@", user_data)

        # BUILD_INFO + manifest exist and are consistent
        self.assertIn("media_version=2026.10.2",
                      (out / "vlanit/BUILD_INFO").read_text())
        self.assertTrue(manifest.is_file())
        self.assertEqual(count, len(manifest.read_text().splitlines()))
        # vlanit/py is absent: task #573 sources do not exist yet
        self.assertFalse((out / "vlanit/py").exists())


if __name__ == "__main__":
    unittest.main()
