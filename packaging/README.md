# Packaging Lysithea

**0.1.1 beta · publication requires approval.** The source release and any AUR submission
are separate, manual decisions. The [project repository](https://github.com/coxackie/lysithea)
is the source of the release asset. The packaging targets do not tag, upload,
install or run Wolfram Engine.

## Source archive

1. Check `VERSION`, the [changelog](../CHANGELOG.md), [installation guide](../docs/INSTALL.md)
   and [contributor checks](../CONTRIBUTING.md#check-a-change). Keep the
   [original MIT notice](../LICENSE) and [fork attribution](../README.md#license-and-attribution).
   Do not change the upstream `src/PacletInfo.m` version to match Lysithea.
2. Review `packaging/files` against the intended public tree, including
   `CONTRIBUTING.md`, the guides and example in `docs/`, build inputs, tests and saved examples. It is a sorted,
   explicit manifest, not an ignore list. Check notebook metadata and embedded
   output. Exclude local records, generated recipes, build products, Engine
   and SDK files, activation data, connection files and keys. Keep maintenance
   records and the independent AUR checkout under the ignored `.private/`
   directory and back it up separately.
3. With GNU Make, coreutils, GNU tar and gzip, run the following from the
   source root in a fresh work directory:

```sh
work=$(mktemp -d) || exit 1
make BUILD="$work" distcheck
(cd "$work/dist" && sha256sum -c lysithea-0.1.1.tar.gz.sha256)
tar -tzf "$work/dist/lysithea-0.1.1.tar.gz"
tar -xzf "$work/dist/lysithea-0.1.1.tar.gz" -C "$work"
```

`distcheck` compares the archive with one rebuilt from its extracted tree. Check
that the contents match the manifest under `lysithea-0.1.1/` and that document
links work there. From the **extracted source root**, run:

```sh
python3 -B tests/registration.py
python3 -B tests/scenes.py
python3 -B tests/shutdown.py  # Linux only; uses a stand-in for the Engine
```

These checks do not start the Engine. Then follow the [live test instructions](../CONTRIBUTING.md#check-a-change)
with a free license slot, **one suite at a time**. Include the protocol and
lifecycle suites, `python3 -B tests/widgets.py --run --headless` and relevant
[focused checks](../docs/TESTING.md). Verify client discovery,
interrupt and restart, heartbeat while busy, state preservation, cleanup,
rich output and live callbacks. Record actual platforms, Engine distribution,
failures and skips. Review saved examples offline as well.

## Arch Linux

The package is `lysithea` **0.1.1-1** for x86-64. It conflicts with the private
`jupyter-wolfram-language` package; it does not provide or replace it and has no
epoch. [Check existing registrations](../docs/INSTALL.md#switching-from-a-private-build)
before changing installations. Do not mix a manual build with a package.

- **`make aur-local`** rehearses the public template with the verified source
  archive beside the recipe. It does not download anything.
- **`make aur`** uses the same template with the project URL and a versioned
  release URL. Only this output is intended for manual AUR submission.

### Rehearse the archive recipe

Use a fresh directory, as a regular user with `base-devel`, Python, `zeromq`
and a separately supplied `wolframengine>=15` with the LibraryLink headers and
WSTP SDK. Unset `WOLFRAM_ENGINE` and `WSTP_DIR` before building so the SDK is
discovered from the recipe's `/usr/bin/WolframKernel`. From the reviewed source root:

```sh
trial=$(mktemp -d) || exit 1
make BUILD="$trial" aur-local
cmp "$work/dist/lysithea-0.1.1.tar.gz" "$trial/aur-local/lysithea-0.1.1.tar.gz"
makepkg -D "$trial/aur-local" --verifysource
PKGDEST="$trial" makepkg -D "$trial/aur-local"
package="$trial/lysithea-0.1.1-1-x86_64.pkg.tar.zst"
pacman -Qip "$package"
pacman -Qlp "$package"
python3 -B tests/registration.py --package "$package"
```

Adjust the filename for local compression settings. Check the single
`/usr/share/jupyter/kernels/lysithea/kernel.json` and absolute paths under
`/usr/lib/lysithea/`, not the staging root. Verify the launcher, heartbeat,
`VERSION`, all Wolfram modules including `WidgetExact.wl` and documentation.
Check that the absolute WSTP link targets the intended Engine provider; no SDK
library should be copied. Check the original notice in the adapter and at
`/usr/share/licenses/lysithea/LICENSE`, with the documentation link pointing to
the latter. Inspect the
package metadata and conflict declaration. Packaging itself runs no tests.

For live checks on the trusted archive, close all other kernels, then run
`python3 -B tests/protocol.py --package "$package"` followed by
`python3 -B tests/live.py --package "$package"`. Neither requires installation.

## Manual release and AUR submission

After approval, tag the reviewed revision **`v0.1.1`** (`v` plus `VERSION`).
Attach the exact verified `lysithea-0.1.1.tar.gz` and its `.sha256` file, not a
host-generated tag archive. Regenerate and recheck the archive if inputs change
before publication. Never move a published tag or overwrite a released asset.

For a separate AUR submission, check that the default `REPO` is
`https://github.com/coxackie/lysithea`. From the matching source revision:

```sh
aur=$(mktemp -d) || exit 1
make BUILD="$aur" aur
cmp "$work/dist/lysithea-0.1.1.tar.gz" "$aur/dist/lysithea-0.1.1.tar.gz"
makepkg -D "$aur/aur" --verifysource
```

Check that `PKGBUILD` and `.SRCINFO` refer to
`https://github.com/coxackie/lysithea/releases/download/v0.1.1/lysithea-0.1.1.tar.gz`. Verify the actual
download and checksum with an empty source cache and build the recipe in a
clean environment. Never bypass a mismatch.

Compare the generated files in `$aur/aur/` (by default `build/aur/`) with the
independent AUR checkout in `.private/aur/lysithea/`. Copy only `PKGBUILD`,
`.SRCINFO` and `LICENSE` after review. `make aur` never edits that checkout
or publishes anything. Submit manually, without the archive or built package.
Reset `PKGREL` to `1` for a new version; increment it for packaging-only
changes without changing the released source.
