# Mathematics, tables, plots and controls in Lysithea

[Lysithea](../README.md) · [User guide](GUIDE.md) · [Compatibility](GUIDE.md#compatibility-and-limitations)

- [Mathematics](#automatic-mathematics) · [Tables](#tables) · [Live controls](#interactive-mathematics) · [Animations](#animations)
- [2D plots](#automatic-2d-plots) · [Graphs and networks](#graphs-and-networks) · [Layouts](#combining-plots) · [3D previews](#interactive-3d-previews)

The kernel produces standard Jupyter output. What you see depends on the client. Try [The slope of a Gaussian](gaussian.ipynb) for an equation and a plot. Paths beginning with `tests/` refer to examples in the source tree.

## Automatic mathematics

Evaluate an expression normally, without a trailing semicolon. The kernel sends **one** result containing `text/plain` and, for supported values, a standard `text/latex` alternative enclosed in `$$…$$`. The client chooses what to display. This works without a TeX installation, Player, Qt or a second kernel. Validated exact [slider calculations](#interactive-mathematics) use the same mathematical notation. A formula that only substitutes slider values stays unevaluated; typesetting it does not grant permission to run more code.

Try `tests/math-m9.ipynb` for the basics or `tests/math-m17.ipynb` for complex roots, conditions and series. Both include saved results. Or run these examples in separate cells in a fresh session:

```wl
1/2 + 1/3
D[f[ArcTan[x]], x]
Inactive[Integrate][1/(1 + t^2), {t, 0, x}]
Inactive[Sum][x^k/k!, {k, 0, n}]
{α + β == 5, α - β == 1}
{{1, 1, 5}, {1, -1, 1}}
Piecewise[{{0, x < 0}, {x, x <= 1}}, 1]
Solve[x^2 + 1 == 0, x]
Integrate[Exp[-a x], {x, 0, Infinity}]
Series[Log[x], {x, 1, 3}]
MatrixForm[Eigenvalues[{{0, -1}, {1, 0}}]]
```

- **The result, not the input, is formatted.** The first example shows five sixths. `Integrate[1/(1 + x^2), x]` gives an arctangent; `Inactive[Integrate]` keeps the integral sign. Run `x^2 + 1`, `%`, then `Head[%]` in order: the last result is `Plus`, not a string or a formatting wrapper. Jupyter history stays plain. Silent requests skip rich output.
- **Numbers and functions.** Exact fractions, complex numbers, arithmetic, powers, roots, selected constants, Greek variables, subscripts, standalone superscripts, factorials and double factorials are supported. A principal `x^(1/3)` retains its fractional exponent; it is not `Surd[x,3]` for negative `x`. Functions include elementary functions, undefined one-letter functions, selected Bessel functions, Hermite and Legendre polynomials, harmonic numbers and some elliptic, gamma and hypergeometric functions. Complex components must be exact or machine numbers that can be shown without changing their values.
- **Solutions and conditions.** Equations, systems, piecewise cases, logical combinations, membership in the reals, integers or complex numbers and `ConditionalExpression` keep their conditions. Solutions such as `{{x -> -I}, {x -> I}}` keep both list levels. Each alternative must give immediate rules for the same distinct variables or simple function targets in the same order. Arbitrary rule lists are not assumed to be solutions.
- **Calculus.** Try `Inactive[D][f[x, y], {x, 2}, y]` or `Inactive[Integrate][x y, {x, 0, 1}, {y, 0, x}]`. Iterated integrals, sums and products accept simple bounds. Inactive limits support the usual real two-sided and one-sided directions. Taylor and Laurent series retain the center, integer powers and remainder order. Fractional-power series keep ordinary output.
- **Linear algebra.** Rectangular scalar matrices display automatically. Use `MatrixForm` to show a flat vector as a column. `Inactive[Det]` on a square matrix and `Inactive[Norm]` on a vector show the operation instead of its answer.
- Integers, ordinary reals, strings, flat vectors, ragged lists and unsupported forms keep ordinary output. A client may also fall back to plain text if it cannot render a particular formula. `TeXForm[42]` explicitly requests LaTeX even for an integer. It uses the Engine's own formatter, which can produce commands outside a client's subset. Do not use a string containing TeX to request typesetting.
- Automatic conversion walks held subexpressions and does not use general `TraditionalForm` or `MakeBoxes` formatting rules. It leaves inactive operands unevaluated and falls back for variables with custom formatting definitions. The ordinary plain representation still follows the session's output settings. This is not a sandbox for executing untrusted notebook code.
- The automatic pass has a one-second budget and checks the held expression (up to 512 leaves, depth 24, 64 KiB) and complete LaTeX (4 KiB including delimiters). Matrices are at most 10 × 10. Systems, solution alternatives, bindings per alternative, terms per logical connective and piecewise branches (excluding the default) are limited to 12 each. Iterated operators accept up to four specifications; series accept up to 16 stored coefficients. Unsupported or oversized parts cause the **whole** value to fall back rather than silently dropping terms. Graphics, animations and live controls retain their own formats.

## Tables

Try these in separate cells, or open `tests/tables.ipynb` in the source checkout and **Run All** in a fresh kernel:

```wl
stock = {<|"item" -> "tea", "count" -> 12|>, <|"item" -> "jam", "count" -> 4|>}
Dataset[stock]
Grid[{{"tea", 12}, {"jam", 4}}, Frame -> All]
TableForm[Table[{t, Sin[t], Cos[t]}, {t, 0., 1., 0.25}], TableHeadings -> {None, {"t", "sin(t)", "cos(t)"}}]
```

The kernel sends **one result**. Clients that understand `application/vnd.dataresource+json` can show a table. `text/plain` gives the dimensions, column names and every row. Strings are quoted and tabs and line breaks inside them are escaped. `Null`, `"Null"` and `""` are different. This is a display, not a spreadsheet export. Assignments and `%` keep the original Wolfram value; Jupyter history uses the displayed plain text.

- A flat association is one row. A list of associations needs the same nonblank string keys in the same order. A default `Dataset` can contain either, or a rectangular list of rows. The kernel inspects the evaluated result, including results of queries, without running the query again.
- `Grid` and `TableForm` take rectangular lists of rows. **The first row stays data.** Unnamed columns get `Column 1`, `Column 2`, etc. Supply distinct column names with `TableHeadings -> {None, {…}}` as above. `Frame -> All` and `Alignment -> Left` on a grid are accepted as decoration, not reproduced as styling. Bare lists of lists and `MatrixForm` never become Data Resources.
- Cells support ordinary Unicode strings, booleans, `Null`, exact integers from −9,007,199,254,740,991 to 9,007,199,254,740,991 and machine reals that round-trip through the JSON encoder unchanged. Mixed and all-null columns use `any`. No conversion of symbols, `Missing`, fractions, higher-precision numbers, nested cells or delayed rules to strings or nulls. Use machine inputs like `0.` in the wave example if you want numerical values rather than exact expressions.
- Automatic tables use the default output format and width without a custom `$PrePrint`. Unsupported ordinary results such as symbolic associations keep their normal formatting. Unsupported datasets (including nondefault display metadata) get a short notice rather than exposing internal structures. Dataset recognition depends on the evaluated representation in Engine 15. To request a Wolfram representation explicitly, try `InputForm[stock]`.
- A table must fit in full: 1–128 rows, 1–32 columns, at most 2,048 cells. Names are at most 128 UTF-8 bytes and string cells at most 4 KiB. The formatter also checks held size and depth, plain text (32 KiB) and compact bundle (256 KiB), with a one-second, 64 MiB conversion budget per result. Over-limit tables get a notice, never a partial table. These limits do not constrain your computation or symbolic history.

## Interactive mathematics

Run a **literal top-level expression** like this in a fresh cell. In a client supporting Jupyter Widgets v2, release the slider to replace the plot in place. There is no second cell execution.

```wl
Manipulate[Plot[Sin[a x], {x, 0, 10}], {{a, 2, "Frequency"}, 0.1, 10, 0.1},
  ContinuousAction -> False]
```

For a surface, change either or both parameters, then press **Update**. Rotation and zoom are separate client operations. Omit `ContinuousAction -> None` (and its preceding comma) to use release updates instead.

```wl
Manipulate[Plot3D[Sin[a x] Cos[b y], {x, -3, 3}, {y, -3, 3}],
  {{a, 2, "Frequency"}, 1, 5, 1}, {{b, 1.5, "Scale"}, 0.5, 3, 0.5},
  ContinuousAction -> None]
```

To recompute **during** a drag, request `ContinuousAction -> True`. The client may combine intermediate values. For expensive surfaces use release or the Update button. The example notebook `tests/widgets-m8.ipynb` contains six panels with saved starting results. Run each expression in its **own** cell:

```wl
Manipulate[Plot[{Sin[a x], Cos[b x]}, {x, 0, 2 Pi},
  PlotRange -> {-1.1, 1.1}, PlotStyle -> {Directive[Red, Thick], Blue},
  AxesLabel -> {"time", "wave"}, ImageSize -> {520, 280}],
  {{a, 1}, 0.1, 5, 0.1}, {{b, 2}, 0.1, 5, 0.1}, ContinuousAction -> True]
```

```wl
Manipulate[ParametricPlot3D[{(a + Cos[v]) Cos[u], (a + Cos[v]) Sin[u], Sin[v]},
  {u, 0, 2 Pi}, {v, 0, 2 Pi}, PlotRange -> All, PlotStyle -> Orange],
  {a, 2, 4, 0.25}]
```

```wl
Manipulate[Sin[a] + a^2, {a, 0, 4, 0.1}, ContinuousAction -> True]
```

```wl
Manipulate[TraditionalForm[y == a x^2 + b], {a, 1, 4, 1}, {b, -3, 3, 1}]
```

The same `execute_result` includes the view, plain text and, when applicable, the **initial** SVG, Plotly figure or LaTeX. A non-widget client can show a static result. Changing a parameter updates only the live output, not the original bundle or a saved notebook. Rerun the source after reopening or restarting; no automatic restoration or code execution on open is required. `Head[%]` after a supported input is `Manipulate`, not `Graphics` or a widget. Jupyter history records the initial plain fallback. Callbacks do not touch `In`, `Out`, `$Line` or the execution count.

### Supported expressions and controls

- One to three independent real parameters, **all used** in the formulas. Write `{a, min, max}`, `{a, min, max, step}`, `{{a, initial}, min, max, step}` or `{{a, initial, "Label"}, min, max, step}`. The initial value defaults to the minimum. The step is optional even with an initial value: an omitted step selects a decimal float grid of roughly 100–1,000 intervals. Explicit all-integer specs give integer sliders. Labels are plain strings up to 64 characters without controls or angle brackets.
- Use literal integers or machine reals of magnitude at most 1,000,000. Increasing ranges must span at least `10^-6`; use a positive step of at least `10^-8`, at most 100,000 intervals, and put both the initial value and maximum on the grid. Plot endpoints also accept `Pi` and literal multiples like `-Pi` or `2 Pi`. Use distinct `Global` symbols for parameters and coordinates. Their global values are neither read by the plot nor overwritten.
- Formulas use declared variables, numeric literals, `Pi`, `E`, addition, multiplication, integer powers from −8 to 8 and unary `Sin`, `Cos`, `Tan`, `Exp`, `Log`, `Sqrt`, `Abs`. Use `Sqrt[a]`, not a fractional exponent. Plot sampling uses numerical arguments.
- **Plots:** `Plot` and `PolarPlot` accept one formula or a list of 1–8. `ParametricPlot` accepts one coordinate pair and one domain. `Plot3D` accepts one formula; `ParametricPlot3D` accepts one coordinate triple and **two** domains (surface, not space curve).
- **Plot options:** literal, non-repeated rules for `PlotRange` (e.g. `All`, `{-1,1}` or one range per axis), `AxesLabel` (short plain strings or `None`) and `PlotStyle` (supported named colors, `RGBColor`, `GrayLevel`). For multiple curves give one style per curve, or a common style. In 2D use e.g. `Directive[Blue, Thick, Dashed]` and `ImageSize -> 400` or `ImageSize -> {480,300}` (32–2048 pixels per side). 3D needs one solid opaque color. The usual [SVG](#automatic-2d-plots) and [3D](#interactive-3d-previews) conversion limits apply; clipping a 3D face is unsupported.
- **Mathematics:** a finite real calculation gives `text/plain` (machine arithmetic, up to 12 significant digits). With free display letters `x`, `y`, `z`, `t`, or a binary `==`, the result also includes `text/latex`. A parameter takes precedence over a display letter. Expressions are shown by substitution, **not** simplified or solved. An outer `TraditionalForm` or `TeXForm` requests typesetting even for a number. This is a small formatter, not arbitrary TeX, `MakeBoxes` or a general evaluator.
- Only one optional final `Manipulate` rule: `ContinuousAction -> False` (default release behavior), `True` (continuous) or `None` (manual). No general `Dynamic`, arbitrary functions, initialization, custom setters or dependency tracking.
- Validation happens **before** evaluating direct `Manipulate` input because the Engine can evaluate bounds and options even when the body is held. Rejected direct expressions remain inside `HoldComplete` and get a text notice. A trailing `;` suppresses the direct form. Looking up a value, assignments, printing, completion, silent requests and `user_expressions` do not create panels. Ordinary nested Wolfram code, explicit evaluation, hooks and assignments still have normal Wolfram semantics; this is not a sandbox for untrusted notebooks. `ListAnimate` remains a separate, precomputed path.

### Three controls and exact results

See `tests/widgets-m10.ipynb`. Three numeric controls share the same grids, update modes and aggregate limits. Ordinary controls and plot coordinates with upvalues are refused before name inspection. Delayed values alone are supported. Changing `Manipulate` defaults prevents new panels.

```wl
Manipulate[Plot[a Sin[b x + c], {x, 0, 2 Pi}, PlotRange -> {-3, 3}],
  {{a, 1, "Amplitude"}, 0.5, 2.5, 0.5}, {{b, 1, "Frequency"}, 1, 4, 1},
  {{c, 0, "Phase"}, -3, 3, 0.25}, ContinuousAction -> True]
```

A **separate exact subset** computes one result on release. Run these in separate cells:

```wl
Manipulate[D[Sin[a x], x], {a, -10, 10, 1}]
```

```wl
Manipulate[Expand[(x + a)^3], {a, -10, 10, 1}]
```

The other single-result templates are `D[Cos[a x], x]`, `D[Exp[a x], x]`, `Expand[(x + a)^8]` and `Integrate[Sin[a x], x]`. Use exactly `{a, lo, hi, 1}` with integer literals `-10 ≤ lo < hi ≤ 10`, starting at `lo`. **Any panel containing the integral requires `1 ≤ lo < hi ≤ 10`.** The `Global` names `a` and `x` are fixed syntax, not variables read by the computation. No labels, extra options, floats, other degrees or general calculus. Each answer is checked before plain text and LaTeX rendering. The entire exact panel shares a four-second / 128 MiB budget. Changed symbolic defaults or assumptions can disable it until restored.

**Two literal `Column` panels** use the same exact grids. At 3 the first gives `3 Cos[3 x]`, `-Cos[3 x]/3` and three sine cycles. Try −3, 0 and 3 in the second. Each change replaces three ordered results together. Saved output includes a four-line summary of the initial parameter, both results, the plotted function and its domain (plain text and equivalent HTML), not just one formula or graphic. Arbitrary `Column` contents are not evaluated.

```wl
Manipulate[
  Column[{D[Sin[a x], x], Integrate[Sin[a x], x], Plot[Sin[a x], {x, 0, 2 Pi}]}],
  {a, 1, 10, 1}]
```

```wl
Manipulate[Column[{a^2, Expand[(x + a)^3], Plot[(x + a)^3, {x, -5, 5}]}],
  {a, -3, 3, 1}]
```

### Finite numeric choices

See `tests/widgets-choices.ipynb`. Ordinary formulas and plots can mix sliders and selection controls, up to three controls in total. A literal list gives a Dropdown; use `ControlType -> RadioButtonBar` for RadioButtons or `ControlType -> PopupMenu` for an explicit Dropdown. Run these examples in separate cells:

```wl
Manipulate[y == a x^2, {a, {-3, -0.5, 1, 2.5}}]
```

```wl
Manipulate[Plot[a Sin[b x], {x, 0, 2 Pi}, PlotRange -> {-3, 3}],
  {{a, 1, "Amplitude"}, {0.5 -> "Half", 1 -> "Unit", 2 -> "Double"}, ControlType -> RadioButtonBar},
  {{b, 1, "Frequency"}, 1, 5, 1}, ContinuousAction -> None]
```

Use 2–8 distinct integer or machine-real literals (magnitude ≤1,000,000), either all bare or all `number -> "label"`. Labels are nonempty plain strings up to 64 characters, without controls or angle brackets. The first item is the default; an explicit initial value must match a listed literal, including its numeric type. Ordering is preserved. The kernel maps indices to numbers, never labels to code. `ContinuousAction -> None` waits for **Update** across all controls. No boolean/string values, computed lists or selection controls in the exact calculus and `Column` templates.

**The fixed function selector** is separate. Only this literal order, variable names and pole-free interval are supported; the kernel selects a fixed numeric function by index, never by interpreting a label.

```wl
Manipulate[Plot[f[x], {x, -1, 1}], {f, {Sin, Cos, Tan}}]
```

### Protocol and lifetime

`src/WidgetUtilities.wl` opens `jupyter.widget` comms with metadata version `2.1.0`. Sliders, Dropdowns and RadioButtons, an optional Button and Output precede the VBox referencing them as `IPY_MODEL_<id>`. Controls use `@jupyter-widgets/controls` 2.0.0 and Output uses `@jupyter-widgets/output` 1.0.0. The `application/vnd.jupyter.widget-view+json` view is version 2.0. The kernel owns `OutputModel.outputs` (one or three `display_data` records, empty `msg_id`), not stream capture. It answers `request_state` without rendering, accepts just an on-grid numeric `value` patch, a selection `index` (zero-based integer within that control's list) or a button `custom` click. Accepted selection changes get `echo_update`; clearing the required selection (`index: null`) gets an authoritative `update` restoring the current index without redrawing. Output and state replies remain authoritative `update` messages. No frontend source, output patches, binary payloads or client-created models. Comms get busy/idle with their own parent, not a shell reply, `execute_input` or cell-wide clear.

There are at most 16 panels per kernel. Opening another closes the oldest. Closing any member releases its whole panel; shutdown or restart drops all panels. Input is capped at 128 leaves, depth 20 and 16 KiB of Wolfram expression storage. Rendering has a ten-second and 256 MiB working budget, an 8 MiB rich-data storage cap and the existing graphics conversion limits. Changing defaults of any supported plot family, `Graphics` or `Graphics3D` disables live plotting to avoid inherited callbacks. Initial rendering failure gives text instead of a broken widget. Interrupt or failure during an update puts an error in that Output only; change the value or press **Update** again to retry.

**Long plotting sessions:** the panel limit does not bound total Engine memory. On Linux with Engine 15.0.0, repeatedly computing a sine `Plot` increased memory even in a standalone test without Jupyter. For expensive plots, prefer updates on release or a manual **Update** button where supported. Restarting releases the process but loses live variables and controls.

## Animations

**Moving plots.** Try this in one cell:

```wl
ListAnimate[
  Table[Plot[Sin[x + t], {x, 0, 2 Pi}], {t, 0, 6, .2}],
  10]
```

This generates 31 frames at 10 fps. For a steady scale when the data changes, set the same `PlotRange` and `ImageSize` in each plot. Use equally sized, precomputed 2D graphics supported by the SVG renderer below. The SVG renderer also supports animated sequences of simple shapes with colored or transparent backgrounds.

Lysithea converts the frames together using `rsvg-convert` from `librsvg`. No display or Player is needed. If the converter is missing or any frame is unsupported, the whole animation falls back to text.

- **Arch package:** Install `librsvg` at any time. The package already specifies `/usr/bin/rsvg-convert`; no rebuild is needed.
- **Manual build:** `build.py` records the converter’s absolute path in the kernelspec (`LYSITHEA_RSVG_CONVERT`) if it finds the tool or you pass `--rsvg-convert PATH`. If neither happened, rebuild after installing `librsvg`.

**Image sequences.** No external converter is needed. Evaluate these in separate cells:

```wl
frames = Table[
  Image[Table[Boole[Abs[y - 45 - 30 Sin[x/18. - k Pi/12]] > 2], {y, 90}, {x, 240}]],
  {k, 0, 23}];
```

```wl
AnimatedImage[frames, FrameRate -> 12]
```

Or use `ListAnimate[frames, 12]`. These are alternatives, not two steps. No `Get`, export or client-specific command is needed. A saved notebook plays offline in clients with animated PNG support. Some clients will show only the first frame. In Iocaste and Ersa with native playback, press **Play** or drag the frame slider.

Lysithea adds an 8-bit animated PNG under the standard `image/png` key alongside plain text. Playback controls belong to the client; repetition, direction and autoplay settings are not a portable part of the interface. `AnimatedImage` uses its explicit frame rate or derives timing from its duration. For the simple `ListAnimate` form, a numeric second argument or `AnimationRate -> n` sets frames per second; the preview uses 10 fps when automatic. The original values in `Out` and assignments are unchanged. A list by itself remains a list, and `;` suppresses output as usual.

Use **2–100 equal-sized frames** of one kind, up to 8,192 pixels per side, 64 MiB of full RGBA canvases combined, and 20 ms to 60 seconds per frame. Display conversion has a five-second limit and a 12 MiB PNG limit before base64. For plots, the intermediate tiled image must also fit the canvas limits. The converter reads only generated SVG, not Wolfram code. `ListAnimate` support depends on Engine 15's standard held form and accepts a narrower set of literal plot data than static display. `Animate` and general `Manipulate` are not sampled. No built-in is redefined for animation.

The kernel produces the same Jupyter representations for all clients. Wolfram-specific evaluation and formatting belong in Lysithea, not in a notebook engine or desktop.

## Automatic 2D plots

Try these cells in order. No setup cell is needed:

```wl
p = Plot[Sin[x], {x, 0, 2 Pi}, ImageSize -> 400]
```

```wl
{Head[p], Head[%]}
```

Expect a sine curve and `{Graphics, Graphics}`. Assignments and `Out` remain symbolic. A trailing `;` suppresses output. Each displayed result gets its own MIME bundle.

```wl
Plot[Sin[x], {x, -Pi, Pi}, Frame -> True, Axes -> False,
  FrameLabel -> {x, "sin(x)"}, GridLines -> Automatic, ImageSize -> 420]
```

Open `tests/graphics.ipynb` in the source tree for 16 saved examples. Try these in separate cells:

```wl
Plot[{Sin[x], Cos[x]}, {x, 0, 2 Pi}, PlotLegends -> {"sine", "cosine"}]

ContourPlot[x^2 + 2 y^2, {x, -2, 2}, {y, -2, 2}]

DensityPlot[Sin[x] Cos[y], {x, -3, 3}, {y, -3, 3},
  PlotPoints -> 17, MaxRecursion -> 0, PlotLegends -> Automatic]

BarChart[{3, -2, 5, 1}, ChartLabels -> {"A", "B", "C", "D"}]
```

Lysithea converts **the geometry already computed by the Engine** to `image/svg+xml`. It does not rerun your function or start Player. No external converter is needed for static plots. Different options, data or Engine versions can produce different geometry for the same plotting command.

- **Plots and fields:** common `Plot`, `ListPlot`, `ListLinePlot`, parametric and filled plots, contour bands, regions, arrays, matrices, vector fields and streamlines. A complete rectangular density mesh with supported opaque vertex colors uses an embedded PNG interpolated in display RGB, with vector axes and labels. The client must support embedded images in SVG.
- **Statistics:** common histograms, bars, box plots, error bars and selected distribution and quantile plots. Hover and click behaviors are not reproduced. Engine 15 itself can report a missing front end while evaluating e.g. `MatrixPlot` or `DistributionChart`, even when it returns usable geometry.
- **Drawing:** lines, points, polygons, disks, circles, ellipses, arcs, sectors, rectangles, solid arrows, quadratic and cubic Bézier curves, open uniform quadratic and cubic B-splines, small numeric rasters and selected affine transformations. Give `Rotate` and `Scale` an explicit pivot. For pie sectors use `Disk[center, radius, {start, end}]` in `Graphics`; the dynamic form of `PieChart` is not supported.
- **Labels and scales:** short literal text and `Inset`, selected colors, font sizes, bold and italic, linear and logarithmic axes, numeric and scientific ticks, full frames, grids, clipping, `Prolog` and `Epilog`. Simple right-hand line and swatch legends and selected color bars are supported. Layout, font metrics, colors and tick placement are approximate.

**Text remains available.** An unsupported visible component, such as a rotated inset, partial frame, custom tick generator or unsupported color mapping, rejects the entire preview. Plain lists of graphics are not rendered individually. An existing `Image` still gets a native PNG.

Conversion is limited to two seconds, 10,000 drawn coordinates, 32–2,048 pixels per side and a 1 MiB SVG body. `Raster` accepts up to 4,096 cells per array. Density images share a 262,144-pixel budget. If a large field falls back, try fewer `PlotPoints`, lower `MaxRecursion` or a smaller `ImageSize`; these are explicit changes to your input, not automatic retries.

## Graphs and networks

Open `tests/graphs.ipynb` for saved examples or try a weighted path:

```wl
Graph[{DirectedEdge[1, 2], DirectedEdge[2, 3]},
  VertexCoordinates -> {{0, 0}, {1, 1}, {2, 0}}, VertexLabels -> "Name",
  EdgeWeight -> {2, 3}, EdgeLabels -> "EdgeWeight"]
```

The result includes a static SVG and plain text. The diagram works offline, but its vertices aren’t draggable. `Out` retains the `Graph`, so you can still use it in graph calculations.

- **`Graph`:** directed and undirected edges, isolated vertices, loops and parallel edges. Use integers, short strings or simple unassigned symbols as vertices. Show names, indices, numeric weights or short custom labels. Simple colors, vertex sizes, edge thicknesses, backgrounds and string titles are supported.
- **Layout:** supply 2D `VertexCoordinates`, leave `GraphLayout` on `Automatic` or choose a supported layout such as `"CircularEmbedding"`, `"SpringEmbedding"` or `"LayeredDigraphEmbedding"`. Sizes, edge routing, arrowheads and label placement are approximate. Edges can cross.
- **`GraphPlot`:** selected straight-edge `Graphics` results from Engine 15, up to 128 vertices without names or 32 with names, and 256 edges. Lysithea uses the computed geometry rather than laying out the graph again.

`Graph` previews accept 1–128 vertices and up to 256 edges, with at most two loops per vertex and three edges per pair counting both directions. Keep string labels to 32 characters, titles to 64 and numeric `ImageSize` widths to 128–1,024 pixels. `GraphEmbedding` has half a second within the [2D conversion limits](#automatic-2d-plots).

**Fallback is all or nothing.** Tagged edges, ambiguous label or style rules and unsupported options such as custom drawing functions leave the entire figure as text. The same applies if a limit is exceeded or an edge or label cannot fit.

## Combining plots

Use `Row`, `Column` or a rectangular `Grid` to return one static figure. For example:

```wl
Row[{Plot[Sin[x], {x, 0, 2 Pi}], Plot[Cos[x], {x, 0, 2 Pi}]}]
```

```wl
Column[{
  D[Sin[3 x], x],
  Integrate[Sin[3 x], x],
  Framed[Plot[Sin[3 x], {x, 0, 2 Pi}]]
}, Alignment -> Center]
```

Open `tests/layouts.ipynb` for twelve saved examples. The figure is a single SVG with a plain-text alternative. `Out` retains the original expression. Only layouts containing a supported 2D graphic or graph use this path. A grid of scalar data can still be a [table](#tables); standalone formulas keep their usual typesetting.

- Use a string separator with `Row`. `Grid` and `Column` accept simple `Alignment` (`Left`, `Center`, `Right`), numeric `Spacings` and `Frame` options. `Frame -> All` draws cell dividers. Sizes and spacing approximate desktop layout; set `ImageSize` on individual plots to control their proportions.
- Use `Labeled` for short titles and captions on the four sides, `Framed` for margins and solid colors, or a supported right-hand legend. Short `Text`, strings, simple `Style` and selected numbers, powers and trigonometric expressions can sit next to plots. Formulas use **linear notation** inside the SVG, not a TeX engine.
- `Inset[plot, {x,y}]` centers a supported graphic at a data position at its natural size. For a detail on top of a plot, try `Epilog -> Inset[detail, Scaled[{0.75,0.75}], Center, Scaled[0.3]]`. The center is measured from the lower left and the width is 30% of the plotting area. A numeric width uses data units.

**Without a front end**, Engine 15 can issue messages and leave sizing calculations unresolved when evaluating `GraphicsRow`, `GraphicsColumn` or `GraphicsGrid`. Lysithea can lay out some intact matrices of evaluated plots, but cannot recover arbitrary dividers or positioning. Prefer the ordinary forms above to avoid those messages.

The entire layout shares the 2D conversion limits, including repeated plots. Allow at most 16 graphics, 32 cells per grid, 64 layout nodes, eight levels and 96 characters per caption. The renderer checks up to 100,000 leaves, depth 64 and 128 MiB of temporary working memory. Unsupported children, including live controls, animations or 3D scenes, and over-limit layouts fall back as a whole rather than silently losing a panel.

## Interactive 3D previews

Evaluate an ordinary surface in a code cell:

```wl
Plot3D[Sin[x y], {x, -2, 2}, {y, -2, 2}]
```

Or try a parametric surface:

```wl
ParametricPlot3D[
  {(2 + Cos[v]) Cos[u], (2 + Cos[v]) Sin[u], Sin[v]},
  {u, 0, 2 Pi}, {v, 0, 2 Pi}]
```

In Iocaste with OpenGL, drag to rotate, Shift+drag to pan and scroll to zoom. **Reset** restores the initial view. Right-click the plot and select **Export as PNG…** to save the current view separately. Try `tests/scenes-m6.ipynb` for four saved interactive examples or `tests/scenes-3d.ipynb` for historical outputs that also contain PNGs. No setup cell, Plotly installation, JavaScript or kernel connection is required for viewing or exporting a saved scene in Iocaste.

Open `tests/geometry.ipynb` for twelve saved examples, or try these individually:

```wl
Graphics3D[{Red, Sphere[], Blue, Cuboid[{2, 0, 0}]}]
```

```wl
ParametricPlot3D[{Cos[t], Sin[t], t/3}, {t, 0, 4 Pi}]
```

```wl
Plot3D[Sin[x y], {x, -2, 2}, {y, -2, 2}, ColorFunction -> "Rainbow", Mesh -> None]
```

Lysithea converts the **evaluated** `Graphics3D` to standard Plotly `mesh3d` faces and/or `scatter3d` paths and markers. It does not rerun the plot, resample the function or change `Mesh` options. Assignments and `%` still give `Graphics3D`.

- **Solids:** use numeric `Sphere`, `Cuboid`, `Cylinder`, `Cone`, two-point `Arrow`, open constant-radius `Tube`, `Tetrahedron` with four explicit vertices, or `Polyhedron` with consistently oriented, closed indexed faces. Curved solids are approximated with triangles. Tubes have flat ends and mitered bends. For a region, try `Show[BoundaryDiscretizeRegion[Cuboid[]]]` explicitly; the converter does not inspect opaque region internals.
- **Paths and points:** use `Line` and `Point` alone, in a `GraphicsComplex` or alongside solids. `AbsolutePointSize` sets the marker diameter in pixels; relative `PointSize` uses a 360-pixel reference. Use `Sphere` instead for a size that changes with zoom.
- **Color:** opaque polygons can have different colors. A single `GraphicsComplex` can supply `VertexColors` for the whole mesh. Use `VertexColors -> None` on its lines to draw them in one color. Two surfaces in one `Plot3D` can retain distinct colors.
- **Fallback:** every client receives plain text. Transparency, clipped geometry, unsupported children, styles or options reject the whole preview. There is no automatic static PNG; a viewer without a compatible renderer may show only text. Saved alternatives remain until the output is replaced.

For example, try a custom view with the axes independent of the frame:

```wl
Plot3D[Cos[x] Sin[y], {x,-Pi,Pi}, {y,-Pi,Pi},
  AxesLabel->{x,y,"height"}, Ticks->{{{-Pi,"−π"},{0,"0"},{Pi,"π"}},Automatic,{-1,0,1}},
  Background->RGBColor[.94,.96,1], Boxed->False, BoxRatios->{3,2,1},
  ViewPoint->{2,-3,2}, ViewProjection->"Orthographic"]
```

`layout.scene` carries an opaque background (white by default), individual axes with titles, tick arrays and non-clipping ranges, data or manual proportions, and a centered +Z-up camera. `layout.meta.sceneBox` is a boolean hint for `Boxed`, **not** an axis switch. Plotly itself need not draw that frame. Bare `Graphics3D` defaults to no axes and a box. Ordinary `Plot3D` supplies axes and `{1,1,0.4}` proportions; parametric surfaces normally use data proportions.

This is a preview. Automatic tick positions, numeric text, camera distance, lighting, shading and placement of labels can differ from Player. Use simple strings or symbols for labels, and `Automatic`, `None`, numeric positions or `{position,label}` pairs for each axis's ticks. A maximum of 64 ticks per axis and 128 UTF-8 bytes per plain label or title applies. Unsupported options such as tick callbacks, styled labels, non-default axis origins, polar cameras and transparency reject the preview. The converter does not call user tick generators or release held labels. Use trusted notebooks only; these limits apply to display, not notebook evaluation.

Lysithea processes common indexed faces in batches using Wolfram's built-in virtual machine. It caches only the conversion code, not previous plots. Uncertain or concave faces still go through the general triangulator. This speeds up producing an interactive figure, not sampling the function or rotating an existing output.

The whole scene shares a five-second conversion deadline and a 128 MiB working-memory limit. Allow up to 250,000 input leaves, depth 48, 20,000 vertices, 40,000 triangles, 120,000 references, 3–16 corners per face, 1,024 paths or point sets, 32 scatter traces and 65,536 scatter samples including gaps. An unsupported or oversized scene gets text instead. Standalone 3D preview navigation needs no widget runtime.
