"""VLANit stage 2 error-commands — Python port of stage2/error.sh.

The install failed after the gate: save logs to US9, set a hold marker so the
stick menu does not start the install again, keep the live system up for SSH
(root, key only). error.sh writes no log file of its own, so neither does this
port (stdout only).
"""

import glob
import os
import shutil
import sys

try:
    from . import common
except ImportError:  # zipapp: top-level modules
    import common

CDROM = '/cdrom'


def main(argv=None, run_fn=common.run):
    del argv
    env = common.parse_env_file(os.path.join(common.RUN, 'gate.env'))
    key = env.get('KEY') or common.machine_key()
    ts = env.get('TS') or common.ts_utc()
    log = common.setup_logging('error', ts, to_file=False)

    r = run_fn(['blkid', '-L', 'US9'], check=False)
    us9 = r.out.strip()
    if r.ok and us9:
        mnt = os.path.join(common.RUN, 'us9')
        os.makedirs(mnt, exist_ok=True)
        if common.quiet(run_fn, ['mount', '-t', 'exfat', '-o', 'rw', us9, mnt]).ok:
            d = os.path.join(mnt, 'VLANIT', 'install-logs', key, ts)
            os.makedirs(d, exist_ok=True)
            for f in glob.glob(os.path.join(common.RUN, '*.log')):
                try:
                    shutil.copy(f, d)
                except OSError:
                    pass
            if os.path.exists('/var/log/installer'):
                try:
                    shutil.copytree('/var/log/installer', os.path.join(d, 'installer'), dirs_exist_ok=True)
                except OSError:
                    pass
            try:
                with open(os.path.join(d, 'mdstat.txt'), 'w') as f:
                    f.write(run_fn(['cat', '/proc/mdstat'], check=False).out)
            except OSError:
                pass
            try:
                with open(os.path.join(d, 'INSTALL_FAILED.txt'), 'w') as f:
                    f.write('status=FAILED\n')
            except OSError:
                pass
            common.quiet(run_fn, ['sync'])
            common.quiet(run_fn, ['umount', mnt])

    if common.quiet(run_fn, ['mount', '-o', 'remount,rw', CDROM]).ok:
        state = os.path.join(CDROM, 'vlanit', 'state')
        os.makedirs(state, exist_ok=True)
        with open(os.path.join(state, key + '.hold'), 'w') as f:
            f.write('stage 2 install FAILED %s: see US9 VLANIT/install-logs/%s/%s\n' % (ts, key, ts))
        common.quiet(run_fn, ['sync'])
        common.quiet(run_fn, ['mount', '-o', 'remount,ro', CDROM])

    common.say(log, 'VLANit STAGE 2 FAILED. Logs on US9 VLANIT/install-logs/%s/%s. '
                    'Live system stays up for SSH (root, key).' % (key, ts))
    return 0
