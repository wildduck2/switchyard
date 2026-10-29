---
id: the-proc-filesystem
title: "The /proc filesystem"
summary: "Read the kernel's own account of every process. Find a process's folder in /proc, read its command line and starting environment, follow its links to its working directory, program and open files, get a deleted file back through them, read status, stat, limits and io, and see which of another user's files you may read."
minutes: 45
objectives:
  - Say what `/proc` is, a view of the kernel's data made up as it is read, and find a process's folder from its PID, `/proc/self` and `/proc/thread-self`
  - Read a process's command line and its starting environment from the NUL-separated `cmdline` and `environ`, and say why an `export` after the start does not show in `environ`
  - Follow the `cwd`, `exe`, `root` and `fd` links, read a descriptor's position in `fdinfo`, and get a deleted file or program back through them
  - Read `status`, `stat`, `limits` and `io`, and say why a script reads the name from `status` and not from `stat`
  - Say which of another user's files you may read, and why `environ`, `cwd`, `exe` and `fd` need a ptrace check
sources:
  - title: "proc(5)"
    url: https://man7.org/linux/man-pages/man5/proc.5.html
  - title: "proc_pid_cmdline(5)"
    url: https://man7.org/linux/man-pages/man5/proc_pid_cmdline.5.html
  - title: "proc_pid_environ(5)"
    url: https://man7.org/linux/man-pages/man5/proc_pid_environ.5.html
  - title: "proc_pid_cwd(5), proc_pid_exe(5) and proc_pid_root(5)"
    url: https://man7.org/linux/man-pages/man5/proc_pid_exe.5.html
  - title: "proc_pid_fd(5)"
    url: https://man7.org/linux/man-pages/man5/proc_pid_fd.5.html
  - title: "proc_pid_fdinfo(5)"
    url: https://man7.org/linux/man-pages/man5/proc_pid_fdinfo.5.html
  - title: "proc_pid_status(5)"
    url: https://man7.org/linux/man-pages/man5/proc_pid_status.5.html
  - title: "proc_pid_stat(5)"
    url: https://man7.org/linux/man-pages/man5/proc_pid_stat.5.html
  - title: "proc_pid_limits(5)"
    url: https://man7.org/linux/man-pages/man5/proc_pid_limits.5.html
  - title: "proc_pid_io(5)"
    url: https://man7.org/linux/man-pages/man5/proc_pid_io.5.html
  - title: "ptrace(2): Ptrace access mode checking"
    url: https://man7.org/linux/man-pages/man2/ptrace.2.html
  - title: "pwdx(1)"
    url: https://man7.org/linux/man-pages/man1/pwdx.1.html
resources:
  - title: "Linux kernel: The /proc Filesystem"
    url: https://docs.kernel.org/filesystems/proc.html
    kind: docs
    note: "The kernel's own guide to every file in `/proc`, with the fields of `status`, `stat` and `io` in tables, and the `hidepid` and `subset` mount options."
---

## Something to look at

`ps`, `top`, `pgrep` and `kill` take what they know about processes from one place, and this lesson reads it directly. It works in the node, from a folder of its own:

```console runnable
$ mkdir -p ~/lab/processes/the-proc-filesystem; cd ~/lab/processes/the-proc-filesystem
$ findmnt /proc
TARGET SOURCE FSTYPE OPTIONS
/proc  proc   proc   rw,nosuid,nodev,noexec,relatime
```

**`findmnt`** shows a mount: the folder it is on, **`TARGET`**, where it comes from, **`SOURCE`**, and the type of filesystem, **`FSTYPE`**. `/proc` is a filesystem of type **`proc`**, and it comes from no disk. proc(5) calls it "a pseudo-filesystem which provides an interface to kernel data structures": its files hold nothing, and the kernel writes their text at the moment something reads them. The options keep it from being a way in: `nosuid` and `nodev` make setuid bits and device files on it count for nothing, and `noexec` lets nothing on it run. `relatime` is about when a file's access time is written, which means nothing for files that are not stored.

## A folder for each process

```console runnable
$ ls /proc | head -n 12
1
5902
5903
5963
5964
7
buddyinfo
bus
cgroups
cmdline
config.gz
consoles
```

Every number is a **PID**, and its folder holds what the kernel knows about that process. `ls` sorts them as text, so `5964` comes before `7`. The node runs few processes: PID 1, the supervisor that keeps the node's services, your shell, and whatever they started. A folder appears when its process starts and is gone when it ends.

The names are files about the whole machine, which the last section comes back to:

```console runnable
$ ls /proc | grep -v '^[0-9]' | column -c 150
buddyinfo	crypto		filesystems	kcore		loadavg		pagetypeinfo	stat		tty
bus		device-tree	fs		key-users	locks		partitions	swaps		uptime
cgroups		devices		interrupts	keys		meminfo		pressure	sys		version
cmdline		diskstats	iomem		kmsg		misc		scsi		sysrq-trigger	vmallocinfo
config.gz	docker		ioports		kpagecgroup	modules		self		sysvipc		vmstat
consoles	driver		irq		kpagecount	mounts		slabinfo	thread-self	zoneinfo
cpuinfo		execdomains	kallsyms	kpageflags	net		softirqs	timer_list
```

A process does not need its PID to find its own folder:

```console runnable
$ ls -l -d /proc/self /proc/thread-self
lrwxrwxrwx 1 root root 0 Oct 29 10:10 /proc/self -> 5987
lrwxrwxrwx 1 root root 0 Oct 29 10:10 /proc/thread-self -> 5987/task/5987
$ echo $$; readlink /proc/self; readlink /proc/self
5903
5997
5998
```

**`/proc/self`** is a link that points at the folder of whichever process reads it. Here that was `ls`, PID 5987, not your shell. **`/proc/thread-self`** points at the thread that reads it, in the `task` folder; threads are for [[inside-a-process]]. `$$` is your shell's PID, 5903. Each `readlink` is a new process, so each one read its own PID, 5997 and then 5998.

A process's folder:

```console runnable
$ ls /proc/$$ | column -c 150
attr			cwd			limits			ns			sessionid		task
autogroup		environ			loginuid		oom_adj			setgroups		timens_offsets
auxv			exe			map_files		oom_score		smaps			timers
cgroup			fd			maps			oom_score_adj		smaps_rollup		timerslack_ns
clear_refs		fdinfo			mem			pagemap			stack			uid_map
cmdline			gid_map			mountinfo		personality		stat			wchan
comm			io			mounts			projid_map		statm
coredump_filter		ksm_merging_pages	mountstats		root			status
cpuset			ksm_stat		net			schedstat		syscall
```

This lesson reads `cmdline`, `environ`, `cwd`, `exe`, `root`, `fd`, `fdinfo`, `status`, `stat`, `limits`, `io`, `wchan` and `comm`. *Priorities* read `autogroup`, `cgroup` and part of `stat`. Others come later: `maps`, `smaps` and `task` in [[inside-a-process]], `oom_score` in [[performance-and-capacity]], and `ns`, `uid_map` and `cgroup` again in [[isolation-from-scratch]].

```console runnable
$ ls -l /proc/$$/status /proc/$$/cmdline /proc/$$/environ /proc/$$/cwd /proc/$$/fd | head
-r--r--r-- 1 learner learner 0 Oct 29 10:13 /proc/5903/cmdline
lrwxrwxrwx 1 learner learner 0 Oct 29 10:13 /proc/5903/cwd -> /home/learner/lab/processes/the-proc-filesystem
-r-------- 1 learner learner 0 Oct 29 10:13 /proc/5903/environ
-r--r--r-- 1 learner learner 0 Oct 29 10:13 /proc/5903/status

/proc/5903/fd:
total 0
lrwx------ 1 learner learner 64 Oct 29 10:13 0 -> /dev/pts/0
lrwx------ 1 learner learner 64 Oct 29 10:13 1 -> /dev/pts/0
lrwx------ 1 learner learner 64 Oct 29 10:13 2 -> /dev/pts/0
$ wc -c /proc/$$/status
1144 /proc/5903/status
```

- **The owner** is the process's user, `learner`, since your shell runs as `learner`.
- **The size is 0**, and yet `wc -c` read 1144 bytes from `status`. There is nothing stored to measure: the text is made when it is read. A tool that trusts the size, `ls`, or a program that allocates that many bytes, sees an empty file.
- **The modes** say who may read. `cmdline` and `status` are readable by everyone. `environ` is `r--------`, the owner's alone. `cwd` is a link, and `fd` a folder of links: the section on other users' processes shows that reading those takes more than the mode.

## The command line: `cmdline`

```console runnable
$ sh -c 'sleep 300' one 'two words' &
[1] 6042
$ od -c /proc/$!/cmdline
0000000   s   h  \0   -   c  \0   s   l   e   e   p       3   0   0  \0
0000020   o   n   e  \0   t   w   o       w   o   r   d   s  \0
0000036
```

**`cmdline`** holds the process's arguments as `execve` passed them, each one ended by a NUL byte, `\0` in `od -c`. `sh` got five: `sh`, `-c`, the command `sleep 300`, then `one` and `two words`, which `sh -c` gives the command as `$0` and `$1`. A NUL is the one byte that cannot be inside an argument, which is why the kernel uses it to end them.

```console runnable
$ tr '\0' ' ' < /proc/$!/cmdline; echo
sh -c sleep 300 one two words
$ xargs -0 printf '[%s]\n' < /proc/$!/cmdline
[sh]
[-c]
[sleep 300]
[one]
[two words]
$ ps -o args= -p $!
sh -c sleep 300 one two words
```

- **`tr '\0' ' '`** turns each NUL into a space. That is good to read, and it loses where one argument ends and the next begins: `two words` looks like two.
- **`xargs -0`** reads NUL-ended items and passes each as one argument, here to `printf`, which prints them one to a line in brackets. This keeps the arguments as they were.
- **`ps -o args=`** reads the same file and puts spaces between the arguments, as `tr` did.

proc_pid_cmdline(5) adds two things. A zombie's `cmdline` is empty, and *Zombies and orphans* makes one. And a process may write over its own argument strings after it starts, and the file shows what it wrote: some servers put their state there, so that `ps` shows it. `cmdline` is what the process says, and `exe`, below, is the program it runs.

## The environment: `environ`

```console runnable
$ GREETING=hello sleep 301 &
[2] 6095
$ tr '\0' '\n' < /proc/$!/environ | head -n 5
GREETING=hello
HOSTNAME=node1
SWITCHYARD_MOTD=1
PWD=/home/learner/lab/processes/the-proc-filesystem
LOGNAME=learner
$ grep -z '^GREETING=' /proc/$!/environ | tr '\0' '\n'
GREETING=hello
```

**`environ`** is the environment the process started with, `NAME=value` strings ended by NULs, like `cmdline`. `GREETING=hello` in front of a command puts it in that command's environment alone, and here it is, first. **`grep -z`** reads NUL-ended lines, so it can pick one variable out, and `tr` makes the NUL a newline to print it.

The word that matters is *started*. proc_pid_environ(5): the file holds "the initial environment that was set when the currently executing program was started via execve(2)", and if the process changes its environment later, "this file will not reflect those changes."

```console runnable
$ LATE=yes; export LATE; grep -c -z '^LATE=' /proc/$$/environ; bash -c 'grep -z ^LATE= /proc/$$/environ | tr "\0" "\n"'; unset LATE
0
LATE=yes
```

Your shell exported `LATE`, and its own `environ` does not have it: 0 lines. Bash keeps its variables in its own memory, and the kernel's copy is the one from the moment bash started. The child `bash -c` was started after the export, so `LATE` is in its starting environment, and in its `environ`. `unset LATE` takes the variable away again. To learn what a running process has, read its `environ`; to learn what a variable was set to later, ask the process.

## Where it runs and what it runs: `cwd`, `exe` and `root`

```console runnable
$ ls -l /proc/$$/cwd /proc/$$/exe /proc/$$/root
lrwxrwxrwx 1 learner learner 0 Oct 29 10:13 /proc/5903/cwd -> /home/learner/lab/processes/the-proc-filesystem
lrwxrwxrwx 1 learner learner 0 Oct 29 10:13 /proc/5903/exe -> /usr/bin/bash
lrwxrwxrwx 1 learner learner 0 Oct 29 10:13 /proc/5903/root -> /
$ cd /tmp; readlink /proc/$$/cwd; cd ~/lab/processes/the-proc-filesystem
/tmp
$ pwdx $$ $!
5903: /home/learner/lab/processes/the-proc-filesystem
6095: /home/learner/lab/processes/the-proc-filesystem
```

- **`cwd`** points at the process's working directory, the folder its relative paths start from. It follows the process: after `cd /tmp`, it said `/tmp`.
- **`exe`** points at the program the process runs: `/usr/bin/bash`. A script shows its interpreter here, `/usr/bin/bash` or `/usr/bin/dash`, and the script's name is in `cmdline`.
- **`root`** points at the process's root directory, which is `/` unless it was moved with `chroot`, as [[isolation-from-scratch]] does.
- **`pwdx`** prints the `cwd` of each PID it is given. The `sleep` started in this folder, so it works here too.

The links are more than names: opening one opens what it points at. `cd /proc/PID/cwd` goes into the process's folder, and `cat /proc/PID/exe` reads its program, which the section on deleted files uses.

## Open files: `fd` and `fdinfo`

A process reaches each open file through a **file descriptor**, a small number. `fd` has one link for each, named by the number:

```console runnable
$ ls -l /proc/$$/fd
total 0
lrwx------ 1 learner learner 64 Oct 29 10:13 0 -> /dev/pts/0
lrwx------ 1 learner learner 64 Oct 29 10:13 1 -> /dev/pts/0
lrwx------ 1 learner learner 64 Oct 29 10:13 2 -> /dev/pts/0
lrwx------ 1 learner learner 64 Oct 29 10:13 255 -> /dev/pts/0
```

0, 1 and 2 are standard input, output and error, all the terminal, `/dev/pts/0`. 255 is a copy of the terminal bash keeps for itself, given a high number so that it is out of the way of the ones you use. The link's permission bits say how the file is open: `lrwx` is read and write.

`exec 3> out.txt` opens `out.txt` for writing as descriptor 3 of the shell itself, and **`fdinfo`** says where the descriptor is:

```console runnable
$ exec 3> out.txt; ls -l /proc/$$/fd/3; cat /proc/$$/fdinfo/3
l-wx------ 1 learner learner 64 Oct 29 10:13 /proc/5903/fd/3 -> /home/learner/lab/processes/the-proc-filesystem/out.txt
pos:	0
flags:	0400001
mnt_id:	498
ino:	120678
$ echo hello >&3; cat /proc/$$/fdinfo/3
pos:	6
flags:	0400001
mnt_id:	498
ino:	120678
$ exec 3>&-; ls /proc/$$/fd
0  1  2  255
```

- **`l-wx`**: open for writing only.
- **`pos`** is the offset the next write goes to. `hello` and its newline are 6 bytes, and `pos` went from 0 to 6.
- **`flags`** is in octal. Its last digit is the access mode: 0 for reading, 1 for writing, 2 for both. `0400000` is `O_LARGEFILE` on this processor, aarch64, which a 64-bit kernel sets on every open; on x86-64 the same flag is `0100000`. A descriptor that a new program will not get has `O_CLOEXEC`, `02000000`, too.
- **`mnt_id`** is the mount the file is on, the number in the first column of `/proc/self/mountinfo`, and **`ino`** is its inode, the number `ls -i out.txt` prints.
- **`exec 3>&-`** closes descriptor 3, and its link is gone.

A descriptor need not be a file with a name:

```console runnable
$ echo | ls -l /proc/self/fd
total 0
lr-x------ 1 learner learner 64 Oct 29 10:13 0 -> 'pipe:[209201]'
lrwx------ 1 learner learner 64 Oct 29 10:13 1 -> /dev/pts/0
lrwx------ 1 learner learner 64 Oct 29 10:13 2 -> /dev/pts/0
lr-x------ 1 learner learner 64 Oct 29 10:13 3 -> /proc/6215/fd
```

`ls` read its standard input from a pipe, and its output and errors go to the terminal. A pipe's link reads `pipe:[INODE]`, and a socket's `socket:[INODE]`: proc_pid_fd(5) gives them as "the file type with the inode". Both ends of one pipe show the same inode, which is how to tell which processes a pipe joins. Descriptor 3 is `ls`'s own: the folder `/proc/self/fd` it had open to list.

## Getting a deleted file back

`rm` removes a name. The file itself goes when it has no names left and no process has it open, and until then a process that has it open can read it, and so can you, through `fd`.

```console runnable
$ printf 'one\ntwo\n' > keep.txt; sleep 302 < keep.txt &
[3] 6225
$ ls -l /proc/$!/fd
total 0
lr-x------ 1 learner learner 64 Oct 29 10:13 0 -> /home/learner/lab/processes/the-proc-filesystem/keep.txt
lrwx------ 1 learner learner 64 Oct 29 10:13 1 -> /dev/pts/0
lrwx------ 1 learner learner 64 Oct 29 10:13 2 -> /dev/pts/0
$ rm keep.txt; ls -l /proc/$!/fd/0; cat /proc/$!/fd/0
lr-x------ 1 learner learner 64 Oct 29 10:13 /proc/6225/fd/0 -> '/home/learner/lab/processes/the-proc-filesystem/keep.txt (deleted)'
one
two
$ cp /proc/$!/fd/0 keep.txt; cat keep.txt; ls -l keep.txt
one
two
-rw-r--r-- 1 learner learner 8 Oct 29 10:13 keep.txt
```

The `sleep` has `keep.txt` open as its standard input, `lr-x`, read only. After `rm`, the link still names the file, with ` (deleted)` after it, and `cat` through the link reads all of it. `cp` from the link writes a new file, with a name and a life of its own, so it outlives the `sleep`. Opening the link opens the file again from its start, so reading it moves nothing for the process that has it open.

The same holds for a program. Copy `sleep`, run the copy, and delete it while it runs:

```console runnable
$ cp /bin/sleep nap; ./nap 303 & sleep 0.2; rm nap; ls -l /proc/$!/exe
[4] 6272
lrwxrwxrwx 1 learner learner 0 Oct 29 10:13 /proc/6272/exe -> '/home/learner/lab/processes/the-proc-filesystem/nap (deleted)'
$ cp /proc/$!/exe nap; ./nap 0.1 && echo works; rm nap
works
```

`sleep 0.2` gives `./nap` time to start before `rm`. `exe` says `(deleted)`, and copying it out gives back a program that runs. A process whose `exe` says `(deleted)` runs a program that is no longer on disk, often an old version that an upgrade replaced, and it goes on running the old one until it is restarted. A deleted file that a process keeps open also keeps its space on disk, which is how a disk can be full while `du` finds nothing: [[disks-and-filesystems]] finds such files, and `lsof` lists them in [[inside-a-process]].

## The state of a process: `status` and `stat`

**`status`** is the kernel's description of a process, a field to a line:

```console runnable
$ cat /proc/$$/status
Name:	bash
Umask:	0022
State:	S (sleeping)
Tgid:	5903
Ngid:	0
Pid:	5903
PPid:	0
TracerPid:	0
Uid:	1000	1000	1000	1000
Gid:	1000	1000	1000	1000
FDSize:	256
Groups:	27 999 1000
NStgid:	5903
NSpid:	5903
NSpgid:	5903
NSsid:	5903
Kthread:	0
VmPeak:	    7636 kB
VmSize:	    7636 kB
VmLck:	       0 kB
VmPin:	       0 kB
VmHWM:	    5012 kB
VmRSS:	    5012 kB
RssAnon:	    1612 kB
RssFile:	    3400 kB
RssShmem:	       0 kB
VmData:	    3280 kB
VmStk:	     132 kB
VmExe:	    1468 kB
VmLib:	    2072 kB
VmPTE:	      52 kB
VmSwap:	       0 kB
HugetlbPages:	       0 kB
CoreDumping:	0
THP_enabled:	1
untag_mask:	0xffffffffffffff
Threads:	1
SigQ:	0/7881
SigPnd:	0000000000000000
ShdPnd:	0000000000000000
SigBlk:	0000000000010000
SigIgn:	0000000000384004
SigCgt:	000000004b813efb
CapInh:	0000000000000000
CapPrm:	0000000000000000
CapEff:	0000000000000000
CapBnd:	000001ffffffffff
CapAmb:	0000000000000000
NoNewPrivs:	0
Seccomp:	0
Seccomp_filters:	0
Speculation_Store_Bypass:	vulnerable
SpeculationIndirectBranch:	unknown
Cpus_allowed:	f
Cpus_allowed_list:	0-3
Mems_allowed:	1
Mems_allowed_list:	0
voluntary_ctxt_switches:	394
nonvoluntary_ctxt_switches:	30
```

Each name is followed by a colon and a tab. Field by field:

- **`Name`** is the program's name, at most 15 characters, the `comm` that `ps` and `pgrep` match. **`Umask`** is the mask taken off new files' modes, from [[users-and-permissions]].
- **`State`** is the state as a letter and a word: `S (sleeping)` is waiting for something, here your typing. *What a process is* showed the others: `R`, `D`, `T`, `t`, `Z` and `I`.
- **`Tgid`** is the thread group, the PID that `ps` shows, and **`Pid`** this thread's ID; for a process of one thread they are the same. **`Ngid`** is used by NUMA balancing on machines with more than one memory node, and 0 here. **`PPid`** is the parent, 0 because bash's parent is outside the node, as *What a process is* found. **`TracerPid`** is the process tracing this one, as `strace` does in [[inside-a-process]], and 0 for none.
- **`Uid`** and **`Gid`** have four columns: the real ID, who started the process; the effective ID, whose rights it uses; the saved ID, which a setuid program can go back to; and the filesystem ID, used for file access. A setuid program shows two different numbers here. **`Groups`** are the supplementary groups, by number; `getent group`, after this list, names them.
- **`FDSize`** is the room in the table of file descriptors, 256 slots, not the number open. Count `fd` for that.
- **`NStgid`**, **`NSpid`**, **`NSpgid`** and **`NSsid`** are the thread group, PID, process group and session in each PID namespace the process is in, the outermost first. The node has one, so there is one number each. **`Kthread`** is 1 for the kernel's own threads.
- **`Vm` and `Rss` lines** are memory: the most it has had, **`VmPeak`**, its size now, **`VmSize`**, and how much of it is in memory, **`VmRSS`**, which `ps` shows as `RSS`. [[inside-a-process]] reads every one of them, and `HugetlbPages`, `THP_enabled` and `VmSwap` too. **`CoreDumping`** is 1 while the process writes a core dump. **`untag_mask`** is for pointer tagging on aarch64, which keeps the top byte of an address for a tag.
- **`Threads`**: 1. **`SigQ`** is signals queued for this user out of the most allowed, 0 of 7881. `SigPnd` to `SigCgt` are the signal masks *Signals* read.
- **`Cap` lines** are the five capability sets, which [[isolation-from-scratch]] decodes. Your shell's are 0: it has no rights beyond its user's. **`NoNewPrivs`**, **`Seccomp`** and **`Seccomp_filters`** are 0: no filter limits its system calls; that lesson sets them too.
- **`Speculation_Store_Bypass`** and **`SpeculationIndirectBranch`** say whether the kernel guards this process against two kinds of attack through the processor's speculation. On this virtual machine they are `vulnerable` and `unknown`.
- **`Cpus_allowed`** and **`Cpus_allowed_list`** are the processors it may run on, which *Priorities* set with `taskset`, and **`Mems_allowed`** the memory nodes, here one.
- **`voluntary_ctxt_switches`** counts the times the process gave up the processor to wait, and **`nonvoluntary_ctxt_switches`** the times the scheduler took it away.

```console runnable
$ getent group 27 999 1000
sudo:x:27:learner
docker:x:999:learner
learner:x:1000:
```

27 is `sudo`, 999 `docker` and 1000 `learner`, your own group, which is also the `Gid`.

**`stat`** has much of the same, as numbers on one line, for programs like `ps` to read fast:

```console runnable
$ head -c 300 /proc/$$/stat; echo
5903 (bash) S 0 5903 5903 34816 6318 4194560 18281 89796 3 12 5 5 11 21 20 0 1 0 194150 7819264 1217 18446744073709551615 187650954690560 187650956190996 281474961955824 0 0 0 65536 3686404 1266761467 1 0 0 17 2 0 0 0 0 0 187650956249504 187650956297424 187651788328960 281474961956485 28147496195650
```

proc_pid_stat(5) numbers the 52 fields. The first 24 are the ones to know: (1) the PID, (2) the name in parentheses, (3) the state, (4) the parent, (5) the process group and (6) the session, (7) the terminal, 34816 being major 136, minor 0, `/dev/pts/0`, (8) the terminal's foreground process group, which was `head`, (9) flags, (10 to 13) minor and major page faults, its own and its waited-for children's, (14) user time and (15) system time, in clock ticks, (16, 17) the same for its children, (18) the priority and (19) the nice value of *Priorities*, (20) threads, (21) always 0, an old field kept so the others keep their numbers, (22) when it started, in clock ticks after boot, (23) its virtual size in bytes and (24) its resident size in pages. A clock tick is a hundredth of a second here:

```console runnable
$ getconf CLK_TCK
100
```

**`getconf CLK_TCK`** prints the ticks in a second. bash started 194150 ticks, 1941 seconds, after the machine booted.

The name is in parentheses because it may contain anything, spaces and parentheses too. A program called `my nap`:

```console runnable
$ cp /bin/sleep 'my nap'; './my nap' 304 & sleep 0.2
[5] 6340
$ cut -d' ' -f1-5 /proc/$!/stat
6340 (my nap) S 5903
$ grep -E '^(Name|State|PPid)' /proc/$!/status
Name:	my nap
State:	S (sleeping)
PPid:	5903
$ sed 's/.*) //' /proc/$!/stat | cut -d' ' -f1-2
S 5903
```

`cut` split on spaces, so the name became two fields, and field 5 was the parent, not the process group. Counting fields in `stat` from the start gives the wrong field whenever a name has a space. Two ways are safe: take the name from **`status`**, where it ends at the end of its line, or drop everything up to the *last* `) ` first, as `sed 's/.*) //'` does, since `.*` matches as much as it can. After that, the state is field 1 and the parent field 2, each two less than its number in proc_pid_stat(5).

## Limits: `limits`

```console runnable
$ cat /proc/$$/limits
Limit                     Soft Limit           Hard Limit           Units
Max cpu time              unlimited            unlimited            seconds
Max file size             unlimited            unlimited            bytes
Max data size             unlimited            unlimited            bytes
Max stack size            8388608              unlimited            bytes
Max core file size        0                    unlimited            bytes
Max resident set          unlimited            unlimited            bytes
Max processes             unlimited            unlimited            processes
Max open files            1048576              1048576              files
Max locked memory         unlimited            unlimited            bytes
Max address space         unlimited            unlimited            bytes
Max file locks            unlimited            unlimited            locks
Max pending signals       7881                 7881                 signals
Max msgqueue size         819200               819200               bytes
Max nice priority         0                    0
Max realtime priority     0                    0
Max realtime timeout      unlimited            unlimited            us
```

**`limits`** has a line for each resource limit of the process: the **soft limit**, which the kernel enforces, the **hard limit**, the ceiling the soft one may be raised to, and the unit. A few are already familiar. `Max pending signals`, 7881, is the second number of `SigQ`. `Max nice priority` and `Max realtime priority` are the `ulimit -e` and `ulimit -r` of *Priorities*, 0, which is why a user could not lower a nice value. `Max core file size` is 0, so a crash leaves no core dump, and `Max stack size` is 8 MiB. *Resource limits* reads every line, and changes them. `ulimit` only knows its own shell's limits, and `limits` shows any process's, another user's too.

## What it did: `io`, `wchan` and `comm`

```console runnable
$ cat /proc/$$/io
rchar: 1842153
wchar: 486822
syscr: 4791
syscw: 880
read_bytes: 1495040
write_bytes: 221184
cancelled_write_bytes: 69632
```

**`io`** counts the process's input and output since it started. proc_pid_io(5):

- **`rchar`** and **`wchar`** are bytes passed by `read` and `write` calls, to and from anything: files, the terminal, pipes. Much of it never touches a disk.
- **`syscr`** and **`syscw`** count those read and write calls.
- **`read_bytes`** is bytes "really fetched from the storage layer", the reads the page cache could not answer, and **`write_bytes`** bytes "really sent to the storage layer".
- **`cancelled_write_bytes`** is bytes it wrote that never reached the disk after all, written to a file that was truncated or deleted before the kernel wrote it out.

```console runnable
$ cat /proc/$!/wchan; echo
hrtimer_nanosleep
$ cat /proc/$$/comm
bash
```

**`wchan`** is the kernel function a sleeping process waits in: `my nap` is in `hrtimer_nanosleep`, the timer behind `sleep`, which `ps -l` showed cut short as `hrtime` in *Priorities*. The file has no newline, hence `echo`. **`comm`** is the name alone, the `Name` of `status`. A process may write its own `comm`, and threads often do, to say what each is for; so a name is what a process calls itself, and `exe` is where to look for what it runs.

## Other users' processes

Your user owns the processes above. PID 1 is root's:

```console runnable
$ tr '\0' ' ' < /proc/1/cmdline; echo
/sbin/docker-init -- /usr/local/bin/sandbox-dockerd supervise
$ cat /proc/1/environ; echo "status $?"
cat: /proc/1/environ: Permission denied
status 1
$ ls -l /proc/1/cwd; echo "status $?"
ls: cannot read symbolic link '/proc/1/cwd': Permission denied
lrwxrwxrwx 1 root root 0 Oct 29 10:13 /proc/1/cwd
status 2
$ readlink -v /proc/1/exe; echo "status $?"
readlink: /proc/1/exe: Permission denied
status 1
$ sudo readlink /proc/1/exe /proc/1/cwd
/usr/sbin/docker-init
/root
```

Anyone may read a process's `cmdline`, `status` and `stat`: that is how `ps` lists every user's processes. `environ`, `cwd`, `exe`, `root`, `fd` and `io` say more, environment variables often holding passwords and tokens, and their pages in proc(5) put each behind a **ptrace access mode check**, the same one `strace` must pass to attach. ptrace(2) allows it when the target's real, effective and saved user and group IDs all match the caller's, and the target is **dumpable**, which a setuid program is not, or when the caller has the capability `CAP_SYS_PTRACE`, as root does. `ls -l` lists `cwd` but cannot say where it points. **`readlink -v`** prints the reason it failed; plain `readlink` fails without a word, with status 1. `sudo` reads both: PID 1 is `docker-init`, started in `/root`.

A machine can hide more. Mounted with **`hidepid=2`**, `/proc` hides other users' folders altogether, and `ps` shows a user only their own processes. `findmnt /proc` showed no `hidepid` here, which is the default, everyone's folders visible.

## Not only processes

The names in `/proc` are about the machine:

```console runnable
$ cat /proc/uptime /proc/loadavg
1949.24 6794.10
0.34 0.40 0.43 1/472 6479
$ cat /proc/version
Linux version 6.12.76-linuxkit (root@buildkitsandbox) (gcc (Alpine 15.2.0) 15.2.0, GNU ld (GNU Binutils) 2.45.1) #1 SMP Sat Jul 11 11:18:11 UTC 2026
$ grep -c ^processor /proc/cpuinfo; head -n 3 /proc/meminfo
4
MemTotal:        2019912 kB
MemFree:           46784 kB
MemAvailable:    1062040 kB
$ cat /proc/sys/kernel/pid_max
4194304
```

- **`uptime`**: seconds since boot, and the seconds the processors have been idle, added up over all of them, so it can be more than the first.
- **`loadavg`**: the load averages over 1, 5 and 15 minutes, which `top` and `uptime` print, then the threads that can run now out of all of them, 1 of 472, and the last PID given out. These count the whole virtual machine the node runs in, not the node alone, which is why there are 472. [[performance-and-capacity]] reads load, and `meminfo` too.
- **`version`**: the kernel, its version and how it was built. `linuxkit` is the kernel of Docker Desktop's virtual machine, which the node shares.
- **`cpuinfo`**: a block for each processor, each starting with a `processor` line, so there are 4. [[kernel-and-hardware]] reads it.
- **`/proc/sys`**: the kernel's settings, a file each. `pid_max` is one more than the highest PID the kernel gives out. `sysctl` reads and sets them in [[kernel-and-hardware]].

Stop what this lesson started, and take its files away:

```console runnable
$ kill $(jobs -p); rm -f 'my nap' keep.txt out.txt
[1]   Terminated                 sh -c 'sleep 300' one 'two words'
[2]   Terminated                 GREETING=hello sleep 301
[3]   Terminated                 sleep 302 < keep.txt
[4]-  Terminated                 ./nap 303
[5]+  Terminated                 './my nap' 304
```

## The commands and files in this lesson

| Command or file | What it gives |
|---|---|
| `findmnt /proc` | the mount of `/proc` and its options |
| `/proc/self`, `/proc/thread-self` | the folder of the process, or thread, that reads it |
| `/proc/PID/cmdline` | the arguments, NUL-ended; read with `xargs -0 printf '[%s]\n'` |
| `/proc/PID/environ` | the environment the program started with, NUL-ended; `grep -z '^NAME='` |
| `/proc/PID/cwd`, `exe`, `root` | links to the working directory, the program, the root directory |
| `pwdx PID` | the working directory |
| `/proc/PID/fd/N` | a link to what descriptor `N` has open; `cp` from it to get a deleted file back |
| `/proc/PID/fdinfo/N` | the descriptor's position, flags, mount and inode |
| `/proc/PID/status` | name, state, IDs, memory, signals, capabilities, processors, a field to a line |
| `/proc/PID/stat` | the same as numbers on one line; `sed 's/.*) //'` before counting fields |
| `/proc/PID/limits` | the soft and hard resource limits |
| `/proc/PID/io` | bytes and calls read and written, and what reached storage |
| `/proc/PID/wchan`, `comm` | the kernel function it waits in; its name |
| `readlink -v LINK` | where a link points, and why not, if it cannot say |
| `/proc/uptime`, `loadavg`, `version`, `cpuinfo`, `meminfo`, `sys/` | the machine: time up, load, kernel, processors, memory, settings |

```quiz
id: pf-size
question: "`ls -l /proc/$$/status` shows a size of 0, and `wc -c` reads 1144 bytes from it. Why?"
options:
  - text: "The file stores nothing: the kernel writes its text when it is read, so there is no size to give"
    correct: true
  - "The file is compressed"
  - "`ls` cannot see files in `/proc`"
  - "The status was empty a moment before"
explanation: "`/proc` is a pseudo-filesystem. Each read asks the kernel for the text as it is at that moment, which is why `status` is never out of date, and why its size means nothing."
```

```quiz
id: pf-environ
question: "A shell started with `MODE=fast` in its environment. In it you run `export MODE=slow`, then `./app &`. What do the `environ` files say?"
options:
  - text: "The shell's says `MODE=fast`, and `app`'s says `MODE=slow`"
    correct: true
  - "Both say `MODE=slow`"
  - "Both say `MODE=fast`"
  - "The shell's says `MODE=slow`, and `app`'s says `MODE=fast`"
explanation: "`environ` is the environment passed to `execve` when the program started. The shell changed its variable in its own memory, after it started, and passed the new value to `app` when it started it."
```

```quiz
id: pf-rescue
question: "A log file was deleted while `app` had it open as descriptor 4. How do you get it back as a file?"
options:
  - text: "`cp /proc/$(pgrep -x app)/fd/4 app.log`"
    correct: true
  - "`ln -s /proc/$(pgrep -x app)/fd/4 app.log`"
  - "`readlink /proc/$(pgrep -x app)/fd/4 > app.log`"
  - "Nothing can: `rm` has deleted it"
explanation: "Opening the link opens the deleted file, and `cp` writes its content to a new file with a name of its own. A symbolic link to `fd/4` breaks when `app` closes it or ends, and `readlink` writes only the old name with ` (deleted)` after it."
```

```quiz
id: pf-stat
question: "A process runs a program called `my app`. What does `cut -d' ' -f3 /proc/PID/stat` print?"
options:
  - text: "`app)`, the second half of the name, not the state"
    correct: true
  - "The state, as for any process"
  - "`my app`"
  - "The parent's PID"
explanation: "The name is field 2, in parentheses, and may contain spaces, so cutting on spaces splits it. Take the name from `status`, or drop everything up to the last `) ` with `sed 's/.*) //'`, and count from the state."
```

```quiz
id: pf-perm
question: "As learner, which of root's files can you read for PID 1?"
options:
  - text: "`cmdline`, `status` and `stat`, but not `environ`, `cwd`, `exe` or `fd`"
    correct: true
  - "None of them: they belong to root"
  - "All of them: `/proc` is readable by everyone"
  - "Only `cmdline`"
explanation: "`ps` needs the first three for every process, so anyone may read them. The others need the ptrace access check: the same user IDs as the target, or `CAP_SYS_PTRACE`."
```

```mistakes
- **`tr '\0' ' '` to read arguments.** An argument with a space looks like two. `xargs -0 printf '[%s]\n' < /proc/PID/cmdline` keeps them apart.
- **`cat` on `cmdline` or `environ`.** The NULs between strings print as nothing, and the strings run together. Turn them into newlines with `tr '\0' '\n'`.
- **Reading `environ` for a variable set later.** It holds the environment the program started with. A variable a process set afterwards is only in its memory.
- **Counting fields of `stat` from the start.** A name with a space or a `)` shifts every field. Use `status`, or `sed 's/.*) //'` first.
- **A symbolic link to `/proc/PID/fd/N` as a rescue.** It stops working when the process closes the file or ends. Copy the content out with `cp`.
- **`sudo cp` for a rescue of your own file.** The copy belongs to root, and the program that wrote it may no longer be able to. Copy as the file's owner.
- **`FDSize` as the number of open files.** It is the size of the table. Count `ls /proc/PID/fd`.
- **Trusting `comm` or `cmdline` to say what runs.** A process may set both. `exe` says which program it is.
- **Plain `readlink` on another user's process.** It fails without a word. Use `readlink -v`, or `ls -l`, to see `Permission denied`.
- **Trusting the size of a file in `/proc`.** It is 0. Read the file.
```

These tasks work in the node, in `~/lab/processes/the-proc-filesystem`.

```task
id: pf-where
title: Where a process runs, and what it was given
goal: |
  `report.sh` is running in `~/lab/processes/the-proc-filesystem`, from one of the folders in `jobs`, with a `RUN_ID` in its environment that no shell of yours has. Write the full path of the folder it runs in to `where.txt`, and the value of its `RUN_ID`, the value alone, to `runid.txt`, both in `~/lab/processes/the-proc-filesystem`. Leave `report.sh` running.
setup: |
  mkdir -p /home/learner/lab/processes/the-proc-filesystem
  cd /home/learner/lab/processes/the-proc-filesystem
  for g in $(pgrep -u learner -x report.sh); do pkill -KILL -g "$g"; done
  rm -rf jobs where.txt runid.txt report.log
  for d in a17 b42 c08 d93; do mkdir -p jobs/$d; done
  printf '%s\n' '#!/bin/bash' '# report.sh: writes a report, slowly' 'echo started >> /home/learner/lab/processes/the-proc-filesystem/report.log' 'while :; do sleep 1; done' > report.sh
  chmod 755 report.sh
  d=$(ls jobs | shuf -n 1)
  cd "jobs/$d" && RUN_ID=$(od -An -N4 -tx4 /dev/urandom | tr -d ' ') setsid -f ../../report.sh < /dev/null > /dev/null 2>&1
  for i in $(seq 50); do [ -n "$(pgrep -u learner -x report.sh)" ] && [ -s /home/learner/lab/processes/the-proc-filesystem/report.log ] && break; sleep 0.1; done
hints:
  - '`pgrep -x report.sh` gives its PID, and `/proc/PID/cwd` is a link to the folder it runs in.'
  - '`readlink /proc/PID/cwd` prints the path alone; `ls -l` prints the whole listing line.'
  - '`environ` is NUL-separated: `tr ''\0'' ''\n'' < /proc/PID/environ` puts each variable on a line, and `sed -n ''s/^RUN_ID=//p''` keeps the value.'
checks:
  - name: report.sh is still the one that started
    run: |
      cd /home/learner/lab/processes/the-proc-filesystem
      p=$(pgrep -u learner -x report.sh)
      [ "$(echo "$p" | grep -c .)" = 1 ] || { echo "report.sh running: $(echo $p)"; exit; }
      n=$(grep -c '^started' report.log)
      [ "$n" = 1 ] && echo "report.sh is still the one that started" || echo "report.log shows $n starts: report.sh was started again"
    expect: report.sh is still the one that started
  - name: where.txt names the folder report.sh runs in
    run: |
      cd /home/learner/lab/processes/the-proc-filesystem
      p=$(pgrep -u learner -x report.sh)
      [ -n "$p" ] || { echo "report.sh is not running"; exit; }
      [ -f where.txt ] || { echo "there is no where.txt"; exit; }
      if [ "$(cat where.txt)" = "$(readlink /proc/$p/cwd)" ]; then echo "where.txt names the folder report.sh runs in"
      else echo "where.txt says: $(head -n 3 where.txt | cut -c1-150 | paste -sd' ' -)"; fi
    expect: where.txt names the folder report.sh runs in
  - name: runid.txt holds report.sh's RUN_ID
    run: |
      cd /home/learner/lab/processes/the-proc-filesystem
      p=$(pgrep -u learner -x report.sh)
      [ -n "$p" ] || { echo "report.sh is not running"; exit; }
      [ -f runid.txt ] || { echo "there is no runid.txt"; exit; }
      r=$(tr '\0' '\n' < /proc/$p/environ | sed -n 's/^RUN_ID=//p')
      if [ "$(cat runid.txt)" = "$r" ]; then echo "runid.txt holds report.sh's RUN_ID"
      elif grep -q 'RUN_ID=' runid.txt; then echo "runid.txt has the name with the value: write the value alone"
      else echo "runid.txt does not hold report.sh's RUN_ID"; fi
    expect: runid.txt holds report.sh's RUN_ID
solution: |
  cd ~/lab/processes/the-proc-filesystem
  p=$(pgrep -x report.sh)
  readlink /proc/$p/cwd > where.txt
  tr '\0' '\n' < /proc/$p/environ | sed -n 's/^RUN_ID=//p' > runid.txt
  cat where.txt runid.txt
```

```task
id: pf-ledger
title: Get the ledger back
goal: |
  `holder.sh` in `~/lab/processes/the-proc-filesystem` opened `ledger.db` when it started, and keeps it open while it works. Then someone deleted `ledger.db`. Put it back, as a file of its own that belongs to you, with the content it had, without stopping `holder.sh`.
setup: |
  mkdir -p /home/learner/lab/processes/the-proc-filesystem
  cd /home/learner/lab/processes/the-proc-filesystem
  for g in $(pgrep -u learner -x holder.sh); do pkill -KILL -g "$g"; done
  rm -f ledger.db holder.log
  od -An -tx1 -N1200 /dev/urandom > ledger.db
  printf '%s\n' '#!/bin/bash' '# holder.sh: keeps the ledger open while it works' 'exec 7< ledger.db' 'echo started >> holder.log' 'while :; do sleep 1; done' > holder.sh
  chmod 755 holder.sh
  setsid -f ./holder.sh < /dev/null > /dev/null 2>&1
  for i in $(seq 50); do p=$(pgrep -u learner -x holder.sh); [ -n "$p" ] && [ -e "/proc/$p/fd/7" ] && [ -s holder.log ] && break; sleep 0.1; done
  rm -f ledger.db
hints:
  - '`ls -l /proc/$(pgrep -x holder.sh)/fd` shows which descriptor still has `ledger.db (deleted)` open.'
  - 'Reading the link reads the deleted file: `cat /proc/PID/fd/N`.'
  - 'A symbolic link to `/proc/PID/fd/N` breaks when `holder.sh` ends. Copy the content into a new file with `cp`.'
checks:
  - name: holder.sh is still the one that started
    run: |
      cd /home/learner/lab/processes/the-proc-filesystem
      p=$(pgrep -u learner -x holder.sh)
      [ "$(echo "$p" | grep -c .)" = 1 ] || { echo "holder.sh running: $(echo $p)"; exit; }
      n=$(grep -c '^started' holder.log)
      [ "$n" = 1 ] && echo "holder.sh is still the one that started" || echo "holder.log shows $n starts: holder.sh was started again"
    expect: holder.sh is still the one that started
  - name: ledger.db is back, as it was
    run: |
      f=/home/learner/lab/processes/the-proc-filesystem/ledger.db
      p=$(pgrep -u learner -x holder.sh)
      [ -n "$p" ] || { echo "holder.sh is not running"; exit; }
      if [ -L "$f" ]; then echo "ledger.db is a symbolic link: it breaks when holder.sh ends"
      elif [ ! -f "$f" ]; then echo "there is no ledger.db"
      elif [ ! -O "$f" ]; then echo "ledger.db belongs to $(stat -c %U "$f"), not to you"
      elif cmp -s "$f" /proc/$p/fd/7; then echo "ledger.db is back, as it was"
      else echo "ledger.db is not the file holder.sh has open"; fi
    expect: ledger.db is back, as it was
solution: |
  cd ~/lab/processes/the-proc-filesystem
  ls -l /proc/$(pgrep -x holder.sh)/fd
  cp /proc/$(pgrep -x holder.sh)/fd/7 ledger.db
  ls -l ledger.db
```

```task
id: pf-info
title: A process in five lines
goal: |
  Write `~/lab/processes/the-proc-filesystem/pinfo.sh`, a Bash script that reads `/proc` and prints five lines about the process whose PID it is given, like these for `./pinfo.sh 6340`:

      name: my nap
      state: S
      parent: 5903
      cwd: /home/learner/lab/processes/the-proc-filesystem
      files: 3

  The name is the one in `status`, whatever it contains, the state its one letter, then the parent's PID, the working directory, and how many file descriptors it has open. Given a PID that no process has, it prints `pinfo.sh: no process PID`, with that PID, to standard error, and exits with status 1.
setup: |
  mkdir -p /home/learner/lab/processes/the-proc-filesystem
  cd /home/learner/lab/processes/the-proc-filesystem
  rm -f pinfo.sh
hints:
  - '`status` has `Name`, `State` and `PPid`, each followed by a tab: `sed -n ''s/^Name:\t//p'' /proc/PID/status` prints the name, spaces and all.'
  - 'The state is the first character after `State:` and a tab; `readlink /proc/PID/cwd` is the working directory, and `ls /proc/PID/fd | wc -l` counts descriptors.'
  - 'A process has a folder `/proc/PID` while it runs: `[ -d /proc/$1 ]` tells you whether it does.'
checks:
  - name: it describes a process with a space in its name
    run: |
      cp /bin/sleep '/tmp/my nap'
      cd /tmp
      '/tmp/my nap' 77 < /dev/null > /dev/null 2>&1 &
      p=$!
      for i in $(seq 30); do [ "$(cat /proc/$p/comm 2> /dev/null)" = "my nap" ] && break; sleep 0.1; done
      want=$(printf 'name: my nap\nstate: %s\nparent: %s\ncwd: /tmp\nfiles: %s' "$(ps -o state= -p $p)" "$$" "$(ls /proc/$p/fd | wc -l)")
      got=$(/home/learner/lab/processes/the-proc-filesystem/pinfo.sh "$p" 2>&1)
      [ "$got" = "$want" ] && echo "pinfo.sh describes my nap" || { echo "pinfo.sh printed:"; echo "$got" | head -n 7; }
      kill $p; rm -f '/tmp/my nap'
    expect: pinfo.sh describes my nap
  - name: it gives a stopped process's state and folder
    run: |
      cd /
      sleep 78 < /dev/null > /dev/null 2>&1 &
      p=$!
      for i in $(seq 30); do [ "$(cat /proc/$p/comm 2> /dev/null)" = sleep ] && break; sleep 0.1; done
      kill -STOP $p
      for i in $(seq 30); do [ "$(ps -o state= -p $p)" = T ] && break; sleep 0.1; done
      /home/learner/lab/processes/the-proc-filesystem/pinfo.sh "$p" 2>&1 | sed -n '2p;4p' | paste -sd, -
      kill -KILL $p
    expect: "state: T,cwd: /"
  - name: a PID with no process is an error
    run: |
      s=/home/learner/lab/processes/the-proc-filesystem/pinfo.sh
      out=$("$s" 4194304 2> /dev/null); st=$?
      err=$("$s" 4194304 2>&1 > /dev/null)
      echo "status $st, output [$out], errors [$err]"
    expect: "status 1, output [], errors [pinfo.sh: no process 4194304]"
solution: |
  cd ~/lab/processes/the-proc-filesystem
  cat > pinfo.sh <<'EOF'
  #!/bin/bash
  # pinfo.sh PID: the name, state, parent, working directory and open files of a process, from /proc
  d=/proc/$1
  [ -d "$d" ] || { echo "pinfo.sh: no process $1" >&2; exit 1; }
  echo "name: $(sed -n 's/^Name:\t//p' "$d/status")"
  echo "state: $(sed -n 's/^State:\t\(.\).*/\1/p' "$d/status")"
  echo "parent: $(sed -n 's/^PPid:\t//p' "$d/status")"
  echo "cwd: $(readlink "$d/cwd")"
  echo "files: $(ls "$d/fd" | wc -l)"
  EOF
  chmod 755 pinfo.sh
  ./pinfo.sh $$
```
