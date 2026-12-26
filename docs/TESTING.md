# Testing Lysithea

[Lysithea](../README.md) · [Build requirements](INSTALL.md#manual-build) · [Contributing](../CONTRIBUTING.md) · [Packaging](../packaging/README.md)

Run these commands from the source root. Start with the offline checks. Before any live test, close other Wolfram kernels and run one licensed suite at a time.

## Offline checks

**Without starting Wolfram Engine:** `python3 -B tests/registration.py` checks the example kernelspecs and builds into a temporary staging root. It requires the [build dependencies](INSTALL.md#manual-build) but does not install anything on the host. Use `--package PATH` to check a trusted Arch archive instead. Both modes compare the adapter's `LICENSE` byte for byte with the original and scan the Wolfram modules for the old `Interact` and cloud deployment code. Package mode also checks the Arch license and documentation link. `python3 -B tests/scenes.py` checks two saved 3D notebooks offline. The saved notebooks in `tests/` include original outputs from development builds, not fresh beta test results.

## Protocol checks

With an activated Engine, run `python3 -B tests/protocol.py --checkout` to test a temporary installation with `jupyter_client` (also `psutil` outside Linux). Omit `--checkout` to test the active kernelspec. The protocol suite covers editing, execution, history, errors, queue behavior, heartbeat during execution, interrupt and recovery; `--audit` adds sample replies. Run license-consuming suites sequentially.

## Try the checkout without installing it

From the source root, close existing instances of the desktop client first. The wrapper compiles this checkout's launcher and heartbeat in a temporary directory, stages the Wolfram files and sets `JUPYTER_PATH` for the foreground command only. It does not change any persistent registration. Select **Wolfram Language (Lysithea)** (`lysithea`) in the new client. Substitute the path of your widget-capable Iocaste executable for `iocaste` if needed. Keep the wrapper running until the client exits; do not hand off to an existing GUI process.

```sh
python3 -B tests/checkout.py iocaste
```

For an optional check in a cell, ``WolframLanguageForJupyter`Private`lysitheaVersion`` must give `0.1.0`. The wrapper uses `build.py` with the same compiler and development requirements as a normal build. It can also run a CLI or Python peer. The peer checks the wire contract, not any particular GUI. Run these license-consuming checks **one at a time** after closing the GUI:

```sh
python3 -B tests/math_output.py --run --checkout
python3 -B tests/checkout.py python3 -B tests/widgets.py --run
```

For the optional `nbclient` and `ipywidgets` round trip, use the official Jupyter Widgets v2 schemas. Set `SCHEMAS` to the `packages/schema/v2` directory containing `state.schema.json` and `view.schema.json`, then run:

```sh
python3 -B tests/checkout.py python3 -B tests/widgets_reference.py --run --schemas "$SCHEMAS"
```

## Linux checks

The CLI lifecycle suite uses `/proc`, Cyllene and Ersa. Isolation tests use Bubblewrap. The Player and Qt masks in `tests/headless.py` target `/opt/WolframEngine/SystemFiles`; verify the actual Engine layout before relying on those masks elsewhere.

```sh
python3 -B tests/math_output.py --run --headless
python3 -B tests/widgets.py --run --headless   # checkout under Bubblewrap, hide Player/Qt/display
python3 -B tests/m10.py --run                  # isolated checkout only: three sliders and exact panels
python3 -B tests/m10_e.py --run                # composites, integral, Dropdown; nbformat, Pandoc, ipywidgets
python3 -B tests/r0c.py --run                  # 64 composite panels, interrupts, history and memory samples
python3 -B tests/choices.py --run              # numeric Dropdown/RadioButtons and mixed controls; nbformat, ipywidgets
python3 -B tests/g1.py
python3 -B tests/animation.py
python3 -B tests/m4.py --notebook /tmp/lysithea-preview.ipynb
python3 -B tests/m4.py --client ersa
python3 -B tests/scenes.py
python3 -B tests/headless.py                 # hide Player, bundled Qt and display
python3 -B tests/headless.py --keep-display  # same isolation, keep desktop variables
python3 -B tests/live.py --checkout
env -u DISPLAY -u WAYLAND_DISPLAY python3 -B tests/live.py --checkout
```

`tests/widgets.py --run --headless` also checks an undefined `Interact` and a notebook-defined function of that name with a local call counter. It checks the returned text and HTML without querying cloud state or invoking cloud functions.

`tests/math_output.py` checks exact TeX structure, fallback, symbolic history, silent and user-expression results, formatting side effects and absence of a front end (also Qt on Linux). Use `--run` alone against the upgraded system kernel. Open `tests/math-m9.ipynb` offline, then Run All once in a fresh kernel for a visual comparison: 13 typeset and four ordinary results.

Checkout tests build temporary native binaries too. The Bubblewrap checkout tests bind a temporary installation read-only and select it via `JUPYTER_PATH`. The G1, animation and `m4.py` suites run with only loopback, no display and the Player and bundled Qt directories hidden. Together they use the two CLIs, Python, Pillow, `jupyter_client`, Plotly and `rsvg-convert`. The optional `--notebook` argument writes nine headless geometry examples to a **new** path; omit it to test without saving.

`tests/scenes.py` checks the historical and M6 notebooks **offline** with `nbformat`, Plotly and Pillow. To capture fresh results from the checkout, run `python3 -B tests/scenes.py --record /tmp/lysithea-scenes.ipynb` with a free license and a **new** path. Benchmark stored 3D values with `python3 -B tests/m5.py --run --checkout`. None of these checks runs during packaging. Saved animation examples include `tests/plot-animation.ipynb` and `tests/animation.ipynb`.
