# Contributing to Lysithea

Start with the [kernel guide](docs/GUIDE.md), especially the
[compatibility limits](docs/GUIDE.md#compatibility-and-limitations) and
[build requirements](docs/INSTALL.md#manual-build). For a change to the wire
protocol, output formats or installation layout, describe the problem and
expected client behavior in a [Lysithea issue](https://github.com/coxackie/lysithea/issues).

## Develop

Keep changes focused. `build.py` compiles the native launcher and heartbeat and
installs the Wolfram files beside them. Keep Python a build and test tool, not a
kernel dependency. The Jupyter ID `lysithea`, display name **Wolfram Language
(Lysithea)** and language **Wolfram Language** are distinct from the Lysithea
version in `VERSION` and the language version reported by the running Engine.
Do not rename the upstream Wolfram contexts or change `src/PacletInfo.m` to
version the fork.

Add a small regression for the behavior you change. Check what the client
receives, including text fallback and execution counts, not just what one
viewer draws. Preserve symbolic history and interrupt recovery. Do not refresh
saved notebook outputs as a side effect of running tests.

## Check a change

From the source root, with Python assertions enabled, these checks **do not
start Wolfram Engine** or change your installed kernels:

```sh
python3 -B tests/registration.py
python3 -B tests/scenes.py
```

Registration needs the build dependencies, including the Engine SDK. It checks
notebook metadata and a temporary staged build. The scene checks use Python 3.10+
with `nbformat`, Plotly and Pillow to validate saved output, not fresh execution.
Do not use `--record` for an offline check.

**Live checks require a separately licensed, activated Engine.** Close other
Wolfram kernels first. Run one suite at a time and verify shutdown before
starting the next. Test the checkout, not a possibly older installed kernel:

```sh
python3 -B tests/protocol.py --checkout
python3 -B tests/live.py --checkout
```

The protocol peer needs `jupyter_client` and, outside Linux, `psutil`. The
Linux lifecycle suite also needs Cyllene and Ersa on `PATH`. For rendering,
widgets or editor changes, select the corresponding [focused checks and client
exercises](docs/TESTING.md). Some require Bubblewrap or additional
Python packages. A saved example cannot establish live callback behavior.

Describe the problem, the change, the exact commands you ran and the platforms,
clients and Engine versions you used. Report failures, skipped checks and
limitations. Distinguish a reduced Engine installation from a stock one.

## Data and bug reports

Follow the [issue checklist](docs/GUIDE.md#reporting-issues). Prefer a minimal cell
with synthetic inputs. Never post or commit activation data, license identifiers,
connection files, signing keys, private notebooks, client state or unredacted
protocol traces. Inspect notebook metadata, outputs and embedded images as well
as source cells. Do not distribute Engine or SDK files. Use trusted notebooks
and packages only: the kernel runs code with your privileges.

## Prepare a release

Review `VERSION`, the [changelog](CHANGELOG.md), install instructions and
[packaging checklist](packaging/README.md). Keep `packaging/files` sorted and
explicit. Check the extracted source and staged package before a manual tag;
AUR submission is independent. Never move a published tag or replace an asset.

Keep the original [MIT notice](LICENSE) and [upstream attribution](README.md#license-and-attribution)
intact. Contributions to Lysithea use the same license.
