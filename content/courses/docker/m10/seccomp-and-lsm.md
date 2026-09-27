---
id: seccomp-and-lsm
title: Seccomp and security profiles
summary: Every container already runs behind a filter that blocks dangerous system calls, and often behind an AppArmor or SELinux policy too. Learn what the default seccomp profile does, how to see it working, why `seccomp=unconfined` is a bad idea, and how to write a small custom profile of your own.
minutes: 14
objectives:
  - Explain what a system call filter is, and what Docker's default profile blocks
  - Check whether a process is filtered, from `/proc/<pid>/status`
  - Write and apply a custom seccomp profile with `--security-opt seccomp=`
  - Describe what AppArmor and SELinux add, and when `unconfined` is justified
sources:
  - title: Seccomp security profiles for Docker
    url: https://docs.docker.com/engine/security/seccomp/
  - title: AppArmor security profiles for Docker
    url: https://docs.docker.com/engine/security/apparmor/
resources:
  - title: "Docker's default seccomp profile"
    url: https://github.com/moby/profiles/blob/main/seccomp/default.json
    kind: spec
    note: "The actual allowlist, with the conditions that depend on capabilities and architecture."
  - title: "seccomp(2) manual page"
    url: https://man7.org/linux/man-pages/man2/seccomp.2.html
    kind: reference
    note: "The kernel interface behind the profiles."
  - title: "syscalls(2) manual page"
    url: https://man7.org/linux/man-pages/man2/syscalls.2.html
    kind: reference
    note: "Every Linux system call, for reading and writing profiles."
  - title: "Compose file reference: security_opt"
    url: https://docs.docker.com/reference/compose-file/services/#security_opt
    kind: reference
    note: "Apply seccomp and AppArmor profiles to Compose services."
---

## A filter on system calls

Programs ask the kernel for everything, opening files, creating processes, mounting filesystems, through **system calls**. Linux has over 300 of them. Most applications use a small fraction, and some calls are rarely needed but powerful: rebooting, loading kernel modules, changing the clock, creating new namespaces.

**Seccomp** lets a process install a filter that the kernel checks on every system call. Docker applies a **default profile** to every container: an allowlist that permits what ordinary programs need and blocks around 44 risky calls, such as `reboot`, `mount`, `unshare`, `keyctl` and `clock_settime`, unless the matching capability is granted.

```console
$ docker run --rm alpine:3.22 grep Seccomp: /proc/1/status
Seccomp:	2
$ docker run --rm alpine:3.22 unshare -U true
unshare: unshare(0x10000000): Operation not permitted
```

`Seccomp: 2` means "filtered". A blocked call fails with `Operation not permitted`, and the program usually reports that.

## unconfined

```console
$ docker run --rm --security-opt seccomp=unconfined alpine:3.22 grep Seccomp: /proc/1/status
Seccomp:	0
$ docker run --rm --security-opt seccomp=unconfined alpine:3.22 unshare -U true && echo allowed
allowed
```

`seccomp=unconfined` removes the filter entirely. It is occasionally used to diagnose whether seccomp is behind a failure; once confirmed, write a profile that allows the one missing call instead of running without a filter.

```quiz
id: seccomp-two
question: 'What does `Seccomp: 2` in a container''s `/proc/1/status` mean?'
options:
  - Two profiles are loaded
  - text: The process runs with a seccomp filter
    correct: true
  - Seccomp is disabled
  - The container is privileged
explain: 0 means no filter, 2 means filter mode.
```

## A profile of your own

A profile is JSON: a **default action**, and rules for named system calls. This one allows everything except creating directories:

```json
{
  "defaultAction": "SCMP_ACT_ALLOW",
  "syscalls": [
    { "names": ["mkdir", "mkdirat"], "action": "SCMP_ACT_ERRNO" }
  ]
}
```

```console
$ docker run --rm --security-opt seccomp=/root/lab/m10/no-mkdir.json alpine:3.22 sh -c 'mkdir /tmp/x; echo rc=$?'
mkdir: can't create directory '/tmp/x': Operation not permitted
rc=1
```

- `SCMP_ACT_ALLOW` permits a call, `SCMP_ACT_ERRNO` makes it fail, `SCMP_ACT_KILL_PROCESS` kills the process, `SCMP_ACT_LOG` allows and logs.
- One program feature often uses several system calls; `mkdir` and `mkdirat` both create directories, and C libraries pick either.
- Real profiles for production are allowlists (`defaultAction: SCMP_ACT_ERRNO`), usually derived from Docker's default profile rather than written from scratch.

A malformed file fails at once: `docker: compacting json for seccomp profile ... failed`.

## AppArmor and SELinux

On Ubuntu and Debian hosts, Docker also loads an **AppArmor** profile called `docker-default` into every container: it denies things like writing to `/proc/sys` or mounting. On Fedora and RHEL hosts, **SELinux** labels do a similar job. They show up in `docker info` security options. Your sandbox has neither, which is typical for nested setups.

`--security-opt apparmor=unconfined` and `--security-opt label=disable` turn them off, with the same advice as for seccomp. `--privileged` turns all of them off at once.

```quiz
id: kill-vs-errno
question: A custom profile uses `SCMP_ACT_ERRNO` for `chmod`. What does a program see when it calls chmod?
options:
  - It is killed
  - text: The call fails with an error, typically "Operation not permitted"
    correct: true
  - Nothing, the call succeeds silently
  - The container stops
explain: SCMP_ACT_KILL_PROCESS would kill it instead.
```

```command
id: seccomp-cmd
question: Run a throwaway `alpine:3.22` container with the seccomp profile `/etc/docker/strict.json`, printing its `Seccomp:` line from `/proc/1/status`.
accept:
  - docker run --rm --security-opt seccomp=/etc/docker/strict.json alpine:3.22 grep Seccomp /proc/1/status
  - 'docker run --rm --security-opt seccomp=/etc/docker/strict.json alpine:3.22 grep Seccomp: /proc/1/status'
  - docker run --rm --security-opt=seccomp=/etc/docker/strict.json alpine:3.22 grep Seccomp /proc/1/status
pattern: '^docker (container )?run --rm --security-opt[ =]seccomp=/etc/docker/strict\.json alpine:3\.22 grep (''|")?Seccomp:?(''|")? /proc/1/status$'
```

```mistakes
- **`seccomp=unconfined` as a permanent fix.** Allow the one call that is missing.
- **Blocking one variant of a call** (`mkdir`) and forgetting its sibling (`mkdirat`).
- **Writing allowlists from scratch.** Start from Docker's default profile.
- **Forgetting that `--privileged` disables seccomp and AppArmor** too.
```

## Practice

```task
id: seccomp-modes
title: Filtered and unfiltered
goal: |
  Run two `alpine:3.22` containers in the background (`sleep 1d`): `sc-default` with the default profile, and `sc-off` with seccomp disabled.
checks:
  - name: sc-default is filtered, sc-off is not
    run: docker exec sc-default grep '^Seccomp:' /proc/1/status; docker exec sc-off grep '^Seccomp:' /proc/1/status
    match: 'Seccomp:\s+2\nSeccomp:\s+0'
solution: |
  docker run -d --name sc-default alpine:3.22 sleep 1d
  docker run -d --name sc-off --security-opt seccomp=unconfined alpine:3.22 sleep 1d
```

```exercise
id: no-mkdir
title: A profile that forbids new directories
prompt: |
  Write a seccomp profile that allows every system call **except** the ones that create directories, which must fail with an error. Other file operations, such as creating files, must keep working.

  The checker runs `alpine:3.22` with your profile.
file: /root/lab/m10/no-mkdir.json
lang: json
starter: |
  {
    "defaultAction": "SCMP_ACT_ALLOW",
    "syscalls": []
  }
checks:
  - name: The profile is valid JSON
    run: jq -r .defaultAction /root/lab/m10/no-mkdir.json
    expect: SCMP_ACT_ALLOW
  - name: mkdir fails
    run: docker run --rm --security-opt seccomp=/root/lab/m10/no-mkdir.json alpine:3.22 sh -c 'mkdir /tmp/x 2>&1; echo rc=$?'
    match: '.*Operation not permitted\nrc=1'
  - name: Creating files still works
    run: docker run --rm --security-opt seccomp=/root/lab/m10/no-mkdir.json alpine:3.22 sh -c 'touch /tmp/f && echo files-ok'
    expect: files-ok
solution: |
  {
    "defaultAction": "SCMP_ACT_ALLOW",
    "syscalls": [
      { "names": ["mkdir", "mkdirat"], "action": "SCMP_ACT_ERRNO" }
    ]
  }
```
