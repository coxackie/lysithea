"""Run trusted local clients without Player or bundled Qt; hide the display by default."""

import json
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

import live

ENGINE = '/opt/WolframEngine/SystemFiles'

TESTS = Path(__file__).resolve().parent
SANDBOX = ('{FileExistsQ["' + ENGINE + '/FrontEnd/Binaries/Linux-x86-64/WolframPlayer"], '
           'FileExistsQ["' + ENGINE + '/Libraries/Linux-x86-64/Qt/lib/libQt6Core.so.6"], $FrontEnd}')
NO_QT = 'StringContainsQ[Import["/proc/self/maps","Text"],"libQt6"]'


def run(args, *, checkout=False, hide_converter=False, keep_display=False, private_pid=False):
    if sys.platform != 'linux':
        raise SystemExit('The Bubblewrap isolation suite requires Linux.')
    if list(live.running_kernels()):
        raise SystemExit('Close other Wolfram kernels before this license-consuming test.')
    command = ['bwrap', '--die-with-parent', '--unshare-net', '--ro-bind', '/', '/', '--dev', '/dev', '--tmpfs', '/tmp',
               '--tmpfs', ENGINE + '/FrontEnd/Binaries', '--tmpfs', ENGINE + '/Libraries/Linux-x86-64/Qt',
               '--ro-bind', TESTS.parent, '/tmp/lysithea',
               '--unsetenv', 'QT_QPA_PLATFORM', '--setenv', 'TMPDIR', '/tmp', '--setenv', 'IPYTHONDIR',
               '/tmp/ipython', '--setenv', 'JUPYTER_RUNTIME_DIR',
               '/tmp/runtime', '--chdir', '/tmp']
    # Clients running their own nested image sandboxes need a matching procfs.
    # Keep host process visibility for existing in-namespace license probes.
    if private_pid:
        command += ['--unshare-pid', '--proc', '/proc']
    # ProcessLink needs writable pipes, not write access to the user's profile.
    command += ['--tmpfs', Path.home() / '.WolframEngine/ApplicationData/ProcessLink/Streams']
    if not keep_display:
        command += ['--unsetenv', 'DISPLAY', '--unsetenv', 'WAYLAND_DISPLAY']
    if hide_converter and (converter := shutil.which('rsvg-convert')):
        command += ['--ro-bind', '/dev/null', converter]
    try:
        with tempfile.TemporaryDirectory() as tmp:
            if checkout:
                root = Path(tmp).resolve()
                live.build_checkout(root)
                command += ['--ro-bind', root, root, '--setenv', 'JUPYTER_PATH', root / 'usr/share/jupyter']
            return subprocess.run([*command, '--', *args], text=True, stdout=subprocess.PIPE, timeout=90, check=False)
    finally:
        deadline = time.monotonic() + 5
        while list(live.running_kernels()):
            if time.monotonic() >= deadline:
                raise SystemExit('WolframKernel still present after shutdown.')
            time.sleep(0.1)


def demo_cells(filename):
    import nbformat

    book = nbformat.read(TESTS / filename, 4)
    nbformat.validate(book)
    assert book.metadata.kernelspec.name == live.KERNEL
    assert nbformat.reads(nbformat.writes(book), 4) == book
    cells = [cell for cell in book.cells if cell.cell_type == 'code']
    for count, cell in enumerate(cells, 1):
        assert len(cell.outputs) == 1, (filename, count)
        saved = cell.outputs[0]
        assert saved.output_type == 'execute_result', (filename, count)
        assert saved.execution_count == cell.execution_count == count, (filename, count)
    return cells


def run_demo(script, demo, check):
    if not __debug__:
        raise SystemExit('Enable assertions.')
    if len(sys.argv) == 1:
        demo()
    else:
        import m10
        m10.run(script, check)


def evaluate(client, cells, *, checkout=False, suppressed=(), hide_converter=False):
    result = run([client, 'run', live.KERNEL, *cells.values()], checkout=checkout, hide_converter=hide_converter)
    events = {}
    for event in map(json.loads, result.stdout.splitlines()):
        cell = events.setdefault((event['session'], event['request']), {})
        cell.setdefault(event['type'], []).append(event['content'])
    results = {}
    for (name, code), cell in zip(cells.items(), events.values(), strict=True):
        assert live.one(cell, 'execute_input')['code'] == code, name
        assert live.one(cell, 'execute_reply')['status'] == 'ok', (name, cell.get('error'))
        assert [s['execution_state'] for s in cell['status']] == ['busy', 'idle'], name
        assert 'error' not in cell and 'stream' not in cell, (name, cell.get('stream'))
        if name in suppressed:
            assert 'execute_result' not in cell and 'display_data' not in cell, name
        else:
            results[name] = live.data(cell)
    assert result.returncode == 0, result.returncode
    assert results['sandbox']['text/plain'] == '{False, False, Null}'
    assert results['no Qt']['text/plain'] == 'False'
    return results


if __name__ == '__main__':
    import argparse
    import os
    import sys

    parser = argparse.ArgumentParser(description='Test checkout lifecycle and graphics with Player and Qt hidden.')
    parser.add_argument('--keep-display', action='store_true', help='keep the desktop display variables')
    options = parser.parse_args()
    if options.keep_display and not (os.getenv('DISPLAY') or os.getenv('WAYLAND_DISPLAY')):
        parser.error('--keep-display needs a desktop environment')
    for suite in ('live.py', 'protocol.py'):
        result = run([sys.executable, '-B', '/tmp/lysithea/tests/' + suite], checkout=True,
                     keep_display=options.keep_display)
        print(result.stdout, end='', flush=True)
        result.check_returncode()
