<!-- SPDX-License-Identifier: CC-BY-4.0 -->
# Ubuntu (and Debian)

Target: **Ubuntu 26.04** (kernel 7.0) and later. The packages are built from
[`packaging/debian/`](../../packaging/debian/) and are the successor of drphilth's
[honor-magicbook-pro-14-ubuntu](https://github.com/drphilth/honor-magicbook-pro-14-ubuntu)
packages (same package names, upgrades in place).

## 1. Before you start

- **Disable Secure Boot** in the firmware (F2; Honor may ask you to set a supervisor
  password first). See [Secure Boot](#secure-boot) if you want to keep it on.
- Ubuntu 26.04 defaults to dracut, older releases to initramfs-tools. The DSDT package
  works with either and never swaps the generator.

## 2. Build and install the packages

```bash
sudo apt install git build-essential dpkg-dev debhelper dh-dkms
git clone https://github.com/colorcube/Linux-on-Honor-Magicbook-14-Pro.git
cd Linux-on-Honor-Magicbook-14-Pro
packaging/debian/build.sh              # debs in packaging/debian/out
cd packaging/debian/out
sudo apt install ./honor-magicbook-pro-14_*.deb ./honor-fmbp-{dsdt,udev,battery,tools}_*.deb \
                 ./honor-fmbp-{hwmon,kbdlight}-dkms_*.deb ./huawei-wmi-fmbp-dkms_*.deb
sudo reboot
sudo honor-fmbp-diag
```

Releases after 1.1.1 also have the debs attached: download them from the
[releases page](https://github.com/colorcube/Linux-on-Honor-Magicbook-14-Pro/releases) into
an empty directory and run the same `apt install` there, without building.

Use `apt install ./…`, not `dpkg -i`: apt fetches the dependencies from the Ubuntu
archive first, so the maintainer scripts (which pick the DSDT variant and rebuild the
initramfs) don't stop on a missing one. `build.sh` takes the tracked files of your checkout, including uncommitted
changes to them.

The metapackage `honor-magicbook-pro-14` pulls in:

| Package | Content |
|---|---|
| `honor-fmbp-dsdt` | corrected DSDT (global/Chinese chosen automatically), initramfs-tools hook and dracut config |
| `honor-fmbp-udev` | hwdb/udev quirks (touchpad ghost keys, scancodes, touchscreen ghost, rootless touchscreen toggle) |
| `honor-fmbp-battery` | charge-limit service (`/etc/default/honor-fmbp-battery`, default `70 90`), GNOME extension presets |
| `honor-fmbp-tools` | `honor-fmbp-diag`, `honor-fmbp-touchscreen-toggle`, `honor-fmbp-battery-probe` |
| `honor-fmbp-hwmon-dkms`, `honor-fmbp-kbdlight-dkms`, `huawei-wmi-fmbp-dkms` | drivers (DKMS, rebuilt on kernel updates) |
| `firmware-sof-signed` | Intel SOF audio firmware (from the Ubuntu archive) |

Optional: `packaging/debian/build.sh honor-fmbp-perf` (needs `curl`) builds yhshzh's
High Performance Mode daemon from its release tarball ([performance](../hardware/performance.md)); install
it with `sudo apt install ./honor-fmbp-perf_*.deb`.

**Updating:** pull, rebuild and run the same `apt install` again. For local changes,
bump the version first (`dch -l+local` in `packaging/debian/debian/`) so apt sees a
newer package.

**Without a reboot** (or in a live session) the drivers work right after
`apt install` and `sudo modprobe -r huawei_wmi && sudo modprobe huawei-wmi`, but the
desktop services only look for the keyboard backlight and `platform_profile` when they
start. Restart them:
`sudo systemctl restart upower power-profiles-daemon` and, on KDE,
`systemctl --user restart plasma-powerdevil`.

**Fingerprint reader:** the packages don't touch libfprint, and Ubuntu's libfprint
(1.95.2 on 26.10) supports neither sensor ("No devices available").
`lsusb | grep -iE '10a5|1c7a'` tells which one you have; see
[fixes/libfprint](../../fixes/libfprint/).
- EgisTec `1c7a:05aa`: drphilth's
  [`honor-fmbp-libfprint-sdcp`](https://github.com/drphilth/honor-fmbp-libfprint-sdcp)
  (PPA or `./build.sh --binary`).
- FPC `10a5:9924`: the same package with fpcmoc and libfprint MR !666 added, until
  [drphilth/honor-fmbp-libfprint-sdcp#3](https://github.com/drphilth/honor-fmbp-libfprint-sdcp/pull/3)
  is merged: `git clone -b fpc-9924 https://github.com/mrueg/honor-fmbp-libfprint-sdcp.git`,
  then `./build.sh --binary` and `sudo apt install ./honor-fmbp-libfprint-sdcp_*_amd64.deb`.
  Tested on an FMB-P with Ubuntu 26.10 (enroll, verify, other finger rejected).

After the reboot, `journalctl -k -b | grep "Table Upgrade"` should show
`override [DSDT-HONOR-ARL]`.

Charge limit: edit `/etc/default/honor-fmbp-battery` and run
`sudo systemctl restart honor-fmbp-battery.service`. To turn the service off, use
`sudo systemctl disable honor-fmbp-battery.service`; it then stays off across reboots. For a GNOME Quick Settings toggle,
install the "Battery Health Charging" extension with Extension Manager
(`sudo apt install gnome-shell-extension-manager`) and make sure
it is enabled (`gnome-extensions enable Battery-Health-Charging@maniacx.github.com`).
The package pre-sets its presets to the ranges the EC enforces.

**Removing the DSDT package** is refused on an FMB-P, because on BIOS 1.13/1.16 the
machine then boots without NVMe. This also protects against `apt autoremove` after
removing the metapackage (`sudo apt-mark manual honor-fmbp-dsdt` keeps it). To remove
it anyway: `sudo mkdir -p /etc/honor-fmbp && sudo touch /etc/honor-fmbp/allow-dsdt-removal`.
That opt-in is one-shot: installing the package again deletes it.

**Rescue:** if the system doesn't boot, choose an older kernel under "Advanced options"
in GRUB, or boot a live USB.

**Uninstall:** on an FMB-P, allow the DSDT removal first (see above), then
`sudo apt purge 'honor-fmbp-*' huawei-wmi-fmbp-dkms honor-magicbook-pro-14` (`purge`, so the
GNOME charge-limit presets and the battery settings in `/etc` go too).

**Upgrading from drphilth's 1.0.x packages** happens automatically: `honor-fmbp-udev`,
`-battery` and `-tools` replace `honor-fmbp-config` (apt removes it), and
`honor-fmbp-battery.service` replaces `honor-battery-thresholds.service`. If you changed
`/etc/default/honor-fmbp-battery`, dpkg asks about it because it moves to another
package: keep your version (`N`).

Afterwards, stop the PPA from replacing your local build with its next release:
- If you don't use anything else from it: `sudo apt purge honor-fmbp-archive-keyring`
  (`purge`, because its `sources.list.d` entry is a conffile that `remove` leaves
  behind), and remove any `ppa:drphilth/honor-fmbp` entry that `add-apt-repository`
  created in `/etc/apt/sources.list.d`.
- If you take the fingerprint package `honor-fmbp-libfprint-sdcp` from it (EgisTec
  sensor), keep the PPA and allow only that package from it:
  ```bash
  sudo tee /etc/apt/preferences.d/honor-fmbp-ppa >/dev/null <<'EOF'
  Package: *
  Pin: release o=LP-PPA-drphilth-honor-fmbp
  Pin-Priority: -1

  Package: honor-fmbp-libfprint-sdcp
  Pin: release o=LP-PPA-drphilth-honor-fmbp
  Pin-Priority: 500
  EOF
  ```
  `apt policy honor-fmbp-dsdt` then shows the PPA's 1.0.5 at priority -1, and only
  `honor-fmbp-libfprint-sdcp` has a candidate from the PPA.

### Ubuntu 26.10 (kernel 7.3)

Build and install the same packages in the same way. Kernel 7.3 doesn't make any of
them unnecessary: the DSDT fix, the hwdb quirks, the keyboard backlight driver and the
FMB-P key map are not in mainline. The packages' changelog names 26.04 (`resolute`);
that doesn't matter for a local build.

The difference is `huawei-wmi-fmbp-dkms`: on 7.3 it builds the source with Fuwei Xie's
`platform_profile` series
([details](../../fixes/huawei-wmi-dkms/#performance-mode-platform_profile-73-source-only)),
so GNOME's power mode switches the EC between Smart Mode (Balanced) and High
Performance, and Fn+P is reported back to the desktop. This uses sysfs, not debugfs, so
it also works with Secure Boot. Check it after the reboot:

```bash
cat /sys/firmware/acpi/platform_profile_choices   # balanced performance
powerprofilesctl set performance                  # or the Quick Settings power mode
cat /sys/firmware/acpi/platform_profile           # performance
```

High Performance needs AC power and at least 20 % battery. Otherwise the EC refuses it,
just like Fn+P: `platform_profile` stays `balanced`, while `powerprofilesctl` may still
show performance.

The CPU stays clamped to 50 W without the DTT keep-alive, so build and install
`honor-fmbp-perf` (≥ 0.1.4, section above) for 80–115 W until a thermald with
intel/thermal_daemon#627 is in Ubuntu. It needs Secure Boot off.

Tested on an FMB-P (BIOS 1.18) in an Ubuntu 26.10 live session with kernel 7.3.0-9: the
packages build and install, the DKMS modules build, and the power mode switches the EC
from `powerprofilesctl` and Fn+P. The DSDT package needs an installed system and
was not part of that test.

## 3. Fresh install from a remastered ISO

The stock installer boots (kernel ≥ 6.19 survives the broken DSDT), but without the
override the touchpad is dead and, depending on the kernel, the NVMe may be missing.
[`packaging/debian/iso/build-install-iso.sh`](../../packaging/debian/iso/build-install-iso.sh)
remasters the Ubuntu desktop ISO so the installer and the first boot have the fix:

```bash
packaging/debian/build.sh                     # optional: debs for the offline helper (section 2)
packaging/debian/iso/build-install-iso.sh ubuntu-26.04-desktop-amd64.iso ubuntu-26.04-FMBP.iso
```

Turn Secure Boot off before booting it: kernel lockdown is designed to refuse the
initrd override.

It needs `xorriso`, `squashfs-tools`, `cpio` and `dpkg-dev`, and uses `sudo` for the
squashfs step (run it as your normal user). It works on any Linux, including WSL2 (build
in your WSL home, not under `/mnt/c`). On macOS, use a Linux container or VM. It bakes
in:

1. the DSDT as an initrd ACPI override, prepended to the `initrd` line of **both**
   `grub.cfg` and `loopback.cfg` (Ventoy uses either). Menu entries are tagged
   `[MB-initrd]`;
2. the touchscreen udev rule in the live layer, so touching the screen doesn't toggle
   the microphone;
3. if debs are found in `packaging/debian/out` (or `$DEB_DIR`): an offline install
   helper and a local apt repository under `/honor-fmbp` on the ISO.

Then:

1. Boot the ISO (Ventoy is fine; wait for the copy to flush before unplugging). If the
   touchpad and the touchscreen work, the override is active.
2. Install Ubuntu. **When it finishes, don't click "Restart now".** Open a terminal and
   run the helper. It chroots into the new system and installs `honor-fmbp-dsdt`,
   `-udev`, `-battery` and `-tools` offline, then checks that the
   installed initramfs carries the DSDT. It finds LVM roots and mounts a separate
   `/boot`; encrypted installs have to be unlocked first (it tells you how).

   It asks for the **DSDT variant**: the live session runs the global table, so the
   firmware's variant can't be detected. Keep the default, global, unless you know the
   firmware is the Chinese variant (GNVS at `0x67E19018`); the variant is not the sales
   region (#15). Non-interactive: `sudo SKU=chinese ASSUME_YES=1 …/honor-fmbp-install.sh`.
   A re-run keeps the earlier choice; to change it, re-run with `SKU=global` or `SKU=chinese`.

   ```bash
   sudo /media/cdrom/honor-fmbp/honor-fmbp-install.sh      # or /cdrom/honor-fmbp/...
   # if the installer already unmounted the target:
   #   sudo /media/cdrom/honor-fmbp/honor-fmbp-install.sh /dev/nvme0n1p2
   ```

3. Reboot, then install the drivers and the metapackage from your build as in
   [section 2](#2-build-and-install-the-packages).

## 4. Alternative: `install.sh`

`sudo ./install.sh` also supports apt with initramfs-tools or dracut, without packages.
Don't combine the two: it refuses to run while the packages are installed. Before
switching from it to the packages, run `sudo ./install.sh --uninstall`, which needs the
same DSDT removal opt-in as the package (section 2), and don't reboot in between.
See [fedora.md](fedora.md#3-alternative-installsh-without-packages) for the options.

## Secure Boot

Disabling it is the supported setup. If you keep it on:

- **DSDT override.** Kernel lockdown is supposed to block initrd ACPI overrides. On
  Ubuntu's 7.0 kernel the override still applies because `acpi_table_upgrade()` runs
  before the lockdown hook is armed (drphilth verified `Kernel is locked down` together
  with `Table Upgrade: override [DSDT-HONOR-ARL]`). This is a boot-ordering quirk, not a
  guarantee; a future kernel may ignore the override and the machine then loses the
  touchpad and possibly the NVMe. There is no way to sign a DSDT.
- **DKMS drivers** are signed with the machine's MOK
  (`/var/lib/shim-signed/mok/MOK.der`), which you have to enroll once:

  ```bash
  sudo mokutil --import /var/lib/shim-signed/mok/MOK.der   # sets a one-time password
  sudo reboot                                              # MokManager → Enroll MOK
  ```
