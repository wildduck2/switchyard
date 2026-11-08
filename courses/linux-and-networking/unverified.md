# Lessons whose output has not been run

Every lesson here was written before the machine it runs on could be booted: the virtual machine
needs a node of 4096 MiB, and Docker Desktop had 2 GB when these were written. Their commands and
explanations come from the manual pages and from what the tools are known to print, so **their
output is not a capture**, unlike every other lesson in the course.

A lesson leaves this list when its blocks have been run and the output filled in from the run, and
its tasks have passed through the runner. `tools/__tests__/unverified.test.ts` fails if the course
is published while anything is left here.

To run them: give Docker 6 GB or more, turn on `linux-vm`, run `tools/vm-smoke.sh` in a node, and
work through this list with the capture tools, then `bun run verify`.


## The list

- boot-and-recovery/from-power-on-to-login
- boot-and-recovery/firmware-and-the-esp
- boot-and-recovery/grub
- boot-and-recovery/other-bootloaders
- boot-and-recovery/the-initramfs
- boot-and-recovery/targets-runlevels-and-shutdown
- boot-and-recovery/recovering-a-system
- kernel-and-hardware/the-kernel
- kernel-and-hardware/kernel-modules
- kernel-and-hardware/kernel-parameters
- kernel-and-hardware/hardware-discovery
- kernel-and-hardware/devices-and-udev
- kernel-and-hardware/building-a-kernel
- kernel-and-hardware/kernel-troubleshooting
- kernel-and-hardware/virtual-machines-and-cloud-guests
- performance-and-capacity/memory-and-swap
- performance-and-capacity/disk-io
- performance-and-capacity/profiling-with-perf
- performance-and-capacity/tracing-with-bpf
- time-locales-and-desktops/time-and-time-zones
- disks-and-filesystems/planning-a-disk-layout
- disks-and-filesystems/block-devices-and-partitions
- disks-and-filesystems/creating-filesystems
- disks-and-filesystems/mounting
- disks-and-filesystems/checking-and-repairing
- disks-and-filesystems/swap
- disks-and-filesystems/disk-usage
- disks-and-filesystems/quotas
- advanced-storage/lvm
- advanced-storage/growing-and-moving
- advanced-storage/snapshots-and-thin-pools
- advanced-storage/software-raid
- advanced-storage/encrypted-disks
- advanced-storage/btrfs
- advanced-storage/iscsi
- advanced-storage/tuning-storage-devices
- backup-and-recovery/disk-images-and-dumps
- backup-and-recovery/consistent-snapshots
- system-security/auditing-with-auditd
- system-security/apparmor
- system-security/selinux
- virtual-networks/wireless
- tcp-and-traffic/congestion-control
- nat-and-routers/connection-tracking
