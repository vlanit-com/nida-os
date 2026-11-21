"""zipapp smoke test: build media/vlboot/vlanit/py/vlanit into a .pyz and
check the dispatcher (--help rc 0, unknown subcommand rc 2)."""

import os
import subprocess
import sys
import unittest

SRC = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', 'vlboot', 'vlanit', 'py', 'vlanit'))
PYZ = os.path.join('/tmp', 'vlanit-test-%d.pyz' % os.getpid())


def setUpModule():
    subprocess.run([sys.executable, '-m', 'zipapp', SRC, '-o', PYZ, '-p', '/usr/bin/env python3'], check=True)


def tearDownModule():
    try:
        os.unlink(PYZ)
    except OSError:
        pass


class TestZipapp(unittest.TestCase):
    def run_pyz(self, *args):
        return subprocess.run([sys.executable, PYZ] + list(args),
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)

    def test_help(self):
        p = self.run_pyz('--help')
        self.assertEqual(p.returncode, 0, p.stderr)
        self.assertIn('usage: vlanit.pyz', p.stdout)
        self.assertIn('add-mirror-disk', p.stdout)

    def test_unknown_subcommand(self):
        p = self.run_pyz('frobnicate')
        self.assertEqual(p.returncode, 2)
        self.assertIn('usage: vlanit.pyz', p.stderr)

    def test_no_args(self):
        p = self.run_pyz()
        self.assertEqual(p.returncode, 2)


if __name__ == '__main__':
    unittest.main()
