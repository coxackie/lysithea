"""Check the example notebooks and a staged build or package without starting Wolfram Engine."""

import argparse
import json
import re
import subprocess
import sys
import tempfile
from pathlib import Path

import live


def main():
    if not __debug__:
        raise SystemExit('Registration checks require Python assertions.')
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--package', type=Path, help='check a trusted Arch archive instead of building')
    args = parser.parse_args()
    tests = Path(__file__).resolve().parent
    expected = dict(name=live.KERNEL, display_name=live.DISPLAY_NAME, language=live.LANGUAGE)
    example = tests.parent / 'docs/gaussian.ipynb'
    notebooks = sorted(tests.glob('*.ipynb')) + [example]
    assert notebooks
    for path in notebooks:
        book = json.loads(path.read_text(encoding='utf-8'))
        assert book['metadata']['kernelspec'] == expected, path.name

    cells = json.loads(example.read_text(encoding='utf-8'))['cells']
    results = [output['data'] for cell in cells for output in cell.get('outputs', [])]
    assert len(results) == 2 and 'text/latex' in results[0] and 'image/svg+xml' in results[1]
    assert all('text/plain' in data for data in results)

    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp).resolve()
        runtime = Path('/').absolute()
        if args.package:
            live.extract_package(args.package, root)
        else:
            subprocess.run([sys.executable, tests.parent / 'build.py', '--prefix', runtime / 'usr',
                            '--destdir', root], check=True, timeout=60)
        _, config = live.check_install(root, runtime)
        adapter = root / live.LIB
        notice = (tests.parent / 'LICENSE').read_bytes()
        assert (adapter / 'LICENSE').read_bytes() == notice
        if args.package:
            assert config['env']['LYSITHEA_RSVG_CONVERT'] == '/usr/bin/rsvg-convert'
            share = root / 'usr/share'
            license_path = share / 'licenses/lysithea/LICENSE'
            assert license_path.read_bytes() == notice
            doc_link = share / 'doc/lysithea/LICENSE'
            assert doc_link.is_symlink() and doc_link.resolve() == license_path
            for name in ('README.md', 'CHANGELOG.md', 'CONTRIBUTING.md', 'packaging/README.md',
                         'docs/INSTALL.md', 'docs/GUIDE.md', 'docs/OUTPUTS.md', 'docs/TESTING.md',
                         'docs/gaussian.ipynb', 'docs/gaussian.webp'):
                assert (share / 'doc/lysithea' / name).read_bytes() == (tests.parent / name).read_bytes(), name
        assert list((root / 'usr/lib').iterdir()) == [adapter]
        source = tests.parent / 'src'
        modules = {p.name for p in source.glob('*.wl')}
        assert 'KernelForWolframLanguageForJupyter.wl' in modules
        assert {p.name for p in adapter.glob('*.wl')} == modules
        for name in modules:
            content = (adapter / name).read_bytes()
            assert content == (source / name).read_bytes(), name
            # Catch the old deployment path without querying the Engine's cloud state.
            forbidden = re.search(rb'\b(Interact|uninteract|CloudConnected|CloudDeploy|EmbedCode)\b', content)
            assert not forbidden, (name, forbidden.group())
        assert not (adapter / 'src').exists()
    print(f'{len(notebooks)} notebooks and staged {live.KERNEL} {live.VERSION} registration OK')


if __name__ == '__main__':
    main()
