# SPDX-License-Identifier: GPL-2.0-or-later
# SPDX-FileCopyrightText: 2026 René Fritz and the Linux-on-Honor-Magicbook-14-Pro contributors
# Fedora packages for the HONOR MagicBook Pro 14 2025 (FMB-P) fixes.
# https://github.com/colorcube/Linux-on-Honor-Magicbook-14-Pro

%global hwmon_ver    1.0
%global kbdlight_ver 1.1
%global wmi_ver      7.3.2

Name:           honor-fmbp
Version:        1.1.2
Release:        1%{?dist}
Summary:        Linux support for the HONOR MagicBook Pro 14 2025 (FMB-P)
License:        GPL-2.0-or-later AND GPL-2.0-only AND CC-BY-4.0 AND LicenseRef-OEM-firmware-derived
URL:            https://github.com/colorcube/Linux-on-Honor-Magicbook-14-Pro
Source0:        %{url}/archive/v%{version}/%{name}-%{version}.tar.gz
BuildArch:      noarch
BuildRequires:  make
BuildRequires:  systemd-rpm-macros

%description
Fixes, drivers and configuration for the HONOR MagicBook Pro 14 2025 (FMB-P):
corrected DSDT, udev/hwdb quirks, Fn-key, fan and keyboard-backlight drivers
and a charge-limit service. Install the metapackage honor-magicbook-pro-14.

# --------------------------------------------------------------------------
%package -n honor-magicbook-pro-14
Summary:        Metapackage: everything for the HONOR MagicBook Pro 14 2025 (FMB-P)
Requires:       %{name}-dsdt = %{version}-%{release}
Requires:       %{name}-udev = %{version}-%{release}
Requires:       %{name}-battery = %{version}-%{release}
Requires:       %{name}-tools = %{version}-%{release}
Requires:       %{name}-hwmon-dkms = %{version}-%{release}
Requires:       %{name}-kbdlight-dkms = %{version}-%{release}
Requires:       huawei-wmi-fmbp-dkms = %{version}-%{release}
Recommends:     libfprint >= 1.94.100-1.1.honor

%description -n honor-magicbook-pro-14
Pulls in all fixes for the HONOR MagicBook Pro 14 2025 (FMB-P). The patched
libfprint for the FPC 10a5:9924 fingerprint sensor is recommended.

%package dsdt
Summary:        Corrected ACPI DSDT for the HONOR MagicBook Pro 14 (FMB-P)
License:        LicenseRef-OEM-firmware-derived AND GPL-2.0-only
Requires:       dracut
Requires:       coreutils

%description dsdt
Corrected DSDT (NFC0 load-abort fix, touchscreen PowerResource) loaded as an
early-initramfs ACPI table override via dracut. Selects the global or Chinese
table from the firmware at install time. Secure Boot must be disabled.

%package udev
Summary:        udev/hwdb quirks for the HONOR MagicBook Pro 14 (FMB-P)
Requires:       systemd-udev

%description udev
Stops the touchpad's ghost brightness keys, silences meaningless EC
scancodes (e078, f8) and inhibits the touchscreen's bogus second HID
interface.

%package battery
Summary:        Charge-limit service for the HONOR MagicBook Pro 14 (FMB-P)
%{?systemd_requires}

%description battery
Applies the charge threshold from /etc/default/honor-fmbp-battery at boot.
The EC only enforces the presets 40 70, 70 90 and 95 100.

%package tools
Summary:        Diagnostic tools for the HONOR MagicBook Pro 14 (FMB-P)

%description tools
honor-fmbp-diag (status report for bug reports), honor-fmbp-battery-probe
and honor-fmbp-touchscreen-toggle.

%package hwmon-dkms
Summary:        Fan RPM hwmon driver for the HONOR MagicBook Pro 14 (FMB-P) (DKMS)
License:        GPL-2.0-only
Requires:       dkms
Requires(post): %{name}-tools = %{version}-%{release}
Requires(preun): %{name}-tools = %{version}-%{release}
Requires:       kernel-devel-matched

%description hwmon-dkms
Exposes the two EC fan tachometers as a hwmon device (sensors).

%package kbdlight-dkms
Summary:        Keyboard backlight driver for the HONOR MagicBook Pro 14 (FMB-P) (DKMS)
License:        GPL-2.0-only
Requires:       dkms
Requires(post): %{name}-tools = %{version}-%{release}
Requires(preun): %{name}-tools = %{version}-%{release}
Requires:       kernel-devel-matched

%description kbdlight-dkms
Registers the keyboard backlight as LED huawei::kbd_backlight.

%package -n huawei-wmi-fmbp-dkms
Summary:        huawei-wmi with the HONOR MagicBook Pro 14 (FMB-P) hotkey map (DKMS)
License:        GPL-2.0-only
Requires:       dkms
Requires(post): %{name}-tools = %{version}-%{release}
Requires(preun): %{name}-tools = %{version}-%{release}
Requires:       kernel-devel-matched

%description -n huawei-wmi-fmbp-dkms
The kernel's huawei-wmi driver plus the FMB-P hotkey codes (touchpad toggle,
camera, Fn+P, Fn+R, keyboard backlight). Overrides the in-tree module.

# --------------------------------------------------------------------------
%prep
%autosetup -n Linux-on-Honor-Magicbook-14-Pro-%{version}

%build
# nothing to build: DKMS builds the modules on the target, the DSDT is prebuilt

%install
# files shared with the other packages: Makefile in the repository root
for m in honor-fmbp-hwmon:%{hwmon_ver} honor-fmbp-kbdlight:%{kbdlight_ver} huawei-wmi-dkms:%{wmi_ver}; do
    test "$(sed -n 's/^PACKAGE_VERSION="\(.*\)"/\1/p' fixes/${m%%:*}/dkms.conf)" = "${m##*:}"
done
make install DESTDIR=%{buildroot} PREFIX=%{_prefix} BINDIR=%{_bindir} SBINDIR=%{_sbindir} \
    DATADIR=%{_datadir}/%{name} UDEVDIR=%{_prefix}/lib/udev UNITDIR=%{_unitdir} \
    MODLOADDIR=%{_modulesloaddir} SRCDIR=%{_usrsrc} SYSCONFDIR=%{_sysconfdir}
# dsdt
install -Dm644 dsdt/initramfs/dracut-10-honor-fmbp-dsdt.conf %{buildroot}%{_prefix}/lib/dracut/dracut.conf.d/10-honor-fmbp-dsdt.conf
install -d %{buildroot}%{_prefix}/lib/%{name}/acpi
touch %{buildroot}%{_prefix}/lib/%{name}/acpi/dsdt.aml
# battery
install -d %{buildroot}%{_presetdir}
echo "enable honor-fmbp-battery.service" > %{buildroot}%{_presetdir}/50-honor-fmbp-battery.preset
# tools
install -Dm755 packaging/fedora/honor-fmbp/honor-fmbp-dkms %{buildroot}%{_libexecdir}/honor-fmbp/honor-fmbp-dkms

# --------------------------------------------------------------------------
%post dsdt
# the removal opt-in is one-shot: a reinstalled or upgraded package is protected again
rm -f %{_sysconfdir}/honor-fmbp/allow-dsdt-removal
# also warns when GRUB loads another DSDT that would shadow ours
%{_sbindir}/honor-fmbp-dsdt-select || :

%preun dsdt
# Erasing it drops the DSDT from the next initramfs. On BIOS 1.13/1.16 the stock table
# aborts loading and the machine boots without NVMe, and `dnf remove honor-magicbook-pro-14`
# takes this package along (clean_requirements_on_remove). Refuse on an FMB-P with a
# selected table unless the admin opts in, like the Debian package; a failing %%preun
# stops rpm from erasing it.
if [ "$1" -eq 0 ] && [ "$(cat /sys/class/dmi/id/sys_vendor 2>/dev/null)" = HONOR ] &&
   [ "$(cat /sys/class/dmi/id/product_name 2>/dev/null)" = FMB-P ] &&
   [ -s %{_prefix}/lib/%{name}/acpi/dsdt.aml ] &&
   [ ! -e %{_sysconfdir}/honor-fmbp/allow-dsdt-removal ]; then
    cat >&2 <<'EOF'

honor-fmbp-dsdt: REFUSING to remove the corrected DSDT on this HONOR FMB-P.
  Without it the next initramfs has no DSDT override: on BIOS 1.13/1.16 the machine
  boots WITHOUT NVMe, on 1.17 and later the touchscreen stops working.
  Keep it when removing honor-magicbook-pro-14:  sudo dnf mark user honor-fmbp-dsdt
  To remove it anyway:  sudo mkdir -p /etc/honor-fmbp && sudo touch /etc/honor-fmbp/allow-dsdt-removal

EOF
    exit 1
fi

%postun dsdt
if [ "$1" -eq 0 ]; then
    msg="honor-fmbp-dsdt removed: after the next reboot the touchpad, touchscreen and USB-C need the DSDT override again (reinstall honor-fmbp-dsdt)."
    { printf '\n%s\n' "$msg" > /dev/tty; } 2>/dev/null || :
    echo "WARNING: $msg" >&2
    command -v dracut >/dev/null && { dracut --force --regenerate-all >/dev/null 2>&1 || :; }
fi

%post udev
systemd-hwdb update >/dev/null 2>&1 || :
udevadm control --reload >/dev/null 2>&1 || :
udevadm trigger -s input >/dev/null 2>&1 || :

%postun udev
systemd-hwdb update >/dev/null 2>&1 || :
udevadm control --reload >/dev/null 2>&1 || :

%post battery
%systemd_post honor-fmbp-battery.service

%preun battery
%systemd_preun honor-fmbp-battery.service

%postun battery
%systemd_postun_with_restart honor-fmbp-battery.service

# honor-fmbp-dkms only rebuilds when the sources changed (Fedora's DKMS regenerates all
# initramfs images after every install); the DKMS version is stable across updates,
# so modules are only removed on erase
%define dkms_post() %{_libexecdir}/honor-fmbp/honor-fmbp-dkms install %1 %2 || :
%define dkms_preun() if [ "$1" -eq 0 ]; then %{_libexecdir}/honor-fmbp/honor-fmbp-dkms remove %1 %2 || :; fi

%post hwmon-dkms
%dkms_post honor-fmbp-hwmon %{hwmon_ver}
modprobe honor-fmbp-hwmon >/dev/null 2>&1 || :
%preun hwmon-dkms
%dkms_preun honor-fmbp-hwmon %{hwmon_ver}

%post kbdlight-dkms
%dkms_post honor-fmbp-kbdlight %{kbdlight_ver}
modprobe honor-fmbp-kbdlight >/dev/null 2>&1 || :
%preun kbdlight-dkms
%dkms_preun honor-fmbp-kbdlight %{kbdlight_ver}

%post -n huawei-wmi-fmbp-dkms
%dkms_post huawei-wmi-fmbp %{wmi_ver}
%preun -n huawei-wmi-fmbp-dkms
%dkms_preun huawei-wmi-fmbp %{wmi_ver}

# --------------------------------------------------------------------------
%files -n honor-magicbook-pro-14
%license LICENSE
%doc README.md CONTRIBUTORS.md docs/testing.md

%files dsdt
%license LICENSES/LicenseRef-OEM-firmware-derived.txt LICENSES/GPL-2.0-only.txt
%doc dsdt/README.md docs/dsdt-root-cause.md
%{_datadir}/%{name}/
%{_sbindir}/honor-fmbp-dsdt-select
%{_prefix}/lib/dracut/dracut.conf.d/10-honor-fmbp-dsdt.conf
%dir %{_prefix}/lib/%{name}
%dir %{_prefix}/lib/%{name}/acpi
%ghost %{_prefix}/lib/%{name}/acpi/dsdt.aml

%files udev
%license LICENSES/GPL-2.0-or-later.txt LICENSES/GPL-2.0-only.txt
%doc fixes/udev/README.md
%{_udevhwdbdir}/61-honor-fmbp-keyboard.hwdb
%{_udevhwdbdir}/61-honor-fmbp-touchpad.hwdb
%{_udevrulesdir}/99-honor-fmbp-touchscreen.rules
%{_udevrulesdir}/99-honor-fmbp-touchscreen-toggle.rules

%files battery
%license LICENSES/GPL-2.0-only.txt
%doc fixes/battery/README.md
%{_unitdir}/honor-fmbp-battery.service
%{_udevrulesdir}/99-honor-fmbp-battery.rules
%{_presetdir}/50-honor-fmbp-battery.preset
%config(noreplace) %{_sysconfdir}/default/honor-fmbp-battery

%files tools
%license LICENSES/GPL-2.0-or-later.txt LICENSES/GPL-2.0-only.txt
%{_bindir}/honor-fmbp-diag
%{_bindir}/honor-fmbp-touchscreen-toggle
%{_sbindir}/honor-fmbp-battery-probe
%dir %{_libexecdir}/honor-fmbp
%{_libexecdir}/honor-fmbp/honor-fmbp-dkms

%files hwmon-dkms
%license LICENSES/GPL-2.0-only.txt
%{_usrsrc}/honor-fmbp-hwmon-%{hwmon_ver}/
%{_modulesloaddir}/honor-fmbp-hwmon.conf

%files kbdlight-dkms
%license LICENSES/GPL-2.0-only.txt
%{_usrsrc}/honor-fmbp-kbdlight-%{kbdlight_ver}/
%{_modulesloaddir}/honor-fmbp-kbdlight.conf

%files -n huawei-wmi-fmbp-dkms
%license LICENSES/GPL-2.0-only.txt
%{_usrsrc}/huawei-wmi-fmbp-%{wmi_ver}/

%changelog
* Sat Dec 26 2026 René Fritz <13253123+colorcube@users.noreply.github.com> - 1.1.2-1
- huawei-wmi: on kernel 7.3, v6 of Fuwei Xie's platform_profile series instead of
  v5; battery thresholds still through \SBTT (DKMS 7.3.2) (mrueg, #71)
- build: refuse a prebuilt DSDT whose OEM revision the kernel would ignore
  (mrueg, #72)
- install.sh: remove every installed DKMS version of a module (mrueg, #70)

* Wed Dec 16 2026 René Fritz <13253123+colorcube@users.noreply.github.com> - 1.1.1-1
- dsdt: refuse to erase honor-fmbp-dsdt on an FMB-P with a selected table unless
  /etc/honor-fmbp/allow-dsdt-removal exists (one-shot), so removing the metapackage
  can't leave the next boot without NVMe (mrueg, #63)
- install via the shared Makefile, same file list as the Arch package (mrueg, #63)
- DKMS helper: drop the previous DKMS version of a module after a version bump
  (mrueg, #64)
- battery: the udev rule starts the service only while it is enabled (mrueg, #64)
- kbdlight: keep the Fn+Space level across suspend; poll_ms read-only (mrueg, #64)
- diag: findings, performance and sleep sections, module sources (mrueg, #61)
- battery-probe: restore the previous thresholds, safe log file (mrueg, #62)

* Thu Dec 10 2026 René Fritz <13253123+colorcube@users.noreply.github.com> - 1.1.0-1
- huawei-wmi: on kernel 7.3, Fuwei Xie's platform_profile series v5: the desktop
  power mode (KDE/GNOME, tuned-ppd) switches Smart Mode / High Performance, Fn+P
  is reported back, also with Secure Boot (mrueg, #57; tested on the FMB-P, #51)
- DKMS helper: rebuild changed modules for every installed kernel with headers, not
  only the running one (a newer, not yet booted kernel kept the old build); one
  initramfs regeneration per module
- kbdlight: DMI modalias for autoloading (mrueg, #53)
- dsdt-select: warn when GRUB loads another DSDT that shadows ours (mrueg, #54)
- diag: DSDT override section, lockdown mode, faster package lookup (mrueg, #55)

* Wed Dec 09 2026 René Fritz <13253123+colorcube@users.noreply.github.com> - 1.0.9-1
- hwmon: no more ±256 RPM spikes from combining two different fan readings
  (mrueg, #48)
- dsdt-select: --mkinitcpio mode for the Arch package, stricter option handling
  (sujoshua, #43)
- diag: reports whether the HDR EDID override is active (sujoshua, #43)

* Tue Nov 24 2026 René Fritz <13253123+colorcube@users.noreply.github.com> - 1.0.8-1
- udev: run the touchscreen rules on the eventN node only (no more errors in the
  journal on every add/remove)
- battery: also start the charge-limit service when huawei-wmi binds, in case the
  driver probes after the service was evaluated
  (both fixes by mrueg, drphilth/honor-magicbook-pro-14-ubuntu)

* Tue Nov 24 2026 René Fritz <13253123+colorcube@users.noreply.github.com> - 1.0.7-1
- honor-fmbp-dsdt-select: detect the variant only from the firmware's own DSDT; keep
  an existing selection while an override is active or detection fails; only drop it
  when DMI shows other hardware; reject invalid dsdt-force values (rules by mrueg,
  drphilth/honor-magicbook-pro-14-ubuntu#7)
- Warn when honor-fmbp-dsdt is removed

* Tue Nov 24 2026 René Fritz <13253123+colorcube@users.noreply.github.com> - 1.0.6-1
- kbdlight: report Fn+Space level changes made by the EC to the desktop
  (brightness_hw_changed), so the OSD and slider follow (#38)
- DKMS helper: really rebuild modules whose sources changed (dkms build --force;
  install --force alone reused the old build, so the 1.0.5 keymap fix never became
  active) and reload modules that are already loaded; rebuilds every module once

* Tue Nov 24 2026 René Fritz <13253123+colorcube@users.noreply.github.com> - 1.0.5-1
- huawei-wmi: ignore the keyboard-backlight notifications 0x2b1-0x2b4 (the EC
  cycles the level itself; as key presses the desktop stepped a second time) and
  the EC notifications 0x2e7/0x2e8
- Fedora 45 builds

* Tue Nov 24 2026 René Fritz <13253123+colorcube@users.noreply.github.com> - 1.0.4-1
- Faster updates: DKMS modules are only rebuilt when their sources changed, and the
  initramfs is only regenerated when the selected DSDT changed
- Long steps (DKMS build, initramfs rebuild) are announced on the terminal

* Tue Nov 24 2026 René Fritz <13253123+colorcube@users.noreply.github.com> - 1.0.3-1
- udev: also map the touchpad ghost device's mic-mute usage (0xff010001) to reserved;
  it got stuck after resume and toggled the microphone (F7 comes via huawei-wmi)

* Tue Nov 24 2026 René Fritz <13253123+colorcube@users.noreply.github.com> - 1.0.2-1
- .copr/Makefile: accept the absolute spec path COPR passes (1.0.1 failed to build)

* Tue Nov 24 2026 René Fritz <13253123+colorcube@users.noreply.github.com> - 1.0.1-1
- honor-fmbp-diag also lists the packaged dracut config and the selected DSDT
- Built automatically by COPR from the git tag (.copr/Makefile)

* Mon Nov 23 2026 René Fritz <13253123+colorcube@users.noreply.github.com> - 1.0.0-1
- Initial package
