<!-- SPDX-License-Identifier: CC-BY-4.0 -->
# huawei-wmi with FMB-P hotkeys (DKMS)

The in-tree `huawei-wmi` driver doesn't know the FMB-P-specific WMI hotkey codes.
Those keys are dead, and every press logs `Unknown key pressed`. On this laptop the
EC's auto-backlight notifications `0x2e5`/`0x2e6` alone produce hundreds of these
messages per boot. Issue [#4](https://github.com/colorcube/Linux-on-Honor-Magicbook-14-Pro/issues/4).

It installs as a DKMS module that overrides the in-tree driver. There is one source per
kernel series; the `Makefile` builds the newest one that isn't newer than the running
kernel (a newer source may need kernel APIs an older kernel lacks):

| File | Kernel | Contents |
|---|---|---|
| `huawei-wmi-7.0.c` | up to 7.2 (Ubuntu 26.04: 7.0) | mainline v7.0 + [`fmbp-keymap.patch`](fmbp-keymap.patch) |
| `huawei-wmi-7.3.c` | 7.3 and later (Fedora, Ubuntu 26.10) | mainline v7.3 + [`platform-profile-v6/`](platform-profile-v6/) + [`no-charge-mode.patch`](no-charge-mode.patch) + `fmbp-keymap.patch` |

| WMI code | key |
|---|---|
| `0x283` / `0x2a3` | touchpad toggle on/off (F3) |
| `0x288` | camera access toggle (F8) |
| `0x2a0` / `0x2a1` / `0x2a6` | performance mode (Fn+P): balanced / performance / rejected, `KEY_PROG1` on 7.0; on 7.3 a `platform_profile` update instead (below); see #27 |
| `0x2a7` | refresh-rate toggle (Fn+R) |
| `0x2b1`–`0x2b4` | keyboard-backlight level changed (Fn+Space): **ignored**. The EC cycles 0/50/100 % itself, so passing them on as keys made the desktop step a second time (fixed in 1.0.5) |
| `0x2e0` / `0x2e1` | camera module enable/disable |
| `0x2e5`–`0x2e8` | EC notifications (ignored) |

`0x28e` → Print is already in mainline, so you don't need a hwdb entry for it.

Battery thresholds need **no** driver change; see [`../battery/`](../battery/).

## Performance mode (`platform_profile`, 7.3 source only)

`platform-profile-v6/` is Fuwei Xie's series
"[PATCH v6 0/6] platform/x86: huawei-wmi: Expose native firmware power profiles"
([lore](https://lore.kernel.org/platform-driver-x86/39A69CF5840A09EE+20261217082746.230332-1-12313607@mail.sustech.edu.cn/)),
unmodified. It is **under review, not merged**. It exposes the firmware's Smart Mode and
High Performance (`\GTUB` / `\STUB`) as the `balanced` and `performance` platform profiles,
so the desktop power mode (power-profiles-daemon, tuned-ppd) switches the EC directly,
Fn+P and the EC falling back to Smart Mode (unplugging AC, refusal below 20 %) are
reported back, and none of it needs debugfs, so it works with Secure Boot. Power Saver
maps to `balanced`. The driver detects `\GTUB` / `\STUB` itself; without them no profile
is registered.

v6 builds on two commits that are not in v7.3, kept in `platform-profile-v6/base/`:

- `0001`: keyboard backlight for the MateBook X Pro 2020, enabled by DMI only there (no
  effect on the FMB-P, which uses [honor-fmbp-kbdlight](../honor-fmbp-kbdlight/)).
- `0002`: battery thresholds written through `\SBCM` instead of `\SBTT`. The maintainer
  [dropped it](https://lore.kernel.org/platform-driver-x86/5e119452-098f-f854-08bc-1984b4774069@linux.intel.com/)
  from the review branch after v6 was posted; it failed to lift the limit on a MateBook
  16s and is to be resent. Writing thresholds this way is untested on the FMB-P, so
  [`no-charge-mode.patch`](no-charge-mode.patch) takes it out again: the thresholds still
  go through `\SBTT`, where the [preset pairs](../battery/) are known to arm the EC.

The series doesn't apply to v7.0 (it builds on fn-lock changes from 7.1–7.3), so the 7.0
source keeps the plain keymap.

**v6 was tested on two FMB-P** by its reviewers, on kernel 7.3.8, with `base/0002` and
without our keymap:
[yhshzh](https://lore.kernel.org/platform-driver-x86/20261217131632.88526-1-yhshzh0@gmail.com/)
(225H, BIOS 1.16, power-profiles-daemon) and
[colorcube](https://lore.kernel.org/platform-driver-x86/G01kECeiQLChnOp7LBAwtQ@colorcube.de/)
(285H, BIOS 1.13, tuned-ppd, KDE). The desktop, Fn+P and the EC stay in sync, and the mode
survives s2idle on AC. The exact source here (v6 without `\SBCM`, plus the keymap) is
only build-tested so far. For the tests of v5 see [testing.md](../../docs/testing.md).

tuned-ppd and power-profiles-daemon only watch `platform_profile` if it exists when they
start: after loading the module by hand, restart them (a reboot does it anyway).

The EC refuses High Performance on battery, and below 20 % charge also on AC. The write
to `platform_profile` still succeeds on the FMB-P; once the EC reports the refusal, the
driver's `platform_profile` goes back to `balanced`, but power-profiles-daemon can keep
showing performance.

```sh
cat /sys/firmware/acpi/platform_profile_choices   # balanced performance
powerprofilesctl set performance                  # or the desktop's power mode menu
```

The 50 W clamp is a separate problem: lifting it still needs the DTT keep-alive from
[honor-fmbp-perf](../../docs/hardware/performance.md) (or a thermald with
intel/thermal_daemon#627). honor-fmbp-perf also switches the EC mode itself. With this
driver it needs 0.1.4 or later, which reads the series' new debugfs `call` output
([yhshzh/honor-fmbp-perf#5](https://github.com/yhshzh/honor-fmbp-perf/pull/5)).
`platform_profile` follows `honor-perf high|balanced` through the EC's mode event.

If you're using Evernight Vista 45.0（Plan on Jan 1st,2027 release）and the kernel is updated to 7.4.0, performance mode is supported.

## Regenerate

For a new kernel series X.Y, add `huawei-wmi-X.Y.c`:

```sh
mkdir -p t/drivers/platform/x86
curl -o t/drivers/platform/x86/huawei-wmi.c \
  https://raw.githubusercontent.com/torvalds/linux/vX.Y/drivers/platform/x86/huawei-wmi.c
# 7.3 and later, while the series is not in mainline (its Kconfig hunk is skipped):
git -C t init -q
git -C t apply --include=drivers/platform/x86/huawei-wmi.c \
  "$PWD"/platform-profile-v6/base/*.patch "$PWD"/platform-profile-v6/*.patch \
  "$PWD"/no-charge-mode.patch
mv t/drivers/platform/x86/huawei-wmi.c huawei-wmi-X.Y.c
patch huawei-wmi-X.Y.c < fmbp-keymap.patch
sed -i '1s/GPL-2.0$/GPL-2.0-only/' huawei-wmi-X.Y.c   # the SPDX id in LICENSES/
```

Bump `PACKAGE_VERSION` in `dkms.conf` (and `wmi_ver` in the Fedora spec) when a source
changes: DKMS doesn't rebuild a version it has already installed.

The Kconfig hunk only adds `select ACPI_PLATFORM_PROFILE`, which Fedora and Ubuntu
kernels already enable. Once the series is in mainline, drop `platform-profile-v6/` and
`no-charge-mode.patch` and regenerate from that release. If the `\SBCM` change is merged
too, check first that writing `70 90` and `0 100` still works on an FMB-P.

## Evernight Vista

From [Evernight Vista](https://copr.fedorainfracloud.org/coprs/evernightvista/evernight-vista) 45.0 on (release planned for
2027-01-01), its kernel includes the huawei-wmi driver with the FMB-P hotkeys, so you don't need to install it there.

## Install

```sh
dkms status huawei-wmi-fmbp    # remove older versions: sudo dkms remove huawei-wmi-fmbp/<version> --all
v=$(sed -n 's/^PACKAGE_VERSION="\(.*\)"/\1/p' dkms.conf)
sudo cp -r . "/usr/src/huawei-wmi-fmbp-$v"
sudo dkms install "huawei-wmi-fmbp/$v"
sudo modprobe -r huawei_wmi && sudo modprobe huawei-wmi
```

To check it works, run `journalctl -k -b | grep -c "Unknown key pressed"`. It should
stay at 0.

## Upstream

The goal is to get these mappings into mainline `huawei-wmi`. The `platform_profile`
provider for Fn+P (`\GTUB`/`\STUB`, see #27) is under review (above). Then this module can
go away.

## Credits

- **egormanga**: FMB-P/MagicBook key assignments in
  [aymanbagabas/Huawei-WMI#93](https://github.com/aymanbagabas/Huawei-WMI/pull/93).
- **tsukasagenesis**: adapted them to the in-kernel driver and added the remaining
  codes (PR #21).
- **Fuwei Xie**: the `platform_profile` series; **yhshzh**: tested its RFC and v6 on an FMB-P.
- **mrueg**: per-kernel-series layout (drphilth/honor-magicbook-pro-14-ubuntu#11).
- **Ayman Bagabas** and the kernel contributors: the `huawei-wmi` driver itself (GPL-2.0).
