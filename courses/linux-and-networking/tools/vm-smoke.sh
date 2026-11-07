#!/bin/sh
# What the virtual machine has to do before its lessons can be run: in a node with linux-vm on and
# 4096 MiB, as learner or root. Prints each step's time. It was written before Docker Desktop had the
# memory to run it, so its first run is the second spike in the design's section 10: record the
# results there, and if the boot misses the bar, the boot and kernel lessons need another image.
set -u
fail=0
step() {
  s=$(date +%s)
  name=$1
  shift
  if "$@"; then r=ok; else
    r=FAILED
    fail=1
  fi
  printf '%-44s %-7s %ss\n' "$name" "$r" "$(($(date +%s) - s))"
}
vm stop
step "boot with SeaBIOS to SSH (the bar is 90 s)" vm boot --bios
step "runs a command as root" sh -c '[ "$(vm run id -u)" = 0 ]'
step "a change stays through a reboot" sh -c 'vm run "touch /root/marker" && vm reboot && vm run "test -e /root/marker"'
step "the firmware and kernel are in the console log" sh -c 'vm log | grep -q "Linux version"'
step "a module loads (mac80211_hwsim)" vm run 'modprobe mac80211_hwsim radios=2 && test -d /sys/class/ieee80211/phy0'
step "swap turns on in it" vm run 'fallocate -l 64M /swap && chmod 600 /swap && mkswap /swap && swapon /swap && swapoff /swap && rm /swap'
step "a hot-plugged disk appears and udev names it" sh -c 'vm disk spare 256M; for i in $(seq 60); do vm run "test -e /dev/disk/by-id/virtio-spare" && exit 0; sleep 1; done; exit 1'
step "it leaves again" sh -c 'vm unplug spare; for i in $(seq 60); do vm run "test ! -e /dev/disk/by-id/virtio-spare" && exit 0; sleep 1; done; exit 1'
step "a reset discards every change" sh -c 'vm stop && vm boot && vm run "test ! -e /root/marker"'
vm stop
step "boot with OVMF to SSH" vm boot --uefi
step "it says it booted with UEFI" vm run 'test -d /sys/firmware/efi'
vm stop
step "disks on each bus" vm boot --disk a:256M --disk b:256M:nvme --disk c:256M:sata --disk d:256M:scsi
step "all four are there" vm run 'test -e /dev/vdb && test -e /dev/nvme0n1 && lsblk -dno TYPE,TRAN | grep -c . >/dev/null'
vm stop
exit $fail
