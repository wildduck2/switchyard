# Linux: complete coverage of the system and the network

## 1. The course

`courses/linux-and-networking` teaches Linux from a learner's first command to a network they
designed, built, secured and repaired themselves. It has 44 modules and 321 lessons in nine parts:
The shell, Shell scripting, The system, Storage, Security, Networking, Network services, Securing
networks, and a capstone last. Modules have four to eight lessons, and each ends with an exam. The
course is the Linux one the roadmap names next after Docker, Rust, Git and SQL, and it replaces the
14-module, 61-lesson draft of commit 1a5d24a, which covered the shell, processes, systemd, disks
and basic networking and stopped there.

The module and lesson list in `courses/linux-and-networking/course.yaml` is the single source of
truth. `courses/linux-and-networking/coverage.md` maps the course's two sources onto it item by
item, and this document says what the list is answerable to and what it runs on. The map compiles
(`bun run --cwd courses/linux-and-networking check`: 44 modules, 0 lessons, OK), and the course
stays `status: draft` until its lessons are written.

## 2. What "complete" means

Three claims. The first two can be checked against tables.

1. **Every LPIC objective.** All 83 objectives of LPIC-1 5.0 (exams 101-500 and 102-500) and LPIC-2
   4.5 (exams 201-450 and 202-450) are taught. Their key knowledge areas are taught by the lessons
   in §8, and each of the 671 files, terms and utilities LPI lists under them is owned by one
   lesson in `coverage.md`. The objectives were fetched from lpi.org and wiki.lpi.org on
   2026-10-27. Those are the current versions:
   LPIC-1 5.0 has been live since 2018-10-29 and LPIC-2 4.5 since 2017-02-13. LPIC-2 5.0 exists only
   as a wiki draft, last edited 2024-05-09, with no release date (§10). 104.4 is published as
   "Removed" (it was quotas, which the course still teaches), so exam 101 has 24 headings and 23
   objectives.
2. **Every command in the base image.** The `linux` profile's image has 656 programs in `/usr/bin`
   and `/usr/sbin`, plus 105 `gnu*` names for the same coreutils. 554 of them have a module that
   teaches them and 102 are excluded, each with its reason (§9, and row by row in `coverage.md`).
   The list was read package by package from `switchyard-sandbox-linux:d8dfeaf8dc1e` on 2026-10-27
   in a throwaway container with no network, not in the SQL session's node. That image is the base
   with the Git add-on on it, so the Git add-on's programs are in the count and excluded as the Git
   course's (§4). Read again on 2026-10-28 from the bare base (§10), the base has 583 of them, and
   with `linux-shell` a node has 624, and with `linux-lab` too 708. The 16 no node has yet
   (GnuPG's, `patch` and the like) keep their rows in `coverage.md` until the add-on that
   installs them is built. Each add-on this course builds adds its programs to the table when it
   is built.
3. **What a working engineer uses that LPI has not caught up with.** These are part of the course,
   not extras: nftables before iptables, WireGuard and IPsec beside OpenVPN, OSPF and BGP with FRR,
   policy routing and multipath, VXLAN and Geneve, congestion control with BBR, PSI pressure,
   `perf` and `bpftrace`, netplan, systemd-networkd and systemd-resolved, systemd timers, sockets,
   drop-ins and sandboxing, `systemd-creds`, cloud-init, restic, ACME, mutual TLS, SSH
   certificates, intrusion detection with AIDE and Suricata, `jq`, `tmux`, ShellCheck, portable
   `sh`, and a container built by hand from namespaces, cgroups and capabilities. LPI's own
   "future change considerations" point the same way: AIDE, ufw and firewalld, more of
   NetworkManager, and dropping net-tools and TCP wrappers.

Completeness is a claim about sources, not about options. Every objective, item and command has a
disposition, and no lesson is a tour of one command's flags. LPI's objectives are old, and they
name tools Ubuntu 26.04 no longer ships, such as `pam_cracklib`, `xfs_check`, `udevmonitor`,
`ntpdate`, djbdns and possibly ISC `dhcpd`, `xinetd` and TCP wrappers (§10 settles which). The
lesson that owns such an item teaches its successor live, and teaches the named tool from its
configuration and from output captured where it still runs, saying which it is doing. Each lesson
cites in its `sources` the pages it was built on, as the other courses' lessons do.

## 3. Sources

| Source | Use |
| --- | --- |
| LPIC-1 5.0 and LPIC-2 4.5 objectives (lpi.org, wiki.lpi.org) | The spine: every objective and every listed item, mapped in §8 and `coverage.md`. |
| The Linux man-pages project and each package's own manuals | The exact behaviour, options and files a lesson shows. |
| GNU Bash manual, POSIX Shell Command Language | The shell and scripting parts. |
| The Linux Command Line (William Shotts) | The beginner parts' order and level. |
| Linux kernel documentation (docs.kernel.org) | sysctl, cgroups, namespaces, networking, filesystems, the device model, admin-guide. |
| systemd manual pages | Units, the journal, networkd, resolved, timesyncd, `systemd-analyze security`. |
| Filesystem Hierarchy Standard 3.0, `hier(7)`, `file-hierarchy(7)` | Where files live. |
| iproute2 and nftables documentation, the nftables wiki | Interfaces, routing, traffic control, filtering. |
| The RFCs behind each protocol lesson | IPv4 and ICMP (791, 792), IPv6 and ND (8200, 4861, 4862), TCP (9293), UDP (768), DNS (1034, 1035, 2136, 4033), DHCP (2131, 8415), HTTP (9110 to 9114), TLS 1.3 (8446), ACME (8555), SMTP (5321), OSPF (2328), BGP (4271). |
| Project documentation for each service | BIND 9 ARM, Kea, dnsmasq, Apache 2.4, nginx, HAProxy, Squid, Postfix, Dovecot, Pigeonhole Sieve, OpenLDAP admin guide, SSSD, Samba, NFS (nfs-utils), vsftpd, Pure-FTPd, OpenSSH, FRR, WireGuard, OpenVPN, strongSwan, CUPS, chrony, restic, AIDE, Suricata. |

The versions taught are the ones Ubuntu's snapshot of 2026-10-12 installs, the same snapshot the
profile pins. Every lesson's output is captured from that, and the first authoring session for
each add-on records the versions it installed.

## 4. Out of scope, and why

The excluded commands are listed in `coverage.md`. They fall into eight groups:

- **Hardware no node or VM has.** `arpd`, `dcb`, `devlink`, `dpll`, `genl`, `netshaper`, `rdma`,
  `tipc` and `vdpa` drive NICs, clocks and fabrics with features no emulated device offers.
  `systemd-ac-power`, `rtcwake` and `readprofile` need a battery, a suspend or a boot-time profiler.
- **Image-based systems.** `systemd-sysext`, `systemd-confext`, `systemd-vpick`,
  `systemd-mute-console` and `systemd-stdio-bridge` serve immutable, image-based distributions, a
  subject for a follow-up course.
- **Packaging helpers.** `dpkg-maintscript-helper`, `dpkg-trigger`, `dpkg-realpath`,
  `deb-systemd-helper`, `deb-systemd-invoke`, `dh_bash-completion` and `dh_perl_openssl` exist for
  package maintainers. Building `.deb` and `.rpm` packages is a follow-up.
- **Language runtimes.** Perl and Python and their 46 tools are excluded. The course scripts in
  Bash, awk and sed.
- **Git.** `git`, `scalar`, `git-lfs`, `git-filter-repo` and Dulwich are the Git course's.
- **The typesetter.** groff's 15 programs render manual pages. The course reads manuals; it does
  not write them.
- **Stubs.** `initctl` is the Ubuntu image's diverted stub and `policy-rc.d` is the profile's own.
  Both are explained where packages and services are, but they are not tools.
- **Nothing an administrator does needs them.** `ptx`, `linux32`, `linux64`, `setarch`,
  `sudo_logsrvd` and `sudo_sendlog`. `sudoreplay` is taught; a central sudo log server is not.

Beyond commands:

- **Real hardware.** Radios are `mac80211_hwsim` radios in the VM. Tape drives, `/dev/st*` and
  `mt` are taught from a prepared session, because no node or VM has a tape. SMART data, NVMe and
  SATA are QEMU's emulated devices, which report SMART data of their own.
- **Desktops.** No desktop environment is installed. X11 runs as Xvfb, and the GNOME, KDE, Xfce and
  accessibility items (LPIC 106.2 and 106.3, which LPI asks only awareness of) are taught from
  their settings and prepared screenshots.
- **The senior and adjacent subjects.** This course finishes at its level, and these go to
  follow-up courses: high availability and clustering (keepalived, Pacemaker, DRBD),
  configuration management (Ansible), monitoring stacks, ZFS, writing SELinux policy, kernel
  development, building packages, anti-spam stacks, an Active Directory domain in depth, IPv6
  transition (NAT64, DNS64), 802.1X, and Kubernetes. Docker has its own course: this course
  teaches namespaces, cgroups, bridges, veth, VXLAN and netfilter at the kernel's interface and
  points to the Docker course's lessons for what the engine builds on them, never re-teaching it.
- **Anything on the internet.** Certificates come from a local ACME server, DNS delegation runs
  from a local root, BGP peers are other routers in the lab, and mail goes between the lab's own
  machines.

## 5. The sandbox

A lesson runs in one of five places, and §7 says which for each module.

1. **The node.** The default for whatever needs no init system and changes nothing outside the
   learner's own files: the shell, scripting, text, processes, building software, cryptography,
   isolation, and every tool a lesson runs by hand.
2. **The lab machine.** A stock Ubuntu with systemd as PID 1, booted by `systemd-nspawn` inside the
   node from the node's own files (below). Whatever needs systemd or changes the system runs here:
   accounts and `sudo`, packages, units, the journal, timers and cron, locales, `systemd-networkd`
   and NetworkManager, firewall services, and every service a lesson starts.
3. **Network namespaces.** Every topology in the networking parts is built from `ip netns`, veth
   pairs and bridges, in the node or in the lab machine: two hosts and a router, VLANs, bonds, OSPF
   areas, a NATed LAN. Network configuration belongs to its namespace, so none of it reaches
   Docker Desktop's kernel or another node.
4. **More nodes.** The course runs one node. Six modules run two, and the capstone runs three, the
   profile's maximum, because there a separate machine is the point: DNS secondaries, NFS and
   Samba shares, mail between two servers, LDAP logins, SSH between hosts, WireGuard between
   sites, and the capstone. Each node boots its own lab machine, and the lab machines reach one
   another.
5. **A virtual machine.** QEMU runs inside the node for everything that changes the kernel as a
   whole: booting, GRUB and the initramfs, kernel modules and building a kernel, udev, partitions,
   loop devices, LVM, RAID, LUKS, swap, quotas, iSCSI, setting the clock, `core_pattern`, auditd,
   AppArmor, SELinux, kdump and SysRq, `perf` and `bpftrace`, and wireless.

**The shared-kernel rule.** Every node runs on Docker Desktop's VM kernel (6.12.76-linuxkit on the
author's machine), shared with every other node and with the user's other containers. Anything
kernel-global in a node can crash Docker Desktop or reach outside the lesson. That covers loading
modules, swap, global sysctls, `core_pattern`, audit rules, the clock, loop, device-mapper and md
devices, block-device mounts, and kernel-wide tracing, and all of it goes in the VM. A lesson in
the node may use only what is per-namespace or per-cgroup. The linuxkit kernel has no
`/lib/modules` and no `modprobe`, no AppArmor or SELinux, no md RAID, no device-mapper snapshots or
thin pools, no VRF, team or fq_codel, and no ZRAM. That is checked from its config, and it is a
second reason those lessons are in the VM. The lab machine shares that kernel too: it gives a
lesson its own init system and network, not its own kernel.

**No profile of its own.** The course runs on the `linux` profile, as every course does, with its
tools as add-ons. Profiles cannot extend one another, and the platform keeps one machine with
add-ons on it. The profile makes two choices a Linux course cannot teach on, and the course
changes them where it needs to, never in the profile:

- **Bash in the terminal.** The profile gives the learner zsh with Oh My Zsh. The course sets
  `sandbox: { shell: bash }`, a new course-level key. The compiler accepts it; the web app sends
  it when it opens a terminal (`term.start` gains a `shell` field); the runner starts that shell
  as a login shell and refuses one that is not in the node's `/etc/shells`; and the dock keeps a
  terminal per node and shell, so a learner who moves between this course and the Docker course
  finds each course's own. The node's login shells stay zsh, the learner's and root's, because
  the other courses rely on them. A lesson that opens a login shell (`sudo -i`, `su -`, `ssh`)
  does it in the lab machine, where every account logs in to Bash. zsh is taught as another
  shell.
- **systemd in the lab machine.** The node's PID 1 stays `sandbox-dockerd supervise`, which the
  runner's ready, reset and stop hooks and the other courses rely on. What needs systemd runs in
  the lab machine.

**The lab machine.** The `linux-lab` add-on installs systemd, `systemd-container`, D-Bus and
`libpam-systemd` in the node, where they never run, and a `lab` command. `lab` boots the machine if
it is not running and opens a login shell in it as `learner`, so the prompt reads
`learner@lab1:~$`. The shell is started by the machine's own systemd (`systemd-run --pty` with
`PAMName=login`), so it is a logind session that `loginctl` lists, in the machine's cgroups. A shell
entered from the node with `nsenter` and `runuser` would run in the node's cgroup, outside the
machine's, and logind cannot give it a session; `login -f` that way hangs (§10). A lesson's setup
boots it the same way, and checks use `lab run <command>`, which runs a command in it as root and
prints the output, so `expect` reads it as it reads anything else.

- **Built from the node's own files.** The machine's root is an overlay: its lower layer is the
  node's root filesystem and its upper layer a tmpfs. Every package an add-on installed in the
  node is in the machine too, with no second image to build or keep in step. Before it boots,
  `lab` takes out of the upper layer what makes the node a sandbox rather than a stock Ubuntu:
  the image's `policy-rc.d` goes, every account's login shell becomes Bash, and the machine
  boots with systemd's and D-Bus's own units and no others. Every other `*.wants` link goes:
  apt's, `man-db`'s and `e2scrub`'s timers, and the services add-ons installed in the node (this
  course's, Docker's, OpenSSH's, PostgreSQL's), so a lesson's setup or the learner starts the
  ones the lesson teaches. The upper layer also gets the machine's name in `/etc/hostname`, an
  empty `/etc/machine-id` (a fresh one each boot), its `/etc/hosts`, and a `systemd-networkd`
  file for its end of the veth pair.
- **Its own network.** The machine has its own network namespace, joined to the node by a veth
  pair. `systemd-networkd`, NetworkManager and a lesson's firewall configure the machine and never
  the node's `eth0`. On node N the pair is `10.200.N.0/24`, with the node at `.1` and the machine,
  `labN`, at `.2`. In a module with more than one node, each node routes the other machines'
  networks through their nodes, with `net.ipv4.ip_forward` on in the node's own network
  namespace, and every machine's `/etc/hosts` names them all until the DNS module replaces it with
  a server. The Docker add-on's dockerd leaves `FORWARD` accepting, so the routes work beside it.
- **Its own cgroup.** `lab` starts `systemd-nspawn` in a cgroup of its own, `/sys/fs/cgroup/lab`,
  beside the node's `init` group that the entrypoint makes, with every controller delegated. The
  machine's services get `MemoryMax=` and the rest, and Docker's containers keep working beside it.
  A node's `/run` is the container's overlay, not a tmpfs, so `lab` mounts one at
  `/run/systemd/nspawn` for nspawn's state, which nspawn otherwise leaves behind and refuses to
  remove after it is killed.
- **Shared files.** The node's `~/lab` is bind-mounted into the machine, so a lesson's files are
  the same on both sides. The local apt repository is in the node's files and so in the machine's.
- **Fresh for every lesson.** The reset stops the machine and empties its upper layer (below), so
  each lesson boots one with none of the last lesson's changes. Booting is part of a lesson's
  setup: it takes about 1.5 seconds against a bar of ten (§10), and the idle machine uses about
  21 MiB. A module whose machine runs heavy services raises its node's memory with
  `sandbox: { memory: N }`, as the VM modules do. An add-on that installs while the machine runs
  changes the lower layer under it: the running machine does not see the new files, and the next
  boot has them.

**The VM.** It is an add-on, `linux-vm`. It provides `qemu-system-x86_64` with SeaBIOS and OVMF,
and Ubuntu 26.04 cloud images pinned by SHA-256, seeded by cloud-init with the learner's key. There
is also one RH-family image (Rocky or Fedora) for SELinux. The guest is x86_64 on every host,
emulated with TCG because Docker Desktop offers no `/dev/kvm`. That is a deliberate trade of speed
for identical output: BIOS and UEFI boots, GRUB's two flavours and the kernel's file names then
look the same on an Apple Silicon Mac as on a PC, and a lesson's captured output is true for every
learner. Kernels are cross-built in the node and booted in the VM, because compiling under TCG is
too slow. The guest's disk is a qcow2 overlay on the pinned image, discarded on reset. The guest
has 1024 MiB, so a node that runs it stays at the profile's 2048 MiB and a learner's Docker needs
no more than for any other lesson (it was 2048 in a node of 4096 MiB until 2026-11-08, when the
user asked for it to fit in what Docker Desktop has). The bar is a boot to a login prompt in 90
seconds or less under TCG at that size. If the cloud image misses it, the boot and kernel lessons
use a kernel-and-busybox image instead, and the second spike (§10) measures which.

**Add-ons, installed when the learner reaches them.** Beyond the shell's own commands the base has
none of the course's tools: `nft`, `iptables`, `tcpdump`, `ethtool`, `traceroute`, `mtr`, `wg`,
`strace`, `lsof`, `perf`, `lvm`, `parted`, `cryptsetup`, `mdadm`, `dnsmasq`, `nginx`, `chronyd`,
`setfacl`, `tmux`, `crontab`, `logrotate`, `auditctl`, `shellcheck`, `bpftool`, `vtysh`, `qemu`,
`bzip2`, `gawk`, `tracepath` and `modprobe` are all absent from the image. The course adds them as
six add-ons. Each module names the ones it uses on its `sandbox:` line, so a learner's sandbox
installs an add-on when they open the first lesson that needs it, and keeps it after. Someone in
the shell part downloads only what the shell part uses. No add-on depends on another: each
installs into the node, and the lab machine finds it there.

| Add-on | Named by | Installs |
| --- | --- | --- |
| `linux-shell` | the course's own `sandbox:` line, so every module | `vi` and `vim` pointed at Vim, which the base installs beside Neovim but resolves to Neovim (Neovim stays as `nvim`); `tmux`, `screen`, ShellCheck, `bc`, `gawk`, `bzip2`, `cpio`, `acl`, `attr`, `plocate`, the `info` reader; and the course's reset for the node |
| `linux-lab` | every module with a lesson in the lab machine | systemd, `systemd-container`, D-Bus, `libpam-systemd`, `cron`, `anacron`, `at`, `rsyslog`, `logrotate`, chrony, the OpenSSH server, and `lab` |
| `linux-system` | modules of The system, Storage and Security that use them | sysstat, fio, gdb, strace, the build tools (`gcc`, `make`, `libc6-dev` and the rest, without `build-essential`, which pulls in `coreutils-from-uutils` in place of the base's GNU coreutils), `rpm`, Xvfb with `xauth` and `x11-apps`, `xorriso`, `restic`, CUPS, AIDE, Suricata |
| `linux-net` | the Networking modules and the ones after them | `tcpdump`, `tshark`, `ethtool`, `traceroute`, `tracepath`, `arping`, `mtr`, `nmap`, `ncat`, `socat`, `iperf3`, `iptraf-ng`, `telnet`, nftables, iptables, `conntrack`, `ipvsadm`, ulogd2, `wireguard-tools`, `ipcalc`, FRR, NetworkManager, netplan, `ifupdown`, `net-tools`, `bridge-utils`, `ndisc6`; and systemd, D-Bus, cron, logrotate and `lsof`, which they need |
| `linux-services` | Network services, Securing networks, the capstone | BIND, Unbound, Kea, dnsmasq, radvd, Apache, nginx, HAProxy, Squid, Samba, the NFS server and autofs, vsftpd, Pure-FTPd (downloaded only, as it conflicts with vsftpd), Postfix, Dovecot with Pigeonhole, OpenLDAP and SSSD, OpenVPN with easy-rsa, strongSwan, certbot with a local ACME server, fail2ban, ufw, firewalld |
| `linux-vm` | every module with a lesson in the VM | QEMU and the guest images, above |

`linux-services` is the largest, at 311 MB installed (§10), so it is not split. The add-ons do not
exist yet, and the compiler rejects an add-on name the repository does not have, so the outline
names none: each module's `sandbox:` line gains its add-ons as they are built.

Each package is proved first with `apt -s` in a node. A `Remv` line means the install would swap
something in the base, such as coreutils, and that package does not go in. A package whose install
would rewrite the node's `/etc/resolv.conf` or `/etc/hosts`, which Docker mounts (systemd-resolved,
NetworkManager), is installed first in a throwaway node. Packages whose install asks a debconf
question (Postfix, slapd, tshark's capture group) are preseeded. Services do not start on install:
the base's `policy-rc.d` forbids it in the node, and the lab machine boots with them disabled, so a
lesson starts what it teaches.

An add-on's remove leaves the node as it found it, which the clean test (add-ons spec §3) proves.
A purge misses what an install changes outside its package's files, so `linux-lab`'s install first
copies what systemd's and rsyslog's change (`/etc/default/locale`, `/etc/mtab`, `/etc/machine-id`,
the folders `systemd-tmpfiles` makes, `/var/log`'s group) and lists the accounts they make, and its
remove puts the copy back and deletes each account no file on the node still belongs to.
`linux-net`'s packages bring systemd too (tcpdump, FRR, NetworkManager and netplan need it), and so
do Docker's tools' (tcpdump and the OpenSSH server), so systemd's part of that copy is one the three
add-ons share, in `/var/lib/sandbox/systemd`: taken by whichever brings systemd, put back by
whichever takes it off, in any order. `linux-lab`, `linux-net`, `linux-system` and Docker's tools
delete the accounts they made in one way: an account stays while a
file is still its or a package still on declares it for `systemd-sysusers`, its own group stays with
it, and the ones that stay go to the lists of the others still on, for whichever comes off last to
delete (`linux-lab`'s systemd declares the accounts `linux-net`'s made first, and FRR gives
`/var/log/frr` to the `syslog` account rsyslog made). Each names the packages of another add-on that
its own need (systemd, D-Bus, cron and logrotate of `linux-lab`'s, `lsof` of `linux-system`'s), so
that add-on's remove leaves them. `linux-net`'s remove purges none of its packages that one
installed by hand from outside it needs, as Docker's `docker-ce` needs `iptables` (apt 3.2 refuses
that purge outright, as the Docker add-on holds `docker-ce`): marked as pulled in, it goes with the
autoremove after the last package that needs it. Docker's tools' remove failed the same way on
`nftables` beside Docker, and now runs the same lines; they name systemd as `linux-net` does, so
`linux-lab`'s and `linux-net`'s removes leave it while they are on.
`systemd-sysv` is protected, so the remove purges it by name, and only when that takes nothing but
the add-on's own packages. The `packages` helper's autoremove ignores Recommends, as its install
does (the base's Git recommends the OpenSSH client the server pulls in), and it purges the
`adduser` that apt's `base-passwd | adduser` dependency would otherwise keep.

**Reset.** A reset puts back only what this course's lessons change, and each of the course's
add-ons resets what its own lessons touch. It never touches the node's `/etc`, its accounts, its
firewall or another add-on's state. One rule for lessons makes that enough: whatever a lesson does
to the system (accounts, files under `/etc`, packages, units, services, scheduled jobs, locales,
firewall rules) it does in the lab machine or the VM, never in the node.

- `linux-shell`, which every module has, puts back the dotfiles the shell lessons edit
  (`~/.bashrc`, `~/.profile`, `~/.inputrc`, `~/.vimrc`, `~/.tmux.conf` and the like) from the
  image's copies, and removes `~/.ssh` and `~/.gnupg` as the Git add-on's reset does. It deletes
  every network namespace `ip netns` lists: the image has none, Docker keeps its own under
  `/run/docker/netns`, and only lessons add them. Topologies in the node are built wholly inside
  namespaces, their bridges too, so deleting the namespaces removes every link a lesson made.
- `linux-lab` stops a boot still in progress, shuts the lab machine down (SIGTERM to nspawn, about
  0.2 seconds), writes `cgroup.kill` if nspawn is still there after ten seconds, unmounts the
  overlay, its tmpfs and nspawn's, and deletes the veth link.
- `linux-vm` stops QEMU and discards the guest's overlay.
- The base's own reset then ends every process a lesson started and empties `~/lab` and `/tmp`, as
  it does for every course.

The reset is tested like a lesson. A node that has run every lesson and been reset must pass the
checks a fresh one passes.

**No internet in any check.** Packages a lesson installs come from a local apt repository the add-on
built from the pinned snapshot. RPM-family containers (Rocky, openSUSE, Fedora) come through the
profile's registry mirror and are pulled when the add-on is built, never in a check (Docker Hub
allows 100 anonymous pulls an hour). VM images are in the build cache. A lesson that shows a real
internet service (a public resolver, a real ACME directory, a public NTP pool) marks that block as
optional and needs no account, the same rule the Git course follows.

**The kernel varies.** A learner's Docker Desktop has its own linuxkit kernel, newer or older than
the one the outputs were captured on. No check asserts a kernel version or configuration. A lesson
that needs a kernel feature in the node (WireGuard, nftables, netem, IPVS, Geneve) says so in its
opening, and its setup reports clearly when the feature is missing. The VM's kernel is pinned and
does not vary. Outputs are captured on aarch64. A lesson where x86_64 differs in the node says so,
and the VM is x86_64 everywhere.

## 6. How lessons are written here

- **Fixtures live under `/home/learner/lab/<module>/<lesson>`**, built by `setup`, so a lesson
  never depends on the one before it. A fixture the lab machine needs in several lessons is a
  script an add-on installs, such as `linux-services`' `/usr/local/lib/lab/dns-lab`, which makes
  the DNS module's root, `test.` and `shop.test` servers in the machine. A lesson that needs
  system state (a user, a unit, a mount) creates it in its setup in the lab machine or the VM,
  where the reset discards it, and a namespace in the node is one the reset deletes.
- **The learner works as `learner` and uses `sudo`** for what needs root, written out in every
  command. A root shell is opened only where the lesson is about root's shell, and its prompt
  shows `#`. In the lab machine, on another node or in the VM, the prompt names the machine.
- **Checks assert invariants**, not counts, sizes, addresses or times that drift with sandbox
  state. They wait for readiness (a port answering, a unit active, a lease granted) instead of
  sleeping, and they print the state they found when they give up.
- **Real output only.** Every `console runnable` block holds output captured in the node or the VM
  by a capture script run there. `…` trims output as the other courses do, and never hides the line
  the lesson is about. Lessons explain every command, field and line of output they show.
- **Diagrams are `figure` blocks**: Excalidraw scenes in the course's `figures/`, each with the
  light and dark SVGs `bun run figures:generate` exports, as the Docker and Rust courses have
  them (the `diagram` components are the platform's legacy). Packet paths, the boot sequence, the
  storage stack and every lab topology get one.
- **An exam per module**, drafted and verified by the exam pipeline the other courses use: a timed
  theory part, and a practical part graded in the sandbox.
- **Each LPIC item** is taught by the lesson `coverage.md` gives it, and that lesson's `sources`
  cite LPI's objective page beside the manual pages.

## 7. Modules

`courses/linux-and-networking/course.yaml`. The order runs from a first command, through the shell
and scripting, to the running system and its storage and security, then networking from the frame
up, the services a network runs, how to secure it, and a capstone that builds one. Two deliberate
repetitions: SSH appears early as a tool (`copying-files`, `jump-hosts-and-multiplexing`) and gets
its own module later, and `isolation-from-scratch` repeats namespaces and cgroups that
`systemd`'s resource control first used.

| Part | Module | Lessons | Runs in |
| --- | --- | --- | --- |
| The shell | `getting-started` | 8 | node |
| The shell | `the-command-line` | 8 | node |
| The shell | `files-and-directories` | 8 | node |
| The shell | `users-and-permissions` | 8 | node; accounts and `sudo` in the lab machine |
| The shell | `text-processing` | 8 | node |
| The shell | `patterns-and-structured-text` | 7 | node |
| The shell | `editors-and-terminals` | 7 | node |
| Shell scripting | `scripting-basics` | 8 | node |
| Shell scripting | `scripting-in-depth` | 8 | node |
| Shell scripting | `automation` | 7 | node; cron, `at` and logging in the lab machine |
| The system | `processes` | 8 | node; limits in the lab machine |
| The system | `inside-a-process` | 7 | node; core dumps in the VM |
| The system | `software-and-packages` | 8 | lab machine; RPM distributions as Docker containers in the node, with the Docker add-on |
| The system | `systemd` | 8 | lab machine |
| The system | `logs` | 7 | lab machine |
| The system | `boot-and-recovery` | 8 | VM |
| The system | `kernel-and-hardware` | 8 | VM; kernels build in the node |
| The system | `performance-and-capacity` | 8 | node; `sar` history in the lab machine; swap, perf and BPF in the VM |
| The system | `time-locales-and-desktops` | 7 | lab machine; the clock in the VM |
| Storage | `disks-and-filesystems` | 8 | VM |
| Storage | `advanced-storage` | 8 | VM |
| Storage | `backup-and-recovery` | 7 | node; images, dumps and snapshots in the VM |
| Security | `system-security` | 8 | lab machine; auditd, AppArmor and SELinux in the VM |
| Security | `cryptography` | 6 | node |
| Security | `isolation-from-scratch` | 8 | node |
| Networking | `how-networks-work` | 7 | namespaces in the node |
| Networking | `addressing` | 6 | namespaces in the node |
| Networking | `interfaces-and-configuration` | 8 | namespaces in the node; networkd, NetworkManager, netplan and ifupdown in the lab machine |
| Networking | `routing` | 8 | namespaces in the node |
| Networking | `virtual-networks` | 7 | namespaces in the node; wireless in the VM |
| Networking | `tcp-and-traffic` | 7 | namespaces in the node; `congestion-control` in the VM, since the node's kernel has no BBR |
| Networking | `network-troubleshooting` | 8 | namespaces in the node |
| Network services | `dns` | 8 | lab machines on two nodes |
| Network services | `dhcp-and-autoconfiguration` | 7 | lab machine, with clients in namespaces |
| Network services | `web-servers-and-proxies` | 8 | lab machine |
| Network services | `tls-and-certificates` | 8 | lab machine |
| Network services | `file-sharing` | 6 | lab machines on two nodes |
| Network services | `email` | 5 | lab machines on two nodes |
| Network services | `directory-services` | 4 | lab machines on two nodes |
| Securing networks | `ssh` | 8 | lab machines on two nodes |
| Securing networks | `firewalls` | 8 | lab machine, with namespaces |
| Securing networks | `nat-and-routers` | 5 | namespaces in the node; `connection-tracking` in the VM, since the node's kernel has no conntrack helpers and a namespace cannot set the table's size |
| Securing networks | `tunnels-and-vpns` | 6 | lab machines on two nodes |
| Capstone | `capstone` | 6 | lab machines on three nodes |

## 8. LPIC coverage

Every objective of LPIC-1 5.0 and LPIC-2 4.5, against the lessons that teach its key knowledge
areas. The 671 listed items are mapped one by one in `coverage.md`, where an item already taught
earlier in the course (such as `gzip` under 206.1) names that earlier lesson. Weights are LPI's;
every live exam's weights sum to 60.

| Objective | Weight | Module: lessons |
| --- | --- | --- |
| 101.1 Determine and configure hardware settings | 2 | `kernel-and-hardware`: `hardware-discovery`, `devices-and-udev`, `kernel-modules` |
| 101.2 Boot the system | 3 | `boot-and-recovery`: `from-power-on-to-login`, `grub`, `sysv-init`; `logs`: `the-kernel-log` |
| 101.3 Change runlevels / boot targets and shutdown or reboot system | 3 | `boot-and-recovery`: `targets-runlevels-and-shutdown`, `sysv-init` |
| 102.1 Design hard disk layout | 2 | `disks-and-filesystems`: `planning-a-disk-layout`; `advanced-storage`: `lvm` |
| 102.2 Install a boot manager | 2 | `boot-and-recovery`: `grub`, `firmware-and-the-esp` |
| 102.3 Manage shared libraries | 1 | `inside-a-process`: `shared-libraries` |
| 102.4 Use Debian package management | 3 | `software-and-packages`: `packages-and-repositories`, `apt`, `querying-packages`, `dpkg` |
| 102.5 Use RPM and YUM package management | 3 | `software-and-packages`: `rpm-dnf-and-zypper` |
| 102.6 Linux as a virtualization guest | 1 | `kernel-and-hardware`: `virtual-machines-and-cloud-guests` |
| 103.1 Work on the command line | 4 | `getting-started`: `the-shell-you-are-in`, `running-commands`, `getting-help`; `the-command-line`: `history`, `quoting`, `command-lookup`; `scripting-basics`: `variables-and-the-environment` |
| 103.2 Process text streams using filters | 2 | `text-processing`: `viewing-and-paging`, `cutting-and-joining`, `translating-and-formatting`, `sorting-and-counting`; `files-and-directories`: `archives-and-compression` |
| 103.3 Perform basic file management | 4 | `getting-started`: `working-with-files`; `the-command-line`: `globbing`; `files-and-directories`: `copying-in-depth`, `finding-files`, `archives-and-compression`; `backup-and-recovery`: `disk-images-and-dumps` |
| 103.4 Use streams, pipes and redirects | 4 | `text-processing`: `streams-and-redirection`, `pipes-and-here-documents`, `xargs` |
| 103.5 Create, monitor and kill processes | 4 | `processes`: `listing-processes`, `signals`, `jobs-and-sessions`; `editors-and-terminals`: `tmux-and-screen`; `performance-and-capacity`: `load-and-pressure`, `memory-and-swap` |
| 103.6 Modify process execution priorities | 2 | `processes`: `priorities` |
| 103.7 Search text files using regular expressions | 3 | `patterns-and-structured-text`: `regular-expressions`, `grep`, `sed` |
| 103.8 Basic file editing | 3 | `editors-and-terminals`: `nano`, `vim-modes`, `vim-editing`, `vim-search-and-replace`, `configuring-vim` |
| 104.1 Create partitions and filesystems | 2 | `disks-and-filesystems`: `block-devices-and-partitions`, `creating-filesystems`, `swap`; `advanced-storage`: `btrfs` |
| 104.2 Maintain the integrity of filesystems | 2 | `disks-and-filesystems`: `checking-and-repairing`, `disk-usage` |
| 104.3 Control mounting and unmounting of filesystems | 3 | `disks-and-filesystems`: `block-devices-and-partitions`, `mounting` |
| 104.4 Removed | — | (LPI removed it; it was quotas, still taught in disks-and-filesystems: quotas) |
| 104.5 Manage file permissions and ownership | 3 | `users-and-permissions`: `permissions-and-ownership`, `umask-and-defaults`, `special-bits` |
| 104.6 Create and change hard and symbolic links | 2 | `files-and-directories`: `links-and-inodes` |
| 104.7 Find system files and place files in the correct location | 2 | `files-and-directories`: `the-filesystem-hierarchy`, `finding-files`, `locating-files` |
| 105.1 Customize and use the shell environment | 4 | `the-command-line`: `startup-files`; `scripting-basics`: `variables-and-the-environment`; `scripting-in-depth`: `functions`; `users-and-permissions`: `managing-accounts` |
| 105.2 Customize or write simple scripts | 4 | `scripting-basics`: `a-first-script`, `arithmetic`, `tests-and-conditions`, `if-and-case`, `loops`; `scripting-in-depth`: `reading-input`; `automation`: `a-real-script`; `users-and-permissions`: `special-bits` |
| 106.1 Install and configure X11 | 2 | `time-locales-and-desktops`: `the-x-window-system` |
| 106.2 Graphical Desktops | 1 | `time-locales-and-desktops`: `desktops-and-remote-sessions` |
| 106.3 Accessibility | 1 | `time-locales-and-desktops`: `desktops-and-remote-sessions` |
| 107.1 Manage user and group accounts and related system files | 5 | `users-and-permissions`: `users-and-groups`, `managing-accounts`; `system-security`: `passwords-and-logins` |
| 107.2 Automate system administration tasks by scheduling jobs | 4 | `automation`: `cron`, `the-cron-environment`, `anacron-and-at`; `systemd`: `timers`, `transient-units-and-resources` |
| 107.3 Localisation and internationalisation | 3 | `time-locales-and-desktops`: `time-and-time-zones`, `locales`; `text-processing`: `encodings-and-line-endings` |
| 108.1 Maintain system time | 3 | `time-locales-and-desktops`: `time-and-time-zones`, `time-synchronisation` |
| 108.2 System logging | 4 | `logs`: `the-journal`, `journal-storage`, `syslog-and-rsyslog`, `log-rotation`; `automation`: `logging-from-scripts` |
| 108.3 Mail Transfer Agent (MTA) basics | 3 | `email`: `how-email-moves`, `postfix` |
| 108.4 Manage printers and printing | 2 | `time-locales-and-desktops`: `printing` |
| 109.1 Fundamentals of internet protocols | 4 | `how-networks-work`: all seven; `addressing`: `ipv4-addresses`, `subnetting`, `special-addresses`, `ipv6-addresses` |
| 109.2 Persistent network configuration | 4 | `interfaces-and-configuration`: `systemd-networkd`, `networkmanager`, `ifupdown-and-net-tools`, `hostnames-and-local-names`; `virtual-networks`: `wireless` |
| 109.3 Basic network troubleshooting | 4 | `interfaces-and-configuration`: `interfaces-with-ip`, `ifupdown-and-net-tools`; `routing`: `the-routing-table`, `gateways-and-default-routes`; `network-troubleshooting`: `reachability`, `testing-services-by-hand` |
| 109.4 Configure client side DNS | 2 | `dns`: `records`, `the-client-side`; `interfaces-and-configuration`: `hostnames-and-local-names`; `network-troubleshooting`: `name-resolution-failures` |
| 110.1 Perform security administration tasks | 3 | `system-security`: `finding-risk`, `passwords-and-logins`; `users-and-permissions`: `sudo-and-su`; `processes`: `resource-limits`; `inside-a-process`: `open-files`; `logs`: `login-records` |
| 110.2 Setup host security | 3 | `system-security`: `passwords-and-logins`, `unused-network-services`; `users-and-permissions`: `users-and-groups` |
| 110.3 Securing data with encryption | 4 | `ssh`: `logging-in-with-keys`, `agents-and-client-config`, `host-keys`, `port-forwarding`; `cryptography`: `gpg-keys`, `signing-and-encrypting-with-gpg` |
| 200.1 Measure and Troubleshoot Resource Usage | 6 | `performance-and-capacity`: `load-and-pressure`, `cpu`, `memory-and-swap`, `disk-io`, `history-with-sar`; `network-troubleshooting`: `finding-what-is-slow` |
| 200.2 Predict Future Resource Needs | 2 | `performance-and-capacity`: `history-with-sar`, `capacity-planning` |
| 201.1 Kernel components | 2 | `kernel-and-hardware`: `the-kernel` |
| 201.2 Compiling a Linux kernel | 3 | `kernel-and-hardware`: `building-a-kernel`; `boot-and-recovery`: `the-initramfs` |
| 201.3 Kernel runtime management and troubleshooting | 4 | `kernel-and-hardware`: `kernel-modules`, `kernel-parameters`, `hardware-discovery`, `devices-and-udev`, `kernel-troubleshooting` |
| 202.1 Customizing system startup | 3 | `systemd`: `unit-files`, `dependencies-and-targets`, `overrides-and-drop-ins`; `boot-and-recovery`: `sysv-init` |
| 202.2 System recovery | 4 | `boot-and-recovery`: `from-power-on-to-login`, `firmware-and-the-esp`, `grub`, `recovering-a-system` |
| 202.3 Alternate Bootloaders | 2 | `boot-and-recovery`: `other-bootloaders` |
| 203.1 Operating the Linux filesystem | 4 | `disks-and-filesystems`: `mounting`, `swap` |
| 203.2 Maintaining a Linux filesystem | 3 | `disks-and-filesystems`: `creating-filesystems`, `checking-and-repairing`; `advanced-storage`: `btrfs`; `backup-and-recovery`: `disk-images-and-dumps` |
| 203.3 Creating and configuring filesystem options | 2 | `disks-and-filesystems`: `mounting`; `file-sharing`: `nfs-clients`; `advanced-storage`: `encrypted-disks`; `backup-and-recovery`: `disk-images-and-dumps` |
| 204.1 Configuring RAID | 3 | `advanced-storage`: `software-raid` |
| 204.2 Adjusting Storage Device Access | 2 | `advanced-storage`: `iscsi`, `tuning-storage-devices` |
| 204.3 Logical Volume Manager | 3 | `advanced-storage`: `lvm`, `growing-and-moving`, `snapshots-and-thin-pools` |
| 205.1 Basic networking configuration | 3 | `interfaces-and-configuration`: `interfaces-with-ip`, `ifupdown-and-net-tools`; `addressing`: `arp-and-neighbor-discovery`; `virtual-networks`: `wireless` |
| 205.2 Advanced Network Configuration | 4 | `routing`: `the-routing-table`, `policy-routing`; `interfaces-and-configuration`: `link-statistics`; `network-troubleshooting`: `packet-capture`, `testing-services-by-hand`, `scanning-with-nmap` |
| 205.3 Troubleshooting network issues | 4 | `network-troubleshooting`: `a-troubleshooting-method`, `reachability`, `name-resolution-failures`; `interfaces-and-configuration`: `networkmanager`, `ifupdown-and-net-tools`, `hostnames-and-local-names`; `system-security`: `unused-network-services` |
| 206.1 Make and install programs from source | 2 | `software-and-packages`: `building-from-source` |
| 206.2 Backup operations | 3 | `backup-and-recovery`: `backup-strategies`, `backups-with-tar`, `backups-with-rsync`, `disk-images-and-dumps`, `restore-drills` |
| 206.3 Notify users on system-related issues | 1 | `time-locales-and-desktops`: `notifying-users` |
| 207.1 Basic DNS server configuration | 3 | `dns`: `a-caching-resolver` |
| 207.2 Create and maintain DNS zones | 3 | `dns`: `records`, `authoritative-zones` |
| 207.3 Securing a DNS server | 2 | `dns`: `secondaries-and-zone-transfers`, `dynamic-updates-and-views`, `dnssec-and-hardening` |
| 208.1 Basic Apache configuration | 4 | `web-servers-and-proxies`: `apache`, `apache-access-and-modules` |
| 208.2 Apache configuration for HTTPS | 3 | `tls-and-certificates`: `certificates`, `a-certificate-authority`, `tls-on-web-servers` |
| 208.3 Implementing Squid as a caching proxy | 2 | `web-servers-and-proxies`: `caching-proxies-with-squid` |
| 208.4 Implementing Nginx as a web server and a reverse proxy | 2 | `web-servers-and-proxies`: `nginx`, `nginx-sites-and-locations`, `reverse-proxies-and-load-balancing` |
| 209.1 Samba Server Configuration | 5 | `file-sharing`: `samba`, `samba-in-depth` |
| 209.2 NFS Server Configuration | 3 | `file-sharing`: `an-nfs-server`, `nfs-clients` |
| 210.1 DHCP configuration | 2 | `dhcp-and-autoconfiguration`: `how-dhcp-works`, `a-dhcp-server`, `slaac-and-router-advertisements`, `dhcpv6` |
| 210.2 PAM authentication | 3 | `system-security`: `pam`; `directory-services`: `logging-in-with-ldap` |
| 210.3 LDAP client usage | 2 | `directory-services`: `ldap-clients` |
| 210.4 Configuring an OpenLDAP server | 4 | `directory-services`: `ldap-concepts`, `an-ldap-server` |
| 211.1 Using e-mail servers | 4 | `email`: `how-email-moves`, `postfix`, `relaying-and-security` |
| 211.2 Managing E-Mail Delivery | 2 | `email`: `delivery-and-filtering` |
| 211.3 Managing Mailbox Access | 2 | `email`: `imap-and-pop3` |
| 212.1 Configuring a router | 3 | `nat-and-routers`: `port-forwarding-with-dnat`, `a-linux-router`; `firewalls`: `iptables`; `addressing`: `special-addresses` |
| 212.2 Managing FTP servers | 2 | `file-sharing`: `ftp-and-sftp` |
| 212.3 Secure shell (SSH) | 4 | `ssh`: `logging-in-with-keys`, `host-keys`, `the-ssh-server` |
| 212.4 Security tasks | 3 | `system-security`: `finding-risk`, `intrusion-detection`; `network-troubleshooting`: `testing-services-by-hand`, `scanning-with-nmap`; `firewalls`: `blocking-attacks` |
| 212.5 OpenVPN | 2 | `tunnels-and-vpns`: `openvpn` |

## 9. Command coverage

`coverage.md` lists every package of a node with its commands and the module each goes to, or the
reason it is left out: with the bare base, `linux-shell` and `linux-lab`, 708 commands, 600 mapped
and 108 excluded, plus the 105 `gnu*` names that are the same programs as coreutils. The table is
generated from a node's package list by `courses/linux-and-networking/tools/coverage.ts`, which
refuses any command it has no row for, so each add-on's programs are mapped and checked the same
way when it is built. A row whose program no node has yet waits in a table of its own. The
exclusion groups are in §4.

## 10. Open items

- **The lab machine: the first spike, done on 2026-10-27.** Two throwaway privileged containers
  from the bare base image (`switchyard-sandbox-linux:ea7938806a2b`, Ubuntu 26.04.1, kernel
  6.12.76-linuxkit on aarch64), on a network of their own, with `sandbox-dockerd supervise` as PID 1
  and a prototype `lab` script. Measured:
  - **Packages.** `systemd systemd-container dbus` simulate as 11 packages, 27.1 MB, no `Remv`
    line, and install in 12 seconds (systemd 259.5). `libpam-systemd`, Ubuntu's `docker.io` and
    `openssh-server` add 23 more, again with no `Remv`.
  - **Boot.** `running` with no failed unit in 1.37 to 1.53 seconds in every boot measured,
    against a bar of ten. Idle, the machine is 9 processes and 21 MiB (24 MiB at peak), and its
    upper layer 320 KB.
  - **systemd.** The journal, `networkctl` (the machine's `host0` routable, configured from the
    upper layer's file), `loginctl`, a transient timer from `systemd-run --on-active=1`, and
    `systemd-run -p MemoryMax=64M` all work. A timer fires up to a minute late unless it sets
    `AccuracySec`, which the systemd lessons' checks must allow for.
  - **Shell.** The prompt is `learner@lab1:~$` and both accounts log in to `/usr/bin/bash`.
    `nsenter` into the machine and `runuser -l learner` gives a shell but no logind session even
    with `libpam-systemd`, since the process stays in the node's cgroup; `login -f` that way hangs.
    `systemd-run --pty --uid=learner -p PAMName=login` from inside the machine gives session `c3`
    in `session-c3.scope`, with its user manager. bash in the machine prints systemd 259's OSC 3008
    context sequences around each prompt (`/etc/profile.d/80-systemd-osc-context.sh`); the node's
    bash does not, since systemd is not its PID 1. verify's prompt detection must pass them.
  - **Services.** `ssh.service`, `ssh.socket`, Docker's and containerd's units are disabled in the
    machine; `systemctl start ssh` brings sshd up on port 22.
  - **Beside dockerd.** With dockerd 29.1.3 (cgroupfs driver, cgroup v2) running in the node, a
    container with `--memory 32m` runs and the machine stays `running`. dockerd leaves `FORWARD`
    accepting.
  - **Two nodes.** With `net.ipv4.ip_forward=1` in each node and a route to the other machine's
    network through the other node, `lab1` and `lab2` ping each other both ways (ttl 62).
  - **Stop.** SIGTERM to nspawn shuts the machine down in 0.1 to 0.2 seconds. A stopped nspawn
    (`kill -STOP`) ignores it; `cgroup.kill` after ten seconds clears it (10.4 seconds in all).
    Afterwards there is no nspawn process, no mount under `/run/lab` or `/run/systemd/nspawn`, no
    `ve-lab*` link, no cgroup and one network namespace, the node's. The first stuck run left
    nspawn's state in `/run/systemd/nspawn`, which then refused the next boot: hence the tmpfs
    there.
  - **Reset during boot.** A stop 0.05, 0.3 and 0.8 seconds into a boot ends the boot script
    first, then the machine, in 12 to 222 ms, and leaves the same nothing; the next boot is
    `running` in 1.5 seconds.
  - **Install while running.** 23 packages installed in the node in 38 seconds while the machine
    ran. It stayed `running` without seeing them; after a stop and a boot it had them, and the boot
    was clean.
- **Bash in the terminal.** The compiler key, the `term.start` field, the runner's `/etc/shells`
  check and the dock's terminal per shell. It needs no spike, and it comes before the first lesson.
- **The VM: the second spike.** The bar is a boot to a login prompt in 90 seconds or less under TCG
  with the node at 2048 MiB, measured on an aarch64 Mac and on an x86_64 host. If the cloud image
  misses it, the boot and kernel lessons use a kernel-and-busybox image. Confirm SeaBIOS and OVMF
  both boot it, that a cross-built kernel boots with `-kernel`, and that `mac80211_hwsim` loads.
  Choose the RH-family image for SELinux.
  **Not yet measured (2026-11-07).** Docker Desktop has 2 GB and is shared with other work, so the
  add-on was written without booting it. `courses/linux-and-networking/tools/vm-smoke.sh` is the
  spike, ready to run. The images are pinned: Ubuntu 26.04's `release-20261016` cloud image
  (`5645d031…`, 859 MB) and Rocky Linux 10.2's GenericCloud (`9fc9e9ff…`, 545 MB), the second in an
  add-on of its own, `linux-vm-rh`, on the one lesson that uses it. Everything the VM lessons print
  is listed in `courses/linux-and-networking/unverified.md` until it has been run.
  **Measured on 2026-11-09, on the aarch64 Mac, guest at 1024 MiB in a node of 2048, Docker
  Desktop at 1.9 GB.** Every step of `vm-smoke.sh` passes: SeaBIOS to SSH in 83 s, OVMF in 77 s, a
  reboot in 82 to 119 s, `mac80211_hwsim` loads, swap, a hot-plugged disk, and disks on all four
  buses. The add-on's install with the first boot takes 27 minutes; with another sandbox busy
  beside it, the first boot has run past two hours. The guest has 954 MiB, of which 160 to 320 are
  used, and the node about 1.2 GiB. Getting there took four fixes: the root disk's boot index (an
  empty SATA disk was tried first), wait-online masked (logins waited on it through iSCSI), kdump's
  initramfs kept (it was rebuilt at every boot) and SSH probes that give up on a dead connection.
  The guest boots 7.0.0-43, the archive's newest at prepare time, not the image's 7.0.0-38. Not yet
  tried: `-kernel` with a cross-built kernel, and the Rocky image.
- **The command inventory, again, done on 2026-10-28.** Read from the bare base
  (`ea7938806a2b`) and then with `linux-shell` on it. The bare base has 583 programs: 582 of the
  655 the first list had (it counted `ip` twice, as 656), and `docker-init`, from Docker's
  `--init`, which is left out. The other 73 were the Git add-on's and those of systemd, `adduser`,
  GnuPG, OpenSSH, `patch`, `ucf` and a Perl packaging helper, which the base no longer installs. `linux-shell` adds 36, `adduser` among
  them, and makes `awk` gawk and `vi` Vim.
- **Which packages Ubuntu 26.04 still has, done on 2026-10-31.** Read from the pinned snapshot's
  indexes for amd64 and arm64 (`resolute`, `-updates` and `-security`, main and universe). All
  are there but `ntpdate`, whose place `ntpsec-ntpdate` takes: ISC `dhcpd` (`isc-dhcp-server`
  4.4.3-P1) beside Kea 3.0.3, `xinetd`, TCP wrappers (`tcpd` and `libwrap0` 7.6.q), Pure-FTPd
  1.0.50, `lsdev` (procinfo), `iotop-c`, `iptraf-ng`, `dracut`, `kdump-tools`, `targetcli-fb` and
  `tgt`, `bpftrace` 0.25, `linux-tools-generic` (7.0.0-38) for the VM's kernel, `tshark` 4.6,
  Suricata 8.0, AIDE 0.19 and pebble 2.6. `syslinux` and `grub-pc` are amd64 only; `isolinux`,
  `pxelinux` and `syslinux-common` are on both. Anything missing is taught from configuration and
  from output captured where it still runs, as §2 says. `linux-net`'s were proved on 2026-10-30,
  with no `Remv` line; `wireless-tools` (`iwconfig`, `iwlist`) is gone from 26.04, so the wireless
  lesson needs another source for the two. `linux-services`'s packages, Pure-FTPd aside, simulate
  in a node with `linux-shell` as 182 packages and 310 MB, with no `Remv` line; on the bare base
  they install as 185 packages, 70.7 MB to download and 311 MB on disk. Pure-FTPd conflicts with
  every other `ftp-server`, vsftpd among them, so `linux-services` only downloads it to
  `/srv/pure-ftpd`, with what it needs that the node lacks (`pure-ftpd-common`, `openbsd-inetd`,
  `update-inetd` and `tcpd`, 362 KB), and its lesson installs it in the lab machine in vsftpd's
  place.
- **`linux-services` in the lab machine, done on 2026-10-31.** In a node with `linux-shell`,
  `linux-lab` and `linux-services`, each server was started alone in the lab machine with
  `systemctl start`, read, and stopped: BIND (`named`), Unbound, dnsmasq, Kea's DHCPv4 and DHCPv6
  servers, radvd, Apache, nginx, HAProxy, Squid, `smbd`, the NFS server, autofs, vsftpd, Postfix,
  Dovecot, slapd, SSSD, OpenVPN, strongSwan, fail2ban, ufw, firewalld and certbot's timer start
  and stop with no failed unit, and so does Pure-FTPd once installed from `/srv/pure-ftpd`.
  Postfix, SSSD and radvd were given a minimal configuration first, as their lessons will write:
  Postfix is left unconfigured, and SSSD and radvd ship none. Three findings for the lessons:
  `nmbd` is skipped by its unit's own check, since Samba as installed has `disable netbios = yes`,
  which the NetBIOS lesson turns off; fail2ban's stop fails when it comes before the server has
  made its socket, so a check waits for `fail2ban-client ping`; and firewalld fails to start with
  its IPv6 reverse-path filter on, whose rule needs `fib` in the inet family, so `linux-services`
  sets `IPv6_rpfilter=no` and the firewalld lesson says why. `systemd-resolved` joined
  `linux-services` on 2026-10-31 for the DNS module (a throwaway install in a bare node exits 0,
  cannot replace the `resolv.conf` Docker mounts, and leaves a copy in `/run/systemd/resolve`,
  which the remove deletes), so the lab machine boots it as a stock Ubuntu does, and dnsmasq then
  fails to start there with port 53 in use on 127.0.0.53, as it does on a stock Ubuntu: its lesson
  sets `bind-interfaces` or turns resolved's stub listener off.
- **What the node's kernel has, done on 2026-10-30.** Read from `/proc/config.gz` (6.12.76-linuxkit
  on aarch64, with no `/lib/modules`, so only what is built in) and tried in a network namespace of
  the node. Present: the TBF, HTB, SFQ, PRIO, HFSC, RED, netem and ingress qdiscs; the u32, fw,
  matchall and BPF classifiers, with the police, mirred and gact actions; bridges with VLAN
  filtering, 802.1Q, bonding, macvlan, ipvlan, VXLAN, Geneve, GRE, IP-in-IP, WireGuard, TUN and
  TAP; policy routing, multipath routes, nexthop objects and MPLS; IPVS with rr, wrr and sh;
  nf_tables with conntrack, NAT, sets, maps, counters, limits, `ct count`, reject, MSS clamping to
  `rt mtu`, numgen, queue and tracing, and `fib` in the `ip` and `ip6` families; iptables over
  nf_tables with the xt matches and targets, TCPMSS among them, and `iptables-legacy`; XFRM with
  ESP; and `NFSD`. Absent: BBR (reno and cubic only), the fq, fq_codel and cake qdiscs (a veth
  starts with noqueue), the flower classifier, IFB, VRF, team, XFRM interfaces, TCP MD5 signatures,
  every conntrack helper, nf_tables' quota, socket and flowtables and `fib` in the `inet` family,
  and IPVS's lc. In a namespace `nf_conntrack_max` is read-only, and a `log` rule counts packets
  but writes nothing to the kernel's log, whose switch for other namespaces is the Docker host's;
  `log group` to ulogd2 and `nft monitor trace` work. So `congestion-control` and
  `connection-tracking` move to the VM (§7). The other lessons stay, use what is present, and say
  in a sentence what this kernel lacks where a reader would reach for it: fq_codel in
  `traffic-shaping`, BGP passwords in `bgp`, XFRM interfaces in `ipsec`, lc in
  `load-balancing-with-ipvs`, and a plain `log` rule in `logging-and-tracing-rules`, which logs
  through ulogd2.
- **What overlayfs allows, done on 2026-10-28.** The node's root is overlayfs over the Docker
  host's ext4, which might have refused `chattr` flags, ACLs or quotas that ext4 allows. Tried as
  `learner` in `~/lab` and, to compare, in `~/.local/share`, an ext4 volume: `setfacl -m` and
  `setfacl -d -m` and `getfacl`, `sudo chattr +i` (a write then fails with `Operation not
  permitted`) and `+a`, `lsattr`, and `setfattr -n user.…` with `getfattr` behave the same on both.
  So the ACL, attributes and xattr lessons work in `~/lab`. Quotas are taught in
  `disks-and-filesystems`, in the VM. The lab machine's own `/`, an overlay, and its `/tmp`, a
  tmpfs, refuse `setfacl` with `Operation not supported`, though `chattr` works there; `~/lab`,
  bound in from the node, takes ACLs in the machine too. A lab task that needs an ACL works in
  `~/lab`.
- **Add-on sizes.** Each is measured when it is built, and none may be larger than the SQL add-on,
  about 1.5 GB on disk. One that is gets split by module. `linux-services`, the largest, is 311 MB,
  so none is split.
- **`pebble` in the image, found on 2026-10-31.** `/usr/bin/pebble`, owned by no package, is
  Canonical's Pebble service manager, not Let's Encrypt's ACME test server. No step of the profile
  puts it there: the pinned `ubuntu:26.04` image is built with rockcraft, and its second layer is
  a rock's control layer, which brings it. Ubuntu's `pebble` package (2.6.0, universe) is the ACME
  server, and dpkg writes it over the unowned file, so `linux-services` keeps the image's copy and
  puts it back when it comes off. The TLS lessons use the package's.
- **Build order.** The shell and scripting parts (10 modules, 77 lessons) need `linux-shell` and
  Bash in the terminal; their accounts, cron and logging lessons also need the lab machine, so the
  first spike comes before them. The VM modules wait for the second spike. The plan sets the rest.
- **LPIC-2 5.0.** If the draft goes live it adds Ansible, ZFS, WireGuard, systemd security and PKI,
  and drops Capacity Planning, Squid and FTP. WireGuard, systemd security and PKI are already here.
  Ansible and ZFS would go to the follow-up courses in §4, and this document would be updated.

## 11. Calls made in this revision

The owner chose: no profile of the course's own, systemd in an nspawn machine, a course setting
for Bash, and add-ons installed when a lesson is reached, not ahead of it. These were settled
without them, and each can change before the plan:

- The lab machine is booted from the node's own files, not from an image of its own, so add-ons
  stay independent and the machine needs no second build.
- Six add-ons, split by part. `linux-shell` is on the course's line, so the first lesson installs
  it; it is small, and it carries the course's reset for the node.
- Vim takes `vi` and `vim` from Neovim through `linux-shell`, which outlives the course as every
  add-on does. The Git course's lessons type the same keys in either editor.
- Machines are named `lab1` to `lab3` after their nodes, on `10.200.N.0/24`.
- Services are disabled in the lab machine until a lesson starts them.
- Lessons that add accounts or edit `/etc` run in the lab machine, even in the early parts.
- A lab machine boot must take ten seconds or less, and an add-on may be no larger than the SQL
  add-on.
