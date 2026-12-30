# Testing Lysithea

[Lysithea](../README.md) · [Build requirements](INSTALL.md#manual-build) · [Contributing](../CONTRIBUTING.md) · [Packaging](../packaging/README.md)

Run these commands from the source root. Start with the offline checks. Before any live test, close other Wolfram kernels and run one licensed suite at a time.

## Offline checks

**Without starting Wolfram Engine:** `python3 -B tests/registration.py` checks the example kernelspecs and builds into a temporary staging root. It requires the [build dependencies](INSTALL.md#manual-build) but does not install anything on the host. Use `--package PATH` to check a trusted Arch archive instead. Both modes compare the adapter's `LICENSE` byte for byte with the original and scan the Wolfram modules for the old `Interact` and cloud deployment code. Package mode also checks the Arch license and documentation link. `python3 -B tests/scenes.py` checks two saved 3D notebooks offline. The saved notebooks in `tests/` include original outputs from development builds, not fresh beta test results.

On Linux, `python3 -B tests/shutdown.py` uses the installed WSTP SDK and a temporary stand-in instead of Wolfram Engine. It checks that the launcher waits for the child after the link closes and reports failure if the child takes too long. No activation or running kernel is needed.

`python3 -B tests/graphics.py` validates `tests/graphics.ipynb` offline with `nbformat`, Pillow and `rsvg-convert`. It checks the saved SVGs, including the direction of the heat map, the hole in a filled region, bar and histogram geometry, error bars and labels.

`python3 -B tests/layouts.py` validates the twelve saved SVG and plain-text pairs in `tests/layouts.ipynb` and checks notebook round-tripping without starting a kernel.

`python3 -B tests/geometry.py` checks `tests/geometry.ipynb` offline with `nbformat` and Plotly. It validates the twelve saved 3D scenes, triangle indices, coordinates, colors, paths, markers and notebook round trip.

`python3 -B tests/graphs.py` checks the saved [graphs and networks](OUTPUTS.md#graphs-and-networks) in `tests/graphs.ipynb` without starting a kernel.

## Protocol checks

With an activated Engine, run `python3 -B tests/protocol.py --checkout` to test a temporary installation with `jupyter_client` (also `psutil` outside Linux). Omit `--checkout` to test the active kernelspec. The protocol suite covers editing, execution, history, errors, queue behavior, heartbeat during execution, interrupt and recovery; `--audit` adds sample replies. Run license-consuming suites sequentially.

## Try the checkout without installing it

From the source root, close existing instances of the desktop client first. The wrapper compiles this checkout's launcher and heartbeat in a temporary directory, stages the Wolfram files and sets `JUPYTER_PATH` for the foreground command only. It does not change any persistent registration. Select **Wolfram Language (Lysithea)** (`lysithea`) in the new client. Substitute the path of your widget-capable Iocaste executable for `iocaste` if needed. Keep the wrapper running until the client exits; do not hand off to an existing GUI process.

```sh
python3 -B tests/checkout.py iocaste
```

For an optional check in a cell, ``WolframLanguageForJupyter`Private`lysitheaVersion`` must give `0.1.1`. The wrapper uses `build.py` with the same compiler and development requirements as a normal build. It can also run a CLI or Python peer. The peer checks the wire contract, not any particular GUI. Run these license-consuming checks **one at a time** after closing the GUI:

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
python3 -B tests/tables.py --run               # isolated checkout, nbformat, six saved demo results
python3 -B tests/graphics.py --run             # isolated checkout, scientific plots and rejection cases
python3 -B tests/layouts.py --run              # isolated checkout, composite SVG and pixel checks
python3 -B tests/geometry.py --run             # isolated checkout, solids, paths, markers and color
python3 -B tests/graphs.py --run               # graph previews and text fallback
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

`tests/math_output.py` checks exact TeX structure, fallback, symbolic history, silent and user-expression results, held operands, changed defaults, formatting side effects and absence of a front end (also Qt on Linux). It compares all 18 saved results in `tests/math-m17.ipynb` with fresh output without rewriting the file. Use `--run` alone against the upgraded system kernel.

Open `tests/math-m17.ipynb` offline, then **Run All** in a fresh checkout kernel. Compare the signs on the complex coefficients, the separate solution alternatives, the convergence condition, both series remainders and the inner integral's upper bound. Expect 16 formulas; the bare eigenvalue list and last high-precision result should stay ordinary text. The earlier `tests/math-m9.ipynb` has 13 typeset and four ordinary results.

`tests/m10.py` and `tests/m10_e.py` compare validated exact panel results with automatic typesetting, including the intentional typeset zero in a panel. They also test recovery if the second formula cannot be formatted. `tests/widgets.py` checks that an equation intended for substitution keeps its unit coefficient and does not evaluate to a Boolean.

`tests/tables.py --run` uses `jupyter_client` and `nbformat` to compare the [table](OUTPUTS.md#tables) wire bundles with `tests/tables.ipynb` without rewriting it. It also checks numeric fidelity, literal text, fallback, side effects, history, silence, bounds and interrupt recovery. Open the saved notebook in a client to compare the plain and table views; the last result should stay a mathematical matrix.

`tests/graphics.py --run` evaluates the 16 [scientific plots](OUTPUTS.md#automatic-2d-plots) in one fresh kernel. It checks drawing and interpolation, clipped curves, held labels, callbacks, invalid input, limits, silent display, history and recovery. It does not rewrite the example. To check a client, open `tests/graphics.ipynb` offline first, then run all cells with the checkout kernel and compare the plots with the notes in the notebook.

`tests/layouts.py --run` exercises [composite figures](OUTPUTS.md#combining-plots), including inset geometry, panel order, clipping, labels, unsupported children, aggregate limits, symbolic history, interruption and recovery. It uses `nbformat`, `jupyter_client`, Pillow and `rsvg-convert`. Only the separate native `GraphicsRow`, `GraphicsColumn` and `GraphicsGrid` probes allow Engine front-end warnings. For a client check, open `tests/layouts.ipynb` offline, then run all cells in a fresh checkout kernel. Compare the standing-wave nodes and the two views of the same field. Export without rerunning any cells.

`tests/geometry.py --run` checks the [3D examples](OUTPUTS.md#interactive-3d-previews) in a fresh kernel, including winding, closure, cap orientation, indexed colors, fallback, held labels, budgets, symbolic history, silence, timeout and interrupt recovery. In a compatible viewer, compare the saved and recomputed scenes. Inspect the underside of the cylinder, turn the line and markers edge-on, rotate the two sheets and export the view before resetting it.

For a client check, open `tests/graphs.ipynb` offline, then run all cells in a fresh checkout kernel. Compare edge directions, loops, parallel edges and weight labels rather than exact spacing. Unsupported graphs should give ordinary text, never a partial drawing.

Checkout tests build temporary native binaries too. The Bubblewrap checkout tests bind a temporary installation read-only and select it via `JUPYTER_PATH`. The G1, animation and `m4.py` suites run with only loopback, no display and the Player and bundled Qt directories hidden. Together they use the two CLIs, Python, Pillow, `jupyter_client`, Plotly and `rsvg-convert`. The optional `--notebook` argument writes nine headless geometry examples to a **new** path; omit it to test without saving.

`tests/scenes.py` checks the historical and M6 notebooks **offline** with `nbformat`, Plotly and Pillow. To capture fresh results from the checkout, run `python3 -B tests/scenes.py --record /tmp/lysithea-scenes.ipynb` with a free license and a **new** path. Benchmark stored 3D values with `python3 -B tests/m5.py --run --checkout`. None of these checks runs during packaging. Saved animation examples include `tests/plot-animation.ipynb` and `tests/animation.ipynb`.
