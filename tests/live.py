"""Test the installed adapter or a local Arch package, with no other Engine in use."""

import argparse
import base64
import json
import os

import signal
import struct
import subprocess
import sys
import tempfile
import time
from pathlib import Path

KERNEL = 'lysithea'
LIB = Path('usr/lib/lysithea')
LAUNCHER = 'launcher.exe' if os.name == 'nt' else 'launcher'
DISPLAY_NAME = 'Wolfram Language (Lysithea)'
LANGUAGE = 'Wolfram Language'
PLOTLY = 'application/vnd.plotly.v1+json'
VERSION = (Path(__file__).resolve().parents[1] / 'VERSION').read_text().strip()


def build_checkout(root):
    source = Path(__file__).resolve().parents[1]
    subprocess.run([sys.executable, source / 'build.py', '--prefix', root / 'usr'], check=True, timeout=60)


def kernel_argv(root):
    adapter = root / LIB
    return [str(adapter / LAUNCHER), str(adapter / 'KernelForWolframLanguageForJupyter.wl'), '{connection_file}']


def check_install(root, runtime_root):
    kernels = root / 'usr/share/jupyter/kernels'
    spec = kernels / KERNEL / 'kernel.json'
    assert list(kernels.glob('*/kernel.json')) == [spec]
    config = json.loads(spec.read_text(encoding='utf-8'))
    assert config['argv'] == kernel_argv(runtime_root)
    assert config['interrupt_mode'] == 'signal'
    assert config['display_name'] == DISPLAY_NAME
    assert config['language'] == LANGUAGE
    adapter = root / LIB
    assert (adapter / 'VERSION').read_text().strip() == VERSION
    heartbeat = {'win32': 'heartbeat.dll', 'darwin': 'heartbeat.dylib'}.get(sys.platform, 'heartbeat.so')
    for name in (LAUNCHER, heartbeat, 'KernelForWolframLanguageForJupyter.wl', 'WidgetExact.wl'):
        assert (adapter / name).is_file(), name
    if sys.platform == 'linux':
        wstp = adapter / 'libWSTP64i4.so'
        assert wstp.is_symlink() and wstp.is_file(), 'Expected a link to the external Engine SDK'
    return spec, config


def extract_package(package, root):
    subprocess.run(['bsdtar', '-xf', package, '-C', root, 'usr'], check=True)


def stage(package, root):
    if package:
        extract_package(package, root)
    else:
        build_checkout(root)
    spec, config = check_install(root, Path('/') if package else root)
    if package:
        config['argv'] = kernel_argv(root)
        spec.write_text(json.dumps(config), encoding='utf-8')
    os.environ['JUPYTER_PATH'] = str(root / 'usr/share/jupyter')


def running_kernels():
    if sys.platform != 'linux':
        import psutil
        for proc in psutil.process_iter(['name']):
            if proc.info['name'] in ('WolframKernel', 'WolframKernel.exe'):
                yield proc.pid
        return
    for comm in Path('/proc').glob('[0-9]*/comm'):
        try:
            if comm.read_text().strip() == 'WolframKernel':
                yield int(comm.parent.name)
        except OSError:
            pass


def session_members(sid):
    for entry in Path('/proc').glob('[0-9]*'):
        try:
            if os.getsid(int(entry.name)) == sid:
                yield entry.name
        except (ProcessLookupError, PermissionError):
            pass


def bounded(signum, frame):
    raise TimeoutError('timed out waiting for kernel events')


def run(cli, args, *, cancel=False):
    cells = {}
    with tempfile.TemporaryDirectory() as tmp:
        env = dict(os.environ, TMPDIR=tmp)
        listing = subprocess.check_output([cli, 'list'], text=True, env=env, timeout=10)
        assert any(s.startswith(KERNEL + '\t') for s in listing.splitlines()), listing
        proc = subprocess.Popen([cli, 'run', KERNEL, *args], env=env, text=True,
                                stdout=subprocess.PIPE, start_new_session=True)
        try:
            signal.alarm(90)
            assert proc.stdout is not None
            with proc.stdout:
                for line in proc.stdout:
                    event = json.loads(line)
                    key = event['session'], event['request']
                    cell = cells.setdefault(key, {})
                    cell.setdefault(event['type'], []).append(event['content'])
                    if event['type'] == 'status':
                        cell[event['content']['execution_state']] = time.monotonic()
                    if cancel and event['type'] == 'stream':
                        proc.send_signal(signal.SIGINT)
                        signal.alarm(12)
            proc.wait()
        finally:
            signal.alarm(0)
            if proc.poll() is None:
                proc.terminate()
                try:
                    proc.wait(timeout=12)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait()
        # Only inspect this run's private session. Never signal a scanned PID.
        for _ in range(50):
            if not list(session_members(proc.pid)):
                break
            time.sleep(0.1)
        assert not list(session_members(proc.pid)), 'leftover launcher, kernel or Player'
        for prefix in ('cyllene-', 'ersa-'):
            assert not list(Path(tmp).glob(prefix + '*')), 'leftover connection file'
        # Both CLIs report 1 for a run with deliberately interrupted cells.
        assert proc.returncode == (130 if cancel else 1), proc.returncode
    return cells


def one(cell, kind):
    events = cell.get(kind, [])
    assert len(events) == 1, (kind, list(cell))
    return events[0]


def data(cell):
    return one(cell, 'execute_result')['data']


def plain(cell):
    return data(cell)['text/plain']


def png_size(cell):
    image = base64.b64decode(data(cell)['image/png'], validate=True)
    assert image.startswith(b'\x89PNG\r\n\x1a\n') and image[12:16] == b'IHDR'
    assert image.endswith(b'IEND\xaeB`\x82')
    return struct.unpack('>II', image[16:24])


def test(cli):
    if list(running_kernels()):
        sys.exit('Another WolframKernel is running. Close it before these license-count tests.')
    print(f'{cli}: testing {KERNEL}', flush=True)
    independent = '$FrontEnd === Null && StringFreeQ[Import["/proc/self/maps", "Text"], "libQt6"]'
    requests = run(cli, [
        'x = 41; $ProcessID', '$LicenseProcesses',
        '--interrupt-after-ms', '400', 'Pause[10]; x = 0;', 'x + 1',
        '--interrupt-after-ms', '400', 'TimeConstrained[While[True, Null], 10]\nx = 0;',
        'x + 1', '$ProcessID', 'Print[123]', '1/0;', '6*7', '$Aborted',
        'TeXForm[t^2]', 'Image[{{0.,1.},{1.,0.}}]',
        'p = Plot[Sin[t], {t, 0, 6}]', '{Head[p], Head[%], $FrontEnd === Null}',
        'Plot3D[Sin[u v], {u, 0, 3}, {v, 0, 3}]', 'If[' + independent + ', $LicenseProcesses, $Failed]',
        '--restart', 'ValueQ[x]', '$ProcessID', '$LicenseProcesses', 'Graphics[Disk[]]', 'Graphics3D[Sphere[]]',
        'Graphics[Circle[{0,0}, 1, {0,Pi}]]', 'Graphics[{Disk[], Circle[{0,0}, 1, {0,3 Pi}]}]', independent,
    ])
    sessions = [key[0] for key in requests]
    assert len(requests) == 25, len(requests)
    assert sessions[0] != sessions[-1] and sessions == [sessions[0]] * 17 + [sessions[-1]] * 8
    cells = list(requests.values())
    for i, cell in enumerate(cells):
        assert [s['execution_state'] for s in cell['status']] == ['busy', 'idle']
        reply = one(cell, 'execute_reply')
        count = i + 1 if i < 17 else i - 16
        assert reply['execution_count'] == count, reply
        assert all(r['execution_count'] == count for r in cell.get('execute_result', []))
        if i in (2, 4):
            assert reply['status'] == 'error' and reply['ename'] == 'KeyboardInterrupt', reply
            assert one(cell, 'error')['ename'] == 'KeyboardInterrupt'
            assert 'execute_result' not in cell
            assert 0.3 <= cell['idle'] - cell['busy'] < 3, 'slow or missed interrupt'
        else:
            assert reply['status'] == 'ok', reply
    assert plain(cells[0]) == plain(cells[6]) != plain(cells[18])
    assert all(plain(cells[i]) == '1' for i in (1, 16, 19)), 'unexpected license use'
    assert all(plain(cells[i]) == '42' for i in (3, 5, 9))
    assert one(cells[7], 'stream')['text'].strip() == '123'
    warning = one(cells[8], 'stream')
    assert warning['name'] == 'stderr' and 'Power::infy' in warning['text'], warning
    assert 'error' not in cells[8]
    assert plain(cells[10]) == '$Aborted'  # A value, not an interrupt.
    assert 't' in data(cells[11])['text/latex']
    assert png_size(cells[12]) == (2, 2)
    assert set(data(cells[13])) == {'text/plain', 'image/svg+xml'}
    assert '<polyline' in data(cells[13])['image/svg+xml']
    assert plain(cells[14]) == '{Graphics, Graphics, True}'
    traces = data(cells[15])[PLOTLY]['data']
    assert traces[0]['type'] == 'mesh3d' and traces[0]['i'] and len(traces) > 1
    assert all(t['type'] == 'scatter3d' and t['mode'] == 'lines' for t in traces[1:])
    assert plain(cells[15]) == plain(cells[21]) == '-Graphics3D-'
    assert set(data(cells[15])) == {'text/plain', PLOTLY}
    assert plain(cells[20]) == plain(cells[22]) == plain(cells[23]) == '-Graphics-'
    assert set(data(cells[20])) == set(data(cells[22])) == {'text/plain', 'image/svg+xml'}
    assert '<circle' in data(cells[20])['image/svg+xml']
    assert '<polyline' in data(cells[22])['image/svg+xml']
    assert set(data(cells[21])) == {'text/plain', PLOTLY} and data(cells[21])[PLOTLY]['data'][0]['i']
    assert set(data(cells[23])) == {'text/plain', 'text/html'}
    assert plain(cells[24]) == 'True', 'front end or Qt6 loaded'
    print(f'{cli}: native PNG, SVG (including arc), Plotly and unsupported graphics fallback without Qt6 OK')
    assert plain(cells[17]) == 'False' and one(cells[17], 'execute_reply')['execution_count'] == 1
    durations = [round(1000 * (cells[i]['idle'] - cells[i]['busy'])) for i in (2, 4)]
    print(f'{cli}: busy to idle {durations} ms (400 ms timer); state, recovery, restart and license OK')
    run(cli, ['Print[123]; Pause[15]', '1 + 1'], cancel=True)
    print(f'{cli}: Ctrl+C and cleanup OK', flush=True)


if __name__ == '__main__':
    if sys.platform != 'linux':
        sys.exit('The CLI lifecycle suite requires Linux /proc. Use tests/protocol.py instead.')
    signal.signal(signal.SIGALRM, bounded)
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group()
    source.add_argument('--package', type=Path, help='test a trusted local package without installing')
    source.add_argument('--checkout', action='store_true', help='test local WL files and temporary native binaries')
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as tmp:
        if args.package or args.checkout:
            stage(args.package, Path(tmp).resolve())
        for command in ('cyllene', 'ersa'):
            test(command)
