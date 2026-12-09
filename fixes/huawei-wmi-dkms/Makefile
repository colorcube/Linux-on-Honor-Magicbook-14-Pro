# One module, one source per kernel series: huawei-wmi-<VERSION>.<PATCHLEVEL>.c (see
# README.md). A kernel builds the newest source of its own or an older series (a newer
# source may use kernel APIs it lacks); kernels older than every source get the oldest.
obj-m := huawei-wmi.o
HWMI_SERIES := $(patsubst huawei-wmi-%.c,%,$(notdir $(wildcard $(src)/huawei-wmi-*.c)))
HWMI_PICK := $(shell printf '%s\n' $(HWMI_SERIES) | sort -V | awk -v k=$(VERSION).$(PATCHLEVEL) \
	'BEGIN { split(k, K, ".") } NR == 1 { o = $$0 } { split($$0, V, "."); \
	 if (V[1] < K[1] || (V[1] == K[1] && V[2] <= K[2])) p = $$0 } END { print (p != "" ? p : o) }')
huawei-wmi-y := huawei-wmi-$(HWMI_PICK).o

KVERSION ?= $(shell uname -r)
KDIR ?= /lib/modules/$(KVERSION)/build

all:
	$(MAKE) -C $(KDIR) M=$(CURDIR) modules

clean:
	$(MAKE) -C $(KDIR) M=$(CURDIR) clean
