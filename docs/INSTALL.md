# Installing Lysithea

[Lysithea](../README.md) · [Install for your user](#install-for-your-user) · [Check discovery](#check-kernel-discovery) · [Arch Linux](#arch-linux) · [Upgrading](#upgrading) · [Uninstall](#uninstall)

Check [platform and client support](GUIDE.md#compatibility-and-limitations) first. A manual build installs the kernel and its registration. The guides and [sample notebook](gaussian.ipynb) are in the source tree and in the Arch package.

## Build and install

Choose **one** method: [install for your user](#install-for-your-user) from source or use the [system-wide Arch package](#arch-linux). If you have a private build, [check its registration first](#switching-from-a-private-build).

### Manual build

Install:

- Wolfram Engine 15 or later (tested on 15) with its LibraryLink headers, WSTP DeveloperKit and shared WSTP library;
- a C17 compiler, ZeroMQ headers and library, and Python 3.9+ (standard library, build only);
- optionally, `rsvg-convert` from `librsvg` for animations of supported 2D plots. Static SVG and image sequences do not need it.

### Install for your user

On Linux, use your existing Wolfram Engine and [build dependencies](#manual-build). The Engine can be installed system-wide.

**Already installed?** Shut down running Lysithea kernels and [check the upgrade instructions](#upgrading) first. The command overwrites `~/.local/share/jupyter/kernels/lysithea/kernel.json`.

From the Lysithea source directory, run **without `sudo`**:

```sh
python3 build.py --prefix "$HOME/.local"
```

This one command installs both parts:

- `~/.local/lib/lysithea/` — the launcher, adapter files and original MIT notice (`LICENSE`);
- `~/.local/share/jupyter/kernels/lysithea/kernel.json` — the Jupyter registration, with absolute paths to those files.

Do **not** run `jupyter kernelspec install --user` as a second step. You don't need the Jupyter CLI to install the kernel or use it in Iocaste. To update your manual installation, rerun the command with the same prefix.

### Check kernel discovery

Restart the notebook client. Look for **Wolfram Language (Lysithea)**, or **Wolfram Language** in Iocaste. Try `6 * 7`; expect `42`.

To check registration **without starting the Engine**, use either command if installed:

```sh
jupyter kernelspec list   # lysithea should point to ~/.local/share/jupyter/kernels/lysithea
cyllene list              # look for lysithea in the first column
```

If the kernel is missing or the wrong copy appears, check `jupyter --paths` in the client's environment. A Python environment may have its own registration. Cyllene and Iocaste use `JUPYTER_DATA_DIR` or, by default, the Linux user data directory (`XDG_DATA_HOME` or `~/.local/share`) plus `/jupyter`.

To give your installation priority, set this **before starting the client** in the same shell. Close any existing client first. For a different prefix, replace `$HOME/.local` with that prefix:

```sh
export JUPYTER_PATH="$HOME/.local/share/jupyter${JUPYTER_PATH:+:$JUPYTER_PATH}"
```

Use the data directory, not its `kernels/` subdirectory. Check discovery again rather than copying or re-registering the kernel.

### Build options and staging

Keep `build.py`, `VERSION` and `LICENSE` at the source root, alongside `src/`. The build compiles the native code in `src/`, reads `src/kernel.json.in` and copies `src/*.wl`, `VERSION` and the unchanged `LICENSE` beside the native binaries. The installed adapter has no `src/` subdirectory.

`build.py` finds `WolframKernel` on `PATH` and follows symlinks to locate the SDK without starting the Engine. Override discovery with `--kernel` (executable), `--engine` (directory containing `SystemFiles`) or `--wstp` (target `CompilerAdditions` directory). The corresponding environment variables are `WOLFRAM_KERNEL`, `WOLFRAM_ENGINE` and `WSTP_DIR`. Unix builds honor `CC`, `CPPFLAGS`, `CFLAGS` and `LDFLAGS`. Use `--rsvg-convert PATH` to pin the optional converter. Rebuild after moving the Engine or changing incompatible libraries.

On Linux the launcher looks beside itself for a symbolic link to the Engine's `libWSTP64i4.so`. Keep the SDK installed; the library itself is not copied or redistributed.

Use `--prefix` for a working installation. To **stage without installing**, use `python3 build.py --prefix /usr --destdir STAGING_ROOT` with a fresh, empty directory. The generated paths refer to `/usr`, not the staging root.

**Experimental, not yet verified on native hosts:**

- macOS: use `--engine` pointing at the application's `Contents` directory, with a matching WSTP dylib and ZeroMQ development files. The launcher consumes blocked SIGINT using `sigpending`/`sigwait` rather than Linux's `sigtimedwait`.
- Windows x64: run `python build.py --prefix ... --engine ...` from a Visual Studio developer prompt with `cl`, the WSTP `wstp64i4m.lib` import library and ZeroMQ headers/import library (`INCLUDE`, `LIB`, optional `ZMQ_LIBRARY` instead of `libzmq.lib`). Make the required DLLs available on `PATH`. The client must supply Jupyter's inherited `JPY_INTERRUPT_EVENT` handle.

### Arch Linux

On Arch Linux x86-64, install `base-devel` and `git`. Install and activate
Wolfram Engine separately. Its package must provide `wolframengine>=15` and
include the [SDK](#manual-build). See the [wolframengine AUR entry](https://aur.archlinux.org/packages/wolframengine).
`makepkg` doesn’t fetch AUR dependencies.

For a fresh install, clone the [lysithea AUR recipe](https://aur.archlinux.org/packages/lysithea):

```sh
git clone https://aur.archlinux.org/lysithea.git
cd lysithea
```

Review the `PKGBUILD` and accompanying files. If you trust them, run `makepkg -si`
as a regular user. This can install Python for the build and `zeromq` from the
official repositories. Add `librsvg` for [plot animations](OUTPUTS.md#animations).

The package registers `lysithea` in `/usr/share/jupyter/kernels/lysithea/` and
installs the notice at `/usr/share/licenses/lysithea/LICENSE`. Don’t mix package
and manual installs in the same prefix or register the kernel twice. No separate
`build.py` or `jupyter kernelspec install` step is needed.

## Upgrading

To upgrade from **0.1.0** to **0.1.1**, shut down running Lysithea kernels first.
Use the same installation method:

- **Manual build:** rerun [the install command](#install-for-your-user) from
  the new source tree with the same prefix.
- **Arch Linux:** review the updated [AUR recipe](#arch-linux) and check that
  `pkgver` is `0.1.1` before running `makepkg -si` in the recipe directory.
  Do not run `build.py` separately.

Restart the client and [check discovery](#check-kernel-discovery). The kernel ID
remains `lysithea`; you do not need to reselect it or rewrite notebooks.
For an older private installation, follow the steps below instead.

## Switching from a private build

Shut down the kernels and back up your notebooks first. The old Arch package
`jupyter-wolfram-language` may already own `lysithea`, the earlier
`wolframlanguage15` registration, or both. The menu label alone cannot tell you
which installation will run.

1. Check `jupyter kernelspec list` and `jupyter --paths` in the client's environment.
   Inspect `kernel.json` and its `argv` in the user, environment and system data
   directories. A higher-priority copy can hide another registration with the same ID.
2. **Arch package:** check `pacman -Ql jupyter-wolfram-language` and use `pacman -Qo`
   on the actual files. `lysithea` **conflicts** with the old package. This is a
   change of package name, not an upgrade or downgrade. Review pacman's proposed
   removal and proceed only if intentional. Never force an overwrite or remove
   package-owned files by hand.
3. **Manual installation:** `build.py` writes `kernel.json` even if the chosen
   prefix already has a `lysithea` registration. Back up and move aside only
   copies you have identified as yours, outside Jupyter's search paths. An older
   `kernel.json` may point into `PREFIX/lib/jupyter-wolfram-language/`. Check for
   other users of that directory. Leave unrelated kernels and paclets alone.
4. Restart the client and verify that `lysithea` resolves to the intended prefix
   and starts `lib/lysithea/launcher` (`launcher.exe` on Windows). For notebooks
   naming `wolframlanguage15`, reselect **Wolfram Language (Lysithea)** and save.
   You need not rerun cells to change the selection.

Lysithea supplies no alias or migration script. It does not search for or clean
up old installations, rewrite notebooks or refresh their saved outputs.

## Uninstall

Shut down running kernels. Use the package manager for a **package-managed**
installation. For a **manual** build, verify the paths in `kernel.json` and remove
only the two directories belonging to that installation. For the user install above,
these are `~/.local/share/jupyter/kernels/lysithea/` and `~/.local/lib/lysithea/`.
Removing just the registration leaves the adapter and its `LICENSE` behind. Undo any `JUPYTER_PATH`
entry you added solely for this installation. Leave notebooks and Wolfram Engine in place.
