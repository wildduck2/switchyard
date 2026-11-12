---
id: kernel-parameters
title: "Kernel parameters"
summary: "The settings a running kernel exposes in /proc/sys: reading and changing them with sysctl, making changes last with /etc/sysctl.conf and /etc/sysctl.d, the order files are read in, which settings belong to a network namespace, and the ones worth knowing."
minutes: 30
objectives:
  - Read and set a parameter with `sysctl` and through `/proc/sys`
  - Say how a parameter's name maps to a path
  - Make a setting last with `/etc/sysctl.d/`, and say what order the files are read in
  - Say which parameters belong to a network namespace, and show that they do
  - Name the parameters a system administrator meets most
sources:
  - title: "sysctl(8)"
    url: https://man7.org/linux/man-pages/man8/sysctl.8.html
  - title: "sysctl.d(5)"
    url: https://man7.org/linux/man-pages/man5/sysctl.d.5.html
  - title: "Documentation for /proc/sys"
    url: https://docs.kernel.org/admin-guide/sysctl/index.html
  - title: "Documentation for /proc/sys/kernel/"
    url: https://docs.kernel.org/admin-guide/sysctl/kernel.html
  - title: "IP sysctl"
    url: https://docs.kernel.org/networking/ip-sysctl.html
resources:
  - title: "Documentation for /proc/sys/vm/"
    url: https://docs.kernel.org/admin-guide/sysctl/vm.html
    kind: docs
    note: "What each memory setting does, swappiness and the dirty ratios among them."
---

## A kernel's settings

A kernel has two kinds of setting: those decided when it was built, from the first lesson, and those you can change while it runs. The second kind appears as files under **`/proc/sys/`**, and writing to one changes the kernel at once:

```console runnable
$ vm

$ ls /proc/sys
abi  debug  dev  fs  kernel  net  user  vm

$ ls /proc/sys/kernel | wc -l
143

$ cat /proc/sys/kernel/hostname
vm

$ cat /proc/sys/kernel/pid_max
4194304

$ cat /proc/sys/vm/swappiness
60
```

| Folder | Settings for |
| --- | --- |
| `/proc/sys/kernel/` | The kernel's core: its name, process limits, panics |
| `/proc/sys/vm/` | Virtual memory: swapping, flushing, overcommit |
| `/proc/sys/net/` | Networking: forwarding, TCP, buffers |
| `/proc/sys/fs/` | Filesystems: how many files may be open |
| `/proc/sys/dev/`, `abi/`, `debug/`, `user/` | Devices, compatibility, debugging, namespace limits |

Some kernels have one more, `crypto/`, for the crypto policy of a machine certified for FIPS. Ubuntu's kernel is built without that, so it has none.

## sysctl

**`sysctl`** is the same data with a name in place of the path. Slashes become dots:

```console runnable
$ sysctl kernel.hostname
kernel.hostname = vm

$ sysctl -n vm.swappiness
60

$ sysctl -a 2>/dev/null | wc -l
1072

$ sysctl -a 2>/dev/null | grep -E '^net.ipv4.tcp_(syncookies|fin_timeout) '
net.ipv4.tcp_fin_timeout = 60
net.ipv4.tcp_syncookies = 1

$ sudo sysctl -w vm.swappiness=30
vm.swappiness = 30

$ cat /proc/sys/vm/swappiness
30

$ echo 60 | sudo tee /proc/sys/vm/swappiness
60

$ sysctl -n vm.swappiness
60
```

- `sysctl NAME` reads, `-n` leaves out the name, and `-a` prints the lot.
- `sysctl -w NAME=VALUE` writes. A file written with `echo` is exactly the same, as `sysctl` just opens the path.
- The change applies immediately, and only until the next boot, because `/proc` is the kernel's memory.

`sudo echo 60 > /proc/sys/…` does not work: the shell opens the file before `sudo` runs, as you. That is why `tee` is here, and it is a reason to prefer `sysctl -w`.

Some are refused, and each kind says why:

```console runnable
$ sudo sysctl -w kernel.osrelease=9.9; echo "said $?"
sysctl: setting key "kernel.osrelease": Operation not permitted
said 0

$ sudo sysctl -w vm.swappiness=999; echo "said $?"
sysctl: setting key "vm.swappiness": Invalid argument
said 1

$ sudo sysctl -w no.such.key=1; echo "said $?"
sysctl: cannot stat /proc/sys/no/such/key: No such file or directory
said 1
```

Watch the first one's status. `sysctl` printed that it was refused and still said `0`, so a script cannot trust its status alone. The other two said `1`. To know a write took, read the value back.

## Making it last

At boot, `systemd-sysctl.service` reads settings from files, and these are the places, with later files winning:

| Path | Who writes it |
| --- | --- |
| `/usr/lib/sysctl.d/*.conf` | Packages. Do not edit these |
| `/run/sysctl.d/*.conf` | Generated, for this boot only |
| **`/etc/sysctl.d/*.conf`** | You. A file here with the same name replaces the one in `/usr/lib` |
| `/etc/sysctl.conf` | The old single file. `sysctl --system` reads it after all the others, if it is there, and `systemd-sysctl` does not read it at all. Ubuntu 26.04 has none |

All the files in those folders are sorted by name together, whichever folder they are in, so `10-` runs before `99-`, and the last value for a name wins. Each line is one setting, and a `-` in front means do not complain if it cannot be set:

```console runnable
$ ls /etc/sysctl.d /usr/lib/sysctl.d
/etc/sysctl.d:
99-cloudimg-ipv6.conf  README.sysctl

/usr/lib/sysctl.d:
10-apparmor.conf         50-default.conf  55-bufferbloat.conf       55-ipv6-privacy.conf      55-magic-sysrq.conf  55-network-security.conf  55-zeropage.conf
10-coredump-debian.conf  50-pid-max.conf  55-console-messages.conf  55-kernel-hardening.conf  55-map-count.conf    55-ptrace.conf

$ grep -v '^#' /usr/lib/sysctl.d/55-magic-sysrq.conf | grep .; dpkg -S /usr/lib/sysctl.d/55-magic-sysrq.conf
kernel.sysrq = 176
procps: /usr/lib/sysctl.d/55-magic-sysrq.conf

$ ls /etc/sysctl.conf
ls: cannot access '/etc/sysctl.conf': No such file or directory
```

Ubuntu's own defaults come from the package `procps`, in `/usr/lib/sysctl.d`, so `/etc/sysctl.d` holds only what was added to this machine: one file from the cloud image, and a `README`.

Add your own, and read it back with **`sysctl --system`**, which loads everything just as boot does and says each file as it reads it:

```console runnable
$ printf '# for this course\nvm.swappiness = 10\n-no.such.key = 1\n' | sudo tee /etc/sysctl.d/60-course.conf
# for this course
vm.swappiness = 10
-no.such.key = 1

$ sudo sysctl --system | grep -E '60-course|swappiness'
* Applying /etc/sysctl.d/60-course.conf ...
vm.swappiness = 10

$ sysctl -n vm.swappiness
10
```

To load one file, use `sysctl -p FILE`. Without a name, `-p` reads `/etc/sysctl.conf` alone, and that old habit misses the folders.

It names every file it reads first, and then every value it set, in the same order, so the two lines it found are far apart in its output. `-no.such.key` said nothing at all.

Name yours so that it sorts where you want. What packages ship here is at `10-` to `55-`, so `60-` beats it, and the cloud image's `99-` file comes after yours.

Taking the file away does not take the value away:

```console runnable
$ sudo rm /etc/sysctl.d/60-course.conf; sudo sysctl -q --system; sysctl -n vm.swappiness
10

$ sudo sysctl -q -w vm.swappiness=60; sysctl -n vm.swappiness
60
```

No other file sets `vm.swappiness`, so reading them all again left it as it was. A value stays until something sets it, or until a reboot puts the kernel's own default back.

## Which ones belong to whom

Most parameters are global to the machine. But some are per **network namespace**, and that has real consequences. Make a namespace, and compare:

```console runnable
$ sudo ip netns add ns1

$ sudo sysctl -w net.ipv4.ip_forward=1
net.ipv4.ip_forward = 1

$ sudo ip netns exec ns1 sysctl net.ipv4.ip_forward
net.ipv4.ip_forward = 0

$ sudo ip netns exec ns1 sysctl -w net.ipv4.ip_forward=1
net.ipv4.ip_forward = 1

$ sudo sysctl -w net.ipv4.ip_forward=0
net.ipv4.ip_forward = 0

$ sudo ip netns exec ns1 sysctl -n net.ipv4.ip_forward
1

$ sudo sysctl -w vm.swappiness=20
vm.swappiness = 20

$ sudo ip netns exec ns1 sysctl -n vm.swappiness
20

$ sudo sysctl -q -w vm.swappiness=60
```

`net.ipv4.ip_forward` has its own value in each namespace, and `vm.swappiness` does not. Most of `net.*` is per-namespace, as each namespace has its own network stack. Count them on each side:

```console runnable
$ sudo sysctl -a 2>/dev/null | grep -c '^net\.'
761

$ sudo ip netns exec ns1 sysctl -a 2>/dev/null | grep -c '^net\.'
536

$ sudo sysctl -a 2>/dev/null | grep -c '\.enp0s7\.'
125

$ sudo sysctl -a 2>/dev/null | grep -vc '^net\.'; sudo ip netns exec ns1 sysctl -a 2>/dev/null | grep -vc '^net\.'
327
327

$ sudo ip netns del ns1
```

Each network interface has settings of its own, with its name in them, such as `net.ipv4.conf.enp0s7.forwarding`. `ns1` has only its own `lo`, and the machine's `enp0s7` is missing there, with all its settings. Everything outside `net.` is the same list on both sides, as those settings belong to the whole machine.

A container is the everyday case. It gets its own namespace, so it can set its own `net.ipv4.ip_forward`, and a setting outside does not reach it. A global one like `vm.swappiness` cannot be changed for one container, whichever way it tries. So check which kind you have, before believing a setting that "does not work".

## The ones to know

| Parameter | What it controls |
| --- | --- |
| `kernel.hostname` | The machine's name, as `hostname` shows |
| `kernel.pid_max` | The highest PID |
| `kernel.threads-max` | How many threads may exist |
| `kernel.sysrq` | Which SysRq keys work, from a later lesson |
| `kernel.panic` | Seconds to wait after a panic before rebooting. `0` means never |
| `kernel.panic_on_oops` | Whether an oops becomes a panic |
| `kernel.core_pattern` | Where core dumps go |
| `vm.swappiness` | How willing it is to swap, compared to dropping file cache |
| `vm.dirty_ratio`, `vm.dirty_background_ratio` | How much memory unwritten data may fill: background flushing starts at one, and writers block at the other |
| `vm.overcommit_memory` | Whether it hands out more memory than it has |
| `vm.min_free_kbytes` | How much it keeps free |
| `fs.file-max` | How many files may be open on the whole machine |
| `fs.inotify.max_user_watches` | The limit that file-watching programs hit |
| `net.ipv4.ip_forward` | Whether this machine routes |
| `net.ipv4.tcp_syncookies` | Protection from SYN floods |
| `net.core.somaxconn` | The longest a listen queue may be |

Those `dirty` settings are the ones most used to tune storage, and the module on storage comes back to them:

```console runnable
$ sysctl vm.dirty_ratio vm.dirty_background_ratio vm.dirty_expire_centisecs
vm.dirty_ratio = 20
vm.dirty_background_ratio = 10
vm.dirty_expire_centisecs = 3000

$ exit
logout
```

```quiz
id: kp-persist
question: "`sudo sysctl -w vm.swappiness=10` worked. After a reboot it reads 60. Why, and what is the fix?"
options:
  - text: "`-w` only changes the running kernel. Write it in a file in `/etc/sysctl.d/`"
    correct: true
  - "The kernel reset it because 10 is too low"
  - "`-w` needs `--permanent`"
  - "Write it in `/proc/sys/vm/swappiness` instead"
explain: "/proc/sys is the kernel's memory, and it starts again from its defaults at each boot, with systemd-sysctl.service then applying the files."
```

```quiz
id: kp-order
question: "`/usr/lib/sysctl.d/50-a.conf` sets `x = 1`, and `/etc/sysctl.d/40-b.conf` sets `x = 2`. Which wins?"
options:
  - "`x = 2`, as /etc always beats /usr/lib"
  - text: "`x = 1`, as the files are sorted by name across the folders, and 50 comes after 40"
    correct: true
  - "Neither, and the kernel's default stays"
  - "It is an error"
explain: "The folder decides only which of two files with the SAME name counts. Then they are all sorted by name, and the last value wins."
```

```quiz
id: kp-netns
question: "You turned `net.ipv4.ip_forward` on the host, and a container still does not forward. Why?"
options:
  - "A container cannot forward"
  - text: "It is per network namespace, so the container has its own value"
    correct: true
  - "The host needs a reboot"
  - "Containers read `/etc/sysctl.conf`"
explain: "Most of net.* is per namespace. vm.swappiness, in contrast, is global."
```

```quiz
id: kp-sudo-echo
question: "Why does `sudo echo 10 > /proc/sys/vm/swappiness` fail with `Permission denied`?"
options:
  - "That file is read-only"
  - "swappiness cannot be 10"
  - text: "The shell opens the file before `sudo` runs, as your own user"
    correct: true
  - "`echo` is not allowed under sudo"
explain: "The redirect belongs to your shell. Use `sysctl -w`, or `echo 10 | sudo tee FILE`."
```

## The commands

| Command | What it does |
| --- | --- |
| `sysctl NAME` | Reads a parameter |
| `sysctl -n NAME` | Reads the value alone |
| `sysctl -a` | Prints them all |
| `sudo sysctl -w NAME=VALUE` | Changes the running kernel |
| `sudo sysctl --system` | Loads every file, as boot does |
| `sudo sysctl -p FILE` | Loads one file |
| `cat /proc/sys/PATH` | Reads the same value as a file |
| `sudo ip netns exec NS sysctl NAME` | Reads it in a namespace |

`sysctl` is at **`/sbin/sysctl`**, which is the path older scripts write in full.

```mistakes
- **`sysctl -w` and thinking you are done.** It lasts until reboot. Add a file.
- **`sudo echo V > /proc/sys/…`.** Your shell opens that, not sudo.
- **`sysctl -p` to reload all.** It reads only `/etc/sysctl.conf`. `sysctl --system` reads the folders too.
- **Giving spaces in `-w`.** `sysctl -w a.b = 1` is three arguments. Write `a.b=1`.
- **Editing `/usr/lib/sysctl.d/`.** A package update puts it back. Copy to `/etc/sysctl.d/` under the same name to replace it.
- **Using a setting without reading what it does.** `net.ipv4.tcp_tw_recycle`, in many old tuning guides, broke clients behind NAT, and it has been gone since 4.12. `docs.kernel.org` covers the live ones.
```

## Practice

```task
id: kp-file
title: Settings that survive a reboot
goal: |
  In the virtual machine, add one file in `/etc/sysctl.d/` named `70-web.conf` so that, at each boot:

  - `net.core.somaxconn` is `8192`
  - `vm.swappiness` is `15`

  The check reboots the machine to see that it lasts.
setup: |
  vm stop
hints:
  - 'Each line is `NAME = VALUE`.'
  - '`sudo sysctl --system` loads it now, and shows whether another file overrides it.'
checks:
  - name: the file has both
    run: |
      vm run 'grep -cE "^(net\.core\.somaxconn *= *8192|vm\.swappiness *= *15)$" /etc/sysctl.d/70-web.conf'
    expect: "2"
    timeout: 300
  - name: they are set after a reboot
    run: |
      vm reboot && vm run 'sysctl -n net.core.somaxconn vm.swappiness'
    expect: |
      8192
      15
    timeout: 300
solution: |
  vm run 'printf "net.core.somaxconn = 8192\nvm.swappiness = 15\n" > /etc/sysctl.d/70-web.conf'
  vm run 'sysctl --system > /dev/null'
```

```task
id: kp-override
title: Lose to nobody
goal: |
  In the virtual machine, a file `/etc/sysctl.d/90-vendor.conf` sets `vm.dirty_ratio = 40`. You may not change or delete it, and the machine should run with `vm.dirty_ratio = 25`.

  Add a file of your own to win, without touching anything else, and load the settings so that the running kernel has that value.
setup: |
  vm stop
  vm run 'printf "vm.dirty_ratio = 40\n" > /etc/sysctl.d/90-vendor.conf; sysctl -q --system'
hints:
  - 'Files are sorted by name, and the last one wins.'
  - 'A name such as `95-mine.conf` sorts after `90-vendor.conf`.'
  - '`sudo sysctl --system` loads them all.'
checks:
  - name: the vendor's file is still there, and is unchanged
    run: |
      vm run 'cat /etc/sysctl.d/90-vendor.conf'
    expect: vm.dirty_ratio = 40
    timeout: 300
  - name: the value is 25 now
    run: |
      vm run 'sysctl -n vm.dirty_ratio'
    expect: "25"
  - name: reloading keeps it
    run: |
      vm run 'sysctl -q --system; sysctl -n vm.dirty_ratio'
    expect: "25"
solution: |
  vm run 'echo "vm.dirty_ratio = 25" > /etc/sysctl.d/95-mine.conf'
  vm run 'sysctl -q --system'
```

```task
id: kp-namespace
title: Tell a namespaced setting from a global one
goal: |
  In the virtual machine, write `/home/learner/kinds.txt`, with two lines, in the form `NAME KIND`, for the two parameters `net.ipv4.ip_forward` and `vm.swappiness`, where `KIND` is `namespace` or `global`.

  Find out by experiment rather than from this lesson: make a network namespace called `probe`, and change each value outside it to see whether the value inside follows. Put each value back afterwards, and remove the namespace.
setup: |
  vm stop
hints:
  - '`sudo ip netns add probe`, and `sudo ip netns exec probe sysctl -n NAME` reads it inside.'
  - 'Change a value outside with `sudo sysctl -w`, then read it inside.'
checks:
  - name: the answers are right
    run: |
      vm run 'sort /home/learner/kinds.txt'
    expect: |
      net.ipv4.ip_forward namespace
      vm.swappiness global
    timeout: 300
  - name: everything is put back
    run: |
      vm run 'sysctl -n net.ipv4.ip_forward vm.swappiness; ip netns list | wc -l'
    expect: |
      0
      60
      0
solution: |
  vm run 'ip netns add probe'
  vm run 'sysctl -w net.ipv4.ip_forward=1; ip netns exec probe sysctl -n net.ipv4.ip_forward; sysctl -w net.ipv4.ip_forward=0'
  vm run 'sysctl -w vm.swappiness=20; ip netns exec probe sysctl -n vm.swappiness; sysctl -w vm.swappiness=60'
  vm run 'ip netns del probe'
  vm run 'printf "net.ipv4.ip_forward namespace\nvm.swappiness global\n" > /home/learner/kinds.txt'
```
