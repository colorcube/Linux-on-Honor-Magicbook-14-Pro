<!-- SPDX-License-Identifier: CC-BY-4.0 -->
# Performance mode, power limits, fans (#27, #7)

## Fans

The EC controls both fans by itself, and no fan curve is exposed. To show the RPM, use
[`fixes/honor-fmbp-hwmon/`](../../fixes/honor-fmbp-hwmon/) (EC `0x2C`/`0x2E`). At idle
the fans really stop, so `sensors` then shows 0 RPM.

## High Performance Mode (高能模式)

yhshzh analysed this on BIOS 1.16 with a Core Ultra 5 225H (#27). On Windows the mode
needs three layers working together:

1. **EC mode** via the standard HWMI interface (the one `huawei-wmi` uses):
   - `\GTUB` (`0x0E04`) queries the mode.
   - `\STUB` sets it: `0x000F04` for smart, `0x010F04` for performance.

   Fn+P does the same in the EC and reports it through WMI events `0x2a0` (smart),
   `0x2a1` (performance) and `0x2a6` (rejected: on battery or below 20 %).
2. **Intel DPTF DataVault**: `thermald --adaptive` follows the OEM variables and sets
   PL1/TCC/ITMT. thermald 2.5.13 ignores the separate *PL2 AP Policy*, so PL2 stays at
   50 W.
3. **DTT keep-alive**: unless something writes to `/sys/bus/platform/devices/INTC1042:00/imok`,
   the EC clamps package power to **50 W**. Released thermald versions don't do this yet
   (see Upstream below).

The balanced profile of `power-profiles-daemon` uses EPP 128, which held the 225H to
about 25 W. Honor uses EPP 64 for AC balanced.

**Interim workaround:** yhshzh's [honor-fmbp-perf](https://github.com/yhshzh/honor-fmbp-perf)
is a small daemon and CLI (Python, systemd, GPL-2.0-or-later, gated to the FMB-P). It
works together with `thermald --adaptive` and does the following:
- mode switching via `\GTUB`/`\STUB` (huawei-wmi debugfs)
- PL2 from the DataVault, matched to the CPU SKU
- `imok` keep-alive, only while thermald runs, so the EC failsafe still works
- EPP 64 on AC balanced
- notifications on Fn+P

It was tested on a Chinese unit (BIOS 1.16, Core Ultra 5 225H). It also works with
`fixes/huawei-wmi-dkms` installed. Only the instant "mode rejected" (`0x2a6`) notice
needs the stock driver.

**Fedora package:** `sudo dnf install honor-fmbp-perf` from the
[COPR](https://copr.fedorainfracloud.org/coprs/colorcube/honor-fmbp/). It is optional
and not part of `honor-magicbook-pro-14`. The service starts after installation, or
right away with `sudo systemctl start honor-perf`. Use `honor-perf status|high|balanced`
or Fn+P. Since v0.1.1 the power profile (balanced/performance) is synced over D-Bus,
which works with both tuned-ppd (Fedora's default) and power-profiles-daemon.

**Ubuntu package:** `packaging/debian/build.sh honor-fmbp-perf`, then
`sudo apt install ./packaging/debian/out/honor-fmbp-perf_*.deb` (suggested by
`honor-magicbook-pro-14`, not installed by it), built from
[`packaging/debian/honor-fmbp-perf/`](../../packaging/debian/honor-fmbp-perf/).

Measured on a global FMB-P (Core Ultra 9 285H, BIOS 1.13, Fedora 45), full load on AC:

| Setup | Package power | PL1 / PL2 |
|---|---|---|
| without the daemon | 50.1 W (EC clamp) | 65 / 50 W |
| daemon, Smart Mode | 80.0 W | 65 / 80 W |
| daemon, High Performance | 92.7 W | 75 / 115 W |

With `huawei-wmi-fmbp-dkms` 1.1.0 (kernel 7.3, `platform_profile`) the desktop's power
mode and Fn+P switch the EC mode, and `honor-fmbp-perf` (≥ 0.1.4, which reads the new
debugfs format) adds PL2 and the keep-alive: 59.8 W balanced, 89.6 W
performance via the KDE applet, 91.2 W after Fn+P (PL1 75 W / PL2 115 W), measured
after a reboot on Fedora 45 / 7.3.8.

**Upstream:**
- **Kernel:** Fuwei Xie's RFC v2 series adds `platform_profile` (`\GTUB`/`\STUB`, events
  `0x2a0`/`0x2a1`/`0x2a6`) to huawei-wmi
  ([cover letter](https://lore.kernel.org/r/69C3BBDEF214121E+20261118161311.17252-1-12313607@mail.sustech.edu.cn)).
  It is under review by Ilpo Järvinen, and yhshzh tested it on an FMB-P. v6 of the
  series is included in `huawei-wmi-fmbp-dkms` for kernel 7.3
  ([fixes/huawei-wmi-dkms](../../fixes/huawei-wmi-dkms/#performance-mode-platform_profile-73-source-only)),
  so the desktop's power mode switches Smart Mode / High Performance there, also with
  Secure Boot. Tested on the FMB-P with tuned-ppd and KDE (v5: #51, below; v6: reports
  linked there). The 50 W clamp still needs the keep-alive below.
- **thermald:** yhshzh's `imok` keep-alive handling (answering the firmware's
  `INT3400` `THERMAL_EVENT_KEEP_ALIVE`) was accepted into the `thermald_next_reorg`
  branch ([intel/thermal_daemon#627](https://github.com/intel/thermal_daemon/pull/627))
  and will be in a future release. His dynamic-IDSP sub-policies for PL2 and ITMT,
  including restoring PL2 on exit, were merged into `master` as well
  ([intel/thermal_daemon#641](https://github.com/intel/thermal_daemon/pull/641)). Once a
  thermald release contains both, thermald handles `imok`, PL1/PL2 and ITMT itself, and
  `honor-fmbp-perf` is only needed for Fn+P (EC mode switching) until the huawei-wmi
  `platform_profile` series lands.

Credit: **yhshzh** (full analysis, measurements, honor-fmbp-perf), **Fuwei Xie** (kernel series), **mrueg**
(series in the DKMS module, perf packaging), **tsukasagenesis** (power-profiles-daemon notes).
