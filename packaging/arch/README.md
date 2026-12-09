<!-- SPDX-License-Identifier: CC-BY-4.0 -->
# Arch packaging

> For end-user installation and usage, see [docs/install/arch.md](../../docs/install/arch.md).

This directory contains PKGBUILDs and helper scripts for Arch Linux:

| Package | Content |
|---|---|
| `honor-magicbook-pro-14` | Prebuilt DSDT + mkinitcpio hook, udev/hwdb quirks, 3 DKMS drivers, diagnostic tools, charge-limit service |
| `honor-fmbp-edid` | Optional HDR EDID firmware for the internal panel (auto-configures standard GRUB) |
| `honor-fmbp-libfprint-10a5-9924` | Optional drop-in replacement for Arch's `libfprint` with `10a5:9924` support (MR !666) |

## Install

Run `./packaging/arch/install.sh` from the repository root and choose:

- **yay / paru (recommended):** install the selected AUR packages.
  This includes the matching external fingerprint package when selected. Future
  upgrades use your AUR helper (`yay -Syu` or `paru -Syu`).
- **Local build:** build selected packages from the current checkout without
  waiting for a tag. The local recipes use `pkgver=0` as a
  placeholder. The installer builds from temporary copies, where `makepkg` derives
  the actual version from Git; there is no version to bump in this repository.
  Use a full clone for accurate commit counts and tag lookup. The hardware and
  EDID recipes read the checkout directly; the installer stages the local
  fingerprint patch separately. Upstream libfprint checksum and PGP verification
  remain enabled. This mode also offers the external fingerprint recipes for
  `1c7a:05aa` and `10a5:a920`.

Building `honor-fmbp-libfprint-10a5-9924` runs the upstream test suite and may require
importing the upstream PGP key; verify its fingerprint against the PKGBUILD.

## Release and AUR

Maintain the three release recipes in their respective AUR repositories. For
the main and EDID packages, remove `pkgver()` from the local recipe, set
`pkgver` to the released project version, and add the tag archive to `source`.
In `package()`, change the working directory to the extracted source tree:

```bash
source=("honor-fmbp-$pkgver.tar.gz::$url/archive/refs/tags/v$pkgver.tar.gz")
```

```bash
cd "$srcdir/Linux-on-Honor-Magicbook-14-Pro-$pkgver" || return 1
```

For libfprint, remove the local `pkgver()` function, use the pinned upstream
libfprint version as `pkgver`, keep its signed upstream source, and replace the local patch
entry with the patch URL from the project tag. Keep `fpcmoc-10a5-9924.patch`
as the local filename using `filename::URL` syntax.

In each AUR checkout, run `updpkgsums` from `pacman-contrib` and regenerate
`.SRCINFO` with `makepkg --printsrcinfo > .SRCINFO`. Include the `.install`
file where applicable and verify that each package builds independently.
Confirm redistribution rights for the firmware-derived assets before
publishing the main and EDID packages. GitHub tags provide all project sources.
