# What of Linux this course covers

The course answers to two lists, and this file maps both onto the lessons in `course.yaml` so that
a gap is visible before the lessons are written rather than after. The design that says why these
two lists, and what is left out, is `docs/superpowers/specs/2026-10-27-linux-course-design.md`.

1. **Every item LPI lists under an objective** of LPIC-1 5.0 (exams 101-500 and 102-500) and
   LPIC-2 4.5 (exams 201-450 and 202-450): 671 files, terms and utilities under 83 objectives, as
   published on lpi.org and wiki.lpi.org and read on 2026-10-27. Each item names the one lesson
   that teaches it; that lesson owns it, and later lessons use it. An item used by an objective
   but taught earlier, `gzip` under 206.1 for instance, names the earlier lesson. The objectives'
   key knowledge areas are taught by the lessons the design's coverage table gives for each
   objective.
2. **Every command in a node**: the programs in `/usr/bin` and `/usr/sbin` of the `linux`
   profile's base image, with no add-on on it (its tag moves with every change to the profile),
   and of every course add-on built so far, read package by package, and the 105 `gnu*` names
   `gnu-coreutils` adds for the same programs. On 2026-10-29, with `linux-shell`, `linux-lab` and
   `linux-system`, that is 1010 programs: 716 that a module teaches and 294 left out, each with its
   reason. `bun tools/coverage.ts commands` regenerates the table from a node's inventory and
   refuses a program with no row, so each add-on's programs are mapped when it is built. The 6
   programs no node has yet keep their rows in a table of their own until the add-on that installs
   them is built.

An item taught from prepared evidence rather than live, because the tool is no longer packaged
for Ubuntu 26.04 or needs hardware no node or VM has, says so in its lesson; the design lists them.

## LPIC objectives, item by item

Items are as LPI publishes them, typos included.


### LPIC-1 5.0, exam 101

| Objective | Item | Module | Lesson |
| --- | --- | --- | --- |
| 101.1 Determine and configure hardware settings | `/sys/` | `kernel-and-hardware` | `hardware-discovery` |
| 101.1 Determine and configure hardware settings | `/proc/` | `kernel-and-hardware` | `hardware-discovery` |
| 101.1 Determine and configure hardware settings | `/dev/` | `kernel-and-hardware` | `devices-and-udev` |
| 101.1 Determine and configure hardware settings | `modprobe` | `kernel-and-hardware` | `kernel-modules` |
| 101.1 Determine and configure hardware settings | `lsmod` | `kernel-and-hardware` | `kernel-modules` |
| 101.1 Determine and configure hardware settings | `lspci` | `kernel-and-hardware` | `hardware-discovery` |
| 101.1 Determine and configure hardware settings | `lsusb` | `kernel-and-hardware` | `hardware-discovery` |
| 101.2 Boot the system | `dmesg` | `logs` | `the-kernel-log` |
| 101.2 Boot the system | `journalctl` | `logs` | `the-kernel-log` |
| 101.2 Boot the system | `BIOS` | `boot-and-recovery` | `from-power-on-to-login` |
| 101.2 Boot the system | `UEFI` | `boot-and-recovery` | `firmware-and-the-esp` |
| 101.2 Boot the system | `bootloader` | `boot-and-recovery` | `from-power-on-to-login` |
| 101.2 Boot the system | `kernel` | `boot-and-recovery` | `from-power-on-to-login` |
| 101.2 Boot the system | `initramfs` | `boot-and-recovery` | `from-power-on-to-login` |
| 101.2 Boot the system | `init` | `boot-and-recovery` | `from-power-on-to-login` |
| 101.2 Boot the system | `SysVinit` | `boot-and-recovery` | `sysv-init` |
| 101.2 Boot the system | `systemd` | `boot-and-recovery` | `sysv-init` |
| 101.3 Change runlevels / boot targets and shutdown or reboot system | `/etc/inittab` | `boot-and-recovery` | `sysv-init` |
| 101.3 Change runlevels / boot targets and shutdown or reboot system | `shutdown` | `boot-and-recovery` | `targets-runlevels-and-shutdown` |
| 101.3 Change runlevels / boot targets and shutdown or reboot system | `init` | `boot-and-recovery` | `sysv-init` |
| 101.3 Change runlevels / boot targets and shutdown or reboot system | `/etc/init.d/` | `boot-and-recovery` | `sysv-init` |
| 101.3 Change runlevels / boot targets and shutdown or reboot system | `telinit` | `boot-and-recovery` | `sysv-init` |
| 101.3 Change runlevels / boot targets and shutdown or reboot system | `systemd` | `boot-and-recovery` | `sysv-init` |
| 101.3 Change runlevels / boot targets and shutdown or reboot system | `systemctl` | `boot-and-recovery` | `targets-runlevels-and-shutdown` |
| 101.3 Change runlevels / boot targets and shutdown or reboot system | `/etc/systemd/` | `systemd` | `unit-files` |
| 101.3 Change runlevels / boot targets and shutdown or reboot system | `/usr/lib/systemd/` | `systemd` | `unit-files` |
| 101.3 Change runlevels / boot targets and shutdown or reboot system | `wall` | `boot-and-recovery` | `targets-runlevels-and-shutdown` |
| 102.1 Design hard disk layout | `/ (root) filesystem` | `disks-and-filesystems` | `planning-a-disk-layout` |
| 102.1 Design hard disk layout | `/var filesystem` | `disks-and-filesystems` | `planning-a-disk-layout` |
| 102.1 Design hard disk layout | `/home filesystem` | `disks-and-filesystems` | `planning-a-disk-layout` |
| 102.1 Design hard disk layout | `/boot filesystem` | `disks-and-filesystems` | `planning-a-disk-layout` |
| 102.1 Design hard disk layout | `EFI System Partition (ESP)` | `disks-and-filesystems` | `planning-a-disk-layout` |
| 102.1 Design hard disk layout | `swap space` | `disks-and-filesystems` | `planning-a-disk-layout` |
| 102.1 Design hard disk layout | `mount points` | `disks-and-filesystems` | `planning-a-disk-layout` |
| 102.1 Design hard disk layout | `partitions` | `disks-and-filesystems` | `planning-a-disk-layout` |
| 102.2 Install a boot manager | `menu.lst, grub.cfg and grub.conf` | `boot-and-recovery` | `grub` |
| 102.2 Install a boot manager | `grub-install` | `boot-and-recovery` | `grub` |
| 102.2 Install a boot manager | `grub-mkconfig` | `boot-and-recovery` | `grub` |
| 102.2 Install a boot manager | `MBR` | `boot-and-recovery` | `grub` |
| 102.3 Manage shared libraries | `ldd` | `inside-a-process` | `shared-libraries` |
| 102.3 Manage shared libraries | `ldconfig` | `inside-a-process` | `shared-libraries` |
| 102.3 Manage shared libraries | `/etc/ld.so.conf` | `inside-a-process` | `shared-libraries` |
| 102.3 Manage shared libraries | `LD_LIBRARY_PATH` | `inside-a-process` | `shared-libraries` |
| 102.4 Use Debian package management | `/etc/apt/sources.list` | `software-and-packages` | `packages-and-repositories` |
| 102.4 Use Debian package management | `dpkg` | `software-and-packages` | `querying-packages` |
| 102.4 Use Debian package management | `dpkg-reconfigure` | `software-and-packages` | `dpkg` |
| 102.4 Use Debian package management | `apt-get` | `software-and-packages` | `apt` |
| 102.4 Use Debian package management | `apt-cache` | `software-and-packages` | `querying-packages` |
| 102.5 Use RPM and YUM package management | `rpm` | `software-and-packages` | `rpm-dnf-and-zypper` |
| 102.5 Use RPM and YUM package management | `rpm2cpio` | `software-and-packages` | `rpm-dnf-and-zypper` |
| 102.5 Use RPM and YUM package management | `/etc/yum.conf` | `software-and-packages` | `rpm-dnf-and-zypper` |
| 102.5 Use RPM and YUM package management | `/etc/yum.repos.d/` | `software-and-packages` | `rpm-dnf-and-zypper` |
| 102.5 Use RPM and YUM package management | `yum` | `software-and-packages` | `rpm-dnf-and-zypper` |
| 102.5 Use RPM and YUM package management | `zypper` | `software-and-packages` | `rpm-dnf-and-zypper` |
| 102.6 Linux as a virtualization guest | `Virtual machine` | `kernel-and-hardware` | `virtual-machines-and-cloud-guests` |
| 102.6 Linux as a virtualization guest | `Linux container` | `kernel-and-hardware` | `virtual-machines-and-cloud-guests` |
| 102.6 Linux as a virtualization guest | `Application container` | `kernel-and-hardware` | `virtual-machines-and-cloud-guests` |
| 102.6 Linux as a virtualization guest | `Guest drivers` | `kernel-and-hardware` | `virtual-machines-and-cloud-guests` |
| 102.6 Linux as a virtualization guest | `SSH host keys` | `kernel-and-hardware` | `virtual-machines-and-cloud-guests` |
| 102.6 Linux as a virtualization guest | `D-Bus machine id` | `kernel-and-hardware` | `virtual-machines-and-cloud-guests` |
| 103.1 Work on the command line | `bash` | `getting-started` | `the-shell-you-are-in` |
| 103.1 Work on the command line | `echo` | `getting-started` | `the-shell-you-are-in` |
| 103.1 Work on the command line | `env` | `scripting-basics` | `variables-and-the-environment` |
| 103.1 Work on the command line | `export` | `scripting-basics` | `variables-and-the-environment` |
| 103.1 Work on the command line | `pwd` | `getting-started` | `the-file-tree` |
| 103.1 Work on the command line | `set` | `scripting-basics` | `variables-and-the-environment` |
| 103.1 Work on the command line | `unset` | `scripting-basics` | `variables-and-the-environment` |
| 103.1 Work on the command line | `type` | `getting-started` | `getting-help` |
| 103.1 Work on the command line | `which` | `getting-started` | `getting-help` |
| 103.1 Work on the command line | `man` | `getting-started` | `getting-help` |
| 103.1 Work on the command line | `uname` | `getting-started` | `what-linux-is` |
| 103.1 Work on the command line | `history` | `the-command-line` | `history` |
| 103.1 Work on the command line | `.bash_history` | `the-command-line` | `history` |
| 103.1 Work on the command line | `Quoting` | `the-command-line` | `quoting` |
| 103.2 Process text streams using filters | `bzcat` | `files-and-directories` | `archives-and-compression` |
| 103.2 Process text streams using filters | `cat` | `getting-started` | `looking-at-files` |
| 103.2 Process text streams using filters | `cut` | `text-processing` | `cutting-and-joining` |
| 103.2 Process text streams using filters | `head` | `getting-started` | `looking-at-files` |
| 103.2 Process text streams using filters | `less` | `text-processing` | `viewing-and-paging` |
| 103.2 Process text streams using filters | `md5sum` | `text-processing` | `sorting-and-counting` |
| 103.2 Process text streams using filters | `nl` | `text-processing` | `viewing-and-paging` |
| 103.2 Process text streams using filters | `od` | `text-processing` | `viewing-and-paging` |
| 103.2 Process text streams using filters | `paste` | `text-processing` | `cutting-and-joining` |
| 103.2 Process text streams using filters | `sed` | `patterns-and-structured-text` | `sed` |
| 103.2 Process text streams using filters | `sha256sum` | `text-processing` | `sorting-and-counting` |
| 103.2 Process text streams using filters | `sha512sum` | `text-processing` | `sorting-and-counting` |
| 103.2 Process text streams using filters | `sort` | `text-processing` | `sorting-and-counting` |
| 103.2 Process text streams using filters | `split` | `text-processing` | `cutting-and-joining` |
| 103.2 Process text streams using filters | `tail` | `text-processing` | `viewing-and-paging` |
| 103.2 Process text streams using filters | `tr` | `text-processing` | `translating-and-formatting` |
| 103.2 Process text streams using filters | `uniq` | `text-processing` | `sorting-and-counting` |
| 103.2 Process text streams using filters | `wc` | `text-processing` | `sorting-and-counting` |
| 103.2 Process text streams using filters | `xzcat` | `files-and-directories` | `archives-and-compression` |
| 103.2 Process text streams using filters | `zcat` | `files-and-directories` | `archives-and-compression` |
| 103.3 Perform basic file management | `cp` | `getting-started` | `working-with-files` |
| 103.3 Perform basic file management | `find` | `files-and-directories` | `finding-files` |
| 103.3 Perform basic file management | `mkdir` | `getting-started` | `working-with-files` |
| 103.3 Perform basic file management | `mv` | `getting-started` | `working-with-files` |
| 103.3 Perform basic file management | `ls` | `getting-started` | `the-file-tree` |
| 103.3 Perform basic file management | `rm` | `getting-started` | `working-with-files` |
| 103.3 Perform basic file management | `rmdir` | `getting-started` | `working-with-files` |
| 103.3 Perform basic file management | `touch` | `getting-started` | `working-with-files` |
| 103.3 Perform basic file management | `tar` | `files-and-directories` | `archives-and-compression` |
| 103.3 Perform basic file management | `cpio` | `files-and-directories` | `archives-and-compression` |
| 103.3 Perform basic file management | `dd` | `backup-and-recovery` | `disk-images-and-dumps` |
| 103.3 Perform basic file management | `file` | `getting-started` | `looking-at-files` |
| 103.3 Perform basic file management | `gzip` | `files-and-directories` | `archives-and-compression` |
| 103.3 Perform basic file management | `gunzip` | `files-and-directories` | `archives-and-compression` |
| 103.3 Perform basic file management | `bzip2` | `files-and-directories` | `archives-and-compression` |
| 103.3 Perform basic file management | `bunzip2` | `files-and-directories` | `archives-and-compression` |
| 103.3 Perform basic file management | `xz` | `files-and-directories` | `archives-and-compression` |
| 103.3 Perform basic file management | `unxz` | `files-and-directories` | `archives-and-compression` |
| 103.3 Perform basic file management | `file globbing` | `the-command-line` | `globbing` |
| 103.4 Use streams, pipes and redirects | `tee` | `text-processing` | `pipes-and-here-documents` |
| 103.4 Use streams, pipes and redirects | `xargs` | `text-processing` | `xargs` |
| 103.5 Create, monitor and kill processes | `&` | `processes` | `jobs-and-sessions` |
| 103.5 Create, monitor and kill processes | `bg` | `processes` | `jobs-and-sessions` |
| 103.5 Create, monitor and kill processes | `fg` | `processes` | `jobs-and-sessions` |
| 103.5 Create, monitor and kill processes | `jobs` | `processes` | `jobs-and-sessions` |
| 103.5 Create, monitor and kill processes | `kill` | `processes` | `signals` |
| 103.5 Create, monitor and kill processes | `nohup` | `processes` | `jobs-and-sessions` |
| 103.5 Create, monitor and kill processes | `ps` | `processes` | `listing-processes` |
| 103.5 Create, monitor and kill processes | `top` | `processes` | `listing-processes` |
| 103.5 Create, monitor and kill processes | `free` | `performance-and-capacity` | `memory-and-swap` |
| 103.5 Create, monitor and kill processes | `uptime` | `performance-and-capacity` | `load-and-pressure` |
| 103.5 Create, monitor and kill processes | `pgrep` | `processes` | `listing-processes` |
| 103.5 Create, monitor and kill processes | `pkill` | `processes` | `signals` |
| 103.5 Create, monitor and kill processes | `killall` | `processes` | `signals` |
| 103.5 Create, monitor and kill processes | `watch` | `processes` | `listing-processes` |
| 103.5 Create, monitor and kill processes | `screen` | `editors-and-terminals` | `tmux-and-screen` |
| 103.5 Create, monitor and kill processes | `tmux` | `editors-and-terminals` | `tmux-and-screen` |
| 103.6 Modify process execution priorities | `nice` | `processes` | `priorities` |
| 103.6 Modify process execution priorities | `ps` | `processes` | `priorities` |
| 103.6 Modify process execution priorities | `renice` | `processes` | `priorities` |
| 103.6 Modify process execution priorities | `top` | `processes` | `priorities` |
| 103.7 Search text files using regular expressions | `grep` | `patterns-and-structured-text` | `grep` |
| 103.7 Search text files using regular expressions | `egrep` | `patterns-and-structured-text` | `grep` |
| 103.7 Search text files using regular expressions | `fgrep` | `patterns-and-structured-text` | `grep` |
| 103.7 Search text files using regular expressions | `sed` | `patterns-and-structured-text` | `sed` |
| 103.7 Search text files using regular expressions | `regex(7)` | `patterns-and-structured-text` | `regular-expressions` |
| 103.8 Basic file editing | `vi` | `editors-and-terminals` | `vim-modes` |
| 103.8 Basic file editing | `/, ?` | `editors-and-terminals` | `vim-search-and-replace` |
| 103.8 Basic file editing | `h,j,k,l` | `editors-and-terminals` | `vim-editing` |
| 103.8 Basic file editing | `i, o, a` | `editors-and-terminals` | `vim-modes` |
| 103.8 Basic file editing | `d, p, y, dd, yy` | `editors-and-terminals` | `vim-editing` |
| 103.8 Basic file editing | `ZZ, :w!, :q!` | `editors-and-terminals` | `vim-modes` |
| 103.8 Basic file editing | `EDITOR` | `editors-and-terminals` | `nano` |
| 104.1 Create partitions and filesystems | `fdisk` | `disks-and-filesystems` | `block-devices-and-partitions` |
| 104.1 Create partitions and filesystems | `gdisk` | `disks-and-filesystems` | `block-devices-and-partitions` |
| 104.1 Create partitions and filesystems | `parted` | `disks-and-filesystems` | `block-devices-and-partitions` |
| 104.1 Create partitions and filesystems | `mkfs` | `disks-and-filesystems` | `creating-filesystems` |
| 104.1 Create partitions and filesystems | `mkswap` | `disks-and-filesystems` | `swap` |
| 104.2 Maintain the integrity of filesystems | `du` | `disks-and-filesystems` | `disk-usage` |
| 104.2 Maintain the integrity of filesystems | `df` | `disks-and-filesystems` | `disk-usage` |
| 104.2 Maintain the integrity of filesystems | `fsck` | `disks-and-filesystems` | `checking-and-repairing` |
| 104.2 Maintain the integrity of filesystems | `e2fsck` | `disks-and-filesystems` | `checking-and-repairing` |
| 104.2 Maintain the integrity of filesystems | `mke2fs` | `disks-and-filesystems` | `creating-filesystems` |
| 104.2 Maintain the integrity of filesystems | `tune2fs` | `disks-and-filesystems` | `checking-and-repairing` |
| 104.2 Maintain the integrity of filesystems | `xfs_repair` | `disks-and-filesystems` | `checking-and-repairing` |
| 104.2 Maintain the integrity of filesystems | `xfs_fsr` | `disks-and-filesystems` | `checking-and-repairing` |
| 104.2 Maintain the integrity of filesystems | `xfs_db` | `disks-and-filesystems` | `checking-and-repairing` |
| 104.3 Control mounting and unmounting of filesystems | `/etc/fstab` | `disks-and-filesystems` | `mounting` |
| 104.3 Control mounting and unmounting of filesystems | `/media/` | `disks-and-filesystems` | `mounting` |
| 104.3 Control mounting and unmounting of filesystems | `mount` | `disks-and-filesystems` | `mounting` |
| 104.3 Control mounting and unmounting of filesystems | `umount` | `disks-and-filesystems` | `mounting` |
| 104.3 Control mounting and unmounting of filesystems | `blkid` | `disks-and-filesystems` | `block-devices-and-partitions` |
| 104.3 Control mounting and unmounting of filesystems | `lsblk` | `disks-and-filesystems` | `block-devices-and-partitions` |
| 104.5 Manage file permissions and ownership | `chmod` | `users-and-permissions` | `permissions-and-ownership` |
| 104.5 Manage file permissions and ownership | `umask` | `users-and-permissions` | `umask-and-defaults` |
| 104.5 Manage file permissions and ownership | `chown` | `users-and-permissions` | `permissions-and-ownership` |
| 104.5 Manage file permissions and ownership | `chgrp` | `users-and-permissions` | `permissions-and-ownership` |
| 104.6 Create and change hard and symbolic links | `ln` | `files-and-directories` | `links-and-inodes` |
| 104.6 Create and change hard and symbolic links | `ls` | `files-and-directories` | `links-and-inodes` |
| 104.7 Find system files and place files in the correct location | `find` | `files-and-directories` | `finding-files` |
| 104.7 Find system files and place files in the correct location | `locate` | `files-and-directories` | `locating-files` |
| 104.7 Find system files and place files in the correct location | `updatedb` | `files-and-directories` | `locating-files` |
| 104.7 Find system files and place files in the correct location | `whereis` | `files-and-directories` | `locating-files` |
| 104.7 Find system files and place files in the correct location | `which` | `files-and-directories` | `locating-files` |
| 104.7 Find system files and place files in the correct location | `type` | `files-and-directories` | `locating-files` |
| 104.7 Find system files and place files in the correct location | `/etc/updatedb.conf` | `files-and-directories` | `locating-files` |

### LPIC-1 5.0, exam 102

| Objective | Item | Module | Lesson |
| --- | --- | --- | --- |
| 105.1 Customize and use the shell environment | `.` | `scripting-in-depth` | `functions` |
| 105.1 Customize and use the shell environment | `source` | `scripting-in-depth` | `functions` |
| 105.1 Customize and use the shell environment | `/etc/bash.bashrc` | `the-command-line` | `startup-files` |
| 105.1 Customize and use the shell environment | `/etc/profile` | `the-command-line` | `startup-files` |
| 105.1 Customize and use the shell environment | `env` | `scripting-basics` | `variables-and-the-environment` |
| 105.1 Customize and use the shell environment | `export` | `scripting-basics` | `variables-and-the-environment` |
| 105.1 Customize and use the shell environment | `set` | `scripting-basics` | `variables-and-the-environment` |
| 105.1 Customize and use the shell environment | `unset` | `scripting-basics` | `variables-and-the-environment` |
| 105.1 Customize and use the shell environment | `~/.bash_profile` | `the-command-line` | `startup-files` |
| 105.1 Customize and use the shell environment | `~/.bash_login` | `the-command-line` | `startup-files` |
| 105.1 Customize and use the shell environment | `~/.profile` | `the-command-line` | `startup-files` |
| 105.1 Customize and use the shell environment | `~/.bashrc` | `the-command-line` | `startup-files` |
| 105.1 Customize and use the shell environment | `~/.bash_logout` | `the-command-line` | `startup-files` |
| 105.1 Customize and use the shell environment | `function` | `the-command-line` | `startup-files` |
| 105.1 Customize and use the shell environment | `alias` | `the-command-line` | `startup-files` |
| 105.2 Customize or write simple scripts | `for` | `scripting-basics` | `arithmetic` |
| 105.2 Customize or write simple scripts | `while` | `scripting-basics` | `loops` |
| 105.2 Customize or write simple scripts | `test` | `scripting-basics` | `tests-and-conditions` |
| 105.2 Customize or write simple scripts | `if` | `scripting-basics` | `if-and-case` |
| 105.2 Customize or write simple scripts | `read` | `scripting-basics` | `loops` |
| 105.2 Customize or write simple scripts | `seq` | `scripting-basics` | `arithmetic` |
| 105.2 Customize or write simple scripts | `exec` | `scripting-basics` | `a-first-script` |
| 105.2 Customize or write simple scripts | `\|\|` | `scripting-basics` | `if-and-case` |
| 105.2 Customize or write simple scripts | `&&` | `scripting-basics` | `if-and-case` |
| 106.1 Install and configure X11 | `/etc/X11/xorg.conf` | `time-locales-and-desktops` | `the-x-window-system` |
| 106.1 Install and configure X11 | `/etc/X11/xorg.conf.d/` | `time-locales-and-desktops` | `the-x-window-system` |
| 106.1 Install and configure X11 | `~/.xsession-errors` | `time-locales-and-desktops` | `the-x-window-system` |
| 106.1 Install and configure X11 | `xhost` | `time-locales-and-desktops` | `the-x-window-system` |
| 106.1 Install and configure X11 | `xauth` | `time-locales-and-desktops` | `the-x-window-system` |
| 106.1 Install and configure X11 | `DISPLAY` | `time-locales-and-desktops` | `the-x-window-system` |
| 106.1 Install and configure X11 | `X` | `time-locales-and-desktops` | `the-x-window-system` |
| 106.2 Graphical Desktops | `KDE` | `time-locales-and-desktops` | `desktops-and-remote-sessions` |
| 106.2 Graphical Desktops | `Gnome` | `time-locales-and-desktops` | `desktops-and-remote-sessions` |
| 106.2 Graphical Desktops | `Xfce` | `time-locales-and-desktops` | `desktops-and-remote-sessions` |
| 106.2 Graphical Desktops | `X11` | `time-locales-and-desktops` | `desktops-and-remote-sessions` |
| 106.2 Graphical Desktops | `XDMCP` | `time-locales-and-desktops` | `desktops-and-remote-sessions` |
| 106.2 Graphical Desktops | `VNC` | `time-locales-and-desktops` | `desktops-and-remote-sessions` |
| 106.2 Graphical Desktops | `Spice` | `time-locales-and-desktops` | `desktops-and-remote-sessions` |
| 106.2 Graphical Desktops | `RDP` | `time-locales-and-desktops` | `desktops-and-remote-sessions` |
| 106.3 Accessibility | `High Contrast/Large Print Desktop Themes.` | `time-locales-and-desktops` | `desktops-and-remote-sessions` |
| 106.3 Accessibility | `Screen Reader.` | `time-locales-and-desktops` | `desktops-and-remote-sessions` |
| 106.3 Accessibility | `Braille Display.` | `time-locales-and-desktops` | `desktops-and-remote-sessions` |
| 106.3 Accessibility | `Screen Magnifier.` | `time-locales-and-desktops` | `desktops-and-remote-sessions` |
| 106.3 Accessibility | `On-Screen Keyboard.` | `time-locales-and-desktops` | `desktops-and-remote-sessions` |
| 106.3 Accessibility | `Sticky/Repeat keys.` | `time-locales-and-desktops` | `desktops-and-remote-sessions` |
| 106.3 Accessibility | `Slow/Bounce/Toggle keys.` | `time-locales-and-desktops` | `desktops-and-remote-sessions` |
| 106.3 Accessibility | `Mouse keys.` | `time-locales-and-desktops` | `desktops-and-remote-sessions` |
| 106.3 Accessibility | `Gestures.` | `time-locales-and-desktops` | `desktops-and-remote-sessions` |
| 106.3 Accessibility | `Voice recognition.` | `time-locales-and-desktops` | `desktops-and-remote-sessions` |
| 107.1 Manage user and group accounts and related system files | `/etc/passwd` | `users-and-permissions` | `users-and-groups` |
| 107.1 Manage user and group accounts and related system files | `/etc/shadow` | `users-and-permissions` | `users-and-groups` |
| 107.1 Manage user and group accounts and related system files | `/etc/group` | `users-and-permissions` | `users-and-groups` |
| 107.1 Manage user and group accounts and related system files | `/etc/skel/` | `users-and-permissions` | `managing-accounts` |
| 107.1 Manage user and group accounts and related system files | `chage` | `system-security` | `passwords-and-logins` |
| 107.1 Manage user and group accounts and related system files | `getent` | `users-and-permissions` | `users-and-groups` |
| 107.1 Manage user and group accounts and related system files | `groupadd` | `users-and-permissions` | `managing-accounts` |
| 107.1 Manage user and group accounts and related system files | `groupdel` | `users-and-permissions` | `managing-accounts` |
| 107.1 Manage user and group accounts and related system files | `groupmod` | `users-and-permissions` | `managing-accounts` |
| 107.1 Manage user and group accounts and related system files | `passwd` | `users-and-permissions` | `users-and-groups` |
| 107.1 Manage user and group accounts and related system files | `useradd` | `users-and-permissions` | `managing-accounts` |
| 107.1 Manage user and group accounts and related system files | `userdel` | `users-and-permissions` | `managing-accounts` |
| 107.1 Manage user and group accounts and related system files | `usermod` | `users-and-permissions` | `managing-accounts` |
| 107.2 Automate system administration tasks by scheduling jobs | `/etc/cron.{d,daily,hourly,monthly,weekly}/` | `automation` | `cron` |
| 107.2 Automate system administration tasks by scheduling jobs | `/etc/at.deny` | `automation` | `anacron-and-at` |
| 107.2 Automate system administration tasks by scheduling jobs | `/etc/at.allow` | `automation` | `anacron-and-at` |
| 107.2 Automate system administration tasks by scheduling jobs | `/etc/crontab` | `automation` | `cron` |
| 107.2 Automate system administration tasks by scheduling jobs | `/etc/cron.allow` | `automation` | `anacron-and-at` |
| 107.2 Automate system administration tasks by scheduling jobs | `/etc/cron.deny` | `automation` | `anacron-and-at` |
| 107.2 Automate system administration tasks by scheduling jobs | `/var/spool/cron/` | `automation` | `cron` |
| 107.2 Automate system administration tasks by scheduling jobs | `crontab` | `automation` | `cron` |
| 107.2 Automate system administration tasks by scheduling jobs | `at` | `automation` | `anacron-and-at` |
| 107.2 Automate system administration tasks by scheduling jobs | `atq` | `automation` | `anacron-and-at` |
| 107.2 Automate system administration tasks by scheduling jobs | `atrm` | `automation` | `anacron-and-at` |
| 107.2 Automate system administration tasks by scheduling jobs | `systemctl` | `systemd` | `what-systemd-is` |
| 107.2 Automate system administration tasks by scheduling jobs | `systemd-run` | `systemd` | `transient-units-and-resources` |
| 107.3 Localisation and internationalisation | `/etc/timezone` | `time-locales-and-desktops` | `time-and-time-zones` |
| 107.3 Localisation and internationalisation | `/etc/localtime` | `time-locales-and-desktops` | `time-and-time-zones` |
| 107.3 Localisation and internationalisation | `/usr/share/zoneinfo/` | `time-locales-and-desktops` | `time-and-time-zones` |
| 107.3 Localisation and internationalisation | `LC_*` | `time-locales-and-desktops` | `locales` |
| 107.3 Localisation and internationalisation | `LC_ALL` | `time-locales-and-desktops` | `locales` |
| 107.3 Localisation and internationalisation | `LANG` | `time-locales-and-desktops` | `locales` |
| 107.3 Localisation and internationalisation | `TZ` | `time-locales-and-desktops` | `time-and-time-zones` |
| 107.3 Localisation and internationalisation | `/usr/bin/locale` | `time-locales-and-desktops` | `locales` |
| 107.3 Localisation and internationalisation | `tzselect` | `time-locales-and-desktops` | `time-and-time-zones` |
| 107.3 Localisation and internationalisation | `timedatectl` | `time-locales-and-desktops` | `time-and-time-zones` |
| 107.3 Localisation and internationalisation | `date` | `time-locales-and-desktops` | `time-and-time-zones` |
| 107.3 Localisation and internationalisation | `iconv` | `text-processing` | `encodings-and-line-endings` |
| 107.3 Localisation and internationalisation | `UTF-8` | `text-processing` | `encodings-and-line-endings` |
| 107.3 Localisation and internationalisation | `ISO-8859` | `text-processing` | `encodings-and-line-endings` |
| 107.3 Localisation and internationalisation | `ASCII` | `text-processing` | `encodings-and-line-endings` |
| 107.3 Localisation and internationalisation | `Unicode` | `text-processing` | `encodings-and-line-endings` |
| 108.1 Maintain system time | `/usr/share/zoneinfo/` | `time-locales-and-desktops` | `time-and-time-zones` |
| 108.1 Maintain system time | `/etc/timezone` | `time-locales-and-desktops` | `time-and-time-zones` |
| 108.1 Maintain system time | `/etc/localtime` | `time-locales-and-desktops` | `time-and-time-zones` |
| 108.1 Maintain system time | `/etc/ntp.conf` | `time-locales-and-desktops` | `time-synchronisation` |
| 108.1 Maintain system time | `/etc/chrony.conf` | `time-locales-and-desktops` | `time-synchronisation` |
| 108.1 Maintain system time | `date` | `time-locales-and-desktops` | `time-and-time-zones` |
| 108.1 Maintain system time | `hwclock` | `time-locales-and-desktops` | `time-and-time-zones` |
| 108.1 Maintain system time | `timedatectl` | `time-locales-and-desktops` | `time-and-time-zones` |
| 108.1 Maintain system time | `ntpd` | `time-locales-and-desktops` | `time-synchronisation` |
| 108.1 Maintain system time | `ntpdate` | `time-locales-and-desktops` | `time-synchronisation` |
| 108.1 Maintain system time | `chronyc` | `time-locales-and-desktops` | `time-synchronisation` |
| 108.1 Maintain system time | `pool.ntp.org` | `time-locales-and-desktops` | `time-synchronisation` |
| 108.2 System logging | `/etc/rsyslog.conf` | `logs` | `syslog-and-rsyslog` |
| 108.2 System logging | `/var/log/` | `logs` | `journal-storage` |
| 108.2 System logging | `logger` | `automation` | `logging-from-scripts` |
| 108.2 System logging | `logrotate` | `logs` | `log-rotation` |
| 108.2 System logging | `/etc/logrotate.conf` | `logs` | `log-rotation` |
| 108.2 System logging | `/etc/logrotate.d/` | `logs` | `log-rotation` |
| 108.2 System logging | `journalctl` | `logs` | `the-journal` |
| 108.2 System logging | `systemd-cat` | `automation` | `logging-from-scripts` |
| 108.2 System logging | `/etc/systemd/journald.conf` | `logs` | `journal-storage` |
| 108.2 System logging | `/var/log/journal/` | `logs` | `journal-storage` |
| 108.3 Mail Transfer Agent (MTA) basics | `~/.forward` | `email` | `postfix` |
| 108.3 Mail Transfer Agent (MTA) basics | `sendmail emulation layer commands` | `email` | `postfix` |
| 108.3 Mail Transfer Agent (MTA) basics | `newaliases` | `email` | `postfix` |
| 108.3 Mail Transfer Agent (MTA) basics | `mail` | `email` | `how-email-moves` |
| 108.3 Mail Transfer Agent (MTA) basics | `mailq` | `email` | `postfix` |
| 108.3 Mail Transfer Agent (MTA) basics | `postfix` | `email` | `postfix` |
| 108.3 Mail Transfer Agent (MTA) basics | `sendmail` | `email` | `postfix` |
| 108.3 Mail Transfer Agent (MTA) basics | `exim` | `email` | `relaying-and-security` |
| 108.4 Manage printers and printing | `CUPS configuration files, tools and utilities` | `time-locales-and-desktops` | `printing` |
| 108.4 Manage printers and printing | `/etc/cups/` | `time-locales-and-desktops` | `printing` |
| 108.4 Manage printers and printing | `lpd legacy interface (lpr, lprm, lpq)` | `time-locales-and-desktops` | `printing` |
| 109.1 Fundamentals of internet protocols | `/etc/services` | `how-networks-work` | `ports-and-sockets` |
| 109.1 Fundamentals of internet protocols | `IPv4, IPv6` | `how-networks-work` | `ip-and-icmp` |
| 109.1 Fundamentals of internet protocols | `Subnetting` | `addressing` | `subnetting` |
| 109.1 Fundamentals of internet protocols | `TCP, UDP, ICMP` | `how-networks-work` | `layers-and-encapsulation` |
| 109.2 Persistent network configuration | `/etc/hostname` | `interfaces-and-configuration` | `hostnames-and-local-names` |
| 109.2 Persistent network configuration | `/etc/hosts` | `interfaces-and-configuration` | `hostnames-and-local-names` |
| 109.2 Persistent network configuration | `/etc/nsswitch.conf` | `interfaces-and-configuration` | `hostnames-and-local-names` |
| 109.2 Persistent network configuration | `/etc/resolv.conf` | `dns` | `the-client-side` |
| 109.2 Persistent network configuration | `nmcli` | `interfaces-and-configuration` | `networkmanager` |
| 109.2 Persistent network configuration | `hostnamectl` | `interfaces-and-configuration` | `hostnames-and-local-names` |
| 109.2 Persistent network configuration | `ifup` | `interfaces-and-configuration` | `ifupdown-and-net-tools` |
| 109.2 Persistent network configuration | `ifdown` | `interfaces-and-configuration` | `ifupdown-and-net-tools` |
| 109.3 Basic network troubleshooting | `ip` | `interfaces-and-configuration` | `interfaces-with-ip` |
| 109.3 Basic network troubleshooting | `hostname` | `interfaces-and-configuration` | `hostnames-and-local-names` |
| 109.3 Basic network troubleshooting | `ss` | `interfaces-and-configuration` | `ifupdown-and-net-tools` |
| 109.3 Basic network troubleshooting | `ping` | `network-troubleshooting` | `reachability` |
| 109.3 Basic network troubleshooting | `ping6` | `network-troubleshooting` | `reachability` |
| 109.3 Basic network troubleshooting | `traceroute` | `network-troubleshooting` | `reachability` |
| 109.3 Basic network troubleshooting | `traceroute6` | `network-troubleshooting` | `reachability` |
| 109.3 Basic network troubleshooting | `tracepath` | `network-troubleshooting` | `reachability` |
| 109.3 Basic network troubleshooting | `tracepath6` | `network-troubleshooting` | `reachability` |
| 109.3 Basic network troubleshooting | `netcat` | `network-troubleshooting` | `testing-services-by-hand` |
| 109.3 Basic network troubleshooting | `ifconfig` | `interfaces-and-configuration` | `ifupdown-and-net-tools` |
| 109.3 Basic network troubleshooting | `netstat` | `interfaces-and-configuration` | `ifupdown-and-net-tools` |
| 109.3 Basic network troubleshooting | `route` | `interfaces-and-configuration` | `ifupdown-and-net-tools` |
| 109.4 Configure client side DNS | `/etc/hosts` | `interfaces-and-configuration` | `hostnames-and-local-names` |
| 109.4 Configure client side DNS | `/etc/resolv.conf` | `dns` | `the-client-side` |
| 109.4 Configure client side DNS | `/etc/nsswitch.conf` | `dns` | `the-client-side` |
| 109.4 Configure client side DNS | `host` | `dns` | `records` |
| 109.4 Configure client side DNS | `dig` | `dns` | `records` |
| 109.4 Configure client side DNS | `getent` | `network-troubleshooting` | `name-resolution-failures` |
| 110.1 Perform security administration tasks | `find` | `system-security` | `finding-risk` |
| 110.1 Perform security administration tasks | `passwd` | `users-and-permissions` | `managing-accounts` |
| 110.1 Perform security administration tasks | `fuser` | `inside-a-process` | `open-files` |
| 110.1 Perform security administration tasks | `lsof` | `system-security` | `finding-risk` |
| 110.1 Perform security administration tasks | `nmap` | `system-security` | `finding-risk` |
| 110.1 Perform security administration tasks | `chage` | `system-security` | `passwords-and-logins` |
| 110.1 Perform security administration tasks | `netstat` | `system-security` | `finding-risk` |
| 110.1 Perform security administration tasks | `sudo` | `users-and-permissions` | `sudo-and-su` |
| 110.1 Perform security administration tasks | `/etc/sudoers` | `users-and-permissions` | `sudo-and-su` |
| 110.1 Perform security administration tasks | `su` | `users-and-permissions` | `sudo-and-su` |
| 110.1 Perform security administration tasks | `usermod` | `users-and-permissions` | `managing-accounts` |
| 110.1 Perform security administration tasks | `ulimit` | `processes` | `resource-limits` |
| 110.1 Perform security administration tasks | `who, w, last` | `system-security` | `finding-risk` |
| 110.2 Setup host security | `/etc/nologin` | `system-security` | `passwords-and-logins` |
| 110.2 Setup host security | `/etc/passwd` | `users-and-permissions` | `users-and-groups` |
| 110.2 Setup host security | `/etc/shadow` | `users-and-permissions` | `users-and-groups` |
| 110.2 Setup host security | `/etc/xinetd.d/` | `system-security` | `unused-network-services` |
| 110.2 Setup host security | `/etc/xinetd.conf` | `system-security` | `unused-network-services` |
| 110.2 Setup host security | `systemd.socket` | `system-security` | `unused-network-services` |
| 110.2 Setup host security | `/etc/inittab` | `system-security` | `unused-network-services` |
| 110.2 Setup host security | `/etc/init.d/` | `system-security` | `unused-network-services` |
| 110.2 Setup host security | `/etc/hosts.allow` | `system-security` | `unused-network-services` |
| 110.2 Setup host security | `/etc/hosts.deny` | `system-security` | `unused-network-services` |
| 110.3 Securing data with encryption | `ssh` | `ssh` | `logging-in-with-keys` |
| 110.3 Securing data with encryption | `ssh-keygen` | `ssh` | `logging-in-with-keys` |
| 110.3 Securing data with encryption | `ssh-agent` | `ssh` | `agents-and-client-config` |
| 110.3 Securing data with encryption | `ssh-add` | `ssh` | `agents-and-client-config` |
| 110.3 Securing data with encryption | `~/.ssh/id_rsa and id_rsa.pub` | `ssh` | `logging-in-with-keys` |
| 110.3 Securing data with encryption | `~/.ssh/id_dsa and id_dsa.pub` | `ssh` | `logging-in-with-keys` |
| 110.3 Securing data with encryption | `~/.ssh/id_ecdsa and id_ecdsa.pub` | `ssh` | `logging-in-with-keys` |
| 110.3 Securing data with encryption | `~/.ssh/id_ed25519 and id_ed25519.pub` | `ssh` | `logging-in-with-keys` |
| 110.3 Securing data with encryption | `/etc/ssh/ssh_host_rsa_key and ssh_host_rsa_key.pub` | `ssh` | `host-keys` |
| 110.3 Securing data with encryption | `/etc/ssh/ssh_host_dsa_key and ssh_host_dsa_key.pub` | `ssh` | `host-keys` |
| 110.3 Securing data with encryption | `/etc/ssh/ssh_host_ecdsa_key and ssh_host_ecdsa_key.pub` | `ssh` | `host-keys` |
| 110.3 Securing data with encryption | `/etc/ssh/ssh_host_ed25519_key and ssh_host_ed25519_key.pub` | `ssh` | `host-keys` |
| 110.3 Securing data with encryption | `~/.ssh/authorized_keys` | `ssh` | `logging-in-with-keys` |
| 110.3 Securing data with encryption | `ssh_known_hosts` | `ssh` | `host-keys` |
| 110.3 Securing data with encryption | `gpg` | `cryptography` | `gpg-keys` |
| 110.3 Securing data with encryption | `gpg-agent` | `cryptography` | `gpg-keys` |
| 110.3 Securing data with encryption | `~/.gnupg/` | `cryptography` | `gpg-keys` |

### LPIC-2 4.5, exam 201

| Objective | Item | Module | Lesson |
| --- | --- | --- | --- |
| 200.1 Measure and Troubleshoot Resource Usage | `iostat` | `performance-and-capacity` | `disk-io` |
| 200.1 Measure and Troubleshoot Resource Usage | `iotop` | `performance-and-capacity` | `disk-io` |
| 200.1 Measure and Troubleshoot Resource Usage | `vmstat` | `performance-and-capacity` | `cpu` |
| 200.1 Measure and Troubleshoot Resource Usage | `netstat` | `network-troubleshooting` | `finding-what-is-slow` |
| 200.1 Measure and Troubleshoot Resource Usage | `ss` | `network-troubleshooting` | `finding-what-is-slow` |
| 200.1 Measure and Troubleshoot Resource Usage | `iptraf` | `network-troubleshooting` | `finding-what-is-slow` |
| 200.1 Measure and Troubleshoot Resource Usage | `pstree, ps` | `processes` | `what-a-process-is` |
| 200.1 Measure and Troubleshoot Resource Usage | `w` | `performance-and-capacity` | `load-and-pressure` |
| 200.1 Measure and Troubleshoot Resource Usage | `lsof` | `inside-a-process` | `open-files` |
| 200.1 Measure and Troubleshoot Resource Usage | `top` | `performance-and-capacity` | `cpu` |
| 200.1 Measure and Troubleshoot Resource Usage | `htop` | `processes` | `listing-processes` |
| 200.1 Measure and Troubleshoot Resource Usage | `uptime` | `performance-and-capacity` | `load-and-pressure` |
| 200.1 Measure and Troubleshoot Resource Usage | `sar` | `performance-and-capacity` | `history-with-sar` |
| 200.1 Measure and Troubleshoot Resource Usage | `swap` | `performance-and-capacity` | `memory-and-swap` |
| 200.1 Measure and Troubleshoot Resource Usage | `processes blocked on I/O` | `performance-and-capacity` | `disk-io` |
| 200.1 Measure and Troubleshoot Resource Usage | `blocks in` | `performance-and-capacity` | `disk-io` |
| 200.1 Measure and Troubleshoot Resource Usage | `blocks out` | `performance-and-capacity` | `disk-io` |
| 200.2 Predict Future Resource Needs | `diagnose` | `performance-and-capacity` | `capacity-planning` |
| 200.2 Predict Future Resource Needs | `predict growth` | `performance-and-capacity` | `capacity-planning` |
| 200.2 Predict Future Resource Needs | `resource exhaustion` | `performance-and-capacity` | `capacity-planning` |
| 201.1 Kernel components | `/usr/src/linux/` | `kernel-and-hardware` | `the-kernel` |
| 201.1 Kernel components | `/usr/src/linux/Documentation/` | `kernel-and-hardware` | `the-kernel` |
| 201.1 Kernel components | `zImage` | `kernel-and-hardware` | `the-kernel` |
| 201.1 Kernel components | `bzImage` | `kernel-and-hardware` | `the-kernel` |
| 201.1 Kernel components | `xz compression` | `files-and-directories` | `archives-and-compression` |
| 201.2 Compiling a Linux kernel | `mkinitrd` | `boot-and-recovery` | `the-initramfs` |
| 201.2 Compiling a Linux kernel | `mkinitramfs` | `boot-and-recovery` | `the-initramfs` |
| 201.2 Compiling a Linux kernel | `make` | `kernel-and-hardware` | `building-a-kernel` |
| 201.2 Compiling a Linux kernel | `make targets (all, config, xconfig, menuconfig, gconfig, oldconfig, mrproper, zImage, bzImage, modules, modules_install, rpm-pkg, binrpm-pkg, deb-pkg)` | `kernel-and-hardware` | `building-a-kernel` |
| 201.2 Compiling a Linux kernel | `gzip` | `files-and-directories` | `archives-and-compression` |
| 201.2 Compiling a Linux kernel | `bzip2` | `files-and-directories` | `archives-and-compression` |
| 201.2 Compiling a Linux kernel | `module tools` | `kernel-and-hardware` | `building-a-kernel` |
| 201.2 Compiling a Linux kernel | `/usr/src/linux/.config` | `kernel-and-hardware` | `building-a-kernel` |
| 201.2 Compiling a Linux kernel | `/lib/modules/kernel-version/` | `kernel-and-hardware` | `building-a-kernel` |
| 201.2 Compiling a Linux kernel | `depmod` | `kernel-and-hardware` | `kernel-modules` |
| 201.2 Compiling a Linux kernel | `dkms` | `kernel-and-hardware` | `building-a-kernel` |
| 201.3 Kernel runtime management and troubleshooting | `/lib/modules/kernel-version/modules.dep` | `kernel-and-hardware` | `kernel-modules` |
| 201.3 Kernel runtime management and troubleshooting | `module configuration files in /etc/` | `kernel-and-hardware` | `kernel-modules` |
| 201.3 Kernel runtime management and troubleshooting | `/proc/sys/kernel/` | `kernel-and-hardware` | `kernel-parameters` |
| 201.3 Kernel runtime management and troubleshooting | `/sbin/depmod` | `kernel-and-hardware` | `kernel-modules` |
| 201.3 Kernel runtime management and troubleshooting | `/sbin/rmmod` | `kernel-and-hardware` | `kernel-modules` |
| 201.3 Kernel runtime management and troubleshooting | `/sbin/modinfo` | `kernel-and-hardware` | `kernel-modules` |
| 201.3 Kernel runtime management and troubleshooting | `/bin/dmesg` | `logs` | `the-kernel-log` |
| 201.3 Kernel runtime management and troubleshooting | `/sbin/lspci` | `kernel-and-hardware` | `hardware-discovery` |
| 201.3 Kernel runtime management and troubleshooting | `/usr/bin/lsdev` | `kernel-and-hardware` | `hardware-discovery` |
| 201.3 Kernel runtime management and troubleshooting | `/sbin/lsmod` | `kernel-and-hardware` | `kernel-modules` |
| 201.3 Kernel runtime management and troubleshooting | `/sbin/modprobe` | `kernel-and-hardware` | `kernel-modules` |
| 201.3 Kernel runtime management and troubleshooting | `/sbin/insmod` | `kernel-and-hardware` | `kernel-modules` |
| 201.3 Kernel runtime management and troubleshooting | `/bin/uname` | `getting-started` | `what-linux-is` |
| 201.3 Kernel runtime management and troubleshooting | `/usr/bin/lsusb` | `kernel-and-hardware` | `hardware-discovery` |
| 201.3 Kernel runtime management and troubleshooting | `/etc/sysctl.conf, /etc/sysctl.d/` | `kernel-and-hardware` | `kernel-parameters` |
| 201.3 Kernel runtime management and troubleshooting | `/sbin/sysctl` | `kernel-and-hardware` | `kernel-parameters` |
| 201.3 Kernel runtime management and troubleshooting | `udevmonitor` | `kernel-and-hardware` | `devices-and-udev` |
| 201.3 Kernel runtime management and troubleshooting | `udevadm monitor` | `kernel-and-hardware` | `devices-and-udev` |
| 201.3 Kernel runtime management and troubleshooting | `/etc/udev/` | `kernel-and-hardware` | `devices-and-udev` |
| 202.1 Customizing system startup | `/usr/lib/systemd/` | `systemd` | `unit-files` |
| 202.1 Customizing system startup | `/etc/systemd/` | `systemd` | `unit-files` |
| 202.1 Customizing system startup | `/run/systemd/` | `systemd` | `unit-files` |
| 202.1 Customizing system startup | `systemctl` | `systemd` | `unit-files` |
| 202.1 Customizing system startup | `systemd-delta` | `systemd` | `overrides-and-drop-ins` |
| 202.1 Customizing system startup | `/etc/inittab` | `boot-and-recovery` | `sysv-init` |
| 202.1 Customizing system startup | `/etc/init.d/` | `boot-and-recovery` | `sysv-init` |
| 202.1 Customizing system startup | `/etc/rc.d/` | `boot-and-recovery` | `sysv-init` |
| 202.1 Customizing system startup | `chkconfig` | `boot-and-recovery` | `sysv-init` |
| 202.1 Customizing system startup | `update-rc.d` | `boot-and-recovery` | `sysv-init` |
| 202.1 Customizing system startup | `init and telinit` | `boot-and-recovery` | `sysv-init` |
| 202.2 System recovery | `mount` | `boot-and-recovery` | `recovering-a-system` |
| 202.2 System recovery | `fsck` | `boot-and-recovery` | `recovering-a-system` |
| 202.2 System recovery | `inittab, telinit and init with SysV init` | `boot-and-recovery` | `sysv-init` |
| 202.2 System recovery | `The contents of /boot/, /boot/grub/ and /boot/efi/` | `boot-and-recovery` | `grub` |
| 202.2 System recovery | `EFI System Partition (ESP)` | `boot-and-recovery` | `firmware-and-the-esp` |
| 202.2 System recovery | `GRUB` | `boot-and-recovery` | `grub` |
| 202.2 System recovery | `grub-install` | `boot-and-recovery` | `grub` |
| 202.2 System recovery | `efibootmgr` | `boot-and-recovery` | `firmware-and-the-esp` |
| 202.2 System recovery | `UEFI shell` | `boot-and-recovery` | `firmware-and-the-esp` |
| 202.2 System recovery | `initrd, initramfs` | `boot-and-recovery` | `the-initramfs` |
| 202.2 System recovery | `Master boot record` | `boot-and-recovery` | `grub` |
| 202.2 System recovery | `systemctl` | `boot-and-recovery` | `recovering-a-system` |
| 202.3 Alternate Bootloaders | `syslinux` | `boot-and-recovery` | `other-bootloaders` |
| 202.3 Alternate Bootloaders | `extlinux` | `boot-and-recovery` | `other-bootloaders` |
| 202.3 Alternate Bootloaders | `isolinux.bin` | `boot-and-recovery` | `other-bootloaders` |
| 202.3 Alternate Bootloaders | `isolinux.cfg` | `boot-and-recovery` | `other-bootloaders` |
| 202.3 Alternate Bootloaders | `isohdpfx.bin` | `boot-and-recovery` | `other-bootloaders` |
| 202.3 Alternate Bootloaders | `efiboot.img` | `boot-and-recovery` | `other-bootloaders` |
| 202.3 Alternate Bootloaders | `pxelinux.0` | `boot-and-recovery` | `other-bootloaders` |
| 202.3 Alternate Bootloaders | `pxelinux.cfg/` | `boot-and-recovery` | `other-bootloaders` |
| 202.3 Alternate Bootloaders | `uefi/shim.efi` | `boot-and-recovery` | `other-bootloaders` |
| 202.3 Alternate Bootloaders | `uefi/grubx64.efi` | `boot-and-recovery` | `other-bootloaders` |
| 203.1 Operating the Linux filesystem | `/etc/fstab` | `disks-and-filesystems` | `mounting` |
| 203.1 Operating the Linux filesystem | `/etc/mtab` | `disks-and-filesystems` | `mounting` |
| 203.1 Operating the Linux filesystem | `/proc/mounts` | `disks-and-filesystems` | `mounting` |
| 203.1 Operating the Linux filesystem | `mount and umount` | `disks-and-filesystems` | `mounting` |
| 203.1 Operating the Linux filesystem | `blkid` | `disks-and-filesystems` | `block-devices-and-partitions` |
| 203.1 Operating the Linux filesystem | `sync` | `disks-and-filesystems` | `mounting` |
| 203.1 Operating the Linux filesystem | `swapon` | `disks-and-filesystems` | `swap` |
| 203.1 Operating the Linux filesystem | `swapoff` | `disks-and-filesystems` | `swap` |
| 203.2 Maintaining a Linux filesystem | `mkfs (mkfs.*)` | `disks-and-filesystems` | `creating-filesystems` |
| 203.2 Maintaining a Linux filesystem | `mkswap` | `disks-and-filesystems` | `swap` |
| 203.2 Maintaining a Linux filesystem | `fsck (fsck.*)` | `disks-and-filesystems` | `checking-and-repairing` |
| 203.2 Maintaining a Linux filesystem | `tune2fs, dumpe2fs and debugfs` | `disks-and-filesystems` | `checking-and-repairing` |
| 203.2 Maintaining a Linux filesystem | `btrfs, btrfs-convert` | `disks-and-filesystems` | `creating-filesystems` |
| 203.2 Maintaining a Linux filesystem | `xfs_info, xfs_check, xfs_repair, xfsdump and xfsrestore` | `disks-and-filesystems` | `checking-and-repairing` |
| 203.2 Maintaining a Linux filesystem | `smartd, smartctl` | `disks-and-filesystems` | `checking-and-repairing` |
| 203.3 Creating and configuring filesystem options | `/etc/auto.master` | `file-sharing` | `nfs-clients` |
| 203.3 Creating and configuring filesystem options | `/etc/auto.[dir]` | `file-sharing` | `nfs-clients` |
| 203.3 Creating and configuring filesystem options | `mkisofs` | `backup-and-recovery` | `disk-images-and-dumps` |
| 203.3 Creating and configuring filesystem options | `cryptsetup` | `advanced-storage` | `encrypted-disks` |
| 204.1 Configuring RAID | `mdadm.conf` | `advanced-storage` | `software-raid` |
| 204.1 Configuring RAID | `mdadm` | `advanced-storage` | `software-raid` |
| 204.1 Configuring RAID | `/proc/mdstat` | `advanced-storage` | `software-raid` |
| 204.1 Configuring RAID | `partition type 0xFD` | `advanced-storage` | `software-raid` |
| 204.2 Adjusting Storage Device Access | `hdparm, sdparm` | `advanced-storage` | `tuning-storage-devices` |
| 204.2 Adjusting Storage Device Access | `nvme` | `advanced-storage` | `tuning-storage-devices` |
| 204.2 Adjusting Storage Device Access | `tune2fs` | `disks-and-filesystems` | `checking-and-repairing` |
| 204.2 Adjusting Storage Device Access | `fstrim` | `advanced-storage` | `tuning-storage-devices` |
| 204.2 Adjusting Storage Device Access | `sysctl` | `kernel-and-hardware` | `kernel-parameters` |
| 204.2 Adjusting Storage Device Access | `/dev/hd*, /dev/sd*, /dev/nvme*` | `advanced-storage` | `tuning-storage-devices` |
| 204.2 Adjusting Storage Device Access | `iscsiadm, scsi_id, iscsid and iscsid.conf` | `advanced-storage` | `iscsi` |
| 204.2 Adjusting Storage Device Access | `WWID, WWN, LUN numbers` | `advanced-storage` | `iscsi` |
| 204.3 Logical Volume Manager | `/sbin/pv*` | `advanced-storage` | `lvm` |
| 204.3 Logical Volume Manager | `/sbin/lv*` | `advanced-storage` | `lvm` |
| 204.3 Logical Volume Manager | `/sbin/vg*` | `advanced-storage` | `lvm` |
| 204.3 Logical Volume Manager | `mount` | `advanced-storage` | `lvm` |
| 204.3 Logical Volume Manager | `/dev/mapper/` | `advanced-storage` | `lvm` |
| 204.3 Logical Volume Manager | `lvm.conf` | `advanced-storage` | `lvm` |
| 205.1 Basic networking configuration | `ip` | `interfaces-and-configuration` | `interfaces-with-ip` |
| 205.1 Basic networking configuration | `ifconfig` | `interfaces-and-configuration` | `ifupdown-and-net-tools` |
| 205.1 Basic networking configuration | `route` | `interfaces-and-configuration` | `ifupdown-and-net-tools` |
| 205.1 Basic networking configuration | `arp` | `interfaces-and-configuration` | `ifupdown-and-net-tools` |
| 205.1 Basic networking configuration | `iw` | `virtual-networks` | `wireless` |
| 205.1 Basic networking configuration | `iwconfig` | `virtual-networks` | `wireless` |
| 205.1 Basic networking configuration | `iwlist` | `virtual-networks` | `wireless` |
| 205.2 Advanced Network Configuration | `ip` | `routing` | `the-routing-table` |
| 205.2 Advanced Network Configuration | `ifconfig` | `interfaces-and-configuration` | `ifupdown-and-net-tools` |
| 205.2 Advanced Network Configuration | `route` | `routing` | `the-routing-table` |
| 205.2 Advanced Network Configuration | `arp` | `addressing` | `arp-and-neighbor-discovery` |
| 205.2 Advanced Network Configuration | `ss` | `tcp-and-traffic` | `connection-states` |
| 205.2 Advanced Network Configuration | `netstat` | `interfaces-and-configuration` | `ifupdown-and-net-tools` |
| 205.2 Advanced Network Configuration | `lsof` | `inside-a-process` | `open-files` |
| 205.2 Advanced Network Configuration | `ping, ping6` | `network-troubleshooting` | `reachability` |
| 205.2 Advanced Network Configuration | `nc` | `network-troubleshooting` | `testing-services-by-hand` |
| 205.2 Advanced Network Configuration | `tcpdump` | `network-troubleshooting` | `packet-capture` |
| 205.2 Advanced Network Configuration | `nmap` | `network-troubleshooting` | `scanning-with-nmap` |
| 205.3 Troubleshooting network issues | `ip` | `interfaces-and-configuration` | `ifupdown-and-net-tools` |
| 205.3 Troubleshooting network issues | `ifconfig` | `interfaces-and-configuration` | `ifupdown-and-net-tools` |
| 205.3 Troubleshooting network issues | `route` | `interfaces-and-configuration` | `ifupdown-and-net-tools` |
| 205.3 Troubleshooting network issues | `ss` | `interfaces-and-configuration` | `ifupdown-and-net-tools` |
| 205.3 Troubleshooting network issues | `netstat` | `interfaces-and-configuration` | `ifupdown-and-net-tools` |
| 205.3 Troubleshooting network issues | `/etc/network/, /etc/sysconfig/network-scripts/` | `interfaces-and-configuration` | `ifupdown-and-net-tools` |
| 205.3 Troubleshooting network issues | `ping, ping6` | `network-troubleshooting` | `reachability` |
| 205.3 Troubleshooting network issues | `traceroute, traceroute6` | `network-troubleshooting` | `reachability` |
| 205.3 Troubleshooting network issues | `mtr` | `network-troubleshooting` | `reachability` |
| 205.3 Troubleshooting network issues | `hostname` | `interfaces-and-configuration` | `hostnames-and-local-names` |
| 205.3 Troubleshooting network issues | `System log files such as /var/log/syslog, /var/log/messages and the systemd journal` | `logs` | `syslog-and-rsyslog` |
| 205.3 Troubleshooting network issues | `dmesg` | `logs` | `the-kernel-log` |
| 205.3 Troubleshooting network issues | `/etc/resolv.conf` | `dns` | `the-client-side` |
| 205.3 Troubleshooting network issues | `/etc/hosts` | `network-troubleshooting` | `name-resolution-failures` |
| 205.3 Troubleshooting network issues | `/etc/hostname, /etc/HOSTNAME` | `interfaces-and-configuration` | `hostnames-and-local-names` |
| 205.3 Troubleshooting network issues | `/etc/hosts.allow, /etc/hosts.deny` | `system-security` | `unused-network-services` |
| 206.1 Make and install programs from source | `/usr/src/` | `software-and-packages` | `building-from-source` |
| 206.1 Make and install programs from source | `gunzip` | `software-and-packages` | `building-from-source` |
| 206.1 Make and install programs from source | `gzip` | `files-and-directories` | `archives-and-compression` |
| 206.1 Make and install programs from source | `bzip2` | `files-and-directories` | `archives-and-compression` |
| 206.1 Make and install programs from source | `xz` | `files-and-directories` | `archives-and-compression` |
| 206.1 Make and install programs from source | `tar` | `files-and-directories` | `archives-and-compression` |
| 206.1 Make and install programs from source | `configure` | `software-and-packages` | `building-from-source` |
| 206.1 Make and install programs from source | `make` | `software-and-packages` | `building-from-source` |
| 206.1 Make and install programs from source | `uname` | `getting-started` | `what-linux-is` |
| 206.1 Make and install programs from source | `install` | `software-and-packages` | `building-from-source` |
| 206.1 Make and install programs from source | `patch` | `software-and-packages` | `building-from-source` |
| 206.2 Backup operations | `/bin/sh` | `automation` | `a-real-script` |
| 206.2 Backup operations | `dd` | `backup-and-recovery` | `disk-images-and-dumps` |
| 206.2 Backup operations | `tar` | `backup-and-recovery` | `backups-with-tar` |
| 206.2 Backup operations | `/dev/st* and /dev/nst*` | `backup-and-recovery` | `backup-strategies` |
| 206.2 Backup operations | `mt` | `backup-and-recovery` | `backup-strategies` |
| 206.2 Backup operations | `rsync` | `backup-and-recovery` | `backups-with-rsync` |
| 206.3 Notify users on system-related issues | `/etc/issue` | `time-locales-and-desktops` | `notifying-users` |
| 206.3 Notify users on system-related issues | `/etc/issue.net` | `time-locales-and-desktops` | `notifying-users` |
| 206.3 Notify users on system-related issues | `/etc/motd` | `time-locales-and-desktops` | `notifying-users` |
| 206.3 Notify users on system-related issues | `wall` | `time-locales-and-desktops` | `notifying-users` |
| 206.3 Notify users on system-related issues | `shutdown` | `time-locales-and-desktops` | `notifying-users` |
| 206.3 Notify users on system-related issues | `systemctl` | `systemd` | `what-systemd-is` |

### LPIC-2 4.5, exam 202

| Objective | Item | Module | Lesson |
| --- | --- | --- | --- |
| 207.1 Basic DNS server configuration | `/etc/named.conf` | `dns` | `a-caching-resolver` |
| 207.1 Basic DNS server configuration | `/var/named/` | `dns` | `a-caching-resolver` |
| 207.1 Basic DNS server configuration | `rndc` | `dns` | `a-caching-resolver` |
| 207.1 Basic DNS server configuration | `named-checkconf` | `dns` | `a-caching-resolver` |
| 207.1 Basic DNS server configuration | `kill` | `dns` | `a-caching-resolver` |
| 207.1 Basic DNS server configuration | `host` | `dns` | `records` |
| 207.1 Basic DNS server configuration | `dig` | `dns` | `records` |
| 207.2 Create and maintain DNS zones | `/var/named/` | `dns` | `authoritative-zones` |
| 207.2 Create and maintain DNS zones | `zone file syntax` | `dns` | `authoritative-zones` |
| 207.2 Create and maintain DNS zones | `resource record formats` | `dns` | `records` |
| 207.2 Create and maintain DNS zones | `named-checkzone` | `dns` | `authoritative-zones` |
| 207.2 Create and maintain DNS zones | `named-compilezone` | `dns` | `authoritative-zones` |
| 207.2 Create and maintain DNS zones | `masterfile-format` | `dns` | `authoritative-zones` |
| 207.2 Create and maintain DNS zones | `dig` | `dns` | `records` |
| 207.2 Create and maintain DNS zones | `nslookup` | `dns` | `records` |
| 207.2 Create and maintain DNS zones | `host` | `dns` | `records` |
| 207.3 Securing a DNS server | `/etc/named.conf` | `dns` | `dnssec-and-hardening` |
| 207.3 Securing a DNS server | `/etc/passwd` | `dns` | `dnssec-and-hardening` |
| 207.3 Securing a DNS server | `DNSSEC` | `dns` | `dnssec-and-hardening` |
| 207.3 Securing a DNS server | `dnssec-keygen` | `dns` | `dnssec-and-hardening` |
| 207.3 Securing a DNS server | `dnssec-signzone` | `dns` | `dnssec-and-hardening` |
| 208.1 Basic Apache configuration | `access logs and error logs` | `web-servers-and-proxies` | `apache` |
| 208.1 Basic Apache configuration | `.htaccess` | `web-servers-and-proxies` | `apache-access-and-modules` |
| 208.1 Basic Apache configuration | `httpd.conf` | `web-servers-and-proxies` | `apache` |
| 208.1 Basic Apache configuration | `mod_auth_basic, mod_authz_host and mod_access_compat` | `web-servers-and-proxies` | `apache-access-and-modules` |
| 208.1 Basic Apache configuration | `htpasswd` | `web-servers-and-proxies` | `apache-access-and-modules` |
| 208.1 Basic Apache configuration | `AuthUserFile, AuthGroupFile` | `web-servers-and-proxies` | `apache-access-and-modules` |
| 208.1 Basic Apache configuration | `apachectl, apache2ctl` | `web-servers-and-proxies` | `apache` |
| 208.1 Basic Apache configuration | `httpd, apache2` | `web-servers-and-proxies` | `apache` |
| 208.2 Apache configuration for HTTPS | `Apache2 configuration files` | `tls-and-certificates` | `tls-on-web-servers` |
| 208.2 Apache configuration for HTTPS | `/etc/ssl/, /etc/pki/` | `tls-and-certificates` | `trust-stores` |
| 208.2 Apache configuration for HTTPS | `openssl, CA.pl` | `tls-and-certificates` | `a-certificate-authority` |
| 208.2 Apache configuration for HTTPS | `SSLEngine, SSLCertificateKeyFile, SSLCertificateFile` | `tls-and-certificates` | `tls-on-web-servers` |
| 208.2 Apache configuration for HTTPS | `SSLCACertificateFile, SSLCACertificatePath` | `tls-and-certificates` | `tls-on-web-servers` |
| 208.2 Apache configuration for HTTPS | `SSLProtocol, SSLCipherSuite, ServerTokens, ServerSignature, TraceEnable` | `tls-and-certificates` | `tls-on-web-servers` |
| 208.3 Implementing Squid as a caching proxy | `squid.conf` | `web-servers-and-proxies` | `caching-proxies-with-squid` |
| 208.3 Implementing Squid as a caching proxy | `acl` | `web-servers-and-proxies` | `caching-proxies-with-squid` |
| 208.3 Implementing Squid as a caching proxy | `http_access` | `web-servers-and-proxies` | `caching-proxies-with-squid` |
| 208.4 Implementing Nginx as a web server and a reverse proxy | `/etc/nginx/` | `web-servers-and-proxies` | `nginx` |
| 208.4 Implementing Nginx as a web server and a reverse proxy | `nginx` | `web-servers-and-proxies` | `nginx` |
| 209.1 Samba Server Configuration | `smbd, nmbd, winbindd` | `file-sharing` | `samba` |
| 209.1 Samba Server Configuration | `smbcontrol, smbstatus, testparm, smbpasswd, nmblookup` | `file-sharing` | `samba-in-depth` |
| 209.1 Samba Server Configuration | `samba-tool` | `file-sharing` | `samba-in-depth` |
| 209.1 Samba Server Configuration | `net` | `file-sharing` | `samba-in-depth` |
| 209.1 Samba Server Configuration | `smbclient` | `file-sharing` | `samba-in-depth` |
| 209.1 Samba Server Configuration | `mount.cifs` | `file-sharing` | `samba-in-depth` |
| 209.1 Samba Server Configuration | `/etc/samba/` | `file-sharing` | `samba` |
| 209.1 Samba Server Configuration | `/var/log/samba/` | `file-sharing` | `samba` |
| 209.2 NFS Server Configuration | `/etc/exports` | `file-sharing` | `an-nfs-server` |
| 209.2 NFS Server Configuration | `exportfs` | `file-sharing` | `an-nfs-server` |
| 209.2 NFS Server Configuration | `showmount` | `file-sharing` | `an-nfs-server` |
| 209.2 NFS Server Configuration | `nfsstat` | `file-sharing` | `nfs-clients` |
| 209.2 NFS Server Configuration | `/proc/mounts` | `file-sharing` | `nfs-clients` |
| 209.2 NFS Server Configuration | `/etc/fstab` | `file-sharing` | `nfs-clients` |
| 209.2 NFS Server Configuration | `rpcinfo` | `file-sharing` | `an-nfs-server` |
| 209.2 NFS Server Configuration | `mountd` | `file-sharing` | `an-nfs-server` |
| 209.2 NFS Server Configuration | `portmapper` | `file-sharing` | `an-nfs-server` |
| 210.1 DHCP configuration | `dhcpd.conf` | `dhcp-and-autoconfiguration` | `a-dhcp-server` |
| 210.1 DHCP configuration | `dhcpd.leases` | `dhcp-and-autoconfiguration` | `a-dhcp-server` |
| 210.1 DHCP configuration | `DHCP Log messages in syslog or systemd journal` | `dhcp-and-autoconfiguration` | `a-dhcp-server` |
| 210.1 DHCP configuration | `arp` | `addressing` | `arp-and-neighbor-discovery` |
| 210.1 DHCP configuration | `dhcpd` | `dhcp-and-autoconfiguration` | `a-dhcp-server` |
| 210.1 DHCP configuration | `radvd` | `dhcp-and-autoconfiguration` | `slaac-and-router-advertisements` |
| 210.1 DHCP configuration | `radvd.conf` | `dhcp-and-autoconfiguration` | `slaac-and-router-advertisements` |
| 210.2 PAM authentication | `/etc/pam.d/` | `system-security` | `pam` |
| 210.2 PAM authentication | `pam.conf` | `system-security` | `pam` |
| 210.2 PAM authentication | `nsswitch.conf` | `directory-services` | `logging-in-with-ldap` |
| 210.2 PAM authentication | `pam_unix, pam_cracklib, pam_limits, pam_listfile, pam_sss` | `system-security` | `pam` |
| 210.2 PAM authentication | `sssd.conf` | `directory-services` | `logging-in-with-ldap` |
| 210.3 LDAP client usage | `ldapsearch` | `directory-services` | `ldap-clients` |
| 210.3 LDAP client usage | `ldappasswd` | `directory-services` | `ldap-clients` |
| 210.3 LDAP client usage | `ldapadd` | `directory-services` | `ldap-clients` |
| 210.3 LDAP client usage | `ldapdelete` | `directory-services` | `ldap-clients` |
| 210.4 Configuring an OpenLDAP server | `slapd` | `directory-services` | `an-ldap-server` |
| 210.4 Configuring an OpenLDAP server | `slapd-config` | `directory-services` | `an-ldap-server` |
| 210.4 Configuring an OpenLDAP server | `LDIF` | `directory-services` | `ldap-concepts` |
| 210.4 Configuring an OpenLDAP server | `slapadd` | `directory-services` | `an-ldap-server` |
| 210.4 Configuring an OpenLDAP server | `slapcat` | `directory-services` | `an-ldap-server` |
| 210.4 Configuring an OpenLDAP server | `slapindex` | `directory-services` | `an-ldap-server` |
| 210.4 Configuring an OpenLDAP server | `/var/lib/ldap/` | `directory-services` | `an-ldap-server` |
| 210.4 Configuring an OpenLDAP server | `loglevel` | `directory-services` | `an-ldap-server` |
| 211.1 Using e-mail servers | `Configuration files and commands for postfix` | `email` | `postfix` |
| 211.1 Using e-mail servers | `/etc/postfix/` | `email` | `postfix` |
| 211.1 Using e-mail servers | `/var/spool/postfix/` | `email` | `postfix` |
| 211.1 Using e-mail servers | `sendmail emulation layer commands` | `email` | `postfix` |
| 211.1 Using e-mail servers | `/etc/aliases` | `email` | `postfix` |
| 211.1 Using e-mail servers | `mail-related logs in /var/log/` | `email` | `postfix` |
| 211.2 Managing E-Mail Delivery | `Conditions and comparison operators` | `email` | `delivery-and-filtering` |
| 211.2 Managing E-Mail Delivery | `keep, fileinto, redirect, reject, discard, stop` | `email` | `delivery-and-filtering` |
| 211.2 Managing E-Mail Delivery | `Dovecot vacation extension` | `email` | `delivery-and-filtering` |
| 211.3 Managing Mailbox Access | `/etc/dovecot/` | `email` | `imap-and-pop3` |
| 211.3 Managing Mailbox Access | `dovecot.conf` | `email` | `imap-and-pop3` |
| 211.3 Managing Mailbox Access | `doveconf` | `email` | `imap-and-pop3` |
| 211.3 Managing Mailbox Access | `doveadm` | `email` | `imap-and-pop3` |
| 212.1 Configuring a router | `/proc/sys/net/ipv4/` | `nat-and-routers` | `a-linux-router` |
| 212.1 Configuring a router | `/proc/sys/net/ipv6/` | `nat-and-routers` | `a-linux-router` |
| 212.1 Configuring a router | `/etc/services` | `how-networks-work` | `ports-and-sockets` |
| 212.1 Configuring a router | `iptables` | `firewalls` | `iptables` |
| 212.1 Configuring a router | `ip6tables` | `firewalls` | `iptables` |
| 212.2 Managing FTP servers | `vsftpd.conf` | `file-sharing` | `ftp-and-sftp` |
| 212.2 Managing FTP servers | `important Pure-FTPd command line options` | `file-sharing` | `ftp-and-sftp` |
| 212.3 Secure shell (SSH) | `ssh` | `ssh` | `logging-in-with-keys` |
| 212.3 Secure shell (SSH) | `sshd` | `ssh` | `the-ssh-server` |
| 212.3 Secure shell (SSH) | `/etc/ssh/sshd_config` | `ssh` | `the-ssh-server` |
| 212.3 Secure shell (SSH) | `/etc/ssh/` | `ssh` | `the-ssh-server` |
| 212.3 Secure shell (SSH) | `Private and public key files` | `ssh` | `logging-in-with-keys` |
| 212.3 Secure shell (SSH) | `PermitRootLogin, PubKeyAuthentication, AllowUsers, PasswordAuthentication, Protocol` | `ssh` | `the-ssh-server` |
| 212.4 Security tasks | `telnet` | `network-troubleshooting` | `testing-services-by-hand` |
| 212.4 Security tasks | `nmap` | `system-security` | `finding-risk` |
| 212.4 Security tasks | `fail2ban` | `firewalls` | `blocking-attacks` |
| 212.4 Security tasks | `nc` | `network-troubleshooting` | `testing-services-by-hand` |
| 212.4 Security tasks | `iptables` | `firewalls` | `iptables` |
| 212.5 OpenVPN | `/etc/openvpn/` | `tunnels-and-vpns` | `openvpn` |
| 212.5 OpenVPN | `openvpn` | `tunnels-and-vpns` | `openvpn` |

## Commands in the nodes

One row per package and destination, for the base image and the course's add-ons together.
"Out of scope" rows give the reason; the design explains each group.

| Package | Commands | Module or exclusion |
| --- | --- | --- |
| `?` | `docker-init` | out of scope: the init Docker mounts into every node; the Docker course teaches it |
| `?` | `initctl` `policy-rc.d` | out of scope: the sandbox's or the Ubuntu image's own stub, not a tool |
| `?` | `pebble` | `tls-and-certificates` |
| `acl` | `chacl` `getfacl` `setfacl` | `users-and-permissions` |
| `adduser` | `addgroup` `adduser` `delgroup` `deluser` | `users-and-permissions` |
| `aide` | `aide` | `system-security` |
| `anacron` | `anacron` | `automation` |
| `apt` | `apt` `apt-cache` `apt-cdrom` `apt-config` `apt-get` `apt-mark` | `software-and-packages` |
| `apt-utils` | `apt-extracttemplates` | out of scope: a packaging helper for package maintainers' scripts; building packages is a follow-up |
| `apt-utils` | `apt-ftparchive` | `software-and-packages` |
| `apt-utils` | `apt-sortpkgs` | out of scope: a repository maintainer's tool; building repositories is a follow-up |
| `at` | `at` `atd` `atq` `atrm` `batch` | `automation` |
| `attr` | `attr` `getfattr` `setfattr` | `users-and-permissions` |
| `base-files` | `locale-check` | `time-locales-and-desktops` |
| `base-passwd` | `update-passwd` | `users-and-permissions` |
| `bash` | `bash` `bashbug` `rbash` | `getting-started` |
| `bash` | `clear_console` | `editors-and-terminals` |
| `bash-completion` | `dh_bash-completion` | out of scope: a packaging helper for package maintainers' scripts; building packages is a follow-up |
| `bc` | `bc` | `scripting-basics` |
| `bind9-dnsutils` | `delv` `dig` `mdig` `nslookup` `nsupdate` | `dns` |
| `bind9-host` | `host` | `dns` |
| `binutils` | `addr2line` `c++filt` `nm` `objcopy` `objdump` `readelf` `size` `strings` `strip` | `inside-a-process` |
| `binutils` | `ar` `as` `ld` `ld.bfd` `ranlib` | `software-and-packages` |
| `binutils` | `elfedit` | out of scope: no task a working administrator does needs it |
| `binutils` | `gp-archive` `gp-collect-app` `gp-display-html` `gp-display-src` `gp-display-text` `gprof` `gprofng` `gprofng-archive` `gprofng-collect-app` `gprofng-display-html` `gprofng-display-src` `gprofng-display-text` `gprofng-gmon` | out of scope: a programmer's profiler for programs built for it; the course profiles with perf and BPF |
| `binutils-aarch64-linux-gnu` | `aarch64-linux-gnu-addr2line` `aarch64-linux-gnu-ar` `aarch64-linux-gnu-as` `aarch64-linux-gnu-c++filt` `aarch64-linux-gnu-elfedit` `aarch64-linux-gnu-gprof` `aarch64-linux-gnu-ld` `aarch64-linux-gnu-ld.bfd` `aarch64-linux-gnu-nm` `aarch64-linux-gnu-objcopy` `aarch64-linux-gnu-objdump` `aarch64-linux-gnu-ranlib` `aarch64-linux-gnu-readelf` `aarch64-linux-gnu-size` `aarch64-linux-gnu-strings` `aarch64-linux-gnu-strip` | out of scope: the same programs under the architecture's prefix or the compiler's version, for build scripts; the course runs them by their short names |
| `bridge-utils` | `brctl` | `virtual-networks` |
| `bsdextrautils` | `col` `colcrt` `colrm` `column` `hd` `hexdump` `look` `rev` `ul` | `text-processing` |
| `bsdutils` | `renice` | `processes` |
| `bsdutils` | `script` `scriptlive` `scriptreplay` | `editors-and-terminals` |
| `bsdutils` | `wall` | `boot-and-recovery` |
| `busybox-static` | `busybox` `static-sh` | `isolation-from-scratch` |
| `bzip2` | `bunzip2` `bzcat` `bzcmp` `bzdiff` `bzegrep` `bzexe` `bzfgrep` `bzgrep` `bzip2` `bzip2recover` `bzless` `bzmore` | `files-and-directories` |
| `ca-certificates` | `update-ca-certificates` | `tls-and-certificates` |
| `chrony` | `chronyc` `chronyd` | `time-locales-and-desktops` |
| `conntrack` | `conntrack` | `firewalls` |
| `coreutils-from-gnu` | `[` `env` `expr` `factor` `false` `printenv` `printf` `seq` `sleep` `test` `true` `yes` | `scripting-basics` |
| `coreutils-from-gnu` | `arch` `hostid` `mknod` | `kernel-and-hardware` |
| `coreutils-from-gnu` | `b2sum` `cksum` `sha1sum` `sha224sum` `sha384sum` `shred` `sum` | `cryptography` |
| `coreutils-from-gnu` | `base32` `base64` `basenc` `csplit` `cut` `expand` `fmt` `fold` `join` `md5sum` `nl` `numfmt` `od` `paste` `pr` `sha256sum` `sha512sum` `shuf` `sort` `split` `stdbuf` `tac` `tee` `tr` `tsort` `unexpand` `uniq` `wc` | `text-processing` |
| `coreutils-from-gnu` | `basename` `comm` `dir` `dirname` `install` `link` `ln` `readlink` `realpath` `stat` `truncate` `unlink` `vdir` | `files-and-directories` |
| `coreutils-from-gnu` | `cat` `cp` `echo` `head` `ls` `mkdir` `mv` `pwd` `rm` `rmdir` `tail` `touch` `uname` | `getting-started` |
| `coreutils-from-gnu` | `chcon` `runcon` | `system-security` |
| `coreutils-from-gnu` | `chgrp` `chmod` `chown` `groups` `id` `logname` `pinky` `users` `who` `whoami` | `users-and-permissions` |
| `coreutils-from-gnu` | `chroot` | `isolation-from-scratch` |
| `coreutils-from-gnu` | `date` | `time-locales-and-desktops` |
| `coreutils-from-gnu` | `dd` | `backup-and-recovery` |
| `coreutils-from-gnu` | `df` `du` `sync` | `disks-and-filesystems` |
| `coreutils-from-gnu` | `dircolors` | `the-command-line` |
| `coreutils-from-gnu` | `mkfifo` | `inside-a-process` |
| `coreutils-from-gnu` | `mktemp` `pathchk` `timeout` | `scripting-in-depth` |
| `coreutils-from-gnu` | `nice` `nohup` | `processes` |
| `coreutils-from-gnu` | `nproc` | `performance-and-capacity` |
| `coreutils-from-gnu` | `ptx` | out of scope: no task a working administrator does needs it |
| `coreutils-from-gnu` | `stty` `tty` | `editors-and-terminals` |
| `cpio` | `cpio` | `files-and-directories` |
| `cpio` | `mt` `mt-gnu` | `backup-and-recovery` |
| `cpp` | `cpp` | `software-and-packages` |
| `cpp-15` | `cpp-15` | out of scope: the same programs under the architecture's prefix or the compiler's version, for build scripts; the course runs them by their short names |
| `cpp-15-aarch64-linux-gnu` | `aarch64-linux-gnu-cpp-15` | out of scope: the same programs under the architecture's prefix or the compiler's version, for build scripts; the course runs them by their short names |
| `cpp-aarch64-linux-gnu` | `aarch64-linux-gnu-cpp` | out of scope: the same programs under the architecture's prefix or the compiler's version, for build scripts; the course runs them by their short names |
| `cron` | `cron` `crontab` | `automation` |
| `cups` | `cupsfilter` | `time-locales-and-desktops` |
| `cups-bsd` | `lpc` `lpq` `lpr` `lprm` | `time-locales-and-desktops` |
| `cups-client` | `cancel` `cupsaccept` `cupsctl` `cupsdisable` `cupsenable` `cupsreject` `lp` `lpadmin` `lpinfo` `lpmove` `lpoptions` `lpstat` | `time-locales-and-desktops` |
| `cups-client` | `cupstestppd` | out of scope: for PPD driver files, which CUPS has deprecated in favour of driverless printing |
| `cups-daemon` | `cupsd` | `time-locales-and-desktops` |
| `cups-filters` | `driverless-fax` `foomatic-rip` | out of scope: a filter CUPS runs itself while it prints, not a tool |
| `cups-filters-core-drivers` | `driverless` | `time-locales-and-desktops` |
| `cups-ipp-utils` | `ippevepcl` `ippeveps` | out of scope: a filter CUPS runs itself while it prints, not a tool |
| `cups-ipp-utils` | `ippeveprinter` `ippfind` `ipptool` | `time-locales-and-desktops` |
| `cups-ppdc` | `ppdc` `ppdhtml` `ppdi` `ppdmerge` `ppdpo` | out of scope: for PPD driver files, which CUPS has deprecated in favour of driverless printing |
| `curl` | `curl` `wcurl` | `network-troubleshooting` |
| `dash` | `dash` `sh` | `scripting-in-depth` |
| `dbus-bin` | `dbus-cleanup-sockets` `dbus-update-activation-environment` | out of scope: plumbing a desktop session's start-up runs, not a tool |
| `dbus-bin` | `dbus-monitor` `dbus-send` `dbus-uuidgen` | `kernel-and-hardware` |
| `dbus-daemon` | `dbus-daemon` `dbus-run-session` | `kernel-and-hardware` |
| `dbus-x11` | `dbus-launch` | out of scope: plumbing a desktop session's start-up runs, not a tool |
| `debconf` | `debconf` `debconf-apt-progress` `debconf-communicate` `debconf-copydb` `debconf-escape` `debconf-set-selections` `debconf-show` `dpkg-preconfigure` `dpkg-reconfigure` | `software-and-packages` |
| `debianutils` | `add-shell` `remove-shell` `update-shells` | `users-and-permissions` |
| `debianutils` | `installkernel` | `kernel-and-hardware` |
| `debianutils` | `ischroot` | `isolation-from-scratch` |
| `debianutils` | `run-parts` | `automation` |
| `debianutils` | `savelog` | `logs` |
| `debianutils` | `tempfile` | `scripting-in-depth` |
| `debianutils` | `which` `which.debianutils` | `files-and-directories` |
| `debugedit` | `debugedit` `debugedit-classify-ar` `find-debuginfo` `sepdebugcrcfix` | out of scope: a packaging helper for package maintainers' scripts; building packages is a follow-up |
| `diffutils` | `cmp` `diff` `diff3` `sdiff` | `files-and-directories` |
| `dirmngr` | `dirmngr` `dirmngr-client` | `cryptography` |
| `dpkg` | `dpkg` `dpkg-deb` `dpkg-divert` `dpkg-query` `dpkg-split` `dpkg-statoverride` `update-alternatives` | `software-and-packages` |
| `dpkg` | `dpkg-maintscript-helper` `dpkg-realpath` `dpkg-trigger` | out of scope: a packaging helper for package maintainers' scripts; building packages is a follow-up |
| `dpkg` | `start-stop-daemon` | `boot-and-recovery` |
| `e2fsprogs` | `badblocks` `debugfs` `dumpe2fs` `e2freefrag` `e2fsck` `e2label` `e2undo` `e4defrag` `filefrag` `fsck.ext2` `fsck.ext3` `fsck.ext4` `mke2fs` `mkfs.ext2` `mkfs.ext3` `mkfs.ext4` `mklost+found` `tune2fs` | `disks-and-filesystems` |
| `e2fsprogs` | `chattr` `lsattr` | `users-and-permissions` |
| `e2fsprogs` | `e2image` | `backup-and-recovery` |
| `e2fsprogs` | `e2mmpstatus` `e2scrub` `e2scrub_all` `e4crypt` `resize2fs` | `advanced-storage` |
| `ethtool` | `ethtool` | `interfaces-and-configuration` |
| `file` | `file` | `getting-started` |
| `findutils` | `find` | `files-and-directories` |
| `findutils` | `xargs` | `text-processing` |
| `fio` | `fio` | `performance-and-capacity` |
| `fio` | `fio-btrace2fio` `fio-dedupe` `fio-genzipf` `fio-verify-state` `fio2gnuplot` `fio_generate_plots` `fio_jsonplus_clat2csv` `genfio` | out of scope: fio's helpers for replaying traces and plotting results; the course reads fio's own report |
| `frr` | `mtracebis` | out of scope: multicast routing, which no lesson builds |
| `frr` | `vtysh` | `routing` |
| `gawk` | `awk` `gawk` `nawk` | `patterns-and-structured-text` |
| `gawk` | `gawkbug` | out of scope: no task a working administrator does needs it |
| `gcc` | `c89` `c89-gcc` `c99` `c99-gcc` `gcc` | `software-and-packages` |
| `gcc` | `gcc-ar` `gcc-nm` `gcc-ranlib` `gcov` `gcov-dump` `gcov-tool` `lto-dump` | out of scope: a programmer's tool for test coverage or link-time optimisation; a programming course teaches it |
| `gcc-15` | `gcc-15` `gcc-ar-15` `gcc-nm-15` `gcc-ranlib-15` `gcov-15` `gcov-dump-15` `gcov-tool-15` `lto-dump-15` | out of scope: the same programs under the architecture's prefix or the compiler's version, for build scripts; the course runs them by their short names |
| `gcc-15-aarch64-linux-gnu` | `aarch64-linux-gnu-gcc-15` `aarch64-linux-gnu-gcc-ar-15` `aarch64-linux-gnu-gcc-nm-15` `aarch64-linux-gnu-gcc-ranlib-15` `aarch64-linux-gnu-gcov-15` `aarch64-linux-gnu-gcov-dump-15` `aarch64-linux-gnu-gcov-tool-15` `aarch64-linux-gnu-lto-dump-15` | out of scope: the same programs under the architecture's prefix or the compiler's version, for build scripts; the course runs them by their short names |
| `gcc-15-aarch64-linux-gnu` | `cc` | `software-and-packages` |
| `gcc-aarch64-linux-gnu` | `aarch64-linux-gnu-gcc` `aarch64-linux-gnu-gcc-ar` `aarch64-linux-gnu-gcc-nm` `aarch64-linux-gnu-gcc-ranlib` `aarch64-linux-gnu-gcov` `aarch64-linux-gnu-gcov-dump` `aarch64-linux-gnu-gcov-tool` `aarch64-linux-gnu-lto-dump` | out of scope: the same programs under the architecture's prefix or the compiler's version, for build scripts; the course runs them by their short names |
| `gdb` | `aarch64-linux-gnu-run` `gdb-add-index` | out of scope: no task a working administrator does needs it |
| `gdb` | `gcore` `gdb` `gdbtui` `gstack` | `inside-a-process` |
| `ghostscript` | `dvipdf` `eps2eps` `gsbj` `gsdj` `gsdj500` `gslj` `gslp` `gsnd` `pdf2dsc` `pf2afm` `pfbtopfa` `pphs` `printafm` `ps2ascii` `ps2epsi` `ps2pdf12` `ps2pdf13` `ps2pdf14` `ps2pdfwr` `ps2ps` `ps2ps2` `ps2txt` | out of scope: Ghostscript's scripts for one format or printer each; the printing lesson converts with gs, ps2pdf and pdf2ps |
| `ghostscript` | `ghostscript` `gs` `pdf2ps` `ps2pdf` | `time-locales-and-desktops` |
| `ghostscript` | `update-gsfontmap` | out of scope: keeps Ghostscript's font map up to date for packages' install scripts, not a tool a user runs |
| `git` | `git` `git-receive-pack` `git-shell` `git-upload-archive` `git-upload-pack` `scalar` | out of scope: taught by the Git course |
| `gpg` | `gpg` | `cryptography` |
| `gpg-agent` | `gpg-agent` | `cryptography` |
| `gpgconf` | `gpg-connect-agent` `gpgconf` | `cryptography` |
| `gpgsm` | `gpgsm` | `cryptography` |
| `gpgv` | `gpgv` | `cryptography` |
| `grep` | `egrep` `fgrep` `grep` `rgrep` | `patterns-and-structured-text` |
| `groff-base` | `eqn` `geqn` `gpic` `groff` `grog` `grops` `grotty` `gtbl` `neqn` `nroff` `pic` `preconv` `soelim` `tbl` `troff` | out of scope: the typesetter man pages are rendered with; the course reads manuals, it does not write them |
| `gzip` | `gunzip` `gzexe` `gzip` `uncompress` `zcat` `zcmp` `zdiff` `zegrep` `zfgrep` `zforce` `zgrep` `zless` `zmore` `znew` | `files-and-directories` |
| `hostname` | `dnsdomainname` `domainname` `hostname` `nisdomainname` `ypdomainname` | `interfaces-and-configuration` |
| `htop` | `htop` | `processes` |
| `ifupdown` | `ifdown` `ifquery` `ifup` | `interfaces-and-configuration` |
| `inetutils-telnet` | `inetutils-telnet` `telnet` | `network-troubleshooting` |
| `info` | `info` `infobrowser` | `getting-started` |
| `init-system-helpers` | `deb-systemd-helper` `deb-systemd-invoke` | out of scope: a packaging helper for package maintainers' scripts; building packages is a follow-up |
| `init-system-helpers` | `invoke-rc.d` `service` `update-rc.d` | `boot-and-recovery` |
| `install-info` | `ginstall-info` `install-info` `update-info-dir` | out of scope: keeps the Info directory up to date for packages' install scripts, not a tool a user runs |
| `iotop-c` | `iotop` `iotop-c` | `performance-and-capacity` |
| `ipcalc` | `ipcalc` | `addressing` |
| `iperf3` | `iperf3` | `tcp-and-traffic` |
| `iproute2` | `arpd` `dcb` `devlink` `dpll` `genl` `netshaper` `rdma` `tipc` `vdpa` | out of scope: drives hardware no node or VM has |
| `iproute2` | `bridge` | `virtual-networks` |
| `iproute2` | `ctstat` | `nat-and-routers` |
| `iproute2` | `ip` `lnstat` `nstat` `rtacct` `rtstat` | `interfaces-and-configuration` |
| `iproute2` | `routel` `rtmon` | `routing` |
| `iproute2` | `ss` | `how-networks-work` |
| `iproute2` | `tc` | `tcp-and-traffic` |
| `iptables` | `arptables` `arptables-nft` `arptables-nft-restore` `arptables-nft-save` `arptables-restore` `arptables-save` `arptables-translate` `ebtables` `ebtables-nft` `ebtables-nft-restore` `ebtables-nft-save` `ebtables-restore` `ebtables-save` `ebtables-translate` | out of scope: nftables' arp and bridge tables filter what they filtered; the course filters with nftables and iptables |
| `iptables` | `ip6tables` `ip6tables-apply` `ip6tables-legacy` `ip6tables-legacy-restore` `ip6tables-legacy-save` `ip6tables-nft` `ip6tables-nft-restore` `ip6tables-nft-save` `ip6tables-restore` `ip6tables-restore-translate` `ip6tables-save` `ip6tables-translate` `iptables` `iptables-apply` `iptables-legacy` `iptables-legacy-restore` `iptables-legacy-save` `iptables-nft` `iptables-nft-restore` `iptables-nft-save` `iptables-restore` `iptables-restore-translate` `iptables-save` `iptables-translate` `xtables-monitor` | `firewalls` |
| `iptables` | `iptables-xml` `nfnl_osf` | out of scope: no task a working administrator does needs it |
| `iptables` | `xtables-legacy-multi` `xtables-nft-multi` | out of scope: the one program the iptables names run as |
| `iptraf-ng` | `iptraf` `iptraf-ng` | `network-troubleshooting` |
| `iputils-arping` | `arping` | `addressing` |
| `iputils-ping` | `ping` `ping4` `ping6` | `network-troubleshooting` |
| `iputils-tracepath` | `tracepath` | `tcp-and-traffic` |
| `ipvsadm` | `ipvsadm` `ipvsadm-restore` `ipvsadm-save` | `nat-and-routers` |
| `jq` | `jq` | `patterns-and-structured-text` |
| `lastlog2` | `lastlog2` | `logs` |
| `less` | `less` `lessecho` `lessfile` `lesskey` `lesspipe` `pager` | `text-processing` |
| `libc-bin` | `getconf` | `scripting-in-depth` |
| `libc-bin` | `getent` | `users-and-permissions` |
| `libc-bin` | `iconv` `iconvconfig` | `text-processing` |
| `libc-bin` | `ld.so` `ldconfig` `ldd` `pldd` | `inside-a-process` |
| `libc-bin` | `locale` `localedef` `tzselect` `zdump` `zic` | `time-locales-and-desktops` |
| `libc-dev-bin` | `gencat` | out of scope: no task a working administrator does needs it |
| `libcap2-bin` | `capsh` `getcap` `getpcaps` `setcap` | `isolation-from-scratch` |
| `libpam-modules-bin` | `faillock` `pam_extrausers_chkpwd` `pam_extrausers_update` `pam_namespace_helper` `pam_timestamp_check` `pwhistory_helper` `unix_chkpwd` `unix_update` | `system-security` |
| `libpam-modules-bin` | `mkhomedir_helper` | `directory-services` |
| `libpam-runtime` | `pam-auth-update` `pam_getenv` | `system-security` |
| `libperl5.40` | `cpan5.40-aarch64-linux-gnu` `perl5.40-aarch64-linux-gnu` | out of scope: a language runtime or its tooling; the course scripts in Bash, awk and sed |
| `locales` | `locale-gen` `update-locale` `validlocale` | `time-locales-and-desktops` |
| `login` | `login` `nologin` | `system-security` |
| `logrotate` | `logrotate` | `logs` |
| `logsave` | `logsave` | `logs` |
| `lsof` | `lsof` | `inside-a-process` |
| `make` | `gmake` `make` | `software-and-packages` |
| `make` | `make-first-existing-target` | out of scope: no task a working administrator does needs it |
| `man-db` | `accessdb` `apropos` `catman` `lexgrog` `man` `man-recode` `mandb` `manpath` `whatis` | `getting-started` |
| `mawk` | `mawk` | `patterns-and-structured-text` |
| `mount` | `losetup` `mount` `swapoff` `swapon` `umount` | `disks-and-filesystems` |
| `mtr-tiny` | `mtr` | `network-troubleshooting` |
| `mtr-tiny` | `mtr-packet` | out of scope: the helper mtr runs to send its probes |
| `nano` | `editor` `nano` `pico` `rnano` | `editors-and-terminals` |
| `ncat` | `ncat` | `network-troubleshooting` |
| `ncurses-bin` | `captoinfo` `clear` `infocmp` `infotocap` `reset` `tabs` `tic` `toe` `tput` `tset` | `editors-and-terminals` |
| `ndisc6` | `addr2name` `dnssort` `name2addr` `tcpspray.ndisc6` `tcpspray6` `tcptraceroute6` | out of scope: no task a working administrator does needs it |
| `ndisc6` | `ndisc6` `rdisc6` | `addressing` |
| `ndisc6` | `rltraceroute6` `tracert6` | out of scope: other names for the traceroute6 the reachability lesson runs |
| `ndisc6` | `traceroute6` | `network-troubleshooting` |
| `neovim` | `nvim` | `editors-and-terminals` |
| `net-tools` | `arp` `ifconfig` `route` | `interfaces-and-configuration` |
| `net-tools` | `ipmaddr` `iptunnel` `nameif` `rarp` | out of scope: `ip maddr`, `ip tunnel` and udev's link files do their work, and RARP went with BOOTP |
| `net-tools` | `mii-tool` `plipconfig` `slattach` | out of scope: drives hardware no node or VM has |
| `net-tools` | `netstat` | `system-security` |
| `netcat-openbsd` | `nc` `nc.openbsd` `netcat` | `how-networks-work` |
| `netplan.io` | `netplan` | `interfaces-and-configuration` |
| `network-manager` | `NetworkManager` `nm-online` `nmcli` | `interfaces-and-configuration` |
| `network-manager` | `nmtui` `nmtui-connect` `nmtui-edit` `nmtui-hostname` | out of scope: a full-screen menu over what nmcli does; the lesson types nmcli |
| `nftables` | `nft` | `firewalls` |
| `nmap` | `nmap` | `system-security` |
| `nmap` | `nping` | out of scope: no task a working administrator does needs it |
| `openssh-client` | `scp` `sftp` `ssh` `ssh-add` `ssh-agent` `ssh-argv0` `ssh-copy-id` `ssh-keygen` `ssh-keyscan` | `ssh` |
| `openssh-server` | `sshd` | `ssh` |
| `openssl` | `c_rehash` `openssl` | `tls-and-certificates` |
| `passwd` | `chage` `expiry` | `system-security` |
| `passwd` | `chfn` `chgpasswd` `chpasswd` `chsh` `gpasswd` `groupadd` `groupdel` `groupmod` `grpck` `grpconv` `grpunconv` `newusers` `passwd` `pwck` `pwconv` `pwunconv` `shadowconfig` `useradd` `userdel` `usermod` `vigr` `vipw` | `users-and-permissions` |
| `patch` | `patch` | `files-and-directories` |
| `perl` | `corelist` `cpan` `enc2xs` `encguess` `h2ph` `h2xs` `instmodsh` `json_pp` `libnetcfg` `perlbug` `perldoc` `perlivp` `perlthanks` `piconv` `pl2pm` `pod2html` `pod2man` `pod2text` `pod2usage` `podchecker` `prove` `ptar` `ptardiff` `ptargrep` `shasum` `splain` `streamzip` `xsubpp` `zipdetails` | out of scope: a language runtime or its tooling; the course scripts in Bash, awk and sed |
| `perl-base` | `perl` `perl5.40.1` | out of scope: a language runtime or its tooling; the course scripts in Bash, awk and sed |
| `pinentry-curses` | `pinentry` `pinentry-curses` | `cryptography` |
| `plocate` | `locate` `plocate` `plocate-build` `updatedb` `updatedb.plocate` | `files-and-directories` |
| `poppler-utils` | `pdfattach` `pdfdetach` `pdffonts` `pdfimages` `pdfinfo` `pdfseparate` `pdfsig` `pdftocairo` `pdftohtml` `pdftoppm` `pdftops` `pdftotext` `pdfunite` | out of scope: the PDF tools CUPS's filters use; the course prints PDFs, it does not take them apart |
| `procps` | `free` `slabtop` `tload` `uptime` `vmstat` `w` | `performance-and-capacity` |
| `procps` | `kill` `pgrep` `pidwait` `pkill` `ps` `pwdx` `skill` `snice` `top` | `processes` |
| `procps` | `pmap` | `inside-a-process` |
| `procps` | `sysctl` | `kernel-and-hardware` |
| `procps` | `watch` | `text-processing` |
| `psmisc` | `fuser` `peekfd` `prtstat` `pslog` | `inside-a-process` |
| `psmisc` | `killall` `pstree` `pstree.x11` | `processes` |
| `python3` | `pdb3` `pydoc3` `pygettext3` | out of scope: a language runtime or its tooling; the course scripts in Bash, awk and sed |
| `python3-minimal` | `py3clean` `py3compile` `py3versions` `python3` | out of scope: a language runtime or its tooling; the course scripts in Bash, awk and sed |
| `python3.14` | `pdb3.14` `pydoc3.14` `pygettext3.14` | out of scope: a language runtime or its tooling; the course scripts in Bash, awk and sed |
| `python3.14-minimal` | `python3.14` | out of scope: a language runtime or its tooling; the course scripts in Bash, awk and sed |
| `restic` | `restic` | `backup-and-recovery` |
| `rpcsvc-proto` | `rpcgen` | out of scope: a programmer's tool that writes the C code of an RPC service; a programming course teaches it |
| `rpm` | `gendiff` `rpmbuild` `rpmsign` `rpmspec` | out of scope: a packaging helper for package maintainers' scripts; building packages is a follow-up |
| `rpm` | `rpm` `rpmdb` `rpmkeys` `rpmquery` `rpmverify` | `software-and-packages` |
| `rpm` | `rpmgraph` `rpmlua` `rpmsort` | out of scope: no task a working administrator does needs it |
| `rpm2cpio` | `rpm2archive` `rpm2cpio` | `software-and-packages` |
| `rsync` | `rrsync` `rsync` `rsync-ssl` | `backup-and-recovery` |
| `rsyslog` | `rsyslogd` | `logs` |
| `screen` | `screen` | `editors-and-terminals` |
| `sed` | `sed` | `patterns-and-structured-text` |
| `sensible-utils` | `select-editor` `sensible-browser` `sensible-editor` `sensible-pager` `sensible-terminal` | `editors-and-terminals` |
| `shellcheck` | `shellcheck` | `scripting-in-depth` |
| `socat` | `filan` `procan` `socat-broker.sh` `socat-chain.sh` `socat-mux.sh` `socat1` | out of scope: the file socat runs as, and its debugging helpers and example scripts |
| `socat` | `socat` | `network-troubleshooting` |
| `ssl-cert` | `make-ssl-cert` | out of scope: makes the snakeoil certificate for packages' install scripts, not a tool a user runs |
| `strace` | `strace` `strace-log-merge` | `inside-a-process` |
| `sudo` | `cvtsudoers.ws` `sudo` `sudo.ws` `sudoedit` `sudoreplay.ws` `visudo` `visudo.ws` | `users-and-permissions` |
| `sudo` | `sudo_logsrvd` `sudo_sendlog.ws` | out of scope: no task a working administrator does needs it |
| `suricata` | `suricata` `suricatactl` `suricatasc` | `system-security` |
| `sysstat` | `cifsiostat` | `file-sharing` |
| `sysstat` | `iostat` `mpstat` `pidstat` `sadf` `sar` `sar.sysstat` | `performance-and-capacity` |
| `sysstat` | `tapestat` | out of scope: drives hardware no node or VM has |
| `systemd` | `busctl` `kernel-install` `systemd-detect-virt` `systemd-firstboot` `systemd-id128` `systemd-machine-id-setup` | `kernel-and-hardware` |
| `systemd` | `hostnamectl` `networkctl` | `interfaces-and-configuration` |
| `systemd` | `journalctl` `loginctl` | `logs` |
| `systemd` | `localectl` `timedatectl` | `time-locales-and-desktops` |
| `systemd` | `run0` `systemd-pty-forward` | `users-and-permissions` |
| `systemd` | `systemctl` `systemd-analyze` `systemd-cgls` `systemd-cgtop` `systemd-delta` `systemd-escape` `systemd-notify` `systemd-path` `systemd-run` `systemd-socket-activate` `systemd-sysusers` `systemd-tmpfiles` `varlinkctl` | `systemd` |
| `systemd` | `systemd-ac-power` | out of scope: drives hardware no node or VM has |
| `systemd` | `systemd-ask-password` `systemd-tty-ask-password-agent` | `advanced-storage` |
| `systemd` | `systemd-cat` | `automation` |
| `systemd` | `systemd-confext` `systemd-mute-console` `systemd-stdio-bridge` `systemd-sysext` `systemd-vpick` | out of scope: serves image-based systems; a follow-up course |
| `systemd` | `systemd-creds` | `cryptography` |
| `systemd` | `systemd-inhibit` | `boot-and-recovery` |
| `systemd` | `systemd-mount` `systemd-umount` | `disks-and-filesystems` |
| `systemd-container` | `importctl` `mount.ddi` `portablectl` `systemd-dissect` `systemd-vmspawn` | out of scope: serves image-based systems; a follow-up course |
| `systemd-container` | `machinectl` `systemd-nspawn` | `isolation-from-scratch` |
| `systemd-sysv` | `halt` `init` `poweroff` `reboot` `shutdown` | `boot-and-recovery` |
| `sysvinit-utils` | `fstab-decode` | `disks-and-filesystems` |
| `sysvinit-utils` | `killall5` | `boot-and-recovery` |
| `sysvinit-utils` | `pidof` | `processes` |
| `tar` | `rmt` `rmt-tar` `tarcat` | `backup-and-recovery` |
| `tar` | `tar` | `files-and-directories` |
| `tcpdump` | `tcpdump` | `how-networks-work` |
| `tmux` | `tmux` | `editors-and-terminals` |
| `traceroute` | `lft` `lft.db` `tcptraceroute` `tcptraceroute.db` `traceproto` `traceproto.db` `traceroute-nanog` `traceroute.db` `traceroute6.db` | out of scope: the files traceroute runs as, and wrappers for the methods its own options pick |
| `traceroute` | `traceroute` | `network-troubleshooting` |
| `tree` | `tree` | `getting-started` |
| `tshark` | `tshark` | `network-troubleshooting` |
| `ucf` | `ucf` `ucfq` `ucfr` | `software-and-packages` |
| `udev` | `systemd-hwdb` | out of scope: rebuilds the hardware database for packages' install scripts, not a tool a user runs |
| `udev` | `udevadm` | `kernel-and-hardware` |
| `uidmap` | `getsubids` `newgidmap` `newuidmap` | `isolation-from-scratch` |
| `ulogd2` | `ulogd` | `firewalls` |
| `unzip` | `funzip` `unzip` `unzipsfx` `zipgrep` `zipinfo` | `files-and-directories` |
| `user-session-migration` | `user-session-migration` | out of scope: plumbing a desktop session's start-up runs, not a tool |
| `util-linux` | `agetty` `getty` `sulogin` | `boot-and-recovery` |
| `util-linux` | `blkdiscard` `blockdev` `fstrim` | `advanced-storage` |
| `util-linux` | `blkid` `fallocate` `findfs` `findmnt` `fsck` `lsblk` `mkfs` `mkswap` `mountpoint` `partx` `swaplabel` `wipefs` | `disks-and-filesystems` |
| `util-linux` | `choom` `uclampset` `zramctl` | `performance-and-capacity` |
| `util-linux` | `chrt` `ionice` `prlimit` `setsid` `taskset` | `processes` |
| `util-linux` | `dmesg` | `logs` |
| `util-linux` | `flock` `logger` | `automation` |
| `util-linux` | `fsfreeze` | `backup-and-recovery` |
| `util-linux` | `getopt` | `scripting-in-depth` |
| `util-linux` | `hardlink` `whereis` | `files-and-directories` |
| `util-linux` | `ipcmk` `ipcrm` `ipcs` `lsipc` `lslocks` | `inside-a-process` |
| `util-linux` | `linux32` `linux64` `setarch` | out of scope: no task a working administrator does needs it |
| `util-linux` | `lscpu` | `kernel-and-hardware` |
| `util-linux` | `lsns` `nsenter` `setpriv` `unshare` | `isolation-from-scratch` |
| `util-linux` | `mcookie` | `time-locales-and-desktops` |
| `util-linux` | `more` | `getting-started` |
| `util-linux` | `namei` `runuser` `su` | `users-and-permissions` |
| `util-linux` | `readprofile` `rtcwake` | out of scope: drives hardware no node or VM has |
| `util-linux` | `setterm` | `editors-and-terminals` |
| `vim` | `ex` `rview` `rvim` `vi` `view` `vim` `vim.basic` `vimdiff` | `editors-and-terminals` |
| `vim-common` | `helpztags` | `editors-and-terminals` |
| `vim-runtime` | `vimtutor` | `editors-and-terminals` |
| `wget` | `wget` | `network-troubleshooting` |
| `wireguard-tools` | `wg` `wg-quick` | `tunnels-and-vpns` |
| `wireshark-common` | `capinfos` `editcap` `mergecap` | `network-troubleshooting` |
| `wireshark-common` | `captype` `mmdbresolve` `randpkt` `rawshark` `reordercap` `sharkd` `text2pcap` | out of scope: no task a working administrator does needs it |
| `wireshark-common` | `dumpcap` | out of scope: the program tshark captures through |
| `wtmpdb` | `last` `wtmpdb` | `logs` |
| `x11-apps` | `atobm` `bitmap` `bmtoa` `ico` `oclock` `rendercheck` `transset` `x11perf` `x11perfcomp` `xbiff` `xcalc` `xclipboard` `xconsole` `xcursorgen` `xcutsel` `xditview` `xedit` `xgc` `xload` `xmag` `xman` `xmore` | out of scope: X11's sample programs beyond the few the X lesson runs |
| `x11-apps` | `xclock` `xeyes` `xlogo` `xwd` `xwud` | `time-locales-and-desktops` |
| `x11-common` | `X11` | `time-locales-and-desktops` |
| `x11-xkb-utils` | `setxkbmap` `xkbcomp` | `time-locales-and-desktops` |
| `x11-xkb-utils` | `xkbbell` `xkbevd` `xkbprint` `xkbvleds` `xkbwatch` | out of scope: X11's sample programs beyond the few the X lesson runs |
| `x11-xserver-utils` | `iceauth` `sessreg` | out of scope: plumbing a desktop session's start-up runs, not a tool |
| `x11-xserver-utils` | `showrgb` `xcmsdb` `xgamma` `xkeystone` `xrefresh` `xsetmode` `xsetpointer` `xstdcmap` `xvidtune` | out of scope: no task a working administrator does needs it |
| `x11-xserver-utils` | `xhost` `xmodmap` `xrandr` `xrdb` `xset` `xsetroot` | `time-locales-and-desktops` |
| `xauth` | `xauth` | `time-locales-and-desktops` |
| `xfonts-utils` | `bdftopcf` `bdftruncate` `fonttosfnt` `ucs2any` | out of scope: no task a working administrator does needs it |
| `xfonts-utils` | `mkfontdir` `mkfontscale` `update-fonts-alias` `update-fonts-dir` `update-fonts-scale` | out of scope: keeps X's font directories up to date for packages' install scripts, not a tool a user runs |
| `xorriso` | `osirrox` `xorriso` `xorrisofs` | `backup-and-recovery` |
| `xorriso` | `xorrecord` | out of scope: drives hardware no node or VM has |
| `xvfb` | `Xvfb` `xvfb-run` | `time-locales-and-desktops` |
| `xz-utils` | `lzcat` `lzcmp` `lzdiff` `lzegrep` `lzfgrep` `lzgrep` `lzless` `lzma` `lzmainfo` `lzmore` `unlzma` `unxz` `xz` `xzcat` `xzcmp` `xzdiff` `xzegrep` `xzfgrep` `xzgrep` `xzless` `xzmore` | `files-and-directories` |
| `zip` | `zip` `zipcloak` `zipnote` `zipsplit` | `files-and-directories` |
| `zsh` | `rzsh` `zsh` `zsh5` | `getting-started` |
| `zstd` | `pzstd` `unzstd` `zstd` `zstdcat` `zstdgrep` `zstdless` `zstdmt` | `files-and-directories` |

## Commands no node has yet

Programs the course teaches or leaves out that no node has yet: the base image does not install
them, and the add-on that does is not built yet. Each row moves to the table above when
`bun tools/coverage.ts commands` finds its program in a node's inventory.

| Package | Commands | Module or exclusion |
| --- | --- | --- |
| `git-filter-repo` | `git-filter-repo` | out of scope: taught by the Git course |
| `git-lfs` | `git-lfs` | out of scope: taught by the Git course |
| `perl-openssl-defaults` | `dh_perl_openssl` | out of scope: a packaging helper for package maintainers' scripts; building packages is a follow-up |
| `python3-dulwich` | `dul-receive-pack` `dul-upload-pack` `dulwich` | out of scope: taught by the Git course |
