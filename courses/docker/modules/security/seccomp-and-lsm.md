---
id: seccomp-and-lsm
title: Seccomp and security profiles
summary: "Every container runs behind a seccomp filter that checks each system call before the kernel runs it. Find the profile Docker really generated for a container, tell a seccomp refusal from a missing capability, see how capabilities, the kernel and the CPU change the profile, write profiles with every action and condition, debug them with strace and the kernel log, and use the other `--security-opt` switches."
minutes: 55
objectives:
  - Check that the kernel and the daemon support seccomp, and read a process's `Seccomp`, `Seccomp_filters` and `NoNewPrivs` fields
  - Find the seccomp section Docker generated in a container's OCI spec, and explain each rule of the default profile
  - Tell a seccomp refusal from a capability or kernel refusal with a marker errno
  - Explain how capabilities, the kernel version and the CPU architecture change the default profile
  - Write profiles with the ERRNO, KILL, TRAP, TRACE, LOG and NOTIFY actions, `errnoRet`, argument rules, `includes` and `excludes`, and read every error a broken profile gives
  - Debug a refusal with strace and the kernel's audit records, and know their limits
  - Use `systempaths=unconfined`, `writable-cgroups`, `apparmor=` and `label=`, and know what each one changes
sources:
  - title: Seccomp security profiles for Docker
    url: https://docs.docker.com/engine/security/seccomp/
  - title: "docker container run: --security-opt"
    url: https://docs.docker.com/reference/cli/docker/container/run/#security-opt
  - title: AppArmor security profiles for Docker
    url: https://docs.docker.com/engine/security/apparmor/
resources:
  - title: "moby/profiles seccomp v0.2.3: default.json"
    url: https://github.com/moby/profiles/blob/seccomp/v0.2.3/seccomp/default.json
    kind: spec
    note: "The default profile Docker 29.8.1 is built with: 33 rules, 9 architectures, and the conditions on capabilities, kernel and CPU."
  - title: "moby/profiles seccomp v0.2.3: seccomp_linux.go"
    url: https://github.com/moby/profiles/blob/seccomp/v0.2.3/seccomp/seccomp_linux.go
    kind: reference
    note: "setupSeccomp: how the daemon turns a profile into the OCI spec, dropping rules by architecture, capability and kernel version."
  - title: "Moby docker-v29.8.1: daemon/seccomp_linux.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/seccomp_linux.go
    kind: reference
    note: "WithSeccomp: unconfined, --privileged, builtin, a profile of your own, and the daemon's default."
  - title: "Docker CLI v29.8.1: cli/command/container/opts.go"
    url: https://github.com/docker/cli/blob/v29.8.1/cli/command/container/opts.go
    kind: reference
    note: "parseSecurityOpts: the CLI reads a profile file and sends its compacted JSON; parseSystemPaths handles systempaths=unconfined."
  - title: "Moby docker-v29.8.1: daemon/daemon_unix.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/daemon_unix.go
    kind: reference
    note: "parseSecurityOpt: every --security-opt key the daemon accepts, and the warning for a `:` separator."
  - title: "OCI runtime spec: Seccomp"
    url: https://github.com/opencontainers/runtime-spec/blob/main/config-linux.md#seccomp
    kind: spec
    note: "The fields runc receives: actions, operators, flags and listenerPath."
  - title: "seccomp(2) manual page"
    url: https://man7.org/linux/man-pages/man2/seccomp.2.html
    kind: reference
    note: "The kernel interface: filter return values, their order of precedence, and what TRAP and TRACE do."
  - title: "syscalls(2) manual page"
    url: https://man7.org/linux/man-pages/man2/syscalls.2.html
    kind: reference
    note: "Every Linux system call, for reading and writing profiles."
  - title: "Compose file reference: security_opt"
    url: https://docs.docker.com/reference/compose-file/services/#security_opt
    kind: reference
    note: "Apply seccomp and AppArmor profiles to Compose services."
---

A program asks the kernel for everything it does: opening a file, starting a process, mounting a filesystem. Each request is a **system call**, and Linux has more than 300 of them. **Seccomp** (secure computing mode) lets a process attach a filter that the kernel runs on every system call before the call itself. Docker attaches one to every container.

This lesson reads that filter from the inside. All output comes from the lab node: Docker 29.8.1 on the Linux 6.12 kernel of a Docker Desktop VM, on an arm64 (aarch64) CPU.

## Is seccomp there?

The docs name two requirements:

> This feature is available only if Docker has been built with `seccomp` and the kernel is configured with `CONFIG_SECCOMP` enabled. (from the docs)

Their check reads the kernel's build configuration from `/boot`:

```bash
grep CONFIG_SECCOMP= /boot/config-$(uname -r)
```

On the lab node there is no such file. This kernel publishes its configuration in `/proc/config.gz` instead:

```console runnable
$ grep CONFIG_SECCOMP= /boot/config-$(uname -r)
grep: /boot/config-6.12.76-linuxkit: No such file or directory
$ zcat /proc/config.gz | grep -E '^CONFIG_SECCOMP'
CONFIG_SECCOMP=y
CONFIG_SECCOMP_FILTER=y
```

- `CONFIG_SECCOMP=y` is seccomp itself.
- `CONFIG_SECCOMP_FILTER=y` is filter mode, which runs a small BPF program on each call. Docker needs it.

The daemon reports what it found:

```console runnable
$ docker info --format '{{json .SecurityOptions}}'
["name=seccomp,profile=builtin","name=cgroupns"]
```

- `name=seccomp,profile=builtin` means seccomp works, and containers that ask for nothing get the built-in profile. A daemon-wide profile in `daemon.json` would show its path here instead. The *Daemon security defaults* lesson in [[engine-hardening]] covers that.
- `name=cgroupns` is unrelated to seccomp: each container gets its own cgroup namespace.

The kernel also lists the answers a filter may give:

```console runnable
$ cat /proc/sys/kernel/seccomp/actions_avail
kill_process kill_thread trap errno user_notif trace log allow
```

Each word matches one `SCMP_ACT_` action in a profile: `kill_process` is `SCMP_ACT_KILL_PROCESS`, `kill_thread` is `SCMP_ACT_KILL_THREAD` and `SCMP_ACT_KILL`, `user_notif` is `SCMP_ACT_NOTIFY`, and the rest keep their names. [Every action](#every-action) runs each one.

## What a container gets

Three lines of `/proc/<pid>/status` describe a process's filtering:

```console runnable
$ docker run --rm alpine:3.22 grep -E '^(NoNewPrivs|Seccomp)' /proc/1/status
NoNewPrivs:	0
Seccomp:	2
Seccomp_filters:	1
```

- `NoNewPrivs: 0` means no-new-privileges is off. That is a separate switch, covered in *Capabilities and privileges*.
- `Seccomp: 2` is the mode:
  - 0 means no seccomp.
  - 1 means strict mode, where only `read`, `write`, `_exit` and `sigreturn` work.
  - 2 means filter mode, which is what Docker uses.
- `Seccomp_filters: 1` is how many filters are attached. Filters stack: a process can add more but can never remove one, and each call must pass all of them.

The default profile refuses to create a user namespace:

```console runnable
$ docker run --rm alpine:3.22 unshare -U true
unshare: unshare(0x10000000): Operation not permitted
```

`0x10000000` is the `CLONE_NEWUSER` flag. `seccomp=unconfined` attaches no filter, and the same call works:

```console runnable
$ docker run --rm --security-opt seccomp=unconfined alpine:3.22 grep -E '^(NoNewPrivs|Seccomp)' /proc/1/status
NoNewPrivs:	0
Seccomp:	0
Seccomp_filters:	0
$ docker run --rm --security-opt seccomp=unconfined alpine:3.22 unshare -U true && echo allowed
allowed
```

`--privileged` also attaches no filter:

```console runnable
$ docker run --rm --privileged alpine:3.22 grep -E '^Seccomp' /proc/1/status
Seccomp:	0
Seccomp_filters:	0
```

The daemon decides which filter a container gets when it builds the container's spec (from the source, `daemon/seccomp_linux.go`):

```go
// WithSeccomp sets the seccomp profile
func WithSeccomp(daemon *Daemon, c *container.Container) coci.SpecOpts {
	return func(ctx context.Context, _ coci.Client, _ *containers.Container, s *coci.Spec) error {
		if c.SeccompProfile == dconfig.SeccompProfileUnconfined {
			return nil
		}
		if c.HostConfig.Privileged {
			var err error
			if c.SeccompProfile != "" {
				s.Linux.Seccomp, err = seccomp.LoadProfile(c.SeccompProfile, s)
			}
			return err
		}
		sysInfo, err := daemon.RawSysInfo()
		if err != nil {
			return err
		}
		if !sysInfo.Seccomp {
			if c.SeccompProfile != "" && c.SeccompProfile != dconfig.SeccompProfileDefault {
				return errors.New("seccomp is not enabled in your kernel, cannot run a custom seccomp profile")
			}
			log.G(ctx).Warn("seccomp is not enabled in your kernel, running container without default profile")
			c.SeccompProfile = dconfig.SeccompProfileUnconfined
			return nil
		}
		if s.Linux == nil {
			s.Linux = &specs.Linux{}
		}
		switch {
		case c.SeccompProfile == dconfig.SeccompProfileDefault:
			s.Linux.Seccomp, err = seccomp.GetDefaultProfile(s)
		case c.SeccompProfile != "":
			s.Linux.Seccomp, err = seccomp.LoadProfile(c.SeccompProfile, s)
		case daemon.seccompProfile != nil:
			s.Linux.Seccomp, err = seccomp.LoadProfile(string(daemon.seccompProfile), s)
		case daemon.seccompProfilePath == dconfig.SeccompProfileUnconfined:
			c.SeccompProfile = dconfig.SeccompProfileUnconfined
		default:
			s.Linux.Seccomp, err = seccomp.GetDefaultProfile(s)
		}
		return err
	}
}
```

The cases, in order:

1. **`seccomp=unconfined`**: no filter.
2. **`--privileged`**: no filter, unless the container names a profile of its own. [Writing your own profile](#writing-your-own-profile) shows that case, and a trap in it.
3. **A kernel without seccomp**: a profile of your own is an error. Otherwise the daemon logs a warning and runs the container without a filter.
4. **`seccomp=builtin`**: Docker's default profile, whatever the daemon is configured with.
5. **A profile of your own**: that profile.
6. **The daemon's `seccomp-profile` setting** from `daemon.json`: that profile, or no filter when it is `unconfined`.
7. **Nothing at all**: Docker's default profile.

### Processes started with docker exec

A process started with `docker exec` gets the container's filter:

```console runnable
$ docker run -d --name sc-web alpine:3.22 sleep 1d
e6c9e60a8e2d90e318020ca99c964ae123b901dfae080816c28dffcb433b9fc6
$ docker exec sc-web grep -E '^Seccomp' /proc/self/status
Seccomp:	2
Seccomp_filters:	1
$ docker exec sc-web grep CapEff /proc/self/status
CapEff:	00000000a80425fb
$ docker exec --privileged sc-web sh -c 'grep CapEff /proc/self/status; unshare -U true'
CapEff:	000001ffffffffff
unshare: unshare(0x10000000): Operation not permitted
```

- `a80425fb` is the default set of 14 capabilities.
- `docker exec --privileged` raises the exec'd process to all 41 (`1ffffffffff`), but it gets the **same filter**. `unshare` is still refused.

The profile was built once, when the container was created, from the capabilities the container had then. Seccomp doesn't look at capabilities when a call is made.

The container's record doesn't show the default profile, only a choice you made:

```console runnable
$ docker inspect -f '{{json .HostConfig.SecurityOpt}}' sc-web
null
$ docker run -d --name sc-open --security-opt seccomp=unconfined alpine:3.22 sleep 1d
4bbfd1b5cc52f6f0d0888b5c8c3e585384604c3faa1c5e52b21937ffae906127
$ docker inspect -f '{{json .HostConfig.SecurityOpt}}' sc-open
["seccomp=unconfined"]
```

```quiz
id: seccomp-two
question: 'What does `Seccomp: 2` in a container''s `/proc/1/status` mean?'
options:
  - Two profiles are loaded
  - text: The process runs with a seccomp filter
    correct: true
  - Seccomp is disabled
  - The container is privileged
explain: "0 means no seccomp, 1 strict mode, 2 filter mode. How many filters are attached is the separate `Seccomp_filters` line."
```

```quiz
id: sp-exec-privileged
question: "`web` was started with default options. What happens with `docker exec --privileged web unshare -U true`?"
options:
  - text: It is refused. The exec'd process gets every capability but the container's filter, which was built without `unshare`
    correct: true
  - It works, because --privileged turns seccomp off for the exec'd process
  - It works, because the filter checks capabilities at call time and the process now has CAP_SYS_ADMIN
  - The exec is refused, because a running container can't be made privileged
explain: "The captured run printed `CapEff: 000001ffffffffff` and then `unshare(0x10000000): Operation not permitted`. The profile was generated when the container was created."
```

## The profile Docker actually loads

The daemon doesn't hand runc a profile file. It builds an OCI runtime spec, `config.json`, whose `linux.seccomp` section is the exact filter runc installs. On the lab node, dockerd runs its own containerd, which keeps each container's spec in a bundle directory under this path. `/run/docker` belongs to root, so reading the bundles takes `sudo`:

```bash runnable
B=/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby
```

`moby` is the containerd namespace Docker uses, and each bundle is named after the full container ID:

```console runnable
$ docker run -d --name sc-a alpine:3.22 sleep 1d
828094e7acc68fc60a171de2dca78a7f250534e5482579359ae8888d14d9a02c
$ sudo ls $B/$(docker inspect -f '{{.Id}}' sc-a)
bootstrap.json
config.json
init.pid
log
log.json
options.json
rootfs
runtime
s
shim-binary-path
work
$ sudo jq '.linux.seccomp | {defaultAction, defaultErrnoRet, architectures, flags, rules: (.syscalls | length)}' $B/$(docker inspect -f '{{.Id}}' sc-a)/config.json
{
  "defaultAction": "SCMP_ACT_ERRNO",
  "defaultErrnoRet": 1,
  "architectures": [
    "SCMP_ARCH_AARCH64",
    "SCMP_ARCH_ARM"
  ],
  "flags": null,
  "rules": 14
}
```

- **`defaultAction: SCMP_ACT_ERRNO`**: every call that no rule matches fails with an error. This makes the profile an allowlist.
- **`defaultErrnoRet: 1`**: the error is errno 1, `EPERM`, which prints as "Operation not permitted".
  - The docs say:

    > The effect of `SCMP_ACT_ERRNO` is to cause a `Permission Denied` error. (from the docs)

  - "Permission denied" is a different errno, `EACCES` (13). Every refusal in this lesson prints "Operation not permitted".
- **`architectures`**: the CPU instruction sets the filter covers: native arm64, plus 32-bit arm, which some arm64 kernels can also run (not this one, as [Rules that look at arguments](#rules-that-look-at-arguments) shows). A call made through an instruction set that isn't listed is refused.
- **`flags: null`**: no special filter flags. [Every action](#every-action) uses one.
- **`rules: 14`**: the rules, each one with syscall names, an action, and sometimes conditions on arguments.

Here are the 14 rules, one per line, with the first name of each and how many names it has:

```console runnable
$ sudo jq -c '.linux.seccomp.syscalls[] | {first: .names[0], names: (.names | length), action, errnoRet, args}' $B/$(docker inspect -f '{{.Id}}' sc-a)/config.json
{"first":"accept","names":361,"action":"SCMP_ACT_ALLOW","errnoRet":null,"args":null}
{"first":"process_vm_readv","names":3,"action":"SCMP_ACT_ALLOW","errnoRet":null,"args":null}
{"first":"socket","names":1,"action":"SCMP_ACT_ALLOW","errnoRet":null,"args":[{"index":0,"value":38,"op":"SCMP_CMP_LT"}]}
{"first":"socket","names":1,"action":"SCMP_ACT_ALLOW","errnoRet":null,"args":[{"index":0,"value":39,"op":"SCMP_CMP_EQ"}]}
{"first":"socket","names":1,"action":"SCMP_ACT_ALLOW","errnoRet":null,"args":[{"index":0,"value":40,"op":"SCMP_CMP_GT"}]}
{"first":"personality","names":1,"action":"SCMP_ACT_ALLOW","errnoRet":null,"args":[{"index":0,"value":0,"op":"SCMP_CMP_EQ"}]}
{"first":"personality","names":1,"action":"SCMP_ACT_ALLOW","errnoRet":null,"args":[{"index":0,"value":8,"op":"SCMP_CMP_EQ"}]}
{"first":"personality","names":1,"action":"SCMP_ACT_ALLOW","errnoRet":null,"args":[{"index":0,"value":131072,"op":"SCMP_CMP_EQ"}]}
{"first":"personality","names":1,"action":"SCMP_ACT_ALLOW","errnoRet":null,"args":[{"index":0,"value":131080,"op":"SCMP_CMP_EQ"}]}
{"first":"personality","names":1,"action":"SCMP_ACT_ALLOW","errnoRet":null,"args":[{"index":0,"value":4294967295,"op":"SCMP_CMP_EQ"}]}
{"first":"arm_fadvise64_64","names":6,"action":"SCMP_ACT_ALLOW","errnoRet":null,"args":null}
{"first":"clone","names":1,"action":"SCMP_ACT_ALLOW","errnoRet":null,"args":[{"index":0,"value":2114060288,"op":"SCMP_CMP_MASKED_EQ"}]}
{"first":"clone3","names":1,"action":"SCMP_ACT_ERRNO","errnoRet":38,"args":null}
{"first":"chroot","names":1,"action":"SCMP_ACT_ALLOW","errnoRet":null,"args":null}
```

1. **`accept` … (361 names)**: always allowed.
2. **`process_vm_readv`, `process_vm_writev`, `ptrace`**: allowed. In the source, this rule only applies on kernel 4.8 and newer.
3. **`socket`, three rules**: argument 0 (`index: 0`) is the address family. The rules allow it when it is below 38, exactly 39, or above 40. So every family except 38 (`AF_ALG`, the kernel's crypto API) and 40 (`AF_VSOCK`, sockets between a VM and its host) is allowed.
4. **`personality`, five rules**: only the exact values 0, 8, 131072, 131080 and 4294967295 are allowed. [Rules that look at arguments](#rules-that-look-at-arguments) decodes them.
5. **`arm_fadvise64_64` … (6 names)**: extras that exist only on arm CPUs.
6. **`clone` with `SCMP_CMP_MASKED_EQ`**: allowed only when `flags & 2114060288` equals 0. The comparison value, `valueTwo`, is 0 and is left out of the JSON.
7. **`clone3` with `SCMP_ACT_ERRNO` and `errnoRet: 38`**: the one refusal with its own errno, 38 (`ENOSYS`, "Function not implemented").
8. **`chroot`**: allowed, because the container has `CAP_SYS_CHROOT`.

The 361 names are one list for every CPU, so some of them don't exist on this one:

```console runnable
$ sudo jq -r '.linux.seccomp.syscalls[0].names[]' $B/$(docker inspect -f '{{.Id}}' sc-a)/config.json | grep -xE 'mkdir|mkdirat|open|openat|fork|reboot|mount|unshare'
fork
mkdir
mkdirat
open
openat
```

`mkdir`, `open` and `fork` are listed. `reboot`, `mount` and `unshare` are not, so they fall through to `defaultAction` and fail with EPERM. [Conditions](#conditions-kernel-version-and-cpu) shows that arm64 has no `mkdir`, `open` or `fork` at all.

### Where the 14 rules come from

The built-in profile is `default.json` from the moby/profiles repository. Moby's `go.mod` pins `github.com/moby/profiles/seccomp v0.2.3`:

```console runnable
$ curl -fsSLo /home/learner/lab/default.json https://raw.githubusercontent.com/moby/profiles/seccomp/v0.2.3/seccomp/default.json
$ jq '{defaultAction, defaultErrnoRet, archMap: (.archMap | length), rules: (.syscalls | length)}' /home/learner/lab/default.json
{
  "defaultAction": "SCMP_ACT_ERRNO",
  "defaultErrnoRet": 1,
  "archMap": 9,
  "rules": 33
}
$ jq -c '.archMap[1]' /home/learner/lab/default.json
{"architecture":"SCMP_ARCH_AARCH64","subArchitectures":["SCMP_ARCH_ARM"]}
```

The file has 33 rules and 9 architecture entries. Only one entry is used: the one for the daemon's own CPU, whose `architecture` and `subArchitectures` become the spec's `architectures` list.

Most of the 33 rules have conditions:

```console runnable
$ jq -c '.syscalls[] | select(.includes or .excludes) | {first: .names[0], names: (.names | length), includes, excludes}' /home/learner/lab/default.json
{"first":"process_vm_readv","names":3,"includes":{"minKernel":"4.8"},"excludes":null}
{"first":"sync_file_range2","names":2,"includes":{"arches":["ppc64le"]},"excludes":null}
{"first":"arm_fadvise64_64","names":6,"includes":{"arches":["arm","arm64"]},"excludes":null}
{"first":"arch_prctl","names":1,"includes":{"arches":["amd64","x32"]},"excludes":null}
{"first":"modify_ldt","names":1,"includes":{"arches":["amd64","x32","x86"]},"excludes":null}
{"first":"s390_pci_mmio_read","names":3,"includes":{"arches":["s390","s390x"]},"excludes":null}
{"first":"riscv_flush_icache","names":1,"includes":{"arches":["riscv64"]},"excludes":null}
{"first":"open_by_handle_at","names":1,"includes":{"caps":["CAP_DAC_READ_SEARCH"]},"excludes":null}
{"first":"bpf","names":26,"includes":{"caps":["CAP_SYS_ADMIN"]},"excludes":null}
{"first":"clone","names":1,"includes":null,"excludes":{"caps":["CAP_SYS_ADMIN"],"arches":["s390","s390x"]}}
{"first":"clone","names":1,"includes":{"arches":["s390","s390x"]},"excludes":{"caps":["CAP_SYS_ADMIN"]}}
{"first":"clone3","names":1,"includes":null,"excludes":{"caps":["CAP_SYS_ADMIN"]}}
{"first":"reboot","names":1,"includes":{"caps":["CAP_SYS_BOOT"]},"excludes":null}
{"first":"chroot","names":1,"includes":{"caps":["CAP_SYS_CHROOT"]},"excludes":null}
{"first":"delete_module","names":3,"includes":{"caps":["CAP_SYS_MODULE"]},"excludes":null}
{"first":"acct","names":1,"includes":{"caps":["CAP_SYS_PACCT"]},"excludes":null}
{"first":"kcmp","names":6,"includes":{"caps":["CAP_SYS_PTRACE"]},"excludes":null}
{"first":"iopl","names":2,"includes":{"caps":["CAP_SYS_RAWIO"]},"excludes":null}
{"first":"settimeofday","names":4,"includes":{"caps":["CAP_SYS_TIME"]},"excludes":null}
{"first":"vhangup","names":1,"includes":{"caps":["CAP_SYS_TTY_CONFIG"]},"excludes":null}
{"first":"get_mempolicy","names":4,"includes":{"caps":["CAP_SYS_NICE"]},"excludes":null}
{"first":"syslog","names":1,"includes":{"caps":["CAP_SYSLOG"]},"excludes":null}
{"first":"bpf","names":1,"includes":{"caps":["CAP_BPF"]},"excludes":null}
{"first":"perf_event_open","names":1,"includes":{"caps":["CAP_PERFMON"]},"excludes":null}
```

- **`includes`**: the rule is kept only if every listed condition holds.
- **`excludes`**: the rule is dropped if any listed condition holds.

The conditions are:

- **`arches`**: the daemon's CPU, in Go's naming (`arm64`, `amd64`, `s390x`, …).
- **`caps`**: capabilities in the container's bounding set.
- **`minKernel`**: the running kernel's `major.minor`.

This code decides (from the source, `seccomp_linux.go`, an excerpt):

```go
Loop:
	// Convert Syscall to OCI runtimes-spec specs.LinuxSyscall after filtering them.
	for _, call := range config.Syscalls {
		if call.Name != "" {
			if len(call.Names) != 0 {
				return nil, errors.New("both 'name' and 'names' are specified in the seccomp profile, use either 'name' or 'names'")
			}
			call.Names = []string{call.Name}
		}
		if call.Excludes != nil {
			if len(call.Excludes.Arches) > 0 {
				if slices.Contains(call.Excludes.Arches, arch) {
					continue Loop
				}
			}
			if len(call.Excludes.Caps) > 0 {
				for _, c := range call.Excludes.Caps {
					if slices.Contains(rs.Process.Capabilities.Bounding, c) {
						continue Loop
					}
				}
			}
			if call.Excludes.MinKernel != nil {
				if ok, err := kernelGreaterEqualThan(*call.Excludes.MinKernel); err != nil {
					return nil, err
				} else if ok {
					continue Loop
				}
			}
		}
		if call.Includes != nil {
			if len(call.Includes.Arches) > 0 {
				if !slices.Contains(call.Includes.Arches, arch) {
					continue Loop
				}
			}
			if len(call.Includes.Caps) > 0 {
				for _, c := range call.Includes.Caps {
					if !slices.Contains(rs.Process.Capabilities.Bounding, c) {
						continue Loop
					}
				}
			}
			if call.Includes.MinKernel != nil {
				if ok, err := kernelGreaterEqualThan(*call.Includes.MinKernel); err != nil {
					return nil, err
				} else if !ok {
					continue Loop
				}
			}
		}
		newConfig.Syscalls = append(newConfig.Syscalls, call.LinuxSyscall)
	}
```

For `sc-a`, on arm64 with kernel 6.12 and the default capabilities, that loop keeps these rules:

- the unconditional rules: the 361 names, 3 `socket` and 5 `personality`
- `ptrace` (4.8 ≤ 6.12)
- the arm extras (`arm64` is listed)
- the `clone` argument rule (no `CAP_SYS_ADMIN`, not s390)
- `clone3` → ENOSYS (no `CAP_SYS_ADMIN`)
- `chroot` (`CAP_SYS_CHROOT`)

That is 14 rules. The other 19 are dropped:

- the 5 rules for other CPUs (ppc64le, amd64 and x86, s390, riscv64)
- the s390 variant of the `clone` rule
- 13 capability rules, for capabilities a default container doesn't have: `CAP_SYS_ADMIN`, `CAP_SYS_BOOT`, `CAP_SYS_PTRACE`, `CAP_SYS_TIME` and the others

To check that the built-in profile is exactly this file, pass the file itself and compare the two specs:

```console runnable
$ docker run -d --name sc-b --security-opt seccomp=/home/learner/lab/default.json alpine:3.22 sleep 1d
abfb84600af7b7fb6657382c16a0bfdc380ac4ea4480889f07ded6e80f1e4920
$ cmp <(sudo jq -S .linux.seccomp $B/$(docker inspect -f '{{.Id}}' sc-a)/config.json) <(sudo jq -S .linux.seccomp $B/$(docker inspect -f '{{.Id}}' sc-b)/config.json) && echo identical
identical
```

### Capabilities change the profile

The `caps` conditions look at the container's capabilities, so `--cap-add` and `--cap-drop` change the filter:

```console runnable
$ docker run -d --name sc-c --cap-add SYS_ADMIN alpine:3.22 sleep 1d
edd4f817008b04e3c32a67bb32ae47d5eb7cc863797a7831a79bc37e14ff59ae
$ docker run -d --name sc-d --cap-drop ALL alpine:3.22 sleep 1d
fb260f3f6258f58dc3bd2f8741ab70307390ca43cc932413124eaae334ec994a
$ for c in sc-a sc-c sc-d; do echo "$c $(sudo jq -c '.linux.seccomp | [(.syscalls | length), ([.syscalls[].names[]] | length)]' $B/$(docker inspect -f '{{.Id}}' $c)/config.json)"; done
sc-a [14,381]
sc-c [13,405]
sc-d [13,380]
$ diff <(sudo jq -c '.linux.seccomp.syscalls[].names' $B/$(docker inspect -f '{{.Id}}' sc-a)/config.json) <(sudo jq -c '.linux.seccomp.syscalls[].names' $B/$(docker inspect -f '{{.Id}}' sc-c)/config.json)
--- /dev/fd/63
+++ /dev/fd/62
@@ -9,6 +9,5 @@
 ["personality"]
 ["personality"]
 ["arm_fadvise64_64","arm_sync_file_range","sync_file_range2","breakpoint","cacheflush","set_tls"]
-["clone"]
-["clone3"]
+["bpf","clone","clone3","fanotify_init","fsconfig","fsmount","fsopen","fspick","lookup_dcookie","lsm_get_self_attr","lsm_list_modules","lsm_set_self_attr","mount","mount_setattr","move_mount","open_tree","perf_event_open","quotactl","quotactl_fd","setdomainname","sethostname","setns","syslog","umount","umount2","unshare"]
 ["chroot"]
```

Each pair is [rules, names]. `SYS_ADMIN` takes 381 names to 405:

- The `clone` argument rule and the `clone3` ENOSYS rule are gone, because their `excludes` names `CAP_SYS_ADMIN`.
- One rule with 26 names takes their place: `clone` and `clone3` without conditions, plus `mount`, `umount2`, `unshare`, `setns`, `bpf`, `perf_event_open`, `sethostname`, `quotactl` and the new mount API.

`--cap-drop ALL` goes the other way:

```console runnable
$ diff <(sudo jq -c '.linux.seccomp.syscalls[].names' $B/$(docker inspect -f '{{.Id}}' sc-a)/config.json) <(sudo jq -c '.linux.seccomp.syscalls[].names' $B/$(docker inspect -f '{{.Id}}' sc-d)/config.json)
--- /dev/fd/63
+++ /dev/fd/62
@@ -11,4 +11,3 @@
 ["arm_fadvise64_64","arm_sync_file_range","sync_file_range2","breakpoint","cacheflush","set_tls"]
 ["clone"]
 ["clone3"]
-["chroot"]
```

Without `CAP_SYS_CHROOT`, even `chroot` leaves the profile. Dropping capabilities shrinks the allowlist, and adding them grows it.

```quiz
id: sp-rules-count
question: "`default.json` has 33 rules, but a default container's `config.json` has 14. Why?"
options:
  - text: The daemon drops every rule whose `includes` fails or whose `excludes` matches, checking the CPU, the container's capabilities and the kernel version
    correct: true
  - runc merges rules with the same action
  - The other 19 rules are loaded later, when a capability is used
  - The file on GitHub is newer than the one built into Docker
explain: "setupSeccomp skips rules with `continue Loop`. Passing the same file with `seccomp=` produced an identical spec, so nothing is missing."
```

```quiz
id: sp-sysadmin
question: What does `--cap-add SYS_ADMIN` do to the container's seccomp profile?
options:
  - text: "It adds 26 calls, including `mount`, `unshare`, `setns` and `bpf`, and removes the `clone` argument rule and the `clone3` ENOSYS rule"
    correct: true
  - Nothing. Capabilities and seccomp are independent
  - It turns seccomp off, like `--privileged`
  - It adds only the calls that `CAP_SYS_ADMIN` is checked for in the kernel
explain: "The diff of the two specs shows one 26-name rule replacing two rules: 381 names become 405."
```

## Who refused? Seccomp, capabilities, or the kernel

A refused call and a missing capability look the same: both return EPERM. To see who answered, the lab uses a small probe image:

```console runnable
$ cat /home/learner/lab/probe/Dockerfile
FROM alpine:3.22
RUN apk add --no-cache python3 musl-dev strace util-linux-misc
COPY --chmod=755 sc /usr/local/bin/sc
```

- `python3` runs the probe script.
- `musl-dev` provides `/usr/include/bits/syscall.h`, which maps each system call name to its number on this CPU.
- `strace` and `util-linux-misc` (for `setarch` and util-linux's `unshare`) are used later.

```console runnable
$ cat /home/learner/lab/probe/sc
#!/usr/bin/env python3
# sc NAME[,ARG...] ...: make each system call in a fresh child process
# and print what the kernel answered.
import ctypes, errno, os, re, signal, sys
header = open("/usr/include/bits/syscall.h").read()
numbers = {n: int(v) for n, v in re.findall(r"#define __NR_(\w+)\s+(\d+)", header)}
libc = ctypes.CDLL(None, use_errno=True)
for spec in sys.argv[1:]:
    name, *args = spec.split(",")
    sys.stdout.flush()
    if os.fork() == 0:
        ret = libc.syscall(ctypes.c_long(numbers[name]), *(ctypes.c_long(int(a, 0)) for a in args))
        err = ctypes.get_errno()
        if ret == -1:
            print(f"{spec:<26} -1 {errno.errorcode[err]} ({os.strerror(err)})")
        else:
            print(f"{spec:<26} {ret}")
        sys.stdout.flush()
        os._exit(0)
    _, status = os.wait()
    if os.WIFSIGNALED(status):
        print(f"{spec:<26} killed by {signal.Signals(os.WTERMSIG(status)).name}")
```

`sc` takes arguments like `reboot,0,0,0,0`. For each one it:

1. Looks up `__NR_reboot` in the header.
2. Forks a child process.
3. Makes the raw system call with those integer arguments. A 0 is a NULL pointer.
4. Prints the return value, or `-1` with the errno's name and message.

The parent reports a child that a signal killed. Each call runs in a fresh child, so the side effect of one call (a new user namespace, say) can't change the answer to the next.

```console runnable
$ docker build -q -t lab/probe /home/learner/lab/probe
sha256:4ecaac8364af8afc882a85857c45e446d52af275ba779781266006dc6d4dcff3
$ docker run --rm lab/probe sc unshare,0x10000000 mount,0,0,0,0,0 reboot,0,0,0,0 keyctl,0 add_key,0,0,0,0,0 bpf,-1,0,0 io_uring_setup,0,0 kcmp,1,1,0,0,0 settimeofday,0,0 acct,0 socket,38,5,0 clone3,0,0 chroot,0
unshare,0x10000000         -1 EPERM (Operation not permitted)
mount,0,0,0,0,0            -1 EPERM (Operation not permitted)
reboot,0,0,0,0             -1 EPERM (Operation not permitted)
keyctl,0                   -1 EPERM (Operation not permitted)
add_key,0,0,0,0,0          -1 EPERM (Operation not permitted)
bpf,-1,0,0                 -1 EPERM (Operation not permitted)
io_uring_setup,0,0         -1 EPERM (Operation not permitted)
kcmp,1,1,0,0,0             -1 EPERM (Operation not permitted)
settimeofday,0,0           -1 EPERM (Operation not permitted)
acct,0                     -1 EPERM (Operation not permitted)
socket,38,5,0              -1 EPERM (Operation not permitted)
clone3,0,0                 -1 ENOSYS (Function not implemented)
chroot,0                   -1 EFAULT (Bad address)
```

Almost everything says EPERM. Two answers stand out:

- **`clone3`** gets ENOSYS from its own rule.
- **`chroot`** is allowed. The kernel ran it and failed to read a path from address 0 (`EFAULT`).

To find out which EPERMs are the filter's, copy the profile and change only its default errno to one that none of these calls returns by itself. 42 is `ENOMSG`, "No message of desired type":

```console runnable
$ jq '.defaultErrnoRet = 42' /home/learner/lab/default.json > /home/learner/lab/marker.json
$ docker run --rm --security-opt seccomp=/home/learner/lab/marker.json lab/probe sc unshare,0x10000000 mount,0,0,0,0,0 reboot,0,0,0,0 keyctl,0 add_key,0,0,0,0,0 bpf,-1,0,0 io_uring_setup,0,0 kcmp,1,1,0,0,0 settimeofday,0,0 acct,0 socket,38,5,0 clone3,0,0 chroot,0
unshare,0x10000000         -1 ENOMSG (No message of desired type)
mount,0,0,0,0,0            -1 ENOMSG (No message of desired type)
reboot,0,0,0,0             -1 ENOMSG (No message of desired type)
keyctl,0                   -1 ENOMSG (No message of desired type)
add_key,0,0,0,0,0          -1 ENOMSG (No message of desired type)
bpf,-1,0,0                 -1 ENOMSG (No message of desired type)
io_uring_setup,0,0         -1 ENOMSG (No message of desired type)
kcmp,1,1,0,0,0             -1 ENOMSG (No message of desired type)
settimeofday,0,0           -1 ENOMSG (No message of desired type)
acct,0                     -1 ENOMSG (No message of desired type)
socket,38,5,0              -1 ENOMSG (No message of desired type)
clone3,0,0                 -1 ENOSYS (Function not implemented)
chroot,0                   -1 EFAULT (Bad address)
```

Every EPERM became ENOMSG, so the filter stopped all of those calls before the kernel saw them. `clone3` still says ENOSYS: its answer comes from its own rule's `errnoRet`, not from `defaultErrnoRet`. Without any filter, the kernel's own answers appear:

```console runnable
$ docker run --rm --security-opt seccomp=unconfined lab/probe sc unshare,0x10000000 mount,0,0,0,0,0 reboot,0,0,0,0 keyctl,0 add_key,0,0,0,0,0 bpf,-1,0,0 io_uring_setup,0,0 kcmp,1,1,0,0,0 settimeofday,0,0 acct,0 socket,38,5,0 clone3,0,0 chroot,0
unshare,0x10000000         0
mount,0,0,0,0,0            -1 EFAULT (Bad address)
reboot,0,0,0,0             -1 EPERM (Operation not permitted)
keyctl,0                   -1 ENOKEY (Required key not available)
add_key,0,0,0,0,0          -1 EFAULT (Bad address)
bpf,-1,0,0                 -1 EINVAL (Invalid argument)
io_uring_setup,0,0         -1 EFAULT (Bad address)
kcmp,1,1,0,0,0             0
settimeofday,0,0           -1 EPERM (Operation not permitted)
acct,0                     -1 EPERM (Operation not permitted)
socket,38,5,0              -1 EPERM (Operation not permitted)
clone3,0,0                 -1 EINVAL (Invalid argument)
chroot,0                   -1 EFAULT (Bad address)
```

| Call | Default | Marker | No filter | What that means |
|---|---|---|---|---|
| `unshare(CLONE_NEWUSER)` | EPERM | ENOMSG | 0 | Only seccomp stops it. A user namespace needs no capability |
| `mount`, `add_key`, `io_uring_setup` | EPERM | ENOMSG | EFAULT | Only seccomp. Without it, the kernel runs the call and trips on the NULL pointers |
| `keyctl` | EPERM | ENOMSG | ENOKEY | Only seccomp. The docs: the kernel keyring "is not namespaced" |
| `bpf` | EPERM | ENOMSG | EINVAL | Only seccomp. Without it, the kernel rejects command -1 |
| `kcmp` | EPERM | ENOMSG | 0 | Only seccomp. Comparing a process with itself succeeds |
| `reboot`, `settimeofday`, `acct` | EPERM | ENOMSG | EPERM | Both. With no filter, the missing `CAP_SYS_BOOT`, `CAP_SYS_TIME` and `CAP_SYS_PACCT` still refuse |
| `socket(AF_ALG)` | EPERM | ENOMSG | EPERM | The filter answers first. Without it, this VM's kernel refuses too |
| `clone3` | ENOSYS | ENOSYS | EINVAL | The profile's own `errnoRet: 38` rule. Without it, the kernel rejects the empty arguments |
| `chroot` | EFAULT | EFAULT | EFAULT | Allowed by the `CAP_SYS_CHROOT` rule |

The filter always runs first. A call it refuses never reaches the kernel's capability checks, so two layers can each block the same call, and the marker shows which one answered.

```quiz
id: sp-marker
question: "A call fails with EPERM. You rerun it with a copy of the default profile whose `defaultErrnoRet` is 42. It still fails with EPERM. What refused it?"
options:
  - text: Something after the filter, usually the kernel's capability check, because a default-action refusal would now say ENOMSG
    correct: true
  - The seccomp filter, since only seccomp returns EPERM
  - Nothing. EPERM can't come from a profile with defaultErrnoRet 42
  - AppArmor, which runs before seccomp
explain: "Only calls that fall through to the default action change to errno 42. reboot, settimeofday and acct kept EPERM under unconfined because the capabilities are missing."
```

## Capabilities open parts of the profile

`reboot` needs two things: the `CAP_SYS_BOOT` rule in the profile, and the capability itself. Here are all four combinations:

```console runnable
$ docker run --rm --security-opt seccomp=/home/learner/lab/marker.json lab/probe sc reboot,0,0,0,0
reboot,0,0,0,0             -1 ENOMSG (No message of desired type)
$ docker run --rm --cap-add SYS_BOOT --security-opt seccomp=/home/learner/lab/marker.json lab/probe sc reboot,0,0,0,0
reboot,0,0,0,0             -1 EINVAL (Invalid argument)
$ docker run --rm --security-opt seccomp=unconfined lab/probe sc reboot,0,0,0,0
reboot,0,0,0,0             -1 EPERM (Operation not permitted)
$ docker run --rm --cap-add SYS_BOOT --security-opt seccomp=unconfined lab/probe sc reboot,0,0,0,0
reboot,0,0,0,0             -1 EINVAL (Invalid argument)
```

- **Filter, no capability**: the filter answers (ENOMSG).
- **Filter with `SYS_BOOT`**: the rule is in, the capability passes, and the kernel rejects magic number 0 (EINVAL).
- **No filter, no capability**: the capability check answers (EPERM).
- **No filter, with the capability**: EINVAL again.

`reboot` checks two magic numbers before it does anything, so a call with zeros can never reboot.

The docs show user namespaces with `unconfined`:

```bash
docker run --rm -it --security-opt seccomp=unconfined debian:latest \
    unshare --map-root-user --user sh -c whoami
```

The same `unshare` from util-linux is in the probe image:

```console runnable
$ docker run --rm lab/probe unshare --map-root-user --user sh -c whoami
unshare: unshare failed: Operation not permitted
$ docker run --rm --security-opt seccomp=unconfined lab/probe unshare --map-root-user --user sh -c whoami
root
$ docker run --rm --cap-add SYS_ADMIN lab/probe unshare --map-root-user --user sh -c whoami
root
```

`--cap-add SYS_ADMIN` also works, and that is the trap. It doesn't just add `unshare`. It adds 26 calls to the profile, plus the broadest capability Linux has:

```console runnable
$ docker run --rm --cap-add SYS_ADMIN --security-opt seccomp=/home/learner/lab/marker.json lab/probe sc unshare,0x10000000 mount,0,0,0,0,0 setns,-1,0 bpf,-1,0,0 clone3,0,0 keyctl,0
unshare,0x10000000         0
mount,0,0,0,0,0            -1 EFAULT (Bad address)
setns,-1,0                 -1 EBADF (Bad file descriptor)
bpf,-1,0,0                 -1 EINVAL (Invalid argument)
clone3,0,0                 -1 EINVAL (Invalid argument)
keyctl,0                   -1 ENOMSG (No message of desired type)
```

`mount`, `setns`, `bpf` and `clone3` now reach the kernel. `keyctl` still gets ENOMSG, because no capability opens it. To allow one call, add that one call to a copy of the profile. The **Allow one missing call** task below does that.

## Rules that look at arguments

A rule's `args` compare the call's register arguments by `index` (0 to 5) with an operator:

- `SCMP_CMP_EQ`, `NE`, `LT`, `LE`, `GT` and `GE` compare `value` with the argument.
- `SCMP_CMP_MASKED_EQ` checks `arg & value == valueTwo`.

Conditions in one rule must all hold. Separate rules for the same call act as alternatives.

### personality

`personality` changes how the kernel treats a process. The profile allows five values:

| Value | Meaning |
|---|---|
| 0 | `PER_LINUX`, the normal one |
| 8 | `PER_LINUX32`, a 32-bit personality |
| 131072 (`0x20000`) | `UNAME26`, which reports the kernel version as 2.6.x |
| 131080 (`0x20008`) | `PER_LINUX32` with `UNAME26` |
| 4294967295 (`0xffffffff`) | Change nothing and return the current value |

`setarch -R` asks for `ADDR_NO_RANDOMIZE` (`0x40000`), which turns off address randomization. Debuggers and some build tools use it:

```console runnable
$ docker run --rm lab/probe setarch $(uname -m) -R true
setarch: failed to set personality to aarch64: Operation not permitted
$ docker run --rm --security-opt seccomp=/home/learner/lab/marker.json lab/probe setarch $(uname -m) -R true
setarch: failed to set personality to aarch64: No message of desired type
```

The marker shows that the filter refused it. An allowed value goes through:

```console runnable
$ docker run --rm lab/probe uname -r
6.12.76-linuxkit
$ docker run --rm lab/probe setarch --uname-2.6 uname -r
2.6.72-linuxkit
```

With `UNAME26`, kernel 6.12 reports itself as 2.6.72, for old programs that can't parse a newer version. `PER_LINUX32` also passes the filter, but this kernel refuses it itself:

```console runnable
$ docker run --rm --security-opt seccomp=/home/learner/lab/marker.json lab/probe setarch linux32 true
setarch: failed to set personality to linux32: Invalid argument
$ zcat /proc/config.gz | grep -E 'CONFIG_COMPAT[= ]'
# CONFIG_COMPAT is not set
```

EINVAL, not ENOMSG, so the kernel said no. This kernel was built without 32-bit support.

### socket

The three `socket` rules leave out two address families:

```console runnable
$ docker run --rm --security-opt seccomp=/home/learner/lab/marker.json lab/probe sc socket,1,1,0 socket,2,1,0 socket,38,5,0 socket,39,2,0 socket,40,1,0 socket,41,2,0
socket,1,1,0               3
socket,2,1,0               3
socket,38,5,0              -1 ENOMSG (No message of desired type)
socket,39,2,0              -1 EAFNOSUPPORT (Address family not supported by protocol)
socket,40,1,0              -1 ENOMSG (No message of desired type)
socket,41,2,0              -1 EAFNOSUPPORT (Address family not supported by protocol)
```

- `AF_UNIX` (1) and `AF_INET` (2) return file descriptor 3.
- 38 (`AF_ALG`) and 40 (`AF_VSOCK`) get the filter's ENOMSG.
- 39 and 41 pass the filter, and this kernel has no such families (`EAFNOSUPPORT`).

The docs give the reason:

> Blocked for `AF_ALG` to prevent in-container privilege escalation via the kernel cryptographic API ([CVE-2026-31431](https://nvd.nist.gov/vuln/detail/CVE-2026-31431)). Also blocked for `AF_VSOCK`. Seccomp argument filtering doesn't cover `socketcall(2)`. (from the docs)

The same table cell goes on:

> The default AppArmor profile and SELinux policy module deny both address families through `socket(2)` and `socketcall(2)`. (from the docs)

`socketcall` is an old multiplexer that 32-bit x86 programs use for every socket operation. Its family argument sits in memory, where a filter can't read it. arm64 doesn't have it:

```console runnable
$ docker run --rm lab/probe grep -c __NR_socketcall /usr/include/bits/syscall.h
0
```

### clone and clone3

The `clone` rule's mask, in hexadecimal:

```console runnable
$ printf '%#x\n' 2114060288
0x7e020000
```

`0x7e020000` is the seven namespace flags added together:

- `CLONE_NEWNS` `0x20000`
- `CLONE_NEWCGROUP` `0x2000000`
- `CLONE_NEWUTS` `0x4000000`
- `CLONE_NEWIPC` `0x8000000`
- `CLONE_NEWUSER` `0x10000000`
- `CLONE_NEWPID` `0x20000000`
- `CLONE_NEWNET` `0x40000000`

`flags & mask == 0` allows every `clone` that creates no namespace: all forks and threads. Anything with a namespace flag, even `CLONE_NEWUSER`, which needs no capability, is refused:

```console runnable
$ docker run --rm --security-opt seccomp=/home/learner/lab/marker.json lab/probe sc clone,0x10000011,0,0,0,0 clone,0x40000011,0,0,0,0 clone3,0,0
clone,0x10000011,0,0,0,0   -1 ENOMSG (No message of desired type)
clone,0x40000011,0,0,0,0   -1 ENOMSG (No message of desired type)
clone3,0,0                 -1 ENOSYS (Function not implemented)
```

(`0x11` is `SIGCHLD`, the signal a fork sends its parent.) `clone3` takes its flags inside a structure in memory, and a seccomp filter can only compare the six register arguments. The profile can't say "clone3 without namespaces", so it refuses all of `clone3` with ENOSYS. A C library such as glibc treats ENOSYS as "this kernel is too old", falls back to `clone`, and the argument rule checks the flags there.

## Conditions: kernel version and CPU

The `ptrace` rule is kept only on kernel 4.8 and newer:

> Tracing/profiling syscall. Blocked in Linux kernel versions before 4.8 to avoid seccomp bypass. (from the docs)

On 6.12, `strace` works in a default container. It is the quickest way to see which call a program was refused and what it got back:

```console runnable
$ docker run --rm lab/probe strace -f -e trace=unshare unshare --user true
unshare(CLONE_NEWUSER)                  = -1 EPERM (Operation not permitted)
unshare: unshare failed: Operation not permitted
+++ exited with 1 +++
```

The reference's example for tracing a process in another container adds a capability and turns seccomp off:

```bash
docker run --rm -it --pid=container:my-nginx \
  --cap-add SYS_PTRACE \
  --security-opt seccomp=unconfined \
  alpine
```

On this kernel, neither is needed to attach to a container with default capabilities:

```console runnable
$ docker run -d --name sc-target busybox:1.37 sleep 1d
19560cb4a9de79e065878f510b32d98ec0ea74aa653197c4125a777b22f1ce8f
$ docker run --rm --pid container:sc-target lab/probe timeout 2 strace -p 1
strace: Process 1 attached
restart_syscall(<... resuming interrupted clock_nanosleep ...>strace: Process 1 detached
 <detached ...>
```

`timeout 2` stops strace after two seconds, and strace detaches cleanly. The capability matters when the target has capabilities the tracer lacks:

```console runnable
$ docker run -d --name sc-netadm --cap-add NET_ADMIN busybox:1.37 sleep 1d
34860a8f2799aa5fce81721a45c9debf5844178688a045ef497ae69455bf6db0
$ docker run --rm --pid container:sc-netadm lab/probe timeout 2 strace -p 1
strace: attach: ptrace(PTRACE_SEIZE, 1): Operation not permitted
$ docker run --rm --pid container:sc-netadm --cap-add SYS_PTRACE lab/probe timeout 2 strace -p 1
strace: Process 1 attached
restart_syscall(<... resuming interrupted clock_nanosleep ...>strace: Process 1 detached
 <detached ...>
```

The kernel lets a process attach to another only when the target's permitted capabilities are a subset of its own, or when it has `CAP_SYS_PTRACE`. `sc-netadm` has `CAP_NET_ADMIN` and the tracer doesn't, so only the second run could attach. Some hosts add another check on top: the Yama security module, whose `ptrace_scope` setting can limit attaching to a process's own descendants. This VM doesn't load Yama:

```console runnable
$ cat /sys/kernel/security/lsm; echo
capability,bpf,landlock
```

With `CAP_SYS_PTRACE`, the profile also gains `kcmp`, `pidfd_getfd`, `process_madvise` and the rest of its rule. `seccomp=unconfined` was only needed on kernels older than 4.8.

The CPU matters as much as the kernel. arm64 never had the old calls that x86 carries:

```console runnable
$ docker run --rm lab/probe grep -E '__NR_(mkdir|mkdirat|open|openat|fork|clone) ' /usr/include/bits/syscall.h
#define __NR_mkdirat 34
#define __NR_openat 56
#define __NR_clone 220
```

- There is no `mkdir`, `open` or `fork`, only `mkdirat`, `openat` and `clone`.
- When the filter is built, names that don't exist on the CPU are skipped without a word. [Writing your own profile](#writing-your-own-profile) shows the same for a misspelled name.
- A rule that blocks directory creation must name both `mkdir` and `mkdirat`. An amd64 program might use either, and an arm64 program has only `mkdirat`.

## Writing your own profile

A profile of your own replaces the default one. It doesn't add to it. The smallest useful one allows everything except creating directories:

```console runnable
$ cat /home/learner/lab/m10/no-mkdir.json
{
  "defaultAction": "SCMP_ACT_ALLOW",
  "syscalls": [
    { "names": ["mkdir", "mkdirat"], "action": "SCMP_ACT_ERRNO" }
  ]
}
$ docker run --rm --security-opt seccomp=/home/learner/lab/m10/no-mkdir.json alpine:3.22 sh -c 'mkdir /tmp/x; echo rc=$?; touch /tmp/f && echo touch-ok'
mkdir: can't create directory '/tmp/x': Operation not permitted
rc=1
touch-ok
```

The daemon never sees the file. The CLI reads it, compacts the JSON and sends the text as the option's value:

```console runnable
$ docker run -d --name sc-nomkdir --security-opt seccomp=/home/learner/lab/m10/no-mkdir.json alpine:3.22 sleep 1d
cd34fe61401650e40b59e60a344bef634a751d49582a9a4db9fa5239513b1b9b
$ docker inspect -f '{{range .HostConfig.SecurityOpt}}{{println .}}{{end}}' sc-nomkdir
seccomp={"defaultAction":"SCMP_ACT_ALLOW","syscalls":[{"names":["mkdir","mkdirat"],"action":"SCMP_ACT_ERRNO"}]}
```

This is the CLI code (from the source, `opts.go`):

```go
// takes a local seccomp daemon, reads the file contents for sending to the daemon
func parseSecurityOpts(securityOpts []string) ([]string, error) {
	for key, opt := range securityOpts {
		k, v, ok := strings.Cut(opt, "=")
		if !ok && k != "no-new-privileges" {
			k, v, ok = strings.Cut(opt, ":")
		}
		if (!ok || v == "") && k != "no-new-privileges" {
			// "no-new-privileges" is the only option that does not require a value.
			return securityOpts, fmt.Errorf("invalid --security-opt: %q", opt)
		}
		if k == "seccomp" {
			switch v {
			case seccompProfileDefault, seccompProfileUnconfined:
				// known special names for built-in profiles, nothing to do.
			default:
				// value may be a filename, in which case we send the profile's
				// content if it's valid JSON.
				f, err := os.ReadFile(v)
				if err != nil {
					return securityOpts, fmt.Errorf("opening seccomp profile (%s) failed: %w", v, err)
				}
				var b bytes.Buffer
				if err := json.Compact(&b, f); err != nil {
					return securityOpts, fmt.Errorf("compacting json for seccomp profile (%s) failed: %w", v, err)
				}
				securityOpts[key] = "seccomp=" + b.String()
			}
		}
	}

	return securityOpts, nil
}
```

- `builtin` and `unconfined` are sent as they are.
- Any other value is read as a file path and replaced with `seccomp=` followed by the file's compacted JSON.
- An option without `=` is tried again with `:`, the old separator.
- Only `no-new-privileges` may go without a value.

So a relative path is resolved where you type the command:

> The Docker CLI resolves a relative profile path from the working directory where you invoke `docker`. The CLI reads the profile and sends its contents to the daemon, so the profile must be available on the client host when the client and daemon run on separate hosts. (from the docs)

```console runnable
$ cd /home/learner/lab/m10 && docker run --rm --security-opt seccomp=no-mkdir.json alpine:3.22 mkdir /tmp/x
mkdir: can't create directory '/tmp/x': Operation not permitted
$ cd / && docker run --rm --security-opt seccomp=no-mkdir.json alpine:3.22 mkdir /tmp/x
docker: opening seccomp profile (no-mkdir.json) failed: open no-mkdir.json: no such file or directory

Run 'docker run --help' for more information
```

Compose also reads the file itself. A relative path counts from the project directory, not from where you run the command. The lab put a copy of the profile next to the Compose file:

```bash runnable
cp /home/learner/lab/m10/no-mkdir.json /home/learner/lab/cp/profiles/
```

The project is run from `/`:

```console runnable
$ cat /home/learner/lab/cp/compose.yaml
services:
  app:
    image: alpine:3.22
    command: mkdir /tmp/x
    security_opt:
      - seccomp=./profiles/no-mkdir.json
$ cd / && docker compose -f /home/learner/lab/cp/compose.yaml up
 Network cp_default Creating
 Network cp_default Creating
 Network cp_default Created
 Network cp_default Created
 Container cp-app-1 Creating
 Container cp-app-1 Created
Attaching to app-1
 Container cp-app-1 Starting
app-1  | mkdir: can't create directory '/tmp/x': Operation not permitted
 Container cp-app-1 Started

app-1 exited with code 1
$ docker inspect -f '{{json .HostConfig.SecurityOpt}}' cp-app-1
["seccomp={\"defaultAction\":\"SCMP_ACT_ALLOW\",\"syscalls\":[{\"names\":[\"mkdir\",\"mkdirat\"],\"action\":\"SCMP_ACT_ERRNO\"}]}"]
$ docker compose -f /home/learner/lab/cp/compose.yaml down
 Container cp-app-1 Stopping
 Container cp-app-1 Stopped
 Container cp-app-1 Removing
 Container cp-app-1 Removed
 Network cp_default Removing
 Network cp_default Removed
```

### Every field

A Docker profile is the OCI spec's seccomp object plus Docker's own extras (`archMap`, `name`, `comment`, `includes`, `excludes`):

```json
{
  "defaultAction": "SCMP_ACT_ERRNO",
  "defaultErrnoRet": 1,
  "architectures": ["SCMP_ARCH_AARCH64", "SCMP_ARCH_ARM"],
  "archMap": [{ "architecture": "SCMP_ARCH_AARCH64", "subArchitectures": ["SCMP_ARCH_ARM"] }],
  "flags": ["SECCOMP_FILTER_FLAG_LOG"],
  "listenerPath": "/run/seccomp-agent.sock",
  "syscalls": [
    {
      "names": ["personality"],
      "action": "SCMP_ACT_ALLOW",
      "errnoRet": 1,
      "args": [{ "index": 0, "value": 8, "valueTwo": 0, "op": "SCMP_CMP_EQ" }],
      "comment": "free text",
      "includes": { "caps": ["CAP_SYS_ADMIN"], "arches": ["arm64"], "minKernel": "4.8" },
      "excludes": { "caps": ["CAP_SYS_ADMIN"], "arches": ["s390x"] }
    }
  ]
}
```

That block shows every key at once, not a working profile. `architectures` and `archMap` can't both be present, and neither can `name` and `names`. The captures below show what each key does.

`errnoRet` picks the error a rule returns. A profile can make a refusal look like anything:

```console runnable
$ cat /home/learner/lab/m10/enospc.json
{"defaultAction":"SCMP_ACT_ALLOW","syscalls":[{"names":["mkdirat"],"action":"SCMP_ACT_ERRNO","errnoRet":28}]}
$ docker run --rm --security-opt seccomp=/home/learner/lab/m10/enospc.json alpine:3.22 mkdir /tmp/x
mkdir: can't create directory '/tmp/x': No space left on device
```

The disk isn't full. When an error makes no sense, check the profile.

A misspelled name is skipped, like a name that doesn't exist on the CPU:

```console runnable
$ cat /home/learner/lab/m10/typo.json
{"defaultAction":"SCMP_ACT_ALLOW","syscalls":[{"names":["mkdirat","no_such_call"],"action":"SCMP_ACT_ERRNO"}]}
$ docker run --rm --security-opt seccomp=/home/learner/lab/m10/typo.json alpine:3.22 mkdir /tmp/x
mkdir: can't create directory '/tmp/x': Operation not permitted
```

`mkdirat` is still refused and `no_such_call` raised no error. If the only name in a rule is misspelled, the rule does nothing, silently.

`includes` and `excludes` work in your profiles just as in the default one:

```console runnable
$ cat /home/learner/lab/m10/kernel7.json
{"defaultAction":"SCMP_ACT_ALLOW","syscalls":[{"names":["mkdirat"],"action":"SCMP_ACT_ERRNO","includes":{"minKernel":"7.0"}}]}
$ docker run --rm --security-opt seccomp=/home/learner/lab/m10/kernel7.json alpine:3.22 sh -c 'mkdir /tmp/x && echo created'
created
$ cat /home/learner/lab/m10/kernel6.json
{"defaultAction":"SCMP_ACT_ALLOW","syscalls":[{"names":["mkdirat"],"action":"SCMP_ACT_ERRNO","includes":{"minKernel":"6"}}]}
$ docker run --rm --security-opt seccomp=/home/learner/lab/m10/kernel6.json alpine:3.22 true
docker: Error response from daemon: Decoding seccomp profile failed: invalid kernel version: "6", expected "<kernel>.<major>"

Run 'docker run --help' for more information
$ cat /home/learner/lab/m10/unless-admin.json
{"defaultAction":"SCMP_ACT_ALLOW","syscalls":[{"names":["mkdirat"],"action":"SCMP_ACT_ERRNO","excludes":{"caps":["CAP_SYS_ADMIN"]}}]}
$ docker run --rm --security-opt seccomp=/home/learner/lab/m10/unless-admin.json alpine:3.22 mkdir /tmp/x
mkdir: can't create directory '/tmp/x': Operation not permitted
$ docker run --rm --cap-add SYS_ADMIN --security-opt seccomp=/home/learner/lab/m10/unless-admin.json alpine:3.22 sh -c 'mkdir /tmp/x && echo created'
created
```

- **`minKernel: "7.0"`**: this kernel is 6.12, so the rule was dropped and `mkdir` worked.
- **`minKernel: "6"`**: refused. The format is `<kernel>.<major>`.
- **`excludes` with `CAP_SYS_ADMIN`**: the rule applies to every container except those with that capability.

### An empty profile is no profile

```console runnable
$ echo '{}' > /home/learner/lab/m10/empty.json
$ docker run --rm --security-opt seccomp=/home/learner/lab/m10/empty.json alpine:3.22 grep -E '^Seccomp' /proc/1/status
Seccomp:	0
Seccomp_filters:	0
```

`Seccomp: 0`: no filter at all, the same as `unconfined`. The source is explicit (from the source, `seccomp_linux.go`):

```go
	// No default action specified, no syscalls listed, assume seccomp disabled
	if config.DefaultAction == "" && len(config.Syscalls) == 0 {
		return nil, nil
	}
```

### Every error

The CLI checks that the file exists and is JSON. Its errors start with `docker:`. `zero.json` is an empty file:

```bash runnable
printf '' > /home/learner/lab/m10/zero.json
```

```console runnable
$ docker run --rm --security-opt seccomp=/home/learner/lab/m10/zero.json alpine:3.22 true
docker: compacting json for seccomp profile (/home/learner/lab/m10/zero.json) failed: unexpected end of JSON input

Run 'docker run --help' for more information
$ cat /home/learner/lab/m10/broken.json
{
  "defaultAction": "SCMP_ACT_ALLOW",
}
$ docker run --rm --security-opt seccomp=/home/learner/lab/m10/broken.json alpine:3.22 true
docker: compacting json for seccomp profile (/home/learner/lab/m10/broken.json) failed: invalid character '}' looking for beginning of object key string

Run 'docker run --help' for more information
$ docker run --rm --security-opt seccomp=/home/learner/lab/m10/nope.json alpine:3.22 true
docker: opening seccomp profile (/home/learner/lab/m10/nope.json) failed: open /home/learner/lab/m10/nope.json: no such file or directory

Run 'docker run --help' for more information
$ docker run --rm --security-opt seccomp= alpine:3.22 true
docker: invalid --security-opt: "seccomp="

Run 'docker run --help' for more information
```

The daemon checks the structure. Its errors start with `Error response from daemon`:

```console runnable
$ cat /home/learner/lab/m10/both.json
{"defaultAction":"SCMP_ACT_ALLOW","architectures":["SCMP_ARCH_AARCH64"],"archMap":[{"architecture":"SCMP_ARCH_AARCH64","subArchitectures":null}],"syscalls":[]}
$ docker run --rm --security-opt seccomp=/home/learner/lab/m10/both.json alpine:3.22 true
docker: Error response from daemon: both 'architectures' and 'archMap' are specified in the seccomp profile, use either 'architectures' or 'archMap'

Run 'docker run --help' for more information
$ cat /home/learner/lab/m10/name-names.json
{"defaultAction":"SCMP_ACT_ALLOW","syscalls":[{"name":"mkdirat","names":["mkdirat"],"action":"SCMP_ACT_ERRNO"}]}
$ docker run --rm --security-opt seccomp=/home/learner/lab/m10/name-names.json alpine:3.22 true
docker: Error response from daemon: both 'name' and 'names' are specified in the seccomp profile, use either 'name' or 'names'

Run 'docker run --help' for more information
```

runc checks the actions. Its errors are shown in [Every action](#every-action). All of these errors exit with 125, except one that exits with 127, shown there too.

### With --privileged

`--privileged` with a profile of your own applies the profile:

```console runnable
$ docker run --rm --privileged --security-opt seccomp=/home/learner/lab/m10/no-mkdir.json alpine:3.22 sh -c 'grep -E ^Seccomp: /proc/1/status; mkdir /tmp/x'
Seccomp:	2
mkdir: can't create directory '/tmp/x': Operation not permitted
$ docker run --rm --privileged --security-opt seccomp=builtin alpine:3.22 true
docker: Error response from daemon: Decoding seccomp profile failed: invalid character 'b' looking for beginning of value

Run 'docker run --help' for more information
$ docker run --rm --security-opt seccomp=builtin alpine:3.22 grep -E '^Seccomp:' /proc/1/status
Seccomp:	2
```

`seccomp=builtin` fails with `--privileged`. The privileged branch of `WithSeccomp`, shown earlier, hands whatever it was given to `LoadProfile`, which tries to parse the word `builtin` as JSON. Without `--privileged`, `builtin` picks the default profile. That is how a container gets Docker's profile back on a daemon whose `seccomp-profile` is something else.

### The old `:` separator

```console runnable
$ docker run --rm --security-opt seccomp:unconfined alpine:3.22 grep -E '^Seccomp:' /proc/1/status
Seccomp:	0
$ grep 'separator are deprecated' /var/log/dockerd.log | tail -1
time="2026-09-30T16:27:04.534620220Z" level=warning msg="Security options with `:` as a separator are deprecated and will be completely unsupported in 17.04, use `=` instead."
```

It still works, and the daemon logs a warning each time. The warning promises removal in 17.04, a release that came out in 2017. Use `=`.

```quiz
id: sp-empty
question: "A container runs with `--security-opt seccomp=empty.json`, and the file contains `{}`. What filter does it get?"
options:
  - text: None. With no defaultAction and no syscalls, the daemon treats the profile as seccomp disabled
    correct: true
  - A filter that blocks everything
  - Docker's default profile, since nothing was overridden
  - The container is refused with a decoding error
explain: "`/proc/1/status` showed `Seccomp: 0`. setupSeccomp returns nil for that case."
```

```quiz
id: sp-relative
question: "`docker run --security-opt seccomp=p.json …` works in one terminal and fails with `opening seccomp profile (p.json) failed` in another. Why?"
options:
  - text: The CLI reads the file relative to its own working directory, and the second terminal is in another folder
    correct: true
  - The daemon looks for p.json in /etc/docker/seccomp
  - The second terminal talks to a daemon whose seccomp-profile is set
  - p.json is cached after the first run
explain: "The CLI opens the file and sends its content, so only the client's working directory matters. Compose uses the project directory instead."
```

## Every action

Each profile below allows everything and gives `mkdirat` one action. On an arm64 CPU, `mkdirat` is the only call that creates a directory. `exec 2>&1` puts the shell's own messages in the same stream as the output, so they appear in order. Reading the kernel log takes root on the node (`kernel.dmesg_restrict` is `1`), so `dmesg` runs with `sudo`.

### KILL and KILL_PROCESS

```console runnable
$ cat /home/learner/lab/m10/act-kill.json; echo
{"defaultAction":"SCMP_ACT_ALLOW","syscalls":[{"names":["mkdirat"],"action":"SCMP_ACT_KILL"}]}
$ docker run --rm --security-opt seccomp=/home/learner/lab/m10/act-kill.json alpine:3.22 sh -c 'exec 2>&1; mkdir /tmp/x; echo rc=$?'
Bad system call
rc=159
$ sudo dmesg | grep type=1326 | tail -1
[14099.183450] audit: type=1326 audit(1790785624.989:250): auid=4294967295 uid=0 gid=0 ses=4294967295 pid=18095 comm="mkdir" exe="/bin/busybox" sig=31 arch=c00000b7 syscall=34 compat=0 ip=0xffffbc89fa24 code=0x0
```

- `mkdir` died from `SIGSYS`, signal 31. The shell prints that as "Bad system call", and the exit code is 128 + 31 = 159.
- Kill actions are recorded in the kernel log with no extra setting. `type=1326` marks a seccomp audit record, and its fields are:
  - **`comm`, `exe`, `pid`**: the process: `mkdir`, run by busybox.
  - **`sig=31`**: the signal it received.
  - **`arch=c00000b7`**: the arm64 system call convention.
  - **`syscall=34`**: `mkdirat` on arm64.
  - **`code=0x0`**: the filter's answer, where `0x0` means kill the thread.

```console runnable
$ docker run --rm --security-opt seccomp=/home/learner/lab/m10/act-kill-process.json alpine:3.22 sh -c 'exec 2>&1; mkdir /tmp/x; echo rc=$?'
Bad system call
rc=159
$ sudo dmesg | grep type=1326 | tail -1
[14099.388526] audit: type=1326 audit(1790785625.194:251): auid=4294967295 uid=0 gid=0 ses=4294967295 pid=18177 comm="mkdir" exe="/bin/busybox" sig=31 arch=c00000b7 syscall=34 compat=0 ip=0xffffa8bb1a24 code=0x80000000
```

Same result, with `code=0x80000000`, the kill-process answer. `mkdir` has a single thread, so killing the thread and killing the process are the same thing. A threaded program shows the difference:

```console runnable
$ cat /home/learner/lab/m10/thr.py
import ctypes, os, threading
libc = ctypes.CDLL(None)
def worker():
    print("worker: calling mkdirat", flush=True)
    libc.mkdirat(-100, b"/tmp/x", 0o755)
    print("worker: returned", flush=True)
t = threading.Thread(target=worker, daemon=True)
t.start()
t.join(2)
print("main: still here, worker alive:", t.is_alive(), flush=True)
os._exit(0)
$ docker run --rm -v /home/learner/lab/m10/thr.py:/thr.py:ro --security-opt seccomp=/home/learner/lab/m10/act-kill-thread.json lab/probe python3 /thr.py; echo exit=$?
worker: calling mkdirat
main: still here, worker alive: True
exit=0
$ docker run --rm -v /home/learner/lab/m10/thr.py:/thr.py:ro --security-opt seccomp=/home/learner/lab/m10/act-kill-process.json lab/probe python3 /thr.py; echo exit=$?
worker: calling mkdirat
exit=159
```

- **`SCMP_ACT_KILL_THREAD`** (and plain `SCMP_ACT_KILL`, which means the same): only the worker thread vanished. "worker: returned" never printed, and the main thread carried on believing the worker was still alive. A half-dead process like that is usually worse than a dead one.
- **`SCMP_ACT_KILL_PROCESS`**: the whole process ended, with exit code 159.

### TRAP

```console runnable
$ docker run --rm --security-opt seccomp=/home/learner/lab/m10/act-trap.json alpine:3.22 sh -c 'exec 2>&1; mkdir /tmp/x; echo rc=$?'
Bad system call
rc=159
```

`TRAP` sends `SIGSYS` without killing anything. A program that doesn't handle the signal dies from it, just as with KILL. A program that handles it keeps running:

```console runnable
$ cat /home/learner/lab/m10/trap.py
import ctypes, signal
libc = ctypes.CDLL(None, use_errno=True)
signal.signal(signal.SIGSYS, lambda sig, frame: print("handler: got", signal.Signals(sig).name, flush=True))
ret = libc.mkdirat(-100, b"/tmp/x", 0o755)
print("mkdirat returned", ret, "errno", ctypes.get_errno(), flush=True)
$ docker run --rm -v /home/learner/lab/m10/trap.py:/trap.py:ro --security-opt seccomp=/home/learner/lab/m10/act-trap.json lab/probe python3 /trap.py
handler: got SIGSYS
mkdirat returned -1 errno 100
```

The handler ran, and then the program went on. The call itself didn't run: `mkdirat` would have returned 0 or a real error. What the program got back is whatever the return register held. On arm64 that register, `x0`, also carries the first argument, here -100 (`AT_FDCWD`), and libc read -100 as `-1` with errno 100. Programs that use TRAP, such as emulators and sandboxes, set the result themselves inside the handler.

### TRACE

```console runnable
$ docker run --rm --security-opt seccomp=/home/learner/lab/m10/act-trace.json alpine:3.22 mkdir /tmp/x
mkdir: can't create directory '/tmp/x': Function not implemented
```

`TRACE` hands the call to a ptrace-based tracer that asked for seccomp events. With no tracer, the call fails with ENOSYS.

### LOG

```console runnable
$ docker run --rm --security-opt seccomp=/home/learner/lab/m10/act-log.json alpine:3.22 sh -c 'mkdir /tmp/x && ls -d /tmp/x'
/tmp/x
$ sudo dmesg | grep type=1326 | tail -1
[14102.437619] audit: type=1326 audit(1790785628.244:254): auid=4294967295 uid=0 gid=0 ses=4294967295 pid=18710 comm="mkdir" exe="/bin/busybox" sig=0 arch=c00000b7 syscall=34 compat=0 ip=0xffff80ed3a24 code=0x7ffc0000
```

The call ran, and a record was written with `code=0x7ffc0000` (log). An ERRNO refusal writes nothing. After this run, the last record is still the one above:

```console runnable
$ docker run --rm --security-opt seccomp=/home/learner/lab/m10/no-mkdir.json alpine:3.22 mkdir /tmp/x
mkdir: can't create directory '/tmp/x': Operation not permitted
$ sudo dmesg | grep type=1326 | tail -1
[14102.437619] audit: type=1326 audit(1790785628.244:254): auid=4294967295 uid=0 gid=0 ses=4294967295 pid=18710 comm="mkdir" exe="/bin/busybox" sig=0 arch=c00000b7 syscall=34 compat=0 ip=0xffff80ed3a24 code=0x7ffc0000
```

The filter flag `SECCOMP_FILTER_FLAG_LOG` records ERRNO, TRAP and TRACE answers too:

```console runnable
$ cat /home/learner/lab/m10/errno-logged.json; echo
{"defaultAction":"SCMP_ACT_ALLOW","flags":["SECCOMP_FILTER_FLAG_LOG"],"syscalls":[{"names":["mkdirat"],"action":"SCMP_ACT_ERRNO"}]}
$ docker run --rm --security-opt seccomp=/home/learner/lab/m10/errno-logged.json alpine:3.22 mkdir /tmp/x
mkdir: can't create directory '/tmp/x': Operation not permitted
$ sudo dmesg | grep type=1326 | tail -1
[14102.784819] audit: type=1326 audit(1790785628.591:255): auid=4294967295 uid=0 gid=0 ses=4294967295 pid=18899 comm="mkdir" exe="/bin/busybox" sig=0 arch=c00000b7 syscall=34 compat=0 ip=0xffff88e3fa24 code=0x50000
```

`code=0x50000` is the errno answer. This is a way to find refusals in a program you can't run under strace: turn the flag on in a copy of its profile and read the kernel log.

### LOG everything, and why it misses calls

A profile whose default is `SCMP_ACT_LOG` allows every call and records each one. In theory, that lists everything a program needs:

```console runnable
$ cat /home/learner/lab/m10/log-all.json; echo
{"defaultAction":"SCMP_ACT_LOG","syscalls":[]}
```

```console runnable
$ docker run --rm --security-opt seccomp=/home/learner/lab/m10/log-all.json alpine:3.22 hostname
8f3cbd82eb33
$ sudo dmesg | grep type=1326 | grep 'runc:\[2:INIT\]' | tail -1
[14152.252882] audit: type=1326 audit(1790785678.060:461): auid=4294967295 uid=0 gid=0 ses=4294967295 pid=21594 comm="runc:[2:INIT]" exe="/runc" sig=0 arch=c00000b7 syscall=25 compat=0 ip=0xffffb3980140 code=0x7ffc0000
$ sudo dmesg | grep type=1326 | grep 'comm="hostname"' | grep -o 'syscall=[0-9]*' | sort | uniq -c
```

- The records that did print belong to `runc:[2:INIT]`, runc's own process inside the container. runc installs the filter shortly before it starts your command, so its own last calls pass through the filter too. The last one printed is `fcntl`, number 25 on arm64.
- Not one record of `hostname` itself made it.

```console runnable
$ docker run --rm --security-opt seccomp=/home/learner/lab/m10/act-log.json alpine:3.22 mkdir /tmp/y
$ sudo dmesg | grep -E 'kauditd_printk_skb|type=1326' | tail -2
[14158.482663] kauditd_printk_skb: 186 callbacks suppressed
[14158.482672] audit: type=1326 audit(1790785684.290:648): auid=4294967295 uid=0 gid=0 ses=4294967295 pid=21820 comm="mkdir" exe="/bin/busybox" sig=0 arch=c00000b7 syscall=34 compat=0 ip=0xffff92ca7a24 code=0x7ffc0000
```

With no audit daemon running, the kernel prints audit records through a rate-limited console log and drops the rest: "186 callbacks suppressed". The audit serial numbers jumped from 461 to 648. strace has no such limit:

```console runnable
$ docker run --rm lab/probe strace -f -c hostname
1d2ac22e57e9
% time     seconds  usecs/call     calls    errors syscall
------ ----------- ----------- --------- --------- ----------------
  0.00    0.000000           0         1         1 ioctl
  0.00    0.000000           0         1           writev
  0.00    0.000000           0         1           set_tid_address
  0.00    0.000000           0         1           uname
  0.00    0.000000           0         1           getuid
  0.00    0.000000           0         2           brk
  0.00    0.000000           0         1           execve
  0.00    0.000000           0         1           mmap
  0.00    0.000000           0         2           mprotect
------ ----------- ----------- --------- --------- ----------------
100.00    0.000000           0        11         1 total
```

`-c` counts calls instead of printing them: 11 calls of nine kinds, from `execve` to the `writev` that printed the name, and one `ioctl` that failed. A profile for `hostname` needs those nine names, plus whatever runc needs after it installs the filter.

### NOTIFY and invalid actions

```console runnable
$ docker run --rm --security-opt seccomp=/home/learner/lab/m10/act-notify.json alpine:3.22 true
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: seccomp listenerPath is not set

Run 'docker run --help' for more information
$ cat /home/learner/lab/m10/notify-listener.json; echo
{"defaultAction":"SCMP_ACT_ALLOW","listenerPath":"/run/seccomp-agent.sock","syscalls":[{"names":["mkdirat"],"action":"SCMP_ACT_NOTIFY"}]}
$ docker run --rm --security-opt seccomp=/home/learner/lab/m10/notify-listener.json alpine:3.22 true; echo rc=$?
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: failed to connect with seccomp agent specified in the seccomp profile: dial unix /run/seccomp-agent.sock: connect: no such file or directory

Run 'docker run --help' for more information
rc=127
$ docker run --rm --security-opt seccomp=/home/learner/lab/m10/act-deny.json alpine:3.22 true
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: string SCMP_ACT_DENY is not a valid action for seccomp

Run 'docker run --help' for more information
```

- **`SCMP_ACT_NOTIFY`** pauses the call and asks a separate program, a seccomp agent, what to do. runc needs the agent's socket in `listenerPath`, and it connects to that path on the daemon's machine when the container starts. With no agent there, the container can't start.
  - The exit code is 127, not 125: the CLI turns any start error that contains "no such file or directory" into 127, the code for a missing command (from the source, `run.go`).
- **`SCMP_ACT_DENY`** isn't an action: runc lists the valid ones in its error.

| Action | The call | The process | Recorded in the kernel log |
|---|---|---|---|
| `SCMP_ACT_ALLOW` | runs | continues | no |
| `SCMP_ACT_ERRNO` | fails with `errnoRet` (default EPERM) | continues | only with `SECCOMP_FILTER_FLAG_LOG` |
| `SCMP_ACT_KILL`, `SCMP_ACT_KILL_THREAD` | doesn't run | the calling thread dies with SIGSYS | yes |
| `SCMP_ACT_KILL_PROCESS` | doesn't run | the whole process dies with SIGSYS | yes |
| `SCMP_ACT_TRAP` | doesn't run | gets SIGSYS, may handle it | only with the flag |
| `SCMP_ACT_TRACE` | goes to a tracer, else fails with ENOSYS | continues | only with the flag |
| `SCMP_ACT_LOG` | runs | continues | yes |
| `SCMP_ACT_NOTIFY` | waits for the agent at `listenerPath` | continues | only with the flag |

```quiz
id: kill-vs-errno
question: A custom profile uses `SCMP_ACT_ERRNO` for `chmod`. What does a program see when it calls chmod?
options:
  - It is killed
  - text: The call fails with an error, "Operation not permitted" unless the rule sets another errnoRet
    correct: true
  - Nothing, the call succeeds silently
  - The container stops
explain: SCMP_ACT_KILL_PROCESS would kill it instead, and errnoRet 28 made mkdir report "No space left on device".
```

```quiz
id: sp-kill-thread
question: "A multi-threaded server runs with a rule `SCMP_ACT_KILL` on a call that one worker thread makes. What happens?"
options:
  - text: Only that thread dies. The rest of the process keeps running and may wait for it forever
    correct: true
  - The whole process exits with code 159
  - The call fails with EPERM
  - The container is stopped by the daemon
explain: "SCMP_ACT_KILL means KILL_THREAD. In the capture, the main thread still reported the worker alive. Use SCMP_ACT_KILL_PROCESS to end the whole process."
```

```quiz
id: sp-log
question: Which refusals appear in the kernel log with a profile that sets no flags?
options:
  - text: The kill actions, and calls allowed with SCMP_ACT_LOG. ERRNO, TRAP and TRACE only with SECCOMP_FILTER_FLAG_LOG
    correct: true
  - Every refusal, including the default profile's EPERMs
  - None. Seccomp never writes to the kernel log
  - Only calls made by runc
explain: "The no-mkdir run added no record. The same rule with the LOG flag added one with code=0x50000. And without an audit daemon, even logged records can be dropped by the rate limit."
```

## Other --security-opt values

The reference lists every value of the flag:

| Option | Description (from the reference) |
|---|---|
| `label=user:USER`, `label=role:ROLE`, `label=type:TYPE`, `label=level:LEVEL` | Set the label user, role, type or level for the container |
| `label=disable` | Turn off label confinement for the container |
| `apparmor=PROFILE` | Set the apparmor profile to be applied to the container |
| `no-new-privileges=true` | Disable container processes from gaining new privileges |
| `seccomp=unconfined` | Turn off seccomp confinement for the container |
| `seccomp=builtin` | Use the default (built-in) seccomp profile for the container. This can be used to enable seccomp for a container running on a daemon with a custom default profile set, or with seccomp disabled ("unconfined"). |
| `seccomp=profile.json` | White-listed syscalls seccomp Json file to be used as a seccomp filter |
| `systempaths=unconfined` | Turn off confinement for system paths (masked paths, read-only paths) for the container |

On Windows, the flag also takes `credentialspec`. The daemon also accepts `writable-cgroups`, which the reference doesn't list.

### no-new-privileges

`no-new-privileges` stops `su`, `sudo` and other setuid programs from raising a process's privileges. The *Capabilities and privileges* lesson shows it. The reference adds a seccomp detail:

> It also causes any seccomp filters to be applied later, after privileges have been dropped which may mean you can have a more restrictive set of filters. (from the reference)

### systempaths=unconfined

Docker hides parts of `/proc` and `/sys` that describe or control the whole machine:

```console runnable
$ docker run --rm alpine:3.22 sh -c 'grep -E " /proc/(kcore|keys|sys|timer_list|bus|fs|irq|sysrq-trigger|interrupts|scsi|acpi) " /proc/self/mountinfo | cut -d" " -f5,6'
/proc/bus ro,nosuid,nodev,noexec,relatime
/proc/fs ro,nosuid,nodev,noexec,relatime
/proc/irq ro,nosuid,nodev,noexec,relatime
/proc/sys ro,nosuid,nodev,noexec,relatime
/proc/sysrq-trigger ro,nosuid,nodev,noexec,relatime
/proc/interrupts rw,nosuid
/proc/kcore rw,nosuid
/proc/keys rw,nosuid
/proc/scsi ro,relatime
/proc/timer_list rw,nosuid
$ docker run --rm alpine:3.22 ls -l /proc/kcore
crw-rw-rw-    1 root     root        1,   3 Sep 30 16:27 /proc/kcore
$ docker run --rm --security-opt systempaths=unconfined alpine:3.22 ls -l /proc/kcore
-rw-rw-rw-    1 root     root     279274925862912 Sep 30 16:27 /proc/kcore
```

- **Masked files** such as `/proc/kcore`, an image of the machine's memory, have `/dev/null` mounted over them: a character device, 1, 3.
- **Masked directories** such as `/proc/scsi` get an empty read-only mount.
- **Read-only paths** such as `/proc/sys` and `/proc/sysrq-trigger` are bind-mounted onto themselves read-only, so a container can't change kernel settings.

`systempaths=unconfined` removes all of this:

```console runnable
$ docker run --rm --security-opt systempaths=unconfined alpine:3.22 sh -c 'grep -E " /proc/(sys|kcore) " /proc/self/mountinfo | cut -d" " -f5,6'
```

It printed nothing: no mounts over `/proc/sys` or `/proc/kcore`. The CLI turns the option into two empty lists and doesn't send the option itself (from the source, `opts.go`):

```go
// parseSystemPaths checks if `systempaths=unconfined` security option is set,
// and returns the `MaskedPaths` and `ReadonlyPaths` accordingly. An updated
// list of security options is returned with this option removed, because the
// `unconfined` option is handled client-side, and should not be sent to the
// daemon.
func parseSystemPaths(securityOpts []string) (filtered, maskedPaths, readonlyPaths []string) {
	filtered = securityOpts[:0]
	for _, opt := range securityOpts {
		if opt == "systempaths=unconfined" {
			maskedPaths = []string{}
			readonlyPaths = []string{}
		} else {
			filtered = append(filtered, opt)
		}
	}

	return filtered, maskedPaths, readonlyPaths
}
```

```console runnable
$ docker run -d --name sc-def alpine:3.22 sleep 1d
12a91464eac2c39ddb98ca3e7c01685b009e4c70a9610b5cc68cb5c1d17d94f6
$ docker run -d --name sc-sys --security-opt systempaths=unconfined alpine:3.22 sleep 1d
c0c74380fd01b77189a1fcd03e25fc888d8f523765634b8b5ba9e0c2fc09959a
$ docker inspect -f '{{json .HostConfig.SecurityOpt}} {{json .HostConfig.MaskedPaths}} {{json .HostConfig.ReadonlyPaths}}' sc-def sc-sys
null ["/proc/acpi","/proc/asound","/proc/interrupts","/proc/kcore","/proc/keys","/proc/latency_stats","/proc/sched_debug","/proc/scsi","/proc/timer_list","/proc/timer_stats","/sys/devices/virtual/powercap","/sys/firmware"] ["/proc/bus","/proc/fs","/proc/irq","/proc/sys","/proc/sysrq-trigger"]
[] [] []
```

- **`sc-def`**: `SecurityOpt` is `null`, and the two lists are the daemon's defaults. `/proc/acpi` is on the list, but the mountinfo check above found no mount there.
- **`sc-sys`**: three empty lists.

Most of `/proc/sys` isn't namespaced: its settings belong to the whole kernel. Without the read-only mount, only the kernel's own permission checks stand between root in the container and those settings. Keep this option for tools that must read `/proc` in full, on a machine you don't mind breaking.

### writable-cgroups

A container sees its own cgroup, mounted read-only:

```console runnable
$ docker run --rm alpine:3.22 grep cgroup2 /proc/self/mountinfo
427 426 0:40 / /sys/fs/cgroup ro,nosuid,nodev,noexec,relatime - cgroup2 cgroup rw
$ docker run --rm --security-opt writable-cgroups=true alpine:3.22 grep cgroup2 /proc/self/mountinfo
427 426 0:40 / /sys/fs/cgroup rw,nosuid,nodev,noexec,relatime - cgroup2 cgroup rw
$ docker run --rm --security-opt writable-cgroups alpine:3.22 true
docker: invalid --security-opt: "writable-cgroups"

Run 'docker run --help' for more information
$ docker run --rm --privileged alpine:3.22 grep cgroup2 /proc/self/mountinfo
427 426 0:40 / /sys/fs/cgroup rw,nosuid,nodev,noexec,relatime - cgroup2 cgroup rw
$ docker run --rm --privileged --security-opt writable-cgroups=false alpine:3.22 grep cgroup2 /proc/self/mountinfo
427 426 0:40 / /sys/fs/cgroup ro,nosuid,nodev,noexec,relatime - cgroup2 cgroup rw
```

- **`writable-cgroups=true`** remounts `/sys/fs/cgroup` read-write. A container that manages its own sub-cgroups needs this, for example one running systemd.
- **A bare `writable-cgroups`** without a value is refused by the CLI, which only lets `no-new-privileges` go without one. The daemon itself would accept it, as the code below shows.
- **`--privileged`** makes it writable by default, and **`=false`** turns that back off.

### AppArmor and SELinux

On Ubuntu and Debian hosts, Docker also confines every container with an AppArmor profile called `docker-default`. On Fedora and RHEL, SELinux labels do a similar job. The *AppArmor and SELinux* lesson in [[engine-hardening]] loads, writes and debugs both. The lab node has neither: its security modules are `capability,bpf,landlock`, as printed above. So those options are accepted and ignored:

```console runnable
$ docker run --rm --security-opt apparmor=lab-profile alpine:3.22 echo started
started
$ docker run --rm --security-opt label=disable alpine:3.22 echo started
started
```

A misspelled AppArmor profile name passes here without a word. Test profiles on a host that has AppArmor.

### Invalid values

```console runnable
$ docker run --rm --security-opt foo=bar alpine:3.22 true
docker: Error response from daemon: invalid --security-opt 2: "foo=bar"

Run 'docker run --help' for more information
$ docker run --rm --security-opt nope alpine:3.22 true
docker: invalid --security-opt: "nope"

Run 'docker run --help' for more information
$ docker run --rm --security-opt no-new-privileges=maybe alpine:3.22 true
docker: Error response from daemon: invalid --security-opt 2: "no-new-privileges=maybe"

Run 'docker run --help' for more information
```

The CLI catches an option with no value. The daemon catches unknown keys and values that aren't booleans (from the source, `daemon/daemon_unix.go`):

```go
func parseSecurityOpt(securityOptions *container.SecurityOptions, config *containertypes.HostConfig) error {
	var (
		labelOpts []string
		err       error
	)

	for _, opt := range config.SecurityOpt {
		if opt == "no-new-privileges" {
			securityOptions.NoNewPrivileges = true
			continue
		}
		if opt == "writable-cgroups" {
			trueVal := true
			securityOptions.WritableCgroups = &trueVal
			continue
		}
		if opt == "disable" {
			labelOpts = append(labelOpts, "disable")
			continue
		}

		var k, v string
		var ok bool
		if strings.Contains(opt, "=") {
			k, v, ok = strings.Cut(opt, "=")
		} else if strings.Contains(opt, ":") {
			k, v, ok = strings.Cut(opt, ":")
			log.G(context.TODO()).Warn("Security options with `:` as a separator are deprecated and will be completely unsupported in 17.04, use `=` instead.")
		}
		if !ok {
			return fmt.Errorf("invalid --security-opt 1: %q", opt)
		}

		switch k {
		case "label":
			labelOpts = append(labelOpts, v)
		case "apparmor":
			securityOptions.AppArmorProfile = v
		case "seccomp":
			securityOptions.SeccompProfile = v
		case "no-new-privileges":
			nnp, err := strconv.ParseBool(v)
			if err != nil {
				return fmt.Errorf("invalid --security-opt 2: %q", opt)
			}
			securityOptions.NoNewPrivileges = nnp
		case "writable-cgroups":
			writableCgroups, err := strconv.ParseBool(v)
			if err != nil {
				return fmt.Errorf("invalid --security-opt 2: %q", opt)
			}
			securityOptions.WritableCgroups = &writableCgroups
		default:
			return fmt.Errorf("invalid --security-opt 2: %q", opt)
		}
	}
```

- **`invalid --security-opt 1`**: an option with neither `=` nor `:`. The CLI never lets one through, so only the API can reach it.
- **`invalid --security-opt 2`**: an unknown key, or a `no-new-privileges` or `writable-cgroups` value that `strconv.ParseBool` can't read. `true`, `false`, `1` and `0` are fine; `maybe` isn't.
- **A bare `writable-cgroups`** or **`disable`** (short for `label=disable`) would pass here, but the CLI refuses them first.
- **`label` and `apparmor` values** are stored without any check. Whether they work is up to the security module, if the host has one.

```quiz
id: sp-systempaths
question: What does `--security-opt systempaths=unconfined` change?
options:
  - text: It removes Docker's masked paths (like /proc/kcore) and read-only paths (like /proc/sys) from the container
    correct: true
  - It turns seccomp off for calls on /proc
  - It mounts the host's root filesystem
  - It lets the container write to /sys/fs/cgroup
explain: "The CLI sends empty MaskedPaths and ReadonlyPaths. /proc/kcore became the real file instead of /dev/null. writable-cgroups is the cgroup switch."
```

## Builds are filtered too

`RUN` steps run under a seccomp filter as well:

```console runnable
$ cat /home/learner/lab/bd/Dockerfile
FROM alpine:3.22
RUN grep -E "^Seccomp:" /proc/self/status && unshare -U true
$ docker build --no-cache --progress plain /home/learner/lab/bd 2>&1 | grep -E '^#5 |^ERROR'
#5 [2/2] RUN grep -E "^Seccomp:" /proc/self/status && unshare -U true
#5 0.085 Seccomp:	2
#5 0.085 unshare: unshare(0x10000000): Operation not permitted
#5 ERROR: process "/bin/sh -c grep -E \"^Seccomp:\" /proc/self/status && unshare -U true" did not complete successfully: exit code: 1
ERROR: failed to build: failed to solve: process "/bin/sh -c grep -E \"^Seccomp:\" /proc/self/status && unshare -U true" did not complete successfully: exit code: 1
```

`docker build` has no `--security-opt`. The one way out of the filter is the `security.insecure` entitlement: `RUN --security=insecure` runs a step like `docker run --privileged`, when the build asks for it with `--allow security.insecure` and the builder permits it. The *Secrets, SSH, caches and platforms in Compose builds* lesson in [[compose-in-depth]] shows the build asking and the builder refusing.

```command
id: seccomp-cmd
question: Run a throwaway `alpine:3.22` container with the seccomp profile `/etc/docker/strict.json`, printing its `Seccomp:` line from `/proc/1/status`.
accept:
  - docker run --rm --security-opt seccomp=/etc/docker/strict.json alpine:3.22 grep Seccomp /proc/1/status
  - 'docker run --rm --security-opt seccomp=/etc/docker/strict.json alpine:3.22 grep Seccomp: /proc/1/status'
  - docker run --rm --security-opt=seccomp=/etc/docker/strict.json alpine:3.22 grep Seccomp /proc/1/status
pattern: '^docker (container )?run --rm --security-opt[ =]seccomp=/etc/docker/strict\.json alpine:3\.22 grep (''|")?Seccomp:?(''|")? /proc/1/status$'
```

```command
id: sp-strace-cmd
question: In a throwaway `lab/probe` container, run `unshare --user true` under strace, following child processes and showing only `unshare` calls.
accept:
  - docker run --rm lab/probe strace -f -e trace=unshare unshare --user true
  - docker run --rm lab/probe strace -e trace=unshare -f unshare --user true
  - docker run --rm lab/probe strace -f -e unshare unshare -U true
pattern: '^docker (container )?run --rm lab/probe strace (-f -e (trace=)?unshare|-e (trace=)?unshare -f) unshare (--user|-U) true$'
```

```command
id: sp-systempaths-cmd
question: Run a throwaway `alpine:3.22` container with Docker's masked and read-only paths turned off, listing `/proc/kcore` with `ls -l`.
accept:
  - docker run --rm --security-opt systempaths=unconfined alpine:3.22 ls -l /proc/kcore
  - docker run --rm --security-opt=systempaths=unconfined alpine:3.22 ls -l /proc/kcore
pattern: '^docker (container )?run --rm --security-opt[ =]systempaths=unconfined alpine:3\.22 ls -l /proc/kcore$'
```

```mistakes
- **`seccomp=unconfined` as a permanent fix.** Find the refused call with strace, then allow that one call in a copy of the default profile.
- **`--cap-add SYS_ADMIN` to get one call.** It adds 26 calls to the profile and the broadest capability Linux has.
- **Reading every EPERM as seccomp.** Missing capabilities give EPERM too. A marker `defaultErrnoRet` shows which layer answered.
- **Expecting `docker exec --privileged` to lift the filter.** The exec'd process gets every capability, but the container's filter stays.
- **Blocking `mkdir` and forgetting `mkdirat`.** arm64 has only `mkdirat`, and names that don't exist on the CPU, or are misspelled, are skipped silently.
- **A `{}` profile.** It means no filter at all, not "block everything".
- **`--privileged --security-opt seccomp=builtin`.** The daemon tries to parse `builtin` as JSON and refuses the container.
- **Relative profile paths in scripts.** The CLI resolves them from the current folder, and Compose from the project directory.
- **Listing a program's calls from the kernel log.** Without an audit daemon, the log drops records. Use `strace -f -c`.
- **Trusting an odd error message.** `errnoRet` can make a refusal say "No space left on device".
- **The `:` separator** (`seccomp:unconfined`). It still works, logs a warning every time, and was deprecated in 2017.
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

```task
id: allow-unshare
title: Allow one missing call
goal: |
  A program in `alpine:3.22` needs to create user namespaces (`unshare -U true`), and the default profile refuses that. Save Docker's default profile, `https://raw.githubusercontent.com/moby/profiles/seccomp/v0.2.3/seccomp/default.json`, and build `~/lab/m10/allow-unshare.json` from it with one more rule that allows `unshare`.

  Run `ns-maker` (`alpine:3.22`, `sleep 1d`) with that profile. Don't add capabilities, don't use `--privileged`, and don't turn seccomp off.
checks:
  - name: The profile is still an allowlist
    run: jq -r .defaultAction /home/learner/lab/m10/allow-unshare.json
    expect: SCMP_ACT_ERRNO
  - name: ns-maker uses a profile of its own
    run: docker inspect -f '{{range .HostConfig.SecurityOpt}}{{.}}{{end}}' ns-maker | cut -c1-41
    expect: 'seccomp={"defaultAction":"SCMP_ACT_ERRNO"'
  - name: ns-maker is filtered and keeps the default capabilities
    run: docker exec ns-maker grep -E '^(CapEff|Seccomp):' /proc/1/status; docker inspect -f '{{json .HostConfig.CapAdd}} {{.HostConfig.Privileged}}' ns-maker
    match: 'CapEff:\s+00000000a80425fb\nSeccomp:\s+2\nnull false'
  - name: A user namespace can be created
    run: docker exec ns-maker sh -c 'unshare -U true && echo userns-ok'
    expect: userns-ok
solution: |
  mkdir -p /home/learner/lab/m10
  curl -fsSLo /home/learner/lab/m10/default.json https://raw.githubusercontent.com/moby/profiles/seccomp/v0.2.3/seccomp/default.json
  jq '.syscalls += [{"names": ["unshare"], "action": "SCMP_ACT_ALLOW"}]' /home/learner/lab/m10/default.json > /home/learner/lab/m10/allow-unshare.json
  docker run -d --name ns-maker --security-opt seccomp=/home/learner/lab/m10/allow-unshare.json alpine:3.22 sleep 1d
```

This is exactly what the default profile protects against. With `unshare` allowed, root in `ns-maker` can create a user namespace, and inside it create network and mount namespaces too. That exposes more of the kernel. Allow it only for programs that need it, such as sandboxing tools.

```exercise
id: no-mkdir
title: A profile that forbids new directories
prompt: |
  Write a seccomp profile that allows every system call **except** the ones that create directories, which must fail with an error. Other file operations, such as creating files, must keep working.

  The checker runs `alpine:3.22` with your profile.
file: /home/learner/lab/m10/no-mkdir.json
lang: json
starter: |
  {
    "defaultAction": "SCMP_ACT_ALLOW",
    "syscalls": []
  }
checks:
  - name: The profile is valid JSON
    run: jq -r .defaultAction /home/learner/lab/m10/no-mkdir.json
    expect: SCMP_ACT_ALLOW
  - name: mkdir fails
    run: docker run --rm --security-opt seccomp=/home/learner/lab/m10/no-mkdir.json alpine:3.22 sh -c 'mkdir /tmp/x 2>&1; echo rc=$?'
    match: '.*Operation not permitted\nrc=1'
  - name: Creating files still works
    run: docker run --rm --security-opt seccomp=/home/learner/lab/m10/no-mkdir.json alpine:3.22 sh -c 'touch /tmp/f && echo files-ok'
    expect: files-ok
solution: |
  {
    "defaultAction": "SCMP_ACT_ALLOW",
    "syscalls": [
      { "names": ["mkdir", "mkdirat"], "action": "SCMP_ACT_ERRNO" }
    ]
  }
```
