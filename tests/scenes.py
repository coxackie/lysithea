"""Check the historical 3D notebook and, when present, the M6 notebook offline.

    python3 -B tests/scenes.py
    python3 -B tests/scenes.py --check-m6 tests/scenes-m6.ipynb

Only --record starts a licensed checkout kernel. Close other Wolfram kernels
first and choose a new output path:

    python3 -B tests/scenes.py --record /tmp/lysithea-scenes.ipynb

M6 requires neither a display nor Player and must not emit PNGs.
"""

import argparse
import base64
import io
from pathlib import Path
import tempfile

import nbformat

import live
from m4 import EXAMPLES, check_layout


def record():
    from jupyter_client.manager import KernelManager
    from protocol import receive, request

    if list(live.running_kernels()):
        raise SystemExit('Close other Wolfram kernels before recording.')
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp).resolve()
        live.stage(None, root)
        manager = KernelManager(kernel_name=live.KERNEL)
        spec = manager.kernel_spec
        assert spec is not None and Path(spec.resource_dir) == root / 'usr/share/jupyter/kernels' / live.KERNEL
        book = nbformat.v4.new_notebook(metadata={'kernelspec': dict(
            name=live.KERNEL, language=spec.language, display_name=spec.display_name)})
        manager.start_kernel(cwd=tmp)
        client = manager.client()
        try:
            client.start_channels()
            client.wait_for_ready(timeout=25)
            info = request(client, client.kernel_info(), 'kernel_info')
            assert info['implementation'] == 'Lysithea' and info['implementation_version'] == live.VERSION
            for name, code in EXAMPLES.items():
                reply, events = receive(client, client.execute(code, allow_stdin=False), 'execute')
                assert reply['status'] == 'ok' and [kind for kind, _ in events] == ['execute_input', 'execute_result'], name
                assert events[0][1]['code'] == code
                output = nbformat.v4.new_output('execute_result', **events[1][1])
                book.cells.append(nbformat.v4.new_code_cell(
                    source=code, id=name, execution_count=reply['execution_count'], outputs=[output]))
        finally:
            client.stop_channels()
            manager.shutdown_kernel()
    return book


def original_size(encoded):
    from PIL import Image

    with Image.open(io.BytesIO(base64.b64decode(encoded, validate=True))) as png:
        assert png.format == 'PNG' and min(png.size) > 10
        png.verify()
        return png.size


def validate(book, *, historical=False):
    nbformat.validate(book)
    assert book.metadata.kernelspec.name == live.KERNEL
    expected = {'text/plain', live.PLOTLY}
    if historical:
        expected.add('image/png')
    for count, (cell, (name, code)) in enumerate(zip(book.cells, EXAMPLES.items(), strict=True), 1):
        assert cell.cell_type == 'code' and cell.id == name and cell.source == code
        output, = cell.outputs
        assert output.output_type == 'execute_result' and output.execution_count == cell.execution_count == count
        assert set(output.data) == expected, (name, list(output.data))
        assert output.data['text/plain'] == '-Graphics3D-'
        figure = output.data[live.PLOTLY]
        assert figure['data'][0]['type'] == 'mesh3d' and figure['data'][0]['i']
        check_layout(name, figure)
        extra = f', original PNG {original_size(output.data["image/png"])}' if historical else ''
        print(f'{name}: {len(figure["data"])} Plotly traces{extra}')


def check(path, *, historical=False):
    print(f'{path.name}:')
    validate(nbformat.read(path, as_version=4), historical=historical)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    action = parser.add_mutually_exclusive_group()
    action.add_argument('--record', type=Path, metavar='PATH', help='save live M6 checkout outputs to a new path')
    action.add_argument('--check-m6', type=Path, metavar='PATH', help='require and check this M6 notebook offline')
    args = parser.parse_args()
    if not __debug__:
        parser.error('scene checks require Python assertions; disable optimization')
    if args.record:
        if args.record.exists() or args.record.is_symlink():
            parser.error('choose a new path')
        book = record()
        validate(book)
        with args.record.open('x', encoding='utf-8') as target:
            nbformat.write(book, target)
    elif args.check_m6:
        check(args.check_m6)
    else:
        check(Path(__file__).with_name('scenes-3d.ipynb'), historical=True)
        m6 = Path(__file__).with_name('scenes-m6.ipynb')
        if m6.exists():
            check(m6)


if __name__ == '__main__':
    main()
