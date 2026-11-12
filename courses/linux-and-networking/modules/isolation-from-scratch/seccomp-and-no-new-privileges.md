---
id: seccomp-and-no-new-privileges
title: "seccomp and no_new_privs"
summary: "Every container shares the kernel, so every system call it may make is a way in. Block calls with enosys and setpriv, read the filter in a process's status, write a filter in C that checks the architecture and returns an error or kills the process, and see why an unprivileged filter needs no_new_privs, the bit that turns setuid programs and file capabilities off."
minutes: 40
objectives:
  - Block a system call with `enosys` and `setpriv --seccomp-filter`, and read the `Seccomp`, `Seccomp_filters` and `NoNewPrivs` lines in `/proc/PID/status`
  - Read and write a seccomp filter in C that checks the architecture, matches a system call number and returns an action
  - Choose between the errno and kill actions, and say what a program sees for each
  - Say why an unprivileged process must set `no_new_privs` before it installs a filter, and what that bit does to `sudo`, setuid programs and file capabilities
sources:
  - title: "seccomp(2)"
    url: https://man7.org/linux/man-pages/man2/seccomp.2.html
  - title: "PR_SET_NO_NEW_PRIVS(2const)"
    url: https://man7.org/linux/man-pages/man2/PR_SET_NO_NEW_PRIVS.2const.html
  - title: "enosys(1)"
    url: https://man7.org/linux/man-pages/man1/enosys.1.html
  - title: "setpriv(1)"
    url: https://man7.org/linux/man-pages/man1/setpriv.1.html
  - title: "Seccomp BPF, in the Linux kernel documentation"
    url: https://docs.kernel.org/userspace-api/seccomp_filter.html
  - title: "No New Privileges Flag, in the Linux kernel documentation"
    url: https://docs.kernel.org/userspace-api/no_new_privs.html
resources:
  - title: "A seccomp overview, on LWN"
    url: https://lwn.net/Articles/656307/
    kind: article
    note: "Strict mode, filter mode, BPF and the architecture check, from the kernel side."
  - title: "Seccomp security profiles for Docker"
    url: https://docs.docker.com/engine/security/seccomp/
    kind: docs
    note: "The profile every container gets by default, and the calls it blocks."
---

## The kernel's front door

A program can do nothing on its own: it opens a file, makes a directory, sends a packet or starts a process by asking the kernel, through a **system call**. A container shares the host's kernel, so every system call a process in it may make is a piece of kernel code it can reach, and a bug in any of them is a way out. Namespaces change what a call sees, cgroups how much it may use, capabilities which checks it passes; none of them stops a call from being made.

**seccomp**, secure computing, does. A process hands the kernel a small program, a **filter**, and from then on the kernel runs the filter on every system call the process makes, before the call itself, and does what the filter answers: run the call, fail it with an error, or kill the process. seccomp(2):

```text
SECCOMP_SET_MODE_FILTER
       The system calls allowed are defined by a pointer to a
       Berkeley Packet Filter (BPF) passed via args.  This
       argument is a pointer to a struct sock_fprog; it can be
       designed to filter arbitrary system calls and system call
       arguments.
```

Your shell has no filter. Three lines of `/proc/PID/status` say so:

```console runnable
$ grep -E '^(NoNewPrivs|Seccomp)' /proc/self/status
NoNewPrivs:	0
Seccomp:	0
Seccomp_filters:	0
$ cat /proc/sys/kernel/seccomp/actions_avail
kill_process kill_thread trap errno user_notif trace log allow
```

- **`Seccomp`** is the mode: `0` none, `1` strict (only `read`, `write`, `_exit` and `sigreturn`, the first form seccomp had), `2` filter.
- **`Seccomp_filters`** is how many filters are on the process.
- **`NoNewPrivs`** is the `no_new_privs` bit, the second half of this lesson.
- **`actions_avail`** lists the answers this kernel lets a filter give.

## Block one system call: enosys

**`enosys`**, from util-linux, installs a filter that makes the calls you name with **`-s`** fail with `ENOSYS`, "Function not implemented", then runs a command under it. enosys(1):

```text
enosys is a simple command to execute a child process for which certain
syscalls fail with errno ENOSYS.

It can be used to test the behavior of applications in the face of
missing syscalls as would happen when running on old kernels.
```

`uname` asks the kernel its name and release with the `uname` system call; `socket` is the call behind every network connection; `unshare` is the one that made namespaces, in the first lesson of this module:

```console runnable
$ uname -r
6.12.76-linuxkit
$ enosys -s uname uname -r
uname: cannot get system name: Function not implemented
$ enosys -s socket python3 -c 'import socket; socket.socket()'
Traceback (most recent call last):
  File "<string>", line 1, in <module>
    import socket; socket.socket()
                   ~~~~~~~~~~~~~^^
  File "/usr/lib/python3.14/socket.py", line 236, in __init__
    _socket.socket.__init__(self, family, type, proto, fileno)
    ~~~~~~~~~~~~~~~~~~~~~~~^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
OSError: [Errno 38] Function not implemented
$ enosys -s unshare unshare --user true
unshare: unshare failed: Function not implemented
```

The program is not told why: it asked for something and got an error back, as if the kernel had never had that call. `strace` shows what `enosys` does, and what `uname` gets. **`-e trace=`** picks the calls to show; the full path, `/usr/bin/uname`, saves `execve` trying four folders of `$PATH` first:

```console runnable
$ strace -e trace=prctl,seccomp,execve,uname enosys -s uname /usr/bin/uname -r
execve("/usr/bin/enosys", ["enosys", "-s", "uname", "/usr/bin/uname", "-r"], 0xffffd63572f0 /* 20 vars */) = 0
prctl(PR_GET_SECCOMP)                   = 0
prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0)  = 0
seccomp(SECCOMP_SET_MODE_FILTER, SECCOMP_FILTER_FLAG_SPEC_ALLOW, {len=7, filter=0xffffc0d2f418}) = 0
execve("/usr/bin/uname", ["/usr/bin/uname", "-r"], 0xffffc0d37638 /* 20 vars */) = 0
uname(0xfffff86947b8)                   = -1 ENOSYS (Function not implemented)
uname: cannot get system name: Function not implemented
+++ exited with 1 +++
```

Read it in order:

1. **`prctl(PR_SET_NO_NEW_PRIVS, 1)`** sets the `no_new_privs` bit. An ordinary user may not install a filter without it, as the section on it below shows.
2. **`seccomp(SECCOMP_SET_MODE_FILTER, …, {len=7, …})`** installs a filter seven instructions long.
3. **`execve`** runs `uname` in the same process. The filter stays on through it.
4. **`uname(…) = -1 ENOSYS`**: the kernel ran the filter, the filter said fail, and the real `uname` code never ran.

## A filter stays, stacks and is inherited

The status lines of a process under `enosys` show the filter and the bit:

```console runnable
$ enosys -s uname grep -E '^(NoNewPrivs|Seccomp)' /proc/self/status
NoNewPrivs:	1
Seccomp:	2
Seccomp_filters:	1
$ enosys -s uname sh -c 'uname -r'
uname: cannot get system name: Function not implemented
$ enosys -s uname enosys -s socket grep Seccomp_filters /proc/self/status
Seccomp_filters:	2
```

There is no call that takes a filter off. A process may add more, and the kernel runs them all, newest first, and keeps the strictest answer. Every child the process starts gets the same filters, and they survive `execve`. seccomp(2):

```text
If fork(2) or clone(2) is allowed by the filter, any child
processes will be constrained to the same system call
filters as the parent.  If execve(2) is allowed, the
existing filters will be preserved across a call to
execve(2).
```

That is what makes a filter worth having: a container's first process gets one before it runs the container's program, and nothing the program does, or starts, gets out of it.

A filter matches calls by **number**, not by name, and the numbers belong to an architecture. `enosys --list` prints this machine's table:

```console runnable
$ uname -m
aarch64
$ enosys --list | wc -l
327
$ enosys --list | grep -w -E 'uname|socket|unshare|mkdirat'
   34 mkdirat
  198 socket
  160 uname
   97 unshare
$ enosys -s mkdir true
enosys: Unknown syscall: 'mkdir'
```

On ARM64, `uname` is call 160; on x86-64 it is 63. ARM64 has no `mkdir` call at all, only `mkdirat`, so `mkdir` makes `mkdirat` here; on x86-64 both exist, the last command prints nothing, and `mkdir` makes the older `mkdir` call.

## What a filter is

A filter is a program in **classic BPF**, the small instruction set `tcpdump` compiles its filters to: each instruction eight bytes, no loops, run by the kernel on a 64-byte record of the call, `struct seccomp_data`, which holds the call's number, the architecture, the address it was made from and its six arguments. **`--dump`** writes the one `enosys` made to a file, and `setpriv --seccomp-filter` loads a file like it:

```console runnable
$ enosys -s uname --dump=nouname.bpf
$ ls -l nouname.bpf
-rw-r--r-- 1 learner learner 56 Oct 29 22:04 nouname.bpf
$ setpriv --seccomp-filter nouname.bpf uname -r
uname: cannot get system name: Function not implemented
```

56 bytes is the seven instructions `strace` counted. Here are seven like them, in C, with the macros the kernel's headers define, in a program that blocks `uname` and runs its arguments:

```sh runnable
cat > deny.c <<'EOF'
/* deny: run a command with one system call blocked */
#include <errno.h>
#include <stddef.h>
#include <stdio.h>
#include <sys/prctl.h>
#include <sys/syscall.h>
#include <unistd.h>
#include <linux/audit.h>
#include <linux/filter.h>
#include <linux/seccomp.h>

#ifdef __x86_64__
#define ARCH AUDIT_ARCH_X86_64
#else
#define ARCH AUDIT_ARCH_AARCH64
#endif

int main(int argc, char **argv)
{
    struct sock_filter filter[] = {
        /* the architecture: system call numbers mean nothing without it */
        BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, arch)),
        BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, ARCH, 1, 0),
        BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_KILL_PROCESS),
        /* the system call number: uname fails with EPERM, the rest run */
        BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, nr)),
        BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, __NR_uname, 0, 1),
        BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ERRNO | EPERM),
        BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ALLOW),
    };
    struct sock_fprog prog = { sizeof filter / sizeof filter[0], filter };

    if (prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0) == -1) {
        perror("no_new_privs");
        return 1;
    }
    if (prctl(PR_SET_SECCOMP, SECCOMP_MODE_FILTER, &prog) == -1) {
        perror("seccomp");
        return 1;
    }
    execvp(argv[1], argv + 1);
    perror(argv[1]);
    return 127;
}
EOF
```

The filter, one line at a time:

| Instruction | What it does |
| --- | --- |
| `BPF_LD … arch` | Load the call's architecture into the accumulator |
| `BPF_JUMP … ARCH, 1, 0` | If it is this machine's, skip one instruction; if not, go on to the next |
| `BPF_RET … KILL_PROCESS` | A call from another architecture: kill the process |
| `BPF_LD … nr` | Load the call's number |
| `BPF_JUMP … __NR_uname, 0, 1` | If it is `uname`, go on; if not, skip one |
| `BPF_RET … ERRNO \| EPERM` | `uname`: fail it, with `EPERM` |
| `BPF_RET … ALLOW` | Everything else: run it |

`__NR_uname` comes from `<sys/syscall.h>`, which has the numbers of the architecture you compile on. The architecture check is there because one machine can run code of more than one: an x86-64 kernel also takes 32-bit x86 calls, whose numbers are different, so a filter that only read `nr` could be stepped round. `SECCOMP_RET_ERRNO` carries the error number in its low 16 bits. Compile it and try it:

```console runnable
$ gcc -Wall -o deny deny.c
$ ./deny uname -r
uname: cannot get system name: Operation not permitted
$ ./deny id -un
learner
```

`Operation not permitted` is `EPERM`, the error the filter chose; `enosys` chose `ENOSYS`. A filter sees the six arguments as numbers only. For `openat` the file name is an address in the process's memory, which the filter cannot follow, so seccomp can block opening files but not opening one file: paths are for the permission checks, and for AppArmor and SELinux.

## Errno, or kill

`ERRNO` lets the program carry on and decide what to do, which is what most programs need: a program that gets `ENOSYS` often takes it for an old kernel and tries an older call instead. The other answers, from `actions_avail`:

| Action | The call | The process |
| --- | --- | --- |
| `allow` | runs | carries on |
| `errno` | fails with the error the filter names | carries on |
| `kill_process` | does not run | is killed, every thread, as by `SIGSYS` |
| `kill_thread` | does not run | the thread that made it is killed |
| `trap` | does not run | gets a `SIGSYS` it may catch |
| `log` | runs, and is logged | carries on |
| `user_notif` | waits for another process to answer for it | waits |
| `trace` | goes to a `ptrace` tracer | waits, or fails with `ENOSYS` if there is none |

Make a copy of `deny.c` that kills instead, with `sed` swapping the one action, and run it:

```console runnable
$ sed 's/SECCOMP_RET_ERRNO | EPERM/SECCOMP_RET_KILL_PROCESS/' deny.c > fatal.c
$ gcc -Wall -o fatal fatal.c
$ ./fatal uname -r
Bad system call            ./fatal uname -r
$ echo $?
159
$ kill -l 159
SYS
```

The kernel killed `uname` the moment it made the call, before it could print anything. 159 is 128 plus 31, the number of `SIGSYS`, and the shell names it "Bad system call". seccomp(2):

```text
SECCOMP_RET_KILL_PROCESS (since Linux 4.14)
       This value results in immediate termination of the process,
       with a core dump.  The system call is not executed.
```

There is no core file here: `ulimit -c` is 0, the size limit on core dumps, so the kernel writes none.

## Why a filter needs no_new_privs

`deny` sets the bit before it installs the filter. Take that out, with a `sed` that deletes from the `NO_NEW_PRIVS` line to the end of its `if`, and the kernel refuses the filter:

```console runnable
$ sed '/NO_NEW_PRIVS/,/^    }/d' deny.c > nonnp.c
$ gcc -Wall -o nonnp nonnp.c
$ ./nonnp uname -r
seccomp: Permission denied
$ sudo ./nonnp uname -r
uname: cannot get system name: Operation not permitted
```

Root may install a filter without the bit; an ordinary user may not. seccomp(2) says why:

```text
In order to use the SECCOMP_SET_MODE_FILTER operation,
either the calling thread must have the CAP_SYS_ADMIN
capability in its user namespace, or the thread must
already have the no_new_privs bit set.  If that bit was not
already set by an ancestor of this thread, the thread must
make the following call:

    prctl(PR_SET_NO_NEW_PRIVS, 1);

Otherwise, the SECCOMP_SET_MODE_FILTER operation fails and
returns EACCES in errno.  This requirement ensures that an
unprivileged process cannot apply a malicious filter and
then invoke a set-user-ID or other privileged program using
execve(2), thus potentially compromising that program.
```

A setuid program such as `sudo` or `passwd` runs as root on behalf of a user who is not. If that user could put a filter on it first, they could make the calls it relies on to drop its privileges fail, or lie: a `setuid` that returns 0 without doing anything, and a program that thinks it is now `learner` and carries on as root.

## no_new_privs on its own

The bit is useful without a filter too. PR_SET_NO_NEW_PRIVS(2const):

```text
Set the calling thread's no_new_privs attribute.  With
no_new_privs set to 1, execve(2) promises not to grant privileges
to do anything that could not have been done without the execve(2)
call (for example, rendering the set-user-ID and set-group-ID mode
bits, and file capabilities non-functional).

Once set, the no_new_privs attribute cannot be unset.  The setting
of this attribute is inherited by children created by fork(2) and
clone(2), and preserved across execve(2).
```

**`setpriv --no-new-privs`** sets it and runs a command. The `rcat` here is the copy of `cat` with a file capability, from the lesson before this one:

```console runnable
$ setpriv --no-new-privs grep NoNewPrivs /proc/self/status
NoNewPrivs:	1
$ setpriv --no-new-privs sudo true
sudo: The "no new privileges" flag is set, which prevents sudo from running as root.
sudo: If sudo is running in a container, you may need to adjust the container configuration to disable the flag.
$ cp /usr/bin/cat rcat
$ sudo setcap cap_dac_read_search+ep rcat
$ ./rcat /etc/shadow | head -n 1 | cut -d: -f1
root
$ setpriv --no-new-privs ./rcat /etc/shadow
rcat: /etc/shadow: Permission denied
$ setpriv --no-new-privs unshare --user --map-root-user id -u
0
```

- **`sudo`** is setuid root. With the bit set, it would start as `learner`, so it says so and stops.
- **`rcat`** keeps its file capability, and the kernel does not grant it: it reads what `learner` may read.
- **`unshare --user`** still works. A user namespace grants no privilege over anything outside it, so the bit does not stop one. It does open kernel code that otherwise only root reaches, which is one reason Docker's default seccomp filter refuses `unshare`, and new namespaces from `clone`, to a container.

Docker sets the bit for a container with `--security-opt no-new-privileges`, and gives every container a default seccomp filter, an allow-list that leaves out about 44 of the more than 300 calls: the Docker course covers both in its *Security* module, in the lesson *Seccomp and security profiles*. systemd does the same for a service with `NoNewPrivileges=` and `SystemCallFilter=`, the last lesson of this module.

## Mistakes

**Blocking a call by name, when the program uses another.** `mkdir` makes `mkdirat` on ARM64 and `mkdir` on x86-64; `cat` opens files with `openat`, never `open`. Block the one `strace` shows, or better, list what a program may call and block everything else. seccomp(2):

```text
It is strongly recommended to use an allow-list approach whenever
possible because such an approach is more robust and simple.  A
deny-list will have to be updated whenever a potentially dangerous
system call is added (or a dangerous flag or option if those are
deny-listed), and it is often possible to alter the representation
of a value without altering its meaning, leading to a deny-list
bypass.
```

**Leaving out the architecture check.** Without it, a process can make the same call through another architecture's numbers, which the filter's comparisons do not match.

**Killing where an error would do.** `kill_process` is right for a call that should never happen; for a call a program might try and do without, `errno` lets it carry on. `ENOSYS` makes many programs try an older call; `EPERM` makes them report a failure.

**Expecting to take a filter or the bit off.** Neither comes off, for the process or anything it starts. Try a filter on a command, like `enosys` does, never on your login shell.

**Running `sudo` under `no_new_privs`.** Nothing setuid or with file capabilities gains anything under the bit. Run the privileged part first, and set the bit, or the filter, last.

## Check yourself

```quiz
id: sm-errno
question: "A program runs under a filter that answers `SECCOMP_RET_ERRNO | EPERM` for `uname`. What happens when it calls `uname`?"
options:
  - text: "The call does not run, and the program gets -1 with errno set to EPERM"
    correct: true
  - "The program is killed with SIGSYS"
  - "The call runs, and the kernel logs it"
  - "The program waits until a tracer allows it"
explain: "`ERRNO` returns the low 16 bits of the answer as the error; the program carries on and decides what to do."
```

```quiz
id: sm-nnp
question: "Why may an ordinary user install a seccomp filter only after setting `no_new_privs`?"
options:
  - text: "Otherwise they could put a filter on a setuid program, and make the calls it uses to drop privilege fail or lie"
    correct: true
  - "Because a filter needs `CAP_SYS_ADMIN`, which the bit grants"
  - "Because the bit turns the filter on"
  - "Because filters only work in a new user namespace"
explain: "With the bit set, `execve` grants nothing, so a filter can no longer reach a program that runs with more privilege than its caller."
```

```quiz
id: sm-inherit
question: "A shell runs `enosys -s socket bash`. In that bash, you run `sudo curl https://example.com`. What happens?"
options:
  - text: "`sudo` refuses to run, because `no_new_privs` is set; and nothing started from that bash can open a socket"
    correct: true
  - "`curl` runs as root, and root may open sockets"
  - "`sudo` removes the filter"
  - "`curl` works, because the filter was on `enosys`, not on bash"
explain: "Filters and the bit pass to every child and survive `execve`; neither can be taken off."
```

```quiz
id: sm-arch
question: "Why does a seccomp filter check `seccomp_data.arch` before it reads the call number?"
options:
  - text: "Call numbers belong to an architecture, and some kernels take calls from more than one, such as 32-bit calls on x86-64"
    correct: true
  - "Because the kernel refuses filters without it"
  - "To make the filter faster"
  - "Because the call number is stored inside the arch field"
explain: "`uname` is 160 on ARM64 and 63 on x86-64; a filter that does not check would match the wrong calls for code of another architecture."
```

```quiz
id: sm-path
question: "Can a seccomp filter let a program open `/etc/hosts` and refuse `/etc/shadow`?"
options:
  - text: "No: the path is an address in the program's memory, and a filter sees the arguments only as numbers"
    correct: true
  - "Yes: it compares the first argument with the path"
  - "Yes, with `SECCOMP_RET_LOG`"
  - "Only for root"
explain: "A filter decides by call and by argument values; which file is the business of file permissions, or of AppArmor and SELinux."
```

```command
id: sm-socket-cmd
question: "Run `id -un` with the `socket` system call failing as if the kernel did not have it."
accept:
  - "enosys -s socket id -un"
  - "enosys --syscall socket id -un"
pattern: '^enosys (-s ?|--syscall[ =])socket( --)? id -un$'
explain: "`enosys` fails the calls you name with ENOSYS, then runs the command; `id` makes no socket calls, so it prints `learner`."
```

## Practice

```task
id: sm-nonet
title: A command with no network
goal: |
  Write `~/lab/isolation-from-scratch/seccomp-and-no-new-privileges/nonet.sh`, a script that runs the command it is given, with its arguments, as you, under a seccomp filter that makes the `socket` system call fail, so that neither the command nor anything it starts may open a socket. Every other call works.
setup: |
  mkdir -p /home/learner/lab/isolation-from-scratch/seccomp-and-no-new-privileges; rm -f /home/learner/lab/isolation-from-scratch/seccomp-and-no-new-privileges/nonet.sh
hints:
  - '`enosys -s CALL CMD` runs CMD with CALL failing; `"$@"` is the script''s arguments.'
  - 'A filter passes to every child, so blocking `socket` once covers everything the command starts.'
checks:
  - name: the command runs as learner, and other calls work
    run: |
      f=/home/learner/lab/isolation-from-scratch/seccomp-and-no-new-privileges/nonet.sh; [ -f $f ] && echo "$(sh $f id -un 2>&1) $(sh $f uname -s 2>&1)" || echo "no nonet.sh"
    expect: learner Linux
  - name: the command runs under a seccomp filter
    run: |
      f=/home/learner/lab/isolation-from-scratch/seccomp-and-no-new-privileges/nonet.sh; [ -f $f ] && sh $f grep '^Seccomp:' /proc/self/status 2>&1 | awk '{print $2}' || echo "no nonet.sh"
    expect: "2"
  - name: neither the command nor its children may open a socket
    run: |
      f=/home/learner/lab/isolation-from-scratch/seccomp-and-no-new-privileges/nonet.sh; [ -f $f ] || { echo "no nonet.sh"; exit; }
      p='import socket
      try:
          socket.socket(); print("a socket")
      except OSError:
          print("no socket")'
      echo "$(sh $f python3 -c "$p" 2>&1) $(sh $f sh -c 'python3 -c "$1"' sh "$p" 2>&1)"
    expect: no socket no socket
solution: |
  printf '%s\n' 'enosys -s socket "$@"' > ~/lab/isolation-from-scratch/seccomp-and-no-new-privileges/nonet.sh
```

```task
id: sm-fatal
title: Kill on unshare
goal: |
  `~/lab/isolation-from-scratch/seccomp-and-no-new-privileges/deny.c` is the lesson's program: it fails `uname` with `EPERM`. Change it so that the process is killed the moment it calls `unshare`, and `uname` works again, and compile it to `deny` in the same folder.
setup: |
  d=/home/learner/lab/isolation-from-scratch/seccomp-and-no-new-privileges; mkdir -p $d; rm -f $d/deny
  cat > $d/deny.c <<'EOF'
  /* deny: run a command with one system call blocked */
  #include <errno.h>
  #include <stddef.h>
  #include <stdio.h>
  #include <sys/prctl.h>
  #include <sys/syscall.h>
  #include <unistd.h>
  #include <linux/audit.h>
  #include <linux/filter.h>
  #include <linux/seccomp.h>

  #ifdef __x86_64__
  #define ARCH AUDIT_ARCH_X86_64
  #else
  #define ARCH AUDIT_ARCH_AARCH64
  #endif

  int main(int argc, char **argv)
  {
      struct sock_filter filter[] = {
          /* the architecture: system call numbers mean nothing without it */
          BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, arch)),
          BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, ARCH, 1, 0),
          BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_KILL_PROCESS),
          /* the system call number: uname fails with EPERM, the rest run */
          BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, nr)),
          BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, __NR_uname, 0, 1),
          BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ERRNO | EPERM),
          BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ALLOW),
      };
      struct sock_fprog prog = { sizeof filter / sizeof filter[0], filter };

      if (prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0) == -1) {
          perror("no_new_privs");
          return 1;
      }
      if (prctl(PR_SET_SECCOMP, SECCOMP_MODE_FILTER, &prog) == -1) {
          perror("seccomp");
          return 1;
      }
      execvp(argv[1], argv + 1);
      perror(argv[1]);
      return 127;
  }
  EOF
hints:
  - 'The number to match is `__NR_unshare`; the answer for it is `SECCOMP_RET_KILL_PROCESS`.'
  - '`sed -i ''s/OLD/NEW/'' deny.c` changes a line in place; `gcc -o deny deny.c` compiles it.'
checks:
  - name: deny runs a command, uname included
    run: |
      d=/home/learner/lab/isolation-from-scratch/seccomp-and-no-new-privileges/deny; [ -x $d ] && echo "$($d id -un 2>&1) $($d uname -s 2>&1)" || echo "no deny"
    expect: learner Linux
  - name: a command that calls unshare is killed by SIGSYS
    run: |
      d=/home/learner/lab/isolation-from-scratch/seccomp-and-no-new-privileges/deny; [ -x $d ] || { echo "no deny"; exit; }; ulimit -c 0
      s=$(sh -c "$d unshare --user true 2>/dev/null; echo \$?" 2>/dev/null); [ "$s" = 159 ] && echo "killed by SIGSYS" || echo "exit status $s"
    expect: killed by SIGSYS
  - name: the filter is deny's own, with no_new_privs set
    run: |
      d=/home/learner/lab/isolation-from-scratch/seccomp-and-no-new-privileges/deny; [ -x $d ] && $d grep -E '^(NoNewPrivs|Seccomp_filters):' /proc/self/status 2>&1 | awk '{print $2}' | paste -sd ' ' || echo "no deny"
    expect: 1 1
solution: |
  cd ~/lab/isolation-from-scratch/seccomp-and-no-new-privileges && sed -i 's/__NR_uname/__NR_unshare/; s/SECCOMP_RET_ERRNO | EPERM/SECCOMP_RET_KILL_PROCESS/' deny.c && gcc -o deny deny.c
```

```task
id: sm-which
title: Which one is confined?
goal: |
  Three processes named `sleep`, started as you with the argument `2718`, are running on this machine. One has neither a filter nor `no_new_privs`, one has `no_new_privs` and no filter, and one has a seccomp filter. Write the process ID of the one with the filter, alone on a line, to `~/lab/isolation-from-scratch/seccomp-and-no-new-privileges/filtered.txt`.
setup: |
  d=/home/learner/lab/isolation-from-scratch/seccomp-and-no-new-privileges; mkdir -p $d; rm -f $d/filtered.txt
  for p in $(pgrep -x sleep -u learner); do grep -q 2718 /proc/$p/cmdline 2>/dev/null && kill $p; done
  n=2718; for w in "" "setpriv --no-new-privs" "enosys -s uname"; do setsid $w sleep $n < /dev/null > /dev/null 2>&1 & done
  until [ "$(for p in $(pgrep -x sleep -u learner); do grep -q 2718 /proc/$p/cmdline && echo $p; done | wc -l)" -eq 3 ]; do sleep 0.1; done
hints:
  - '`pgrep -a -x sleep` lists the processes named sleep, with their arguments.'
  - '`/proc/PID/status` has a `Seccomp:` line: `2` means a filter.'
checks:
  - name: filtered.txt holds the PID of the sleep with a seccomp filter
    run: |
      f=/home/learner/lab/isolation-from-scratch/seccomp-and-no-new-privileges/filtered.txt; [ -f $f ] || { echo "no filtered.txt"; exit; }
      w=$(for p in $(pgrep -x sleep -u learner); do grep -q 2718 /proc/$p/cmdline && grep -q '^Seccomp:.2' /proc/$p/status && echo $p; done)
      [ "$(cat $f)" = "$w" ] && echo "the filtered one" || echo "filtered.txt has $(cat $f | head -c 40), the filtered sleep is $w"
    expect: the filtered one
solution: |
  for p in $(pgrep -x sleep); do grep -q '^Seccomp:.2' /proc/$p/status && grep -q 2718 /proc/$p/cmdline && echo $p; done > ~/lab/isolation-from-scratch/seccomp-and-no-new-privileges/filtered.txt
```
