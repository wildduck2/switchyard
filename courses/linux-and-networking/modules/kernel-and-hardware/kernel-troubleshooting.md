---
id: kernel-troubleshooting
title: "When the kernel fails"
summary: "Reading the kernel's own log, what an oops is and how to read one with a small module that causes it, taint flags, when an oops becomes a panic and how a panicked machine comes back, the magic SysRq keys, and capturing a crashed kernel's memory with kdump to read it later with crash."
minutes: 40
objectives:
  - Read the kernel's log with `dmesg` and `journalctl -k`, and its levels
  - Read an oops, and find which function failed and why
  - Read the taint flags, and say what they mean to a bug report
  - Control how a machine reacts with `kernel.panic` and `kernel.panic_on_oops`
  - Use the magic SysRq keys through `/proc/sysrq-trigger`, and say when
  - Say how kdump captures a crashed kernel's memory, set it up, and find the dump
sources:
  - title: "Bug hunting: reading an oops"
    url: https://docs.kernel.org/admin-guide/bug-hunting.html
  - title: "Tainted kernels"
    url: https://docs.kernel.org/admin-guide/tainted-kernels.html
  - title: "Linux Magic System Request Key Hacks"
    url: https://docs.kernel.org/admin-guide/sysrq.html
  - title: "Documentation for kdump"
    url: https://docs.kernel.org/admin-guide/kdump/kdump.html
  - title: "dmesg(1)"
    url: https://man7.org/linux/man-pages/man1/dmesg.1.html
resources:
  - title: "Ubuntu's kernel crash dump documentation"
    url: https://ubuntu.com/server/docs/kernel-crash-dump
    kind: docs
    note: "Ubuntu's kdump-tools: its settings and how to test it."
  - title: "crash(8)"
    url: https://man7.org/linux/man-pages/man8/crash.8.html
    kind: reference
    note: "The tool for reading a dump: its commands are listed here."
---

## When it is the kernel's fault

When a program crashes, the kernel cleans up, and writes a line in a log. When the kernel itself has a bug, there is nothing above it to clean up. So a part of the kernel called the **oops** handler stops what it was doing, writes down as much as it can, and tries to carry on. If it cannot, the result is a **panic**, and the machine stops.

This lesson causes crashes on purpose, in the virtual machine, where nothing you need is running. Reading these reports is how to tell a bad driver from a bad disk, and it is what a kernel developer will first ask for.

Most of this runs from the node, through `vm run`, because the machine will die in mid-command.

## The kernel's log

The kernel keeps a ring buffer of messages in memory, in a fixed space, where the oldest fall off when it fills. Two commands read it:

```console runnable
$ vm run 'dmesg | head -n 3 | cut -d" " -f2- | cut -c1-70'
Linux version 7.0.0-38-generic (buildd@lcy02-amd64-041) (x86_64-linux-
Command line: BOOT_IMAGE=/vmlinuz-7.0.0-38-generic root=LABEL=cloudim
KERNEL supported cpus:

$ vm run 'dmesg --level=err,warn | wc -l'
7

$ vm run 'dmesg -T | tail -n 1 | cut -c1-1'
[

$ vm run 'journalctl -k -b -n 1 --no-pager -o cat | cut -c1-60; journalctl -k -p err -b --no-pager | wc -l'
systemd-journald[364]: Time spent on flushing to /var/log/jo
1

$ vm run 'cat /proc/sys/kernel/printk'
4	4	1	7
```

| Tool | Reads | Worth knowing |
| --- | --- | --- |
| `dmesg` | The ring buffer | `-T` gives human times, `-w` follows, `--level=err,warn` filters |
| `journalctl -k` | The journal's copy | `-b -1` reads the *previous* boot, which the ring buffer has forgotten |

Levels run from `emerg` (0) to `debug` (7), and the first number in `/proc/sys/kernel/printk` says what gets printed on the console. `4` means only those more severe than `warning`.

Reading the previous boot needs a persistent journal, from the logging module. A machine that froze has often left its last words there.

## Causing an oops

A module runs in the kernel, so a small module can break it. This one reads from address 0, which is a mistake every C programmer has made:

```console runnable
$ vm run 'mkdir -p /root/oops; printf "%s\n" "#include <linux/module.h>" "static int bad_value(int *p) { return *p; }" "static int __init oops_init(void) { pr_info(\"oops: about to read NULL\\\\n\"); return bad_value(NULL); }" "module_init(oops_init);" "MODULE_LICENSE(\"GPL\");" > /root/oops/oops.c; echo "obj-m := oops.o" > /root/oops/Makefile; make -s -C /lib/modules/$(uname -r)/build M=/root/oops modules 2>&1 | tail -n 1; ls /root/oops/oops.ko'
/root/oops/oops.ko
```

Load it, and it reads from 0:

```console runnable
$ vm run 'insmod /root/oops/oops.ko; echo "said $?"'
Segmentation fault
said 139

$ vm run 'cat /proc/sys/kernel/tainted; dmesg | grep -A 28 "BUG: kernel NULL" | cut -d"]" -f2- | cut -c1-74'
12416
 BUG: kernel NULL pointer dereference, address: 0000000000000000
 #PF: supervisor read access in kernel mode
 #PF: error_code(0x0000) - not-present page
 PGD 0 P4D 0 
 Oops: Oops: 0000 [#1] SMP PTI
 CPU: 1 UID: 0 PID: 1647 Comm: insmod Tainted: G           OE      7.0.0-38-generic #38-Ubuntu PREEMPT_DYNAMIC 
 Hardware name: QEMU Standard PC (Q35 + ICH9, 2009), BIOS 1.16.3-debian 04/01/2014
 RIP: 0010:oops_init+0x1a/0xff0 [oops]
 Code: Unable to access opcode bytes at 0xffffffffc0394ff0.
 RSP: 0018:ffffc90000d17b18 EFLAGS: 00000246
 RAX: 0000000000000019 RBX: 0000000000000000 RCX: 0000000000000000
 RDX: 0000000000000000 RSI: 0000000000000000 RDI: 0000000000000000
 RBP: ffffc90000d17b20 R08: 0000000000000000 R09: 0000000000000000
 R10: 0000000000000000 R11: 0000000000000000 R12: ffffffffc0395000
 R13: ffff888003c0a200 R14: 0000000000000000 R15: ffffc90000d17ce0
 FS:  00007f2a44d1b740(0000) GS:ffff88807dd00000(0000) knlGS:0000000000000000
 CS:  0010 DS: 0000 ES: 0000 CR0: 0000000080050033
 CR2: 0000000000000000 CR3: 0000000006a2e000 CR4: 00000000000006f0
 Call Trace:
  <TASK>
  do_one_initcall+0x5e/0x340
  do_init_module+0x60/0x240
  load_module+0x1ee4/0x2190
  init_module_from_file+0x8b/0xd0
  __x64_sys_finit_module+0x10f/0x1d0
  do_syscall_64+0x76/0x180
  entry_SYSCALL_64_after_hwframe+0x76/0x7e
  </TASK>
 Modules linked in: oops(OE+) binfmt_misc nls_iso8859_1 …
```

Read it from the top, line by line, with the parts you will really use:

| Line | What it says |
| --- | --- |
| `BUG: kernel NULL pointer dereference, address: 0` | **What** went wrong, and at what address. A small address such as this means a NULL pointer, maybe with an offset |
| `#PF: supervisor read access in kernel mode` | It was a **read**, from kernel code |
| `Oops: 0000 [#1] SMP PTI` | The error code. `[#1]` says this is the first since boot, which matters, as anything after the first may just be fallout |
| `CPU: 1 … PID: 1647 Comm: insmod` | **Who** was running: this program had called the kernel |
| `Tainted: G OE` | The kernel's state: see the next section |
| `Hardware name:` | Which machine, for a bug report |
| `RIP: 0010:oops_init+0x1a/0xff0 [oops]` | **Where** it failed: this function, `0x1a` bytes in, in the module named `oops`. This is the line to find |
| The register lines | The CPU's state. `CR2` is the address it failed to read |
| `Call Trace:` | How it got there, newest at the top |
| `Modules linked in:` | What was loaded, and flags for each |

So in one breath: a NULL read, in `oops_init`, in the module `oops`, while `insmod` was loading it. Everything you would do next starts from `RIP`. In a real case, that names a driver, and the fix is a newer driver, or a report about it.

The compiler moved `bad_value` into `oops_init`, which is why it does not appear. A trace is good but not complete, and that is common.

## What the machine does next

The kernel killed that process and carried on. Look closer: this machine is still up, but something is wrong with it now:

```console runnable
$ vm run 'uname -r; lsmod | grep -c "^oops"; grep -E "^(State|Name)" /proc/1/status | wc -l'
7.0.0-38-generic
1
2

$ vm run 'lsmod | grep "^oops"; rmmod oops; echo "said $?"'
oops                   12288  1
rmmod: ERROR: Module oops is in use
said 1

$ vm run 'timeout 3 insmod /root/oops/oops.ko; echo "said $?"'
insmod: ERROR: could not insert module /root/oops/oops.ko: File exists
said 1
```

The module never finished loading, and now it can never be unloaded. Locks it held may never be let go. A machine that has had an oops should be treated as unreliable, and restarted when convenient.

**Taint** is how the kernel keeps track of that. It is a number in which each bit records something that happened, and it never goes back:

```console runnable
$ vm run 'n=$(cat /proc/sys/kernel/tainted); for b in 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18; do [ $(( (n >> b) & 1 )) = 1 ] && echo "bit $b"; done'
bit 7
bit 12
bit 13
```

| Bit | Letter | Meaning |
| --- | --- | --- |
| 0 | `P` / `G` | Proprietary module loaded, or `G` for none |
| 1 | `F` | A module was forced in |
| 7 | `D` | **An oops has happened** |
| 9 | `W` | A kernel warning has happened |
| 12 | `O` | An out-of-tree module was loaded |
| 13 | `E` | An unsigned module was loaded |

Kernel developers often will not look at a report that has `P`, `O` or `E`, as they cannot see the code behind it. So reproduce a bug on a clean kernel first.

## When it should panic

An oops the kernel survives may leave a machine that is slowly going bad, doing wrong things while still answering pings. On servers that have a partner ready to take over, a fast death is often better. Two parameters arrange that:

| Parameter | Value here | Meaning |
| --- | --- | --- |
| `kernel.panic_on_oops` | `0` | `1` makes any oops a panic |
| `kernel.panic` | `0` | Seconds after a panic until it reboots. `0` means it stops forever |
| `kernel.softlockup_panic` | `0` | Panic if a CPU is stuck in the kernel |
| `kernel.hung_task_panic` | `0` | Panic if a process stays stuck for too long |

A machine with `panic_on_oops=1` and `panic=10` reboots itself ten seconds after any kernel bug. Try it: this needs a fresh machine, as the old one's module is stuck:

```console runnable
$ vm reboot; vm run 'uname -r; uptime -s > /tmp/up; sysctl -w kernel.panic_on_oops=1 kernel.panic=5'
7.0.0-38-generic
kernel.panic_on_oops = 1
kernel.panic = 5

$ vm run 'cat /proc/sys/kernel/random/boot_id' > /tmp/boot1; vm run '(sleep 1; insmod /root/oops/oops.ko) > /dev/null 2>&1 &' ; sleep 20

$ vm log | grep -E 'Kernel panic|Rebooting in' | cut -d"]" -f2- | cut -c1-70
 Kernel panic - not syncing: Fatal exception
 Rebooting in 5 seconds..

$ for i in $(seq 60); do vm run 'cat /proc/sys/kernel/random/boot_id' > /tmp/boot2 2>/dev/null && break; sleep 2; done; cmp -s /tmp/boot1 /tmp/boot2 || echo "a new boot"; rm -f /tmp/boot1 /tmp/boot2
a new boot
```

`vm log` is the machine's serial port, and that is the point of it: a panicking kernel cannot write to a disk or a network, and the only sure way to see its last words is a console that some other machine is listening to. For a real server, that is a serial console or its management card. There is also `netconsole`, which sends kernel messages over UDP with no help from the rest of the network stack.

"not syncing" means it has not written the disk's cached data, on purpose, because a broken kernel should not touch a disk.

## Magic SysRq

When a machine seems frozen, the kernel may still be alive. **SysRq** is a key combination, Alt+SysRq+letter, that the kernel handles itself, ahead of any program, as long as it can still take an interrupt. The same commands are available by writing a letter to `/proc/sysrq-trigger`:

```console runnable
$ vm run 'cat /proc/sys/kernel/sysrq; echo h > /proc/sysrq-trigger; dmesg | tail -n 1 | cut -d"]" -f2- | cut -c1-100'
176
 sysrq: HELP : loglevel(0-9) reboot(b) crash(c) terminate-all-tasks(e) memory-full-oom-kill(f) kill-all-

$ vm run 'echo m > /proc/sysrq-trigger; dmesg | grep -m 1 -E "Mem-Info" | cut -d"]" -f2-; echo t > /proc/sysrq-trigger; dmesg | grep -cE "^.*task:"; echo w > /proc/sysrq-trigger; dmesg | grep -c "blocked state"'
 Mem-Info:
 94
 1
```

| Key | Does |
| --- | --- |
| `h` | Prints help |
| `m` | Dumps memory info |
| `t` | Dumps every task and where it is |
| `w` | Dumps tasks stuck in the `D` state |
| `l` | Dumps what each CPU is doing |
| `f` | Runs the OOM killer |
| `s` | Syncs disks |
| `u` | Remounts everything read-only |
| `e`, `i` | Sends `TERM`, or `KILL`, to all processes except `init` |
| `k` | Kills everything on the current console |
| `r` | Takes the keyboard out of raw mode |
| `b` | Reboots at once, with no sync |
| `o` | Powers off |
| `c` | Crashes, for testing kdump |

The classic way to get out of a frozen machine is to go through them slowly, with some seconds between each, in the order **R E I S U B**: take the keyboard back, terminate, kill, sync, unmount, reboot. "Reboot even if system utterly broken" is one way to remember it, and it does far less damage than a power button.

`kernel.sysrq` says which are allowed. `1` is all of them, `0` none, and anything else is a sum of bits. Ubuntu's `176` is 16 + 32 + 128: sync, read-only and reboot. Writing to `/proc/sysrq-trigger` as root always works, whatever that says, and that is what let this run.

## kdump

An oops report tells you where, and sometimes that is not enough to tell you why. **kdump** saves the whole of memory when the kernel panics, for reading later. It is a clever arrangement:

1. At boot, a small part of memory is set aside, given by the word `crashkernel=` on the command line.
2. A second kernel and initramfs are loaded there, with `kexec`, ready to go, and do nothing.
3. When the first kernel panics, it jumps straight to the second, without any firmware reset, so memory is unchanged.
4. The second kernel sees the first one's memory as a file, `/proc/vmcore`, and `makedumpfile` writes a compressed copy under `/var/crash`.
5. It reboots.

Installed already here, as `linux-crashdump` and `kdump-tools`. It needs a reboot to set its memory aside, so stop the machine and boot it again with the crash kernel's word. A quarter of this machine's 1 GiB is enough for the second kernel:

```console runnable
$ vm stop; vm boot --append 'root=LABEL=cloudimg-rootfs ro console=ttyS0 crashkernel=256M'

$ vm run 'grep -o "crashkernel=[^ ]*" /proc/cmdline; dmesg | grep -m 1 "crashkernel reserved\|Reserving" | cut -d"]" -f2- | cut -c1-70; cat /sys/kernel/kexec_crash_size'
crashkernel=256M
 crashkernel reserved: 0x000000002f000000 - 0x000000003f000000 (256 MB)
268435456

$ vm run 'kdump-config show | grep -E "^(DUMP_MODE|USE_KDUMP|KDUMP_COREDIR|current state)"; grep -E "^(USE_KDUMP|KDUMP_COREDIR)" /etc/default/kdump-tools; kdump-config status'
DUMP_MODE:              kdump
USE_KDUMP:              1
KDUMP_COREDIR:          /var/crash
current state:          ready to kdump
USE_KDUMP=1
current state   : ready to kdump
```

`ready to kdump` means that the second kernel is loaded. Test it with `c`, the one that crashes. The machine dies, the second kernel starts, writes the dump, and reboots. All of that takes a while under emulation, so give it some time:

```console runnable
$ vm run '(sleep 1; echo c > /proc/sysrq-trigger) > /dev/null 2>&1 &'; sleep 30

$ vm log | grep -E 'sysrq: Trigger a crash|Kernel panic|saving vmcore|Copying data' | cut -d"]" -f2- | cut -c1-70 | head -n 3
 sysrq: Trigger a crash
 Kernel panic - not syncing: sysrq triggered crash
 kdump-tools[323]: Starting kdump-tools:  * running makedumpfile -F -c -d 31 /proc/vmcore …

$ for i in $(seq 90); do vm run 'ls /var/crash/2*/dump.* > /dev/null 2>&1' && break; sleep 5; done; vm run 'ls /var/crash/*/; du -sh /var/crash/*/dump.* | cut -f1'
dmesg.202611071432
dump.202611071432
51M
```

Two files come out: **`dmesg.*`**, the log up to the crash, as text, and **`dump.*`**, the memory. `-d 31` told `makedumpfile` to leave out pages that hold no kernel data, and that is why a 3 GB machine made a dump of only about 50 MB. The tail of the text file already answers most questions, and is what to read first:

```console runnable
$ vm run 'grep -E "Kernel panic|RIP:" /var/crash/*/dmesg.* | head -n 2 | cut -d"]" -f2- | cut -c1-70'
 Kernel panic - not syncing: sysrq triggered crash
 RIP: 0010:sysrq_handle_crash+0x1a/0x20

$ vm stop
```

For the dump, the tool is **`crash`**, which takes the dump and a `vmlinux` with debug symbols, from the `linux-image-*-dbgsym` package, and it opens a prompt. In it, `bt` shows the failing stack, `ps` the processes, `log` the kernel's log, and `mod` the modules. That package is over 1 GB, so this lesson stops here. On a production server, the dump goes with the bug report.

```quiz
id: kt-rip
question: "In an oops, which line tells you which function failed?"
options:
  - "`Hardware name:`"
  - text: "`RIP:`, as in `RIP: 0010:oops_init+0x1a/0xff0 [oops]`"
    correct: true
  - "`RAX:`"
  - "`CR3:`"
explain: "RIP is the instruction pointer: that function, that many bytes in, in the module named in brackets. The call trace below it shows how it got there."
```

```quiz
id: kt-first
question: "A log has three oopses, numbered `[#1]`, `[#2]` and `[#3]`. Which should you read?"
options:
  - "`[#3]`, as it is the latest"
  - text: "`[#1]`, as the later ones are often fallout from it"
    correct: true
  - "All three equally"
  - "None, as the machine has already recovered"
explain: "After the first, the kernel is in an unknown state, with locks held by a dead process. The later ones may tell you nothing about the cause."
```

```quiz
id: kt-taint
question: "`/proc/sys/kernel/tainted` is not 0. What does it mean?"
options:
  - "The kernel has been hacked"
  - "The kernel needs a reboot now"
  - text: "Something has happened that a bug report needs to mention: an oops, an out-of-tree module, an unsigned module and so on"
    correct: true
  - "A disk has errors"
explain: "It is a set of bits that never clear until reboot. Often it is innocent, such as a dkms module. Its point is the record, and developers read it first."
```

```quiz
id: kt-kdump
question: "Why does kdump load a second kernel in advance, in memory set aside at boot?"
options:
  - "To save time at the next reboot"
  - text: "After a panic, the broken kernel cannot be trusted. It jumps to a clean one, with no firmware reset, and memory is left to read"
    correct: true
  - "So the dump goes to a network drive"
  - "It is a spare in case the first fails to boot"
explain: "A firmware reset could lose memory, and the crashed kernel cannot be trusted to write a file. The second kernel reads the first's memory from /proc/vmcore."
```

```quiz
id: kt-sysrq
question: "A machine is frozen, and has no network. Which of these is the best way to restart it, if the keyboard still answers?"
options:
  - "Hold the power button"
  - text: "Alt+SysRq, slowly, with R E I S U B"
    correct: true
  - "Ctrl+Alt+Del"
  - "Unplug it from the wall"
explain: "It syncs and remounts read-only before rebooting, if `kernel.sysrq` allows those. A power button does neither."
```

## The commands

| Command | What it does |
| --- | --- |
| `dmesg -T`, `-w`, `--level=err,warn` | Reads the kernel's ring buffer |
| `journalctl -k -b -1` | Reads the kernel's log from the previous boot |
| `cat /proc/sys/kernel/tainted` | Shows the taint number |
| `sysctl kernel.panic_on_oops kernel.panic` | Sets whether to panic, and when to reboot |
| `echo KEY > /proc/sysrq-trigger` | Runs a SysRq command |
| `kdump-config status`, `show`, `test` | Shows whether kdump is ready |
| `crash VMLINUX DUMP` | Reads a dump |

```mistakes
- **Reading the last oops first.** `[#1]` is the one that counts, and scrolling up is what to do.
- **Reading `dmesg` after a reboot.** It holds only this boot. `journalctl -k -b -1`, with a persistent journal, has the last one.
- **Carrying on after an oops.** It seemed to work, and something is now in an unknown state. Plan a restart.
- **Blaming the kernel's top line.** A NULL deref in a filesystem can come from a bad disk or bad memory. Read `Hardware Error` and `I/O error` lines before it.
- **Trusting kdump you never tested.** Run `echo c` on a test machine, when you set it up. A `crashkernel=` too small fails silently until you need it.
- **Turning on `panic_on_oops` with no reboot timer.** `kernel.panic=0` means it just sits there, stopped, until someone arrives.
```

## Practice

```task
id: kt-read
title: Read an oops
goal: |
  `/home/learner/oops.txt` holds an oops, saved from a machine you do not have. Read it, and write `/home/learner/verdict.txt`, with four lines:

  1. The name of the function that failed.
  2. The name of the module it was in.
  3. The name of the program running when it happened.
  4. The address it tried to read, written as the log writes it, with no spaces.
setup: |
  printf '%s\n' 'BUG: kernel NULL pointer dereference, address: 0000000000000038' '#PF: supervisor read access in kernel mode' '#PF: error_code(0x0000) - not-present page' 'Oops: Oops: 0000 [#1] SMP PTI' 'CPU: 3 UID: 0 PID: 90214 Comm: backupd Tainted: P           OE      6.12.8 #1' 'Hardware name: Example Server R740/0DY2X0, BIOS 2.19.1 06/12/2024' 'RIP: 0010:vbd_read_superblock+0x4c/0x120 [vendorfs]' 'RSP: 0018:ffffc90004e2fb40 EFLAGS: 00010246' 'CR2: 0000000000000038 CR3: 000000011d2c8000 CR4: 00000000000006e0' 'Call Trace:' ' <TASK>' ' vendorfs_mount+0x8a/0x130 [vendorfs]' ' legacy_get_tree+0x28/0x50' ' vfs_get_tree+0x29/0xd0' ' path_mount+0x4a2/0xa90' ' __x64_sys_mount+0x103/0x140' ' do_syscall_64+0x76/0x180' ' </TASK>' 'Modules linked in: vendorfs(POE) nvme xfs' > /home/learner/oops.txt
  rm -f /home/learner/verdict.txt
hints:
  - 'The `RIP:` line gives the function, then the module in brackets.'
  - '`Comm:` gives the program.'
  - 'The first line, or `CR2`, gives the address.'
checks:
  - name: the answers
    run: |
      cat /home/learner/verdict.txt
    expect: |
      vbd_read_superblock
      vendorfs
      backupd
      0000000000000038
solution: |
  printf '%s\n' vbd_read_superblock vendorfs backupd 0000000000000038 > /home/learner/verdict.txt
```

```task
id: kt-panic
title: Reboot ten seconds after any kernel bug
goal: |
  In the virtual machine, make these settings last, with one file in `/etc/sysctl.d/`, and load them now:

  - Any oops becomes a panic.
  - A panic reboots the machine after 10 seconds.

  Then write `/home/learner/taint.txt`, holding this machine's current taint value, which should be `0`.
setup: |
  vm stop
hints:
  - 'The parameters are `kernel.panic_on_oops` and `kernel.panic`.'
  - '`sudo sysctl --system` loads them.'
  - 'The taint number is in `/proc/sys/kernel/tainted`.'
checks:
  - name: both are set now
    run: |
      vm run 'sysctl -n kernel.panic_on_oops kernel.panic'
    expect: |
      1
      10
    timeout: 300
  - name: the settings are in a file
    run: |
      vm run 'grep -hE "^kernel\.panic(_on_oops)? *= *(1|10)$" /etc/sysctl.d/*.conf | wc -l'
    expect: "2"
  - name: the taint was recorded
    run: |
      vm run 'cat /home/learner/taint.txt'
    expect: "0"
solution: |
  vm run 'printf "kernel.panic_on_oops = 1\nkernel.panic = 10\n" > /etc/sysctl.d/70-panic.conf; sysctl -q --system'
  vm run 'cat /proc/sys/kernel/tainted > /home/learner/taint.txt'
```

```task
id: kt-sysrq-task
title: Ask the kernel, and limit the keyboard
goal: |
  In the virtual machine, use SysRq through `/proc/sysrq-trigger`, and do the following:

  1. Dump memory information to the kernel's log, with the key for it.
  2. Save the line that begins `Mem-Info:` and the line after it, without the bracketed times, to `/home/learner/mem.txt`.
  3. Make the machine allow only sync, unmount and reboot from the keyboard. The `kernel.sysrq` value for these is `176`, which may already be set. Write it in a new file `/etc/sysctl.d/70-sysrq.conf`.
setup: |
  vm stop
hints:
  - 'The key is `m`: `echo m | sudo tee /proc/sysrq-trigger`.'
  - '`dmesg --notime | grep -A 1 "^Mem-Info:"` reads it with no times.'
  - 'The file holds `kernel.sysrq = 176`.'
checks:
  - name: the log has it
    run: |
      vm run 'dmesg | grep -c "Mem-Info:" | awk "\$1 > 0 {print \"yes\"}"'
    expect: "yes"
    timeout: 300
  - name: the file has it
    run: |
      vm run 'head -n 1 /home/learner/mem.txt; wc -l < /home/learner/mem.txt'
    expect: |
      Mem-Info:
      2
  - name: the setting lasts
    run: |
      vm run 'cat /etc/sysctl.d/70-sysrq.conf; sysctl --system > /dev/null; sysctl -n kernel.sysrq'
    expect: |
      kernel.sysrq = 176
      176
solution: |
  vm run 'echo m > /proc/sysrq-trigger'
  vm run 'dmesg --notime | grep -m 1 -A 1 "^Mem-Info:" > /home/learner/mem.txt'
  vm run 'echo "kernel.sysrq = 176" > /etc/sysctl.d/70-sysrq.conf; sysctl -q --system'
```
