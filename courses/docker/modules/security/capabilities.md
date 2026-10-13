---
id: capabilities
title: Capabilities and privileges
summary: "Root in a container keeps 14 of the kernel's 41 capabilities. Decode a process's five capability sets, test what each default capability allows by dropping it, see why a non-root user has none and how file capabilities and setuid programs change that, combine --cap-add and --cap-drop as the daemon does, control devices with --device and cgroup rules, measure everything --privileged turns off, and stop privilege gains with no-new-privileges."
minutes: 50
objectives:
  - Read the five capability sets of a process from `/proc/PID/status` and decode them
  - Explain what each of the fourteen default capabilities allows, and the two network sysctls Docker sets so that ping and low ports need none
  - Explain why a non-root user has no capabilities in effect, and how file capabilities and setuid programs give them
  - Combine `--cap-add` and `--cap-drop` with `ALL`, and predict the result from the daemon's rules
  - Give a container one device with `--device` and its permissions, or a number with `--device-cgroup-rule`, and explain the default device rules
  - List everything `--privileged` changes, and what to grant instead
  - Use `no-new-privileges` on a container, in Compose and as a daemon default, and explain what it blocks and what it leaves
sources:
  - title: "Docker Engine security: Linux kernel capabilities"
    url: https://docs.docker.com/engine/security/#linux-kernel-capabilities
  - title: "Running containers: runtime privilege and Linux capabilities"
    url: https://docs.docker.com/engine/containers/run/#runtime-privilege-and-linux-capabilities
  - title: "docker container run: --privileged"
    url: https://docs.docker.com/reference/cli/docker/container/run/#privileged
  - title: "docker container run: --security-opt"
    url: https://docs.docker.com/reference/cli/docker/container/run/#security-opt
  - title: "capabilities(7) manual page"
    url: https://man7.org/linux/man-pages/man7/capabilities.7.html
resources:
  - title: "Moby docker-v29.8.1: daemon/pkg/oci/caps/defaults.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/pkg/oci/caps/defaults.go
    kind: reference
    note: "DefaultCapabilities: the fourteen."
  - title: "Moby docker-v29.8.1: daemon/pkg/oci/caps/utils.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/pkg/oci/caps/utils.go
    kind: reference
    note: "normalizeCap, NormalizeLegacyCapabilities and TweakCapabilities: names, errors and how ALL, adds and drops combine."
  - title: "Moby docker-v29.8.1: daemon/pkg/oci/defaults.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/pkg/oci/defaults.go
    kind: reference
    note: "The default device cgroup rules, and /dev/fuse denied."
  - title: "Moby docker-v29.8.1: daemon/oci_linux.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/oci_linux.go
    kind: reference
    note: "WithCapabilities, the ping_group_range and ip_unprivileged_port_start sysctls, and WithDevices for privileged and normal containers."
  - title: "OCI runtime spec: default devices"
    url: https://github.com/opencontainers/runtime-spec/blob/main/config-linux.md#default-devices
    kind: spec
    note: "The devices every container gets from the runtime."
  - title: "Linux kernel: no_new_privs"
    url: https://docs.kernel.org/userspace-api/no_new_privs.html
    kind: reference
    note: "What the flag does to setuid programs and file capabilities, and why it's inherited."
  - title: "Compose file reference: cap_add"
    url: https://docs.docker.com/reference/compose-file/services/#cap_add
    kind: reference
    note: "cap_add, cap_drop, devices, device_cgroup_rules, privileged and security_opt in Compose files."
---

Root inside a container is not the root of the machine. Docker gives it 14 of the kernel's 41 capabilities, keeps it away from almost every device, and can take even those away. This lesson goes through every capability in the default set, what each one allows, how `--cap-add`, `--cap-drop`, `--device`, `--privileged` and `no-new-privileges` change it, and how a non-root user fits in, on Docker 29.8.1 and kernel 6.12.

## Root, in pieces

"Capabilities turn the binary "root/non-root" dichotomy into a fine-grained access control system. Processes (like web servers) that just need to bind on a port below 1024 do not need to run as root: they can just be granted the `net_bind_service` capability instead" (from the docs, *Docker Engine security*).

The kernel doesn't ask "is this process root?" before a privileged operation. It asks "does it have the capability for this?": `CHOWN` to give a file to another user, `NET_ADMIN` to change network interfaces, `SYS_ADMIN` to mount, and so on. A process running as UID 0 normally has all of them, which is why root can do anything; take the capabilities away and UID 0 is just a user number that owns many files.

The docs explain why a container needs so few: "almost all of those tasks are handled by the infrastructure around the container", SSH, cron, logging, hardware and network management, so "in most cases, containers do not need "real" root privileges at all" (from the docs). Without them, root in a container can't mount, can't open raw sockets for spoofing, can't load kernel modules, and "even if an intruder manages to escalate to root within a container, it is much harder to do serious damage, or to escalate to the host" (from the docs).

### Five sets per process

Each process (each thread, in fact) has five sets of capabilities (from the man page, *capabilities(7)*):

| Set | What it is |
|---|---|
| **Effective** (`CapEff`) | "the set of capabilities used by the kernel to perform permission checks for the thread". The one that matters right now. |
| **Permitted** (`CapPrm`) | "a limiting superset for the effective capabilities that the thread may assume". A process can switch a capability on in Effective only if it's in Permitted; dropped from Permitted, it's gone for good. |
| **Inheritable** (`CapInh`) | "preserved across an execve(2)", but only passed to programs whose file marks them as inheritable too. |
| **Bounding** (`CapBnd`) | "used to limit the capabilities that are gained during execve(2)". Nothing outside it can ever be gained, by root, by a setuid program or by file capabilities. |
| **Ambient** (`CapAmb`) | "preserved across an execve(2) of a program that is not privileged". The way to hand capabilities to a non-root program. |

The kernel shows all five in `/proc/PID/status`, as hexadecimal bitmasks: bit 0 is `CHOWN`, bit 1 `DAC_OVERRIDE`, and so on. A small Python script, kept on the node at `/root/caps.py`, turns them into names:

```console runnable
$ cat ~/caps.py
import sys
NAMES = ("CHOWN DAC_OVERRIDE DAC_READ_SEARCH FOWNER FSETID KILL SETGID SETUID SETPCAP "
         "LINUX_IMMUTABLE NET_BIND_SERVICE NET_BROADCAST NET_ADMIN NET_RAW IPC_LOCK IPC_OWNER "
         "SYS_MODULE SYS_RAWIO SYS_CHROOT SYS_PTRACE SYS_PACCT SYS_ADMIN SYS_BOOT SYS_NICE "
         "SYS_RESOURCE SYS_TIME SYS_TTY_CONFIG MKNOD LEASE AUDIT_WRITE AUDIT_CONTROL SETFCAP "
         "MAC_OVERRIDE MAC_ADMIN SYSLOG WAKE_ALARM BLOCK_SUSPEND AUDIT_READ PERFMON BPF "
         "CHECKPOINT_RESTORE").split()

def decode(mask):
    bits = int(mask, 16)
    names = [n for i, n in enumerate(NAMES) if bits >> i & 1]
    return f"{len(names):2d} " + (",".join(names) if names else "-")

for line in sys.stdin:
    key, _, value = line.partition(":")
    if key.startswith("Cap"):
        print(f"{key}: {value.strip()} {decode(value.strip())}")
```

`NAMES` is the kernel's list in bit order, from `CHOWN` (bit 0) to `CHECKPOINT_RESTORE` (bit 40). `decode` turns the hexadecimal text into a number, keeps the names whose bit is set, and prints how many there are. The loop reads lines such as `CapEff:\t00000000a80425fb` from standard input and prints the mask with its names. (`capsh --decode=MASK` from libcap does the same on a host that has it; the node doesn't.)

## The default set: fourteen

```console runnable
$ docker run --rm busybox grep Cap /proc/1/status
CapInh:	0000000000000000
CapPrm:	00000000a80425fb
CapEff:	00000000a80425fb
CapBnd:	00000000a80425fb
CapAmb:	0000000000000000
```

PID 1 in a default container, root, from the `busybox` image. `CapInh` and `CapAmb` are empty; `CapPrm`, `CapEff` and `CapBnd` are the same mask, `a80425fb`:

```console runnable
$ docker run --rm busybox grep Cap /proc/1/status | python3 ~/caps.py
CapInh: 0000000000000000  0 -
CapPrm: 00000000a80425fb 14 CHOWN,DAC_OVERRIDE,FOWNER,FSETID,KILL,SETGID,SETUID,SETPCAP,NET_BIND_SERVICE,NET_RAW,SYS_CHROOT,MKNOD,AUDIT_WRITE,SETFCAP
CapEff: 00000000a80425fb 14 CHOWN,DAC_OVERRIDE,FOWNER,FSETID,KILL,SETGID,SETUID,SETPCAP,NET_BIND_SERVICE,NET_RAW,SYS_CHROOT,MKNOD,AUDIT_WRITE,SETFCAP
CapBnd: 00000000a80425fb 14 CHOWN,DAC_OVERRIDE,FOWNER,FSETID,KILL,SETGID,SETUID,SETPCAP,NET_BIND_SERVICE,NET_RAW,SYS_CHROOT,MKNOD,AUDIT_WRITE,SETFCAP
CapAmb: 0000000000000000  0 -
```

Fourteen names. Root in the container has all fourteen in effect, and the bounding set holds exactly the same fourteen, so nothing it runs can ever gain a fifteenth.

```console runnable
$ cat /proc/sys/kernel/cap_last_cap
40
```

`cap_last_cap` is the highest capability number this kernel knows: 40, so 41 capabilities exist (0 to 40), and the container has 14 of them.

The list comes from the daemon (from the source, `daemon/pkg/oci/caps/defaults.go`):

```go
// DefaultCapabilities returns a Linux kernel default capabilities
func DefaultCapabilities() []string {
	return []string{
		"CAP_CHOWN",
		"CAP_DAC_OVERRIDE",
		"CAP_FSETID",
		"CAP_FOWNER",
		"CAP_MKNOD",
		"CAP_NET_RAW",
		"CAP_SETGID",
		"CAP_SETUID",
		"CAP_SETFCAP",
		"CAP_SETPCAP",
		"CAP_NET_BIND_SERVICE",
		"CAP_SYS_CHROOT",
		"CAP_KILL",
		"CAP_AUDIT_WRITE",
	}
}
```

"By default Docker drops all capabilities except those needed, an allowlist instead of a denylist approach" (from the docs): a new capability added to the kernel one day isn't given to containers, because it isn't in this list. The docs' table of the fourteen:

| Capability | What it allows (from the docs) |
|---|---|
| `AUDIT_WRITE` | Write records to kernel auditing log. |
| `CHOWN` | Make arbitrary changes to file UIDs and GIDs (see chown(2)). |
| `DAC_OVERRIDE` | Bypass file read, write, and execute permission checks. |
| `FOWNER` | Bypass permission checks on operations that normally require the file system UID of the process to match the UID of the file. |
| `FSETID` | Don't clear set-user-ID and set-group-ID permission bits when a file is modified. |
| `KILL` | Bypass permission checks for sending signals. |
| `MKNOD` | Create special files using mknod(2). |
| `NET_BIND_SERVICE` | Bind a socket to internet domain privileged ports (port numbers less than 1024). |
| `NET_RAW` | Use RAW and PACKET sockets. |
| `SETFCAP` | Set file capabilities. |
| `SETGID` | Make arbitrary manipulations of process GIDs and supplementary GID list. |
| `SETPCAP` | Modify process capabilities. |
| `SETUID` | Make arbitrary manipulations of process UIDs. |
| `SYS_CHROOT` | Use chroot(2), change root directory. |

The next section takes them one at a time: each test runs once with the default set, then again with that one capability dropped by `--cap-drop`.

## Each default capability, tested

### CHOWN: giving files away

```console runnable
$ docker run --rm busybox sh -c 'touch /tmp/f; chown 1000 /tmp/f && ls -ln /tmp/f'; docker run --rm --cap-drop CHOWN busybox sh -c 'touch /tmp/f; chown 1000 /tmp/f'
-rw-r--r--    1 1000     0                0 Oct  5 01:14 /tmp/f
chown: /tmp/f: Operation not permitted
```

As root with the defaults, `chown 1000 /tmp/f` worked: `ls -ln` shows the owner as `1000` (`-n` prints numbers instead of names). With `--cap-drop CHOWN`, root got `Operation not permitted`. Changing a file's owner is always a privileged operation; even the file's owner can't give it away without `CHOWN`. Package installs and entrypoints that `chown` their data folders need it.

### DAC_OVERRIDE: ignoring file permissions

DAC means "discretionary access control": the owner, group and other bits of a file.

```console runnable
$ docker run --rm busybox sh -c 'echo secret > /tmp/f; chmod 000 /tmp/f; cat /tmp/f'; docker run --rm --cap-drop DAC_OVERRIDE busybox sh -c 'echo secret > /tmp/f; chmod 000 /tmp/f; cat /tmp/f'
secret
cat: can't open '/tmp/f': Permission denied
```

The file has mode `000`: no one may read it. Root read it anyway with the defaults (`secret`), because `DAC_OVERRIDE` skips the permission bits. Without it, `Permission denied`, as for any user.

```console runnable
$ docker run --rm --cap-drop DAC_OVERRIDE busybox sh -c 'ls -ld /root /etc/shadow; ls /root; cat /etc/shadow | head -1'
-rw-------    1 root     root           136 May 13 02:21 /etc/shadow
drwx------    2 root     root          4096 May 13 02:21 /root
root:*:::::::
```

Without `DAC_OVERRIDE`, root still read `/etc/shadow` (mode `rw-------`) and listed `/root` (`drwx------`): both belong to root, so the owner bits allow it. `DAC_OVERRIDE` only matters when the permission bits say no, which for root means files of other users, or with a mode like `000`. A process that only touches its own files doesn't need it.

### FOWNER: acting as the owner

```console runnable
$ docker run --rm busybox sh -c 'touch /tmp/f; chown 1000 /tmp/f; chmod 600 /tmp/f && ls -ln /tmp/f'; docker run --rm --cap-drop FOWNER busybox sh -c 'touch /tmp/f; chown 1000 /tmp/f; chmod 600 /tmp/f'
-rw-------    1 1000     0                0 Oct  5 01:14 /tmp/f
chmod: /tmp/f: Operation not permitted
```

`chmod` is allowed only to the file's owner. The file belongs to UID 1000 after `chown`; root changed its mode with the defaults, and got `Operation not permitted` without `FOWNER`. The same check guards `utime` and setting attributes on files you don't own.

### FSETID: keeping set-user-ID bits

```console runnable
$ docker run --rm busybox sh -c 'touch /tmp/s; chmod 6755 /tmp/s; echo x >> /tmp/s; ls -l /tmp/s'; docker run --rm --cap-drop FSETID busybox sh -c 'touch /tmp/s; chmod 6755 /tmp/s; echo x >> /tmp/s; ls -l /tmp/s'
-rwsr-sr-x    1 root     root             2 Oct  5 01:14 /tmp/s
-rwxr-xr-x    1 root     root             2 Oct  5 01:14 /tmp/s
```

`chmod 6755` set the set-user-ID and set-group-ID bits (`s` in both places in `rwsr-sr-x`). Then `echo x >> /tmp/s` wrote to the file. With the defaults, the bits survived. Without `FSETID`, the kernel cleared them on the write: `rwxr-xr-x`. That's a safety rule: modifying a setuid program removes its setuid bit, unless the writer has `FSETID`.

### KILL: signalling other users' processes

```console runnable
$ docker run --rm busybox sh -c 'setuidgid nobody sleep 30 & sleep 0.3; kill $! && echo killed'; docker run --rm --cap-drop KILL busybox sh -c 'setuidgid nobody sleep 30 & sleep 0.3; kill $!'
killed
sh: can't kill pid 8: Operation not permitted
```

`setuidgid nobody sleep 30 &` started a `sleep` as user `nobody`, in the background; `$!` is its PID. Root killed it with the defaults (`killed`). Without `KILL`: `can't kill pid 8: Operation not permitted`. A process may always signal processes of its own user; `KILL` is needed for other users' processes.

### MKNOD: making device files

```console runnable
$ docker run --rm busybox mknod /tmp/null c 1 3 && echo made; docker run --rm --cap-drop MKNOD busybox mknod /tmp/null c 1 3
made
mknod: /tmp/null: Operation not permitted
```

`mknod /tmp/null c 1 3` creates a character device file (`c`) with major number 1 and minor 3, which is `/dev/null`'s number. It worked with the defaults (`made`) and failed without `MKNOD`.

```console runnable
$ docker run --rm busybox sh -c 'mknod /tmp/zero c 1 5 && head -c 1 /tmp/zero | od -c'
0000000  \0
0000001
```

A device file made with `MKNOD` works only if the device cgroup allows its number: `c 1 5` is `/dev/zero`, which is allowed, so reading one byte gave `\0`. Most numbers aren't allowed, as *Devices* below shows. `MKNOD` lets root create device files; the device cgroup decides which ones open.

### NET_RAW: raw and packet sockets

```console runnable
$ docker run --rm busybox arping -c 1 -w 2 -I eth0 172.17.0.1 | tail -2; docker run --rm --cap-drop NET_RAW busybox arping -c 1 -w 2 -I eth0 172.17.0.1
Sent 1 probe(s) (0 broadcast(s))
Received 1 response(s) (0 request(s), 0 broadcast(s))
arping: socket: Operation not permitted
```

`arping` sends ARP requests, the "who has this IP address?" frames of an Ethernet network, which takes a packet socket (`AF_PACKET`). With the defaults, one probe got one answer from the gateway, `172.17.0.1`. Without `NET_RAW`: `arping: socket: Operation not permitted`. Raw sockets let a program build any packet it likes, with any source address: that's what the docs mean by "Deny access to raw sockets (to prevent packet spoofing)".

### ping without NET_RAW

`ping` has always needed a raw socket. Docker adds two network settings to every container that has its own network namespace (from the source, `daemon/oci_linux.go`):

```go
		// Add default sysctls that are generally safe and useful; currently we
		// grant the capabilities to allow these anyway. You can override if
		// you want to restore the original behaviour.
		// We do not set network sysctls if network namespace is host, or if we are
		// joining an existing namespace, only if we create a new net namespace.
		if c.HostConfig.NetworkMode.IsPrivate() {
			// We cannot set up ping socket support in a user namespace
			userNS := daemonCfg.RemappedRoot != "" && c.HostConfig.UsernsMode.IsPrivate()
			if !userNS && !userns.RunningInUserNS() && sysctlExists("net.ipv4.ping_group_range") {
				// allow unprivileged ICMP echo sockets without CAP_NET_RAW
				s.Linux.Sysctl["net.ipv4.ping_group_range"] = "0 2147483647"
			}
			// allow opening any port less than 1024 without CAP_NET_BIND_SERVICE
			if sysctlExists("net.ipv4.ip_unprivileged_port_start") {
				s.Linux.Sysctl["net.ipv4.ip_unprivileged_port_start"] = "0"
			}
		}
```

`net.ipv4.ping_group_range = "0 2147483647"` lets every group ID open an ICMP **datagram** socket, a ping-only socket that can't forge packets, without `NET_RAW`. `net.ipv4.ip_unprivileged_port_start = "0"` makes every port unprivileged (the next section). Both are skipped with `--network host` or when the container joins another one's namespace (`IsPrivate()`), and the ping one also in a user namespace.

```console runnable
$ docker run --rm --cap-drop NET_RAW busybox ping -c 1 -W 2 172.17.0.1 | tail -2; docker run --rm --cap-drop NET_RAW busybox cat /proc/sys/net/ipv4/ping_group_range
ping: permission denied (are you root?)
PING 172.17.0.1 (172.17.0.1): 56 data bytes
0	2147483647
```

The sysctl is set (`0	2147483647`), but the `busybox` image's `ping` still failed without `NET_RAW`: this `ping` doesn't use the datagram socket. (The second line of output came first: stderr goes straight to the terminal while stdout went through `tail`.)

```console runnable
$ docker run --rm --cap-drop NET_RAW busybox sh -c 'ping -c 1 -W 2 172.17.0.1 2>&1; echo exit=$?'
PING 172.17.0.1 (172.17.0.1): 56 data bytes
ping: permission denied (are you root?)
exit=1
```

Run alone with `2>&1`, it prints the header, then `permission denied (are you root?)`, and exits with 1.

```console runnable
$ docker run --rm --cap-drop ALL --user 1000 alpine:3.22 sh -c 'ping -c 1 -W 2 172.17.0.1 | head -2; cat /proc/sys/net/ipv4/ping_group_range'
PING 172.17.0.1 (172.17.0.1): 56 data bytes
64 bytes from 172.17.0.1: seq=0 ttl=42 time=0.058 ms
0	2147483647
```

Alpine's `ping` worked with **no** capabilities at all, as user 1000: it uses the datagram socket that `ping_group_range` allows.

```console runnable
$ docker run --rm --cap-drop ALL --user 1000 --sysctl net.ipv4.ping_group_range='1 0' alpine:3.22 sh -c 'ping -c 1 -W 2 172.17.0.1 2>&1; echo exit=$?'
PING 172.17.0.1 (172.17.0.1): 56 data bytes
ping: permission denied (are you root?)
exit=1
```

Set the range to `1 0` (an empty range: the kernel's own default) and the same command fails. The datagram socket is reachable directly from Python, too:

```console runnable
$ docker run --rm --user app --cap-drop ALL capdemo:1 python3 -c 'import socket; socket.socket(socket.AF_INET, socket.SOCK_DGRAM, socket.IPPROTO_ICMP); print("ICMP datagram socket: ok")'
ICMP datagram socket: ok
```

```console runnable
$ docker run --rm --user app --cap-drop ALL --sysctl net.ipv4.ping_group_range='1 0' capdemo:1 python3 -c 'import socket; socket.socket(socket.AF_INET, socket.SOCK_DGRAM, socket.IPPROTO_ICMP)' 2>&1 | tail -1
PermissionError: [Errno 13] Permission denied
```

`socket(AF_INET, SOCK_DGRAM, IPPROTO_ICMP)` is the ping socket. It opens with the default sysctl and no capabilities, and fails with `Permission denied` with the range emptied.

```console runnable
$ docker run --rm --cap-drop ALL --cap-add NET_RAW busybox sh -c 'ping -c 1 -W 2 172.17.0.1 | head -2'
PING 172.17.0.1 (172.17.0.1): 56 data bytes
64 bytes from 172.17.0.1: seq=0 ttl=64 time=0.038 ms
```

The `busybox` image's `ping` with only `NET_RAW` added back: it works. Which one an image needs depends on its `ping`.

### NET_BIND_SERVICE: ports below 1024

```console runnable
$ docker run --rm busybox sh -c 'nc -l -p 80 & sleep 0.5; netstat -ltn | grep :80'
tcp        0      0 :::80                   :::*                    LISTEN
```

Root in a default container listening on port 80: `netstat -ltn` lists it. (`nc -l -p 80` listens; `&` puts it in the background; `sleep 0.5` gives it time to start.)

```console runnable
$ docker run --rm --user 1000 --cap-drop ALL busybox sh -c 'cat /proc/sys/net/ipv4/ip_unprivileged_port_start; nc -l -p 80 & sleep 0.5; netstat -ltn | grep :80'
0
tcp        0      0 :::80                   :::*                    LISTEN
```

User 1000 with **every** capability dropped did the same: `ip_unprivileged_port_start` is `0`, so no port is privileged in the container's namespace and `NET_BIND_SERVICE` checks nothing. Restore the kernel's usual 1024 with `--sysctl`:

```console runnable
$ docker run --rm --sysctl net.ipv4.ip_unprivileged_port_start=1024 busybox sh -c 'nc -l -p 80 & sleep 0.5; netstat -ltn | grep :80'
tcp        0      0 :::80                   :::*                    LISTEN
```

```console runnable
$ docker run --rm --sysctl net.ipv4.ip_unprivileged_port_start=1024 --cap-drop NET_BIND_SERVICE busybox sh -c 'nc -l -p 80; echo nc=$?'
nc=1
nc: bind: Permission denied
```

With the threshold at 1024, root still bound port 80, because it has `NET_BIND_SERVICE`. Without it: `nc: bind: Permission denied`. (The two lines are in the "wrong" order again: Docker sends stdout and stderr as two separate streams, so their order isn't kept.)

```console runnable
$ docker run --rm --network host busybox cat /proc/sys/net/ipv4/ip_unprivileged_port_start /proc/sys/net/ipv4/ping_group_range
0
0	2147483647
```

With `--network host` the container uses the node's network namespace, and Docker doesn't set the two sysctls. Here the node's own values are `0` and `0	2147483647` too, because the node is itself a container with its own network namespace, and Docker set them when it started it. The kernel's own defaults are 1024 and `1	0`; some distributions change the ping range when they boot.

### SETUID and SETGID: changing identity

```console runnable
$ docker run --rm busybox setuidgid nobody id; docker run --rm --cap-drop SETUID busybox setuidgid nobody id; docker run --rm --cap-drop SETGID busybox setuidgid nobody id
uid=65534(nobody) gid=65534(nobody) groups=65534(nobody)
setuidgid: setuid: Operation not permitted
setuidgid: setgroups: Operation not permitted
```

`setuidgid nobody id` switches to user and group `nobody`, then runs `id`. With the defaults, `uid=65534(nobody) gid=65534(nobody)`. Without `SETUID`, the switch to UID 65534 failed; without `SETGID`, the first step, `setgroups` (setting the supplementary groups), failed. Every program that starts as root and switches to another user needs both: `su`, `gosu`, nginx's and PostgreSQL's own entrypoints, `sudo`.

### SYS_CHROOT: changing the root directory

```console runnable
$ docker run --rm busybox chroot / true && echo chrooted; docker run --rm --cap-drop SYS_CHROOT busybox chroot / true
chrooted
chroot: can't change root directory to '/': Operation not permitted
```

`chroot / true` makes `/` the root directory and runs `true` there. It worked with the defaults and failed without `SYS_CHROOT`. Some servers (Postfix, OpenSSH's privilege separation, BIND) chroot themselves.

### SETFCAP: giving capabilities to files

The `capdemo:1` image, built on the node for this lesson, has `setcap` (from `libcap-utils`):

```console runnable
$ docker run --rm capdemo:1 sh -c 'cp /bin/busybox /tmp/b && setcap cap_net_raw+ep /tmp/b && getcap /tmp/b'; docker run --rm --cap-drop SETFCAP capdemo:1 sh -c 'cp /bin/busybox /tmp/b && setcap cap_net_raw+ep /tmp/b'
/tmp/b cap_net_raw=ep
unable to set CAP_SETFCAP effective capability: Operation not permitted
```

`setcap cap_net_raw+ep /tmp/b` attached `NET_RAW` to a copy of busybox, in its permitted (`p`) and effective (`e`) file sets; `getcap` shows `cap_net_raw=ep`. Without `SETFCAP`, `setcap` itself said so: `unable to set CAP_SETFCAP effective capability: Operation not permitted`. File capabilities are the next section.

### SETPCAP: changing capability sets

`SETPCAP` lets a process remove capabilities from its bounding set and add to its inheritable set beyond its permitted set. Python can call the kernel's `prctl(PR_CAPBSET_DROP, ...)` directly: `PR_CAPBSET_DROP` is 24, and `CAP_NET_RAW` is 13.

```console runnable
$ docker run --rm capdemo:1 python3 -c 'import ctypes; print(ctypes.CDLL(None).prctl(24, 13, 0, 0, 0)); print(open("/proc/self/status").read().split("CapBnd:")[1].split()[0])'
0
00000000a80405fb
```

`prctl` returned `0` (success), and the bounding set is now `a80405fb` instead of `a80425fb`: bit 13, `NET_RAW`, is gone, for this process and everything it starts.

```console runnable
$ docker run --rm capdemo:1 python3 -c 'import ctypes; l = ctypes.CDLL(None, use_errno=True); r = l.prctl(24, 13, 0, 0, 0); print(r, ctypes.get_errno())'; docker run --rm --cap-drop SETPCAP capdemo:1 python3 -c 'import ctypes, os; l = ctypes.CDLL(None, use_errno=True); r = l.prctl(24, 13, 0, 0, 0); print(r, os.strerror(ctypes.get_errno()))'
0 0
-1 Operation not permitted
```

The first run printed `0 0`: success, no error. Without `SETPCAP`: `-1` and `Operation not permitted`. A process can always drop capabilities from its permitted and effective sets; the bounding set needs `SETPCAP`.

### AUDIT_WRITE

`AUDIT_WRITE` lets a process "Write records to kernel auditing log" (from the docs). Login programs such as `sshd` and `login` use it to record each login in the kernel's audit log.

## A non-root user has none

```console runnable
$ docker run --rm --user 1000 busybox grep Cap /proc/1/status | python3 ~/caps.py
CapInh: 0000000000000000  0 -
CapPrm: 0000000000000000  0 -
CapEff: 0000000000000000  0 -
CapBnd: 00000000a80425fb 14 CHOWN,DAC_OVERRIDE,FOWNER,FSETID,KILL,SETGID,SETUID,SETPCAP,NET_BIND_SERVICE,NET_RAW,SYS_CHROOT,MKNOD,AUDIT_WRITE,SETFCAP
CapAmb: 0000000000000000  0 -
```

With `--user 1000`, `CapPrm` and `CapEff` are empty: zero capabilities. Only the bounding set still holds the fourteen. The reason is the kernel's rule for `execve`, the system call that starts a program (from the man page, *capabilities(7)*):

- `P'(ambient) = (file is privileged) ? 0 : P(ambient)`
- `P'(permitted) = (P(inheritable) & F(inheritable)) | (F(permitted) & P(bounding)) | P'(ambient)`
- `P'(effective) = F(effective) ? P'(permitted) : P'(ambient)`

`P` is the process before, `P'` after, `F` the program file's capabilities. For a non-root user running a normal program, `F` is empty and so are `P(inheritable)` and `P(ambient)` (Docker sets neither), so `P'(permitted)` is empty. "if a process with nonzero user IDs performs an execve(2) then any capabilities that are present in its permitted and effective sets will be cleared" (from the man page). Root is the exception: when the real or effective UID is 0, the file's sets "are notionally considered to be all ones", so root gets everything in its bounding set.

```console runnable
$ docker run --rm --user 1000 --cap-add NET_ADMIN busybox grep Cap /proc/1/status | python3 ~/caps.py
CapInh: 0000000000000000  0 -
CapPrm: 0000000000000000  0 -
CapEff: 0000000000000000  0 -
CapBnd: 00000000a80435fb 15 CHOWN,DAC_OVERRIDE,FOWNER,FSETID,KILL,SETGID,SETUID,SETPCAP,NET_BIND_SERVICE,NET_ADMIN,NET_RAW,SYS_CHROOT,MKNOD,AUDIT_WRITE,SETFCAP
CapAmb: 0000000000000000  0 -
```

`--cap-add NET_ADMIN` with `--user 1000`: the bounding set grew to fifteen, but the effective set is still empty.

```console runnable
$ docker run --rm --user 1000 --cap-add NET_ADMIN busybox ip link add dummy0 type dummy; echo "exit $?"
ip: RTNETLINK answers: Operation not permitted
exit 2
```

So the user can't use it: `RTNETLINK answers: Operation not permitted`. **`--cap-add` gives capabilities to root; a non-root user gets them only through a program file that has them.**

```console runnable
$ docker run --rm --user 1000 --cap-add ALL busybox grep -E 'Cap(Eff|Bnd)' /proc/1/status
CapEff:	0000000000000000
CapBnd:	000001ffffffffff
```

Even `--cap-add ALL` leaves user 1000 with `CapEff` empty; only the bounding set is full (`1ffffffffff`, 41 bits).

### File capabilities

A program file can carry capabilities in an extended attribute, `security.capability`, set with `setcap` (and `SETFCAP`). `capdemo:1` has one such file:

```console runnable
$ cat ~/capimg/Dockerfile
FROM alpine:3.22
RUN apk add --no-cache libcap-utils sudo python3 \
 && adduser -D -u 1000 app \
 && echo 'app ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/app \
 && mkdir /opt/raw \
 && cp /bin/busybox /opt/raw/busybox \
 && setcap cap_net_raw,cap_net_bind_service+ep /opt/raw/busybox
```

`libcap-utils` brings `setcap` and `getcap`; `sudo` comes with a sudoers rule letting user `app` (UID 1000) run anything as root without a password, used further down; `/opt/raw/busybox` is a copy of busybox with `NET_RAW` and `NET_BIND_SERVICE`, permitted and effective (`+ep`).

```console runnable
$ docker run --rm --user app capdemo:1 sh -c 'getcap /opt/raw/busybox; ls -l /usr/bin/sudo; grep Cap /proc/self/status'
/opt/raw/busybox cap_net_bind_service,cap_net_raw=ep
-rwsr-xr-x    1 root     root        203640 Jul 26  2025 /usr/bin/sudo
CapInh:	0000000000000000
CapPrm:	0000000000000000
CapEff:	0000000000000000
CapBnd:	00000000a80425fb
CapAmb:	0000000000000000
```

As `app`, the shell has no capabilities (`CapPrm` and `CapEff` zero). `getcap` shows the file's two, and `sudo` is set-user-ID root (`rws`).

```console runnable
$ docker run --rm --user app capdemo:1 arping -c 1 -w 2 -I eth0 172.17.0.1 | tail -1; docker run --rm --user app capdemo:1 /opt/raw/busybox arping -c 1 -w 2 -I eth0 172.17.0.1 | tail -1
arping: socket(AF_PACKET,2,0): Operation not permitted
Received 2 response(s) (0 request(s), 0 broadcast(s))
```

The image's normal `arping`, run as `app`: `socket(AF_PACKET,2,0): Operation not permitted`. The same applet from the file with capabilities: it worked (two answers this time). The capabilities came from the file:

```console runnable
$ docker run --rm --user app capdemo:1 /opt/raw/busybox grep Cap /proc/self/status | python3 ~/caps.py
CapInh: 0000000000000000  0 -
CapPrm: 0000000000002400  2 NET_BIND_SERVICE,NET_RAW
CapEff: 0000000000002400  2 NET_BIND_SERVICE,NET_RAW
CapBnd: 00000000a80425fb 14 CHOWN,DAC_OVERRIDE,FOWNER,FSETID,KILL,SETGID,SETUID,SETPCAP,NET_BIND_SERVICE,NET_RAW,SYS_CHROOT,MKNOD,AUDIT_WRITE,SETFCAP
CapAmb: 0000000000000000  0 -
```

The busybox copy ran `grep`, so the process reading `/proc/self/status` is that copy: `CapPrm` and `CapEff` hold `NET_BIND_SERVICE` and `NET_RAW`, from `F(permitted) & P(bounding)`.

A file's capabilities are limited by the bounding set, and the kernel checks it:

```console runnable
$ docker run --rm --user app --cap-drop NET_RAW capdemo:1 /opt/raw/busybox true; echo "exit $?"
exec /opt/raw/busybox: operation not permitted
exit 255
```

With `NET_RAW` dropped from the bounding set, the file asks for a capability the process can't get. The kernel refused to start it at all: `exec /opt/raw/busybox: operation not permitted`, exit 255. "If the process did not obtain the full set of file permitted capabilities, then execve(2) fails with the error EPERM" (from the man page, on files with the effective bit set: "capability-dumb" binaries that don't check their own capabilities). Docker couldn't start the container's command, so the code is 255.

```console runnable
$ docker run --rm --user app --cap-drop NET_RAW capdemo:1 sh -c '/opt/raw/busybox true; echo "exit $?"'
exit 126
sh: /opt/raw/busybox: Operation not permitted
```

Started from a shell, the same failure is the shell's: `Operation not permitted` and 126. (`exit 126` was printed first: stdout and stderr again.)

### Ports below 1024 for a non-root user

```console runnable
$ docker run --rm --user app --sysctl net.ipv4.ip_unprivileged_port_start=1024 capdemo:1 sh -c 'nc -l -p 80; echo nc=$?'
nc: bind: Permission denied
nc=1
```

With the usual threshold of 1024, user `app` can't bind port 80: `bind: Permission denied`.

```console runnable
$ docker run --rm --user app --sysctl net.ipv4.ip_unprivileged_port_start=1024 --cap-add NET_BIND_SERVICE capdemo:1 sh -c 'nc -l -p 80; echo nc=$?'
nc: bind: Permission denied
nc=1
```

`--cap-add NET_BIND_SERVICE` doesn't help: it only reaches the bounding set, as above.

```console runnable
$ docker run --rm --user app --sysctl net.ipv4.ip_unprivileged_port_start=1024 capdemo:1 sh -c '/opt/raw/busybox nc -l -p 80 & sleep 0.5; netstat -ltn | grep :80'
tcp        0      0 :::80                   :::*                    LISTEN
```

The file with `NET_BIND_SERVICE` did it: `/opt/raw/busybox nc` listens on `:::80` as `app`. That's how a non-root server gets a low port on a host where the threshold is 1024. In a container it's usually simpler: Docker sets the threshold to 0, or the server listens on 8080 and `-p 80:8080` publishes it.

## --cap-add and --cap-drop

```console runnable
$ docker run --rm --cap-drop ALL busybox grep Cap /proc/1/status | python3 ~/caps.py
CapInh: 0000000000000000  0 -
CapPrm: 0000000000000000  0 -
CapEff: 0000000000000000  0 -
CapBnd: 0000000000000000  0 -
CapAmb: 0000000000000000  0 -
```

`--cap-drop ALL` empties all five sets, bounding included: nothing run in this container can ever gain a capability, not even through `sudo` or file capabilities.

```console runnable
$ docker run --rm --cap-drop ALL --cap-add CHOWN --cap-add net_bind_service busybox grep CapEff /proc/1/status | python3 ~/caps.py
CapEff: 0000000000000401  2 CHOWN,NET_BIND_SERVICE
```

`--cap-drop ALL --cap-add CHOWN --cap-add net_bind_service`: exactly those two, `401` (bits 0 and 10). The name was written in lower case and without `CAP_`; both are accepted.

```console runnable
$ docker run --rm --cap-add ALL --cap-drop MKNOD busybox grep CapEff /proc/1/status | python3 ~/caps.py
CapEff: 000001fff7ffffff 40 CHOWN,DAC_OVERRIDE,DAC_READ_SEARCH,FOWNER,FSETID,KILL,SETGID,SETUID,SETPCAP,LINUX_IMMUTABLE,NET_BIND_SERVICE,NET_BROADCAST,NET_ADMIN,NET_RAW,IPC_LOCK,IPC_OWNER,SYS_MODULE,SYS_RAWIO,SYS_CHROOT,SYS_PTRACE,SYS_PACCT,SYS_ADMIN,SYS_BOOT,SYS_NICE,SYS_RESOURCE,SYS_TIME,SYS_TTY_CONFIG,LEASE,AUDIT_WRITE,AUDIT_CONTROL,SETFCAP,MAC_OVERRIDE,MAC_ADMIN,SYSLOG,WAKE_ALARM,BLOCK_SUSPEND,AUDIT_READ,PERFMON,BPF,CHECKPOINT_RESTORE
```

The docs' example: "to allow a container to use all capabilities except for `MKNOD`" (from the docs), `--cap-add=ALL --cap-drop=MKNOD`. Forty, everything but `MKNOD`.

```console runnable
$ docker run --rm --cap-drop CAP_NET_RAW --cap-drop chown busybox grep CapEff /proc/1/status | python3 ~/caps.py
CapEff: 00000000a80405fa 12 DAC_OVERRIDE,FOWNER,FSETID,KILL,SETGID,SETUID,SETPCAP,NET_BIND_SERVICE,SYS_CHROOT,MKNOD,AUDIT_WRITE,SETFCAP
```

Without `ALL`, the drops apply to the default fourteen: `CAP_NET_RAW` (with the prefix) and `chown` (lower case) are gone, twelve remain.

The daemon turns the two lists into one set (from the source, `daemon/pkg/oci/caps/utils.go`):

```go
// normalizeCap normalizes a capability to its canonical format by upper-casing
// and adding a "CAP_" prefix (if not yet present). It also accepts the "ALL"
// magic-value.
func normalizeCap(c string) string {
	c = strings.ToUpper(c)
	if c != allCapabilities && !strings.HasPrefix(c, "CAP_") {
		c = "CAP_" + c
	}
	return c
}
```

`normalizeCap` upper-cases the name and adds `CAP_` when it's missing, so `net_bind_service`, `NET_BIND_SERVICE` and `CAP_NET_BIND_SERVICE` are the same.

```go
// TweakCapabilities tweaks capabilities by adding, dropping, or overriding
// capabilities in the basics capabilities list. All capabilities are added
// if privileged is true.
func TweakCapabilities(basics, adds, drops []string, privileged bool) ([]string, error) {
	switch {
	case privileged:
		// Privileged containers get all capabilities
		return GetAllCapabilities(), nil
	case len(adds) == 0 && len(drops) == 0:
		// Nothing to tweak; we're done
		return basics, nil
	}

	capDrop, err := NormalizeLegacyCapabilities(drops)
	if err != nil {
		return nil, err
	}
	capAdd, err := NormalizeLegacyCapabilities(adds)
	if err != nil {
		return nil, err
	}

	var caps []string

	switch {
	case slices.Contains(capAdd, allCapabilities):
		// Add all capabilities except ones on capDrop
		for _, c := range GetAllCapabilities() {
			if !slices.Contains(capDrop, c) {
				caps = append(caps, c)
			}
		}
	case slices.Contains(capDrop, allCapabilities):
		// "Drop" all capabilities; use what's in capAdd instead
		caps = capAdd
	default:
		// First drop some capabilities
		for _, c := range basics {
			if !slices.Contains(capDrop, c) {
				caps = append(caps, c)
			}
		}
		// Then add the list of capabilities from capAdd
		caps = append(caps, capAdd...)
	}
	return caps, nil
}
```

The order of the checks is the whole behaviour:

| Flags | Result |
|---|---|
| `--privileged` | every capability; `--cap-add` and `--cap-drop` are ignored |
| neither flag | the default fourteen |
| `--cap-add ALL` | every capability except those in `--cap-drop` |
| `--cap-drop ALL` | only those in `--cap-add` |
| anything else | the fourteen, minus `--cap-drop`, plus `--cap-add` |

Where the flags appear on the command line doesn't matter:

```console runnable
$ docker run --rm --cap-add CHOWN --cap-drop ALL busybox grep CapEff /proc/1/status | python3 ~/caps.py
CapEff: 0000000000000001  1 CHOWN
```

`--cap-add CHOWN --cap-drop ALL`, add first: still `CHOWN` only.

```go
// NormalizeLegacyCapabilities normalizes, and validates CapAdd/CapDrop capabilities
// by upper-casing them, and adding a CAP_ prefix (if not yet present).
//
// This function also accepts the "ALL" magic-value, that's used by CapAdd/CapDrop.
func NormalizeLegacyCapabilities(caps []string) ([]string, error) {
	normalized := slices.Clone(caps)
	capabilityList := knownCapabilities()

	for i, c := range normalized {
		c = normalizeCap(c)
		normalized[i] = c

		if c == allCapabilities {
			continue
		}
		if v, ok := capabilityList[c]; !ok {
			return nil, errdefs.InvalidParameter(fmt.Errorf("unknown capability: %q", c))
		} else if v == nil {
			return nil, errdefs.InvalidParameter(fmt.Errorf("capability not supported by your kernel or not available in the current environment: %q", c))
		}
	}
	return normalized, nil
}
```

Every name is checked against the kernel's list:

```console runnable
$ docker run --rm --cap-add FOO busybox true; echo "exit $?"
docker: Error response from daemon: invalid CapAdd: unknown capability: "CAP_FOO"

Run 'docker run --help' for more information
exit 125
```

`FOO` became `CAP_FOO`, and the daemon refused it: `invalid CapAdd: unknown capability: "CAP_FOO"`, status 125, and no container. The other error, `capability not supported by your kernel or not available in the current environment`, is for a name Docker knows but this kernel doesn't have.

```console runnable
$ docker run --rm --cap-add SYS_FOO --cap-drop ALL busybox true; echo "exit $?"
docker: Error response from daemon: invalid CapAdd: unknown capability: "CAP_SYS_FOO"

Run 'docker run --help' for more information
exit 125
```

Checked even with `--cap-drop ALL`: the names in `--cap-add` are validated before `ALL` is applied.

### What the container records

```console runnable
$ docker run -d --name capped --cap-drop ALL --cap-add cap_chown --cap-add Kill busybox sleep 1d >/dev/null; docker inspect -f 'add={{json .HostConfig.CapAdd}} drop={{json .HostConfig.CapDrop}}' capped; docker inspect -f 'add={{json .HostConfig.CapAdd}} drop={{json .HostConfig.CapDrop}} priv={{.HostConfig.Privileged}}' $(docker run -d busybox sleep 1d)
add=["CAP_CHOWN","CAP_KILL"] drop=["ALL"]
add=null drop=null priv=false
```

`HostConfig.CapAdd` keeps the names **normalized**, `CAP_CHOWN` and `CAP_KILL`, from `cap_chown` and `Kill`; `CapDrop` keeps `ALL`. A container started without the flags has `null` in both: the default set isn't written into the container, it's computed by the daemon at every start.

```console runnable
$ docker exec capped grep CapEff /proc/self/status | python3 ~/caps.py; docker exec --privileged capped grep CapEff /proc/self/status | python3 ~/caps.py
CapEff: 0000000000000021  2 CHOWN,KILL
CapEff: 000001ffffffffff 41 CHOWN,DAC_OVERRIDE,DAC_READ_SEARCH,FOWNER,FSETID,KILL,SETGID,SETUID,SETPCAP,LINUX_IMMUTABLE,NET_BIND_SERVICE,NET_BROADCAST,NET_ADMIN,NET_RAW,IPC_LOCK,IPC_OWNER,SYS_MODULE,SYS_RAWIO,SYS_CHROOT,SYS_PTRACE,SYS_PACCT,SYS_ADMIN,SYS_BOOT,SYS_NICE,SYS_RESOURCE,SYS_TIME,SYS_TTY_CONFIG,MKNOD,LEASE,AUDIT_WRITE,AUDIT_CONTROL,SETFCAP,MAC_OVERRIDE,MAC_ADMIN,SYSLOG,WAKE_ALARM,BLOCK_SUSPEND,AUDIT_READ,PERFMON,BPF,CHECKPOINT_RESTORE
```

`docker exec` starts a new process with the container's capabilities (`CHOWN` and `KILL`). `docker exec --privileged` gives that one process all 41, whatever the container was started with. Anyone allowed to run `docker exec` can do that.

```console runnable
$ docker update --cap-add NET_ADMIN capped; echo "exit $?"
unknown flag: --cap-add

Usage:  docker update [OPTIONS] CONTAINER [CONTAINER...]

Run 'docker update --help' for more information
exit 125
```

The capabilities of an existing container can't be changed: `docker update` has no `--cap-add`. Recreate the container.

## Capabilities you can add

The other 27 aren't given by default and "may be added" (from the docs):

| Capability | What it allows (from the docs) |
|---|---|
| `AUDIT_CONTROL` | Enable and disable kernel auditing; change auditing filter rules; retrieve auditing status and filtering rules. |
| `AUDIT_READ` | Allow reading the audit log via multicast netlink socket. |
| `BLOCK_SUSPEND` | Allow preventing system suspends. |
| `BPF` | Allow creating BPF maps, loading BPF Type Format (BTF) data, retrieve JITed code of BPF programs, and more. |
| `CHECKPOINT_RESTORE` | Allow checkpoint/restore related operations. Introduced in kernel 5.9. |
| `DAC_READ_SEARCH` | Bypass file read permission checks and directory read and execute permission checks. |
| `IPC_LOCK` | Lock memory (mlock(2), mlockall(2), mmap(2), shmctl(2)). |
| `IPC_OWNER` | Bypass permission checks for operations on System V IPC objects. |
| `LEASE` | Establish leases on arbitrary files (see fcntl(2)). |
| `LINUX_IMMUTABLE` | Set the FS_APPEND_FL and FS_IMMUTABLE_FL i-node flags. |
| `MAC_ADMIN` | Allow MAC configuration or state changes. Implemented for the Smack LSM. |
| `MAC_OVERRIDE` | Override Mandatory Access Control (MAC). Implemented for the Smack Linux Security Module (LSM). |
| `NET_ADMIN` | Perform various network-related operations. |
| `NET_BROADCAST` | Make socket broadcasts, and listen to multicasts. |
| `PERFMON` | Allow system performance and observability privileged operations using perf_events, i915_perf and other kernel subsystems |
| `SYS_ADMIN` | Perform a range of system administration operations. |
| `SYS_BOOT` | Use reboot(2) and kexec_load(2), reboot and load a new kernel for later execution. |
| `SYS_MODULE` | Load and unload kernel modules. |
| `SYS_NICE` | Raise process nice value (nice(2), setpriority(2)) and change the nice value for arbitrary processes. |
| `SYS_PACCT` | Use acct(2), switch process accounting on or off. |
| `SYS_PTRACE` | Trace arbitrary processes using ptrace(2). |
| `SYS_RAWIO` | Perform I/O port operations (iopl(2) and ioperm(2)). |
| `SYS_RESOURCE` | Override resource Limits. |
| `SYS_TIME` | Set system clock (settimeofday(2), stime(2), adjtimex(2)); set real-time (hardware) clock. |
| `SYS_TTY_CONFIG` | Use vhangup(2); employ various privileged ioctl(2) operations on virtual terminals. |
| `SYSLOG` | Perform privileged syslog(2) operations. |
| `WAKE_ALARM` | Trigger something that will wake up the system. |

Some only reach things the container owns: its network namespace, its own processes. Others reach the whole machine, because the kernel doesn't put that part in a namespace: the wall clock, the kernel's modules, the kernel log. Adding one of those gives the container power over the host.

### NET_ADMIN: the container's own network

"For interacting with the network stack, instead of using `--privileged` they should use `--cap-add=NET_ADMIN` to modify the network interfaces" (from the docs). The docs' example, with `busybox` for `ubuntu:24.04`:

```console runnable
$ docker run --rm busybox ip link add dummy0 type dummy; docker run --rm --cap-add=NET_ADMIN busybox sh -c 'ip link add dummy0 type dummy && ip -br link show dummy0'
ip: RTNETLINK answers: Operation not permitted
BusyBox v1.38.0 (2026-05-13 02:21:49 UTC) multi-call binary.

Usage: ip [OPTIONS] address|route|link|tunnel|neigh|rule [ARGS]

OPTIONS := -f[amily] inet|inet6|link | -o[neline]

ip addr add|del IFADDR dev IFACE | show|flush [dev IFACE] [to PREFIX]
ip route list|flush|add|del|change|append|replace|test ROUTE
ip link set IFACE [up|down] [arp on|off] [multicast on|off]
	[promisc on|off] [mtu NUM] [name NAME] [qlen NUM] [address MAC]
	[master IFACE | nomaster] [netns PID] [type TYPE ARGS]
ip tunnel add|change|del|show [NAME]
	[mode ipip|gre|sit] [remote ADDR] [local ADDR] [ttl TTL]
ip neigh show|flush [to PREFIX] [dev DEV] [nud STATE]
ip rule [list] | add|del SELECTOR ACTION
```

Without it: `RTNETLINK answers: Operation not permitted`. With it, the second command printed BusyBox's `ip` usage: this `ip` doesn't know `show dummy0` after `-br`. The interface was made, though:

```console runnable
$ docker run --rm --cap-add=NET_ADMIN busybox sh -c 'ip link add dummy0 type dummy && ip link show dummy0'
12: dummy0: <BROADCAST,NOARP> mtu 1500 qdisc noop qlen 1000
    link/ether 6e:2b:e2:83:c6:66 brd ff:ff:ff:ff:ff:ff
```

`dummy0`, a new interface in the container's network namespace. `NET_ADMIN` reaches only that namespace: the container's interfaces, routes and firewall rules, not the host's. Routers, VPN clients and firewalls in containers need it. With `--network host`, the namespace is the host's, and so is the power.

### SYS_ADMIN: mounts and much more

The docs' example of `--privileged`: "by default, Docker drops most potentially dangerous kernel capabilities, including `CAP_SYS_ADMIN` (which is required to mount filesystems)" (from the docs).

```console runnable
$ docker run --rm busybox sh -c 'mkdir -p /mnt; mount -t tmpfs none /mnt'; echo "exit $?"
mount: permission denied (are you root?)
exit 1
```

The default container: `mount: permission denied (are you root?)`. (`mkdir -p /mnt` first, because the `busybox` image has no `/mnt`.)

```console runnable
$ docker run --rm --privileged busybox sh -c 'mkdir -p /mnt; mount -t tmpfs none /mnt && df -h /mnt'
Filesystem                Size      Used Available Use% Mounted on
none                    986.3M         0    986.3M   0% /mnt
```

With `--privileged`, the docs' result: a tmpfs of 986.3M, half the node's memory (`MemTotal: 2019912 kB`), the default size of a tmpfs.

```console runnable
$ docker run --rm --cap-add SYS_ADMIN busybox sh -c 'mkdir -p /mnt; mount -t tmpfs none /mnt && df -h /mnt'
Filesystem                Size      Used Available Use% Mounted on
none                    986.3M         0    986.3M   0% /mnt
```

`--cap-add SYS_ADMIN` alone did the same. (Two locks again: the default seccomp profile allows the `mount` system call only to containers that have `SYS_ADMIN`, *Seccomp and security profiles*.) `SYS_ADMIN` is the catch-all: the docs call it "a range of system administration operations", and the man page lists dozens, from mounting and `swapon` to setting the hostname and creating namespaces, and says "this capability is overloaded". Newer capabilities such as `PERFMON`, `BPF` and `CHECKPOINT_RESTORE` were split out of it. Mounting inside a container is one step from mounting things the container shouldn't see, so add `SYS_ADMIN` only when nothing narrower exists, and never to work around a single error.

The docs' FUSE example needs a device as well: `--cap-add SYS_ADMIN` alone gives `fuse: failed to open /dev/fuse: Operation not permitted`, `--device /dev/fuse` alone gives `fusermount: mount failed: Operation not permitted`, and both together work (from the docs). The device part is the next section.

### SYS_NICE

```console runnable
$ docker run --rm busybox nice -n -5 true; docker run --rm --cap-add SYS_NICE busybox sh -c 'nice -n -5 cat /proc/self/stat | cut -d" " -f19'
nice: setpriority(-5): Permission denied
-5
```

`nice -n -5` raises a process's priority (a lower nice value). Without `SYS_NICE`: `setpriority(-5): Permission denied`. With it, field 19 of `/proc/self/stat`, the nice value, is `-5`.

### SYS_TIME: a capability that reaches the host

```console runnable
$ docker run --rm busybox date -s '2001-01-01 00:00'; echo "exit $?"
date: can't set date: Operation not permitted
exit 1
```

`date -s` failed: no `SYS_TIME`. Don't add it to try: the wall clock isn't in a namespace, so a container with `SYS_TIME` sets the **host's** clock, for every container and the host itself. Linux does have time namespaces, but they don't cover it: "Time namespaces virtualize the values of two system clocks: CLOCK_MONOTONIC... [and] CLOCK_BOOTTIME" (from the man page, *time_namespaces(7)*), both "nonsettable"; `date -s` sets `CLOCK_REALTIME`, which has one value for the whole machine.

```console runnable
$ docker run -d --name tns alpine:3.22 sleep 1d >/dev/null; ID=$(docker inspect -f '{{.Id}}' tns); sudo jq -c '.linux.namespaces' /run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/$ID/config.json
[{"type":"mount"},{"type":"network"},{"type":"time"},{"type":"uts"},{"type":"pid"},{"type":"ipc"},{"type":"cgroup"}]
```

Docker 29.8.1 does put each container in a time namespace of its own: `time` is in the namespace list it gives runc.

```console runnable
$ docker exec tns cat /proc/1/timens_offsets; docker exec tns ls -l /proc/1/ns/time | awk '{print $NF}'; ls -l /proc/self/ns/time | awk '{print $NF}'
monotonic           0         0
boottime            0         0
time:[4026533643]
time:[4026533506]
```

Its offsets are 0 for both clocks, and its ID differs from the node's. The container's monotonic and boot clocks could be shifted; its wall clock can't.

`SYS_MODULE` (load kernel modules), `SYS_BOOT`, `SYSLOG` and `SYS_RAWIO` reach the host the same way.

## Devices

"by default a container is not allowed to access any devices, but a "privileged" container is given access to all devices" (from the docs).

```console runnable
$ docker run --rm busybox ls -l /dev
total 0
lrwxrwxrwx    1 root     root            11 Oct  5 01:23 core -> /proc/kcore
lrwxrwxrwx    1 root     root            13 Oct  5 01:23 fd -> /proc/self/fd
crw-rw-rw-    1 root     root        1,   7 Oct  5 01:23 full
drwxrwxrwt    2 root     root            40 Oct  5 01:23 mqueue
crw-rw-rw-    1 root     root        1,   3 Oct  5 01:23 null
lrwxrwxrwx    1 root     root             8 Oct  5 01:23 ptmx -> pts/ptmx
drwxr-xr-x    2 root     root             0 Oct  5 01:23 pts
crw-rw-rw-    1 root     root        1,   8 Oct  5 01:23 random
drwxrwxrwt    2 root     root            40 Oct  5 01:23 shm
lrwxrwxrwx    1 root     root            15 Oct  5 01:23 stderr -> /proc/self/fd/2
lrwxrwxrwx    1 root     root            15 Oct  5 01:23 stdin -> /proc/self/fd/0
lrwxrwxrwx    1 root     root            15 Oct  5 01:23 stdout -> /proc/self/fd/1
crw-rw-rw-    1 root     root        5,   0 Oct  5 01:23 tty
crw-rw-rw-    1 root     root        1,   9 Oct  5 01:23 urandom
crw-rw-rw-    1 root     root        1,   5 Oct  5 01:23 zero
```

A default container's `/dev`: fifteen entries. Seven character devices (`c` at the start of the line, then the major and minor numbers): `full` (1, 7), `null` (1, 3), `random` (1, 8), `tty` (5, 0), `urandom` (1, 9) and `zero` (1, 5). Three folders: `pts` for terminals, and `shm` and `mqueue` for shared memory and message queues. Five links (`l`): `fd`, `stdin`, `stdout` and `stderr` into `/proc/self/fd`, `ptmx` to `pts/ptmx`, and `core` to `/proc/kcore`, which is masked (*Seccomp and security profiles*). No disks, no `/dev/mem`, no `/dev/fuse`.

Two things limit devices. The files in `/dev`: only those Docker creates are there, though root with `MKNOD` can make others. And the **device cgroup**, which decides which device numbers may be opened at all, whatever the file is called. The daemon's default rules (from the source, `daemon/pkg/oci/defaults.go`):

```go
			// Devices implicitly contains the following devices:
			// null, zero, full, random, urandom, tty, console, and ptmx.
			// ptmx is a bind mount or symlink of the container's ptmx.
			// See also: https://github.com/opencontainers/runtime-spec/blob/master/config-linux.md#default-devices
			Devices: []specs.LinuxDevice{},
			Resources: &specs.LinuxResources{
				Devices: []specs.LinuxDeviceCgroup{
					{
						Allow:  false,
						Access: "rwm",
					},
					{
						Allow:  true,
						Type:   "c",
						Major:  iPtr(1),
						Minor:  iPtr(5),
						Access: "rwm",
					},
					{
						Allow:  true,
						Type:   "c",
						Major:  iPtr(1),
						Minor:  iPtr(3),
						Access: "rwm",
					},
					{
						Allow:  true,
						Type:   "c",
						Major:  iPtr(1),
						Minor:  iPtr(9),
						Access: "rwm",
					},
					{
						Allow:  true,
						Type:   "c",
						Major:  iPtr(1),
						Minor:  iPtr(8),
						Access: "rwm",
					},
					{
						Allow:  true,
						Type:   "c",
						Major:  iPtr(5),
						Minor:  iPtr(0),
						Access: "rwm",
					},
					{
						Allow:  true,
						Type:   "c",
						Major:  iPtr(5),
						Minor:  iPtr(1),
						Access: "rwm",
					},
					{
						Allow:  false,
						Type:   "c",
						Major:  iPtr(10),
						Minor:  iPtr(229),
						Access: "rwm",
					},
				},
			},
```

First `Allow: false` for everything (`rwm`: read, write, mknod), then `Allow: true` for `c 1:5` (zero), `1:3` (null), `1:9` (urandom), `1:8` (random), `5:0` (tty) and `5:1` (console), then `Allow: false` for `c 10:229`, `/dev/fuse`. The comment says the devices list "implicitly contains" "null, zero, full, random, urandom, tty, console, and ptmx": the OCI runtime spec's default devices, which the runtime creates and allows on its own.

```console runnable
$ docker run --rm busybox sh -c 'echo x > /dev/full; ls -l /dev/full /dev/zero /dev/null'
sh: write error: No space left on device
crw-rw-rw-    1 root     root        1,   7 Oct  5 01:19 /dev/full
crw-rw-rw-    1 root     root        1,   3 Oct  5 01:19 /dev/null
crw-rw-rw-    1 root     root        1,   5 Oct  5 01:19 /dev/zero
```

`/dev/full` (1:7) isn't in Docker's list but is a default device of the runtime: writing to it gives `No space left on device`, its whole purpose, so it opened.

```console runnable
$ docker run --rm busybox cat /sys/fs/cgroup/devices.list 2>&1 | head -2; docker run --rm busybox ls /sys/fs/cgroup | grep -c .
cat: can't open '/sys/fs/cgroup/devices.list': No such file or directory
85
```

On cgroup v2 there's no `devices.list` file to read the rules from: the rules can't be listed from inside the container.

```console runnable
$ docker run --rm busybox sh -c 'mknod /tmp/mem c 1 1 && echo made; head -c 1 /tmp/mem'
made
head: /tmp/mem: Operation not permitted
```

`c 1 1` is `/dev/mem`, the machine's physical memory. Root made the file (`made`) but couldn't open it: `Operation not permitted`.

```console runnable
$ docker run --rm --device-cgroup-rule 'c 1:1 r' busybox sh -c 'mknod /tmp/mem c 1 1; head -c 1 /tmp/mem >/dev/null && echo read /dev/mem'
head: /tmp/mem: Operation not permitted
```

With a device cgroup rule allowing `c 1:1 r`, still `Operation not permitted`: `/dev/mem` has a second lock. The kernel opens it only for a process with `SYS_RAWIO`:

```console runnable
$ docker run --rm --device-cgroup-rule 'c 1:1 r' --cap-add SYS_RAWIO busybox sh -c 'mknod /tmp/mem c 1 1; head -c 1 /tmp/mem'
head: /tmp/mem: Input/output error
```

With the rule **and** `SYS_RAWIO`: `Input/output error`. The open worked this time; the kernel's `/dev/mem` driver then refused the read itself.

```console runnable
$ docker run --rm busybox sh -c 'ls /dev/fuse; mknod /tmp/fuse c 10 229 && exec 3<>/tmp/fuse && echo opened /tmp/fuse'
ls: /dev/fuse: No such file or directory
sh: line 0: can't create /tmp/fuse: Operation not permitted
```

`/dev/fuse` doesn't exist, and a node made with `mknod` doesn't open: `can't create /tmp/fuse: Operation not permitted`. (`exec 3<>FILE` opens a file for reading and writing; the message says "create" because that's the shell's word for any failed `>` open.) The explicit `Allow: false` for 10:229.

```console runnable
$ docker run --rm --device-cgroup-rule 'c 10:229 rwm' busybox sh -c 'mknod /tmp/fuse c 10 229 && exec 3<>/tmp/fuse && echo opened /tmp/fuse'
opened /tmp/fuse
```

`--device-cgroup-rule 'c 10:229 rwm'` added a rule allowing it, and the same `mknod` and open worked.

### --device

"If you want to limit access to a specific device or devices you can use the `--device` flag" (from the docs). `--device HOST[:CONTAINER[:PERMISSIONS]]` creates the device file in the container **and** adds a device cgroup rule for its number.

```console runnable
$ docker run --rm --device /dev/fuse busybox ls -l /dev/fuse
crw-rw-rw-    1 root     root       10, 229 Oct  5 01:19 /dev/fuse
```

`--device /dev/fuse`: the file is there, with its number, 10, 229.

```console runnable
$ docker run --rm --device /dev/fuse busybox sh -c 'exec 3<>/dev/fuse && echo opened /dev/fuse'
opened /dev/fuse
```

And it opens. That, with `SYS_ADMIN`, is what the FUSE example needs.

"By default, the container will be able to `read`, `write`, and `mknod` these devices. This can be overridden using a third `:rwm` set of options to each `--device` flag" (from the docs). The node has a hardware random number generator, `/dev/hwrng`:

```console runnable
$ ls -l /dev/hwrng
crw-rw-rw- 1 root root 10, 183 Oct 13 09:23 /dev/hwrng
```

Character device 10, 183.

```console runnable
$ docker run --rm --device /dev/hwrng:/dev/rng:r busybox sh -c 'ls -l /dev/rng; head -c 4 /dev/rng | od -An -tx1; echo x > /dev/rng'
crw-rw-rw-    1 root     root       10, 183 Oct  5 01:17 /dev/rng
 16 78 cf 0d
sh: line 0: can't create /dev/rng: Operation not permitted
```

`--device /dev/hwrng:/dev/rng:r`: the device appears in the container as `/dev/rng` and can be read (four random bytes) but not written: `can't create /dev/rng: Operation not permitted`.

```console runnable
$ docker run --rm --device /dev/hwrng:/dev/rng:w busybox sh -c 'head -c 4 /dev/rng | od -An -tx1; echo x > /dev/rng'
head: /dev/rng: Operation not permitted
sh: line 0: can't create /dev/rng: Invalid argument
```

With `:w`, reading is refused, and writing gets past the cgroup to the driver, which answers `Invalid argument`: this device can't be written.

```console runnable
$ docker run --rm --device /dev/hwrng:/dev/rng:m busybox sh -c 'head -c 4 /dev/rng; mknod /tmp/rng2 c 10 183 && echo made; head -c 4 /tmp/rng2'
head: /dev/rng: Operation not permitted
made
head: /tmp/rng2: Operation not permitted
```

With `:m` only: the file is there but doesn't open, and `mknod` of the same number works (`made`) but doesn't open either. `m` allows creating the node; `r` and `w` allow using it.

```console runnable
$ docker run --rm --device /dev/hwrng:/dev/rng:rw busybox sh -c 'head -c 4 /dev/rng | od -An -tx1; echo x > /dev/rng'
 4c 94 be 3a
sh: line 0: can't create /dev/rng: Invalid argument
```

`:rw`: both pass the cgroup.

```console runnable
$ docker run --rm --device /dev/hwrng busybox sh -c 'ls -l /dev/hwrng; head -c 4 /dev/hwrng | od -An -tx1'
crw-rw-rw-    1 root     root       10, 183 Oct  5 01:17 /dev/hwrng
 58 b8 0e d9
```

`--device /dev/hwrng` alone: same path inside, `rwm`.

```console runnable
$ docker run --rm --device /dev/hwrng:/dev/rng:r busybox sh -c 'mknod /tmp/rng2 c 10 183; head -c 4 /tmp/rng2 | od -An -tx1'
 fa 06 d2 84
```

The rule is for the **number**, not the path. With `:r` on `/dev/rng`, a new node made with `mknod /tmp/rng2 c 10 183` reads just as well.

```console runnable
$ docker run --rm --device /dev/zero:/dev/z:r busybox sh -c 'head -c 2 /dev/z | od -c; echo x > /dev/z; ls -l /dev/z'
0000000  \0  \0
0000002
crw-rw-rw-    1 root     root        1,   5 Oct  5 01:16 /dev/z
```

So `:r` on `/dev/zero` (1:5) changes nothing: the write to `/dev/z` worked, because 1:5 is already allowed `rwm` by the default rules. Permissions add rules; they can't take away a default.

```console runnable
$ docker run --rm --device /dev/hwrng:/dev/rng:x busybox true; echo "exit $?"
docker: bad mode specified: x

Run 'docker run --help' for more information
exit 125
```

A letter other than `r`, `w` and `m`: the CLI refuses, `bad mode specified: x`.

```console runnable
$ docker run --rm --device /dev/nosuch busybox true; echo "exit $?"
docker: Error response from daemon: error gathering device information while adding custom device "/dev/nosuch": no such file or directory

Run 'docker run --help' for more information
exit 127
```

A device that doesn't exist on the host: `error gathering device information while adding custom device "/dev/nosuch": no such file or directory`, status 127 (the "no such file" rule of *Troubleshooting*).

### --device-cgroup-rule

`--device-cgroup-rule 'TYPE MAJOR:MINOR PERMISSIONS'` adds a rule without creating any file. It's for devices that appear later, or that the container creates itself.

```console runnable
$ docker run --rm busybox sh -c 'mknod /tmp/rng c 10 183; head -c 4 /tmp/rng'; docker run --rm --device-cgroup-rule 'c 10:183 r' busybox sh -c 'mknod /tmp/rng c 10 183; head -c 4 /tmp/rng | od -An -tx1'
head: /tmp/rng: Operation not permitted
 85 63 06 44
```

The default container can't open a `mknod`'d 10:183. With `--device-cgroup-rule 'c 10:183 r'`, it can.

```console runnable
$ docker run --rm --device-cgroup-rule 'c *:* r' busybox sh -c 'mknod /tmp/rng c 10 183; head -c 4 /tmp/rng | od -An -tx1'
 78 78 36 8f
```

`*` matches any number: `c *:* r` allows reading every character device.

```console runnable
$ docker run --rm --device-cgroup-rule 'c 10:183' busybox true; echo "exit $?"
invalid argument "c 10:183" for "--device-cgroup-rule" flag: invalid device cgroup format 'c 10:183'

Usage:  docker run [OPTIONS] IMAGE [COMMAND] [ARG...]

Run 'docker run --help' for more information
exit 125
```

A rule without permissions is refused by the CLI: `invalid device cgroup format 'c 10:183'`.

```console runnable
$ docker run -d --name dev1 --device /dev/hwrng:/dev/rng:r --device-cgroup-rule 'c 10:183 r' busybox sleep 1d >/dev/null; docker inspect -f '{{json .HostConfig.Devices}} {{json .HostConfig.DeviceCgroupRules}}' dev1
[{"PathOnHost":"/dev/hwrng","PathInContainer":"/dev/rng","CgroupPermissions":"r"}] ["c 10:183 r"]
```

`HostConfig.Devices` keeps each `--device` as `PathOnHost`, `PathInContainer` and `CgroupPermissions`; `HostConfig.DeviceCgroupRules` keeps the rules as written.

## --privileged

"The `--privileged` flag gives the following capabilities to a container" (from the docs):

- Enables all Linux kernel capabilities
- Disables the default seccomp profile
- Disables the default AppArmor profile
- Disables the SELinux process label
- Grants access to all host devices
- Makes `/sys` read-write
- Makes cgroups mounts read-write

"In other words, the container can then do almost everything that the host can do. This flag exists to allow special use-cases, like running Docker within Docker" (from the docs). Each point, measured:

```console runnable
$ docker run --rm --privileged busybox grep CapEff /proc/1/status | python3 ~/caps.py
CapEff: 000001ffffffffff 41 CHOWN,DAC_OVERRIDE,DAC_READ_SEARCH,FOWNER,FSETID,KILL,SETGID,SETUID,SETPCAP,LINUX_IMMUTABLE,NET_BIND_SERVICE,NET_BROADCAST,NET_ADMIN,NET_RAW,IPC_LOCK,IPC_OWNER,SYS_MODULE,SYS_RAWIO,SYS_CHROOT,SYS_PTRACE,SYS_PACCT,SYS_ADMIN,SYS_BOOT,SYS_NICE,SYS_RESOURCE,SYS_TIME,SYS_TTY_CONFIG,MKNOD,LEASE,AUDIT_WRITE,AUDIT_CONTROL,SETFCAP,MAC_OVERRIDE,MAC_ADMIN,SYSLOG,WAKE_ALARM,BLOCK_SUSPEND,AUDIT_READ,PERFMON,BPF,CHECKPOINT_RESTORE
```

All 41 capabilities, `1ffffffffff`.

```console runnable
$ docker run --rm busybox sh -c 'grep -E "^(Seccomp|NoNewPrivs):" /proc/1/status; grep -E " /sys | /sys/fs/cgroup " /proc/mounts; ls /dev | wc -l'
NoNewPrivs:	0
Seccomp:	2
sysfs /sys sysfs ro,nosuid,nodev,noexec,relatime 0 0
cgroup /sys/fs/cgroup cgroup2 ro,nosuid,nodev,noexec,relatime 0 0
15
```

```console runnable
$ docker run --rm --privileged busybox sh -c 'grep -E "^(Seccomp|NoNewPrivs):" /proc/1/status; grep -E " /sys | /sys/fs/cgroup " /proc/mounts; ls /dev | wc -l'
NoNewPrivs:	0
Seccomp:	0
sysfs /sys sysfs rw,nosuid,nodev,noexec,relatime 0 0
cgroup /sys/fs/cgroup cgroup2 rw,nosuid,nodev,noexec,relatime 0 0
167
```

The default container: `Seccomp: 2` (filter mode: the default profile is on), `/sys` and `/sys/fs/cgroup` mounted `ro`, 15 entries in `/dev`. Privileged: `Seccomp: 0` (no filter), both mounts `rw`, and **167** entries in `/dev`: every device of the node.

```console runnable
$ docker run --rm --privileged busybox sh -c 'ls /dev | grep -E "^(vd|sd|nvme|loop)" | head -5'
loop-control
loop0
loop1
loop2
loop3
```

Among them the node's loop devices (`loop-control`, `loop0`...): block devices a privileged container can attach disk images to and mount. The device rules become a single "allow everything" (from the source, `daemon/oci_linux.go`):

```go
		if c.HostConfig.Privileged {
			hostDevices, err := coci.HostDevices()
			if err != nil {
				return err
			}
			devs = append(devs, hostDevices...)

			// adding device mappings in privileged containers
			for _, deviceMapping := range c.HostConfig.Devices {
				// issue a warning that custom cgroup permissions are ignored in privileged mode
				if deviceMapping.CgroupPermissions != "rwm" {
					log.G(ctx).WithField("container", c.ID).Warnf("custom %s permissions for device %s are ignored in privileged mode", deviceMapping.CgroupPermissions, deviceMapping.PathOnHost)
				}
				// issue a warning that the device path already exists via /dev mounting in privileged mode
				if deviceMapping.PathOnHost == deviceMapping.PathInContainer {
					log.G(ctx).WithField("container", c.ID).Warnf("path in container %s already exists in privileged mode", deviceMapping.PathInContainer)
					continue
				}
				d, _, err := oci.DevicesFromPath(deviceMapping.PathOnHost, deviceMapping.PathInContainer, "rwm")
				if err != nil {
					return err
				}
				devs = append(devs, d...)
			}

			devPermissions = []specs.LinuxDeviceCgroup{
				{
					Allow:  true,
					Access: "rwm",
				},
			}
		} else {
			for _, deviceMapping := range c.HostConfig.Devices {
				d, dPermissions, err := oci.DevicesFromPath(deviceMapping.PathOnHost, deviceMapping.PathInContainer, deviceMapping.CgroupPermissions)
				if err != nil {
					return err
				}
				devs = append(devs, d...)
				devPermissions = append(devPermissions, dPermissions...)
			}

			var err error
			devPermissions, err = oci.AppendDevicePermissionsFromCgroupRules(devPermissions, c.HostConfig.DeviceCgroupRules)
			if err != nil {
				return err
			}
		}
```

`coci.HostDevices()` lists every device of the host, and `devPermissions` is replaced by one rule, `Allow: true, Access: "rwm"`, with no type or number: all of them. `--device` options are still processed, but their permissions are ignored with a warning in the daemon's log, and a device at the same path is skipped. The `else` branch is the normal container: each `--device` adds its device and its rule (`DevicesFromPath`), then the `--device-cgroup-rule` rules are appended.

```console runnable
$ docker run --rm --privileged busybox sh -c 'ls -l /dev/hwrng; head -c 4 /dev/hwrng | od -An -tx1'
crw-rw-rw-    1 root     root       10, 183 Oct  5 01:17 /dev/hwrng
 6f 47 ac 7c
```

So `/dev/hwrng` is there and reads, with no `--device`.

```console runnable
$ docker run --rm --privileged busybox sh -c 'mknod /tmp/mem c 1 1; head -c 1 /tmp/mem >/dev/null && echo read /dev/mem'
head: /tmp/mem: Input/output error
```

`/dev/mem` opens too (all capabilities include `SYS_RAWIO`), and only the kernel's own read check stops it, as in *Devices*.

```console runnable
$ docker run --rm --privileged --cap-drop ALL busybox grep CapEff /proc/1/status; docker run --rm --privileged --security-opt no-new-privileges busybox grep NoNewPrivs /proc/1/status
CapEff:	000001ffffffffff
NoNewPrivs:	1
```

`--privileged --cap-drop ALL` still has all 41: `TweakCapabilities` returns every capability for a privileged container before looking at the lists. `--security-opt no-new-privileges` does apply: `NoNewPrivs: 1`.

`docker inspect` of a privileged container shows `HostConfig.Privileged` `true` and a `SecurityOpt` of `["label=disable"]` that nobody wrote: the daemon adds it, the SELinux part of the list. The *Compose* section below shows it.

> [!WARNING]
> "A container with `--privileged` is not a securely sandboxed process. Containers in this mode can get a root shell on the host and take control over the system" (from the docs). It's how this course's own sandbox runs Docker inside Docker, and it's the reason the sandbox is a throwaway machine.

"If your container requires escalated privileges, you should prefer to explicitly grant the necessary permissions, for example by adding individual kernel capabilities with `--cap-add`" (from the docs). The usual replacements:

| You wanted `--privileged` for | Grant instead |
|---|---|
| Changing the container's interfaces, routes or firewall | `--cap-add NET_ADMIN` |
| Mounting a filesystem | `--cap-add SYS_ADMIN`, or a volume, bind mount or `--tmpfs` made by Docker |
| One device | `--device /dev/NAME`, with `:r` if reading is enough |
| A FUSE filesystem | `--cap-add SYS_ADMIN --device /dev/fuse` |
| Devices that appear later (USB, GPUs) | `--device-cgroup-rule` and a bind mount of the folder |
| Debugging with `strace` or `gdb` | `--cap-add SYS_PTRACE` |
| Running Docker inside a container | nothing narrower in general: it's the use case the docs name for `--privileged` |

## no-new-privileges

A process can gain privileges in two ways at `execve`: a **set-user-ID** (or set-group-ID) program runs with its owner's identity, and a program with **file capabilities** gets them. `--security-opt no-new-privileges` sets the kernel's `no_new_privs` flag on the container's first process; every process started from it inherits it, and the kernel then ignores both. "This means that commands that raise privileges such as `su` or `sudo` no longer work" (from the docs).

### Without it

```console runnable
$ docker run --rm --user app capdemo:1 sh -c 'sudo id; sudo grep CapEff /proc/self/status'
uid=0(root) gid=0(root) groups=0(root),1(bin),2(daemon),3(sys),4(adm),6(disk),10(wheel),11(floppy),20(dialout),26(tape),27(video)
CapEff:	00000000a80425fb
```

User `app` ran `sudo id`: `uid=0(root)`, with the full default set in effect, `a80425fb`. `sudo` is set-user-ID root, so it runs as root and gets the bounding set, as the man page says for root. A non-root user in a default container is one setuid program away from the fourteen capabilities.

```console runnable
$ docker run --rm --user app --cap-drop ALL capdemo:1 sudo id; echo "exit $?"
sudo: unable to change to root gid: Operation not permitted
sudo: error initializing audit plugin sudoers_audit
exit 1
```

`--cap-drop ALL` alone already breaks `sudo`: it becomes UID 0 with an empty bounding set, so it gets no capabilities, and its first privileged call, changing to the root group, fails: `unable to change to root gid: Operation not permitted`.

### With it

```console runnable
$ docker run --rm --user app --security-opt no-new-privileges capdemo:1 sh -c 'grep NoNewPrivs /proc/self/status; sudo id; echo sudo=$?; /opt/raw/busybox arping -c 1 -w 2 -I eth0 172.17.0.1; echo arping=$?'
NoNewPrivs:	1
sudo: The "no new privileges" flag is set, which prevents sudo from running as root.
sudo: If sudo is running in a container, you may need to adjust the container configuration to disable the flag.
sudo=1
arping: socket(AF_PACKET,2,0): Operation not permitted
arping=1
```

`NoNewPrivs: 1`. `sudo` says it plainly: `The "no new privileges" flag is set, which prevents sudo from running as root.` And the file capabilities of `/opt/raw/busybox` were ignored: `arping` fails, though the same command worked without the flag in *File capabilities*. The program still runs; it just gets nothing.

```console runnable
$ docker run --rm --security-opt no-new-privileges capdemo:1 sh -c 'grep -E "NoNewPrivs|CapEff" /proc/self/status; id'
CapEff:	00000000a80425fb
NoNewPrivs:	1
uid=0(root) gid=0(root) groups=0(root),0(root),1(bin),2(daemon),3(sys),4(adm),6(disk),10(wheel),11(floppy),20(dialout),26(tape),27(video)
```

For root, nothing changes: still the fourteen (`a80425fb`). `no-new-privileges` stops **gaining**; it doesn't remove what a process has. That's why it goes with `--cap-drop ALL` and a non-root user.

The docs add that it "also causes any seccomp filters to be applied later, after privileges have been dropped which may mean you can have a more restrictive set of filters" (from the docs).

### Writing the option

```console runnable
$ docker run --rm --security-opt no-new-privileges=true busybox grep NoNewPrivs /proc/1/status; docker run --rm --security-opt no-new-privileges=false busybox grep NoNewPrivs /proc/1/status; docker run --rm --security-opt no-new-privileges=maybe busybox true
NoNewPrivs:	1
NoNewPrivs:	0
docker: Error response from daemon: invalid --security-opt 2: "no-new-privileges=maybe"

Run 'docker run --help' for more information
```

`no-new-privileges=true` sets it, `=false` leaves it off, and anything else is refused: `invalid --security-opt 2: "no-new-privileges=maybe"`.

```console runnable
$ docker run --rm --security-opt no-new-privileges:true busybox grep NoNewPrivs /proc/1/status
NoNewPrivs:	1
```

The old colon form, `no-new-privileges:true`, works too, but the daemon logs a deprecation warning for it every time (*Seccomp and security profiles*): write `=`. Without a value, as in `--security-opt no-new-privileges`, it means `true`.

### For every container: the daemon option

The daemon can set the flag on every container. The option goes in `/etc/docker/daemon.json`:

```console runnable
$ docker info -f '{{json .SecurityOptions}}'
["name=seccomp,profile=builtin","name=cgroupns"]
```

Before: the daemon's security options are the built-in seccomp profile and cgroup namespaces.

```console runnable
$ jq '. + {"no-new-privileges": true}' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json && cat /etc/docker/daemon.json
{
  "hosts": [
    "unix:///var/run/docker.sock"
  ],
  "registry-mirrors": [
    "http://mirror:5000"
  ],
  "no-new-privileges": true
}
```

`jq '. + {...}'` adds the key to the file as it is and writes the result to `/tmp/d.json`; `/etc/docker` belongs to root, so `sudo mv` puts it in place. Then the daemon is restarted (on the node: `sudo sandbox-dockerd restart`; on a systemd host: `sudo systemctl restart docker`).

```console runnable
$ docker info -f '{{json .SecurityOptions}}'
["name=seccomp,profile=builtin","name=cgroupns","name=no-new-privileges"]
```

`docker info` lists `name=no-new-privileges`.

```console runnable
$ docker run --rm busybox grep NoNewPrivs /proc/1/status; docker run --rm --security-opt no-new-privileges=false busybox grep NoNewPrivs /proc/1/status
NoNewPrivs:	1
NoNewPrivs:	0
```

A container started without any option has `NoNewPrivs: 1`. The option is only a default: `--security-opt no-new-privileges=false` turns it off for one container.

```console runnable
$ docker run -d --name nnp busybox sleep 1d >/dev/null; docker inspect -f '{{json .HostConfig.SecurityOpt}}' nnp
null
{
  "hosts": ["unix:///var/run/docker.sock"],
  "registry-mirrors": ["http://mirror:5000"]
}
```

`HostConfig.SecurityOpt` is `null`: the flag came from the daemon's configuration, not from the container's options, so `docker inspect` doesn't show it. `/proc/PID/status` does.

```console runnable
$ docker run --rm busybox grep NoNewPrivs /proc/1/status
NoNewPrivs:	0
```

Back on the original `daemon.json` (restored with `sudo sandbox-dockerd config-reset` and a restart), new containers start with `NoNewPrivs: 0` again.

## Compose

```console runnable
$ cd ~/capcompose && cat compose.yaml && docker compose up -d 2>&1 | grep -v -i pull
services:
  app:
    image: busybox
    command: sleep 1d
    user: "1000"
    cap_drop: [ALL]
    cap_add: [NET_BIND_SERVICE]
    security_opt:
      - no-new-privileges=true
  tools:
    image: busybox
    command: sleep 1d
    privileged: true
 Network capcompose_default Creating
 Network capcompose_default Creating
 Network capcompose_default Created
 Network capcompose_default Created
 Container capcompose-tools-1 Creating
 Container capcompose-app-1 Creating
 Container capcompose-tools-1 Created
 Container capcompose-app-1 Created
 Container capcompose-app-1 Starting
 Container capcompose-tools-1 Starting
 Container capcompose-app-1 Started
 Container capcompose-tools-1 Started
```

`cap_drop` and `cap_add` take lists, as in `[ALL]`; `security_opt` takes the same strings as `--security-opt`; `privileged: true` is `--privileged`. `user: "1000"` is quoted so YAML keeps it a string.

```console runnable
$ cd ~/capcompose && docker compose config | sed -n '/^services:/,/^networks:/p'
services:
  app:
    cap_add:
      - NET_BIND_SERVICE
    cap_drop:
      - ALL
    command:
      - sleep
      - 1d
    image: busybox
    networks:
      default: null
    security_opt:
      - no-new-privileges=true
    user: "1000"
  tools:
    command:
      - sleep
      - 1d
    image: busybox
    networks:
      default: null
    privileged: true
networks:
```

`docker compose config` prints the model with each list in block form.

```console runnable
$ cd ~/capcompose && docker compose exec app grep -E '^(CapBnd|NoNewPrivs)' /proc/1/status; docker compose exec tools grep CapEff /proc/1/status; docker inspect -f '{{.Name}} add={{json .HostConfig.CapAdd}} drop={{json .HostConfig.CapDrop}} opt={{json .HostConfig.SecurityOpt}} priv={{.HostConfig.Privileged}}' $(docker compose ps -q)
CapBnd:	0000000000000400
NoNewPrivs:	1
CapEff:	000001ffffffffff
/capcompose-app-1 add=["CAP_NET_BIND_SERVICE"] drop=["ALL"] opt=["no-new-privileges=true"] priv=false
/capcompose-tools-1 add=null drop=null opt=["label=disable"] priv=true
```

`app`: the bounding set is `400`, `NET_BIND_SERVICE` only, and `NoNewPrivs: 1`; `CapEff` would be empty, since `app` runs as user 1000. `tools`: all 41. In `docker inspect`, `app` has `CAP_NET_BIND_SERVICE` (normalized), `ALL` and the security option as written; `tools` is privileged with the daemon's `label=disable`.

```console runnable
$ cd ~/capcompose && docker compose down 2>&1 | tail -1
 Network capcompose_default Removed
```

## Choosing a set

1. Start from `--cap-drop ALL`, a non-root user (*Running as non-root*) and `--security-opt no-new-privileges=true`.
2. Run the program. When something fails with `Operation not permitted`, find the one capability for that operation (the tables above, or `capabilities(7)`), and add it.
3. Check the result in `/proc/1/status` with `caps.py`, and in `docker inspect`'s `CapAdd` and `CapDrop`.
4. For a device, `--device` with the fewest letters; for a non-root program that needs a capability, a file capability in the image.
5. `--privileged` only for what really is a second Docker or a hardware tool, on a machine you'd accept losing.

```quiz
id: nonroot-add
question: A container runs as user 1000 with `--cap-add NET_ADMIN`, and `ip link add dummy0 type dummy` fails with `Operation not permitted`. Why?
options:
  - NET_ADMIN isn't enough for creating interfaces
  - text: A non-root user's permitted and effective sets are emptied when it starts a program; `--cap-add` only reached the bounding set
    correct: true
  - The default seccomp profile blocks netlink
  - "`--cap-add` needs the `CAP_` prefix"
explain: "`/proc/1/status` shows it: CapBnd has fifteen, CapEff has none. Run the command as root with the capability, or give the program a file capability."
```

```quiz
id: port-80
question: In a default container on the bridge network, user 1000 with `--cap-drop ALL` listens on port 80 without an error. Why?
options:
  - Docker publishes port 80 for it
  - text: Docker sets `net.ipv4.ip_unprivileged_port_start` to 0 in the container's network namespace, so no port needs NET_BIND_SERVICE
    correct: true
  - Ports below 1024 are only restricted on the host
  - "`--cap-drop ALL` doesn't drop NET_BIND_SERVICE"
explain: "With `--sysctl net.ipv4.ip_unprivileged_port_start=1024` the same bind fails, unless the process has NET_BIND_SERVICE in effect."
```

```quiz
id: privileged-drop
question: What does `docker run --privileged --cap-drop ALL busybox` get?
options:
  - No capabilities, but all devices
  - The default fourteen
  - text: Every capability; the drop is ignored
    correct: true
  - An error, the two flags conflict
explain: "TweakCapabilities returns every capability for a privileged container before it reads CapAdd and CapDrop. CapEff is 1ffffffffff."
```

```quiz
id: device-number
question: A container has `--device /dev/hwrng:/dev/rng:r`. Root runs `mknod /tmp/x c 10 183` (the same numbers). Can it read `/tmp/x`?
options:
  - text: Yes, the device cgroup rule is for the device number, not the path
    correct: true
  - No, only `/dev/rng` is allowed
  - No, `mknod` fails without `m`
  - Only with `--privileged`
explain: "The rule added is `c 10:183 r`. Any node with those numbers reads; `mknod` itself works because creating the node is MKNOD plus the default rules, and opening it is what `r` allows."
```

```quiz
id: nnp-root
question: A container runs as root with `--security-opt no-new-privileges=true`. What happens to its default capabilities?
options:
  - They're all removed
  - Only the dangerous ones are removed
  - text: Nothing; it keeps the fourteen, and only gaining more through setuid programs or file capabilities is blocked
    correct: true
  - The container doesn't start
explain: "CapEff stays a80425fb with NoNewPrivs 1. Combine the flag with `--cap-drop ALL` and a non-root user."
```

```quiz
id: mount-fails
question: Why does `mount -t tmpfs none /mnt` fail inside a default container, even as root?
options:
  - The image has no /mnt
  - text: Mounting needs `SYS_ADMIN`, which isn't in the default set, and the seccomp profile only allows `mount` with it
    correct: true
  - tmpfs isn't supported in containers
  - Only `--privileged` can ever mount
explain: "`--cap-add SYS_ADMIN` makes it work, and allows much more. For a tmpfs, Docker's own `--tmpfs` needs no capability at all."
```

```quiz
id: privileged-why
question: A tool's documentation says "run with --privileged". What should you do first?
options:
  - Run it; the documentation says so
  - text: Find out which capability or device it really needs, and grant only that
    correct: true
  - Run it as non-root with --privileged
  - Add every capability with --cap-add ALL instead
explain: "--privileged also turns off seccomp and AppArmor, makes /sys and the cgroup files writable and exposes every device. --cap-add ALL is nearly as broad."
```

```command
id: cap-cmd
question: Run `nginx:alpine` in the background as `web` with every capability dropped except `NET_BIND_SERVICE`, `CHOWN`, `SETUID` and `SETGID`, in that order.
accept:
  - docker run -d --name web --cap-drop ALL --cap-add NET_BIND_SERVICE --cap-add CHOWN --cap-add SETUID --cap-add SETGID nginx:alpine
  - docker run -d --name web --cap-drop=ALL --cap-add=NET_BIND_SERVICE --cap-add=CHOWN --cap-add=SETUID --cap-add=SETGID nginx:alpine
pattern: '^docker (container )?run -d --name[ =]web --cap-drop[ =]ALL --cap-add[ =]NET_BIND_SERVICE --cap-add[ =]CHOWN --cap-add[ =]SETUID --cap-add[ =]SETGID nginx:alpine$'
```

```command
id: device-cmd
question: Run `busybox` in the background as `rng` (`sleep 1d`), with the host's `/dev/hwrng` available as `/dev/rng`, for reading only.
accept:
  - docker run -d --name rng --device /dev/hwrng:/dev/rng:r busybox sleep 1d
  - docker run -d --name=rng --device=/dev/hwrng:/dev/rng:r busybox sleep 1d
pattern: '^docker (container )?run -d (--name[ =]rng --device[ =]/dev/hwrng:/dev/rng:r|--device[ =]/dev/hwrng:/dev/rng:r --name[ =]rng) busybox sleep 1d$'
```

```mistakes
- **`--privileged` as a fix for a permission error.** It removes nearly every protection; find the capability or device instead.
- **Keeping the default fourteen** when the program needs none of them.
- **`--cap-add` for a non-root user.** It only reaches the bounding set; the process still has nothing in effect.
- **Adding `SYS_ADMIN`**, the overloaded capability, for one mount; Docker's volumes and `--tmpfs` need none.
- **Adding `SYS_TIME`, `SYS_MODULE` or `SYS_BOOT`.** The clock and the kernel are shared with the host.
- **Expecting `--privileged --cap-drop ...` to drop anything.** Privileged mode ignores the lists.
- **Expecting `:r` to make `/dev/zero` read-only.** The default rules already allow it; permissions only add.
- **Forgetting `no-new-privileges`** when the image has `sudo`, `su` or other setuid programs.
- **`docker exec --privileged` on a locked-down container.** It gives that process every capability.
- **Trying `docker update --cap-add`.** Capabilities are fixed at creation; recreate the container.
```

## Practice

```task
id: locked
title: No capabilities, no escalation
goal: |
  Run `alpine:3.22` in the background as `locked` (`sleep 1d`) with **all** capabilities dropped and privilege escalation disabled.
checks:
  - name: No effective capabilities, and no new privileges
    run: docker exec locked grep -E '^(CapEff|NoNewPrivs):' /proc/1/status
    match: 'CapEff:\s+0000000000000000\nNoNewPrivs:\s+1'
  - name: The bounding set is empty too
    run: docker exec locked grep CapBnd /proc/1/status
    match: 'CapBnd:\s+0000000000000000'
solution: |
  docker run -d --name locked --cap-drop ALL --security-opt no-new-privileges=true alpine:3.22 sleep 1d
```

```task
id: chowner
title: Exactly one capability
goal: |
  Run `alpine:3.22` in the background as `chowner` (`sleep 1d`) with all capabilities dropped except `CHOWN`, and use it to change the owner of `/tmp` inside the container to `nobody`.
checks:
  - name: Only CHOWN was added, after dropping ALL
    run: docker inspect -f '{{json .HostConfig.CapAdd}} {{json .HostConfig.CapDrop}}' chowner
    match: '\["CAP_CHOWN"\] \["ALL"\]'
  - name: CHOWN is the only effective capability
    run: docker exec chowner grep CapEff /proc/1/status
    match: 'CapEff:\s+0000000000000001'
  - name: /tmp belongs to nobody
    run: docker exec chowner stat -c %U /tmp
    expect: nobody
solution: |
  docker run -d --name chowner --cap-drop ALL --cap-add CHOWN alpine:3.22 sleep 1d
  docker exec chowner chown nobody /tmp
```

```task
id: web80
title: Port 80 the strict way
goal: |
  Run `busybox` in the background as `web80`, serving HTTP on port 80 inside the container with `httpd -f -p 80`. Set the container's `net.ipv4.ip_unprivileged_port_start` back to the kernel's 1024, and drop every capability except the one the server needs to bind port 80.
hints:
  - "`--sysctl net.ipv4.ip_unprivileged_port_start=1024` sets the threshold for this container only."
  - "With `--cap-drop ALL` alone, `docker logs web80` says `httpd: bind: Permission denied`."
checks:
  - name: The threshold is 1024 in the container
    run: docker exec web80 cat /proc/sys/net/ipv4/ip_unprivileged_port_start
    expect: "1024"
  - name: NET_BIND_SERVICE is the only effective capability
    run: docker exec web80 grep CapEff /proc/1/status
    match: 'CapEff:\s+0000000000000400'
  - name: httpd listens on port 80
    run: docker exec web80 netstat -ltn | grep -c ':80 '
    expect: "1"
    within: 10
solution: |
  docker run -d --name web80 --cap-drop ALL --cap-add NET_BIND_SERVICE --sysctl net.ipv4.ip_unprivileged_port_start=1024 busybox httpd -f -p 80
```

```task
id: rng-read
title: One device, read-only
goal: |
  Run `busybox` in the background as `rng` (`sleep 1d`) with the node's hardware random number generator, `/dev/hwrng`, available inside as `/dev/rng`, readable but not writable, and with no other change to the defaults.
checks:
  - name: The device is mapped with read permission only
    run: docker inspect -f '{{range .HostConfig.Devices}}{{.PathOnHost}} {{.PathInContainer}} {{.CgroupPermissions}}{{end}}' rng
    expect: /dev/hwrng /dev/rng r
  - name: It reads
    run: docker exec rng sh -c 'head -c 4 /dev/rng | wc -c'
    expect: "4"
  - name: Writing is refused by the device cgroup
    run: docker exec rng sh -c 'echo x > /dev/rng' 2>&1
    match: '.*Operation not permitted'
  - name: Not privileged
    run: docker inspect -f '{{.HostConfig.Privileged}}' rng
    expect: "false"
solution: |
  docker run -d --name rng --device /dev/hwrng:/dev/rng:r busybox sleep 1d
```

```exercise
id: pinger
title: The least privilege for ping
prompt: |
  Write `pinger.sh`, which replaces any container named `pinger` with a new one from `busybox` running `sleep 1d`, from which the image's `ping` works, with **the smallest possible capability set** and privilege escalation disabled.

  The checker runs the script, reads the capabilities, and pings from inside.
file: /home/learner/lab/m10/pinger.sh
lang: shell
starter: |
  #!/bin/sh
  docker rm -f pinger >/dev/null 2>&1
lint:
  - name: Drops every capability first
    match: '--cap-drop[ =]ALL'
checks:
  - name: The script starts pinger
    run: sh /home/learner/lab/m10/pinger.sh >/dev/null 2>&1; docker inspect -f '{{.State.Running}}' pinger
    expect: "true"
  - name: Only NET_RAW is effective, and no new privileges
    run: docker exec pinger grep -E '^(CapEff|NoNewPrivs):' /proc/1/status
    match: 'CapEff:\s+0000000000002000\nNoNewPrivs:\s+1'
  - name: ping works
    run: docker exec pinger ping -c1 -W1 127.0.0.1 >/dev/null 2>&1 && echo pong
    expect: pong
solution: |
  #!/bin/sh
  docker rm -f pinger >/dev/null 2>&1
  docker run -d --name pinger --cap-drop ALL --cap-add NET_RAW --security-opt no-new-privileges=true busybox sleep 1d
```
