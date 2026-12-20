<!-- SPDX-License-Identifier: CC-BY-4.0 -->
# Debian/Ubuntu packaging

Builds the `honor-fmbp` source package (Ubuntu 26.04 and later) from the same files as
the Fedora packages in [`../fedora/`](../fedora/). User documentation:
[docs/install/ubuntu.md](../../docs/install/ubuntu.md).

| Path | Content |
|---|---|
| `debian/` | the `honor-fmbp` packaging; `build.sh` puts it at the top of an exported tree |
| `honor-fmbp-perf/debian/` | separate source package for yhshzh's [honor-fmbp-perf](https://github.com/yhshzh/honor-fmbp-perf), built from its release tarball |
| `build.sh` | `packaging/debian/build.sh [honor-fmbp\|honor-fmbp-perf] [dpkg-buildpackage args]`, results in `out/` |
| `iso/` | remaster an Ubuntu desktop ISO with the DSDT and an offline install helper |

The files shared with the other packages are installed by the [`Makefile`](../../Makefile)
in the repository root; `debian/*.install` assigns them to the packages. The build fails
if a file isn't assigned.

Releasing: add a `debian/changelog` entry (`dch -v <version>`; keep the version in step
with `packaging/fedora/honor-fmbp/honor-fmbp.spec`) before tagging. When the GitHub release
is published, [`release-debs.yml`](../../.github/workflows/release-debs.yml) builds both
source packages and attaches the debs. It fails if the changelog version isn't the tag's
(`v<version>`). To rebuild the debs of an existing release, run the workflow by hand with its tag.

For a new `honor-fmbp-perf` version, also update `honor-fmbp-perf/SHA256` (the release
tarball's checksum, checked by `build.sh`).

Origin: [drphilth/honor-magicbook-pro-14-ubuntu](https://github.com/drphilth/honor-magicbook-pro-14-ubuntu)
(packages 1.0.0–1.0.5); this tree continues its version history.
