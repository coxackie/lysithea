"""Build and install Lysithea. No Python or SDK discovery runs at kernel startup."""

import argparse
import json
import os
import shlex
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).absolute().parent
SOURCE = ROOT / 'src'
LIB = Path('lib/lysithea')
SPEC = Path('share/jupyter/kernels/lysithea/kernel.json')


def sdk(kernel, engine, wstp):
    if not kernel and engine:
        relative = {'win32': 'WolframKernel.exe', 'darwin': 'MacOS/WolframKernel'}
        kernel = engine / relative.get(sys.platform, 'Executables/WolframKernel')
    if not kernel:
        kernel = shutil.which('WolframKernel')
    if not kernel or not os.access(kernel, os.X_OK) or not Path(kernel).is_file():
        raise SystemExit('Cannot find WolframKernel. Set --kernel to the Engine executable.')
    kernel = Path(kernel).absolute()
    if not engine:
        directory = kernel.resolve().parent
        engine = directory if (directory / 'SystemFiles').is_dir() else directory.parent
    system = engine.resolve() / 'SystemFiles'
    headers = system / 'IncludeFiles/C'
    if not (headers / 'WolframLibrary.h').is_file():
        raise SystemExit(f'No LibraryLink headers in {headers}. Set --engine to the directory containing SystemFiles.')
    if not wstp:
        kits = list((system / 'Links/WSTP/DeveloperKit').glob('*/CompilerAdditions/wstp.h'))
        if len(kits) != 1:
            raise SystemExit('Expected one WSTP SDK. Set --wstp to the target CompilerAdditions directory.')
        wstp = kits[0].parent
    if not (wstp / 'wstp.h').is_file():
        raise SystemExit(f'No wstp.h in {wstp}.')
    return kernel, headers, wstp.resolve()


def compile_native(output, kernel, headers, wstp):
    # WSTP parses -linkname as a command. Only the trusted Engine path goes
    # here; both notebook-specific paths are sent as string atoms over WSTP.
    name = kernel.as_posix()
    if any(c in name for c in '"\n\r'):
        raise SystemExit('Unsupported quote or newline in WolframKernel path.')
    if any(c.isspace() for c in name):
        name = f'"{name}"'
    define = 'LYSITHEA_KERNEL_COMMAND=' + json.dumps(name + ' -wstp', ensure_ascii=False)
    if sys.platform == 'win32':
        cc = ['cl', '/nologo', '/std:c17', '/O2', '/MD', '/utf-8']
        subprocess.run([*cc, '/I' + str(wstp), '/D' + define, SOURCE / 'launcher.c',
                        wstp / 'wstp64i4m.lib', '/Felauncher.exe'], cwd=output, check=True)
        subprocess.run([*cc, '/LD', '/I' + str(headers), SOURCE / 'heartbeat.c',
                        os.environ.get('ZMQ_LIBRARY', 'libzmq.lib'), '/Feheartbeat.dll'], cwd=output, check=True)
        return 'launcher.exe', 'heartbeat.dll'

    cc = [*shlex.split(os.environ.get('CC', 'cc')), *shlex.split(os.getenv('CPPFLAGS', '')),
          *shlex.split(os.getenv('CFLAGS', '-O2')), '-std=c17', '-Wall', '-Wextra']
    ld = shlex.split(os.getenv('LDFLAGS', ''))
    if sys.platform == 'darwin':
        wstp_lib = next((p for p in (wstp / 'libWSTPi4.dylib', wstp / 'libWSTP64i4.dylib') if p.is_file()), None)
        shared, heartbeat = ['-dynamiclib'], 'heartbeat.dylib'
    else:
        wstp_lib = wstp / 'libWSTP64i4.so'
        shared, heartbeat = ['-shared', '-Wl,-z,defs'], 'heartbeat.so'
    if not wstp_lib or not wstp_lib.is_file():
        raise SystemExit(f'No supported WSTP shared library in {wstp}.')
    # On Linux expose just WSTP beside the launcher, not the whole SDK as a
    # search directory for every library the launcher needs.
    runpath = '$ORIGIN' if sys.platform == 'linux' else wstp
    subprocess.run([*cc, '-isystem', wstp, '-D' + define, SOURCE / 'launcher.c', *ld,
                    '-Xlinker', '-rpath', '-Xlinker', runpath, wstp_lib, '-o', 'launcher'], cwd=output, check=True)
    subprocess.run([*cc, '-isystem', headers, '-fPIC', '-pthread', SOURCE / 'heartbeat.c',
                    *ld, *shared, '-lzmq', '-o', heartbeat], cwd=output, check=True)
    return 'launcher', heartbeat


def install(prefix, destdir, kernel, engine, wstp, rsvg_convert):
    kernel, headers, wstp = sdk(kernel, engine, wstp)
    prefix = Path(os.path.abspath(prefix))
    target = destdir / prefix.relative_to(prefix.anchor) if destdir else prefix
    spec = json.loads((SOURCE / 'kernel.json.in').read_text(encoding='utf-8'))
    with tempfile.TemporaryDirectory() as tmp:
        launcher, heartbeat = compile_native(Path(tmp), kernel, headers, wstp)
        adapter = target / LIB
        adapter.mkdir(parents=True, exist_ok=True)
        if sys.platform == 'linux':
            link = adapter / 'libWSTP64i4.so'
            if link.is_symlink():
                link.unlink()
            link.symlink_to(wstp / link.name)
        for path in [Path(tmp) / launcher, Path(tmp) / heartbeat, *SOURCE.glob('*.wl'),
                     ROOT / 'VERSION', ROOT / 'LICENSE']:
            shutil.copy(path, adapter / path.name)

    spec['argv'][0] = str(prefix / LIB / launcher)
    spec['argv'][1] = str(prefix / LIB / spec['argv'][1])
    # Resolve optional tools at build time, never against a notebook's cwd.
    converter = rsvg_convert or shutil.which('rsvg-convert')
    if converter:
        spec['env'] = {'LYSITHEA_RSVG_CONVERT': str(Path(converter).absolute())}
    (target / SPEC).parent.mkdir(parents=True, exist_ok=True)
    (target / SPEC).write_text(json.dumps(spec, indent=2) + '\n', encoding='utf-8')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--prefix', type=Path, required=True, help='install under PREFIX/{lib,share}')
    parser.add_argument('--destdir', type=Path, help='package staging root; excluded from kernel.json')
    parser.add_argument('--kernel', type=Path, default=os.getenv('WOLFRAM_KERNEL'), help='WolframKernel executable')
    parser.add_argument('--engine', type=Path, default=os.getenv('WOLFRAM_ENGINE'), help='directory containing SystemFiles')
    parser.add_argument('--wstp', type=Path, default=os.getenv('WSTP_DIR'), help='WSTP CompilerAdditions directory')
    parser.add_argument('--rsvg-convert', type=Path, help='optional converter, even if installed after building')
    install(**vars(parser.parse_args()))
