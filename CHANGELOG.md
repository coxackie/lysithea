# Lysithea changelog

## 0.1.1 — Beta (2026-12-30)

### Fixes

- On Linux, wait for Wolfram Engine to exit before the launcher reports a
  successful shutdown. This prevents a normal restart from starting a new
  Engine while the previous one is still exiting.

- Keep notebook variables such as `line`, `data` and `reply` separate from
  kernel internals. Assignments now survive across cells without changing
  the request loop.

### Notebook output

- Preview small [graphs and networks](docs/OUTPUTS.md#graphs-and-networks)
  as static SVGs, including directed edges, loops, parallel edges and weight
  labels. See `tests/graphs.ipynb` for saved examples.

- Typeset more [mathematical answers](docs/OUTPUTS.md#automatic-mathematics),
  including complex numbers, solution rules, conditions, Taylor and Laurent
  series, iterated calculus and selected special functions. See
  `tests/math-m17.ipynb` for saved examples and ordinary text fallbacks.

- Extend [interactive 3D previews](docs/OUTPUTS.md#interactive-3d-previews)
  to opaque solids, tubes, arrows, standalone paths, point clouds and colored
  surfaces. See `tests/geometry.ipynb` for twelve saved examples.

- [Combine plots](docs/OUTPUTS.md#combining-plots), captions and simple formulas
  in a single SVG. Add graphical insets, labels, frames and nested layouts.
  See `tests/layouts.ipynb` for twelve examples.

- Render more [scientific 2D plots](docs/OUTPUTS.md#automatic-2d-plots) without
  Player, including contour and density fields, vector plots, histograms, bars
  and box plots. Add curves, sectors, rasters, selected transforms, log scales,
  styled labels and legends. See `tests/graphics.ipynb` for saved examples.

- Display small rectangular `Dataset`, `Grid`, `TableForm` and association
  results as [tables](docs/OUTPUTS.md#tables) with quoted plain text and a
  standard Jupyter Data Resource. Bare matrices keep their mathematical layout.

### Upgrading

[Upgrading from 0.1.0](docs/INSTALL.md#upgrading) keeps the `lysithea` kernel ID.
Existing notebooks need no changes. The Arch package version is `0.1.1-1`.

## 0.1.0 — First public beta (2026-12-26)

- Run Wolfram Language cells in a local Wolfram Engine. Select **Wolfram Language
  (Lysithea)** in Jupyter or use `lysithea` on the command line. The kernel ID
  stays the same across Engine versions.
- Complete and inspect symbols, use session history and interrupt a running
  evaluation without restarting. The native WSTP launcher and in-process
  heartbeat use one licensed Engine per session.
- Display typeset mathematics, SVG plots, PNG images and animations, and
  interactive Plotly 3D previews without starting Player. Unsupported results
  can fall back to text.
- Remove the implicit cloud deployment for `Interact[expr]`. The kernel no longer
  unwraps this input or checks cloud connectivity to display results. Explicit
  cloud commands in notebook code are unchanged.
- Adjust selected `Manipulate` expressions with Jupyter Widgets v2. Supported
  controls include up to three numeric parameters, dropdowns and radio buttons.
- Build from source with Python and a C17 compiler. Python is not needed to run
  the kernel. Linux x86-64 is the primary target; macOS and Windows are experimental.

### Installation notes

The Arch package is `lysithea` **0.1.0-1**. It conflicts with the private
`jupyter-wolfram-language` package, which may already register `lysithea`
or `wolframlanguage15`. The runtime now lives in `PREFIX/lib/lysithea/`.
[Check ownership before switching](docs/INSTALL.md#switching-from-a-private-build).
There is no automatic migration, alias or notebook rewrite.

Manual builds now include the original MIT notice at `PREFIX/lib/lysithea/LICENSE`.
The Arch package also retains `/usr/share/licenses/lysithea/LICENSE`.

Lysithea is based on [WolframLanguageForJupyter 0.9.3](https://github.com/WolframResearch/WolframLanguageForJupyter/tree/9a26ac78743cc47084c9c99ff75c5aee2657a409).
The upstream paclet identity is unchanged. [MIT license](LICENSE).
Copyright 2018 Wolfram Research Inc. Changes copyright © 2026 Lysithea contributors.
