// SPDX-License-Identifier: GPL-2.0-only
/*
 *  Huawei WMI laptop extras driver
 *
 *  Copyright (C) 2018	      Ayman Bagabas <ayman.bagabas@gmail.com>
 */

#include <linux/acpi.h>
#include <linux/cleanup.h>
#include <linux/debugfs.h>
#include <linux/delay.h>
#include <linux/dmi.h>
#include <linux/input.h>
#include <linux/input/sparse-keymap.h>
#include <linux/leds.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/notifier.h>
#include <linux/platform_device.h>
#include <linux/platform_profile.h>
#include <linux/pm.h>
#include <linux/power_supply.h>
#include <linux/sysfs.h>
#include <linux/wmi.h>
#include <acpi/battery.h>

/*
 * Huawei WMI GUIDs
 */
#define HWMI_METHOD_GUID "ABBC0F5B-8EA1-11D1-A000-C90629100000"
#define HWMI_EVENT_GUID "ABBC0F5C-8EA1-11D1-A000-C90629100000"

/* Legacy GUIDs */
#define WMI0_EXPENSIVE_GUID "39142400-C6A3-40FA-BADB-8A2652834100"
#define WMI0_EVENT_GUID "59142400-C6A3-40FA-BADB-8A2652834100"

/* HWMI commands */

enum {
	BATTERY_THRESH_GET		= 0x00001103, /* \GBTT */
	BATTERY_THRESH_SET		= 0x00001003, /* \SBTT */
	FN_LOCK_GET			= 0x00000604, /* \GFRS */
	FN_LOCK_SET			= 0x00000704, /* \SFRS */
	MICMUTE_LED_SET			= 0x00000b04, /* \SMLS */
	KBD_BACKLIGHT_GET		= 0x00000602, /* \GLIV */
	KBD_BACKLIGHT_SET		= 0x00000702, /* \SLIV */
	POWER_MODE_GET			= 0x00000e04, /* \GTUB */
	POWER_MODE_SET			= 0x00000f04, /* \STUB */
};

/* The EC stores the keyboard backlight level doubled: off/low/high = 0/2/4. */
#define KBD_BACKLIGHT_MAX		2
#define KBD_BACKLIGHT_STEP		2
/* The \GLIV payload excludes the status byte. \SLIV takes the full argument. */
#define KBD_BACKLIGHT_GET_LEVEL_OFFSET	1
#define KBD_BACKLIGHT_SET_LEVEL_OFFSET	2

union hwmi_arg {
	u64 cmd;
	u8 args[8];
};

struct quirk_entry {
	bool battery_reset;
	bool ec_micmute;
	bool report_brightness;
	bool kbd_backlight;
};

static struct quirk_entry *quirks;

struct huawei_wmi_debug {
	struct dentry *root;
	u64 arg;
};

enum hwmi_profile_state {
	HWMI_PROFILE_SYNCED,		/* Suppress duplicate events. */
	HWMI_PROFILE_STALE,		/* Read the firmware before using the cache. */
	HWMI_PROFILE_NOTIFY_PENDING,	/* Valid cache, but other listeners need an update. */
};

struct huawei_wmi {
	struct wmi_device *wdev;
	bool battery_available;
	bool fn_lock_available;

	struct huawei_wmi_debug debug;
	struct led_classdev cdev;
	struct led_classdev kbd_cdev;
	struct device *dev;

	struct mutex wmi_lock;
	struct device *profile_dev;
	enum platform_profile_option cached_profile;
	enum hwmi_profile_state profile_state;
};

/* The existing platform device owns the system-wide userspace paths. */
static struct platform_device *huawei_pdev;

static BLOCKING_NOTIFIER_HEAD(huawei_wmi_keycode_chain);

/* Pins the method driver's profile state while a hotkey is being handled. */
static DEFINE_MUTEX(huawei_profile_event_lock);
static struct huawei_wmi *huawei_profile_owner;

static const struct key_entry huawei_wmi_keymap[] = {
	{ KE_KEY,    0x281, { KEY_BRIGHTNESSDOWN } },
	{ KE_KEY,    0x282, { KEY_BRIGHTNESSUP } },
	{ KE_KEY,    0x284, { KEY_MUTE } },
	{ KE_KEY,    0x285, { KEY_VOLUMEDOWN } },
	{ KE_KEY,    0x286, { KEY_VOLUMEUP } },
	{ KE_KEY,    0x287, { KEY_MICMUTE } },
	// HONOR FMB-P touchpad toggle (F3)
	{ KE_KEY,    0x283, { KEY_TOUCHPAD_ON } },
	{ KE_KEY,    0x2a3, { KEY_TOUCHPAD_OFF } },
	// HONOR FMB-P camera access toggle (F8)
	{ KE_KEY,    0x288, { KEY_CAMERA_ACCESS_TOGGLE } },
	{ KE_KEY,    0x289, { KEY_WLAN } },
	// Huawei |M| key
	{ KE_KEY,    0x28a, { KEY_CONFIG } },
	// HONOR YOYO key
	{ KE_KEY,    0x28b, { KEY_NOTIFICATION_CENTER } },
	// HONOR print screen
	{ KE_KEY,    0x28e, { KEY_PRINT } },
	// Keyboard backlit
	{ KE_IGNORE, 0x293, { KEY_KBDILLUMTOGGLE } },
	{ KE_IGNORE, 0x294, { KEY_KBDILLUMUP } },
	{ KE_IGNORE, 0x295, { KEY_KBDILLUMUP } },
	// Keyboard backlight level changes (Fn+Space): the EC cycles the level
	// itself and only reports it, so these must not become key presses
	// (the desktop would step the backlight a second time)
	{ KE_IGNORE, 0x2b1, { KEY_KBDILLUMDOWN } },
	{ KE_IGNORE, 0x2b2, { KEY_KBDILLUMDOWN } },
	{ KE_IGNORE, 0x2b3, { KEY_KBDILLUMUP } },
	{ KE_IGNORE, 0x2b4, { KEY_KBDILLUMTOGGLE } },
	// Power/performance mode switch (Fn+P)
	{ KE_KEY,    0x2a0, { KEY_PROG1 } },
	{ KE_KEY,    0x2a1, { KEY_PROG1 } },
	{ KE_KEY,    0x2a6, { KEY_PROG1 } },
	// Refresh rate toggle (Fn+R)
	{ KE_KEY,    0x2a7, { KEY_REFRESH_RATE_TOGGLE } },
	// Camera module slot
	{ KE_KEY,    0x2e0, { KEY_CAMERA_ACCESS_ENABLE } },
	{ KE_KEY,    0x2e1, { KEY_CAMERA_ACCESS_DISABLE } },
	// HONOR FMB-P EC notifications (kbd backlight auto on/off), ignore
	{ KE_IGNORE, 0x2e5, { KEY_RESERVED } },
	{ KE_IGNORE, 0x2e6, { KEY_RESERVED } },
	// HONOR FMB-P EC notifications seen once per boot on Fedora 45, ignore
	{ KE_IGNORE, 0x2e7, { KEY_RESERVED } },
	{ KE_IGNORE, 0x2e8, { KEY_RESERVED } },
	// Ignore Ambient Light Sensoring
	{ KE_KEY,    0x2c1, { KEY_RESERVED } },
	{ KE_END,	 0 }
};

static int battery_reset = -1;
static int report_brightness = -1;

module_param(battery_reset, bint, 0444);
MODULE_PARM_DESC(battery_reset,
		"Reset battery charge values to (0-0) before disabling it using (0-100)");
module_param(report_brightness, bint, 0444);
MODULE_PARM_DESC(report_brightness,
		"Report brightness keys.");

/* Quirks */

static int __init dmi_matched(const struct dmi_system_id *dmi)
{
	quirks = dmi->driver_data;
	return 1;
}

static struct quirk_entry quirk_unknown = {
};

static struct quirk_entry quirk_battery_reset = {
	.battery_reset = true,
};

static struct quirk_entry quirk_matebook_x = {
	.ec_micmute = true,
	.report_brightness = true,
};

static struct quirk_entry quirk_kbd_backlight = {
	.kbd_backlight = true,
};

static const struct dmi_system_id huawei_quirks[] = {
	{
		.callback = dmi_matched,
		.ident = "Huawei MACH-WX9",
		.matches = {
			DMI_MATCH(DMI_SYS_VENDOR, "HUAWEI"),
			DMI_MATCH(DMI_PRODUCT_NAME, "MACH-WX9"),
		},
		.driver_data = &quirk_battery_reset
	},
	{
		.callback = dmi_matched,
		.ident = "Huawei MateBook X",
		.matches = {
			DMI_MATCH(DMI_SYS_VENDOR, "HUAWEI"),
			DMI_MATCH(DMI_PRODUCT_NAME, "HUAWEI MateBook X")
		},
		.driver_data = &quirk_matebook_x
	},
	{
		.callback = dmi_matched,
		.ident = "Huawei MACHC-WAX9",
		.matches = {
			DMI_MATCH(DMI_SYS_VENDOR, "HUAWEI"),
			DMI_MATCH(DMI_PRODUCT_NAME, "MACHC-WAX9"),
		},
		.driver_data = &quirk_kbd_backlight
	},
	{  }
};

/* Utils */

/* Both HWMI reply formats start with four reserved bytes and a status. */
struct hwmi_reply {
	u8 reserved[4];
	u8 status;
	u8 data[];
};

/* The HWMI result buffer includes its one-byte status. */
#define HWMI_RESULT_SIZE	0x100
#define HWMI_MAX_DATA_SIZE	(HWMI_RESULT_SIZE - sizeof_field(struct hwmi_reply, status))

/* Return the number of command data bytes copied, or a negative errno. */
static int huawei_wmi_cmd(struct huawei_wmi *huawei, u64 arg, u8 *buf, size_t buflen)
{
	struct wmi_buffer in = { .length = sizeof(arg), .data = &arg };
	int i;

	lockdep_assert_held(&huawei->wmi_lock);
	for (i = 0; i < 2; i++) {
		struct wmi_buffer out;
		size_t len;
		int err;

		err = wmidev_invoke_method(huawei->wdev, 0, 1, &in, &out,
					   sizeof(struct hwmi_reply));
		if (err)
			return err;

		struct hwmi_reply *reply __free(kfree) = out.data;

		/* Some machines require a second call after a nonzero status. */
		if (reply->status)
			continue;

		len = min(buflen, out.length - sizeof(*reply));
		if (len)
			memcpy(buf, reply->data, len);

		return len;
	}

	return -ENODEV;
}

/* Native firmware profiles: no RAPL writes and no periodic enforcement. */

enum {
	HWMI_MODE_SMART		= 0,
	HWMI_MODE_PERFORMANCE	= 1,
	HWMI_MODE_HUNTER	= 3,
};

static int huawei_wmi_read_profile(struct huawei_wmi *huawei, enum platform_profile_option *profile)
{
	u8 state;
	int len;

	len = huawei_wmi_cmd(huawei, POWER_MODE_GET, &state, sizeof(state));
	if (len < 0)
		return len;
	if (!len)
		return -ENODATA;

	switch (state) {
	case HWMI_MODE_SMART:
		*profile = PLATFORM_PROFILE_BALANCED;
		return 0;
	case HWMI_MODE_PERFORMANCE:
	case HWMI_MODE_HUNTER:
		/* DRA-XX can report HUNTER. Never request it through STUB. */
		*profile = PLATFORM_PROFILE_PERFORMANCE;
		return 0;
	default:
		return -ENODATA;
	}
}

static int huawei_wmi_profile_get(struct device *dev, enum platform_profile_option *profile)
{
	struct huawei_wmi *huawei = dev_get_drvdata(dev);
	int err;

	guard(mutex)(&huawei->wmi_lock);
	if (huawei->profile_state == HWMI_PROFILE_STALE) {
		err = huawei_wmi_read_profile(huawei, &huawei->cached_profile);
		if (err)
			return err;
		huawei->profile_state = HWMI_PROFILE_NOTIFY_PENDING;
	}

	*profile = huawei->cached_profile;
	return 0;
}

static int huawei_wmi_profile_set(struct device *dev,
				  enum platform_profile_option profile)
{
	struct huawei_wmi *huawei = dev_get_drvdata(dev);
	union hwmi_arg arg = { .cmd = POWER_MODE_SET };
	int err = 0;

	switch (profile) {
	case PLATFORM_PROFILE_BALANCED:
		arg.args[2] = HWMI_MODE_SMART;
		break;
	case PLATFORM_PROFILE_PERFORMANCE:
		arg.args[2] = HWMI_MODE_PERFORMANCE;
		break;
	default:
		return -EOPNOTSUPP;
	}

	scoped_guard(mutex, &huawei->wmi_lock) {
		/*
		 * CREF-XX rejects even redundant writes on battery. Check
		 * apparent duplicates and any request made with a stale cache.
		 */
		if (huawei->profile_state == HWMI_PROFILE_STALE ||
		    profile == huawei->cached_profile) {
			err = huawei_wmi_read_profile(huawei, &huawei->cached_profile);
			if (err)
				return err;
			/* Keep the new sample even if STUB fails. */
			huawei->profile_state = HWMI_PROFILE_NOTIFY_PENDING;
		}

		if (profile != huawei->cached_profile)
			err = huawei_wmi_cmd(huawei, arg.cmd, NULL, 0);

		/* The core notifies on success, including a no-op. */
		if (!err) {
			huawei->cached_profile = profile;
			huawei->profile_state = HWMI_PROFILE_SYNCED;
		}
	}

	if (err == -ENODEV && power_supply_is_system_supplied() == 0)
		return -EBUSY;

	return err;
}

static bool huawei_wmi_has_profile_method(char *path)
{
	acpi_object_type type;
	acpi_handle handle;

	return ACPI_SUCCESS(acpi_get_handle(NULL, path, &handle)) &&
	       ACPI_SUCCESS(acpi_get_type(handle, &type)) &&
	       type == ACPI_TYPE_METHOD;
}

static int huawei_wmi_profile_probe(void *drvdata, unsigned long *choices)
{
	struct huawei_wmi *huawei = drvdata;

	set_bit(PLATFORM_PROFILE_BALANCED, choices);
	set_bit(PLATFORM_PROFILE_PERFORMANCE, choices);

	guard(mutex)(&huawei->wmi_lock);
	return huawei_wmi_read_profile(huawei, &huawei->cached_profile);
}

static const struct platform_profile_ops huawei_profile_ops = {
	.probe = huawei_wmi_profile_probe,
	.profile_get = huawei_wmi_profile_get,
	.profile_set = huawei_wmi_profile_set,
};

/*
 * Only suppress a repeated mode when listeners have already been notified.
 * A sysfs read or a failed write may have refreshed the cache privately.
 * Return false if no profile has been sampled yet. Otherwise the event
 * is handled, even if the read fails or the mode stays the same.
 */
static bool huawei_wmi_profile_sync(struct huawei_wmi *huawei)
{
	enum platform_profile_option profile;
	struct device *dev;
	int err;

	scoped_guard(mutex, &huawei->wmi_lock) {
		if (huawei->cached_profile == PLATFORM_PROFILE_LAST)
			return false;
		err = huawei_wmi_read_profile(huawei, &profile);
		if (err) {
			dev_warn_ratelimited(huawei->dev,
					     "Cannot read firmware profile: %d\n", err);
			if (huawei->profile_state == HWMI_PROFILE_STALE)
				return true;
			huawei->profile_state = HWMI_PROFILE_STALE;
		} else {
			if (huawei->profile_state == HWMI_PROFILE_SYNCED &&
			    profile == huawei->cached_profile)
				return true;
			huawei->cached_profile = profile;
			huawei->profile_state = HWMI_PROFILE_SYNCED;
		}
		dev = huawei->profile_dev;
	}
	if (dev)
		platform_profile_notify(dev);
	return true;
}

static void huawei_wmi_profile_setup(struct huawei_wmi *huawei)
{
	struct device *dev;

	if (!huawei_wmi_has_profile_method("\\GTUB") ||
	    !huawei_wmi_has_profile_method("\\STUB"))
		return;

	dev = platform_profile_register(huawei->dev, "huawei-wmi", huawei,
					&huawei_profile_ops);
	if (IS_ERR(dev)) {
		scoped_guard(mutex, &huawei->wmi_lock)
			huawei->cached_profile = PLATFORM_PROFILE_LAST;
		dev_warn(huawei->dev, "Native platform profiles unavailable: %pe\n", dev);
		return;
	}
	scoped_guard(mutex, &huawei->wmi_lock)
		huawei->profile_dev = dev;
	/* Publish changes captured between the initial sample and registration. */
	platform_profile_notify(dev);
}

/* Call after detaching the method device from the hotkey handler. */
static void huawei_wmi_profile_exit(struct huawei_wmi *huawei)
{
	if (!huawei->profile_dev)
		return;
	platform_profile_remove(huawei->profile_dev);
	huawei->profile_dev = NULL;
	huawei->cached_profile = PLATFORM_PROFILE_LAST;
}

/* LEDs */

static int huawei_wmi_micmute_led_set(struct led_classdev *led_cdev,
		enum led_brightness brightness)
{
	struct huawei_wmi *huawei = container_of(led_cdev, struct huawei_wmi, cdev);

	/* This is a workaround until the "legacy" interface is implemented. */
	if (quirks && quirks->ec_micmute) {
		char *acpi_method;
		acpi_handle handle;
		acpi_status status;
		union acpi_object args[3];
		struct acpi_object_list arg_list = {
			.pointer = args,
			.count = ARRAY_SIZE(args),
		};

		handle = ec_get_handle();
		if (!handle)
			return -ENODEV;

		args[0].type = args[1].type = args[2].type = ACPI_TYPE_INTEGER;
		args[1].integer.value = 0x04;

		if (acpi_has_method(handle, "SPIN")) {
			acpi_method = "SPIN";
			args[0].integer.value = 0;
			args[2].integer.value = brightness ? 1 : 0;
		} else if (acpi_has_method(handle, "WPIN")) {
			acpi_method = "WPIN";
			args[0].integer.value = 1;
			args[2].integer.value = brightness ? 0 : 1;
		} else {
			return -ENODEV;
		}

		status = acpi_evaluate_object(handle, acpi_method, &arg_list, NULL);
		if (ACPI_FAILURE(status))
			return -ENODEV;

		return 0;
	} else {
		union hwmi_arg arg;

		arg.cmd = MICMUTE_LED_SET;
		arg.args[2] = brightness;

		guard(mutex)(&huawei->wmi_lock);
		return huawei_wmi_cmd(huawei, arg.cmd, NULL, 0);
	}
}

static void huawei_wmi_led_unregister(void *data)
{
	led_classdev_unregister(data);
}

static void huawei_wmi_leds_setup(struct device *dev)
{
	struct huawei_wmi *huawei = dev_get_drvdata(dev);

	huawei->cdev.name = "platform::micmute";
	huawei->cdev.max_brightness = 1;
	huawei->cdev.brightness_set_blocking = &huawei_wmi_micmute_led_set;
	huawei->cdev.default_trigger = "audio-micmute";
	huawei->cdev.flags = LED_CORE_SUSPENDRESUME;

	if (!led_classdev_register(dev, &huawei->cdev))
		devm_add_action_or_reset(&huawei->wdev->dev, huawei_wmi_led_unregister,
					 &huawei->cdev);
}

/* Keyboard backlight */

static enum led_brightness huawei_wmi_kbd_backlight_get(struct led_classdev *led_cdev)
{
	struct huawei_wmi *huawei = container_of(led_cdev, struct huawei_wmi, kbd_cdev);
	u8 data[KBD_BACKLIGHT_GET_LEVEL_OFFSET + 1];
	int len;

	scoped_guard(mutex, &huawei->wmi_lock)
		len = huawei_wmi_cmd(huawei, KBD_BACKLIGHT_GET, data, sizeof(data));
	if (len <= KBD_BACKLIGHT_GET_LEVEL_OFFSET)
		return LED_OFF;

	return data[KBD_BACKLIGHT_GET_LEVEL_OFFSET] / KBD_BACKLIGHT_STEP;
}

static int huawei_wmi_kbd_backlight_set(struct led_classdev *led_cdev,
					enum led_brightness brightness)
{
	struct huawei_wmi *huawei = container_of(led_cdev, struct huawei_wmi, kbd_cdev);
	union hwmi_arg arg = { .cmd = KBD_BACKLIGHT_SET };

	arg.args[KBD_BACKLIGHT_SET_LEVEL_OFFSET] = brightness * KBD_BACKLIGHT_STEP;

	guard(mutex)(&huawei->wmi_lock);
	return huawei_wmi_cmd(huawei, arg.cmd, NULL, 0);
}

static void huawei_wmi_kbd_backlight_setup(struct device *dev)
{
	struct huawei_wmi *huawei = dev_get_drvdata(dev);

	if (!quirks || !quirks->kbd_backlight)
		return;

	scoped_guard(mutex, &huawei->wmi_lock) {
		if (huawei_wmi_cmd(huawei, KBD_BACKLIGHT_GET, NULL, 0))
			return;
	}

	huawei->kbd_cdev.name = "platform::kbd_backlight";
	huawei->kbd_cdev.max_brightness = KBD_BACKLIGHT_MAX;
	huawei->kbd_cdev.brightness_get = &huawei_wmi_kbd_backlight_get;
	huawei->kbd_cdev.brightness_set_blocking = &huawei_wmi_kbd_backlight_set;

	if (!led_classdev_register(dev, &huawei->kbd_cdev))
		devm_add_action_or_reset(&huawei->wdev->dev, huawei_wmi_led_unregister,
					 &huawei->kbd_cdev);
}

/* Battery protection */

#define HWMI_BATTERY_THRESHOLD_PAIR_SIZE	2

static int huawei_wmi_battery_get(struct huawei_wmi *huawei, int *start, int *end)
{
	u8 data[HWMI_MAX_DATA_SIZE];
	int len, s, e;

	guard(mutex)(&huawei->wmi_lock);

	len = huawei_wmi_cmd(huawei, BATTERY_THRESH_GET, data, sizeof(data));
	if (len < 0)
		return len;
	if (len < HWMI_BATTERY_THRESHOLD_PAIR_SIZE)
		return -ENODATA;

	/* The threshold pair can be followed by zero padding. */
	while (len > HWMI_BATTERY_THRESHOLD_PAIR_SIZE && !data[len - 1])
		len--;
	s = data[len - HWMI_BATTERY_THRESHOLD_PAIR_SIZE];
	e = data[len - 1];

	if (start)
		*start = s;
	if (end)
		*end = e;

	return 0;
}

static int huawei_wmi_battery_set(struct huawei_wmi *huawei, int start, int end)
{
	union hwmi_arg arg;
	int err;

	if (start < 0 || end < 0 || start > 100 || end > 100)
		return -EINVAL;

	arg.cmd = BATTERY_THRESH_SET;
	arg.args[2] = start;
	arg.args[3] = end;

	/* This is an edge case were some models turn battery protection
	 * off without changing their thresholds values. We clear the
	 * values before turning off protection. Sometimes we need a sleep delay to
	 * make sure these values make their way to EC memory.
	 */
	if (quirks && quirks->battery_reset && start == 0 && end == 100) {
		err = huawei_wmi_battery_set(huawei, 0, 0);
		if (err)
			return err;

		msleep(1000);
	}

	guard(mutex)(&huawei->wmi_lock);
	return huawei_wmi_cmd(huawei, arg.cmd, NULL, 0);
}

/*
 * The per-battery files belong to the ACPI battery. They access the platform
 * controller only while its battery hook is registered.
 */
static ssize_t charge_control_start_threshold_show(struct device *dev,
		struct device_attribute *attr,
		char *buf)
{
	struct huawei_wmi *huawei = platform_get_drvdata(huawei_pdev);
	int err, start;

	err = huawei_wmi_battery_get(huawei, &start, NULL);
	if (err)
		return err;

	return sysfs_emit(buf, "%d\n", start);
}

static ssize_t charge_control_end_threshold_show(struct device *dev,
		struct device_attribute *attr,
		char *buf)
{
	struct huawei_wmi *huawei = platform_get_drvdata(huawei_pdev);
	int err, end;

	err = huawei_wmi_battery_get(huawei, NULL, &end);
	if (err)
		return err;

	return sysfs_emit(buf, "%d\n", end);
}

static ssize_t charge_control_thresholds_show(struct device *dev,
		struct device_attribute *attr,
		char *buf)
{
	struct huawei_wmi *huawei = dev_get_drvdata(dev);
	int err, start, end;

	err = huawei_wmi_battery_get(huawei, &start, &end);
	if (err)
		return err;

	return sysfs_emit(buf, "%d %d\n", start, end);
}

static ssize_t charge_control_start_threshold_store(struct device *dev,
		struct device_attribute *attr,
		const char *buf, size_t size)
{
	struct huawei_wmi *huawei = platform_get_drvdata(huawei_pdev);
	int err, start, end;

	err = huawei_wmi_battery_get(huawei, NULL, &end);
	if (err)
		return err;

	if (sscanf(buf, "%d", &start) != 1)
		return -EINVAL;

	err = huawei_wmi_battery_set(huawei, start, end);
	if (err)
		return err;

	return size;
}

static ssize_t charge_control_end_threshold_store(struct device *dev,
		struct device_attribute *attr,
		const char *buf, size_t size)
{
	struct huawei_wmi *huawei = platform_get_drvdata(huawei_pdev);
	int err, start, end;

	err = huawei_wmi_battery_get(huawei, &start, NULL);
	if (err)
		return err;

	if (sscanf(buf, "%d", &end) != 1)
		return -EINVAL;

	err = huawei_wmi_battery_set(huawei, start, end);
	if (err)
		return err;

	return size;
}

static ssize_t charge_control_thresholds_store(struct device *dev,
		struct device_attribute *attr,
		const char *buf, size_t size)
{
	struct huawei_wmi *huawei = dev_get_drvdata(dev);
	int err, start, end;

	if (sscanf(buf, "%d %d", &start, &end) != 2)
		return -EINVAL;

	err = huawei_wmi_battery_set(huawei, start, end);
	if (err)
		return err;

	return size;
}

static DEVICE_ATTR_RW(charge_control_start_threshold);
static DEVICE_ATTR_RW(charge_control_end_threshold);
static DEVICE_ATTR_RW(charge_control_thresholds);

static int huawei_wmi_battery_add(struct power_supply *battery, struct acpi_battery_hook *hook)
{
	int err = 0;

	err = device_create_file(&battery->dev, &dev_attr_charge_control_start_threshold);
	if (err)
		return err;

	err = device_create_file(&battery->dev, &dev_attr_charge_control_end_threshold);
	if (err)
		device_remove_file(&battery->dev, &dev_attr_charge_control_start_threshold);

	return err;
}

static int huawei_wmi_battery_remove(struct power_supply *battery, struct acpi_battery_hook *hook)
{
	device_remove_file(&battery->dev, &dev_attr_charge_control_start_threshold);
	device_remove_file(&battery->dev, &dev_attr_charge_control_end_threshold);

	return 0;
}

static struct acpi_battery_hook huawei_wmi_battery_hook = {
	.add_battery = huawei_wmi_battery_add,
	.remove_battery = huawei_wmi_battery_remove,
	.name = "Huawei Battery Extension"
};

static void huawei_wmi_battery_setup(struct device *dev)
{
	struct huawei_wmi *huawei = dev_get_drvdata(dev);

	huawei->battery_available = true;
	if (huawei_wmi_battery_get(huawei, NULL, NULL)) {
		huawei->battery_available = false;
		return;
	}

	battery_hook_register(&huawei_wmi_battery_hook);
	device_create_file(dev, &dev_attr_charge_control_thresholds);
}

static void huawei_wmi_battery_exit(struct device *dev)
{
	struct huawei_wmi *huawei = dev_get_drvdata(dev);

	if (huawei->battery_available) {
		battery_hook_unregister(&huawei_wmi_battery_hook);
		device_remove_file(dev, &dev_attr_charge_control_thresholds);
	}
}

/* Fn lock */

/* GFRS byte[1] / SFRS byte[2] (FRSR) fn-lock state values */
#define FN_LOCK_UNDEFINED	0
#define FN_LOCK_OFF		1
#define FN_LOCK_ON		2
#define FN_LOCK_ACPI_STAT_OK	0

/*
 * Newer Huawei models (e.g. HUAWEI FLMH-XX / MateBook 14 2024) use direct
 * ACPI methods \GFRS / \SFRS (Get/Set Fn key Reversal Status) to control
 * Fn-lock via EC registers 0x6B (read) and 0x6C (write).
 *
 * GFRS response buffer layout:
 *   byte[0] = STAT (FN_LOCK_ACPI_STAT_OK = success)
 *   byte[1] = FN_LOCK_OFF (fn-lock off) or FN_LOCK_ON (fn-lock on)
 *
 * SFRS argument layout (CreateByteField(Arg0, 0x02, FRSR)):
 *   Value is read from byte[2] of the integer argument, so it must be
 *   passed as (value << 16):
 *   (FN_LOCK_OFF << 16) = fn-lock off (writes 0x55 to EC 0x6C)
 *   (FN_LOCK_ON  << 16) = fn-lock on  (writes 0x5A to EC 0x6C)
 */

static int huawei_acpi_fn_lock_get(int *on)
{
	union acpi_object acpi_arg;
	struct acpi_object_list arg_list = { .count = 1, .pointer = &acpi_arg };
	struct acpi_buffer output = { ACPI_ALLOCATE_BUFFER, NULL };
	acpi_status status;

	acpi_arg.type = ACPI_TYPE_INTEGER;
	acpi_arg.integer.value = 0;

	status = acpi_evaluate_object(NULL, "\\GFRS", &arg_list, &output);
	if (ACPI_FAILURE(status))
		return -EIO;

	union acpi_object *obj __free(kfree) = output.pointer;
	if (!obj || obj->type != ACPI_TYPE_BUFFER || obj->buffer.length < 2)
		return -ENODATA;

	/* byte[0] = STAT, byte[1] = fn-lock state */
	if (obj->buffer.pointer[0] != FN_LOCK_ACPI_STAT_OK)
		return -EIO;

	switch (obj->buffer.pointer[1]) {
	case FN_LOCK_OFF:
		if (on)
			*on = 0;
		break;
	case FN_LOCK_ON:
		if (on)
			*on = 1;
		break;
	default:
		return -ENODATA;
	}

	return 0;
}

static int huawei_acpi_fn_lock_set(int on)
{
	union acpi_object acpi_arg;
	struct acpi_object_list arg_list = { .count = 1, .pointer = &acpi_arg };
	struct acpi_buffer output = { ACPI_ALLOCATE_BUFFER, NULL };
	acpi_status status;

	/*
	 * SFRS reads byte[2] of its argument via CreateByteField(Arg0, 0x02).
	 * on=0 → FRSR=FN_LOCK_OFF → EC gets 0x55 (fn-lock off)
	 * on=1 → FRSR=FN_LOCK_ON  → EC gets 0x5A (fn-lock on)
	 */
	acpi_arg.type = ACPI_TYPE_INTEGER;
	acpi_arg.integer.value = (on ? FN_LOCK_ON : FN_LOCK_OFF) << 16;

	status = acpi_evaluate_object(NULL, "\\SFRS", &arg_list, &output);
	if (ACPI_FAILURE(status))
		return -EIO;

	union acpi_object *obj __free(kfree) = output.pointer;
	if (!obj || obj->type != ACPI_TYPE_BUFFER || obj->buffer.length < 1)
		return -ENODATA;

	if (obj->buffer.pointer[0] != FN_LOCK_ACPI_STAT_OK)
		return -EIO;

	return 0;
}

static int huawei_wmi_fn_lock_get(struct huawei_wmi *huawei, int *on)
{
	u8 data[HWMI_MAX_DATA_SIZE];
	int len;

	if (acpi_has_method(NULL, "\\GFRS"))
		return huawei_acpi_fn_lock_get(on);

	scoped_guard(mutex, &huawei->wmi_lock)
		len = huawei_wmi_cmd(huawei, FN_LOCK_GET, data, sizeof(data));
	if (len < 0)
		return len;
	if (!len)
		return -ENODATA;

	if (on) {
		const u8 *state = memchr_inv(data, 0, len);

		switch (state ? *state : FN_LOCK_UNDEFINED) {
		case FN_LOCK_UNDEFINED:
			*on = -1;
			break;
		case FN_LOCK_OFF:
			*on = 0;
			break;
		case FN_LOCK_ON:
			*on = 1;
			break;
		default:
			/* Preserve the legacy sysfs value for unknown encodings. */
			*on = *state - 1;
			break;
		}
	}

	return 0;
}

static int huawei_wmi_fn_lock_set(struct huawei_wmi *huawei, int on)
{
	union hwmi_arg arg;

	/* Newer models: use direct ACPI \SFRS method */
	if (acpi_has_method(NULL, "\\SFRS"))
		return huawei_acpi_fn_lock_set(on);

	/* WMI fallback */
	arg.cmd = FN_LOCK_SET;
	arg.args[2] = on ? FN_LOCK_ON : FN_LOCK_OFF;

	guard(mutex)(&huawei->wmi_lock);
	return huawei_wmi_cmd(huawei, arg.cmd, NULL, 0);
}

static ssize_t fn_lock_state_show(struct device *dev,
		struct device_attribute *attr,
		char *buf)
{
	int err, on;

	err = huawei_wmi_fn_lock_get(dev_get_drvdata(dev), &on);
	if (err)
		return err;

	return sysfs_emit(buf, "%d\n", on);
}

static ssize_t fn_lock_state_store(struct device *dev,
		struct device_attribute *attr,
		const char *buf, size_t size)
{
	int on, err;

	if (kstrtoint(buf, 10, &on) ||
			on < 0 || on > 1)
		return -EINVAL;

	err = huawei_wmi_fn_lock_set(dev_get_drvdata(dev), on);
	if (err)
		return err;

	return size;
}

static DEVICE_ATTR_RW(fn_lock_state);

static void huawei_wmi_fn_lock_setup(struct device *dev)
{
	struct huawei_wmi *huawei = dev_get_drvdata(dev);

	huawei->fn_lock_available = true;
	if (huawei_wmi_fn_lock_get(huawei, NULL)) {
		huawei->fn_lock_available = false;
		return;
	}

	device_create_file(dev, &dev_attr_fn_lock_state);
}

static void huawei_wmi_fn_lock_exit(struct device *dev)
{
	struct huawei_wmi *huawei = dev_get_drvdata(dev);

	if (huawei->fn_lock_available)
		device_remove_file(dev, &dev_attr_fn_lock_state);
}

/* debugfs */

static int huawei_wmi_debugfs_call_show(struct seq_file *m, void *data)
{
	struct huawei_wmi *huawei = m->private;
	u64 arg = READ_ONCE(huawei->debug.arg);
	struct wmi_buffer in = { .length = sizeof(arg), .data = &arg };
	struct wmi_buffer out;
	int err;

	scoped_guard(mutex, &huawei->wmi_lock)
		err = wmidev_invoke_method(huawei->wdev, 0, 1, &in, &out, 0);
	if (err)
		return err;

	u8 *bytes __free(kfree) = out.data;

	seq_putc(m, '{');
	for (size_t i = 0; i < out.length; i++)
		seq_printf(m, "%s0x%02x", i ? "," : "", bytes[i]);
	seq_putc(m, '}');

	return 0;
}

DEFINE_SHOW_ATTRIBUTE(huawei_wmi_debugfs_call);

static void huawei_wmi_debugfs_setup(struct device *dev)
{
	struct huawei_wmi *huawei = dev_get_drvdata(dev);

	huawei->debug.root = debugfs_create_dir("huawei-wmi", NULL);

	debugfs_create_x64("arg", 0644, huawei->debug.root,
		&huawei->debug.arg);
	debugfs_create_file("call", 0400,
		huawei->debug.root, huawei, &huawei_wmi_debugfs_call_fops);
}

static void huawei_wmi_debugfs_exit(struct device *dev)
{
	struct huawei_wmi *huawei = dev_get_drvdata(dev);

	debugfs_remove(huawei->debug.root);
}

/* Input */

/* WMI0 reports 0x80 and provides the actual scancode in a sibling data block. */
struct huawei_wmi_keycode {
	struct wmi_device *event;
	u32 code;
};

struct huawei_wmi_keyblock {
	struct wmi_device *wdev;
	struct notifier_block notifier;
};

static int huawei_wmi_query_keycode(struct notifier_block *nb, unsigned long action, void *data)
{
	struct huawei_wmi_keyblock *block = container_of(nb, struct huawei_wmi_keyblock, notifier);
	struct huawei_wmi_keycode *key = data;
	struct wmi_buffer out;

	if (block->wdev->dev.parent != key->event->dev.parent)
		return NOTIFY_DONE;

	if (wmidev_query_block(block->wdev, 0, &out, sizeof(__le32)))
		return NOTIFY_BAD;

	u8 *buf __free(kfree) = out.data;

	key->code = le32_to_cpup((const __le32 *)buf);
	return NOTIFY_STOP;
}

static int huawei_wmi_keyblock_probe(struct wmi_device *wdev, const void *context)
{
	struct huawei_wmi_keyblock *block;

	block = devm_kzalloc(&wdev->dev, sizeof(*block), GFP_KERNEL);
	if (!block)
		return -ENOMEM;

	block->wdev = wdev;
	block->notifier.notifier_call = huawei_wmi_query_keycode;
	dev_set_drvdata(&wdev->dev, block);

	return blocking_notifier_chain_register(&huawei_wmi_keycode_chain, &block->notifier);
}

static void huawei_wmi_keyblock_remove(struct wmi_device *wdev)
{
	struct huawei_wmi_keyblock *block = dev_get_drvdata(&wdev->dev);

	blocking_notifier_chain_unregister(&huawei_wmi_keycode_chain, &block->notifier);
}

static const struct wmi_device_id huawei_wmi_keyblock_ids[] = {
	{ WMI0_EXPENSIVE_GUID },
	{}
};
MODULE_DEVICE_TABLE(wmi, huawei_wmi_keyblock_ids);

static struct wmi_driver huawei_wmi_keyblock_driver = {
	.driver.name = "huawei-wmi-keyblock",
	.id_table = huawei_wmi_keyblock_ids,
	.probe = huawei_wmi_keyblock_probe,
	.remove = huawei_wmi_keyblock_remove,
	.no_singleton = true,
};

static void huawei_wmi_input_notify(struct wmi_device *wdev, const struct wmi_buffer *data)
{
	struct input_dev *idev = dev_get_drvdata(&wdev->dev);
	u32 code = le32_to_cpup(data->data);
	const struct key_entry *key;

	if (code == 0x80) {
		struct huawei_wmi_keycode keycode = { .event = wdev };

		if (blocking_notifier_call_chain(&huawei_wmi_keycode_chain, 0, &keycode) !=
		    NOTIFY_STOP)
			return;
		code = keycode.code;
	}

	/* A delayed mode event may describe an earlier switch. */
	if (code == 0x2a0 || code == 0x2a1 || code == 0x2a5 || code == 0x2a6) {
		guard(mutex)(&huawei_profile_event_lock);

		if (huawei_profile_owner && huawei_wmi_profile_sync(huawei_profile_owner))
			return;
	}

	key = sparse_keymap_entry_from_scancode(idev, code);
	if (!key) {
		dev_info(&idev->dev, "Unknown key pressed, code: 0x%04x\n", code);
		return;
	}

	if (quirks && !quirks->report_brightness &&
	    (key->sw.code == KEY_BRIGHTNESSDOWN || key->sw.code == KEY_BRIGHTNESSUP))
		return;

	sparse_keymap_report_entry(idev, key, 1, true);
}

static int huawei_wmi_input_probe(struct wmi_device *wdev, const void *context)
{
	struct input_dev *idev;
	int err;

	idev = input_allocate_device();
	if (!idev)
		return -ENOMEM;

	idev->name = "Huawei WMI hotkeys";
	idev->phys = "wmi/input0";
	idev->id.bustype = BUS_HOST;
	idev->dev.parent = &huawei_pdev->dev;

	err = sparse_keymap_setup(idev, huawei_wmi_keymap, NULL);
	if (!err)
		err = input_register_device(idev);
	if (err) {
		input_free_device(idev);
		return err;
	}

	dev_set_drvdata(&wdev->dev, idev);
	return 0;
}

static void huawei_wmi_input_remove(struct wmi_device *wdev)
{
	input_unregister_device(dev_get_drvdata(&wdev->dev));
}

static const struct wmi_device_id huawei_wmi_event_ids[] = {
	{ WMI0_EVENT_GUID },
	{ HWMI_EVENT_GUID },
	{}
};
MODULE_DEVICE_TABLE(wmi, huawei_wmi_event_ids);

static struct wmi_driver huawei_wmi_event_driver = {
	.driver.name = "huawei-wmi-events",
	.id_table = huawei_wmi_event_ids,
	.probe = huawei_wmi_input_probe,
	.remove = huawei_wmi_input_remove,
	.notify_new = huawei_wmi_input_notify,
	.min_event_size = sizeof(__le32),
	.no_singleton = true,
};

/* The method device supplies the laptop-wide controls on the platform device. */
static int huawei_wmi_method_probe(struct wmi_device *wdev, const void *context)
{
	struct device *dev = &huawei_pdev->dev;
	struct huawei_wmi *huawei;

	huawei = devm_kzalloc(&wdev->dev, sizeof(*huawei), GFP_KERNEL);
	if (!huawei)
		return -ENOMEM;

	huawei->wdev = wdev;
	huawei->dev = dev;
	mutex_init(&huawei->wmi_lock);
	huawei->cached_profile = PLATFORM_PROFILE_LAST;

	dev_set_drvdata(&wdev->dev, huawei);
	platform_set_drvdata(huawei_pdev, huawei);
	huawei_wmi_leds_setup(dev);
	huawei_wmi_kbd_backlight_setup(dev);
	huawei_wmi_fn_lock_setup(dev);
	huawei_wmi_battery_setup(dev);
	huawei_wmi_debugfs_setup(dev);
	scoped_guard(mutex, &huawei_profile_event_lock)
		huawei_profile_owner = huawei;
	huawei_wmi_profile_setup(huawei);
	return 0;
}

static void huawei_wmi_method_remove(struct wmi_device *wdev)
{
	struct huawei_wmi *huawei = dev_get_drvdata(&wdev->dev);

	scoped_guard(mutex, &huawei_profile_event_lock)
		huawei_profile_owner = NULL;
	huawei_wmi_profile_exit(huawei);
	huawei_wmi_debugfs_exit(huawei->dev);
	huawei_wmi_battery_exit(huawei->dev);
	huawei_wmi_fn_lock_exit(huawei->dev);
	platform_set_drvdata(huawei_pdev, NULL);
}

/* CREM-WXX9 can leave Turbo during s2idle without a WMI event. */
static int huawei_wmi_resume(struct device *dev)
{
	huawei_wmi_profile_sync(dev_get_drvdata(dev));
	return 0;
}

static DEFINE_SIMPLE_DEV_PM_OPS(huawei_wmi_pm, NULL, huawei_wmi_resume);

static const struct wmi_device_id huawei_wmi_method_ids[] = {
	{ HWMI_METHOD_GUID },
	{}
};
MODULE_DEVICE_TABLE(wmi, huawei_wmi_method_ids);

static struct wmi_driver huawei_wmi_method_driver = {
	.driver.name = "huawei-wmi-method",
	.driver.pm = pm_sleep_ptr(&huawei_wmi_pm),
	.id_table = huawei_wmi_method_ids,
	.probe = huawei_wmi_method_probe,
	.remove = huawei_wmi_method_remove,
};

static int huawei_wmi_probe(struct platform_device *pdev)
{
	int err;

	if (pdev != huawei_pdev)
		return -ENODEV;

	err = wmi_driver_register(&huawei_wmi_keyblock_driver);
	if (err)
		return err;

	err = wmi_driver_register(&huawei_wmi_event_driver);
	if (err)
		goto err_unregister_keyblock;

	/* Receive profile changes from the time the method driver takes its first sample. */
	err = wmi_driver_register(&huawei_wmi_method_driver);
	if (err)
		goto err_unregister_events;

	return 0;

err_unregister_events:
	wmi_driver_unregister(&huawei_wmi_event_driver);
err_unregister_keyblock:
	wmi_driver_unregister(&huawei_wmi_keyblock_driver);
	return err;
}

static void huawei_wmi_remove(struct platform_device *pdev)
{
	wmi_driver_unregister(&huawei_wmi_event_driver);
	wmi_driver_unregister(&huawei_wmi_method_driver);
	wmi_driver_unregister(&huawei_wmi_keyblock_driver);
}

static struct platform_driver huawei_wmi_driver = {
	.driver.name = "huawei-wmi",
	.probe = huawei_wmi_probe,
	.remove = huawei_wmi_remove,
};

static int __init huawei_wmi_init(void)
{
	struct platform_device *pdev;
	int err;

	quirks = &quirk_unknown;
	dmi_check_system(huawei_quirks);
	if (battery_reset != -1)
		quirks->battery_reset = battery_reset;
	if (report_brightness != -1)
		quirks->report_brightness = report_brightness;

	pdev = platform_device_register_simple("huawei-wmi", PLATFORM_DEVID_NONE, NULL, 0);
	if (IS_ERR(pdev))
		return PTR_ERR(pdev);
	huawei_pdev = pdev;

	err = platform_driver_register(&huawei_wmi_driver);
	if (err)
		goto err_unregister_pdev;

	return 0;

err_unregister_pdev:
	platform_device_unregister(huawei_pdev);
	return err;
}

static void __exit huawei_wmi_exit(void)
{
	platform_driver_unregister(&huawei_wmi_driver);
	platform_device_unregister(huawei_pdev);
}

module_init(huawei_wmi_init);
module_exit(huawei_wmi_exit);

MODULE_AUTHOR("Ayman Bagabas <ayman.bagabas@gmail.com>");
MODULE_DESCRIPTION("Huawei WMI laptop extras driver");
MODULE_LICENSE("GPL v2");
