# SPDX-License-Identifier: GPL-2.0-or-later
# SPDX-FileCopyrightText: 2026 René Fritz and the Linux-on-Honor-Magicbook-14-Pro contributors
#
# Installs the files the distribution packages ship, in the /usr layout. Used by the
# Fedora spec, the Arch PKGBUILD and debian/rules, so a new file is added here once (and
# to the Fedora %files and the Debian *.install lists, which assign it to a package):
#
#   make install DESTDIR=/tmp/root           # everything below
#   make install-udev DESTDIR=... UDEVDIR=... # one part: dsdt udev battery tools dkms
#
# Override the directories on the command line (not via the environment, so a
# builder's PREFIX etc. can't change the package layout).
#
# Distribution-specific files (dracut/mkinitcpio/initramfs-tools config, presets, the Fedora DKMS
# helper, docs) stay in the packaging. install.sh installs into /etc for a local
# setup without packages and doesn't use this.

DESTDIR    ?=
PREFIX      = /usr
BINDIR      = $(PREFIX)/bin
SBINDIR     = $(PREFIX)/sbin
DATADIR     = $(PREFIX)/share/honor-fmbp
UDEVDIR     = $(PREFIX)/lib/udev
UNITDIR     = $(PREFIX)/lib/systemd/system
MODLOADDIR  = $(PREFIX)/lib/modules-load.d
SRCDIR      = $(PREFIX)/src
SYSCONFDIR  = /etc
INSTALL     = install

DKMS_DIRS := honor-fmbp-hwmon honor-fmbp-kbdlight huawei-wmi-dkms

.PHONY: all install check-dsdt install-dsdt install-udev install-battery install-tools install-dkms

# nothing to build; a bare `make` (e.g. a packaging tool's build step) must not install into /
all:

install: install-dsdt install-udev install-battery install-tools install-dkms

# The kernel only applies an override whose OEM revision exceeds the firmware's (2 up to
# BIOS 1.16): refuse to ship a table it would silently ignore.
check-dsdt:
	for a in dsdt/prebuilt/dsdt.global.aml dsdt/prebuilt/dsdt.chinese.aml; do \
		rev=$$(od -An -tu4 -j24 -N4 $$a | tr -d ' '); \
		[ "$${rev:-0}" -gt 2 ] || { echo "$$a: OEM revision '$$rev' is not > 2" >&2; exit 1; }; \
	done

install-dsdt: check-dsdt
	$(INSTALL) -Dm644 -t $(DESTDIR)$(DATADIR)/dsdt \
		dsdt/prebuilt/dsdt.global.aml dsdt/prebuilt/dsdt.chinese.aml dsdt/prebuilt/fix.global.patch
	$(INSTALL) -Dm755 dsdt/honor-fmbp-dsdt-select $(DESTDIR)$(SBINDIR)/honor-fmbp-dsdt-select

install-udev:
	$(INSTALL) -Dm644 -t $(DESTDIR)$(UDEVDIR)/hwdb.d \
		fixes/udev/61-honor-fmbp-keyboard.hwdb fixes/udev/61-honor-fmbp-touchpad.hwdb
	$(INSTALL) -Dm644 -t $(DESTDIR)$(UDEVDIR)/rules.d \
		fixes/udev/99-honor-fmbp-touchscreen.rules fixes/udev/99-honor-fmbp-touchscreen-toggle.rules

install-battery:
	$(INSTALL) -Dm644 fixes/battery/honor-fmbp-battery.service $(DESTDIR)$(UNITDIR)/honor-fmbp-battery.service
	$(INSTALL) -Dm644 fixes/battery/honor-fmbp-battery.default $(DESTDIR)$(SYSCONFDIR)/default/honor-fmbp-battery
	$(INSTALL) -Dm644 fixes/battery/99-honor-fmbp-battery.rules $(DESTDIR)$(UDEVDIR)/rules.d/99-honor-fmbp-battery.rules

install-tools:
	$(INSTALL) -Dm755 -t $(DESTDIR)$(BINDIR) tools/honor-fmbp-diag tools/honor-fmbp-touchscreen-toggle
	$(INSTALL) -Dm755 tools/honor-fmbp-battery-probe $(DESTDIR)$(SBINDIR)/honor-fmbp-battery-probe

# DKMS sources go to $(SRCDIR)/<PACKAGE_NAME>-<PACKAGE_VERSION> (from each dkms.conf)
install-dkms:
	set -e; for d in $(DKMS_DIRS); do \
		n=$$(sed -n 's/^PACKAGE_NAME="\(.*\)"$$/\1/p' fixes/$$d/dkms.conf); \
		v=$$(sed -n 's/^PACKAGE_VERSION="\(.*\)"$$/\1/p' fixes/$$d/dkms.conf); \
		case "$$n-$$v" in -*|*-|*[!a-zA-Z0-9_.+-]*) echo "bad PACKAGE_NAME/VERSION in fixes/$$d/dkms.conf" >&2; exit 1 ;; esac; \
		$(INSTALL) -Dm644 -t $(DESTDIR)$(SRCDIR)/$$n-$$v fixes/$$d/*.c fixes/$$d/Makefile fixes/$$d/dkms.conf; \
	done
	$(INSTALL) -Dm644 -t $(DESTDIR)$(MODLOADDIR) \
		fixes/honor-fmbp-hwmon/honor-fmbp-hwmon.conf fixes/honor-fmbp-kbdlight/honor-fmbp-kbdlight.conf
