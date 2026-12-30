"""Linux: exercise the checkout launcher and WSTP without starting Wolfram Engine."""

import os
import select
import shlex
import signal
import subprocess
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import build


def check(root, timeout):
    # A pipe inherited by the peer must not make us mistake its exit for
    # the launcher's. Wait on the launcher itself, not communicate().
    with open(root / 'release', 'r+b', buffering=0) as gate, subprocess.Popen(
        [root / 'launcher', 'unused.wl', 'unused.json'], cwd=root,
        stdout=subprocess.PIPE, stderr=subprocess.PIPE,
    ) as launcher:
        try:
            assert select.select([launcher.stdout], [], [], 5)[0], 'no WSTP handshake'
            pid = int(launcher.stdout.readline())
            with open(f'/proc/{pid}/status') as status:
                parent = next(line.split()[1] for line in status if line.startswith('PPid:'))
            assert int(parent) == launcher.pid, 'peer orphaned before shutdown completed'
            # SIGCHLD is only a wakeup, not proof the peer exited.
            launcher.send_signal(signal.SIGCHLD)
            if timeout:
                assert launcher.wait(timeout=5) != 0, 'reported success with a live child'
            else:
                try:
                    launcher.wait(timeout=0.25)
                except subprocess.TimeoutExpired:
                    pass
                else:
                    raise AssertionError('launcher exited before its child')
        finally:
            gate.write(b'x')
            _, err = launcher.communicate(timeout=5)
        if timeout:
            assert b'timed out' in err, err
        else:
            assert launcher.returncode == 0, err
            assert not Path(f'/proc/{pid}').exists(), 'child not reaped'


if __name__ == '__main__':
    if not __debug__ or sys.platform != 'linux':
        sys.exit('Requires Linux with Python assertions enabled.')
    paths = [Path(os.environ[k]) if os.getenv(k) else None for k in ('WOLFRAM_KERNEL', 'WOLFRAM_ENGINE', 'WSTP_DIR')]
    _, headers, sdk = build.sdk(*paths)
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp).resolve()
        peer = root / 'peer'
        lib = sdk / 'libWSTP64i4.so'
        (root / lib.name).symlink_to(lib)
        subprocess.run([*shlex.split(os.getenv('CC', 'cc')), '-std=c17', '-Wall', '-Wextra', '-isystem', sdk,
                        Path(__file__).with_suffix('.c'), lib, '-Wl,-rpath,' + str(root), '-o', peer], check=True)
        build.compile_native(root, peer, headers, sdk)
        os.mkfifo(root / 'release')
        check(root, timeout=False)
        check(root, timeout=True)
    print('WSTP delayed exit, spurious SIGCHLD and bounded shutdown OK')
