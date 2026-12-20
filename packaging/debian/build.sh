#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# SPDX-FileCopyrightText: 2026 René Fritz and the Linux-on-Honor-Magicbook-14-Pro contributors
#
# Build the Debian/Ubuntu packages.
#
#   packaging/debian/build.sh [honor-fmbp] [dpkg-buildpackage args]
#
#   default args: -us -uc -b (binary packages, unsigned)
#
# honor-fmbp (native) is built from the tracked files of this checkout, including
# uncommitted changes to them (not untracked files), with packaging/debian/debian at the
# top of the tree. Results go to $OUT (default packaging/debian/out). Needs: git, dpkg-dev,
# debhelper, dh-dkms.
set -eu

top=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
here=$top/packaging/debian
out=${OUT:-$here/out}

pkg=honor-fmbp
case "${1:-}" in
    honor-fmbp) pkg=$1; shift ;;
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
