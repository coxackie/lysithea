"""M5: benchmark the installed or checkout Lysithea 3D formatter.

Close other Wolfram kernels. From the package root, run sequentially:
    python3 -B tests/m5.py --run --checkout --repeats 8
    python3 -B tests/m5.py --run --legacy-player --repeats 8

The default expects M6 output with or without a display. Only the historical
pre-M6 comparison requires a display and Player. Omit --checkout to measure
an installed kernel. CSV retains the M5 columns; unused Player fields are empty.

Sample 0 is the first call per scene/method in ONE session, not a cold start.
AbsoluteTiming measures preview (also playerPNG in legacy mode) on stored
Graphics3D values, excluding JSON export and transfer. Subsequent execute rows
measure full requests for those values from submission through shell reply and
IOPub idle, including decoding but not plot sampling or viewer rendering.
CSV goes to stdout only after validation and shutdown.
"""

import argparse
import base64
import csv
import json
import math
import os
import re
import signal
import struct
import sys
import tempfile
import time
from contextlib import contextmanager
from pathlib import Path
from queue import Empty
from subprocess import DEVNULL

from jupyter_client.manager import KernelManager
from live import KERNEL, LIB, PLOTLY, bounded, kernel_argv, running_kernels, session_members, stage
from protocol import execute, execution, history, request

PREVIEW = 'WolframLanguageForJupyter`Mesh3D`preview'
PLAYERS = ('WolframLanguageForJupyter`playerPNG', 'WolframLanguageForJupyter`Private`playerPNG')
SCENES = {
    'sine': ('m5Sine', 'Plot3D[Sin[x y], {x,-2,2}, {y,-2,2}]'),
    'torus': ('m5Torus', 'ParametricPlot3D[{(2+Cos[v]) Cos[u],(2+Cos[v]) Sin[u],Sin[v]}, {u,0,2 Pi}, {v,0,2 Pi}]'),
}
PLAIN = '-Graphics3D-'


@contextmanager
def checking(stage):
    # Protocol assertions can contain entire messages, paths or connection IDs.
    try:
        yield
    except (Empty, TimeoutError):
        raise SystemExit(f'M5: timeout during {stage}.') from None
    except Exception as exc:
        raise SystemExit(f'M5: {stage} failed ({type(exc).__name__}).') from None


def legacy_player_helper(client):
    # Probe strings before parsing any call that could intern a missing symbol.
    names = ','.join(json.dumps(name) for name in PLAYERS)
    code = 'StringRiffle[Select[{' + names + '}, Names[#] =!= {} &], ","]'
    msg = client.execute(code, store_history=False, allow_stdin=False)
    _, [result], streams = execution(client, msg, code, 0)
    player = result['text/plain'].strip()
    assert not streams and player in PLAYERS

    code = ('FileExistsQ[FileNameJoin[{$InstallationDirectory,"SystemFiles","FrontEnd",'
            '"Binaries",$SystemID,"WolframPlayer"}]]')
    execute(client, code, 0, store_history=False, expected=['True'])
    return player


def setup(client, version):
    info = request(client, client.kernel_info(), 'kernel_info')
    assert info['implementation'] == 'Lysithea' and info['implementation_version'] == version
    assert info['language_info']['name'] == 'Wolfram Language'
    engine = info['language_info']['version']
    assert re.fullmatch(r'15(?:\.[0-9]+)*', engine)

    code = f'Names["{PREVIEW}"] =!= {{}} && $LicenseProcesses === 1'
    execute(client, code, 0, store_history=False, expected=['True'])
    # A single suppressed input: neither graphic goes through richData here.
    code = 'm5Pid = $ProcessID; ' + ' '.join(f'{var} = {plot};' for var, plot in SCENES.values())
    _, _, streams = execute(client, code, 0, store_history=False)
    assert not streams
    execute(client, 'Head[m5Sine] === Head[m5Torus] === Graphics3D', 0,
            store_history=False, expected=['True'])
    return engine


def component(client, helper, var):
    # Return the actual timed result for the same checks as the normal bundle.
    # WriteString avoids formatting a large JSON string as text/html as well.
    timed = f'With[{{g = {var}}}, AbsoluteTiming[{helper}[g]]]'
    code = f'WriteString["stdout", ExportString[{timed}, "RawJSON", "Compact" -> True]];'
    msg = client.execute(code, store_history=False, allow_stdin=False)
    _, results, streams = execution(client, msg, code, 0)
    assert not results and streams and all(s['name'] == 'stdout' for s in streams)
    seconds, value = json.loads(''.join(s['text'] for s in streams))
    assert math.isfinite(seconds) and seconds > 0
    if helper == PREVIEW:
        return seconds, {PLOTLY: value}
    assert set(value) == {'image/png'}
    return seconds, value


def normal(client, var, count, *, legacy_player=False):
    start = time.perf_counter()
    msg = client.execute(var, allow_stdin=False)
    _, [data], streams = execution(client, msg, var, count)
    seconds = time.perf_counter() - start
    assert math.isfinite(seconds) and seconds > 0
    expected = {'text/plain', PLOTLY}
    if legacy_player:
        expected.add('image/png')
    assert not streams and set(data) == expected and data['text/plain'] == PLAIN
    return seconds, data


def geometry(figure):
    mesh, *lines = figure['data']
    assert mesh['type'] == 'mesh3d' and lines
    vertices, triangles = len(mesh['x']), len(mesh['i'])
    assert vertices >= 3 and triangles > 0
    for key in 'xyz':
        assert len(mesh[key]) == vertices and all(map(math.isfinite, mesh[key]))
    for key in 'ijk':
        assert len(mesh[key]) == triangles and all(type(i) is int and 0 <= i < vertices for i in mesh[key])
    paths = 0
    for line in lines:
        assert line['type'] == 'scatter3d' and line['mode'] == 'lines'
        assert len(line['x']) == len(line['y']) == len(line['z']) >= 2
        paths += 1 + line['x'].count(None)
    return vertices, triangles, len(lines), paths


def png_stats(encoded):
    image = base64.b64decode(encoded, validate=True)
    assert image.startswith(b'\x89PNG\r\n\x1a\n\0\0\0\rIHDR') and b'IDAT' in image
    assert image.endswith(b'\0\0\0\0IEND\xaeB`\x82')
    width, height = struct.unpack('>II', image[16:24])
    assert min(width, height) > 10
    return width, height, len(image)


def benchmark(client, repeats, version, *, legacy_player=False):
    with checking(f'Lysithea {version}, preview, license and plot setup'):
        engine = setup(client, version)
    with checking('legacy Player setup'):
        player = legacy_player_helper(client) if legacy_player else ''
    components = (PREVIEW, player) if legacy_player else (PREVIEW,)
    rows, stored = [], []
    figures, sizes = {}, {}
    scenes = list(SCENES)
    for methods in (components, ('execute',)):
        for sample in range(repeats + 1):
            # Over four rounds each helper/scene occupies every position.
            for pos, scene in enumerate(scenes[::-1] if sample % 2 else scenes):
                var = SCENES[scene][0]
                order = methods[::-1] if (pos + sample // 2) % 2 else methods
                for helper in order:
                    method = helper.split('`')[-1]
                    signal.alarm(45)
                    with checking(f'{scene} {method} sample {sample}'):
                        if method == 'execute':
                            seconds, data = normal(client, var, len(stored) + 1, legacy_player=legacy_player)
                            stored.append(var)
                        else:
                            seconds, data = component(client, helper, var)
                        mesh, png = ('',) * 4, ('',) * 3
                        if PLOTLY in data:
                            mesh = geometry(data[PLOTLY])
                            assert figures.setdefault(scene, data[PLOTLY]) == data[PLOTLY]
                        if 'image/png' in data:
                            png = png_stats(data['image/png'])
                            assert sizes.setdefault(scene, png[:2]) == png[:2]
                        rows.append((len(rows) + 1, scene, method, sample, seconds * 1000,
                                     *mesh, *png, version, engine, player))

    if not legacy_player:
        # Rejected scenes must not take a separate Player path on a desktop.
        with checking('unsupported Graphics3D fallback'):
            _, [data], streams = execute(client, 'Graphics3D[{Opacity[.5],Sphere[]}]', len(stored),
                                         store_history=False, expected=[PLAIN])
            assert not streams and set(data) == {'text/plain', 'text/html'} and data['text/html']

    with checking('Jupyter history, symbolic Out and license'):
        expected = [[1, i, [var, PLAIN]] for i, var in enumerate(stored, 1)]
        assert history(client, output=True) == expected
        checks = ['m5Pid === $ProcessID', '$LicenseProcesses === 1', 'Head[%] === Graphics3D']
        checks.extend(f'Out[{i}] === {var}' for i, var in enumerate(stored, 1))
        execute(client, ' && '.join(checks), len(stored), store_history=False, expected=['True'])
    return rows


def run(repeats, checkout, *, legacy_player=False):
    if not __debug__:
        raise SystemExit('M5 requires Python assertions; disable optimization.')
    if legacy_player and not (os.getenv('DISPLAY') or os.getenv('WAYLAND_DISPLAY')):
        raise SystemExit('M5 --legacy-player requires a desktop display and Player PNGs.')
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp).resolve() if checkout else Path('/')
        if checkout:
            stage(None, root)
        connection = Path(tmp) / 'kernel.json'
        manager = KernelManager(kernel_name=KERNEL, connection_file=str(connection))
        spec = manager.kernel_spec
        if (spec is None or Path(spec.resource_dir) != root / 'usr/share/jupyter/kernels' / KERNEL or
                spec.argv != kernel_argv(root)):
            raise SystemExit('M5: unexpected Lysithea kernelspec.')
        version = (root / LIB / 'VERSION').read_text().strip()
        if list(running_kernels()):
            raise SystemExit('Close other Wolfram kernels before running M5.')
        sid = None
        signal.alarm(60)
        try:
            manager.start_kernel(cwd=tmp, stdout=DEVNULL, stderr=DEVNULL)
            sid = getattr(manager.provisioner, 'pid', None)
            assert isinstance(sid, int) and sid > 0 and os.getsid(sid) == sid
            client = manager.client()
            try:
                client.start_channels()
                client.wait_for_ready(timeout=25)
                return benchmark(client, repeats, version, legacy_player=legacy_player)
            finally:
                client.stop_channels()
        finally:
            signal.alarm(30)
            with checking('shutdown and cleanup'):
                if manager.has_kernel:
                    manager.shutdown_kernel()
                if sid is not None:
                    deadline = time.monotonic() + 5
                    while list(session_members(sid)) or list(running_kernels()):
                        if time.monotonic() >= deadline:
                            raise SystemExit('M5: kernel or session processes still present after shutdown.')
                        time.sleep(0.1)
                    assert not manager.has_kernel and not connection.exists()


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--run', action='store_true', required=True, help='start one licensed kernel')
    parser.add_argument('--checkout', action='store_true', help='stage the checkout with temporary native binaries')
    parser.add_argument('--legacy-player', action='store_true', help='time and require pre-M6 desktop Player PNGs')
    parser.add_argument('--repeats', type=int, default=8, help='samples after each first call (default: 8)')
    args = parser.parse_args()
    if not 1 <= args.repeats <= 100:
        parser.error('--repeats must be between 1 and 100')
    signal.signal(signal.SIGALRM, bounded)
    try:
        with checking('reference client session'):
            rows = run(args.repeats, args.checkout, legacy_player=args.legacy_player)
    except KeyboardInterrupt:
        raise SystemExit('M5 interrupted.') from None
    finally:
        signal.alarm(0)
    writer = csv.writer(sys.stdout, lineterminator='\n')
    writer.writerow(('sequence', 'scene', 'method', 'sample', 'elapsed_ms', 'vertices', 'triangles',
                     'line_traces', 'line_paths', 'png_width', 'png_height', 'png_bytes',
                     'lysithea', 'engine', 'player_helper'))
    writer.writerows(rows)


if __name__ == '__main__':
    main()
