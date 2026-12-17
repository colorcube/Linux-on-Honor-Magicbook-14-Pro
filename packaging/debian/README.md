<!-- SPDX-License-Identifier: CC-BY-4.0 -->
# Debian/Ubuntu packaging

Builds the `honor-fmbp` source package (Ubuntu 26.04 and later) from the same files as
the Fedora packages in [`../fedora/`](../fedora/). User documentation:
[docs/install/ubuntu.md](../../docs/install/ubuntu.md).

| Path | Content |
|---|---|
| `debian/` | the `honor-fmbp` packaging; `build.sh` puts it at the top of an exported tree |
| `honor-fmbp-perf/debian/` | separate source package for yhshzh's [honor-fmbp-perf](https://github.com/yhshzh/honor-fmbp-perf), built from its release tarball |
| `honor-fmbp-libfprint-sdcp/debian/` | separate source package: libfprint for the fingerprint readers, built from the upstream commit in `UPSTREAM_COMMIT` plus the series in `debian/patches/` |
| `build.sh` | `packaging/debian/build.sh [honor-fmbp\|honor-fmbp-perf\|honor-fmbp-libfprint-sdcp] [dpkg-buildpackage args]`, results in `out/` |
| `iso/` | remaster an Ubuntu desktop ISO with the DSDT and an offline install helper |

The files shared with the other packages are installed by the [`Makefile`](../../Makefile)
in the repository root; `debian/*.install` assigns them to the packages. The build fails
if a file isn't assigned.

Releasing: add a `debian/changelog` entry (`dch -v <version>`; keep the version in step
with `packaging/fedora/honor-fmbp/honor-fmbp.spec`), then
`build.sh`. Install the debs as described in
[docs/install/ubuntu.md](../../docs/install/ubuntu.md#2-build-and-install-the-packages).

For a new `honor-fmbp-perf` version, also update `honor-fmbp-perf/SHA256` (the release
tarball's checksum, checked by `build.sh`). For `honor-fmbp-libfprint-sdcp`, change
`UPSTREAM_COMMIT` together with the upstream part of the version. Its patch 0008 is
`fixes/libfprint/fpcmoc-10a5-9924.patch` for an older libfprint; keep the two in step.

Origin: [drphilth/honor-magicbook-pro-14-ubuntu](https://github.com/drphilth/honor-magicbook-pro-14-ubuntu)
(packages 1.0.0–1.0.5) and
[drphilth/honor-fmbp-libfprint-sdcp](https://github.com/drphilth/honor-fmbp-libfprint-sdcp)
(up to honor8); this tree continues their version history.
