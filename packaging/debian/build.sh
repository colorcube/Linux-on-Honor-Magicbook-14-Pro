#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# SPDX-FileCopyrightText: 2026 René Fritz and the Linux-on-Honor-Magicbook-14-Pro contributors
#
# Build the Debian/Ubuntu packages.
#
#   packaging/debian/build.sh [honor-fmbp] [dpkg-buildpackage args]
#   packaging/debian/build.sh honor-fmbp-perf [dpkg-buildpackage args]
#   packaging/debian/build.sh honor-fmbp-libfprint-sdcp [dpkg-buildpackage args]
#
#   default args: -us -uc -b (binary packages, unsigned)
#
# honor-fmbp (native) is built from the tracked files of this checkout, including
# uncommitted changes to them (not untracked files), with packaging/debian/debian at the
# top of the tree. honor-fmbp-perf is built from yhshzh's release tarball (downloaded)
# with packaging/debian/honor-fmbp-perf/debian. honor-fmbp-libfprint-sdcp is built from a
# pinned upstream libfprint commit (fetched with git) with
# packaging/debian/honor-fmbp-libfprint-sdcp/debian. Results go to $OUT (default
# packaging/debian/out). Needs: git, dpkg-dev, debhelper, dh-dkms; curl for the perf
# tarball; the Build-Depends in its debian/control for libfprint.
set -eu

top=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
here=$top/packaging/debian
out=${OUT:-$here/out}

pkg=honor-fmbp
case "${1:-}" in
    honor-fmbp|honor-fmbp-perf|honor-fmbp-libfprint-sdcp) pkg=$1; shift ;;
esac
[ $# -gt 0 ] || set -- -us -uc -b

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

case $pkg in
honor-fmbp)
    ver=$(dpkg-parsechangelog -l "$here/debian/changelog" -S Version)
    src=$work/honor-fmbp-$ver
    # stash create fails on files whose timestamp changed but not their content
    git -C "$top" update-index -q --refresh || true
    tree=$(git -C "$top" stash create) ||   # empty when the tree is clean
        { echo "build.sh: git stash create failed (unresolved conflicts?)" >&2; exit 1; }
    git -C "$top" archive --prefix="honor-fmbp-$ver/" "${tree:-HEAD}" | tar -x -C "$work"
    cp -a "$src/packaging/debian/debian" "$src/debian"
    ;;
honor-fmbp-perf)
    ver=$(dpkg-parsechangelog -l "$here/honor-fmbp-perf/debian/changelog" -S Version)
    uver=${ver%-*}
    src=$work/honor-fmbp-perf-$uver
    orig=$work/honor-fmbp-perf_$uver.orig.tar.gz
    if [ -f "$out/${orig##*/}" ]; then
        cp "$out/${orig##*/}" "$orig"     # reuse an earlier download
    else
        curl -fsSL -o "$orig" "https://github.com/yhshzh/honor-fmbp-perf/archive/v$uver/honor-fmbp-perf-$uver.tar.gz"
    fi
    sum=$(cat "$here/honor-fmbp-perf/SHA256")     # update together with debian/changelog
    echo "$sum  $orig" | sha256sum -c --quiet - ||
        { echo "build.sh: ${orig##*/} doesn't match honor-fmbp-perf/SHA256 (if it is an old copy, delete it from $out)" >&2; exit 1; }
    tar -xzf "$orig" -C "$work"
    [ -d "$src" ] || { echo "unexpected tarball layout (no ${src##*/}/)" >&2; exit 1; }
    cp -a "$here/honor-fmbp-perf/debian" "$src/debian"
    ;;
honor-fmbp-libfprint-sdcp)
    ver=$(dpkg-parsechangelog -l "$here/$pkg/debian/changelog" -S Version)
    uver=${ver%-*}
    src=$work/$pkg-$uver
    orig=$work/${pkg}_$uver.orig.tar.gz
    commit=$(cat "$here/$pkg/UPSTREAM_COMMIT")   # git checks the content against the hash
    git init -q --bare "$work/libfprint.git"
    git -C "$work/libfprint.git" fetch -q --depth 1 \
        https://gitlab.freedesktop.org/libfprint/libfprint.git "$commit"
    git -C "$work/libfprint.git" archive --format=tar.gz --prefix="$pkg-$uver/" -o "$orig" "$commit"
    tar -xzf "$orig" -C "$work"
    cp -a "$here/$pkg/debian" "$src/debian"
    ;;
esac

(cd "$src" && dpkg-buildpackage "$@")

mkdir -p "$out"
# Replace earlier builds of the same packages, so `apt install ./<pkg>_*.deb` finds one.
for f in "$work"/*; do
    [ -f "$f" ] || continue
    n=${f##*/}
    rm -f "$out/${n%%_*}_"*
done
find "$work" -maxdepth 1 -type f -exec cp -f {} "$out/" \;
echo ">> packages in $out:"
ls -1 "$out"
