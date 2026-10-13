---
id: dns-and-hosts
title: DNS, hostnames, and hosts entries
summary: "Inside a container, three small files decide how names work: /etc/hostname, /etc/hosts and /etc/resolv.conf. See where Docker writes them and when it writes them again, what each network mode puts in them, and every setting that changes them: --hostname, --domainname, --uts, --add-host with host-gateway, --dns, --dns-search and --dns-option, the daemon's defaults, Compose's keys and docker build."
minutes: 40
objectives:
  - Find the three files Docker generates for a container, where they live on the host, and when Docker writes them again
  - Set a container's hostname and domain name, and predict how the container and other containers use them
  - Add hosts entries with `--add-host`, in every accepted form, and reach the Docker host through `host-gateway`
  - Predict a container's `resolv.conf` on the default bridge, a user-defined network, the host network and none
  - Change DNS servers, search domains and resolver options per container and in daemon.json, and know how the two combine
  - Know which edits made inside a container survive, and how to supply your own files instead
  - Use the same settings in Compose and in `docker build`
sources:
  - title: "Networking overview: IP address and hostname"
    url: https://docs.docker.com/engine/network/#ip-address-and-hostname
  - title: "Networking overview: DNS services"
    url: https://docs.docker.com/engine/network/#dns-services
  - title: "docker container run: --add-host"
    url: https://docs.docker.com/reference/cli/docker/container/run/#add-host
  - title: "docker container run: --uts"
    url: https://docs.docker.com/reference/cli/docker/container/run/#uts
  - title: "dockerd: Configure host gateway IP"
    url: https://docs.docker.com/reference/cli/dockerd/#configure-host-gateway-ip
  - title: "dockerd: Daemon DNS options"
    url: https://docs.docker.com/reference/cli/dockerd/#daemon-dns-options
  - title: "Compose file: extra_hosts"
    url: https://docs.docker.com/reference/compose-file/services/#extra_hosts
  - title: "Compose file: dns, dns_opt, dns_search, domainname and hostname"
    url: https://docs.docker.com/reference/compose-file/services/#dns
resources:
  - title: "resolv.conf(5) manual page"
    url: https://man7.org/linux/man-pages/man5/resolv.conf.5.html
    kind: reference
    note: "What nameserver, search and options (ndots, timeout, attempts, rotate, edns0) mean to the resolver inside the container."
  - title: "hosts(5) manual page"
    url: https://man7.org/linux/man-pages/man5/hosts.5.html
    kind: reference
    note: "The format of /etc/hosts: an address, a canonical name, then aliases."
  - title: "Moby docker-v29.8.1: daemon/libnetwork/sandbox_dns_unix.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/libnetwork/sandbox_dns_unix.go
    kind: reference
    note: "How the container's hosts and resolv.conf files are built, updated when networks change, and left alone once edited."
  - title: "Moby docker-v29.8.1: daemon/libnetwork/internal/resolvconf/resolvconf.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/libnetwork/internal/resolvconf/resolvconf.go
    kind: reference
    note: "The legacy and internal-resolver transforms, the fallback nameservers and the comments at the end of the file."
  - title: "Moby docker-v29.8.1: daemon/container_operations.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/container_operations.go
    kind: reference
    note: "buildSandboxOptions (DNS settings, extra hosts, host-gateway) and buildEndpointDNSNames (the names other containers can use)."
  - title: "Docker CLI v29.8.1: opts/hosts.go"
    url: https://github.com/docker/cli/blob/v29.8.1/opts/hosts.go
    kind: reference
    note: "ValidateExtraHost: the = and : separators, brackets and the host-gateway value."
---

## Three files Docker writes

Every container gets three files that Docker generates: `/etc/hostname`, `/etc/hosts` and `/etc/resolv.conf`. Start a container on a user-defined network and read them:

```console runnable
$ docker network create appnet
9310833ec2fb9bb6a317a0f8a38266b7d5f65d9024da96f3db06b3752340cff8
$ docker run -d --name dn-web --network appnet alpine:3.22 sleep 1d
879cceddf3b65fad67502dc68aca217e50aa845224ef9f3c119504dec7c6cc3c
$ docker exec dn-web cat /etc/hostname
879cceddf3b6
$ docker exec dn-web cat /etc/hosts
127.0.0.1	localhost
::1	localhost ip6-localhost ip6-loopback
fe00::	ip6-localnet
ff00::	ip6-mcastprefix
ff02::1	ip6-allnodes
ff02::2	ip6-allrouters
172.18.0.2	879cceddf3b6
```

- `/etc/hostname` holds one line: the container's hostname. No `--hostname` was given, so it's the first 12 characters of the container ID.
- `/etc/hosts` starts with `localhost` on `127.0.0.1`, then five IPv6 lines (`::1` is `localhost` too; the other four are standard IPv6 names). The last line maps the container's address on `appnet`, `172.18.0.2`, to its hostname. Each line is an address, a tab, and one or more names.

```console runnable
$ docker exec dn-web cat /etc/resolv.conf
# Generated by Docker Engine.
# This file can be edited; Docker Engine will not make further changes once it
# has been modified.

nameserver 127.0.0.11
options ndots:0

# Based on host file: '/etc/resolv.conf' (internal resolver)
# ExtServers: [host(127.0.0.11)]
# Overrides: []
# Option ndots from: host
```

Line by line:

| Line | Meaning |
| --- | --- |
| `# Generated by Docker Engine.` and the next two | A header. *Editing the files* below shows what "will not make further changes" really means. |
| `nameserver 127.0.0.11` | The only DNS server the container uses: Docker's embedded DNS server, which answers container names on `appnet`. |
| `options ndots:0` | Resolver options. `ndots:0` means that every name is first tried as it is, before any search domain. |
| `# Based on host file: '/etc/resolv.conf' (internal resolver)` | The file Docker started from (the host's own `/etc/resolv.conf`) and what it did to it: swapped the servers for the internal resolver. |
| `# ExtServers: [host(127.0.0.11)]` | Where the embedded server forwards names it doesn't know. `host(...)` means that address is used from the **host's** network namespace, not the container's. |
| `# Overrides: []` | Which lists came from `--dns`, `--dns-search`, `--dns-option` or the daemon's configuration. None here. |
| `# Option ndots from: host` | Where `ndots` came from: the host's file had it. |

This lab's Docker host is itself a container on a Docker Desktop network, so the host's own `resolv.conf` says `nameserver 127.0.0.11` and `options ndots:0`. That explains the `host(127.0.0.11)` and the `ndots from: host`. On a typical Linux server, `ExtServers` shows the servers the host got from its network, and Docker adds `ndots:0` itself (`from: internal`), as a later example shows. *Inside the embedded DNS server* in [[advanced-networking]] follows a query through the embedded server.

### Where the files come from

They are bind mounts of single files, not files from the image:

```console runnable
$ docker exec dn-web grep -E ' /etc/(hostname|hosts|resolv.conf) ' /proc/self/mountinfo
365 356 254:1 /docker/volumes/c9d5c1de2161bbd04c951949b96a7ea2100882523535dcd4cc7f058b809fcbcc/_data/containers/879cceddf3b65fad67502dc68aca217e50aa845224ef9f3c119504dec7c6cc3c/hostname /etc/hostname rw,relatime - ext4 /dev/vda1 rw,discard
366 356 254:1 /docker/volumes/c9d5c1de2161bbd04c951949b96a7ea2100882523535dcd4cc7f058b809fcbcc/_data/containers/879cceddf3b65fad67502dc68aca217e50aa845224ef9f3c119504dec7c6cc3c/hosts /etc/hosts rw,relatime - ext4 /dev/vda1 rw,discard
367 356 254:1 /docker/volumes/c9d5c1de2161bbd04c951949b96a7ea2100882523535dcd4cc7f058b809fcbcc/_data/containers/879cceddf3b65fad67502dc68aca217e50aa845224ef9f3c119504dec7c6cc3c/resolv.conf /etc/resolv.conf rw,relatime - ext4 /dev/vda1 rw,discard
```

Each line is one mount: two IDs, the device (`254:1`), the path of the source inside that device's filesystem, the mount point in the container, and the options (`rw`). In this lab the Engine's `/var/lib/docker` is itself a volume on the Docker Desktop VM's disk, which is why the source path starts with `/docker/volumes/.../_data`. The rest, `containers/<ID>/hostname`, is the part to recognize. `docker inspect` gives the paths as the Engine sees them. The folder is root's, so `ls` runs with `sudo`:

```console runnable
$ docker inspect -f '{{.HostnamePath}}{{println}}{{.HostsPath}}{{println}}{{.ResolvConfPath}}' dn-web
/var/lib/docker/containers/879cceddf3b65fad67502dc68aca217e50aa845224ef9f3c119504dec7c6cc3c/hostname
/var/lib/docker/containers/879cceddf3b65fad67502dc68aca217e50aa845224ef9f3c119504dec7c6cc3c/hosts
/var/lib/docker/containers/879cceddf3b65fad67502dc68aca217e50aa845224ef9f3c119504dec7c6cc3c/resolv.conf
$ sudo ls -l /var/lib/docker/containers/$(docker inspect -f '{{.Id}}' dn-web)
total 32
-rw-r----- 1 root root    0 Sep 30 17:28 879cceddf3b65fad67502dc68aca217e50aa845224ef9f3c119504dec7c6cc3c-json.log
drwx------ 2 root root 4096 Sep 30 17:28 checkpoints
-rw------- 1 root root 3249 Sep 30 17:28 config.v2.json
-rw------- 1 root root 1481 Sep 30 17:28 hostconfig.json
-rw-r--r-- 1 root root   13 Sep 30 17:28 hostname
-rw-r--r-- 1 root root  172 Sep 30 17:28 hosts
drwx--x--- 2 root root 4096 Sep 30 17:28 mounts
-rw-r--r-- 1 root root  306 Sep 30 17:28 resolv.conf
-rw-r--r-- 1 root root   71 Sep 30 17:28 resolv.conf.hash
```

The container's folder holds its log, its configuration (`config.v2.json`, `hostconfig.json`) and the three generated files: `hostname` (13 bytes: 12 characters and a newline), `hosts` and `resolv.conf`. `resolv.conf.hash` is a checksum Docker uses to notice edits, covered below.

Before the container starts, the paths inside it hold empty placeholders. `docker diff` lists none of them, and a created container shows them as empty files:

```console runnable
$ docker diff dn-web
$ docker create --name dn-img alpine:3.22
2cb2dd312ec0f212ae034eb5544d806a540b9cf240c41c1c4173a12eabaa1463
$ docker cp dn-img:/etc/hosts - | tar -tv; docker cp dn-img:/etc/hostname - | tar -tv
-rwxr-xr-x 0/0               0 2026-09-30 17:28 hosts
-rwxr-xr-x 0/0               0 2026-09-30 17:28 hostname
$ docker cp dn-web:/etc/hosts - | tar -xO | tail -1
172.18.0.2	879cceddf3b6
```

The placeholders come from Docker's **init layer**, a read-only layer between the image and the container's writable layer (from the source, `daemon/initlayer/setup_unix.go`):

```go
	for pth, typ := range map[string]string{
		"/dev/pts":         "dir",
		"/dev/shm":         "dir",
		"/proc":            "dir",
		"/sys":             "dir",
		"/.dockerenv":      "file",
		"/etc/resolv.conf": "file",
		"/etc/hosts":       "file",
		"/etc/hostname":    "file",
		"/dev/console":     "file",
		"/etc/mtab":        "/proc/mounts",
	} {
```

```go
				case "file":
					f, err := os.OpenFile(filepath.Join(initLayer, pth), os.O_CREATE, 0o755)
					if err != nil {
						return err
					}
					f.Chown(uid, gid)
					f.Close()
```

Files are created empty with mode `0755`, which matches the `-rwxr-xr-x` and size 0 in the `tar -tv` listing; Alpine's own `/etc/hosts`, which has content, is hidden under it. When the container starts, Docker mounts its generated files over the placeholders. `docker diff` compares only the writable layer, so it shows none of this, and `docker cp` on the running container reads the mounted file.

## The hostname

Without `--hostname`, the hostname is the short container ID. The docs say it "defaults to be the container's ID" (from the docs); it's the first 12 characters:

```console runnable
$ docker run -d --name dn-a alpine:3.22 sleep 1d
5bd491f16a9f6ace8fd87c16f8000ff6392bf5e8bf4bf6ee4e8e0ecdd4911fa8
$ docker exec dn-a hostname; docker inspect -f '{{.Config.Hostname}} {{.Id}}' dn-a
5bd491f16a9f
5bd491f16a9f 5bd491f16a9f6ace8fd87c16f8000ff6392bf5e8bf4bf6ee4e8e0ecdd4911fa8
```

`Config.Hostname` stores the value Docker chose. `--hostname` (short `-h`) sets it:

```console runnable
$ docker run --rm --hostname web01 alpine:3.22 sh -c 'hostname; cat /etc/hostname; uname -n; tail -1 /etc/hosts'
web01
web01
web01
172.17.0.3	web01
```

Three places agree: the kernel's hostname (`hostname`, `uname -n`), `/etc/hostname`, and the container's own line in `/etc/hosts`. This container is on the default bridge, so its address is `172.17.0.3`.

### Domain names

`--domainname` sets the kernel's domain name (the NIS domain name) and puts the full name in the hosts line:

```console runnable
$ docker run --rm --hostname web01 --domainname example.test alpine:3.22 sh -c 'hostname; hostname -f; cat /proc/sys/kernel/domainname; tail -1 /etc/hosts'
web01
web01.example.test
example.test
172.17.0.3	web01.example.test web01
```

- `hostname` is still `web01`.
- `hostname -f` looks the name up in `/etc/hosts` and prints the full name, `web01.example.test`.
- `/proc/sys/kernel/domainname` holds `example.test`.
- The hosts line lists the full name first and the short name after it.

A dotted `--hostname` does the same to the hosts line, without setting the domain name:

```console runnable
$ docker run --rm --hostname web01.corp.test alpine:3.22 sh -c 'hostname; hostname -s; cat /proc/sys/kernel/domainname; tail -1 /etc/hosts'
web01.corp.test
web01
(none)
172.17.0.3	web01.corp.test web01
$ docker run --rm --hostname web01.corp.test --domainname example.test alpine:3.22 sh -c 'hostname; tail -1 /etc/hosts'
web01.corp.test
172.17.0.3	web01.corp.test.example.test web01
```

`hostname` prints all of `web01.corp.test`, and `hostname -s` the part before the first dot. The kernel's domain name stays `(none)`. Giving both flags joins them: `web01.corp.test.example.test`. The hosts line is built like this (from the source, `daemon/libnetwork/sandbox_dns_unix.go`):

```go
func (sb *Sandbox) makeHostsRecs(ifaceIPs []netip.Addr) []etchosts.Record {
	if len(ifaceIPs) == 0 {
		return nil
	}

	// User might have provided a FQDN in hostname or split it across hostname
	// and domainname.  We want the FQDN and the bare hostname.
	hosts := sb.config.hostName
	if sb.config.domainName != "" {
		hosts += "." + sb.config.domainName
	}

	if hn, _, ok := strings.Cut(hosts, "."); ok {
		hosts += " " + hn
	}

	var recs []etchosts.Record
	for _, ip := range ifaceIPs {
		recs = append(recs, etchosts.Record{Hosts: hosts, IP: ip})
	}
	return recs
}
```

The hostname, plus `.` and the domain name if there is one, then the part before the first dot as a second name, on one line per address the container has.

### What Docker accepts

```console runnable
$ docker run --rm --hostname 'bad_name!' alpine:3.22 hostname; echo rc=$?
bad_name!
rc=0
$ docker run --rm --hostname $(printf 'h%.0s' $(seq 64)) alpine:3.22 sh -c 'hostname | wc -c'; echo rc=$?
65
rc=0
$ docker run --rm --hostname $(printf 'h%.0s' $(seq 65)) alpine:3.22 true; echo rc=$?
docker: Error response from daemon: hostname "hhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhh" is too long (maximum 64 bytes)

Run 'docker run --help' for more information
rc=125
$ docker run --rm --hostname -web alpine:3.22 hostname; echo rc=$?
-web
rc=0
```

- `bad_name!` and `-web` aren't valid DNS names, and Docker takes them anyway. Other programs may not: keep to letters, digits and `-`, and don't start with `-`.
- The `printf` builds a name of 64 or 65 `h`s. 64 works (`wc -c` counts 65 with the newline); 65 is refused. The limit is the kernel's (from the source, `daemon/daemon_unix.go`):

```go
// maxHostnameLen is the maximum length (in bytes) of a container hostname on
// Linux, as defined by HOST_NAME_MAX (include/uapi/linux/limits.h).
const maxHostnameLen = 64

// verifyPlatformContainerSettings performs platform-specific validation of the
// hostconfig and config structures.
func verifyPlatformContainerSettings(daemon *Daemon, daemonCfg *configStore, hostConfig *containertypes.HostConfig, config *containertypes.Config, update bool) (warnings []string, _ error) {
	if runtime.GOOS == "linux" && config != nil && len(config.Hostname) > maxHostnameLen {
		return warnings, errors.Errorf("hostname %q is too long (maximum %d bytes)", config.Hostname, maxHostnameLen)
	}
```

### Changing it from inside

```console runnable
$ docker run --rm alpine:3.22 hostname renamed; echo rc=$?
hostname: sethostname: Operation not permitted
rc=1
$ docker run --rm --cap-add SYS_ADMIN alpine:3.22 sh -c 'hostname renamed; hostname; cat /etc/hostname'
renamed
af86bffb9123
```

Setting the hostname needs `CAP_SYS_ADMIN`, which containers don't have by default. With it, the kernel's name changes to `renamed`, but `/etc/hostname` still holds the ID: Docker wrote that file, and nothing updates it.

### The host network and --uts host

A container on the host network gets the host's name and a copy of the host's `/etc/hosts`:

```console runnable
$ hostname; docker run --rm --network host alpine:3.22 sh -c 'hostname; cat /etc/hostname; cat /etc/hosts'
node1
node1
node1
127.0.0.1	localhost
::1	localhost ip6-localhost ip6-loopback
fe00::	ip6-localnet
ff00::	ip6-mcastprefix
ff02::1	ip6-allnodes
ff02::2	ip6-allrouters
172.19.0.3	node1
$ docker run --rm --network host --hostname hostnet alpine:3.22 sh -c 'hostname; tail -1 /etc/hosts'; echo rc=$?
hostnet
172.19.0.3	node1
rc=0
$ docker run --rm --network host --add-host extra:10.9.9.9 alpine:3.22 cat /etc/hosts
127.0.0.1	localhost
::1	localhost ip6-localhost ip6-loopback
fe00::	ip6-localnet
ff00::	ip6-mcastprefix
ff02::1	ip6-allnodes
ff02::2	ip6-allrouters
10.9.9.9	extra
```

- The first `node1` is the host's own `hostname`. The container prints `node1` twice, and its `/etc/hosts` is the host's, ending with the host's `172.19.0.3 node1` line.
- `--hostname` works with `--network host`, because "all containers, including those with `--network=host`, have their own UTS namespace" (from the reference), the kernel namespace that holds the hostname. The name becomes `hostnet`, but the hosts file is still the host's copy, with no line for `hostnet`.
- With `--add-host`, the file is **no longer the host's copy**: it's Docker's default lines plus the extra one, and `node1` is gone. The source explains why:

```go
	// This is for the host mode networking. If extra hosts are supplied, even though
	// it's host-networking, the container's hosts file is not based on the host's -
	// so that it's possible to override a hostname that's in the host's hosts file.
	// See analysis of how this came about in:
	// https://github.com/moby/moby/pull/48823#issuecomment-2461777129
	if sb.config.useDefaultSandBox && len(sb.config.extraHosts) == 0 {
		// We are working under the assumption that the origin file option had been properly expressed by the upper layer
		// if not here we are going to error out
		if err := copyFile(sb.config.originHostsPath, sb.config.hostsPath); err != nil && !os.IsNotExist(err) {
			return types.InternalErrorf("could not copy source hosts file %s to %s: %v", sb.config.originHostsPath, sb.config.hostsPath, err)
		}
		return nil
	}
```

*Host, none and container networking* in this module has more on the host network. `--uts host` shares the host's UTS namespace instead:

```console runnable
$ docker run --rm --uts host alpine:3.22 sh -c 'hostname; cat /etc/hostname; tail -1 /etc/hosts'
node1
228452920ea1
172.17.0.3	228452920ea1
$ docker run --rm --uts host --hostname x alpine:3.22 hostname; echo rc=$?
docker: Error response from daemon: conflicting options: hostname and the UTS mode

Run 'docker run --help' for more information
rc=125
$ docker run --rm --uts host --domainname x.test alpine:3.22 hostname; echo rc=$?
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: sysctl "kernel.domainname" is not in a separate kernel namespace

Run 'docker run --help' for more information
rc=125
```

- The kernel says `node1`, but `/etc/hostname` and the hosts line still use the container ID: Docker wrote them as usual.
- `--hostname` is refused by the daemon. The reference says "Docker disallows combining the `--hostname` and `--domainname` flags with `--uts=host`" (from the reference). For `--domainname` the daemon doesn't check: the start fails in runc instead, because the domain name belongs to the UTS namespace, and that one is the host's.

### Other containers can use it too

On a user-defined network, the embedded DNS server answers for a list of names per container:

```console runnable
$ docker run -d --name dn-b --network appnet --hostname web01 alpine:3.22 sleep 1d
0700995d041b13a16e52ebdc2024028b99eb1080af5772f68acdef73becd7514
$ docker inspect -f '{{json .NetworkSettings.Networks.appnet.DNSNames}}' dn-b
["dn-b","0700995d041b","web01"]
$ docker run --rm --network appnet busybox:1.37 nslookup -type=a web01
Server:		127.0.0.11
Address:	127.0.0.11:53

Non-authoritative answer:
Name:	web01
Address: 172.18.0.3
$ docker run --rm --network appnet busybox:1.37 ping -c1 -W1 $(docker inspect -f '{{slice .Id 0 12}}' dn-b) | head -2
PING 0700995d041b (172.18.0.3): 56 data bytes
64 bytes from 172.18.0.3: seq=0 ttl=64 time=0.069 ms
```

`DNSNames` lists the container name, the short ID and the hostname, and they all resolve: `web01` answered `172.18.0.3`, and so did the short ID `0700995d041b` (`slice .Id 0 12` cuts it from the full ID). The list is built here (from the source, `daemon/container_operations.go`):

```go
// buildEndpointDNSNames constructs the list of DNSNames that should be assigned to a given endpoint. The order within
// the returned slice is important as the first entry will be used to generate the PTR records (for IPv4 and v6)
// associated to this endpoint.
func buildEndpointDNSNames(ctr *container.Container, aliases []string) []string {
	var dnsNames []string

	if ctr.Name != "" {
		dnsNames = append(dnsNames, strings.TrimPrefix(ctr.Name, "/"))
	}

	dnsNames = append(dnsNames, aliases...)

	if ctr.ID != "" {
		dnsNames = append(dnsNames, stringid.TruncateID(ctr.ID))
	}

	if ctr.Config.Hostname != "" {
		dnsNames = append(dnsNames, ctr.Config.Hostname)
	}

	return sliceutil.Dedup(dnsNames)
}
```

The name, the aliases, the short ID and the hostname, with duplicates removed. So a hostname is more than the container's own idea of its name: on a user-defined network it's a DNS name like the others, without being an alias. The default bridge has no embedded DNS server, so none of these names work there; *The default bridge network* in this module shows it.

Renaming a container changes its name in DNS at once:

```console runnable
$ docker rename dn-b dn-b2 && docker inspect -f '{{.Config.Hostname}} {{json .NetworkSettings.Networks.appnet.DNSNames}}' dn-b2
web01 ["dn-b2","0700995d041b","web01"]
$ docker run --rm --network appnet busybox:1.37 nslookup -type=a dn-b2 | tail -2
Address: 172.18.0.3
$ docker run --rm --network appnet busybox:1.37 nslookup -type=a dn-b; echo rc=$?
Server:		127.0.0.11
Address:	127.0.0.11:53

Non-authoritative answer:

rc=0
```

`dn-b2` resolves. For `dn-b` there's no `Address` line, although BusyBox's `nslookup` still exits with `0`. `ping` gives a clearer answer (the `network connect` in front was an unrelated step of the lab and doesn't change `dn-b2`'s names on `appnet`):

```console runnable
$ docker network connect othernet dn-b2 2>/dev/null; docker run --rm --network appnet busybox:1.37 ping -c1 -W1 dn-b; echo rc=$?
ping: bad address 'dn-b'
rc=1
```

The hostname stays `web01`: it was set when the container was created. Later in the lab, `Aliases` was still empty while `DNSNames` held all three names (the `docker start` is there because a daemon restart in a later section had stopped the container):

```console runnable
$ docker start dn-b2 >/dev/null; docker inspect -f '{{json .NetworkSettings.Networks.appnet.Aliases}} {{json .NetworkSettings.Networks.appnet.DNSNames}}' dn-b2
null ["dn-b2","0700995d041b","web01"]
```

```quiz
id: hostname-vs-name
question: A container runs with `--name db1 --hostname primary` on the user-defined network appnet. Which names can other containers on appnet use to reach it?
options:
  - "Only `db1`"
  - "Only `primary`"
  - text: "`db1`, `primary` and its 12-character ID"
    correct: true
  - None; only its IP
explain: "The embedded DNS server answers every entry in `DNSNames`: the container name, its aliases, the short ID and the hostname. On the default bridge, none of them resolve."
```

## /etc/hosts and --add-host

`--add-host NAME:IP` adds a line to `/etc/hosts`. It takes `:` or `=`, IPv6 addresses with or without brackets, and the same name more than once:

```console runnable
$ docker run --rm --add-host legacy-db:10.0.0.5 --add-host legacy-db=10.0.0.6 --add-host v6host=[2001:db8::33] --add-host v6colon:2001:db8::34 alpine:3.22 sh -c 'tail -5 /etc/hosts; getent hosts legacy-db'
10.0.0.5	legacy-db
10.0.0.6	legacy-db
2001:db8::33	v6host
2001:db8::34	v6colon
172.17.0.3	94ade0f4a027
10.0.0.5          legacy-db  legacy-db
```

- Each flag is one line, in the order given, after the default lines and before the container's own line.
- The brackets are gone from `v6host`. After the first `:`, the rest is the address, so `v6colon:2001:db8::34` works without brackets.
- `legacy-db` has two lines. A lookup reads the file from the top and stops at the first match: `getent` answered `10.0.0.5`.

The CLI rewrites every form into `NAME:IP` before sending it:

```console runnable
$ docker inspect -f '{{json .HostConfig.ExtraHosts}}' $(docker create --add-host a=10.0.0.5 --add-host b:[2001:db8::33] --add-host c=0:0:0:0:0:0:0:1 alpine:3.22)
["a:10.0.0.5","b:2001:db8::33","c:0:0:0:0:0:0:0:1"]
```

`=` became `:`, the brackets were dropped, and the long IPv6 form was kept as written rather than shortened to `::1`. The CLI's check (from the source, `opts/hosts.go`):

```go
func ValidateExtraHost(val string) (string, error) {
	k, v, ok := strings.Cut(val, "=")
	if !ok {
		// allow for IPv6 addresses in extra hosts by only splitting on first ":"
		k, v, ok = strings.Cut(val, ":")
	}
	// Check that a hostname was given, and that it doesn't contain a ":". (Colon
	// isn't allowed in a hostname, along with many other characters. It's
	// special-cased here because the API server doesn't know about '=' separators in
	// '--add-host'. So, it'll split at the first colon and generate a strange error
	// message.)
	if !ok || k == "" || strings.Contains(k, ":") {
		return "", fmt.Errorf("bad format for add-host: %q", val)
	}
	// Skip IPaddr validation for "host-gateway" string
	if v != hostGatewayName {
		// If the address is enclosed in square brackets, extract it (for IPv6, but
		// permit it for IPv4 as well; we don't know the address family here, but it's
		// unambiguous).
		if len(v) > 2 && v[0] == '[' && v[len(v)-1] == ']' {
			v = v[1 : len(v)-1]
		}
		// ValidateIPAddress returns the address in canonical form (for example,
		// 0:0:0:0:0:0:0:1 -> ::1). But, stick with the original form, to avoid
		// surprising a user who's expecting to see the address they supplied in the
		// output of 'docker inspect' or '/etc/hosts'.
		if _, err := ValidateIPAddress(v); err != nil {
			return "", fmt.Errorf("invalid IP address in add-host: %q", v)
		}
	}
	// This result is passed directly to the API, the daemon doesn't accept the '='
	// separator or an address enclosed in brackets. So, construct something it can
	// understand.
	return k + ":" + v, nil
}
```

As the last comment says, the API itself accepts only `NAME:IP` without brackets. Sent directly, the other forms fail with `400`, and no container is created:

```console runnable
$ curl -s --unix-socket /var/run/docker.sock -H 'Content-Type: application/json' -d '{"Image":"alpine:3.22","HostConfig":{"ExtraHosts":["db=10.0.0.5"]}}' 'http://localhost/containers/create?name=dn-h' -w '\nHTTP %{http_code}\n'
{"message":"bad format for add-host: \"db=10.0.0.5\""}

HTTP 400
$ curl -s --unix-socket /var/run/docker.sock -H 'Content-Type: application/json' -d '{"Image":"alpine:3.22","HostConfig":{"ExtraHosts":["db:[2001:db8::33]"]}}' 'http://localhost/containers/create?name=dn-h' -w '\nHTTP %{http_code}\n'
{"message":"invalid IP address in add-host: \"[2001:db8::33]\""}

HTTP 400
```

The CLI's errors:

```console runnable
$ docker run --rm --add-host nohost alpine:3.22 true; echo rc=$?
invalid argument "nohost" for "--add-host" flag: bad format for add-host: "nohost"

Usage:  docker run [OPTIONS] IMAGE [COMMAND] [ARG...]

Run 'docker run --help' for more information
rc=125
$ docker run --rm --add-host =10.0.0.5 alpine:3.22 true; echo rc=$?
invalid argument "=10.0.0.5" for "--add-host" flag: bad format for add-host: "=10.0.0.5"

Usage:  docker run [OPTIONS] IMAGE [COMMAND] [ARG...]

Run 'docker run --help' for more information
rc=125
$ docker run --rm --add-host db:not-an-ip alpine:3.22 true; echo rc=$?
invalid argument "db:not-an-ip" for "--add-host" flag: invalid IP address in add-host: "not-an-ip"

Usage:  docker run [OPTIONS] IMAGE [COMMAND] [ARG...]

Run 'docker run --help' for more information
rc=125
$ docker run --rm --add-host db:10.0.0.5/24 alpine:3.22 true; echo rc=$?
invalid argument "db:10.0.0.5/24" for "--add-host" flag: invalid IP address in add-host: "10.0.0.5/24"

Usage:  docker run [OPTIONS] IMAGE [COMMAND] [ARG...]

Run 'docker run --help' for more information
rc=125
```

A missing separator or name is a `bad format`. The address must be one IP: a name or a subnet is refused. The name, on the other hand, isn't checked at all:

```console runnable
$ docker run --rm --add-host 'db primary:10.0.0.7' alpine:3.22 sh -c 'tail -2 /etc/hosts; getent hosts primary'
10.0.0.7	db primary
172.17.0.3	5fbbfbdf8fb7
10.0.0.7          db  db primary
$ docker run --rm --add-host 'bad_name!:10.0.0.8' alpine:3.22 tail -2 /etc/hosts
10.0.0.8	bad_name!
172.17.0.3	0537606272f5
```

A space in the name puts two names on one line, and both resolve: `getent` found `primary` and printed `db` first, as the line's main name. `bad_name!` is written as it is.

Entries can't override the default names, because the default lines come first:

```console runnable
$ docker run --rm --add-host localhost:10.0.0.9 alpine:3.22 sh -c 'cat /etc/hosts; getent hosts localhost'
127.0.0.1	localhost
::1	localhost ip6-localhost ip6-loopback
fe00::	ip6-localnet
ff00::	ip6-mcastprefix
ff02::1	ip6-allnodes
ff02::2	ip6-allrouters
10.0.0.9	localhost
172.17.0.3	7c9818a27f3e
::1               localhost  localhost
```

The `10.0.0.9 localhost` line is there, but `getent` answered `::1`, from the default lines.

### Without IPv6

If IPv6 is turned off in the container, Docker leaves out every IPv6 line, including the ones you asked for:

```console runnable
$ docker run --rm --sysctl net.ipv6.conf.all.disable_ipv6=1 --add-host v6host=[2001:db8::33] --add-host v4host=10.0.0.5 alpine:3.22 cat /etc/hosts
127.0.0.1	localhost
10.0.0.5	v4host
172.17.0.3	c77ab267474c
```

No `::1`, no IPv6 names, no `v6host`. The file is built like this (from the source, `sandbox_dns_unix.go`, then `daemon/libnetwork/etchosts/etchosts.go`):

```go
	extraContent := make([]etchosts.Record, 0, len(sb.config.extraHosts)+len(ifaceIPs))
	for _, host := range sb.config.extraHosts {
		extraContent = append(extraContent, etchosts.Record{Hosts: host.name, IP: host.IP})
	}
	extraContent = append(extraContent, sb.makeHostsRecs(ifaceIPs)...)

	// Assume IPv6 support, unless it's definitely disabled.
	if en, ok := sb.IPv6Enabled(); ok && !en {
		return etchosts.BuildNoIPv6(sb.config.hostsPath, extraContent)
	}
	return etchosts.Build(sb.config.hostsPath, extraContent)
```

```go
var (
	// Default hosts config records slice
	defaultContentIPv4 = []Record{
		{Hosts: "localhost", IP: netip.MustParseAddr("127.0.0.1")},
	}
	defaultContentIPv6 = []Record{
		{Hosts: "localhost ip6-localhost ip6-loopback", IP: netip.IPv6Loopback()},
		{Hosts: "ip6-localnet", IP: netip.MustParseAddr("fe00::")},
		{Hosts: "ip6-mcastprefix", IP: netip.MustParseAddr("ff00::")},
		{Hosts: "ip6-allnodes", IP: netip.MustParseAddr("ff02::1")},
		{Hosts: "ip6-allrouters", IP: netip.MustParseAddr("ff02::2")},
	}
```

```go
// Build function
// path is path to host file string required
// extraContent is an array of extra host records.
func Build(path string, extraContent []Record) error {
	return build(path, defaultContentIPv4, defaultContentIPv6, extraContent)
}

// BuildNoIPv6 is the same as Build, but will not include IPv6 entries.
func BuildNoIPv6(path string, extraContent []Record) error {
	var ipv4ExtraContent []Record
	for _, rec := range extraContent {
		if !rec.IP.Is6() {
			ipv4ExtraContent = append(ipv4ExtraContent, rec)
		}
	}
	return build(path, defaultContentIPv4, ipv4ExtraContent)
}
```

The extra hosts first, then the container's own lines. `Build` puts the IPv4 and IPv6 defaults in front of them; `BuildNoIPv6` keeps only the IPv4 default and the IPv4 records.

### Legacy links

`--link`, the feature that came before user-defined networks, writes `/etc/hosts` too:

```console runnable
$ docker run --rm --link dn-a:olddb alpine:3.22 tail -2 /etc/hosts
WARNING: Links on the default bridge network are deprecated and will be removed in a future release. Use a custom network instead.
172.17.0.2	olddb 5bd491f16a9f dn-a
172.17.0.3	1bdd8d40d6d5
$ docker inspect -f '{{.Name}} {{.Config.Hostname}} {{.NetworkSettings.Networks.bridge.IPAddress}}' dn-a
/dn-a 5bd491f16a9f 172.17.0.2
```

The CLI warns that links on the default bridge are deprecated. The line maps `dn-a`'s address to the alias `olddb`, then its hostname, then its name. On a user-defined network, use DNS instead.

## Reaching the Docker host: host-gateway

`host-gateway` in place of an address means the Docker host. "By default, `host-gateway` resolves to the IPv4 address of the default bridge, and its IPv6 address if it has one" (from the reference), whatever network the container is on:

```console runnable
$ ip -4 -o addr show docker0 | awk '{print $4}'
172.17.0.1/16
$ docker run --rm --add-host host.docker.internal:host-gateway alpine:3.22 tail -2 /etc/hosts
172.17.0.1	host.docker.internal
172.17.0.4	8954c1e1d10c
$ docker run --rm --network appnet --add-host host.docker.internal:host-gateway alpine:3.22 tail -2 /etc/hosts
172.17.0.1	host.docker.internal
172.18.0.4	a80325bb1cf1
```

```console runnable
$ docker run --rm --add-host gw=host-gateway --add-host other.name:host-gateway alpine:3.22 tail -3 /etc/hosts
172.17.0.1	gw
172.17.0.1	other.name
172.17.0.3	6baf3d7caa25
```

`docker0`, the default bridge, has `172.17.0.1` on the host. The container on `appnet` (`172.18.0.0/16`) gets `172.17.0.1` too, not its own network's gateway. Any number of names can use it. `host.docker.internal` is the conventional name, and Docker Desktop resolves it on its own (from the reference).

A web server on the host shows the connection working. This one serves a folder whose `index.html` says `hello from the Docker host`, on port 8000 of every address:

```bash runnable
python3 -m http.server 8000 --bind 0.0.0.0 --directory /home/learner/lab/dn/www
```

```console runnable
$ docker run --rm --add-host host.docker.internal:host-gateway busybox:1.37 wget -qO- host.docker.internal:8000
hello from the Docker host
$ docker run --rm --network appnet --add-host host.docker.internal:host-gateway busybox:1.37 wget -qO- host.docker.internal:8000
hello from the Docker host
$ docker run --rm busybox:1.37 wget -qO- -T 2 localhost:8000; echo rc=$?
wget: can't connect to remote host (127.0.0.1): Connection refused
rc=1
$ docker run --rm --network host busybox:1.37 wget -qO- localhost:8000
hello from the Docker host
```

- From the default bridge and from `appnet`, the page arrives through `172.17.0.1`.
- `localhost` inside a container is the container itself: refused.
- Only a container on the host network shares the host's `localhost`.

The server is bound to `0.0.0.0`, all addresses. A server bound only to `127.0.0.1` accepts only connections made to `127.0.0.1`, so a container couldn't reach it through `172.17.0.1`.

The daemon swaps the value in when it sets up the container's network (from the source, `daemon/container_operations.go`):

```go
	for _, extraHost := range ctr.HostConfig.ExtraHosts {
		if _, err := opts.ValidateExtraHost(extraHost); err != nil {
			return nil, err
		}
		// allow IPv6 addresses in extra hosts; only split on first ":"
		host, ip, _ := strings.Cut(extraHost, ":")
		// If the IP Address is the literal string "host-gateway", replace this
		// value with the IP address(es) stored in the daemon level HostGatewayIP
		// config variable
		if ip == opts.HostGatewayName {
			if len(cfg.HostGatewayIPs) == 0 {
				return nil, errors.New("unable to derive the IP value for host-gateway")
			}
			for _, gip := range cfg.HostGatewayIPs {
				sboxOptions = append(sboxOptions, libnetwork.OptionExtraHost(host, gip.Unmap()))
			}
		} else {
```

One line per address in the daemon's `HostGatewayIPs`, which the `host-gateway-ips` key in daemon.json sets; *Engine-wide defaults* below shows it.

```quiz
id: host-gateway-net
question: "A container on the user-defined network appnet (`172.18.0.0/16`, gateway `172.18.0.1`) runs with `--add-host host.docker.internal:host-gateway`. The daemon has no `host-gateway-ips`. Which address does the name get?"
options:
  - "`172.18.0.1`, appnet's gateway"
  - text: "`172.17.0.1`, the default bridge's address on the host"
    correct: true
  - "`127.0.0.1`"
  - The host's LAN address
explain: host-gateway resolves to the daemon's host-gateway addresses, which default to the default bridge's, whatever network the container is on. The host accepts connections on all its addresses, so it works from appnet too.
```

## resolv.conf on each network

Docker starts from the host's file. On this lab's host:

```console runnable
$ grep -E '^(nameserver|search|options)' /etc/resolv.conf
nameserver 127.0.0.11
options ndots:0
```

Then one container per network mode:

```console runnable
$ docker run --rm alpine:3.22 cat /etc/resolv.conf
# Generated by Docker Engine.
# This file can be edited; Docker Engine will not make further changes once it
# has been modified.

nameserver 8.8.8.8
nameserver 8.8.4.4
options ndots:0

# Based on host file: '/etc/resolv.conf' (legacy)
# Used default nameservers.
# Overrides: []
# Option ndots from: host
```

On the **default bridge** the file says `(legacy)`, and the servers are `8.8.8.8` and `8.8.4.4`, with `# Used default nameservers.`: Google's public servers, not the host's. The docs say containers on the default bridge "receive a copy of this file" (from the docs). They get a copy with the loopback servers removed (from the source, `resolvconf.go`):

```go
// Fallback nameservers, to use if none can be obtained from the host or command
// line options.
var (
	defaultIPv4NSs = []netip.Addr{
		netip.MustParseAddr("8.8.8.8"),
		netip.MustParseAddr("8.8.4.4"),
	}
	defaultIPv6NSs = []netip.Addr{
		netip.MustParseAddr("2001:4860:4860::8888"),
		netip.MustParseAddr("2001:4860:4860::8844"),
	}
)
```

```go
// TransformForLegacyNw makes sure the resolv.conf file will be suitable for
// use in a legacy network (one that has no internal resolver).
//   - Remove loopback addresses inherited from the host's resolv.conf, because
//     they'll only work in the host's namespace.
//   - Remove IPv6 addresses if !ipv6.
//   - Add default nameservers if there are no addresses left.
func (rc *ResolvConf) TransformForLegacyNw(ipv6 bool) {
	rc.md.Transform = "legacy"
	if rc.md.NSOverride {
		return
	}
	var filtered []netip.Addr
	for _, addr := range rc.nameServers {
		if !addr.IsLoopback() && (!addr.Is6() || ipv6) {
			filtered = append(filtered, addr)
		}
	}
	rc.nameServers = filtered
	if len(rc.nameServers) == 0 {
		log.G(context.TODO()).Info("No non-localhost DNS nameservers are left in resolv.conf. Using default external servers")
		rc.nameServers = defaultNSAddrs(ipv6)
		rc.md.Warnings = append(rc.md.Warnings, "Used default nameservers.")
	}
}
```

`127.0.0.11` is a loopback address: in the container's own network namespace, nothing answers there. With no server left, Docker used its fallbacks (the IPv6 pair only when the network has IPv6). A host running a local caching server on `127.0.0.1`, such as dnsmasq, gets the same result. `--dns` servers skip the filter (`NSOverride`), as a later section shows.

```console runnable
$ docker run --rm --network none alpine:3.22 cat /etc/resolv.conf
# Generated by Docker Engine.
# This file can be edited; Docker Engine will not make further changes once it
# has been modified.

nameserver 8.8.8.8
nameserver 8.8.4.4
options ndots:0

# Based on host file: '/etc/resolv.conf' (legacy)
# Used default nameservers.
# Overrides: []
# Option ndots from: host
$ docker run --rm --network host alpine:3.22 cat /etc/resolv.conf
# Generated by Docker Engine.
# This file can be edited; Docker Engine will not make further changes once it
# has been modified.

nameserver 127.0.0.11
options ndots:0

# Based on host file: '/etc/resolv.conf'
# Overrides: []
# Option ndots from: host
$ docker run --rm --network appnet alpine:3.22 cat /etc/resolv.conf
# Generated by Docker Engine.
# This file can be edited; Docker Engine will not make further changes once it
# has been modified.

nameserver 127.0.0.11
options ndots:0

# Based on host file: '/etc/resolv.conf' (internal resolver)
# ExtServers: [host(127.0.0.11)]
# Overrides: []
# Option ndots from: host
```

| Network | Transform in the comment | Servers in the file |
| --- | --- | --- |
| default bridge | `(legacy)` | the host's, minus loopback addresses; `8.8.8.8` and `8.8.4.4` if none are left |
| `none` | `(legacy)` | the same as the default bridge, though the container has no network to reach them |
| `host` | none | the host's, unchanged; the container shares the host's network namespace, loopback included |
| user-defined | `(internal resolver)` | `127.0.0.11`; the host's servers become `ExtServers`, used from the host's namespace |

Which host file each mode starts from (from the source, `daemon/container_operations_unix.go`):

```go
	switch {
	case ctr.HostConfig.NetworkMode.IsHost():
		// In host-mode networking, the container does not have its own networking
		// namespace, so both `/etc/hosts` and `/etc/resolv.conf` should be the same
		// as on the host itself. The container gets a copy of these files.
		sboxOptions = append(sboxOptions, libnetwork.OptionOriginHostsPath("/etc/hosts"))
		originResolvConfPath = "/etc/resolv.conf"
	case ctr.HostConfig.NetworkMode.IsUserDefined():
		// The container uses a user-defined network. We use the embedded DNS
		// server for container name resolution and to act as a DNS forwarder
		// for external DNS resolution.
		// We parse the DNS server(s) that are defined in /etc/resolv.conf on
		// the host, which may be a local DNS server (for example, if DNSMasq or
		// systemd-resolvd are in use). The embedded DNS server forwards DNS
		// resolution to the DNS server configured on the host, which in itself
		// may act as a forwarder for external DNS servers.
		// If systemd-resolvd is used, the "upstream" DNS servers can be found in
		// /run/systemd/resolve/resolv.conf. We do not query those DNS servers
		// directly, as they can be dynamically reconfigured.
		originResolvConfPath = "/etc/resolv.conf"
	default:
		// For other situations, such as the default bridge network, container
		// discovery / name resolution is handled through /etc/hosts, and no
		// embedded DNS server is available. Without the embedded DNS, we
		// cannot use local DNS servers on the host (for example, if DNSMasq or
		// systemd-resolvd is used). If systemd-resolvd is used, we try to
		// determine the external DNS servers that are used on the host.
		// This situation is not ideal, because DNS servers configured in the
		// container are not updated after the container is created, but the
		// DNS servers on the host can be dynamically updated.
		//
		// Copy the host's resolv.conf for the container (/run/systemd/resolve/resolv.conf or /etc/resolv.conf)
		originResolvConfPath = cfg.GetResolvConf()
	}
```

On a host with systemd-resolved, `/etc/resolv.conf` lists only `127.0.0.53`. For the default bridge Docker reads `/run/systemd/resolve/resolv.conf` instead, which lists the real servers; on a user-defined network the embedded server forwards to `127.0.0.53` from the host's namespace.

A container that shares another's network (`--network container:NAME`) has no files of its own:

```console runnable
$ docker run -d --name dn-g --network container:dn-web alpine:3.22 sleep 1d
6501d7ad1e29a4b09963391dad83e4cba485341ab08ebfd13476193a860c3698
$ docker inspect -f '{{.ResolvConfPath}}{{println}}{{.HostsPath}}{{println}}{{.HostnamePath}}' dn-g; docker exec dn-g hostname
/var/lib/docker/containers/879cceddf3b65fad67502dc68aca217e50aa845224ef9f3c119504dec7c6cc3c/resolv.conf
/var/lib/docker/containers/879cceddf3b65fad67502dc68aca217e50aa845224ef9f3c119504dec7c6cc3c/hosts
/var/lib/docker/containers/879cceddf3b65fad67502dc68aca217e50aa845224ef9f3c119504dec7c6cc3c/hostname
879cceddf3b6
```

All three paths are `dn-web`'s, and so is the hostname. That's why `--add-host`, `--hostname`, `--dns`, `--dns-search` and `--dns-option` "aren't supported for containers using the `container:` networking mode" (from the docs). *Host, none and container networking* in this module shows the errors.

```quiz
id: bridge-loopback-dns
question: "The host's `/etc/resolv.conf` lists only `nameserver 127.0.0.1`, a local dnsmasq. What does a new container on the default bridge get?"
options:
  - "`nameserver 127.0.0.1`, copied from the host"
  - text: "`nameserver 8.8.8.8` and `8.8.4.4`, with `# Used default nameservers.`"
    correct: true
  - "`nameserver 127.0.0.11`"
  - No nameserver at all
explain: The legacy transform drops loopback servers, which would point at the container itself, and falls back to Google's public servers when none are left. On a user-defined network the embedded server would forward to 127.0.0.1 from the host's namespace instead.
```

## --dns, --dns-search and --dns-option

The three flags replace the host's servers, search domains and options. On the default bridge they go straight into the file:

```console runnable
$ docker run --rm --dns 192.0.2.53 --dns 192.0.2.54 --dns-search corp.test --dns-search lab.test --dns-option ndots:2 --dns-option timeout:1 alpine:3.22 cat /etc/resolv.conf
# Generated by Docker Engine.
# This file can be edited; Docker Engine will not make further changes once it
# has been modified.

nameserver 192.0.2.53
nameserver 192.0.2.54
search corp.test lab.test
options ndots:2 timeout:1

# Based on host file: '/etc/resolv.conf' (legacy)
# Overrides: [nameservers search options]
# Option ndots from: override
```

- `--dns` can be repeated; each one becomes a `nameserver` line, in order.
- `--dns-search` gives `search corp.test lab.test`: a short name like `api` is also tried as `api.corp.test`, then `api.lab.test`.
- `--dns-option` gives `options`. `ndots:2` means names with fewer than 2 dots try the search domains first; `timeout:1` waits 1 second for each server. resolv.conf(5) lists every option.
- `Overrides` lists all three, and `ndots from: override`. The `(legacy)` step leaves `--dns` servers alone.

On a user-defined network the servers go to the embedded server instead:

```console runnable
$ docker run --rm --network appnet --dns 192.0.2.53 --dns 192.0.2.54 --dns-search corp.test --dns-search lab.test --dns-option ndots:2 --dns-option timeout:1 alpine:3.22 cat /etc/resolv.conf
# Generated by Docker Engine.
# This file can be edited; Docker Engine will not make further changes once it
# has been modified.

nameserver 127.0.0.11
search corp.test lab.test
options ndots:2 timeout:1

# Based on host file: '/etc/resolv.conf' (internal resolver)
# ExtServers: [192.0.2.53 192.0.2.54]
# Overrides: [nameservers search options]
# Option ndots from: override
$ docker run --rm --network appnet --dns 192.0.2.53 busybox:1.37 nslookup -type=a dn-web | tail -2
Address: 172.18.0.2
```

`nameserver 127.0.0.11` stays, and `ExtServers` lists the two addresses **without** `host(...)`, so the embedded server contacts them from the container's namespace. Container names keep working: `dn-web` still resolved. The source marks the difference:

```go
	// Add each of the nameservers read from the host's /etc/hosts or supplied as an
	// override to ExtNameServers, for the internal resolver to talk to. Addresses
	// read from host config should be accessed from the host's network namespace
	// (HostLoopback=true). Addresses supplied as overrides are accessed from the
	// container's namespace.
	rc.md.ExtNameServers = nil
	for _, addr := range rc.nameServers {
		rc.md.ExtNameServers = append(rc.md.ExtNameServers, ExtDNSEntry{
			Addr:         addr,
			HostLoopback: !rc.md.NSOverride,
		})
	}
```

The embedded server needs `ndots:0`, and adds it unless you set `ndots` yourself:

```console runnable
$ docker run --rm --network appnet --dns-option timeout:1 alpine:3.22 grep -E '^options|ndots' /etc/resolv.conf
options timeout:1 ndots:0
# Option ndots from: internal
```

### A loopback server

The docs: "DNS requests will be forwarded from the container's network namespace so, for example, `--dns=127.0.0.1` refers to the container's own loopback address" (from the docs). On both kinds of network:

```console runnable
$ docker run --rm --network appnet --dns 127.0.0.1 alpine:3.22 grep -E 'nameserver|ExtServers' /etc/resolv.conf
nameserver 127.0.0.11
# ExtServers: [127.0.0.1]
# Overrides: [nameservers]
$ docker run --rm --dns 127.0.0.1 alpine:3.22 grep -E 'nameserver|Overrides' /etc/resolv.conf
nameserver 127.0.0.1
# Overrides: [nameservers]
```

On `appnet`, `ExtServers: [127.0.0.1]` has no `host(...)`, so the embedded server asks from inside the container. On the default bridge the resolver itself asks `127.0.0.1` in the container; unlike the host's own loopback servers, a `--dns` loopback address isn't dropped. Either way, a DNS server must run inside the container for this to work.

### Flag details

```console runnable
$ docker run --rm --dns-opt edns0 alpine:3.22 grep options /etc/resolv.conf
options edns0
# Overrides: [options]
$ docker run --rm --dns-option bogus --dns-option 'rotate attempts:3' alpine:3.22 grep options /etc/resolv.conf
options bogus rotate attempts:3
# Overrides: [options]
$ docker inspect -f '{{json .HostConfig.Dns}} {{json .HostConfig.DnsSearch}} {{json .HostConfig.DnsOptions}}' $(docker create --dns 192.0.2.53 --dns-search corp.test --dns-option ndots:2 alpine:3.22)
["192.0.2.53"] ["corp.test"] ["ndots:2"]
```

- The docs' table calls the flag `--dns-opt`. The CLI has both: `--dns-option` is the one `--help` lists, and `--dns-opt` is a hidden alias that still works (from the source, `cli/command/container/opts.go`):

```go
	flags.Var(&copts.extraHosts, "add-host", "Add a custom host-to-IP mapping (host:ip)")
	flags.Var(&copts.dns, "dns", "Set custom DNS servers")
	// We allow for both "--dns-opt" and "--dns-option", although the latter is the recommended way.
	// This is to be consistent with service create/update
	flags.Var(&copts.dnsOptions, "dns-opt", "Set DNS options")
	flags.Var(&copts.dnsOptions, "dns-option", "Set DNS options")
	flags.MarkHidden("dns-opt")
	flags.Var(&copts.dnsSearch, "dns-search", "Set custom DNS search domains")
```

- Options aren't checked: `bogus` is written as it is, and one quoted value with a space becomes two options.
- The container stores its lists in `HostConfig.Dns`, `DnsSearch` and `DnsOptions`.

Servers and search domains are checked by the CLI:

```console runnable
$ docker run --rm --dns not-an-ip alpine:3.22 true; echo rc=$?
invalid argument "not-an-ip" for "--dns" flag: IP address is not correctly formatted: not-an-ip

Usage:  docker run [OPTIONS] IMAGE [COMMAND] [ARG...]

Run 'docker run --help' for more information
rc=125
$ docker run --rm --dns-search 'bad domain' alpine:3.22 true; echo rc=$?
invalid argument "bad domain" for "--dns-search" flag: bad domain is not a valid domain

Usage:  docker run [OPTIONS] IMAGE [COMMAND] [ARG...]

Run 'docker run --help' for more information
rc=125
$ docker run --rm --dns-search -corp.test alpine:3.22 true; echo rc=$?
invalid argument "-corp.test" for "--dns-search" flag: -corp.test is not a valid domain

Usage:  docker run [OPTIONS] IMAGE [COMMAND] [ARG...]

Run 'docker run --help' for more information
rc=125
$ docker run --rm --dns '' alpine:3.22 true; echo rc=$?
invalid argument "" for "--dns" flag: IP address is not correctly formatted:

Usage:  docker run [OPTIONS] IMAGE [COMMAND] [ARG...]

Run 'docker run --help' for more information
rc=125
```

```quiz
id: dns-flag
question: A container on appnet is started with `--dns 10.0.0.53`. Can it still resolve other containers by name?
options:
  - text: Yes, `127.0.0.11` stays in resolv.conf and forwards only unknown names to 10.0.0.53
    correct: true
  - No, 10.0.0.53 replaces the embedded DNS server
  - Only by alias
  - Only after a restart
explain: "On user-defined networks, `--dns` servers become the upstream servers (`ExtServers`) of the embedded server, contacted from the container's namespace."
```

## Engine-wide defaults

daemon.json has the same three lists as `dns`, `dns-search` and `dns-opts` (the `dockerd` flags are `--dns`, `--dns-search` and `--dns-opt`), and `host-gateway-ips` for `host-gateway`. For this section the lab's daemon.json got four extra keys, and the daemon was restarted:

```console runnable
$ grep -E 'dns|gateway' /etc/docker/daemon.json
  "dns": ["192.0.2.53"],
  "dns-search": ["corp.test"],
  "dns-opts": ["timeout:2"],
  "host-gateway-ips": ["192.0.2.1", "2001:db8::1111"]
$ docker run --rm alpine:3.22 grep -v '^#' /etc/resolv.conf

nameserver 192.0.2.53
search corp.test
options timeout:2
$ docker run --rm --network appnet alpine:3.22 grep -E '^(nameserver|search|options)|ExtServers|Overrides' /etc/resolv.conf
nameserver 127.0.0.11
search corp.test
options timeout:2 ndots:0
# ExtServers: [192.0.2.53]
# Overrides: [nameservers search options]
```

Both containers look as if they had been given the flags. On the default bridge, `options timeout:2` replaced the host's `ndots:0`. On `appnet` the server went to `ExtServers` without `host(...)`, `Overrides` lists all three, and the embedded server added its `ndots:0`. A container's own flags replace the daemon's **list by list**:

```console runnable
$ docker run --rm --dns 192.0.2.99 alpine:3.22 grep -E '^(nameserver|search|options)|Overrides' /etc/resolv.conf
nameserver 192.0.2.99
search corp.test
options timeout:2
# Overrides: [nameservers search options]
$ docker run --rm --dns-search . alpine:3.22 grep -E '^(nameserver|search|options)|Overrides' /etc/resolv.conf
nameserver 192.0.2.53
options timeout:2
# Overrides: [nameservers search options]
$ docker run --rm --dns-option ndots:1 alpine:3.22 grep -E '^options' /etc/resolv.conf
options ndots:1
```

- `--dns 192.0.2.99` replaced the server and kept the daemon's `search` and `options`.
- `--dns-search .` removed the search domains: `.` means none.
- `--dns-option ndots:1` replaced the options: the daemon's `timeout:2` is gone. Options don't merge.

The rule (from the source, `daemon/container_operations.go`, then `resolvconf.go`):

```go
	if len(ctr.HostConfig.DNS) > 0 {
		sboxOptions = append(sboxOptions, libnetwork.OptionDNS(ctr.HostConfig.DNS))
	} else if len(cfg.DNS) > 0 {
		sboxOptions = append(sboxOptions, libnetwork.OptionDNS(cfg.DNS))
	}
	if len(ctr.HostConfig.DNSSearch) > 0 {
		sboxOptions = append(sboxOptions, libnetwork.OptionDNSSearch(ctr.HostConfig.DNSSearch))
	} else if len(cfg.DNSSearch) > 0 {
		sboxOptions = append(sboxOptions, libnetwork.OptionDNSSearch(cfg.DNSSearch))
	}
	if len(ctr.HostConfig.DNSOptions) > 0 {
		sboxOptions = append(sboxOptions, libnetwork.OptionDNSOptions(ctr.HostConfig.DNSOptions))
	} else if len(cfg.DNSOptions) > 0 {
		sboxOptions = append(sboxOptions, libnetwork.OptionDNSOptions(cfg.DNSOptions))
	}
```

```go
// OverrideSearch replaces the current DNS search domains.
func (rc *ResolvConf) OverrideSearch(search []string) {
	var filtered []string
	for _, s := range search {
		if s != "." {
			filtered = append(filtered, s)
		}
	}
	rc.search = filtered
	rc.md.SearchOverride = true
}
```

`host-gateway-ips` changes what `host-gateway` becomes:

```console runnable
$ docker inspect -f '{{json .HostConfig.Dns}} {{json .HostConfig.DnsSearch}}' $(docker create alpine:3.22)
null []
$ docker run --rm --add-host host.docker.internal:host-gateway alpine:3.22 grep host.docker /etc/hosts
192.0.2.1	host.docker.internal
2001:db8::1111	host.docker.internal
$ docker run --rm --sysctl net.ipv6.conf.all.disable_ipv6=1 --add-host host.docker.internal:host-gateway alpine:3.22 grep host.docker /etc/hosts
192.0.2.1	host.docker.internal
```

- The first command shows that the daemon's lists aren't copied into a new container: `Dns` is `null` and `DnsSearch` is empty. They're read at each start.
- With `["192.0.2.1", "2001:db8::1111"]` the name gets two lines, and without IPv6 only the IPv4 one. The older `host-gateway-ip` key takes a single address as a string (from the reference).

With the original daemon.json back and the daemon restarted, it's `172.17.0.1` again:

```console runnable
$ cat /etc/docker/daemon.json
{
  "hosts": ["unix:///var/run/docker.sock"],
  "registry-mirrors": ["http://mirror:5000"]
}
$ docker run --rm --add-host host.docker.internal:host-gateway alpine:3.22 grep host.docker /etc/hosts
172.17.0.1	host.docker.internal
```

Because the daemon's lists are read at each start, a change reaches existing containers at their next start. `dn-old` is created with the original daemon.json:

```console runnable
$ docker run -d --name dn-old alpine:3.22 sleep 1d >/dev/null && docker exec dn-old grep nameserver /etc/resolv.conf
nameserver 8.8.8.8
nameserver 8.8.4.4
# Used default nameservers.
```

Then `"dns": ["192.0.2.53"]` is added and the daemon restarted, which stops the container (this daemon has no `live-restore`):

```console runnable
$ grep dns /etc/docker/daemon.json; docker start dn-old >/dev/null && docker exec dn-old grep nameserver /etc/resolv.conf
  "dns": ["192.0.2.53"]
nameserver 192.0.2.53
# Overrides: [nameservers]
```

Then the key is removed again (`grep -c` counts no `dns` lines) and the daemon restarted:

```console runnable
$ grep -c dns /etc/docker/daemon.json; docker start dn-old >/dev/null && docker exec dn-old grep nameserver /etc/resolv.conf
0
nameserver 8.8.8.8
nameserver 8.8.4.4
# Used default nameservers.
```

The same container went from the fallbacks to `192.0.2.53` and back. *Inside the embedded DNS server* in [[advanced-networking]] shows what musl and glibc do with a search domain under Docker's `ndots:0`, query by query.

```quiz
id: daemon-dns-per-field
question: "daemon.json sets `\"dns\": [\"192.0.2.53\"]`, `\"dns-search\": [\"corp.test\"]` and `\"dns-opts\": [\"timeout:2\"]`. A container on the default bridge runs with only `--dns-option ndots:1`. What is its `options` line, and does it have a `search` line?"
options:
  - text: "`options ndots:1`, and `search corp.test`"
    correct: true
  - "`options timeout:2 ndots:1`, and `search corp.test`"
  - "`options ndots:1`, and no search line"
  - "`options timeout:2`, because the daemon wins"
explain: Each of the three lists comes from the container if it set one, otherwise from the daemon. Options replace options without merging, and the search list is untouched.
```

## Editing the files

The resolv.conf header says Docker won't change the file "once it has been modified". What happens to each file:

```console runnable
$ docker run -d --name dn-c alpine:3.22 sleep 1d
10fdecfad5ce6edaff8717d155cdfa13ec7a283840fc3b5390ac63b969e612f5
$ docker exec dn-c sh -c 'echo "10.1.1.1	manual" >> /etc/hosts; echo changed > /etc/hostname; tail -1 /etc/hosts; cat /etc/hostname'
10.1.1.1	manual
changed
$ docker restart -t 0 dn-c && docker exec dn-c sh -c 'tail -1 /etc/hosts; cat /etc/hostname'
dn-c
172.17.0.3	10fdecfad5ce
10fdecfad5ce
```

After a restart, both were written again: the `manual` line is gone, and `/etc/hostname` holds the ID again (the first line, `dn-c`, is `docker restart` printing the name). `resolv.conf` too:

```console runnable
$ docker exec dn-web sh -c 'echo "options timeout:1" >> /etc/resolv.conf' && docker restart -t 0 dn-web >/dev/null && docker exec dn-web grep -c timeout /etc/resolv.conf
0
```

Every start builds a new network sandbox for the container, with new files. "No further changes" holds only until the container stops.

Tools that edit a file in place don't work on them at all:

```console runnable
$ docker exec dn-web sh -c 'sed -i s/879cceddf3b6/edited/ /etc/hosts'; echo rc=$?
sed: can't move '/etc/hostsOabgba' to '/etc/hosts': Resource busy
rc=1
```

`sed -i` writes a new file and renames it over the old one, and a mount point can't be replaced (`Resource busy`). Writing through the shell's `>` changes the file's content instead, as the next example does.

### While the container runs

Connecting a network appends a line to `/etc/hosts`, and disconnecting removes it:

```console runnable
$ docker network create othernet
f91ff4e7fb5371e237bcca3d11e1f0b2e1457e289156453765fec86d0ad94177
$ docker network connect othernet dn-web && docker exec dn-web tail -2 /etc/hosts
172.18.0.2	879cceddf3b6
172.20.0.2	879cceddf3b6
$ docker network connect --alias webby appnet dn-c && docker exec dn-c tail -3 /etc/hosts
ff02::2	ip6-allrouters
172.17.0.3	10fdecfad5ce
172.18.0.4	10fdecfad5ce
$ docker exec dn-web sh -c 'grep -c . /etc/hosts; cat /etc/hosts > /tmp/h; sed s/^172.18.0.2/172.18.0.2x/ /tmp/h > /etc/hosts'; docker network disconnect othernet dn-web && docker exec dn-web tail -3 /etc/hosts
8
ff02::1	ip6-allnodes
ff02::2	ip6-allrouters
172.18.0.2x	879cceddf3b6
```

- `othernet` added `172.20.0.2`, again under the hostname.
- `dn-c` joined `appnet` with the alias `webby`, which isn't in the file: aliases exist only in DNS.
- The file had 8 lines before the last command changed `dn-web`'s `appnet` line to `172.18.0.2x`. After the disconnect, the edited line is still there and the `othernet` line is gone. Docker deletes only lines that match exactly (from the source, `etchosts.go`):

```go
// Delete deletes Records from /etc/hosts.
// The hostnames must be an exact match (if the user has modified the record,
// it won't be deleted). The address, parsed as a netip.Addr must also match
// the value in recs.
```

`resolv.conf` is where the header's promise matters. Two default-bridge containers, `dn-e` with an edited file and `dn-f` without, both connected to `appnet`:

```console runnable
$ docker run -d --name dn-e alpine:3.22 sleep 1d
f3655a97aeed16e3ee4bd7782643204a8d1ac0235c58a484ed8dd8ea58416c57
$ docker run -d --name dn-f alpine:3.22 sleep 1d
3f355572aab56368066ff7bc2e8e240fa11d446d1ef195cc91896465d1e0c1aa
$ docker exec dn-e sh -c 'printf "nameserver 192.0.2.53\noptions timeout:1\n" > /etc/resolv.conf'
$ docker network connect appnet dn-e && docker network connect appnet dn-f && docker exec dn-e cat /etc/resolv.conf && echo ----- && docker exec dn-f grep -E '^nameserver|^# (Based|ExtServers)' /etc/resolv.conf
nameserver 192.0.2.53
options timeout:1
-----
nameserver 127.0.0.11
# Based on host file: '/etc/resolv.conf' (internal resolver)
# ExtServers: [host(127.0.0.11)]
$ docker exec dn-e ping -c1 -W3 dn-web; echo rc=$?
ping: bad address 'dn-web'
rc=1
$ docker exec dn-f ping -c1 -W3 dn-web | head -1
PING dn-web (172.18.0.2): 56 data bytes
$ docker restart -t 0 dn-e >/dev/null && docker exec dn-e grep -E '^nameserver|^# (Based|ExtServers)' /etc/resolv.conf
nameserver 127.0.0.11
# Based on host file: '/etc/resolv.conf' (internal resolver)
# ExtServers: [host(127.0.0.11)]
```

- `dn-f`'s file switched to the embedded server when it joined `appnet`, and container names work.
- `dn-e`'s edited file was left alone, so it never got `127.0.0.11` and can't resolve `dn-web`.
- After a restart, `dn-e` has a generated file again.

Docker notices the edit with the checksum in `resolv.conf.hash`. Before the edit, the lab compared it with the file for `dn-e` and for `dn-web`:

```console runnable
$ sudo sh -c "cd /var/lib/docker/containers/$(docker inspect -f '{{.Id}}' dn-e) && cat resolv.conf.hash; echo; sha256sum resolv.conf"
sha256:7b294769a61bb8fb8177bf4fbcbcaa0483d1730a8c02a31ec3b9c9cd222fde72
7b294769a61bb8fb8177bf4fbcbcaa0483d1730a8c02a31ec3b9c9cd222fde72  resolv.conf
$ sudo sh -c "cd /var/lib/docker/containers/$(docker inspect -f '{{.Id}}' dn-web) && cat resolv.conf.hash; echo; sha256sum resolv.conf"
sha256:72e9231860c3e2e3dc31f92e68edc7c9972e9c0f6b08fb40184ac5260b448e81
71d3b7febb0080ff850111b01a428df798263465d9045bd8e33afb80ba72ea2b  resolv.conf
```

For the default-bridge container the checksum matches the file. For `dn-web`, on a user-defined network, it already differs without any edit. The first version of the file is hashed; the version for the embedded server is written without a new hash, and the source calls that "probably accidental" (from the source, `sandbox_dns_unix.go`):

```go
// Embedded DNS server has to be enabled for this sandbox. Rebuild the container's resolv.conf.
func (sb *Sandbox) rebuildDNS() error {
	// Don't touch the file if the user has modified it.
	if mod, err := resolvconf.UserModified(sb.config.resolvConfPath, sb.config.resolvConfHashFile); err != nil || mod {
		return err
	}
```

```go
	// Write the file for the container - preserving old behaviour, not updating the
	// hash file (so, no further updates will be made).
	// TODO(robmry) - I think that's probably accidental, I can't find a reason for it,
	//  and the old resolvconf.Build() function wrote the file but not the hash, which
	//  is surprising. But, before fixing it, a guard/flag needs to be added to
	//  sb.updateDNS() to make sure that when an endpoint joins a sandbox that already
	//  has an internal resolver, the container's resolv.conf is still (re)configured
	//  for an internal resolver.
	return rc.WriteFile(sb.config.resolvConfPath, "", filePerm)
```

So a container that started on a user-defined network counts as edited from the start: "no further updates will be made" to its `resolv.conf` until it restarts.

```quiz
id: hosts-restart
question: You append `10.1.1.1 manual` to `/etc/hosts` in a running container, then run `docker restart` on it. What does the file hold afterwards?
options:
  - text: Docker's generated content, without the `manual` line
    correct: true
  - The generated content plus the `manual` line
  - Only the `manual` line
  - The image's own /etc/hosts
explain: The three files are rebuilt at every start. Use --add-host (or extra_hosts in Compose) for entries that must last.
```

### Read-only containers and your own files

```console runnable
$ docker run --rm --read-only alpine:3.22 sh -c 'echo x >> /etc/hosts; echo x >> /etc/resolv.conf; echo x > /etc/hostname'; echo rc=$?
sh: can't create /etc/hosts: Read-only file system
sh: can't create /etc/resolv.conf: Read-only file system
sh: can't create /etc/hostname: Read-only file system
rc=1
$ docker run --rm --read-only alpine:3.22 grep -E ' /etc/(hostname|hosts|resolv.conf) ' /proc/self/mountinfo | awk '{print $5, $6}'
/etc/hostname ro,relatime
/etc/hosts ro,relatime
/etc/resolv.conf ro,relatime
```

With `--read-only` the three mounts are read-only too. *Read-only root filesystem* in [[security]] covers the rest of that flag.

A bind mount of your own file at one of the three paths replaces Docker's:

```console runnable
$ cat /home/learner/lab/dn/myhosts
127.0.0.1	localhost
10.2.2.2	fromfile
$ docker run --rm -v /home/learner/lab/dn/myhosts:/etc/hosts:ro --add-host extra:10.3.3.3 alpine:3.22 cat /etc/hosts
127.0.0.1	localhost
10.2.2.2	fromfile
$ docker run -d --name dn-d -v /home/learner/lab/dn/myhosts:/etc/hosts --add-host extra:10.3.3.3 --network appnet alpine:3.22 sleep 1d
6443847d973e035e67a771f7fd031be0b3bfce946800a97771132aafb6392876
$ docker exec dn-d cat /etc/hosts; echo -----; cat /home/learner/lab/dn/myhosts; echo -----; docker inspect -f '{{.HostsPath}}' dn-d
127.0.0.1	localhost
10.2.2.2	fromfile
-----
127.0.0.1	localhost
10.2.2.2	fromfile
-----
/home/learner/lab/dn/myhosts
$ docker network connect othernet dn-d; docker exec dn-d cat /etc/hosts; echo -----; cat /home/learner/lab/dn/myhosts
127.0.0.1	localhost
10.2.2.2	fromfile
-----
127.0.0.1	localhost
10.2.2.2	fromfile
```

- The container sees your file as it is: `--add-host` is ignored without a warning, and there's no line for the container itself.
- `HostsPath` names your file.
- Even mounted writable, and after a `network connect`, Docker didn't write to it.

## In Compose

The service keys are `hostname`, `domainname`, `extra_hosts`, `dns`, `dns_search` and `dns_opt`:

```console runnable
$ cat compose.yaml
services:
  app:
    image: alpine:3.22
    command: sleep 1d
    hostname: app01
    domainname: corp.test
    extra_hosts:
      - "legacy-db=10.0.0.5"
      - "v6host=[2001:db8::33]"
      - "host.docker.internal:host-gateway"
    dns:
      - 192.0.2.53
    dns_search: corp.test
    dns_opt:
      - timeout:1
  peer:
    image: alpine:3.22
    command: sleep 1d
    extra_hosts:
      legacy-db: 10.0.0.6
$ docker compose -p dn config | sed -n '/app:/,/image:/p' | grep -v -E 'networks:|default:|null'
  app:
    command:
      - sleep
      - 1d
    dns:
      - 192.0.2.53
    dns_opt:
      - timeout:1
    dns_search:
      - corp.test
    domainname: corp.test
    extra_hosts:
      - host.docker.internal=host-gateway
      - legacy-db=10.0.0.5
      - v6host=2001:db8::33
    hostname: app01
    image: alpine:3.22
$ docker compose -p dn config --format json | jq -c '.services.peer.extra_hosts, .services.app.extra_hosts'
["legacy-db=10.0.0.6"]
["host.docker.internal=host-gateway","legacy-db=10.0.0.5","v6host=2001:db8::33"]
```

- `dns` and `dns_search` take "a single value or a list" (from the docs); `config` shows lists.
- `extra_hosts` takes a list of `NAME=IP` or `NAME:IP` strings, or a map, as `peer` does. `config` turns both into `NAME=IP` strings, without brackets, sorted by name.

```console runnable
$ docker compose -p dn up -d 2>&1 | tail -3
 Container dn-peer-1 Starting
 Container dn-app-1 Started
 Container dn-peer-1 Started
$ docker compose -p dn exec app sh -c 'hostname; tail -5 /etc/hosts'
app01
ff02::2	ip6-allrouters
10.0.0.5	legacy-db
2001:db8::33	v6host
172.17.0.1	host.docker.internal
172.21.0.2	app01.corp.test app01
$ docker compose -p dn exec app grep -E '^(nameserver|search|options)|ExtServers' /etc/resolv.conf
nameserver 127.0.0.11
search corp.test
options timeout:1 ndots:0
# ExtServers: [192.0.2.53]
$ docker compose -p dn exec peer sh -c 'getent hosts app01; getent hosts app; tail -2 /etc/hosts'
172.21.0.2        app01  app01
172.21.0.2        app  app
10.0.0.6	legacy-db
172.21.0.3	d199e6a19765
$ docker compose -p dn down 2>&1 | tail -1
 Network dn_default Removed
```

- The container got the entries in the file's order, not `config`'s: `legacy-db`, `v6host`, then `host.docker.internal` as `172.17.0.1`.
- `domainname` made the container's line `app01.corp.test app01`.
- The project network `dn_default` is user-defined, so `app` uses the embedded server with `192.0.2.53` in `ExtServers`.
- `peer` reaches `app` by its hostname `app01` as well as by the service name `app`.

Two more forms:

```console runnable
$ cat compose.yaml
services:
  app:
    image: alpine:3.22
    hostname: bad_name!
    extra_hosts:
      multi: ["10.0.0.5", "10.0.0.6"]
      myhostv6: "::1"
    command: sh -c "hostname; tail -5 /etc/hosts"
  other:
    image: alpine:3.22
    extra_hosts:
      - "myhostv6:::1"
    command: tail -2 /etc/hosts
$ docker compose -p dn2 run --rm app 2>/dev/null
bad_name!
ff02::2	ip6-allrouters
::1	myhostv6
10.0.0.5	multi
10.0.0.6	multi
172.21.0.2	bad_name!
$ docker compose -p dn2 run --rm other 2>/dev/null
::1	myhostv6
172.21.0.2	e734326e0577
```

- In the map form a value can be a list of addresses, which the docs don't show: `multi` got two lines.
- `"myhostv6:::1"` splits at the first colon, like the CLI.
- The docs say `hostname` "must be a valid RFC 1123 hostname" (from the docs). Compose took `bad_name!` without complaint.

*Networks and service discovery* in [[compose]] covers Compose's networks.

## During builds

`RUN` steps get their own versions of the files. `docker build --add-host` adds entries, `host-gateway` included:

```console runnable
$ cat Dockerfile
FROM alpine:3.22
RUN echo "hostname: $(hostname)"; cat /etc/hosts; grep -v "^#" /etc/resolv.conf
$ docker build --no-cache --progress plain --add-host legacy-db=10.0.0.5 --add-host host.docker.internal:host-gateway -t lab/dnbuild . 2>&1 | grep -E '^#[0-9]+ [0-9.]+ ' | sed -n '1,20p'
#5 0.091 hostname: buildkitsandbox
#5 0.091 127.0.0.1	localhost buildkitsandbox
#5 0.091 ::1	localhost ip6-localhost ip6-loopback
#5 0.091 10.0.0.5	legacy-db
#5 0.091 172.17.0.1	host.docker.internal
#5 0.091 nameserver 8.8.8.8
#5 0.091 nameserver 8.8.4.4
#5 0.091 nameserver 2001:4860:4860::8888
#5 0.091 nameserver 2001:4860:4860::8844
#5 0.091 options ndots:0
```

The `grep` keeps only the lines the step printed (`#5` and a time in seconds).

- The hostname is `buildkitsandbox`, on the `127.0.0.1` line.
- The hosts file has only the two localhost lines, then the extra entries; `host-gateway` became `172.17.0.1`.
- The build's `resolv.conf` lists Google's servers, IPv6 ones included: BuildKit skipped the host's loopback server too.

`--network host` gives the step the host's network and the host's `resolv.conf`. `--network none` gives no network, but the same file as the default. A bad address fails the build:

```console runnable
$ docker build --no-cache --progress plain --network host -t lab/dnbuild . 2>&1 | grep -E '^#[0-9]+ [0-9.]+ ' | sed -n '1,20p'
#5 0.040 hostname: buildkitsandbox
#5 0.040 127.0.0.1	localhost buildkitsandbox
#5 0.040 ::1	localhost ip6-localhost ip6-loopback
#5 0.040 nameserver 127.0.0.11
#5 0.040 options ndots:0
$ docker build --no-cache --progress plain --network none -t lab/dnbuild . 2>&1 | grep -E '^#[0-9]+ [0-9.]+ ' | sed -n '1,20p'
#5 0.033 hostname: buildkitsandbox
#5 0.034 127.0.0.1	localhost buildkitsandbox
#5 0.034 ::1	localhost ip6-localhost ip6-loopback
#5 0.034 nameserver 8.8.8.8
#5 0.034 nameserver 8.8.4.4
#5 0.034 nameserver 2001:4860:4860::8888
#5 0.034 nameserver 2001:4860:4860::8844
#5 0.034 options ndots:0
$ docker build --progress plain --add-host legacy-db:not-an-ip . > build.log 2>&1; echo rc=$?; tail -1 build.log
rc=1
ERROR: failed to build: invalid host legacy-db:not-an-ip
```

`docker build` has no `--dns` flags.

```command
id: add-host-cmd
question: Run a throwaway `alpine:3.22` container that can reach the Docker host as `host.docker.internal`, printing its `/etc/hosts`.
accept:
  - docker run --rm --add-host host.docker.internal:host-gateway alpine:3.22 cat /etc/hosts
  - docker run --rm --add-host=host.docker.internal:host-gateway alpine:3.22 cat /etc/hosts
  - docker run --rm --add-host host.docker.internal=host-gateway alpine:3.22 cat /etc/hosts
pattern: '^docker (container )?run --rm --add-host[ =]host\.docker\.internal[:=]host-gateway alpine:3\.22 cat /etc/hosts$'
```

```command
id: dns-search-cmd
question: "Run a throwaway `alpine:3.22` container whose resolver uses the DNS server `192.0.2.53` and the search domain `corp.test`, printing its `/etc/resolv.conf`. Give `--dns` first."
accept:
  - docker run --rm --dns 192.0.2.53 --dns-search corp.test alpine:3.22 cat /etc/resolv.conf
  - docker run --rm --dns=192.0.2.53 --dns-search=corp.test alpine:3.22 cat /etc/resolv.conf
pattern: '^docker (container )?run --rm --dns[ =]192\.0\.2\.53 --dns-search[ =]corp\.test alpine:3\.22 cat /etc/resolv\.conf$'
```

```mistakes
- **Editing `/etc/hosts`, `/etc/hostname` or `/etc/resolv.conf` inside a container.** Every start writes them again. Use the flags, or mount your own file.
- **Editing `resolv.conf` and then connecting a user-defined network.** Docker leaves the edited file alone, so the container never gets `127.0.0.11` and can't resolve container names.
- **`sed -i` on the three files.** They are mount points, and it fails with `Resource busy`. Write through `>` instead.
- **Believing the hostname is private.** On user-defined networks, other containers resolve it, like the container name and short ID.
- **Using `localhost` inside a container to reach the host.** It's the container itself. Use `host-gateway`, and make the host's service listen on more than `127.0.0.1`.
- **Expecting `host-gateway` to be the container's own gateway.** It's the default bridge's address (or `host-gateway-ips`) on every network.
- **Expecting the default bridge to use the host's DNS servers.** Loopback servers are dropped, and with nothing left you get `8.8.8.8` and `8.8.4.4`, which a company network may block.
- **Expecting `--dns-option` to add to daemon.json's `dns-opts`.** Each list replaces the daemon's.
- **Overriding `localhost` or another default name with `--add-host`.** The default lines come first and win.
- **Mounting your own `/etc/hosts` and also passing `--add-host`.** The flag is ignored without a warning.
- **Hard-coding public DNS servers** where the company network has its own. Set them once in daemon.json.
```

## Practice

```task
id: dnsdemo
title: A container's own view of names
goal: |
  Run `alpine:3.22` in the background as `dnsdemo` on `appnet` (`sleep 1d`), with the hostname `web01` and a hosts entry that points `legacy-db` to `10.0.0.5`. The button below makes sure `appnet` exists.
setup: docker network inspect appnet >/dev/null 2>&1 || docker network create appnet >/dev/null
checks:
  - name: Hostname, hosts entry and DNS server are right
    run: docker exec dnsdemo hostname; docker exec dnsdemo awk '/legacy-db/{print $1}' /etc/hosts; docker exec dnsdemo awk '/^nameserver/{print $2}' /etc/resolv.conf
    expect: |-
      web01
      10.0.0.5
      127.0.0.11
solution: |
  docker network inspect appnet >/dev/null 2>&1 || docker network create appnet
  docker run -d --name dnsdemo --network appnet --hostname web01 --add-host legacy-db:10.0.0.5 alpine:3.22 sleep 1d
```

```task
id: host-gateway
title: Call a port on the Docker host
goal: |
  The button below publishes an nginx container on the host's port **8094**. From a throwaway `busybox` container on the default bridge, fetch that page through the name `host.docker.internal`, and save it on the host as `~/lab/m07/via-host.html`.
hints:
  - "`--add-host host.docker.internal:host-gateway`, then `wget -qO- http://host.docker.internal:8094`."
setup: |
  mkdir -p /home/learner/lab/m07
  docker rm -f host-web >/dev/null 2>&1
  docker run -d --name host-web -p 8094:80 nginx:alpine >/dev/null
  sleep 1
checks:
  - name: via-host.html has the nginx page
    run: grep -o 'Welcome to nginx!' /home/learner/lab/m07/via-host.html | head -1
    expect: Welcome to nginx!
solution: |
  docker run --rm --add-host host.docker.internal:host-gateway busybox wget -qO- http://host.docker.internal:8094 > /home/learner/lab/m07/via-host.html
```

```task
id: hostname-dns
title: A name without an alias
goal: |
  Run `alpine:3.22` in the background as `dbhost` on `appnet` (`sleep 1d`) so that other containers on `appnet` can reach it as `primary`. Don't use a network alias. The button below makes sure `appnet` exists.
setup: docker network inspect appnet >/dev/null 2>&1 || docker network create appnet >/dev/null
checks:
  - name: primary answers on appnet
    run: docker run --rm --network appnet busybox:1.37 ping -c1 -W2 primary | grep -c 'bytes from'
    expect: "1"
  - name: primary is dbhost's hostname, not an alias
    run: docker inspect -f '{{.Config.Hostname}} {{json .NetworkSettings.Networks.appnet.Aliases}}' dbhost
    expect: primary null
solution: |
  docker network inspect appnet >/dev/null 2>&1 || docker network create appnet
  docker run -d --name dbhost --network appnet --hostname primary alpine:3.22 sleep 1d
```

```task
id: dns-flags
title: Upstream servers and search domains
goal: |
  Run `alpine:3.22` in the background as `resolver` on `appnet` (`sleep 1d`). Its outside lookups must go to the DNS server `192.0.2.53`, short names must also be tried under `corp.test`, and container names on `appnet` must keep working. The button below makes sure `appnet` exists.
setup: docker network inspect appnet >/dev/null 2>&1 || docker network create appnet >/dev/null
checks:
  - name: resolv.conf keeps the embedded server and forwards to 192.0.2.53
    run: docker exec resolver grep -E '^nameserver|^search|^# ExtServers' /etc/resolv.conf
    expect: |-
      nameserver 127.0.0.11
      search corp.test
      # ExtServers: [192.0.2.53]
solution: |
  docker network inspect appnet >/dev/null 2>&1 || docker network create appnet
  docker run -d --name resolver --network appnet --dns 192.0.2.53 --dns-search corp.test alpine:3.22 sleep 1d
```
