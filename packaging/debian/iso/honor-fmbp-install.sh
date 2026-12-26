#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# SPDX-FileCopyrightText: 2026 Philip Walsh (drphilth) — https://github.com/drphilth/honor-magicbook-pro-14-ubuntu
# honor-fmbp-install.sh — run from the Ubuntu LIVE session AFTER the installer
# finishes but BEFORE the first reboot. It chroots the freshly-installed system
# and installs the boot-critical + pure-file honor-fmbp packages from the local
# apt repo bundled on this ISO, ENTIRELY OFFLINE:
#
#     honor-fmbp-dsdt             bakes the corrected DSDT into the INSTALLED
#                                 initramfs (global or Chinese SKU, see below)
#                                 -> first boot sees NVMe + touchpad
#     honor-fmbp-udev             input quirks (udev/hwdb)
#     honor-fmbp-battery          charge-limit service + dconf defaults
#     honor-fmbp-tools            honor-fmbp-diag, touchscreen toggle
#
# The DKMS drivers (fan/kbd), fingerprint and audio firmware are DELIBERATELY
# NOT installed here: they build against the running kernel and need MOK
# enrollment (Secure Boot) + the archive, so they go in on first boot, from the
# locally built debs (docs/install/ubuntu.md, section 2).
#
# Usage (from the live-session terminal, e.g. off the Ventoy stick / ISO):
#     sudo /media/cdrom/honor-fmbp/honor-fmbp-install.sh [TARGET]
#
# TARGET may be a mounted root directory (e.g. /target) OR a block device (e.g.
# /dev/sda2), which the script mounts itself. With no argument it uses /target if
# the installer left it mounted; otherwise it offers an interactive pick of the
# installed Ubuntu roots it can find (the RUNNING system is always excluded, so
# it can never target the live/host system by mistake).
#
# BIOS SKU: the script asks for the DSDT variant (it can't be detected from the live
# session), default global. Non-interactive: SKU=global|chinese.
# A re-run keeps the earlier choice unless SKU is given.
#
# The local repo is expected next to this script at ./repo (built by
# build-install-iso.sh); override with REPO=/path for testing.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
REPO="${REPO:-$here/repo}"
# Install the pure-file, offline-safe set. Only honor-fmbp-dsdt is truly
# boot-critical (NVMe/touchpad); udev/battery/tools are important but not
# boot-blocking, so the fallback is dsdt alone.
PKGS="honor-fmbp-dsdt honor-fmbp-udev honor-fmbp-battery honor-fmbp-tools"
CRITICAL="honor-fmbp-dsdt"

[ "$(id -u)" = 0 ] || { echo "!! run as root (sudo $0)"; exit 1; }
[ -d "$REPO" ]     || { echo "!! local repo not found at $REPO"; exit 1; }
ls "$REPO"/honor-fmbp-dsdt_*.deb >/dev/null 2>&1 \
  || { echo "!! no honor-fmbp-dsdt deb in $REPO — was the ISO built by build-install-iso.sh?"; exit 1; }
[ -e "$REPO/Packages" ] \
  || { echo "!! no Packages index in $REPO — run dpkg-scanpackages there, or build via build-install-iso.sh"; exit 1; }

# ---- locate the installed root -------------------------------------------------
# fstab source of the target's separate /boot ("" if /boot is on the root fs).
boot_src() {
  findmnt --fstab --tab-file "$1/etc/fstab" -no SOURCE --mountpoint /boot 2>/dev/null \
    | head -1 || true
}

# A valid target: has /etc/os-release + /usr/bin, an installed kernel (in /boot,
# or a separate /boot partition listed in its fstab), and is NOT the running
# live system ('/').
valid_root() {
  local r="$1"
  [ -n "$r" ] && [ -d "$r" ] || return 1
  [ "$(readlink -f "$r")" != / ] || return 1
  [ -e "$r/etc/os-release" ] && [ -d "$r/usr/bin" ] || return 1
  ls "$r"/boot/vmlinuz-* >/dev/null 2>&1 && return 0
  [ -n "$(boot_src "$r")" ] && return 0
  return 1
}

# Mount a block device's ROOT filesystem at a fresh temp dir (handles the btrfs
# @ subvol layout Ubuntu uses). $2=ro for read-only probing. Echoes the mountpoint.
mount_root_dev() {
  local dev="$1" mode="${2:-rw}" mp fstype
  mp="$(mktemp -d)"
  fstype="$(lsblk -dno FSTYPE "$dev" 2>/dev/null)"
  if [ "$fstype" = btrfs ]; then
    mount -o "$mode",subvol=@ "$dev" "$mp" 2>/dev/null \
      || mount -o "$mode" "$dev" "$mp" 2>/dev/null || { rmdir "$mp"; return 1; }
  else
    mount -o "$mode" "$dev" "$mp" 2>/dev/null || { rmdir "$mp"; return 1; }
  fi
  echo "$mp"
}

# Device backing the RUNNING root (strip any [/@subvol] suffix) — always excluded
# from auto-detection so we can never target the live/host system by mistake.
RUNROOT_SRC="$(findmnt -no SOURCE / 2>/dev/null | sed 's/\[.*//')"
SELF_MOUNTED=""   # set to a mountpoint if WE mounted the target (so cleanup unmounts it)
BOOT_MOUNTED=""   # set if WE mounted the target's separate /boot
# Until the full cleanup trap below is installed: never leave our own mount behind
# (e.g. when the selected device turns out not to be a valid root).
trap '[ -n "$SELF_MOUNTED" ] && { umount "$SELF_MOUNTED" 2>/dev/null; rmdir "$SELF_MOUNTED" 2>/dev/null; }' EXIT

arg="${1:-}"
if [ -n "$arg" ] && [ -b "$arg" ]; then
  echo ">> mounting target device $arg"
  TARGET="$(mount_root_dev "$arg" rw)" || { echo "!! could not mount $arg"; exit 1; }
  SELF_MOUNTED="$TARGET"
  valid_root "$TARGET" || { echo "!! $arg is not an installed Ubuntu root"; exit 1; }
elif [ -n "$arg" ]; then
  valid_root "$arg" || { echo "!! '$arg' does not look like an installed Ubuntu root"; exit 1; }
  TARGET="$arg"
elif valid_root /target; then
  TARGET=/target
else
  echo ">> installer left no /target — scanning for installed Ubuntu roots"
  echo "   (the running system, $RUNROOT_SRC, is excluded)"
  devs=(); descs=(); luks=()
  # PATH (not /dev/NAME): LVM volumes live at /dev/mapper/<vg>-<lv>.
  while read -r dev fstype; do
    [ "$fstype" = crypto_LUKS ] && { luks+=("$dev"); continue; }
    case "$fstype" in ext4|btrfs|xfs) ;; *) continue ;; esac
    [ "$dev" = "$RUNROOT_SRC" ] && continue
    mp="$(mount_root_dev "$dev" ro)" || continue
    if valid_root "$mp"; then
      pretty="$(sed -n 's/^PRETTY_NAME=//p' "$mp/etc/os-release" 2>/dev/null | tr -d '\"')"
      instdate="$(stat -c %y "$mp/var/log/installer" 2>/dev/null | cut -d. -f1 || true)"
      sz="$(lsblk -dno SIZE "$dev" | tr -d ' ')"; model="$(lsblk -dno MODEL "$dev" | sed 's/ *$//')"
      tran="$(lsblk -dno TRAN "$dev")"
      devs+=("$dev")
      descs+=("$dev  $sz  ${tran:+$tran }${model:-?}  —  ${pretty:-Linux}${instdate:+  (installed $instdate)}")
    fi
    umount "$mp" 2>/dev/null; rmdir "$mp" 2>/dev/null
  done < <(lsblk -rno PATH,FSTYPE | awk 'NF==2')
  if [ "${#luks[@]}" -gt 0 ]; then
    echo "   encrypted (LUKS) partitions: ${luks[*]}"
    echo "   An encrypted install is only found once unlocked, e.g.:"
    echo "     sudo cryptsetup open ${luks[0]} target_crypt   # then, for LVM: sudo vgchange -ay"
    echo "   and re-run this script (or pass the unlocked root device as TARGET). If the name"
    echo "   differs from the one in the installed /etc/crypttab, the script tells you."
  fi
  [ "${#devs[@]}" -gt 0 ] || {
    echo "!! no installed Ubuntu root found (excluding this running system)."
    echo "   Pass the target device explicitly, e.g.:  sudo $0 /dev/sda2"; exit 1; }
  echo "   installed Ubuntu roots found:"
  i=1; for d in "${descs[@]}"; do echo "     [$i] $d"; i=$((i+1)); done
  printf "   Which one did you just install to? [1-%d, q=quit]: " "${#devs[@]}"
  read -r pick </dev/tty || pick=q
  case "${pick:-q}" in
    q|Q|'') echo "aborted — no target selected."; exit 1 ;;
    *[!0-9]*) echo "!! '$pick' is not a number."; exit 1 ;;
  esac
  { [ "$pick" -ge 1 ] && [ "$pick" -le "${#devs[@]}" ]; } || { echo "!! out of range."; exit 1; }
  seldev="${devs[$((pick-1))]}"
  echo ">> mounting selected target $seldev"
  TARGET="$(mount_root_dev "$seldev" rw)" || { echo "!! could not mount $seldev"; exit 1; }
  SELF_MOUNTED="$TARGET"
  valid_root "$TARGET" || { echo "!! $seldev is not an installed Ubuntu root"; exit 1; }
fi
echo ">> installed root: $TARGET  ($([ -n "$SELF_MOUNTED" ] && echo "mounted by us" || echo "pre-mounted"))"

# ---- set up cleanup NOW, so an abort (or any later failure) unmounts cleanly ---
MOUNTS="/dev /dev/pts /proc /sys /run"
cleanup() {
  set +e
  # ephemeral repo copy + temp apt source we drop into the target
  rm -f  "$TARGET/etc/apt/sources.list.d/honor-fmbp-local.sources"
  rm -rf "$TARGET/run/honor-fmbp-repo"
  for m in /run /sys /proc /dev/pts /dev; do
    mountpoint -q "$TARGET$m" && umount -l "$TARGET$m" 2>/dev/null
  done
  [ -n "$BOOT_MOUNTED" ] && umount "$BOOT_MOUNTED" 2>/dev/null
  if [ -n "$SELF_MOUNTED" ]; then          # unmount the target only if WE mounted it
    umount "$SELF_MOUNTED" 2>/dev/null || umount -l "$SELF_MOUNTED" 2>/dev/null
    rmdir "$SELF_MOUNTED" 2>/dev/null
  fi
}
trap cleanup EXIT

# A separate /boot must be mounted, or the initramfs (and the DSDT in it) would be
# written into the root filesystem's empty /boot directory instead of the one the
# bootloader reads.
bsrc="$(boot_src "$TARGET")"
if [ -n "$bsrc" ] && ! mountpoint -q "$TARGET/boot"; then
  echo ">> mounting the target's separate /boot ($bsrc)"
  mount "$bsrc" "$TARGET/boot" || { echo "!! could not mount /boot ($bsrc) from the target's fstab"; exit 1; }
  BOOT_MOUNTED="$TARGET/boot"
fi
ls "$TARGET"/boot/vmlinuz-* >/dev/null 2>&1 \
  || { echo "!! no kernel in $TARGET/boot — is this the right installed system?"; exit 1; }

# An unlocked LUKS root must carry the name from the target's crypttab: initramfs-tools looks
# the open mapping up there, and without a match the new initramfs can't unlock the disk.
root_src="$(findmnt -no SOURCE --target "$TARGET" 2>/dev/null | sed 's/\[.*//')"
tab="$(awk '!/^[[:space:]]*(#|$)/{print $1}' "$TARGET/etc/crypttab" 2>/dev/null || true)"
if [ -n "$tab" ]; then
  for name in $(lsblk -srno NAME,TYPE "$root_src" 2>/dev/null | awk '$2=="crypt"{print $1}'); do
    grep -qxF -- "$name" <<<"$tab" && continue
    echo "!! the encrypted root is open as '$name', but the installed /etc/crypttab calls it:"
    printf '!!     %s\n' $tab
    echo "   With the wrong name the new initramfs couldn't unlock the disk. Rename it and re-run:"
    echo "     sudo dmsetup rename $name <name from the list>"
    exit 1
  done
fi

# ---- CONFIRM the target before writing anything --------------------------------
TARGET_DEV="$(findmnt -no SOURCE --target "$TARGET" 2>/dev/null | sed 's/\[.*//')"
echo "   ┌──────────────────────────────────────────────────────────────"
echo "   │ ABOUT TO INSTALL honor-fmbp INTO — THIS MODIFIES THIS DISK:"
echo "   │   device: ${TARGET_DEV:-?}   $(lsblk -dno SIZE,MODEL,TRAN "${TARGET_DEV:-/dev/null}" 2>/dev/null | tr -s ' ')"
echo "   │   root:   $TARGET"
echo "   │   distro: $(sed -n 's/^PRETTY_NAME=//p' "$TARGET/etc/os-release" | tr -d '\"')"
echo "   └──────────────────────────────────────────────────────────────"
if [ "${ASSUME_YES:-0}" != 1 ]; then
  printf "   Type YES (capitals) to proceed; anything else aborts: "
  read -r ans </dev/tty || ans=""
  [ "$ans" = YES ] || { echo "aborted — nothing written."; exit 1; }
fi
# ---- BIOS SKU: global or Chinese ------------------------------------------------
# Detection can't work from here: /sys shows the global override this ISO booted, not the
# firmware's table. A requested variant is pinned in the target's force file; without a
# request SKU stays empty and honor-fmbp-dsdt-select decides: it keeps an earlier selection,
# or else takes the running override's variant (global).
FORCE_FILE="$TARGET/etc/honor-fmbp/dsdt-force"
sel="$TARGET/usr/lib/honor-fmbp/acpi/dsdt.aml"
SKU="${SKU:-}"
if [ -z "$SKU" ]; then
  if [ -e "$FORCE_FILE" ]; then
    SKU="$(tr -d '[:space:]' < "$FORCE_FILE")"
    echo ">> using the existing $FORCE_FILE (to change it: SKU=global|chinese)"
  elif [ -e "$sel" ]; then
    echo ">> keeping the DSDT selected earlier (to change it: SKU=global|chinese)"
  elif [ "${ASSUME_YES:-0}" != 1 ]; then
    echo "   This live session runs the GLOBAL corrected DSDT, so the firmware's DSDT variant"
    echo "   (global or Chinese: they differ only in NVS addresses) can't be detected here."
    echo "   Global is right for almost every unit, INCLUDING many bought in China, and is the"
    echo "   hardware-tested table. Choose Chinese only if you know this unit's firmware is"
    echo "   the Chinese variant (GNVS at 0x67E19018, e.g. seen in a stock boot); if in doubt,"
    echo "   keep global. You can switch later: echo chinese | sudo tee /etc/honor-fmbp/dsdt-force"
    printf "   Use the Chinese DSDT variant? [y/N]: "
    read -r ans </dev/tty || ans=""
    case "$ans" in y|Y|yes|YES) SKU=chinese ;; esac
  fi
fi
case "$SKU" in
  "") echo ">> BIOS SKU: automatic (global unless another one was selected or detected)" ;;
  global|chinese)
      mkdir -p "$(dirname "$FORCE_FILE")"
      echo "$SKU" > "$FORCE_FILE"
      echo ">> BIOS SKU: $SKU (pinned in $FORCE_FILE)" ;;
  *)  echo "!! SKU must be 'global' or 'chinese', got '$SKU' (from SKU= or $FORCE_FILE)"; exit 1 ;;
esac

for m in $MOUNTS; do
  mkdir -p "$TARGET$m"
  mountpoint -q "$TARGET$m" || mount --bind "$m" "$TARGET$m"
done

# ---- expose the local repo INSIDE the target, offline -------------------------
# Copy (not bind — survives the medium being pulled) into /run so it's ephemeral.
mkdir -p "$TARGET/run/honor-fmbp-repo"
cp "$REPO"/*.deb "$REPO"/Packages "$TARGET/run/honor-fmbp-repo/"
cat > "$TARGET/etc/apt/sources.list.d/honor-fmbp-local.sources" <<'EOF'
# Ephemeral local repo for the offline pre-first-boot install (removed after).
Types: deb
URIs: file:/run/honor-fmbp-repo
Suites: ./
Trusted: yes
EOF

# ---- install, offline: update ONLY the local list, then install ---------------
# Restrict `apt update` to our file source so it never blocks on the network;
# already-installed deps (udev, initramfs-tools or dracut, cpio) satisfy the
# rest without an archive index.
APT_LOCAL='-o Dir::Etc::sourcelist=/etc/apt/sources.list.d/honor-fmbp-local.sources -o Dir::Etc::sourceparts=/dev/null -o APT::Get::List-Cleanup=0'
echo ">> [chroot] refreshing local repo index (offline)"
chroot "$TARGET" /bin/sh -c "apt-get $APT_LOCAL update"

# Only ask for packages that are actually in the bundled repo.
avail=""
for name in $PKGS; do ls "$REPO"/${name}_*.deb >/dev/null 2>&1 && avail="$avail $name"; done
avail="${avail# }"
echo ">> [chroot] installing:$avail"
if chroot "$TARGET" /bin/sh -c "DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends $avail"; then
  echo ">> all packages installed"
else
  echo "!! full install failed — retrying the boot-critical subset ($CRITICAL) so the"
  echo "   machine still boots; the rest can go in online after first boot."
  chroot "$TARGET" /bin/sh -c "DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends $CRITICAL"
fi

# If the packages were installed already (a re-run, e.g. with another SKU), apt doesn't run
# the postinst again: apply the selection now. A no-op if it is unchanged. This also retries
# a rebuild that failed in the postinst; the old initramfs would still hold the old table.
chroot "$TARGET" /usr/sbin/honor-fmbp-dsdt-select \
  || { echo "!! honor-fmbp-dsdt-select failed (see above) — DO NOT REBOOT; investigate (is /boot full?)."; exit 1; }

# ---- verify the DSDT actually landed in the INSTALLED initramfs ---------------
echo ">> verifying the corrected DSDT is baked into the installed initramfs"
if [ -s "$sel" ]; then
  v="unknown (not a shipped table)"
  for t in global chinese; do
    cmp -s "$sel" "$TARGET/usr/share/honor-fmbp/dsdt/dsdt.$t.aml" && v=$t
  done
  echo "   selected DSDT: $v"
else
  v=none
  echo "   selected DSDT: <none>"
fi
case " ${SKU:-global chinese} " in   # without a request, any shipped table is fine
  *" $v "*) ;;
  *) echo "!! wrong DSDT selected: $v (requested: ${SKU:-any}) — DO NOT REBOOT; investigate."; exit 1 ;;
esac
# List the initramfs with whichever tool the target's generator provides:
# initramfs-tools ships lsinitramfs, dracut ships lsinitrd. Both show the early
# cpio's kernel/firmware/acpi/dsdt.aml entry.
list_initrd() {  # $1 = /boot/<basename>
  chroot "$TARGET" sh -c "command -v lsinitramfs >/dev/null 2>&1 && lsinitramfs '$1' \
    || (command -v lsinitrd >/dev/null 2>&1 && lsinitrd '$1')" 2>/dev/null
}
missing=0
for k in "$TARGET"/boot/vmlinuz-*; do   # every installed kernel: any of them may boot
  [ -L "$k" ] && continue
  img="$TARGET/boot/initrd.img-${k##*/vmlinuz-}"
  if grep -q 'kernel/firmware/acpi/dsdt.aml' < <(list_initrd "/boot/$(basename "$img")"); then
    echo "   ✅ $(basename "$img") carries kernel/firmware/acpi/dsdt.aml"
  else
    echo "   ⚠️  $(basename "$img") is missing or has NO DSDT override"
    missing=1
  fi
done
[ "$missing" = 0 ] || { echo "!! not every installed kernel has the DSDT in its initramfs — DO NOT REBOOT; investigate (is /boot full?)."; exit 1; }

echo
echo "✅ pre-first-boot install complete. You can reboot into the installed system."
echo "   First boot will have working NVMe, touchpad, touchscreen + quirks."
echo "   Then install the rest (DKMS drivers, metapackage) from your locally built debs,"
echo "   see docs/install/ubuntu.md, section 2."
echo "   Report: honor-fmbp-diag"
