# Lysithea

**A Wolfram Language kernel for Jupyter.** Differentiate a function, plot the
result or explore a family of curves with a slider. Lysithea runs your cells
in a local Wolfram Engine. The kernel needs no Python runtime or Jupyter server.

*Lysithea is an independent fork, not affiliated with or endorsed by Wolfram
Research. You supply and activate Wolfram Engine separately.*

**[Install for your user](#build-from-source)** · [User guide](docs/GUIDE.md) · [Math, tables and plots](docs/OUTPUTS.md)

![Lysithea results in Iocaste: a typeset derivative and a plot of a blue Gaussian curve with its slope in orange.](docs/gaussian.webp)

## Try it in a notebook

Open [The slope of a Gaussian](docs/gaussian.ipynb) in a notebook editor
such as [Iocaste](https://github.com/coxackie/iocaste). The equation and
plot are saved in the notebook, so you can read it without starting the Engine.

Select **Wolfram Language (Lysithea)**. Iocaste may shorten this to
**Wolfram Language**. Change `Exp[-x^2]` to `Exp[-2 x^2]` and run both code
cells in order. What happens to the steepest slope as the curve gets narrower?

In a client with Jupyter Widgets v2 support, try a [live slider](docs/OUTPUTS.md#interactive-mathematics)
in a new cell:

```wl
Manipulate[Plot[Exp[-a x^2], {x, -3, 3}], {a, 1, 5, 1}]
```

## Build from source

On Linux x86-64, install the [build dependencies](docs/INSTALL.md#manual-build),
including Wolfram Engine 15 or later with its SDK (tested on 15).
If Lysithea is already installed, [check the registration first](docs/INSTALL.md#switching-from-a-private-build):
this command overwrites `kernel.json` in the target directory.

From the source directory, install **for your user only**, without `sudo`:

```sh
python3 build.py --prefix "$HOME/.local"
```

This also [registers the kernel](docs/INSTALL.md#check-kernel-discovery) in
`~/.local/share/jupyter/kernels/lysithea/`. Restart your client and
[try the notebook](#try-it-in-a-notebook). Each session uses one licensed
Engine process. Only run notebooks you trust.

**0.1.0 beta.** [Upgrading](docs/INSTALL.md#switching-from-a-private-build) · [Arch Linux](docs/INSTALL.md#arch-linux) · [Uninstall](docs/INSTALL.md#uninstall)

## License and attribution

Based on [Wolfram Research’s WolframLanguageForJupyter 0.9.3](https://github.com/WolframResearch/WolframLanguageForJupyter/tree/9a26ac78743cc47084c9c99ff75c5aee2657a409).
The original paclet identity and Wolfram contexts are unchanged. Wolfram
Engine and its SDK are proprietary, licensed separately and not bundled.
The adapter’s license grants no rights to use or redistribute them.

---

[Release notes](CHANGELOG.md) · [Compatibility](docs/GUIDE.md#compatibility-and-limitations) · [Testing](docs/TESTING.md) · [Report an issue](docs/GUIDE.md#reporting-issues) · [Contributing](CONTRIBUTING.md)

**Use of AI:** Lysithea’s design, planning and implementation decisions are
human-led. AI tools are used extensively to write the code.

[MIT license](LICENSE). Copyright 2018 Wolfram Research Inc.
Changes copyright © 2026 Lysithea contributors.
