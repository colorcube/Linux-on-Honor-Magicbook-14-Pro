<!-- SPDX-License-Identifier: CC-BY-4.0 -->
# Keyboard backlight: `honor-fmbp-kbdlight`

The in-tree `huawei-wmi` driver doesn't expose the keyboard backlight, and the
firmware's WMI keyboard-light methods do nothing on this model. This small DMI-gated
module drives the EC field `KBBL` (offset `0x41`) directly:

- `0x04` = off, `0x02` = low, `0x03` = high (reactive: turns off after inactivity)
- `0x01` = latch the current level (steady, no timeout)

It registers the standard LED `huawei::kbd_backlight`. UPower, GNOME and KDE pick it up
automatically: in KDE it appears as a slider in the battery & brightness applet. Fn+Space
cycles through the levels. The EC does that itself; since 1.0.6 the driver polls `KBBL`
every 300 ms and reports such changes via `brightness_hw_changed`, so the desktop shows
an OSD and the slider follows (#38). The interval is the module parameter `poll_ms`, set
at load time (`options honor-fmbp-kbdlight poll_ms=0` in `/etc/modprobe.d/` turns
polling off).

| Fn+Space | WMI event | EC `KBBL` |
|---|---|---|
| off | `0x2b1` | `0x04` |
| 50 % | `0x2b2` | `0x02` |
| 100 % | `0x2b3` | `0x03` |

In the default **reactive** mode the EC turns the backlight off after some inactivity
and back on with the next key press. That doesn't change `KBBL`, so the desktop keeps
showing the configured level, and Fn+Space continues from there (as on Windows). If you
don't want the timeout, switch to **steady** mode:

```sh
echo steady | sudo tee /sys/class/leds/huawei::kbd_backlight/mode
```

The `mode` attribute switches between reactive and steady. To install the module by hand:

```sh
sudo cp -r . /usr/src/honor-fmbp-kbdlight-1.1
sudo dkms install honor-fmbp-kbdlight/1.1
sudo install -m644 honor-fmbp-kbdlight.conf /etc/modules-load.d/   # optional: udev also autoloads it by DMI (since 1.1.0)
```

UPower (and with it the desktop's slider and OSD) only looks for the LED when it starts.
After loading the module by hand, restart it, and on KDE powerdevil too (a reboot does
both): `sudo systemctl restart upower`, `systemctl --user restart plasma-powerdevil`.

Tested: Fedora 44, kernel 7.3 (0/50/100 % via Fn+Space and the KDE slider).

## Evernight Vista

From [Evernight Vista](https://copr.fedorainfracloud.org/coprs/evernightvista/evernight-vista) 45.0 on (release planned for
2027-01-01), its kernel includes this driver, so you don't need to install it there.

Credit: **drphilth** (reverse engineering, driver), from
[honor-magicbook-pro-14-ubuntu](https://github.com/drphilth/honor-magicbook-pro-14-ubuntu).
