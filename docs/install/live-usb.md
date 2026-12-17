<!-- SPDX-License-Identifier: CC-BY-4.0 -->
# Installing from a live USB

Since kernel **6.19** the stock firmware no longer crashes the kernel, and the internal
keyboard works. Current installers (Fedora ≥ 44, Ubuntu ≥ 26.04) therefore usually boot
without tricks. Without the DSDT override, though, the **touchpad doesn't work** (bring
a USB mouse), and on some kernels the NVMe isn't visible.

If the installer doesn't see the NVMe or you need the touchpad, load the corrected
table during installation:

- **Simplest (denis-bb):** don't "flash" the ISO. Unpack it with an archiver onto a
  FAT-formatted USB stick and copy `dsdt/prebuilt/dsdt.global.aml` to the stick's top
  directory **as `dsdt.aml`**, e.g.
  `cp dsdt/prebuilt/dsdt.global.aml <stick mount point>/dsdt.aml`. In the GRUB menu
  press `c`, then:
  ```
  acpi /dsdt.aml
  ```
  Press Esc and boot the installer entry.
- **Ventoy (kxygk):** put the ISO and `dsdt.aml` on a Ventoy stick. In the GRUB editor
  (`e`), add `acpi (hd0,msdos1)/dsdt.aml` as the first line. Find the device with `ls`
  or Tab completion.
- **Remastered ISO (Ubuntu):** drphilth's
  [`packaging/debian/iso/build-install-iso.sh`](../../packaging/debian/iso/) bakes the
  table into the installer and can install the packages into the new system before the
  first reboot ([ubuntu.md](ubuntu.md#3-fresh-install-from-a-remastered-iso)). kxygk described the manual `xorriso`
  route in #13.

After the installation, boot the new system the same way once (GRUB `acpi` line), then
run `install.sh`. From then on the table is loaded from the initramfs.

Global or Chinese table: the variant doesn't reliably follow the region the laptop was
sold in ([bios.md](../bios.md#global-vs-chinese-units)), so start with the global table.
In a running live session, download this repository and run `sudo tools/honor-fmbp-diag`:
it shows the variant ("BIOS SKU (from DSDT)"). If the global table doesn't work, copy
`dsdt.chinese.aml` as `dsdt.aml` instead, and report the result (#15).

Credit: **kxygk**, **ishtarov**, **denis-bb**, **drphilth**, **EvernightFedora**
(Evernight Vista ISOs with the DSDT built in).
