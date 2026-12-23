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
| `huawei-wmi-7.3.c` | 7.3 and later (Fedora, Ubuntu 26.10) | mainline v7.3 + [`platform-profile-v5/`](platform-profile-v5/) + `fmbp-keymap.patch` |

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

`platform-profile-v5/` is Fuwei Xie's series
"[PATCH v5 0/3] platform/x86: huawei-wmi: native firmware power profiles"
([lore](https://lore.kernel.org/all/C155DF63B372E25F+20261201144116.357623-1-12313607@mail.sustech.edu.cn/),
[patchwork](https://patchwork.kernel.org/project/platform-driver-x86/list/?series=1228244)),
unmodified. It is **under review, not merged**. It exposes the firmware's Smart Mode and
High Performance (`\GTUB` / `\STUB`) as the `balanced` and `performance` platform profiles,
so the desktop power mode (power-profiles-daemon, tuned-ppd) switches the EC directly,
Fn+P and the EC falling back to Smart Mode (unplugging AC, refusal below 20 %) are
reported back, and none of it needs debugfs, so it works with Secure Boot. Power Saver
maps to `balanced`. The driver detects `\GTUB` / `\STUB` itself; without them no profile
is registered.

v5 doesn't apply to v7.0 (it builds on fn-lock changes from 7.1–7.3), so the 7.0 source
keeps the plain keymap. RFC v2 of the series was tested on an FMB-P (225H, BIOS 1.16) by
yhshzh. **v5 was tested on a global FMB-P** (285H, BIOS 1.13, Fedora 45, kernel 7.3.8,
tuned-ppd, KDE; #51): the KDE power applet, tuned-ppd and Fn+P stay in sync with the EC,
AC unplug falls back to Smart Mode, Fn+P on battery is refused, one notification per
change. Also tested on BIOS 1.18 with power-profiles-daemon 0.30
([testing.md](../../docs/testing.md), machine C). tuned-ppd and power-profiles-daemon only
watch `platform_profile` if it exists when they start: after loading the module by hand,
restart them (a reboot does it anyway).

The EC refuses High Performance on battery, and below 20 % charge also on AC. Once it
reports the refusal, the driver's `platform_profile` goes back to `balanced`, but
power-profiles-daemon can keep showing performance.

```sh
cat /sys/firmware/acpi/platform_profile_choices   # balanced performance
powerprofilesctl set performance                  # or the desktop's power mode menu
```

The 50 W clamp is a separate problem: lifting it still needs the DTT keep-alive from
[honor-fmbp-perf](../../docs/hardware/performance.md) (or a thermald with
intel/thermal_daemon#627). honor-fmbp-perf also switches the EC mode itself. With this
driver it needs 0.1.4 or later, which reads the series' new debugfs `call` output
([yhshzh/honor-fmbp-perf#5](https://github.com/yhshzh/honor-fmbp-perf/pull/5)), and
`platform_profile` may show the previous mode after `honor-perf high|balanced` until the
EC reports the next mode change.

If you're using Evernight Vista 45.0（Plan on Jan 1st,2027 release）and the kernel is updated to 7.4.0, performance mode is supported.

## Regenerate

For a new kernel series X.Y, add `huawei-wmi-X.Y.c`:

```sh
mkdir -p t/drivers/platform/x86
curl -o t/drivers/platform/x86/huawei-wmi.c \
  https://raw.githubusercontent.com/torvalds/linux/vX.Y/drivers/platform/x86/huawei-wmi.c
# 7.3 and later, while the series is not in mainline (its Kconfig hunk is skipped):
git -C t init -q
git -C t apply --include=drivers/platform/x86/huawei-wmi.c "$PWD"/platform-profile-v5/*.patch
mv t/drivers/platform/x86/huawei-wmi.c huawei-wmi-X.Y.c
patch huawei-wmi-X.Y.c < fmbp-keymap.patch
```

The Kconfig hunk only adds `select ACPI_PLATFORM_PROFILE`, which Fedora and Ubuntu
kernels already enable. Once the series is in mainline, drop `platform-profile-v5/` and
regenerate from that release.

## Evernight Vista

From [Evernight Vista](https://copr.fedorainfracloud.org/coprs/evernightvista/evernight-vista) 45.0 on (release planned for
2027-01-01), its kernel includes the huawei-wmi driver with the FMB-P hotkeys, so you don't need to install it there.

## Install

```sh
sudo cp -r . /usr/src/huawei-wmi-fmbp-7.3.1
sudo dkms install huawei-wmi-fmbp/7.3.1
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
- **Fuwei Xie**: the `platform_profile` series; **yhshzh**: tested its RFC on an FMB-P.
- **mrueg**: per-kernel-series layout (drphilth/honor-magicbook-pro-14-ubuntu#11).
- **Ayman Bagabas** and the kernel contributors: the `huawei-wmi` driver itself (GPL-2.0).
